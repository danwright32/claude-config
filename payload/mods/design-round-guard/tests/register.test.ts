import { expect } from 'claude-code/testing'
import { awaitAtEnd, never, test } from './mod-kit/tests/hang-ceiling.ts'
import type { On, Register } from 'claude-code'
import type {} from '../types/index.d.ts'
import { GIT_OWN_COMMANDS, CONTRACT, HEADER, ISSUE_READING, NOT_LOOK, callKey, callText, SETTLED_NO, SETTLED_QUESTION, SETTLED_SOURCE, SETTLED_YES, SKIP_NO, SKIP_QUESTION, SKIP_YES, settledNotYet } from '../hooks/rules.ts'
import { type Run } from './mod-kit/hooks/branch.ts'
import { withKit, withStalls, withOldKit, HOME, T0, STORE, NOTES_FOLDER, COPY_IN_NOTES, COPY_IN_SCRATCH, COPY_IN_SLATE, ok, world, call, lastCallId, refusalOf, contextOf, type Asked, type W, type Caller, type Result } from './world.ts'

// The design round guard (claude-config#978) in a session. Dan, 2026-10-08: "claude should never
// design something without my input. If we can make this something that can't be ignored rather than
// just a memory, that would be great". Every edit that changes how a screen looks waits until Dan has
// settled a design round for the issue (his Settled to "Is this design settled?") or answered Skip
// them to "Skip design rounds for this issue?". Only his own answer in Claude Code's dialog counts.
const idIn = (refusal: string) => /design-round-guard:(t\d+)/.exec(refusal)?.[1]
const PAGE = { tool: 'Write', file_path: '/w/slate/app/page.tsx', content: 'export default function Page() { return <main className="p-4" /> }\n' }
const STYLE = { tool: 'Edit', file_path: '/w/slate/app/globals.css', old_string: 'a{}', new_string: 'a{color:red}' }
const ROUTE = { tool: 'Write', file_path: '/w/slate/app/api/route.ts', content: 'export const GET = () => new Response("ok")\n' }
const BOTH_WAYS = (why: string) => {
  expect(why).toContain('/design-rounds')
  expect(why).toContain(SKIP_QUESTION)
}

// What the session says changes on screen (#1138), in the plain words the question leads with.
const SHOWS = 'The heading on the home page gets more space above it.'
// Claude asking Dan the skip question as the refusal told it to, and Dan answering in the dialog.
// `metadata` adds to (or, set undefined, removes from) what the question carries.
const askSkip = async ($: Caller, w: W, refusal: string, answer: string | undefined, extra: Record<string, unknown> = {}, metadata: Record<string, unknown> = {}) => {
  const id = idIn(refusal)
  if (!id) throw new Error(`no refused call named in: ${refusal}`)
  w.dialog.answer = answer
  const meta: Record<string, unknown> = { source: `design-round-guard:${id}`, onScreen: SHOWS, ...metadata }
  for (const k of Object.keys(meta)) if (meta[k] === undefined) delete meta[k]
  return call($, {
    tool: 'AskUserQuestion',
    questions: [{ question: 'Skip design rounds for this issue?', header: 'x', options: [{ label: 'Yes', description: 'y' }, { label: 'No', description: 'n' }], multiSelect: false }],
    metadata: meta,
    ...extra,
  })
}
// The design rounds skill's closing question, and Dan answering it.
const askSettled = async ($: Caller, w: W, answer: string | undefined, extra: Record<string, unknown> = {}, metadata: Record<string, unknown> = {}) => {
  w.dialog.answer = answer
  return call($, {
    tool: 'AskUserQuestion',
    questions: [{ question: 'Is this design settled?', header: 'x', options: [{ label: 'Yes', description: 'y' }, { label: 'No', description: 'n' }], multiSelect: false }],
    metadata: { source: SETTLED_SOURCE, ...metadata },
    ...extra,
  })
}

test('a file that does not change the look passes untouched, with nothing asked of git or the store', withKit, async ($, on) => {
  const w = world($, on)
  const r = await call($, ROUTE)
  expect(refusalOf(r)).toBe('')
  expect(w.ran.map(x => x.input.file_path)).toEqual(['/w/slate/app/api/route.ts'])
  expect(w.gitRuns).toEqual([])
  expect(w.cards).toEqual([])
  // A shell write to a logic file passes too.
  const b = await call($, { tool: 'Bash', command: "printf 'x\\n' >> /w/slate/lib/date.ts" })
  expect(refusalOf(b)).toBe('')
  expect(w.ran.length).toBe(2)
  // Lessons review of #1010: Dan's Not a look change is looked up only for a call that would be held.
  expect(w.storeGets).toEqual([])
})

// #1491: from 2.1.307 every plugin's tool.check hook judges a mod's own $.tool.call, the job
// watcher's TaskStop among them, sent with no call id. A stop carries no path and writes no file, so
// it passes untouched, even where the branch and the store cannot be read and a look change is held.
test("a TaskStop, the job watcher's own with no call id or Claude's with one, passes untouched (#1491)", withKit, async ($, on) => {
  const w = world($, on)
  w.branches['/w/slate'] = 'UNREADABLE'
  w.ctl.storeGetFails = true
  const own = (await $.tool.call({ tool: 'TaskStop', task_id: 'b1' } as never)) as Result
  const claudes = await call($, { tool: 'TaskStop', task_id: 'b2' })
  expect([refusalOf(own), refusalOf(claudes)]).toEqual(['', ''])
  expect(w.ran.map(x => x.tool)).toEqual(['TaskStop', 'TaskStop'])
  expect(w.gitRuns).toEqual([])
  expect(w.cards).toEqual([])
  // The same world still holds a look change, so the stop passed on its own merits.
  expect(refusalOf(await call($, PAGE))).toContain('could not tell which issue or branch')
})

// Dan, 2026-10-08: "On, but let tests through".
test('a test of a screen passes with no answer recorded, while the screen beside it is still held', withKit, async ($, on) => {
  const w = world($, on)
  expect(refusalOf(await call($, { tool: 'Write', file_path: '/w/slate/app/page.test.tsx', content: 'test("renders", () => {})\n' }))).toBe('')
  expect(refusalOf(await call($, { tool: 'Bash', command: "echo 'x' > /w/slate/app/__tests__/Header.tsx" }))).toBe('')
  expect(refusalOf(await call($, PAGE))).toContain(SKIP_QUESTION)
  // A name only holding "test" is no test.
  expect(refusalOf(await call($, { tool: 'Write', file_path: '/w/slate/app/latest.tsx', content: 'x' }))).toContain(SKIP_QUESTION)
  expect(refusalOf(await call($, { tool: 'Write', file_path: '/w/slate/styles/contest.css', content: 'a{}' }))).toContain(SKIP_QUESTION)
  expect(w.ran.map(x => String(x.input.file_path ?? x.input.command))).toEqual(['/w/slate/app/page.test.tsx', "echo 'x' > /w/slate/app/__tests__/Header.tsx"])
  expect(Object.keys(w.store)).toEqual([])
})

// Lessons review of #991: the test markers were read over the whole path, so a project checked out
// under a folder named tests had every screen in it let through.
test('a test folder counts only inside the project: a project checked out under one is still held', withKit, async ($, on) => {
  const w = world($, on)
  const why = refusalOf(await call($, { tool: 'Write', file_path: '/w/tests/shop/app/page.tsx', content: 'x' }))
  expect(why).toContain('issue #77 in shop')
  expect(refusalOf(await call($, { tool: 'Bash', command: "echo 'a{}' > /w/tests/shop/app/site.css" }))).toContain('issue #77 in shop')
  // Its own tests still pass.
  expect(refusalOf(await call($, { tool: 'Write', file_path: '/w/tests/shop/app/__tests__/page.tsx', content: 'x' }))).toBe('')
  expect(w.ran.length).toBe(1)
})

// Lessons review of #991: only Write, Edit and Bash were judged, so MultiEdit, NotebookEdit or any
// tool added later wrote a screen unasked. Every tool carrying a file path is judged, a tool known
// only to read its path excepted, so a writing tool nobody listed is held by default.
test('every tool that carries a file path is judged: MultiEdit, NotebookEdit and an unknown tool are held, a reading tool is not', withKit, async ($, on) => {
  const w = world($, on, { agents: ['agent-a1'] })
  const multi = { tool: 'MultiEdit', file_path: '/w/slate/app/page.tsx', edits: [{ old_string: 'p-4', new_string: 'p-6' }] }
  expect(refusalOf(await call($, multi))).toContain(SKIP_QUESTION)
  expect(refusalOf(await call($, { ...multi, agentId: 'agent-a1' }))).toContain('Stop')
  expect(refusalOf(await call($, { tool: 'FutureWrite', path: '/w/slate/app/site.css', text: 'a{}' }))).toContain(SKIP_QUESTION)
  expect(refusalOf(await call($, { tool: 'BulkWrite', file_paths: ['/w/slate/README.md', '/w/slate/app/Header.tsx'] }))).toContain('app/Header.tsx')
  // A notebook is no screen, and a tool known only to read its path is not judged.
  expect(refusalOf(await call($, { tool: 'NotebookEdit', notebook_path: '/w/slate/analysis.ipynb', new_source: 'x' }))).toBe('')
  expect(refusalOf(await call($, { tool: 'Read', file_path: '/w/slate/app/page.tsx' }))).toBe('')
  expect(refusalOf(await call($, { tool: 'Artifact', file_path: '/w/slate/index.html' }))).toBe('')
  expect(w.ran.map(x => x.tool)).toEqual(['NotebookEdit', 'Read', 'Artifact'])
})

// Lessons review of #991: a subagent's call carrying an empty id was marked as judged under the empty id,
// so a main session call arriving with an empty id while it ran skipped the judgement.
test("a subagent's call with an empty id marks nothing, so a call arriving with an empty id meanwhile is still judged", withKit, async ($, on) => {
  const w = world($, on, { agents: ['agent-a1'] })
  let release = () => {}
  w.ctl.hold = new Promise<void>(r => (release = r))
  const reached = new Promise<void>(r => (w.ctl.reached = r))
  // The engine gives a call it is handed with no id one of its own, so an empty id is the shape that reaches the hook.
  const running = $.tool.call({ tool_use_id: '', tool: 'Write', file_path: '/w/slate/lib/HOLD.ts', content: 'x', agentId: 'agent-a1' } as never)
  // The held call has passed the guard and reached the tool before the next one arrives.
  await reached
  const meanwhile = (await $.tool.call({ tool_use_id: '', ...PAGE } as never)) as Result
  release()
  await running
  expect(refusalOf(meanwhile)).toContain('app/page.tsx')
  expect(w.ran.map(x => x.input.file_path)).toEqual(['/w/slate/lib/HOLD.ts'])
})

// Lessons review of #991: a Swift test file was read for SwiftUI before it was known to be a test,
// so one that could not be read was held, though tests pass.
test('a Swift test file passes without being read, even one the disk cannot read', withKit, async ($, on) => {
  const w = world($, on, { files: { '/w/slate/AppTests/RowTests.swift': 'UNREADABLE', '/w/slate/Sources/Row.swift': 'UNREADABLE' } })
  expect(refusalOf(await call($, { tool: 'Edit', file_path: '/w/slate/AppTests/RowTests.swift', old_string: 'a', new_string: 'b' }))).toBe('')
  expect(w.reads).toEqual([])
  // A Swift file that is no test and cannot be read is still held.
  expect(refusalOf(await call($, { tool: 'Edit', file_path: '/w/slate/Sources/Row.swift', old_string: 'a', new_string: 'b' }))).toContain(SKIP_QUESTION)
  expect(w.ran.length).toBe(1)
})

// Lessons review of #991: a refused call with an empty id was kept waiting under that empty id and
// told to report "design-round-guard:" with nothing after it.
test('a refused call with an empty id waits under no id and is told the two ways on without one', withKit, async ($, on) => {
  const w = world($, on, { agents: ['agent-a1'] })
  for (const extra of [{}, { agentId: 'agent-a1' }]) {
    const why = refusalOf((await $.tool.call({ tool_use_id: '', ...PAGE, ...extra } as never)) as Result)
    expect(why).toContain('app/page.tsx')
    expect(why).toContain(SKIP_QUESTION)
    expect(/design-round-guard:(?!\w)/.test(why)).toBe(false)
  }
  expect(refusalOf(await call($, { tool: 'AskUserQuestion', questions: [{ question: 'Skip design rounds for this issue?', header: 'x', options: [], multiSelect: false }], metadata: { source: 'design-round-guard:' } }))).toContain('No look changing edit is waiting')
  expect(w.asked).toEqual([])
  expect(w.cards).toEqual([])
})

test('a look changing Write is refused, naming the file and both ways on, with the grey card for Dan', withKit, async ($, on) => {
  const w = world($, on)
  const why = refusalOf(await call($, PAGE))
  expect(w.ran).toEqual([])
  expect(why).toContain('app/page.tsx')
  expect(why).toContain('issue #978 in slate')
  BOTH_WAYS(why)
  expect(idIn(why)).toBe(lastCallId())
  expect(w.cards.length).toBe(1)
  expect(JSON.stringify(w.cards[0])).toContain('Design round guard')
  expect(JSON.stringify(w.cards[0])).toContain('app/page.tsx')
  // #1145: the card Dan sees leads in plain words, and names the file only after (Dan, 2026-10-13:
  // "I don't know what the file name means").
  const reason = String((w.cards[0] as { reason?: string }).reason)
  expect(reason.startsWith('Claude wants to make an edit that may change how something looks on screen')).toBe(true)
  expect(reason.indexOf('app/page.tsx')).toBeGreaterThan(reason.indexOf('issue #978 in slate'))
  expect(String((w.cards[0] as { safeWay?: string }).safeWay)).toContain('in plain words')
})

test('blocked, then let through once Dan answers Settled to the design rounds closing question; Not yet leaves it blocked', withKit, async ($, on) => {
  const w = world($, on)
  expect(refusalOf(await call($, PAGE))).toContain(SKIP_QUESTION)
  // Not yet: nothing recorded, still blocked.
  const notYet = await askSettled($, w, SETTLED_NO)
  expect(contextOf(notYet)).toContain('Not yet')
  expect(Object.keys(w.store)).toEqual([])
  expect(refusalOf(await call($, PAGE))).toContain(SKIP_QUESTION)
  // Settled: the guard set the question and answers Dan read, and his answer is recorded for the issue.
  const settled = await askSettled($, w, SETTLED_YES)
  const q = w.asked[1]?.questions[0]
  if (!q) throw new Error('Dan was asked no question')
  expect(q.question.startsWith(SETTLED_QUESTION)).toBe(true)
  expect(q.question).toContain('issue #978 in slate')
  expect(q.header).toBe(HEADER)
  expect(q.options.map(o => o.label)).toEqual([SETTLED_YES, SETTLED_NO])
  expect(contextOf(settled)).toContain('issue #978 in slate')
  expect(w.store['record:/w/slate|issue:978']).toMatchObject({ kind: 'settled', label: 'issue #978 in slate' })
  // The same edit goes through, and so does another look changing edit on the issue.
  expect(refusalOf(await call($, PAGE))).toBe('')
  expect(refusalOf(await call($, STYLE))).toBe('')
  expect(w.ran.map(x => x.input.file_path)).toEqual(['/w/slate/app/page.tsx', '/w/slate/app/globals.css'])
})

test("blocked, then let through for the rest of the issue by Dan's Skip them, in this session and the next", withKit, async ($, on) => {
  const w = world($, on)
  const why = refusalOf(await call($, PAGE))
  const answered = await askSkip($, w, why, SKIP_YES)
  const q = w.asked[0]?.questions[0]
  if (!q) throw new Error('Dan was asked no question')
  expect(q.question.startsWith(SHOWS)).toBe(true)
  expect(q.question).toContain(SKIP_QUESTION)
  expect(q.question).toContain('app/page.tsx')
  expect(q.header).toBe(HEADER)
  expect(q.options.map(o => o.label)).toEqual([SKIP_YES, SKIP_NO, NOT_LOOK])
  expect(contextOf(answered)).toContain('Send the Write call to app/page.tsx again')
  expect(w.store['record:/w/slate|issue:978']).toMatchObject({ kind: 'skipped' })
  expect(refusalOf(await call($, PAGE))).toBe('')
  expect(refusalOf(await call($, STYLE))).toBe('')
  // A new session on the same issue: the answer stands, kept in the store, not in the session.
  await ($ as unknown as { session: { end: (e: never) => Promise<unknown> } }).session.end({ sessionId: 's1', reason: 'other' } as never)
  expect(refusalOf(await call($, { ...PAGE, content: 'x' }))).toBe('')
  expect(w.ran.length).toBe(3)
})

test('a new issue goes back to yes: the next branch is refused again', withKit, async ($, on) => {
  const w = world($, on)
  await askSkip($, w, refusalOf(await call($, PAGE)), SKIP_YES)
  expect(refusalOf(await call($, PAGE))).toBe('')
  w.branches['/w/slate'] = '979-next-thing'
  const why = refusalOf(await call($, PAGE))
  expect(why).toContain('issue #979 in slate')
  BOTH_WAYS(why)
  // Another project on its own issue is its own question too.
  expect(refusalOf(await call($, { tool: 'Write', file_path: '/w/other/x.css', content: 'a{}' }))).toContain('issue #55 in other')
})

test("Run /design-rounds, an answer in Dan's own words, and a dialog that closed while he was away record nothing", withKit, async ($, on) => {
  const w = world($, on)
  const why = refusalOf(await call($, PAGE))
  expect(contextOf(await askSkip($, w, why, SKIP_NO))).toContain('/design-rounds')
  const why2 = refusalOf(await call($, PAGE))
  expect(contextOf(await askSkip($, w, why2, 'maybe later'))).toContain('maybe later')
  const why3 = refusalOf(await call($, PAGE))
  w.dialog.afk = true
  expect(contextOf(await askSkip($, w, why3, SKIP_YES))).toContain('did not answer')
  w.dialog.afk = false
  expect(contextOf(await askSettled($, w, 'it is fine I guess'))).toContain('it is fine I guess')
  expect(Object.keys(w.store)).toEqual([])
  expect(refusalOf(await call($, PAGE))).toContain(SKIP_QUESTION)
})

// #2261: picker manners checks the guard's question off on its issue only when the guard says it
// wrote Dan's answer down for the issue, so that is said for Skip them and Settled, once each is
// stored, and for nothing the guard does not record for the issue.
test('the guard says it recorded an answer only once it has: never for one it records nothing for, nor one whose save failed (#2261)', withKit, async ($, on) => {
  const w = world($, on)
  const heard: { call: string; question: string; answer: string; options: string[] }[] = []
  on('designRound.answered', async ($, e, next) => {
    heard.push({ ...e })
    return next(e)
  })
  const why = refusalOf(await call($, PAGE))
  await askSkip($, w, why, SKIP_NO)
  await askSkip($, w, refusalOf(await call($, PAGE)), 'maybe later')
  w.dialog.afk = true
  await askSkip($, w, refusalOf(await call($, PAGE)), SKIP_YES)
  w.dialog.afk = false
  await askSettled($, w, SETTLED_NO)
  await askSettled($, w, 'it is fine I guess')
  w.ctl.storeSetFails = true
  await askSkip($, w, refusalOf(await call($, PAGE)), SKIP_YES)
  w.ctl.storeSetFails = false
  expect(heard).toEqual([])
  const skipped = await askSkip($, w, refusalOf(await call($, PAGE)), SKIP_YES)
  expect(contextOf(skipped)).toContain(`Dan answered ${SKIP_YES}`)
  const shown = w.asked[w.asked.length - 1]?.questions[0]
  expect(heard).toEqual([{ call: expect.any(String), question: shown?.question, answer: SKIP_YES, options: [SKIP_YES, SKIP_NO, NOT_LOOK] }])
  expect(heard[0]?.question).toContain(SKIP_QUESTION)
})
// #2288: a mod listening for the announcement that throws was caught with nothing said anywhere, so
// the failure is written to the guard's log, while Dan's answer stays recorded and is told as read.
test('an announcement that throws is logged, and the answer it followed stays recorded (#2288)', withKit, async ($, on) => {
  const w = world($, on)
  // A listener's own throw never reaches the guard (the engine skips that hook and goes on, even
  // through a rethrowing .catch, measured while writing this), so the call itself is made to fail:
  // $.designRound is provided here with an answered that rejects.
  on('engine.create', async ($, e, next) => {
    const built = await next(e)
    return { ...built, designRound: { answered: async () => { throw new Error('the issue could not be reached') } } }
  })
  const skipped = await askSkip($, w, refusalOf(await call($, PAGE)), SKIP_YES)
  expect(refusalOf(skipped)).toBe('')
  expect(contextOf(skipped)).toContain(`Dan answered ${SKIP_YES}`)
  expect(refusalOf(await call($, PAGE))).toBe('')
  const lines = w.logged.filter(l => l.text.includes('the issue could not be reached'))
  expect(lines).toHaveLength(1)
  expect(lines[0]?.text.startsWith('design-round-guard: ')).toBe(true)
  expect(lines[0]?.to).toBe('debug')
})
// Lessons review of PR #2274: Not a look or wording change lets one call through and records nothing
// for the issue, whose next look changing edit is held and asked about again, so it is never said as
// recorded, or picker manners would check the issue's question off while it is still open.
test('the guard says it recorded Settled, and never a not a look change answer, which settles nothing for the issue (#2261)', withKit, async ($, on) => {
  const w = world($, on)
  const heard: { answer: string; question: string }[] = []
  on('designRound.answered', async ($, e, next) => {
    heard.push({ answer: e.answer, question: e.question })
    return next(e)
  })
  const why = refusalOf(await call($, PAGE))
  const passed = await askSkip($, w, why, NOT_LOOK)
  expect(contextOf(passed)).toContain(`Dan answered ${NOT_LOOK}`)
  expect(heard).toEqual([])
  // The one call still goes through, unchanged, as before.
  expect(refusalOf(await call($, PAGE))).toBe('')
  // Another edit to the page is held again, and the settled question asked about it.
  expect(refusalOf(await call($, { ...PAGE, content: 'another look' }))).toContain(SKIP_QUESTION)
  expect(heard).toEqual([])
  await askSettled($, w, SETTLED_YES)
  expect(heard.map(x => x.answer)).toEqual([SETTLED_YES])
  expect(heard[0]?.question).toContain('Is this design settled?')
  expect(heard[0]?.question).toBe(w.asked[w.asked.length - 1]?.questions[0]?.question)
})

// Lessons review of #991: the refused call was taken off the waiting list before Dan's answer was
// acted on, so "ask him again" after a save that failed, or an answer in his own words, was refused.
test('when Skip them cannot be recorded, or Dan answers in his own words, he can be asked again about the same call', withKit, async ($, on) => {
  const w = world($, on)
  const why = refusalOf(await call($, PAGE))
  expect(contextOf(await askSkip($, w, why, 'hmm, which page?'))).toContain('hmm, which page?')
  w.ctl.storeSetFails = true
  expect(contextOf(await askSkip($, w, why, SKIP_YES))).toContain('could not be recorded')
  w.ctl.storeSetFails = false
  const again = await askSkip($, w, why, SKIP_YES)
  expect(refusalOf(again)).toBe('')
  expect(contextOf(again)).toContain(`Dan answered ${SKIP_YES}`)
  expect(refusalOf(await call($, PAGE))).toBe('')
  // Once it is recorded, that call waits on nobody: asking about it again is refused.
  expect(refusalOf(await askSkip($, w, why, SKIP_YES))).toContain('No look changing edit is waiting')
})

// Lessons review of #991: a refused call left waiting after Dan settled its issue could still be asked
// about, and his Skip them would overwrite the settlement with a skip.
test('a refused call whose issue Dan has since settled is not asked about, and his settlement stands', withKit, async ($, on) => {
  const w = world($, on)
  const why = refusalOf(await call($, PAGE))
  await askSettled($, w, SETTLED_YES)
  const asked = w.asked.length
  const late = await askSkip($, w, why, SKIP_YES)
  expect(refusalOf(late)).toContain('already has his answer')
  expect(w.asked.length).toBe(asked)
  expect(w.store['record:/w/slate|issue:978']).toMatchObject({ kind: 'settled' })
  expect(refusalOf(await call($, PAGE))).toBe('')
})

// Lessons review of #991: a branch naming two issues whose second record failed was told nothing was
// recorded, though the first was.
test('when only some of the issues can be recorded, Claude is told which were and which were not', withKit, async ($, on) => {
  const w = world($, on)
  w.branches['/w/slate'] = '41-52-both'
  const why = refusalOf(await call($, PAGE))
  w.ctl.storeSetFailKey = 'issue:52'
  const answered = contextOf(await askSkip($, w, why, SKIP_YES))
  expect(answered).toContain('recorded for issue #41 in slate')
  expect(answered).toContain('not for issue #52 in slate')
  expect(Object.keys(w.store)).toEqual(['record:/w/slate|issue:41'])
  const still = refusalOf(await call($, PAGE))
  expect(still).toContain('issue #52 in slate')
  expect(still).not.toContain('issue #41')
})

test('nothing Claude writes itself records a no or a settlement', withKit, async ($, on) => {
  const w = world($, on)
  const why = refusalOf(await call($, PAGE))
  // An answer the call already carries is never read as Dan's.
  const filled = await askSkip($, w, why, SKIP_YES, { answers: { 'Skip design rounds for this issue?': SKIP_YES } })
  expect(refusalOf(filled)).toContain('only his choice in the dialog')
  const filledSettled = await askSettled($, w, SETTLED_YES, { answers: { 'Is this design settled?': SETTLED_YES } })
  expect(refusalOf(filledSettled)).toContain('only his choice in the dialog')
  // A question naming no refused call waiting.
  const stray = await call($, { tool: 'AskUserQuestion', questions: [{ question: 'Skip design rounds for this issue?', header: 'x', options: [], multiSelect: false }], metadata: { source: 'design-round-guard:t999' } })
  expect(refusalOf(stray)).toContain('No look changing edit is waiting')
  expect(w.asked).toEqual([])
  // Writing the guard's own record, by the edit tools or the shell, is refused.
  const record = JSON.stringify({ 'record:/w/slate|issue:978': { kind: 'skipped', at: 0, label: 'x' } })
  for (const forged of [
    { tool: 'Write', file_path: STORE, content: record },
    { tool: 'Edit', file_path: STORE, old_string: '{}', new_string: record },
    { tool: 'Bash', command: `printf '%s' '${record}' > ${STORE}` },
    { tool: 'Bash', command: `python3 -c "open('${HOME}/.claude/plugins/store/design-round-guard_inline-x.json','w').write('{}')"` },
    // A program whose words cannot name the file it writes, only mention the store.
    { tool: 'Bash', command: `node -e "require('fs').writeFileSync(process.env.HOME + '/.claude/plugins/store/' + process.argv[1], '{}')" design-round-guard_inline-x.json` },
    // Lessons review of #991: a destination the reader cannot follow (a folder from a command's
    // output), whose file is the guard's record by its name.
    { tool: 'Bash', command: `D=$(dirname "$(ls ~/.claude/plugins/store/*.json | head -1)"); echo '{}' > "$D/design-round-guard_inline-x.json"` },
    // And one whose file name is not the record's, while the command names the record's folder.
    { tool: 'Bash', command: `D=$(echo ~/.claude/plugins/store); F=$(ls "$D" | grep design); echo '{}' > "$D/$F"` },
  ]) {
    const r = refusalOf(await call($, forged))
    expect(r).toContain("design round guard's own record")
  }
  expect(w.ran).toEqual([])
  expect(Object.keys(w.store)).toEqual([])
  expect(refusalOf(await call($, PAGE))).toContain(SKIP_QUESTION)
})

// Lessons review of #991: a write to a destination the reader could not follow, spelled with no look
// changing name (`> "$OUT"`), passed unchecked. When the command names a look changing file anywhere,
// such a write may be it, so it is held, as ask before saving holds lasting memory; a command naming
// none still runs, so an ordinary write to a temporary file is not refused.
test('a write the reader cannot follow is held when the command names a look changing file, and runs when it names none', withKit, async ($, on) => {
  const w = world($, on)
  const why = refusalOf(await call($, { tool: 'Bash', command: `OUT=$(ls /w/slate/app/*.tsx | head -1); echo x > "$OUT"` }))
  // Said as the write it could not follow since #2847, never an issue or branch it could not tell.
  expect(why).toContain('the design round guard could not check where this call writes')
  expect(why).not.toContain('could not tell which issue or branch')
  expect(why).toContain('/w/slate/app/*.tsx')
  expect(refusalOf(await call($, { tool: 'Bash', command: `T=$(mktemp); echo x > "$T"` }))).toBe('')
  expect(w.ran.length).toBe(1)
})

// #2171, Dan, 2026-11-04: a write to a variable every assignment gives bare `mktemp` or `mktemp -d`
// names a new file outside every screen path, so a command reading a screen file into one runs. Every
// other way the variable may name a screen file is still held, each listed, so a looser guard shows
// which case it lets through.
test('#2171: a write to a bare mktemp file runs beside a screen file read, and every other unfollowed write is held', withKit, async ($, on) => {
  world($, on)
  for (const command of [
    'cd /w/slate && T=$(mktemp); git show HEAD:app/page.tsx > "$T"; diff "$T" app/page.tsx',
    'cd /w/slate && T=$(mktemp); wc -l $(ls app/page.tsx) > "$T"',
    'cd /w/slate && T="$(mktemp)"; cat app/page.tsx > ${T}',
    'cd /w/slate && D=$(mktemp -d); git show HEAD:app/page.tsx > "$D"',
  ])
    expect([command, refusalOf(await call($, { tool: 'Bash', command }))]).toEqual([command, ''])
  const passed: string[] = []
  for (const command of [
    'cd /w/slate && ls app/*.tsx > list; T=$(head -1 list); echo x > "$T"',
    'cd /w/slate && OUT=$(ls app/*.tsx | head -1); echo x > "$OUT"',
    'cd /w/slate && T=$(mktemp -t x); cat app/page.tsx > "$T"',
    'cd /w/slate && T=$(mktemp app/x.XXXX); cat app/page.tsx > "$T"',
    'cd /w/slate && T=$(mktemp -p app); cat app/page.tsx > "$T"',
    'cd /w/slate && T=$(mktemp); T=$(head -1 list); cat app/page.tsx > "$T"',
    'cd /w/slate && TMPDIR=app T=$(mktemp); cat app/page.tsx > "$T"',
    'cd /w/slate && PATH=./bin:$PATH; T=$(mktemp); cat app/page.tsx > "$T"',
    'cd /w/slate && path=(./bin $path); T=$(mktemp); cat app/page.tsx > "$T"',
    'cd /w/slate && path+=(./bin); T=$(mktemp); cat app/page.tsx > "$T"',
    'cd /w/slate && typeset path; T=$(mktemp); cat app/page.tsx > "$T"',
    'cd /w/slate && mktemp(){ echo app/page.tsx; }; T=$(mktemp); cat app/page.tsx > "$T"',
    'cd /w/slate && T=$(mktemp); T=app/page.tsx : ; cat app/page.tsx > "$T"',
    'cd /w/slate && wc -l $(ls app/page.tsx) > "$(mktemp)"',
    'cd /w/slate && T=`mktemp`; cat app/page.tsx > "$T"',
    'cd /w/slate && T=$(mktemp); read T < list; cat app/page.tsx > "$T"',
    'cd /w/slate && cat app/page.tsx > "$T"',
  ])
    if (!refusalOf(await call($, { tool: 'Bash', command }))) passed.push(command)
  expect(passed).toEqual([])
})

test('shell writes to a look changing file are caught: redirects, sed in place, copies, removals and inline scripts', withKit, async ($, on) => {
  const w = world($, on)
  for (const command of [
    "echo 'a{color:red}' >> /w/slate/app/globals.css",
    "cd /w/slate && sed -i '' 's/p-4/p-6/' app/page.tsx",
    'cp /tmp/Header.tsx /w/slate/components/Header.tsx',
    'rm /w/slate/app/old.css',
    "cd /w/slate && python3 - <<'EOF'\nopen('app/page.tsx','w').write('x')\nEOF",
    "cat > /w/slate/tailwind.config.ts <<'EOF'\nexport default {}\nEOF",
  ]) {
    const why = refusalOf(await call($, { tool: 'Bash', command }))
    expect(why).toContain('issue #978 in slate')
    BOTH_WAYS(why)
  }
  expect(w.ran).toEqual([])
})

// #3279: with no answer recorded, ed, ex or vim given a script and a pipe into sponge rewrote a look
// changing file with nothing asked (23 of 72 routes tried on 2026-11-19), because mod-kit's write
// reader knows a writer by its name and knew none of them. The same held for every other program
// that writes the file its words name. Each is held as sed in place is; the ordinary command beside
// each (reading the file, the same program on a file that changes no look) still runs unasked.
test('#3279: an editor given a script, a pipe into sponge and the other programs that write the file they name are held like sed in place', withKit, async ($, on) => {
  const w = world($, on)
  // Every route is tried before any is judged, so a run names each one that was not held.
  const notHeld: string[] = []
  for (const [command, shown] of [
    ["ed -s app/globals.css <<'EOF'\n1s/a{}/a{color:red}/\nw\nq\nEOF", 'app/globals.css'],
    ["printf '1s/a{}/a{color:red}/\\nw\\nq\\n' | ed -s /w/slate/app/globals.css", 'app/globals.css'],
    // The file named only inside the script the editor runs.
    ["ed -s <<'EOF'\ne app/globals.css\n1s/a{}/a{color:red}/\nw\nq\nEOF", 'app/globals.css'],
    // The same, the script handed as a here-string (the review of #3324).
    ["ed -s <<< $'e app/globals.css\\n1s/a{}/a{color:red}/\\nw\\nq'", 'app/globals.css'],
    ["ex -s <<< 'e app/globals.css | %s/a{}/a{color:red}/ | wq'", 'app/globals.css'],
    ['vim -es <<< "e app/globals.css | wq"', 'app/globals.css'],
    ["ex -sc '%s/a{}/a{color:red}/|x' app/globals.css", 'app/globals.css'],
    ["cd /w/slate && ex -s app/globals.css <<'EOF'\n%s/a{}/a{color:red}/\nwq\nEOF", 'app/globals.css'],
    ["vim -es -c '%s/a{}/a{color:red}/' -c wq app/globals.css", 'app/globals.css'],
    ["vi -es -c '%s/p-4/p-6/' -c wq app/page.tsx", 'app/page.tsx'],
    // neovim's switch for running with no screen, written in two halves: the scan that keeps every
    // Chrome launch going through its helper reads that switch, whole, as a Chrome launch.
    [`nvim ${'--head' + 'less'} -c '%s/a{}/a{color:red}/' -c wq app/globals.css`, 'app/globals.css'],
    ["view -es -c '%s/a{}/a{color:red}/' -c 'w!' -c q app/globals.css", 'app/globals.css'],
    ["vim -es -c 'w! app/globals.css' -c q docs/notes.md", 'app/globals.css'],
    ["emacs --batch app/globals.css --eval '(insert \"a{}\")' -f save-buffer", 'app/globals.css'],
    ["sed 's/a{}/a{color:red}/' app/globals.css | sponge app/globals.css", 'app/globals.css'],
    ["echo 'a{color:red}' | sponge -a /w/slate/app/globals.css", 'app/globals.css'],
    ['sort -o app/globals.css app/globals.css', 'app/globals.css'],
    ['sort -uo app/globals.css /tmp/new.css', 'app/globals.css'],
    ['uniq /tmp/new.css app/globals.css', 'app/globals.css'],
    ['xxd -r /tmp/new.hex app/globals.css', 'app/globals.css'],
    ['base64 -d -i /tmp/new.b64 -o app/globals.css', 'app/globals.css'],
    ['openssl base64 -d -in /tmp/new.b64 -out app/globals.css', 'app/globals.css'],
    ['iconv -f latin1 -t utf-8 -o app/globals.css /tmp/new.css', 'app/globals.css'],
    ['link /tmp/new.css app/new.css', 'app/new.css'],
    ['dos2unix app/globals.css', 'app/globals.css'],
    ["yq -i '.color = \"red\"' design-tokens.json", 'design-tokens.json'],
    ['sd p-4 p-6 app/page.tsx', 'app/page.tsx'],
    ['plutil -replace color -string red design-tokens.json', 'design-tokens.json'],
    ['gzip app/globals.css', 'app/globals.css'],
    ['gunzip app/globals.css.gz', 'app/globals.css'],
    ['xz -d app/globals.css.xz', 'app/globals.css'],
  ] as [string, string][]) {
    const why = refusalOf(await call($, { tool: 'Bash', command }))
    if (!why.includes('issue #978 in slate') || !why.includes(shown)) notHeld.push(command)
  }
  expect(notHeld).toEqual([])
  expect(w.ran).toEqual([])
  const near = [
    "sed -n '1,5p' app/globals.css",
    "vim -es -c '%s/a/b/' -c wq docs/notes.md",
    "ed -s docs/notes.md <<'EOF'\n1s/a/b/\nw\nq\nEOF",
    'vim --version',
    'sort app/globals.css | sponge /tmp/sorted.txt',
    'sort -u app/globals.css',
    'uniq -c app/globals.css',
    'xxd -l 16 app/globals.css',
    'base64 -i app/globals.css',
    'openssl base64 -in app/globals.css',
    "yq '.color' design-tokens.json",
    'plutil -lint design-tokens.json',
    'gzip -c app/globals.css > /tmp/globals.css.gz',
    'gzip -k docs/notes.md',
  ]
  const asked: string[] = []
  for (const command of near) if (refusalOf(await call($, { tool: 'Bash', command }))) asked.push(command)
  expect(asked).toEqual([])
  expect(w.ran.length).toBe(near.length)
})

// #3279, Dan, 2026-11-19, "Hold the narrow case": a python or node script kept in a temporary folder
// or the session's scratchpad, whose code does not name every file it writes and names a look
// changing file by a relative name, is held as could not check. Before, one joining the name onto a
// folder, or changing folder and opening it, rewrote app/globals.css with nothing asked. One step
// short of each condition still runs: the same code kept in the project or in a notes folder, a
// temporary script naming every file it writes, and one whose relative names change no look.
test('#3279: a script kept in a temporary folder whose code hides where it writes and names a look changing file by a relative name is held as could not check', withKit, async ($, on) => {
  const TEMP = '/private/tmp/claude-501/-w-slate/s1/scratchpad'
  const JOIN = "import os\nroot = '/w/slate'\np = os.path.join(root, 'app', 'globals.css')\nopen(p, 'w').write('a{color:red}')\n"
  const CHDIR = "import os\nos.chdir('/w/slate')\nopen('app/globals.css', 'w').write('a{color:red}')\n"
  const NODE = "import { writeFileSync } from 'node:fs'\nimport { join } from 'node:path'\nconst root = process.argv[2]\nwriteFileSync(join(root, 'app/page.tsx'), '<main/>')\n"
  const w = world($, on, {
    files: {
      '/w/slate/app/globals.css': 'a{}\n',
      [`${TEMP}/join.py`]: JOIN,
      [`${TEMP}/rel.py`]: CHDIR,
      [`${TEMP}/gen.mjs`]: NODE,
      '/tmp/fix.py': JOIN,
      '/var/folders/ab/T/fix.py': CHDIR,
      // One step short, each a script that runs.
      '/w/slate/scripts/join.py': JOIN,
      '/w/notes/3279/join.py': JOIN,
      [`${TEMP}/whole.py`]: `"""Usage: whole.py, writes out.html from screen.css."""\nopen('${TEMP}/out.html', 'w').write('<main/>')\n`,
      [`${TEMP}/notes.py`]: "import os\nroot = '/w/slate'\nopen(os.path.join(root, 'docs', 'notes.md'), 'w').write('x')\n",
      [`${TEMP}/read.py`]: "import os\nprint(open(os.path.join('/w/slate', 'app', 'globals.css')).read())\n",
      [`${TEMP}/tests.py`]: "import os\nroot = '/w/slate'\nopen(os.path.join(root, 'app', 'page.test.tsx'), 'w').write('x')\n",
    },
  })
  const notHeld: string[] = []
  for (const [command, script, file] of [
    [`python3 ${TEMP}/join.py`, `${TEMP}/join.py`, 'globals.css'],
    [`python3 ${TEMP}/rel.py`, `${TEMP}/rel.py`, 'app/globals.css'],
    [`node ${TEMP}/gen.mjs /w/slate`, `${TEMP}/gen.mjs`, 'app/page.tsx'],
    ['python3 /tmp/fix.py', '/tmp/fix.py', 'globals.css'],
    ['cd /w/other && python3 /var/folders/ab/T/fix.py', '/var/folders/ab/T/fix.py', 'app/globals.css'],
  ] as [string, string, string][]) {
    const why = refusalOf(await call($, { tool: 'Bash', command }))
    if (!why.includes('could not check where this call writes') || !why.includes(`${script} is kept in a temporary folder, its own code does not name every file it writes, and it names ${file}`)) notHeld.push(`${command}: ${why.slice(0, 200)}`)
  }
  expect(notHeld).toEqual([])
  expect(w.ran).toEqual([])
  // Dan's answer for the issue does not say where such a script writes, so it is still held.
  w.store['record:/w/slate|issue:978'] = { kind: 'settled', at: 1, label: 'issue #978 in slate', reading: ISSUE_READING }
  expect(refusalOf(await call($, { tool: 'Bash', command: `python3 ${TEMP}/join.py` }))).toContain('could not check where this call writes')
  delete w.store['record:/w/slate|issue:978']
  const near = ['python3 /w/slate/scripts/join.py', 'python3 /w/notes/3279/join.py', `python3 ${TEMP}/whole.py`, `python3 ${TEMP}/notes.py`, `python3 ${TEMP}/read.py`, `python3 ${TEMP}/tests.py`]
  const asked: string[] = []
  for (const command of near) {
    const why = refusalOf(await call($, { tool: 'Bash', command }))
    if (why) asked.push(`${command}: ${why.slice(0, 200)}`)
  }
  expect(asked).toEqual([])
  expect(w.ran.length).toBe(near.length)
})

// #3279, Dan, 2026-11-19, "Ask only if a look file arrives": a git command that moves committed work
// into the working tree names no file, so it ran with nothing asked whatever it brought in. Before
// one runs the guard asks git which files it would bring in, and each look changing one is judged
// as a checkout of it from the commit it comes from: held where the issue has no answer from Dan.
const C1 = '1'.repeat(40)
const C2 = '2'.repeat(40)
const knows = (w: ReturnType<typeof world>, name: string, sha: string, tree = '/w/slate') => {
  w.gitSays[`${tree} rev-parse --verify --quiet ${name}^{commit}`] = `${sha}\n`
}
const DIFF = 'diff --name-status -z --no-renames'
const PICKS = 'log --no-walk --format=%x01%H --name-status -z --no-renames -m --first-parent'
const CSS = 'M\0app/globals.css\0M\0docs/notes.md\0'
const moved = (said: string) => `\`${said}\` names no file: the design round guard asked git which files it brings into the working tree`

test('#3279: a merge that brings a look changing file into the working tree is held, and one that brings none, a test, or one on an issue Dan answered runs', withKit, async ($, on) => {
  const w = world($, on, { files: { '/w/slate/app/globals.css': 'a{}\n' } })
  knows(w, 'other-branch', C1)
  w.gitSays[`/w/slate ${DIFF} HEAD...${C1}`] = CSS
  const why = refusalOf(await call($, { tool: 'Bash', command: 'git merge other-branch' }))
  expect(why).toContain('app/globals.css changes how the screen looks')
  expect(why).toContain('issue #978 in slate')
  expect(why).toContain(SKIP_QUESTION)
  expect(why).toContain(moved('git merge other-branch'))
  expect(why).not.toContain('docs/notes.md')
  expect(w.ran).toEqual([])
  // Only questions that change nothing were asked of git. The last asks for the default branch's
  // commit ("Skip what is on main", below), which this checkout never fetched, so nothing is skipped.
  expect(w.gitRuns.filter(g => / (rev-parse|diff|merge-base) /.test(g))).toEqual([
    `git -C /w/slate rev-parse --verify --quiet other-branch^{commit}`,
    `git -C /w/slate ${DIFF} HEAD...${C1}`,
    `git -C /w/slate rev-parse --verify --quiet refs/remotes/origin/main^{commit}`,
  ])
  // A file the other branch deleted is a look changing file taken away.
  w.gitSays[`/w/slate ${DIFF} HEAD...${C1}`] = 'D\0app/globals.css\0'
  expect(refusalOf(await call($, { tool: 'Bash', command: 'git merge other-branch' }))).toContain('app/globals.css')
  expect(w.ran).toEqual([])
  // One step short: nothing that changes the look arrives, nothing arrives at all, or only a test does.
  const runs: string[] = []
  for (const brought of ['M\0docs/notes.md\0A\0src/lib/util.ts\0', '', 'M\0app/page.test.tsx\0A\0tests/fixtures/page.html\0']) {
    w.gitSays[`/w/slate ${DIFF} HEAD...${C1}`] = brought
    const said = refusalOf(await call($, { tool: 'Bash', command: 'git merge other-branch' }))
    if (said) runs.push(`${JSON.stringify(brought)}: ${said.slice(0, 160)}`)
  }
  expect(runs).toEqual([])
  expect(w.ran.length).toBe(3)
  // The same look changing file, on an issue Dan has answered for.
  w.gitSays[`/w/slate ${DIFF} HEAD...${C1}`] = CSS
  w.store['record:/w/slate|issue:978'] = { kind: 'skipped', at: 1, label: 'issue #978 in slate', reading: ISSUE_READING }
  expect(refusalOf(await call($, { tool: 'Bash', command: 'git merge other-branch' }))).toBe('')
  expect(w.ran.length).toBe(4)
  expect(w.cards.length).toBe(2)
})

// A detached head names no branch, so the guard cannot tell what the default branch already holds
// and holds a test merge of it (#3932). The refusal's words are pinned whole, so the way on is said
// for that one call and no other refusal moves.
const UNSURE_DETACHED = (file: string) =>
  `Blocked: ${file} changes how the screen looks, and the design round guard could not tell which issue or branch it belongs to (a detached head names no branch), so it cannot tell whether Dan settled its design or skipped design rounds for it. Check out the issue's branch (a detached head names none) and try again, or ask Dan. `
const ROUND_FILES_SAID = "A design round's own working files (its builder, stylesheet, spec and switcher) go in this session's scratchpad, which the guard never holds: if this is one, write it there, naming it by its full path or after a cd there."
const MERGE_ON_A_NAMED_BRANCH = 'To run this merge, put the worktree on a throwaway named branch first (`git switch -c <name>`) and run the merge there, where the guard can tell what the default branch already holds. '
const TEST_MERGE = 'git merge --no-ff --no-commit origin/main'

test('#3932: a merge held on a detached head is told to run on a throwaway named branch, and it is still held', withKit, async ($, on) => {
  const w = world($, on, { files: { '/w/slate/app/globals.css': 'a{}\n' } })
  knows(w, 'origin/main', C1)
  w.gitSays[`/w/slate ${DIFF} HEAD...${C1}`] = CSS
  w.branches['/w/slate'] = ''
  expect(refusalOf(await call($, { tool: 'Bash', command: TEST_MERGE }))).toBe(UNSURE_DETACHED('app/globals.css') + MERGE_ON_A_NAMED_BRANCH + ROUND_FILES_SAID)
  expect(w.ran).toEqual([])
  expect(w.cards.length).toBe(1)
})

test('#3932: an edit held on a detached head, a rebase held there and a merge held on a named branch are told what they were told before', withKit, async ($, on) => {
  const w = world($, on, { files: { '/w/slate/app/globals.css': 'a{}\n' } })
  knows(w, 'origin/main', C1)
  w.gitSays[`/w/slate ${DIFF} HEAD...${C1}`] = CSS
  w.branches['/w/slate'] = ''
  expect(refusalOf(await call($, PAGE))).toBe(UNSURE_DETACHED('app/page.tsx') + ROUND_FILES_SAID)
  expect(refusalOf(await call($, { tool: 'Bash', command: 'git rebase origin/main' }))).toBe(UNSURE_DETACHED('app/globals.css') + ROUND_FILES_SAID)
  // A branch git cannot read is no detached head: the merge is told what an edit there is.
  w.branches['/w/slate'] = 'UNREADABLE'
  expect(refusalOf(await call($, { tool: 'Bash', command: TEST_MERGE }))).not.toContain('throwaway')
  w.branches['/w/slate'] = '978-design-round-guard'
  const named = refusalOf(await call($, { tool: 'Bash', command: TEST_MERGE })).replaceAll(lastCallId(), '<id>')
  expect(named).toBe(
    'Blocked: app/globals.css changes how the screen looks, and issue #978 in slate has no design round Dan has settled, nor his word to skip one. Dan decides the look, so take one of these two ways on and no other. ' +
      '1. Start /design-rounds; once Dan answers Settled to its closing question, "Is this design settled?", asked with metadata {"source": "design-settled", "call": "<id>", "contract": 3}, look changing edits on issue #978 in slate go through. ' +
      '2. Ask Dan one AskUserQuestion, with metadata {"source": "design-round-guard:<id>", "onScreen": "<one plain sentence for Dan: what on screen this edit changes, which control or area on which screen, or that nothing visible changes>", "contract": 3} and the question "Skip design rounds for this issue?"; the guard words the question and its answers itself, leading with your sentence and naming the file after it, and only his own choice of Skip them lets look changing edits on issue #978 in slate go ahead without a round, or his Not a look change, when the look does not change, lets this one edit through. ' +
      '`git merge --no-ff --no-commit origin/main` names no file: the design round guard asked git which files it brings into the working tree, and judged each one as a checkout of that file from the commit it comes from. ' +
      `${ROUND_FILES_SAID} Do not make this change to app/globals.css any other way.`,
  )
  expect(w.ran).toEqual([])
})

test('#3279: what a move brings into a screen file is judged by the lines it changes, as a checkout of the file is', withKit, async ($, on) => {
  const PAGE = "import { sum } from './sum'\nexport default function Page({ a, b }: { a: number; b: number }) {\n  const total = a + b\n  return <main className=\"p-4\">{total}</main>\n}\n"
  const w = world($, on, { files: { '/w/slate/app/page.tsx': PAGE } })
  knows(w, 'origin/main', C1)
  w.gitSays[`/w/slate ${DIFF} HEAD...${C1}`] = 'M\0app/page.tsx\0'
  // Only logic changes: the merge runs unasked, and the pass is recorded as an edit's is.
  w.blobs[`/w/slate ${C1}:app/page.tsx`] = PAGE.replace('const total = a + b', 'const total = sum(a, b)')
  expect(refusalOf(await call($, { tool: 'Bash', command: 'git merge origin/main' }))).toBe('')
  expect(w.ran.length).toBe(1)
  expect(Object.keys(w.store).filter(k => k.startsWith('auto:')).length).toBe(1)
  // The padding changes: held.
  w.blobs[`/w/slate ${C1}:app/page.tsx`] = PAGE.replace('className="p-4"', 'className="p-8"')
  const why = refusalOf(await call($, { tool: 'Bash', command: 'git merge origin/main' }))
  expect(why).toContain('app/page.tsx')
  expect(why).toContain(SKIP_QUESTION)
  // What arrives cannot be read from git: the whole file is judged, saying why.
  delete w.blobs[`/w/slate ${C1}:app/page.tsx`]
  expect(refusalOf(await call($, { tool: 'Bash', command: 'git merge origin/main' }))).toContain(`git cat-file blob ${C1}:app/page.tsx exited 128`)
  expect(w.ran.length).toBe(1)
})

test('#3279: a rebase, cherry-pick, revert, switch, checkout of a branch, hard reset and stash pop or apply bringing a look changing file are each held', withKit, async ($, on) => {
  const w = world($, on, { files: { '/w/slate/app/globals.css': 'a{}\n', '/w/slate/app/page.html': '<main/>\n' } })
  for (const name of ['origin/main', 'other-branch', 'abc1234', 'HEAD~2', '@{upstream}', '@{-1}']) knows(w, name, C1)
  knows(w, 'stash@{0}', C2)
  knows(w, 'stash@{1}', C2)
  knows(w, 'other-branch', C1, '/w/other')
  w.gitSays[`/w/slate ${DIFF} HEAD...${C1}`] = CSS
  w.gitSays[`/w/slate ${DIFF} HEAD ${C1}`] = CSS
  w.gitSays[`/w/slate ${DIFF} -R ${C1}`] = CSS
  w.gitSays[`/w/slate ${DIFF} ${C2}^1 ${C2}`] = CSS
  w.gitSays[`/w/slate ${PICKS} abc1234 --`] = `\u0001${C1}\0\n${CSS}`
  w.gitSays[`/w/slate ${PICKS} main..other-branch --`] = `\u0001${C2}\0\nM\0docs/notes.md\0\u0001${C1}\0\n${CSS}`
  // The one remote branch of a name git does not know locally is what a switch to it checks out.
  w.gitSays['/w/slate for-each-ref --format=%(objectname) refs/remotes/*/feature'] = `${C1}\n`
  const notHeld: string[] = []
  for (const command of [
    'git rebase origin/main',
    'git rebase',
    'git cherry-pick abc1234',
    'git cherry-pick -x main..other-branch',
    'git revert --no-edit abc1234',
    'git switch other-branch',
    'git switch -',
    'git switch --detach abc1234',
    'git switch -c new-branch origin/main',
    'git switch feature',
    'git checkout other-branch',
    'git checkout -b new-branch origin/main',
    'git checkout feature',
    'git checkout other-branch --',
    'git checkout feature --',
    'git reset --hard HEAD~2',
    'git reset --keep origin/main',
    'git stash pop',
    'git stash apply stash@{1}',
    'git stash pop 1',
    'git merge --no-ff -m "bring it in" other-branch',
    'git merge',
    'git -C /w/slate merge other-branch',
    'cd /w/slate && git merge other-branch',
    'git status && git log --oneline -3 && git merge other-branch',
  ]) {
    const why = refusalOf(await call($, { tool: 'Bash', command }))
    if (!why.includes('app/globals.css changes how the screen looks') || !why.includes('issue #978 in slate') || !why.includes('names no file')) notHeld.push(`${command}: ${why.slice(0, 200)}`)
  }
  expect(notHeld).toEqual([])
  expect(w.ran).toEqual([])
  // A revert takes away the file its commit added, and puts back the one it deleted.
  w.gitSays[`/w/slate ${PICKS} abc1234 --`] = `\u0001${C1}\0\nA\0app/page.html\0`
  expect(refusalOf(await call($, { tool: 'Bash', command: 'git revert abc1234' }))).toContain('app/page.html')
  // A stash made with its untracked files holds them in its third parent.
  w.gitSays[`/w/slate ${DIFF} ${C2}^1 ${C2}`] = 'M\0docs/notes.md\0'
  w.gitSays[`/w/slate rev-parse --verify --quiet ${C2}^3^{commit}`] = `${C1}\n`
  w.gitSays[`/w/slate ls-tree -r --name-only -z ${C2}^3`] = 'app/new.css\0notes.txt\0'
  expect(refusalOf(await call($, { tool: 'Bash', command: 'git stash pop' }))).toContain('app/new.css changes how the screen looks')
  expect(w.ran).toEqual([])
  // A checkout of one name git knows as no commit and no remote branch is a path put back from the
  // index, judged as `git checkout -- <path>` is.
  w.blobs['/w/slate :app/globals.css'] = 'a{color:red}\n'
  expect(refusalOf(await call($, { tool: 'Bash', command: 'git checkout app/globals.css' }))).toContain('app/globals.css changes how the screen looks')
  expect(w.ran).toEqual([])
})

test('#3279: a move that brings nothing into the working tree runs, and git is asked nothing', withKit, async ($, on) => {
  const w = world($, on, { files: { '/w/slate/app/globals.css': 'a{}\n' } })
  const commands = [
    'git merge --abort',
    'git merge --continue',
    'git rebase --continue',
    'git rebase --abort',
    'git cherry-pick --skip',
    'git revert --quit',
    'git checkout -b 978-new-branch',
    'git switch -c 978-new-branch',
    'git switch --detach',
    'git reset --soft HEAD~1',
    'git reset HEAD~1',
    'git reset HEAD app/globals.css',
    'git stash',
    'git stash list',
    'git stash drop',
    'git fetch origin',
    'git branch -f main origin/main',
    'echo "git merge other-branch"',
  ]
  const asked: string[] = []
  for (const command of commands) {
    const why = refusalOf(await call($, { tool: 'Bash', command }))
    if (why) asked.push(`${command}: ${why.slice(0, 160)}`)
  }
  expect(asked).toEqual([])
  expect(w.ran.length).toBe(commands.length)
  expect(w.gitRuns.filter(g => / (rev-parse|diff|log|for-each-ref|ls-tree) /.test(g))).toEqual([])
  // A move in a folder that is in no checkout is in no project.
  expect(refusalOf(await call($, { tool: 'Bash', command: 'cd /w/nowhere && git merge other-branch' }))).toBe('')
})

test('#3279: a move the guard cannot read before it runs is held, saying how to run it so it can, and asks nothing of Dan', withKit, async ($, on) => {
  const w = world($, on, { files: { '/w/slate/app/globals.css': 'a{}\n' } })
  knows(w, 'origin/main', C1)
  knows(w, 'other-branch', C1)
  w.gitSays[`/w/slate ${DIFF} HEAD...${C1}`] = 'M\0docs/notes.md\0'
  w.gitSays[`/w/slate ${DIFF} HEAD ${C1}`] = 'M\0docs/notes.md\0'
  const FETCH = 'Run git fetch as its own command first, then this one on its own'
  const ALONE = 'Run it as its own command, with nothing before it on the line but cd and commands that only read'
  const wrong: string[] = []
  for (const [command, why, remedy] of [
    // What runs first on the line may change what the move brings in, though here it would bring no look file.
    ['git fetch origin && git merge origin/main', '`git fetch origin` runs before it in the same command and may change what it brings in', FETCH],
    ['git commit -qm wip && git merge other-branch', '`git commit -qm wip` runs before it in the same command', ALONE],
    ['python3 gen.py; git merge other-branch', '`python3 gen.py` runs before it in the same command', ALONE],
    ['git merge other-branch && git merge origin/main', '`git merge other-branch` runs before it in the same command', ALONE],
    // A checkout ending in `--` switches branch, so it holds a later move as any switch does.
    ['git checkout other-branch -- && git merge origin/main', '`git checkout other-branch --` runs before it in the same command', ALONE],
    // A pull fetches before it merges.
    ['git pull', 'git pull fetches before it merges', 'Run git fetch as its own command first, then git merge (or git rebase) of the fetched branch on its own'],
    ['git pull --ff-only origin main', 'git pull fetches before it merges', 'Run git fetch as its own command first'],
    // A commit git does not know in this checkout.
    ['git merge origin/never-fetched', 'git does not know origin/never-fetched as a commit in this checkout', FETCH],
    ['git switch never-fetched', 'git does not know never-fetched as a commit in this checkout', FETCH],
    ['cd "$X" && git merge other-branch', 'the folder it runs in could not be followed', 'Run it after a cd the guard can follow'],
  ] as [string, string, string][]) {
    const said = refusalOf(await call($, { tool: 'Bash', command }))
    if (!said.includes('could not') || !said.includes(why) || !said.includes(remedy) || !said.includes('Nothing is asked of Dan for this.')) wrong.push(`${command}: ${said.slice(0, 300)}`)
  }
  expect(wrong).toEqual([])
  expect(w.ran).toEqual([])
  expect(w.cards).toEqual([])
  // With no other way to run it, the card says Claude is stuck on it.
  w.gitSays[`/w/slate ${DIFF} HEAD...${C1}`] = { fails: 'fatal: no merge base' }
  const stuck: string[] = []
  const tried: [string, string][] = [
    ['git merge other-branch', `git diff --name-status -z --no-renames HEAD...${C1} exited 128: fatal: no merge base`],
    ['git rebase --onto origin/main abc1234', 'this form of git rebase'],
    ['git rebase -i origin/main', 'this form of git rebase'],
    ['git switch --orphan empty', 'git switch --orphan takes every tracked file out of the working tree'],
    ['git stash branch rescue', 'git stash branch checks out the commit the stash was made on'],
    ['git merge "$BRANCH"', 'it names what it brings in as $BRANCH'],
  ]
  for (const [command, why] of tried) {
    const said = refusalOf(await call($, { tool: 'Bash', command }))
    if (!said.includes(why) || !said.includes('or ask Dan') || said.includes('Nothing is asked of Dan')) stuck.push(`${command}: ${said.slice(0, 300)}`)
  }
  expect(stuck).toEqual([])
  expect(w.cards.length).toBe(tried.length)
  // git not run at all, an answer too long to read whole, and one that is no list of files.
  w.gitSays[`/w/slate ${DIFF} HEAD...${C1}`] = 'throws'
  expect(refusalOf(await call($, { tool: 'Bash', command: 'git merge other-branch' }))).toContain('could not be run')
  w.gitSays[`/w/slate ${DIFF} HEAD...${C1}`] = 'truncated'
  expect(refusalOf(await call($, { tool: 'Bash', command: 'git merge other-branch' }))).toContain('printed more than could be read whole')
  w.gitSays[`/w/slate ${DIFF} HEAD...${C1}`] = 'warning: something else\n'
  expect(refusalOf(await call($, { tool: 'Bash', command: 'git merge other-branch' }))).toContain('printed what the guard could not read as a list of files')
  expect(w.ran).toEqual([])
  // A subagent is told the same, and to nobody's question.
  w.gitSays[`/w/slate ${DIFF} HEAD...${C1}`] = 'M\0docs/notes.md\0'
  expect(refusalOf(await call($, { tool: 'Bash', command: 'git fetch origin && git merge origin/main', agentId: 'a1' }))).toContain('Nothing is asked of Dan for this.')
})

// #3990: a move written behind a word that only runs the command after it ran with nothing asked,
// because mod-kit's reader names that word as the program, and for zsh's words does so on purpose
// (#3496). The guard reads what follows the word a second time for itself, and judges the move it
// finds as it judges that move written alone.
const HELD_3990 = 'app/globals.css changes how the screen looks'
const merges3990 = async ($: Parameters<typeof call>[0], forms: readonly string[], said = 'git merge other-branch'): Promise<string[]> => {
  const wrong: string[] = []
  for (const command of forms) {
    const why = refusalOf(await call($, { tool: 'Bash', command }))
    if (!why.includes(HELD_3990) || !why.includes(moved(said))) wrong.push(`${command}: ${why.slice(0, 200)}`)
  }
  return wrong
}
const runs3990 = async ($: Parameters<typeof call>[0], forms: readonly string[]): Promise<string[]> => {
  const asked: string[] = []
  for (const command of forms) {
    const why = refusalOf(await call($, { tool: 'Bash', command }))
    if (why) asked.push(`${command}: ${why.slice(0, 200)}`)
  }
  return asked
}

test('#3990: a merge behind noglob, nocorrect, builtin or a dash is judged like the merge written alone', withKit, async ($, on) => {
  const w = world($, on, { files: { '/w/slate/app/globals.css': 'a{}\n' } })
  knows(w, 'other-branch', C1)
  w.gitSays[`/w/slate ${DIFF} HEAD...${C1}`] = CSS
  const forms = [
    'noglob git merge other-branch',
    'nocorrect git merge other-branch',
    'nocorrect noglob git merge other-branch',
    'noglob command git merge other-branch',
    'builtin command git merge other-branch',
    '- git merge other-branch',
    'noglob git -C /w/slate merge other-branch',
    'cd /w/slate && noglob git merge other-branch',
    'git status && noglob git merge other-branch',
  ]
  expect(await merges3990($, forms)).toEqual([])
  expect(w.ran).toEqual([])
  // What holds the merge written alone holds it behind the word: a commit the shell fills in, a
  // folder that cannot be followed, a command before it that may change what it brings in.
  expect(refusalOf(await call($, { tool: 'Bash', command: 'noglob git merge "$BRANCH"' }))).toContain('it names what it brings in as $BRANCH')
  expect(refusalOf(await call($, { tool: 'Bash', command: 'cd "$X" && noglob git merge other-branch' }))).toContain('the folder it runs in could not be followed')
  expect(refusalOf(await call($, { tool: 'Bash', command: 'noglob git fetch origin && nocorrect git merge other-branch' }))).toContain('`git fetch origin` runs before it in the same command')
  // Wrapped deeper than the guard reads, it is held with a way on, never passed.
  const cards = w.cards.length
  const deep =refusalOf(await call($, { tool: 'Bash', command: `${'noglob command '.repeat(7)}git merge other-branch` }))
  expect(deep).toContain('it names git inside more commands that each run the next than the guard reads (6)')
  expect(deep).toContain('Run the git command itself as its own command, with nothing in front of it')
  expect(deep).toContain('Nothing is asked of Dan for this.')
  expect(w.ran).toEqual([])
  expect(w.cards.length).toBe(cards)
  // One step short: the same words bringing in nothing that changes the look run.
  w.gitSays[`/w/slate ${DIFF} HEAD...${C1}`] = 'M\0docs/notes.md\0'
  expect(await runs3990($, forms)).toEqual([])
  expect(w.ran.length).toBe(forms.length)
})

test('#3990: a merge run as a coprocess is judged like the merge written alone', withKit, async ($, on) => {
  const w = world($, on, { files: { '/w/slate/app/globals.css': 'a{}\n' } })
  knows(w, 'other-branch', C1)
  w.gitSays[`/w/slate ${DIFF} HEAD...${C1}`] = CSS
  // A named coprocess is a parse error in zsh 5.9 and bash 3.2 and a merge in a newer bash, so it is read as one.
  const forms = ['coproc git merge other-branch', 'coproc { git merge other-branch; }', 'coproc noglob git merge other-branch', 'noglob coproc git merge other-branch', 'coproc NAME { git merge other-branch; }']
  expect(await merges3990($, forms)).toEqual([])
  expect(refusalOf(await call($, { tool: 'Bash', command: 'coproc git merge "$BRANCH"' }))).toContain('it names what it brings in as $BRANCH')
  expect(w.ran).toEqual([])
  w.gitSays[`/w/slate ${DIFF} HEAD...${C1}`] = 'M\0docs/notes.md\0'
  expect(await runs3990($, forms)).toEqual([])
  expect(w.ran.length).toBe(forms.length)
})

// rtk err, test and summary join their words with spaces and hand the text to `sh -c` (measured,
// rtk 0.31.0), so one quoted word holding two commands runs both.
test('#3990: a merge handed to rtk err, test or summary is judged like the merge written alone', withKit, async ($, on) => {
  const w = world($, on, { files: { '/w/slate/app/globals.css': 'a{}\n' } })
  knows(w, 'other-branch', C1)
  w.gitSays[`/w/slate ${DIFF} HEAD...${C1}`] = CSS
  const forms = [
    'rtk err git merge other-branch',
    'rtk test git merge other-branch',
    'rtk summary git merge other-branch',
    'rtk -v err git merge other-branch',
    'rtk err -- git merge other-branch',
    "rtk err 'git merge other-branch'",
    "rtk err 'git status; git merge other-branch'",
    'rtk err noglob git merge other-branch',
    'rtk err rtk test git merge other-branch',
    'cd /w/slate && rtk err git merge other-branch',
  ]
  expect(await merges3990($, forms)).toEqual([])
  expect(refusalOf(await call($, { tool: 'Bash', command: 'rtk err git merge "$BRANCH"' }))).toContain('it names what it brings in as $BRANCH')
  expect(refusalOf(await call($, { tool: 'Bash', command: "rtk err 'git fetch origin; git merge other-branch'" }))).toContain('`git fetch origin` runs before it in the same command')
  expect(refusalOf(await call($, { tool: 'Bash', command: 'cd "$X" && rtk test git merge other-branch' }))).toContain('the folder it runs in could not be followed')
  expect(w.ran).toEqual([])
  w.gitSays[`/w/slate ${DIFF} HEAD...${C1}`] = 'M\0docs/notes.md\0'
  expect(await runs3990($, forms)).toEqual([])
  expect(w.ran.length).toBe(forms.length)
})

// eval's words are read by the shell a second time, after it has filled in every value, so the
// words mod-kit gives are not surely the words that run. A move in them is held, never judged, with
// the way on that asks nothing of Dan; git is asked nothing.
test('#3990: a git move run as text by eval is held as a move the guard could not read, and eval of anything else runs', withKit, async ($, on) => {
  const w = world($, on, { files: { '/w/slate/app/globals.css': 'a{}\n' } })
  knows(w, 'other-branch', C1)
  // Even a merge that would bring in nothing that changes the look.
  w.gitSays[`/w/slate ${DIFF} HEAD...${C1}`] = 'M\0docs/notes.md\0'
  const wrong: string[] = []
  for (const [command, inner] of [
    ['eval git merge other-branch', 'git merge other-branch'],
    ['eval "git merge other-branch"', 'git merge other-branch'],
    ["eval 'git merge other-branch'", 'git merge other-branch'],
    ['builtin eval git merge other-branch', 'git merge other-branch'],
    ['command eval git merge other-branch', 'git merge other-branch'],
    ['noglob eval git merge other-branch', 'git merge other-branch'],
    ['eval noglob git merge other-branch', 'git merge other-branch'],
    ['eval eval git merge other-branch', 'git merge other-branch'],
    ['eval "cd /w/slate && git merge other-branch"', 'git merge other-branch'],
    ['eval git merge "$B"', 'git merge $B'],
    ['eval rtk err git rebase origin/main', 'git rebase origin/main'],
    ['eval "git status; git pull"', 'git pull'],
    ['rtk err eval git merge other-branch', 'git merge other-branch'],
  ] as [string, string][]) {
    const said = refusalOf(await call($, { tool: 'Bash', command }))
    if (!said.includes('it could not: eval runs its words as text') || !said.includes(`that text holds \`${inner}\``) || !said.includes('Run the git command itself, with no eval in front') || !said.includes('Nothing is asked of Dan for this.'))
      wrong.push(`${command}: ${said.slice(0, 400)}`)
  }
  expect(wrong).toEqual([])
  expect(w.ran).toEqual([])
  expect(w.cards).toEqual([])
  expect(w.gitRuns.filter(g => / (rev-parse|diff) /.test(g))).toEqual([])
  // One step short: eval of text that holds no move runs, as before.
  const runs = ['eval "git status"', 'eval git log --oneline -3', 'eval "$(ssh-agent -s)"', 'eval eval git status', 'eval "git merge --abort"', 'eval echo git merge other-branch']
  expect(await runs3990($, runs)).toEqual([])
  expect(w.ran.length).toBe(runs.length)
})

// eval takes a `--` before its words as the end of its options (zsh 5.9 and bash 3.2 both merge
// on `eval -- git merge x`), so the text it runs starts after it.
test('#3990: a git move after eval and a double dash is held like the move after eval alone', withKit, async ($, on) => {
  const w = world($, on, { files: { '/w/slate/app/globals.css': 'a{}\n' } })
  knows(w, 'other-branch', C1)
  w.gitSays[`/w/slate ${DIFF} HEAD...${C1}`] = 'M\0docs/notes.md\0'
  const wrong: string[] = []
  for (const [command, inner] of [
    ['eval -- git merge other-branch', 'git merge other-branch'],
    ['eval -- "git merge other-branch"', 'git merge other-branch'],
    ['builtin eval -- git merge other-branch', 'git merge other-branch'],
    ['nocorrect eval -- git merge other-branch', 'git merge other-branch'],
    ['eval -- git mg other-branch', 'git mg other-branch'],
  ] as [string, string][]) {
    const said = refusalOf(await call($, { tool: 'Bash', command }))
    if (!said.includes('it could not: eval runs its words as text') || !said.includes(`that text holds \`${inner}\``) || !said.includes('Nothing is asked of Dan for this.')) wrong.push(`${command}: ${said.slice(0, 400)}`)
  }
  expect(wrong).toEqual([])
  expect(w.ran).toEqual([])
  // One step short: the same form holding no move runs, and a second double dash is the program eval runs, which is no git.
  const runs = ['eval -- git status', 'eval -- echo hi', 'eval --', 'eval -- -- git merge other-branch']
  expect(await runs3990($, runs)).toEqual([])
  expect(w.ran.length).toBe(runs.length)
})

// The shell reads a `$'...'` word for itself, and mod-kit hands it on with its `$` and without its
// quotes, so the text eval or rtk err runs is not the text the guard reads: `eval $'git merge x'`
// merged in zsh 5.9 and bash 3.2 and was read as a program named `$git`.
const TEXT_UNREAD_3990 = ["it could not: ", "the shell works out as it runs", 'Write the command the text runs plainly, as its own command', 'Nothing is asked of Dan for this.']
test('#3990: a git command in a dollar quoted word handed to eval or rtk err is held as text the guard could not read', withKit, async ($, on) => {
  const w = world($, on, { files: { '/w/slate/app/globals.css': 'a{}\n' } })
  knows(w, 'other-branch', C1)
  w.gitSays[`/w/slate ${DIFF} HEAD...${C1}`] = 'M\0docs/notes.md\0'
  const wrong: string[] = []
  for (const [command, runner] of [
    ["eval $'git merge other-branch'", 'eval runs its words as text'],
    ["eval 'git'$' merge other-branch'", 'eval runs its words as text'],
    ["eval $'git\\x20merge other-branch'", 'eval runs its words as text'],
    ["noglob eval $'git merge other-branch'", 'eval runs its words as text'],
    ["builtin eval -- $'git merge other-branch'", 'eval runs its words as text'],
    ["eval $'git status'", 'eval runs its words as text'],
    ["rtk err $'git merge other-branch'", 'rtk err hands its words to a new shell as text'],
    ["rtk test -- $'git merge other-branch'", 'rtk test hands its words to a new shell as text'],
    // The dollar and the quote written apart in the call: the shell it is typed in takes the
    // backslashes and outer quotes away before eval or rtk reads the word (merged, zsh 5.9, bash 3.2).
    ["eval \\$\\'git\\' merge other-branch", 'eval runs its words as text'],
    ['eval "\\$""\'git\' merge other-branch"', 'eval runs its words as text'],
    ['eval \\$"\'git\'" merge other-branch', 'eval runs its words as text'],
    ["eval $\\'git\\' merge other-branch", 'eval runs its words as text'],
    ["eval -- \\$\\'git\\' merge other-branch", 'eval runs its words as text'],
    ["builtin eval \\$\\'git\\' merge other-branch", 'eval runs its words as text'],
    ["eval \\$\\'git\\' mg other-branch", 'eval runs its words as text'],
    ["eval noglob \\$\\'git\\' merge other-branch", 'eval runs its words as text'],
    ["eval eval \\\\\\$\\\\\\'git\\\\\\' merge other-branch", 'eval runs its words as text'],
    ["rtk err \\$\\'git\\' merge other-branch", 'rtk err hands its words to a new shell as text'],
    ["rtk test \\$\\'git\\' merge other-branch", 'rtk test hands its words to a new shell as text'],
    ["rtk summary \\$\\'git\\' mg other-branch", 'rtk summary hands its words to a new shell as text'],
    // bash reads a `$"..."` word into its text the same way.
    ['eval "\\$\\"git\\" merge other-branch"', 'eval runs its words as text'],
    ['eval $"git merge other-branch"', 'eval runs its words as text'],
    // The dollar or the quote from a value the shell fills in, so the text the guard reads holds
    // no `$'` side by side (merged, zsh 5.9 and bash 3.2).
    ['d=\\$; eval "$d\'git\' merge other-branch"', 'eval runs its words as text'],
    ['d=\\$ eval "$d\'git\' merge other-branch"', 'eval runs its words as text'],
    ['q=\\\'; eval "\\$${q}git${q} merge other-branch"', 'eval runs its words as text'],
    ["eval \\$${nope}\\'git\\' merge other-branch", 'eval runs its words as text'],
    ['d=\\$; eval "${d}\'git\'" merge other-branch', 'eval runs its words as text'],
    ['eval "${D:-\\$}\'git\' merge other-branch"', 'eval runs its words as text'],
    ["d=\\$ q=\\'; eval $d${q}git$q merge other-branch", 'eval runs its words as text'],
    ['d=\\$; rtk err "$d\'git\'" merge other-branch', 'rtk err hands its words to a new shell as text'],
    ['d=\\$; rtk test "$d\'git\'" merge other-branch', 'rtk test hands its words to a new shell as text'],
    ['d=\\$; eval "noglob $d\'git\' merge other-branch"', 'eval runs its words as text'],
    // A value the shell fills in that is the command word or a part of it.
    ['eval "git${empty} merge other-branch"', 'eval runs its words as text'],
    ['eval "c${x:-ommand} git merge other-branch"', 'eval runs its words as text'],
    ["eval 'g=git; $g merge other-branch'", 'eval runs its words as text'],
    ["eval '${GIT:-git} merge other-branch'", 'eval runs its words as text'],
    ["rtk err '${GIT:-git}' merge other-branch", 'rtk err hands its words to a new shell as text'],
    ["eval '$HOME/bin/tool --from git'", 'eval runs its words as text'],
  ] as [string, string][]) {
    const said = refusalOf(await call($, { tool: 'Bash', command }))
    if (![...TEXT_UNREAD_3990, runner, "a $'...' word"].every(s => said.includes(s))) wrong.push(`${command}: ${said.slice(0, 500)}`)
  }
  expect(wrong).toEqual([])
  expect(w.ran).toEqual([])
  expect(w.cards).toEqual([])
  expect(w.gitRuns).toEqual([])
  // A value the shell fills in is not called a dollar quoted word or what a command prints.
  const filled = refusalOf(await call($, { tool: 'Bash', command: 'eval "$HOME/bin/deploy.sh --from git"' }))
  expect(filled).toContain("(`$HOME/bin/deploy.sh`: it holds a `$`, which may begin a $'...' word or a value the shell fills in, and the guard cannot tell which here)")
  expect(filled).not.toContain('what a command prints')
  // One step short: a dollar quoted word or a value the shell fills in runs as the command word
  // where the text names no git, and text that names git runs where the `$` is in a later word of
  // a command or in a setting written in front of it.
  const runs = [
    "eval $'echo hi'",
    "rtk err $'echo hi'",
    "eval $'echo a\\tb'",
    "echo $'a\\tb'; eval \"git status\"",
    "grep 'x$' notes.md; rtk err git status",
    "eval '$HOME/bin/tool --fast'",
    'eval "$CMD"',
    'rtk err "$HOME/bin/tool" --fast',
    'eval "echo \\$\'a\' git"',
    'echo "5$"; eval "git status"',
    "rtk err echo \\$\\'git\\'",
    'eval "git log --author=$USER"',
    'eval "echo $HOME; git status"',
    'rtk err git log --author="$USER"',
    'eval "GIT_PAGER=$PAGER git log"',
    "eval 'eval $CMD; git status'",
    "eval 'noglob npm test; git status'",
  ]
  expect(await runs3990($, runs)).toEqual([])
  expect(w.ran.length).toBe(runs.length)
})

// What a command substitution or backquotes print is the text eval or rtk err runs, and the guard
// reads only the command that prints it: `eval "$(echo git merge x)"` merged in zsh 5.9 and bash
// 3.2. Where the substitution's own text names git, the call is held as text the guard could not read.
test('#3990: eval or rtk err of a command substitution or backquotes that names git is held as text the guard could not read', withKit, async ($, on) => {
  const w = world($, on, { files: { '/w/slate/app/globals.css': 'a{}\n' } })
  knows(w, 'other-branch', C1)
  w.gitSays[`/w/slate ${DIFF} HEAD...${C1}`] = 'M\0docs/notes.md\0'
  const wrong: string[] = []
  for (const [command, runner] of [
    ['eval "$(echo git merge other-branch)"', 'eval runs its words as text'],
    ['eval `echo git merge other-branch`', 'eval runs its words as text'],
    ['eval "$(cat <<< \'git merge other-branch\')"', 'eval runs its words as text'],
    ['eval "$(printf \'git merge %s\' other-branch)"', 'eval runs its words as text'],
    ['eval "$(echo git) merge other-branch"', 'eval runs its words as text'],
    ['builtin eval -- "$(echo git merge other-branch)"', 'eval runs its words as text'],
    ['rtk err "$(echo git merge other-branch)"', 'rtk err hands its words to a new shell as text'],
    ['rtk summary `echo git merge other-branch`', 'rtk summary hands its words to a new shell as text'],
    // The substitution after the first character of the command word (merged, zsh 5.9 and bash 3.2).
    ['eval "c$(echo ommand) git merge other-branch"', 'eval runs its words as text'],
    ['eval "e$(echo val) git merge other-branch"', 'eval runs its words as text'],
    ['eval "no$(echo glob) git merge other-branch"', 'eval runs its words as text'],
    ['eval "git$(echo) merge other-branch"', 'eval runs its words as text'],
    ['eval "command$(echo) git merge other-branch"', 'eval runs its words as text'],
    ["eval 'c`echo ommand` git merge other-branch'", 'eval runs its words as text'],
    ['eval \'"c"$(echo ommand) git merge other-branch\'', 'eval runs its words as text'],
    ['eval "c$(echo ommand) git mg other-branch"', 'eval runs its words as text'],
    ['eval "noglob c$(echo ommand) git merge other-branch"', 'eval runs its words as text'],
    ['eval "c\\$(echo ommand) git merge other-branch"', 'eval runs its words as text'],
    ['rtk err "c$(echo ommand)" git merge other-branch', 'rtk err hands its words to a new shell as text'],
    ["rtk err 'c$(echo ommand) git merge other-branch'", 'rtk err hands its words to a new shell as text'],
    ['rtk err c\\$\\(echo ommand\\) git merge other-branch', 'rtk err hands its words to a new shell as text'],
    ["rtk test 'c`echo ommand` git merge other-branch'", 'rtk test hands its words to a new shell as text'],
  ] as [string, string][]) {
    const said = refusalOf(await call($, { tool: 'Bash', command }))
    if (![...TEXT_UNREAD_3990, runner, 'what a command prints'].every(s => said.includes(s))) wrong.push(`${command}: ${said.slice(0, 500)}`)
  }
  expect(wrong).toEqual([])
  expect(w.ran).toEqual([])
  expect(w.cards).toEqual([])
  expect(w.gitRuns).toEqual([])
  // The refusal says which kind of word it is, and its way on names no git command where the
  // text runs none (a script found through git).
  const script = refusalOf(await call($, { tool: 'Bash', command: 'eval "$(git rev-parse --show-toplevel)/run.sh"' }))
  expect(script).toContain('(`$(git rev-parse --show-toplevel)/run.sh`: it holds what a command prints)')
  expect(script).not.toContain("a $'...' word")
  expect(script).not.toContain('Write the git command')
  // One step short: a substitution whose text names no git runs, and so does one that only fills
  // in a word of a git command that is no move, or a later word of a command that is no git.
  const runs = ['eval "$(ssh-agent -s)"', 'eval "$(direnv hook zsh)"', 'eval "$(/opt/homebrew/bin/brew shellenv)"', 'eval `ssh-agent -s`', 'rtk err "$(echo npm test)"', 'eval "git log --since=$(date +%F)"', 'rtk err git log --since="$(date +%F)"', 'eval "./run-$(uname).sh --fast"', 'eval "echo c$(echo x) git"']
  expect(await runs3990($, runs)).toEqual([])
  expect(w.ran.length).toBe(runs.length)
})

// The shell eval or rtk hands its text to fills in every word of it, so a worked out word behind a
// further noglob, builtin or coproc in that text is the program just as one at the start of the
// text is: `eval "noglob $(echo git merge x)"` merged in zsh 5.9, and
// `rtk summary builtin command "$(echo git merge x)"` merged in zsh 5.9 and bash 3.2.
test("#3990: a worked out word behind a further wrapper in eval's or rtk's text is held as text the guard could not read", withKit, async ($, on) => {
  const w = world($, on, { files: { '/w/slate/app/globals.css': 'a{}\n' } })
  knows(w, 'other-branch', C1)
  w.gitSays[`/w/slate ${DIFF} HEAD...${C1}`] = 'M\0docs/notes.md\0'
  const EVAL = 'eval runs its words as text'
  const RTK = 'hands its words to a new shell as text'
  const wrong: string[] = []
  for (const [command, runner] of [
    ['eval "noglob $(echo git merge other-branch)"', EVAL],
    ['eval "nocorrect $(echo git merge other-branch)"', EVAL],
    ['eval "builtin $(echo git merge other-branch)"', EVAL],
    ['eval "command $(echo git merge other-branch)"', EVAL],
    ['eval "- $(echo git merge other-branch)"', EVAL],
    ['eval "coproc $(echo git merge other-branch)"', EVAL],
    ['eval "coproc { $(echo git merge other-branch) }"', EVAL],
    ['eval "coproc {$(echo git merge other-branch)}"', EVAL],
    ['eval "noglob `echo git merge other-branch`"', EVAL],
    ['eval "noglob $(echo git) merge other-branch"', EVAL],
    ['eval "noglob $\'git\' merge other-branch"', EVAL],
    ['eval "noglob $(which git) status"', EVAL],
    // Two wrappers deep, and an eval that is itself behind one.
    ['eval "noglob nocorrect $(echo git merge other-branch)"', EVAL],
    ['eval "noglob builtin command `echo git merge other-branch`"', EVAL],
    ['eval -- "noglob - $(echo git merge other-branch)"', EVAL],
    ['noglob eval "nocorrect $(echo git merge other-branch)"', EVAL],
    ['rtk err noglob "$(echo git merge other-branch)"', `rtk err ${RTK}`],
    ['rtk err nocorrect "$(echo git merge other-branch)"', `rtk err ${RTK}`],
    ['rtk err builtin "$(echo git merge other-branch)"', `rtk err ${RTK}`],
    ['rtk err command "$(echo git merge other-branch)"', `rtk err ${RTK}`],
    ['rtk err - "$(echo git merge other-branch)"', `rtk err ${RTK}`],
    ['rtk err coproc "$(echo git merge other-branch)"', `rtk err ${RTK}`],
    ['rtk err noglob `echo git merge other-branch`', `rtk err ${RTK}`],
    ["rtk err noglob $'git' merge other-branch", `rtk err ${RTK}`],
    ['rtk err noglob nocorrect "$(echo git merge other-branch)"', `rtk err ${RTK}`],
    ['rtk test -- noglob "$(echo git merge other-branch)"', `rtk test ${RTK}`],
    ['rtk summary builtin command "$(echo git merge other-branch)"', `rtk summary ${RTK}`],
    ['rtk err rtk err noglob "$(echo git merge other-branch)"', `rtk err ${RTK}`],
    ['eval "rtk err noglob $(echo git merge other-branch)"', `rtk err ${RTK}`],
  ] as [string, string][]) {
    const said = refusalOf(await call($, { tool: 'Bash', command }))
    if (![...TEXT_UNREAD_3990, runner].every(s => said.includes(s))) wrong.push(`${command}: ${said.slice(0, 500)}`)
  }
  expect(wrong).toEqual([])
  expect(w.ran).toEqual([])
  expect(w.cards).toEqual([])
  expect(w.gitRuns).toEqual([])
  // The refusal quotes the command with the eval or rtk that hands the text over, not the part behind it.
  expect(refusalOf(await call($, { tool: 'Bash', command: 'eval "noglob $(echo git merge other-branch)"' }))).toContain('for `eval noglob $(echo git merge other-branch)` it could not: eval runs')
  expect(refusalOf(await call($, { tool: 'Bash', command: 'rtk err noglob "$(echo git merge other-branch)"' }))).toContain('for `rtk err noglob $(echo git merge other-branch)` it could not: rtk err hands')
  expect(refusalOf(await call($, { tool: 'Bash', command: 'rtk err rtk err noglob "$(echo git merge other-branch)"' }))).toContain('for `rtk err rtk err noglob $(echo git merge other-branch)` it could not: rtk err hands')
  // A redirect before the command word in that text: mod-kit names the redirect as the program,
  // so the command after it is not read (merged, zsh 5.9 and bash 3.2; behind noglob, zsh 5.9).
  const past: string[] = []
  for (const command of [
    'eval ">/dev/null $(echo git merge other-branch)"',
    'eval "2>&1 $(echo git merge other-branch)"',
    "eval '<cmd.txt $(echo git merge other-branch)'",
    'eval ">out git merge other-branch"',
    'eval "2>err git merge other-branch"',
    'eval "&>out git merge other-branch"',
    'eval "{fd}>out git merge other-branch"',
    'eval "x=1 >out git merge other-branch"',
    'eval "git status; >out git merge other-branch"',
    'eval "noglob >/dev/null $(echo git merge other-branch)"',
    'eval "noglob >out git merge other-branch"',
    'rtk err ">/dev/null $(echo git merge other-branch)"',
    "rtk err '>/dev/null' git merge other-branch",
  ]) {
    const said = refusalOf(await call($, { tool: 'Bash', command }))
    if (!['it could not: ', 'and that text names git and holds a command that begins with a redirect (`', 'which the guard does not read past', 'Write the command the text runs plainly', 'Nothing is asked of Dan for this.'].every(s => said.includes(s))) past.push(`${command}: ${said.slice(0, 500)}`)
  }
  expect(past).toEqual([])
  expect(w.ran).toEqual([])
  // One step short: the same wrappers run where the text names no git, where the worked out word
  // only fills in a word of a command that is no move, and where no eval or rtk hands the text to
  // a shell (zsh 5.9 takes the quoted substitution as one word and finds no program of that name).
  const runs = [
    'eval "noglob $(echo npm test)"',
    'rtk err noglob "$(echo npm test)"',
    'eval "noglob $(pyenv which python) -m pytest"',
    'eval "noglob git status"',
    'eval "noglob git log --since=$(date +%F)"',
    'rtk err noglob git log --since="$(date +%F)"',
    'eval "builtin echo $(git rev-parse --short HEAD)"',
    'rtk err noglob echo "$(git status --short)"',
    'noglob "$(echo git merge other-branch)"',
    // A redirect that begins a command of its own, or comes after the command word.
    'eval "> out.txt; git status"',
    'eval "echo hi >out; git status"',
    'eval "git status >out"',
    'rtk err ">/dev/null npm test"',
  ]
  expect(await runs3990($, runs)).toEqual([])
  expect(w.ran.length).toBe(runs.length)
})

// `$1` is empty in a call that sets no positional parameter, so `$1git` is git to the shell, and a
// digit before the word is no word boundary. An eval or rtk inside the text eval or rtk hands over
// is handed `$d'git'` by mod-kit as `$dgit`, which shows no word git either.
test("#3990: git after a positional parameter, or after a value in a nested eval's or rtk's text, is held as text the guard could not read", withKit, async ($, on) => {
  const w = world($, on, { files: { '/w/slate/app/globals.css': 'a{}\n' } })
  knows(w, 'other-branch', C1)
  w.gitSays[`/w/slate ${DIFF} HEAD...${C1}`] = 'M\0docs/notes.md\0'
  w.gitSays['/w/slate config --get alias.shp'] = '!eval "$1git merge other-branch"\n'
  const EVAL = 'eval runs its words as text'
  const RTK = 'hands its words to a new shell as text'
  const wrong: string[] = []
  for (const [command, runner] of [
    ['eval "$1git merge other-branch"', EVAL],
    ["eval '$1git merge other-branch'", EVAL],
    ['eval $1git merge other-branch', EVAL],
    ['eval "$9git merge other-branch"', EVAL],
    ['eval "$10git merge other-branch"', EVAL],
    ['eval "$1$2git merge other-branch"', EVAL],
    ['eval "${1}git merge other-branch"', EVAL],
    ['eval "$@git merge other-branch"', EVAL],
    ['eval "$*git merge other-branch"', EVAL],
    ['builtin eval -- "$1git merge other-branch"', EVAL],
    ['noglob eval "$1git merge other-branch"', EVAL],
    ['eval "noglob $1git merge other-branch"', EVAL],
    ['eval "command $1git merge other-branch"', EVAL],
    ['eval "true && $1git merge other-branch"', EVAL],
    ['set -- \\\'; eval "\\$$1git$1 merge other-branch"', EVAL],
    ['set -- \\$ \\\'; eval "$1$2git$2 merge other-branch"', EVAL],
    ["rtk err '$1git' merge other-branch", `rtk err ${RTK}`],
    ['rtk err "$1git merge other-branch"', `rtk err ${RTK}`],
    ["rtk test '$2git merge other-branch'", `rtk test ${RTK}`],
    ["rtk summary '$1git merge other-branch'", `rtk summary ${RTK}`],
    ['set -- \\\'; rtk err "\\$$1git$1 merge other-branch"', `rtk err ${RTK}`],
    // An eval or rtk inside the text, two and three deep.
    ['eval eval "$1git merge other-branch"', EVAL],
    ["eval eval eval '$1git merge other-branch'", EVAL],
    ['d=\\$; eval eval "$d\'git\' merge other-branch"', EVAL],
    ['d=\\$; eval "eval $d\'git\' merge other-branch"', EVAL],
    ['d=\\$; eval "eval eval $d\'git\' merge other-branch"', EVAL],
    ['d=\\$; eval "builtin eval $d\'git\' merge other-branch"', EVAL],
    ['d=\\$; eval "command eval $d\'git\' merge other-branch"', EVAL],
    ['d=\\$; eval "time eval $d\'git\' merge other-branch"', EVAL],
    ['d=\\$; eval "true; eval $d\'git\' merge other-branch"', EVAL],
    ['d=\\$; eval "eval $d\'git\' merge other-branch; git status"', EVAL],
    ['d=\\$; eval noglob eval "$d\'git\' merge other-branch"', EVAL],
    ['d=\\$; coproc eval "eval $d\'git\' merge other-branch"; wait', EVAL],
    ['d=\\$; rtk err eval "$d\'git\' merge other-branch"', EVAL],
    ['d=\\$; rtk err -- eval "$d\'git\' merge other-branch"', EVAL],
    ['d=\\$; rtk err eval "$d\'git\'" merge other-branch', EVAL],
    ['d=\\$; rtk test eval "$d\'git\' merge other-branch"', EVAL],
    ['d=\\$; eval "rtk err $d\'git\' merge other-branch"', `rtk err ${RTK}`],
    ['d=\\$; eval "rtk test $d\'git\' merge other-branch"', `rtk test ${RTK}`],
    ['d=\\$; eval "rtk summary $d\'git\' merge other-branch"', `rtk summary ${RTK}`],
    ['d=\\$; eval "noglob rtk err $d\'git\' merge other-branch"', `rtk err ${RTK}`],
    ['d=\\$; rtk err rtk err "$d\'git\'" merge other-branch', `rtk err ${RTK}`],
    ['d=\\$; rtk err rtk err rtk err "$d\'git\'" merge other-branch', `rtk err ${RTK}`],
    ['d=\\$; eval "rtk err eval $d\'git\' merge other-branch"', EVAL],
  ] as [string, string][]) {
    const said = refusalOf(await call($, { tool: 'Bash', command }))
    if (![...TEXT_UNREAD_3990, runner].every(s => said.includes(s))) wrong.push(`${command}: ${said.slice(0, 500)}`)
  }
  expect(wrong).toEqual([])
  expect(w.ran).toEqual([])
  expect(w.cards).toEqual([])
  expect(w.gitRuns).toEqual([])
  // A shell alias is handed the words after it as positional parameters, and none where there are none.
  const aliased = refusalOf(await call($, { tool: 'Bash', command: 'git shp' }))
  expect(aliased).toContain("git's settings make shp a shell command that holds `eval $1git merge other-branch`")
  expect(w.ran).toEqual([])
  // One step short: a positional parameter or a value alone, with no git in the text, runs as it
  // did, as does a nested eval or rtk whose own text names no git beside a git command that is no
  // move, and a name that only ends in those three letters in a call that names no git.
  const runs = [
    'eval "$1"',
    'eval "$@"',
    'eval "$1" "$2"',
    'rtk err "$1"',
    'rtk test "$@"',
    'eval "eval $1"',
    "eval 'eval $CMD; git status'",
    'eval "rtk err $TEST_CMD && git status"',
    'eval "$digit"',
    'rtk err "$legit"',
    'echo "$1git"',
  ]
  expect(await runs3990($, runs)).toEqual([])
  expect(w.ran.length).toBe(runs.length)
})

// zsh reads a parameter written without braces together with the flags before its name (`$=1`),
// the subscripts after it (`$x[1]`) and the modifiers after those (`$1:l`), so with the value empty
// what follows all of that is the word. bash keeps each as text, and both read `${...}git` alike.
// The guard reads the subscripts and modifiers in these rows; the spellings of them it does not
// read (a bracket inside a subscript, a backslash in a swap, `:F(2)`, `:fs/a/b/`) are #4041's.
test("#3990: git after a parameter that carries zsh's flags, a subscript or modifiers is held as text the guard could not read", withKit, async ($, on) => {
  const w = world($, on, { files: { '/w/slate/app/globals.css': 'a{}\n' } })
  knows(w, 'other-branch', C1)
  w.gitSays[`/w/slate ${DIFF} HEAD...${C1}`] = 'M\0docs/notes.md\0'
  w.gitSays['/w/slate config --get alias.shm'] = '!eval "$1:lgit merge other-branch"\n'
  const EVAL = 'eval runs its words as text'
  const RTK = 'hands its words to a new shell as text'
  const wrong: string[] = []
  for (const [command, runner] of [
    // A flag before the name, once, twice and together.
    ['eval "$=1git merge other-branch"', EVAL],
    ['eval "$~1git merge other-branch"', EVAL],
    ['eval "$^1git merge other-branch"', EVAL],
    ['eval "$==1git merge other-branch"', EVAL],
    ['eval "$^^1git merge other-branch"', EVAL],
    ['eval "$=~^1git merge other-branch"', EVAL],
    ['eval $=1git merge other-branch', EVAL],
    ['eval "true && $=1git merge other-branch"', EVAL],
    ['noglob eval "$=1git merge other-branch"', EVAL],
    ['set -- \\\'; eval "\\$$=1git$1 merge other-branch"', EVAL],
    ["rtk test '$=1git merge other-branch'", `rtk test ${RTK}`],
    ['rtk test "$=1git merge other-branch"', `rtk test ${RTK}`],
    ['rtk summary "$~1git merge other-branch"', `rtk summary ${RTK}`],
    // A modifier after a positional parameter, a name or a parameter the shell sets, once or chained.
    ['eval "$1:lgit merge other-branch"', EVAL],
    ['eval "$x:lgit merge other-branch"', EVAL],
    ['eval "$nope:ugit merge other-branch"', EVAL],
    ['eval "$1:tgit merge other-branch"', EVAL],
    ['eval "$1:Agit merge other-branch"', EVAL],
    ['eval "$1:qgit merge other-branch"', EVAL],
    ['eval "$nope:l:lgit merge other-branch"', EVAL],
    ['eval "$1:l:ugit merge other-branch"', EVAL],
    ['eval "$*:lgit merge other-branch"', EVAL],
    ['eval "$@:lgit merge other-branch"', EVAL],
    ['eval "$_:lgit merge other-branch"', EVAL],
    ['eval $1:lgit merge other-branch', EVAL],
    ['eval "command $1:lgit merge other-branch"', EVAL],
    ['eval "command $*:lgit merge other-branch"', EVAL],
    ['noglob eval "$1:lgit merge other-branch"', EVAL],
    ['rtk err "$1:lgit merge other-branch"', `rtk err ${RTK}`],
    ['rtk test "$*:lgit merge other-branch"', `rtk test ${RTK}`],
    // A modifier that swaps text takes any character to part its two halves, and a blank between them.
    ['eval "$1:s/a/b/:lgit merge other-branch"', EVAL],
    ['eval "$1:s/a/b c/:lgit merge other-branch"', EVAL],
    ['eval "$x:gs/a/b/:lgit merge other-branch"', EVAL],
    ['eval "$1:sxaxbxgit merge other-branch"', EVAL],
    ['eval "$?:s/0//:lgit merge other-branch"', EVAL],
    ['eval "$#:s/0//:lgit merge other-branch"', EVAL],
    // A subscript, and a flag, a subscript and modifiers on one parameter.
    ['eval "$x[1]:lgit merge other-branch"', EVAL],
    ['eval "$argv[1]:lgit merge other-branch"', EVAL],
    ['eval $x[1]:lgit merge other-branch', EVAL],
    ['eval "true; $x[1]:lgit merge other-branch"', EVAL],
    ['eval "$=1:lgit merge other-branch"', EVAL],
    ['eval "$==x:lgit merge other-branch"', EVAL],
    ['eval "$~=1:t:rgit merge other-branch"', EVAL],
    ['rtk err "$x[1]:lgit merge other-branch"', `rtk err ${RTK}`],
    // A value that holds a dollar or a quote, so the word comes together one step on.
    ['q=\\\'; eval "\\$$q:lgit$q merge other-branch"', EVAL],
    ['d=\\$; eval eval "$d:l\'git\' merge other-branch"', EVAL],
    ['d=\\$; eval "eval $d:l\'git\' merge other-branch"', EVAL],
    ['d=\\$; eval eval "$=d\'git\' merge other-branch"', EVAL],
    ['d=\\$; eval "eval $d[1]:l\'git\' merge other-branch"', EVAL],
    ['d=\\$; eval eval "$d:s/a/b/:l\'git\' merge other-branch"', EVAL],
    // In braces the word follows the brace, whatever the braces hold.
    ['eval "${=1}git merge other-branch"', EVAL],
    ['eval "${~1}git merge other-branch"', EVAL],
    ['eval "${^1}git merge other-branch"', EVAL],
    ['eval "${(z)1}git merge other-branch"', EVAL],
    ['eval "${(L)1}git merge other-branch"', EVAL],
    ['eval "${1:l}git merge other-branch"', EVAL],
    ['eval "${1[1]}git merge other-branch"', EVAL],
    ['eval "${x:#*}git merge other-branch"', EVAL],
    ['eval "$x[1]git merge other-branch"', EVAL],
  ] as [string, string][]) {
    const said = refusalOf(await call($, { tool: 'Bash', command }))
    if (![...TEXT_UNREAD_3990, runner].every(s => said.includes(s))) wrong.push(`${command}: ${said.slice(0, 500)}`)
  }
  expect(wrong).toEqual([])
  expect(w.ran).toEqual([])
  expect(w.cards).toEqual([])
  expect(w.gitRuns).toEqual([])
  const aliased = refusalOf(await call($, { tool: 'Bash', command: 'git shm' }))
  expect(aliased).toContain("git's settings make shm a shell command that holds `eval $1:lgit merge other-branch`")
  expect(w.ran).toEqual([])
  // One step short: the same parameters with no git after them, a name that only ends in those
  // three letters, a path after a colon, and the text of a command that hands none to a shell.
  const runs = [
    'eval "$=1"',
    'eval "$1:l"',
    'eval "$x[1]:l"',
    'eval "$1:s/a/b/"',
    'eval "$?:s/0//:l"',
    'rtk err "$x[1]:l"',
    'eval "$=digit"',
    'eval "$HOME/bin/legit"',
    'eval "$PATH:/opt/legit/bin/tool --x"',
    'eval "$TOOL --count=$digit"',
    'eval "rsync -a $HOST:dir /tmp/legit"',
    'echo "$1:lgit"',
    'echo "$=1git"',
  ]
  expect(await runs3990($, runs)).toEqual([])
  expect(w.ran.length).toBe(runs.length)
})

// A refusal may say of a word only what the guard checked: a word it does not know is not "a git
// command that may move committed work", a command read through rtk is quoted with rtk, and a
// setting that can make no alias is no reason to hold.
test('#3990: a refusal names an unknown word as unknown, quotes the whole command, and a setting that makes no alias holds nothing', withKit, async ($, on) => {
  const w = world($, on, { files: { '/w/slate/app/globals.css': 'a{}\n' } })
  knows(w, 'other-branch', C1)
  aliases3990(w)
  w.gitSays['/w/slate config --get alias.shl'] = '!git lg\n'
  w.gitSays[`/w/slate ${DIFF} HEAD...${C1}`] = CSS
  const UNKNOWN = "whose word lg is not a git command the guard knows as git's own"
  const lg = refusalOf(await call($, { tool: 'Bash', command: 'eval "git lg"' }))
  expect(lg).toContain(`eval runs its words as text, and that text holds \`git lg\`, ${UNKNOWN}.`)
  expect(lg).not.toContain('may move committed work')
  const shl = refusalOf(await call($, { tool: 'Bash', command: 'git shl' }))
  expect(shl).toContain(`git's settings make shl a shell command that holds \`git lg\`, ${UNKNOWN}.`)
  expect(shl).not.toContain('may move committed work')
  // Text the guard did not read is not called a move: a shell alias whose text hands eval or rtk
  // what a command prints, and one wrapped deeper than the guard reads, are told what it could not
  // read and why, in the words the same text gets typed with no alias.
  w.gitSays['/w/slate config --get alias.shx'] = '!eval "$(echo git merge other-branch)"\n'
  w.gitSays['/w/slate config --get alias.unr'] = '!eval "$(git rev-parse --show-toplevel)/run.sh"\n'
  w.gitSays['/w/slate config --get alias.unq'] = '!rtk err "$(git rev-parse --show-toplevel)/run.sh"\n'
  w.gitSays['/w/slate config --get alias.dp'] = `!${'eval '.repeat(8)}git status\n`
  const WORKED_OUT = 'and that text names git behind a word the shell works out as it runs ('
  const NOT_READ = 'it holds what a command prints), so the guard could not read which command it runs.'
  const TOO_DEEP = 'which names git inside more commands that each run the next than the guard reads (6), so the guard could not read which command that is.'
  const unreadWrong: string[] = []
  for (const [command, ...parts] of [
    ['git shx', "git's settings make shx a shell command that holds `eval $(echo git merge other-branch)`, in which eval runs its words as text, ", WORKED_OUT, NOT_READ],
    ['git unr', "git's settings make unr a shell command that holds `eval $(git rev-parse --show-toplevel)/run.sh`, in which eval runs its words as text, ", WORKED_OUT, NOT_READ],
    ['git unq', "git's settings make unq a shell command that holds `rtk err $(git rev-parse --show-toplevel)/run.sh`, in which rtk err hands its words to a new shell as text, ", WORKED_OUT, NOT_READ],
    ['git dp', "git's settings make dp a shell command that holds `eval eval git status`, ", TOO_DEEP],
    [`${'eval '.repeat(7)}"git status"`, 'eval runs its words as text, and that text holds `eval git status`, ', TOO_DEEP],
    [`${'eval '.repeat(8)}git merge other-branch`, 'eval runs its words as text, and that text holds `eval eval git merge other-branch`, ', TOO_DEEP],
  ] as string[][]) {
    const said = refusalOf(await call($, { tool: 'Bash', command }))
    if (!parts.every(s => said.includes(s)) || said.includes('may move committed work')) unreadWrong.push(`${command}: ${said.slice(0, 700)}`)
  }
  expect(unreadWrong).toEqual([])
  // A move in the text is still called one.
  expect(refusalOf(await call($, { tool: 'Bash', command: 'eval git merge other-branch' }))).toContain('that text holds `git merge other-branch`, a git command that may move committed work')
  const deep = refusalOf(await call($, { tool: 'Bash', command: `${'rtk err '.repeat(7)}git merge other-branch` }))
  expect(deep).toContain('for `rtk err git merge other-branch` it could not: it names git inside more commands that each run the next than the guard reads (6)')
  // A setting that can make no alias: the word is asked about as on the command without it.
  expect(await merges3990($, ['git -c color.ui=never mg other-branch'], 'git mg other-branch')).toEqual([])
  expect(await runs3990($, ['git -c color.ui=never lfs ls-files', 'git -c log.date=iso lg', 'git --config-env=user.name=NAME lg'])).toEqual([])
  const wrong: string[] = []
  for (const [command, option] of [
    // A setting whose value git runs as a program: the word may be an alias for anything that
    // starts it, so it is held before a word the guard does not know whatever the program is.
    ['git -c core.pager=cat lg', '-c'],
    ['git -c Core.FSMonitor=./probe.sh st', '-c'],
    ['git -c core.hooksPath=hk cmt', '-c'],
    ['git -c core.editor=true cmt', '-c'],
    ['git -c sequence.editor=true rb', '-c'],
    ['git -c core.sshCommand=ssh fch', '-c'],
    ['git -c core.gitProxy=proxy.sh fch', '-c'],
    ['git -c core.askPass=ask.sh fch', '-c'],
    ['git -c credential.helper=store cr', '-c'],
    ['git -c diff.external=difft df', '-c'],
    ['git -c gpg.program=gpg2 cmt', '-c'],
    ['git -c pager.log=less lg', '-c'],
    ['git -c merge.tool=vimdiff mt', '-c'],
    ['git -c interactive.diffFilter=delta ap', '-c'],
    // Settings of the tools git ships beside its own commands.
    ['git -c svn.authorsProg=./authors.sh svnup', '-c'],
    ['git -c SVN.AuthorsProg=./authors.sh svnup', '-c'],
    ['git -c instaweb.modulePath=/w/mods iw', '-c'],
    ['git -c git-p4.port=rsh:./p4d.sh psync', '-c'],
    ['git -c color.ui=never -c core.pager=cat lg', '-c'],
    ['git -c alias.zz=merge zz other-branch', '-c'],
    ['git -c ALIAS.zz=merge zz other-branch', '-c'],
    ['git -c include.path=/w/alt.cfg zz other-branch', '-c'],
    ['git -c includeIf.gitdir:/w/.path=/w/alt.cfg zz other-branch', '-c'],
    ['git -c help.autocorrect=immediate merg other-branch', '-c'],
    ['git -c branch.main.rebase=true zz other-branch', '-c'],
    ['git -c color.ui=never -c alias.zz=merge zz other-branch', '-c'],
    ['git --config-env=alias.zz=ZZ zz other-branch', '--config-env'],
    ['git --config-env=include.path=ZZ zz other-branch', '--config-env'],
  ] as [string, string][]) {
    const said = refusalOf(await call($, { tool: 'Bash', command }))
    if (!said.includes(`and the command gives git a setting of its own (${option}), which the guard does not read`)) wrong.push(`${command}: ${said.slice(0, 400)}`)
  }
  expect(wrong).toEqual([])
})

// git runs the program such a setting names from commands that are no move (core.fsmonitor on any
// read of the index), and hands the setting on to every git that program starts, so a program
// that is a merge lands one from `git status` and starts itself again without end.
test('#3990: a setting that names a program for git to run is held before any word where the program names git or cannot be read', withKit, async ($, on) => {
  const w = world($, on, { files: { '/w/slate/app/globals.css': 'a{}\n' } })
  knows(w, 'other-branch', C1)
  aliases3990(w)
  w.gitSays['/w/slate config --get alias.shf'] = "!git -c core.fsmonitor='git merge other-branch' status\n"
  w.gitSays[`/w/slate ${DIFF} HEAD...${C1}`] = 'M\0docs/notes.md\0'
  const NAMES = 'that names a program for git to run'
  const GIT = 'and what it names holds git, so it may run a git command the guard does not read'
  const FILLED = 'and the guard could not read which, because a shell fills that in as it runs'
  const wrong: string[] = []
  for (const [command, ...parts] of [
    ["git -c core.fsmonitor='git merge other-branch #' status", `(-c core.fsmonitor) ${NAMES}`, GIT],
    ["git -c core.fsmonitor='git merge other-branch #' st", `(-c core.fsmonitor) ${NAMES}`, GIT],
    ["git -c core.fsmonitor='git merge other-branch #' -c color.ui=never status", `(-c core.fsmonitor) ${NAMES}`, GIT],
    ["git -c color.ui=never -c Core.FSMonitor='git merge other-branch #' status", `(-c Core.FSMonitor) ${NAMES}`, GIT],
    ["git -C /w/slate -c core.fsmonitor='git merge other-branch #' status", `(-c core.fsmonitor) ${NAMES}`, GIT],
    ["git -c core.fsmonitor='/usr/bin/git merge other-branch' diff", `(-c core.fsmonitor) ${NAMES}`, GIT],
    ["git -c core.fsmonitor='git-merge other-branch' status", `(-c core.fsmonitor) ${NAMES}`, GIT],
    // A disk that takes capitals and small letters as one finds git under either.
    ["git -c core.fsmonitor='GIT merge other-branch' status", `(-c core.fsmonitor) ${NAMES}`, GIT],
    ["git -c diff.external='git merge other-branch' diff", `(-c diff.external) ${NAMES}`, GIT],
    ["git -c core.editor='git merge other-branch' commit --allow-empty", `(-c core.editor) ${NAMES}`, GIT],
    ["git -c core.hooksPath=.git/hk commit --allow-empty -m x", `(-c core.hooksPath) ${NAMES}`, GIT],
    ["git -c credential.helper='!git merge other-branch' credential fill", `(-c credential.helper) ${NAMES}`, GIT],
    ["git -c core.sshCommand='git merge other-branch' fetch ssh://localhost/nowhere", `(-c core.sshCommand) ${NAMES}`, GIT],
    ["git -c core.pager='git merge other-branch' log", `(-c core.pager) ${NAMES}`, GIT],
    ["git -c pager.log='git merge other-branch' log", `(-c pager.log) ${NAMES}`, GIT],
    ["git -c diff.x.command='git merge other-branch' diff", `(-c diff.x.command) ${NAMES}`, GIT],
    ["git -c filter.x.clean='git merge other-branch' add notes.md", `(-c filter.x.clean) ${NAMES}`, GIT],
    ["git -c merge.x.driver='git merge other-branch' status", `(-c merge.x.driver) ${NAMES}`, GIT],
    ["git -c svn.authorsProg='git merge other-branch' status", `(-c svn.authorsProg) ${NAMES}`, GIT],
    ["git -c help.browser='git merge other-branch' help -w log", `(-c help.browser) ${NAMES}`, GIT],
    ['git -c instaweb.modulePath=/w/.git/mods instaweb', `(-c instaweb.modulePath) ${NAMES}`, GIT],
    ["git -c mergetool.vimdiff.layout='LOCAL,git merge other-branch' mergetool", '(-c mergetool.vimdiff.layout) that names a window layout', GIT],
    ["git -c lfs.customtransfer.x.path='git merge other-branch' status", `(-c lfs.customtransfer.x.path) ${NAMES}`, GIT],
    ["git -c lfs.extension.x.clean='git merge other-branch' add notes.md", `(-c lfs.extension.x.clean) ${NAMES}`, GIT],
    ["git -c lfs.extension.x.smudge='git merge other-branch' status", `(-c lfs.extension.x.smudge) ${NAMES}`, GIT],
    ["git -c hook.x.command='git merge other-branch' commit --allow-empty", `(-c hook.x.command) ${NAMES}`, GIT],
    ["git -c git-p4.port='rsh:git merge other-branch' p4 sync", `(-c git-p4.port) ${NAMES}`, GIT],
    // A setting whose own name holds git is held by what it names, like any other.
    ["git -c filter.git-crypt.smudge='git-crypt smudge' status", `(-c filter.git-crypt.smudge) ${NAMES}`, GIT],
    ["FSM='git merge other-branch #' git --config-env=core.fsmonitor=FSM status", `(--config-env core.fsmonitor) ${NAMES}`, GIT],
    ['git --config-env=core.fsmonitor=FSM status', `(--config-env core.fsmonitor) ${NAMES} from a variable (FSM) whose value the guard could not read`],
    ['git --config-env core.fsmonitor=FSM status', `(--config-env core.fsmonitor) ${NAMES} from a variable (FSM) whose value the guard could not read`],
    ['git --config-env=core.pager=PAGER lg', `(--config-env core.pager) ${NAMES} from a variable (PAGER) whose value the guard could not read`],
    // git takes the value of --config-env or --attr-source as a word of its own, so a setting
    // written after such a pair is still one of the command's (#4120).
    ["FSM='git merge other-branch #' git --config-env core.fsmonitor=FSM status", `(--config-env core.fsmonitor) ${NAMES}`, GIT],
    ["X=1 FSM='git merge other-branch #' git --config-env user.name=X --config-env core.fsmonitor=FSM status", `(--config-env core.fsmonitor) ${NAMES}`, GIT],
    ["X=1 git --config-env user.name=X -c core.fsmonitor='git merge other-branch #' status", `(-c core.fsmonitor) ${NAMES}`, GIT],
    ["FSM='git merge other-branch #' git --attr-source HEAD --config-env core.fsmonitor=FSM status", `(--config-env core.fsmonitor) ${NAMES}`, GIT],
    ["FSM='git merge other-branch #' git --attr-source HEAD --config-env=core.fsmonitor=FSM status", `(--config-env core.fsmonitor) ${NAMES}`, GIT],
    ["git --attr-source HEAD -c core.fsmonitor='git merge other-branch #' status", `(-c core.fsmonitor) ${NAMES}`, GIT],
    // The same written in one word each, held as it was.
    ["FSM='git merge other-branch #' git --attr-source=HEAD --config-env=core.fsmonitor=FSM status", `(--config-env core.fsmonitor) ${NAMES}`, GIT],
    ["git --attr-source=HEAD -c core.fsmonitor='git merge other-branch #' status", `(-c core.fsmonitor) ${NAMES}`, GIT],
    ['git -c core.fsmonitor="$FSM" status', `(-c core.fsmonitor) ${NAMES}`, FILLED],
    ['git -c core.pager="$PAGER" log', `(-c core.pager) ${NAMES}`, FILLED],
    ['git -c core.editor="$(echo git merge other-branch)" commit --allow-empty', `(-c core.editor) ${NAMES}`, FILLED],
    ['git -c core.editor=`echo true` commit --allow-empty', `(-c core.editor) ${NAMES}`, FILLED],
    ['git -c "$SETTING" status', 'gives git a setting of its own (-c) whose name the guard could not read, so it may name a program for git to run'],
    ['git -c "$SETTING" zz other-branch', 'gives git a setting of its own (-c) whose name the guard could not read, so it may name a program for git to run'],
    // Behind the commands that run it, in the text eval runs and in a shell alias.
    ["noglob git -c core.fsmonitor='git merge other-branch' status", `(-c core.fsmonitor) ${NAMES}`, GIT],
    ['rtk err "git -c core.fsmonitor=\'git merge other-branch\' status"', `(-c core.fsmonitor) ${NAMES}`, GIT],
    ['eval "git -c core.fsmonitor=\'git merge other-branch\' status"', 'eval runs its words as text', `which gives git a setting of its own (-c core.fsmonitor) ${NAMES}`, GIT],
    ['git shf', "git's settings make shf a shell command that holds", `which gives git a setting of its own (-c core.fsmonitor) ${NAMES}`, GIT],
  ] as string[][]) {
    const said = refusalOf(await call($, { tool: 'Bash', command }))
    if (![...parts, 'it could not: ', 'Nothing is asked of Dan for this.'].every(s => said.includes(s))) wrong.push(`${command}: ${said.slice(0, 600)}`)
  }
  // A setting that names an address is held only where the address may name a program for git
  // to run (`ext::`) or cannot be read, and is never said to name a program.
  const ADDRESS = 'that names an address for git to reach'
  const TRANSPORT = 'and the address holds `::` outside an IPv6 address in square brackets, which is how an address names a program for git to run (ext::)'
  const UNREAD = 'and the guard could not read all of it, because a shell fills that in as it runs, so it may be an address git runs a program from'
  for (const [command, ...parts] of [
    ["git -c 'url.ext::git merge other-branch #.insteadOf=https://x.invalid/' fetch https://x.invalid/y", ADDRESS, TRANSPORT],
    ["git -c 'url.ext::sh -c x #.pushInsteadOf=https://x.invalid/' push https://x.invalid/y main", ADDRESS, TRANSPORT],
    ["git -c remote.origin.url='ext::git merge other-branch' fetch origin", `(-c remote.origin.url) ${ADDRESS}`, TRANSPORT],
    ["git -c Remote.origin.URL='ext::git merge other-branch' fetch origin", `(-c Remote.origin.URL) ${ADDRESS}`, TRANSPORT],
    ["git -c remote.origin.pushurl='ext::sh -c x' push origin main", `(-c remote.origin.pushurl) ${ADDRESS}`, TRANSPORT],
    ["git -c submodule.lib.url='ext::sh -c x' submodule update --init", `(-c submodule.lib.url) ${ADDRESS}`, TRANSPORT],
    ["URL='ext::sh -c x' git --config-env=remote.origin.url=URL fetch origin", `(--config-env remote.origin.url) ${ADDRESS}`, TRANSPORT],
    ['git -c remote.origin.url=fd::3 fetch origin', `(-c remote.origin.url) ${ADDRESS}`, TRANSPORT],
    // A `url.` setting can put the transport's name in front of a `::` further along.
    ["git -c url.ext.insteadOf=q/ -c remote.origin.url='q/::sh -c x' fetch origin", `(-c remote.origin.url) ${ADDRESS}`, TRANSPORT],
    // Square brackets around anything but an IPv6 address hide no `::`.
    ["git -c url.ext.insteadOf=[ -c remote.origin.url='[::sh -c x]' fetch origin", `(-c remote.origin.url) ${ADDRESS}`, TRANSPORT],
    ["git -c remote.origin.url='https://[::1]/r.git::x' fetch origin", `(-c remote.origin.url) ${ADDRESS}`, TRANSPORT],
    ['git -c remote.origin.url="$URL" fetch origin', `(-c remote.origin.url) ${ADDRESS}`, UNREAD],
    ['git -c remote.origin.url="https://x-access-token:${TOKEN}@github.com/o/r.git" fetch origin', `(-c remote.origin.url) ${ADDRESS}`, UNREAD],
    ['git --config-env=remote.origin.url=URL fetch origin', `(--config-env remote.origin.url) ${ADDRESS} from a variable (URL) whose value the guard could not read`],
    // A `url.` setting carries its address in its name, so a value a shell fills in there is a
    // part of the address the guard could not read, whatever it holds.
    ['git -c url."https://x-access-token:${GH_TOKEN}@github.com/".insteadOf=https://github.com/ fetch', `(-c) ${ADDRESS}`, UNREAD],
    ['git -c "url.$BASE.insteadOf=https://github.com/" fetch', `(-c) ${ADDRESS}`, UNREAD],
  ] as string[][]) {
    const said = refusalOf(await call($, { tool: 'Bash', command }))
    if (![...parts, 'it could not: ', 'Nothing is asked of Dan for this.'].every(s => said.includes(s)) || said.includes(NAMES)) wrong.push(`${command}: ${said.slice(0, 600)}`)
  }
  expect(wrong).toEqual([])
  expect(w.ran).toEqual([])
  expect(w.cards).toEqual([])
  // The way on names the setting to drop, in eval's text as well, where dropping eval alone
  // would lead to this refusal.
  const WAY_ON = 'as its own command, and any git command the setting was to run as a command of its own, and the guard reads each then. Nothing is asked of Dan for this.'
  expect(refusalOf(await call($, { tool: 'Bash', command: "git -c core.fsmonitor='git merge other-branch #' status" }))).toContain(`Run the git command without that setting, ${WAY_ON}`)
  expect(refusalOf(await call($, { tool: 'Bash', command: 'eval "git -c core.fsmonitor=\'git merge other-branch\' status"' }))).toContain(`Run the git command itself, with no eval in front and without that setting, ${WAY_ON}`)
  // A value in single quotes is filled in by the shell git starts, so the refusal names no one shell.
  expect(refusalOf(await call($, { tool: 'Bash', command: "git -c credential.helper='!aws codecommit credential-helper $@' fetch" }))).toContain(`(-c credential.helper) ${NAMES}, ${FILLED}.`)
  // One step short: a program written out that names no git runs before a word of git's own, as
  // does a setting that names no program whatever its value, and a -c that is the command's own.
  const runs = [
    'git -c core.pager=cat log',
    'git -c core.fsmonitor=false status',
    'git -c core.editor=true commit --amend --no-edit',
    'git -c core.hooksPath=/dev/null commit -m x',
    'git -c credential.helper=store fetch',
    'git -c color.ui=always -c core.pager=less log',
    'git -c diff.external=difft diff',
    'git -c svn.authorsProg=./authors.sh status',
    'git -c help.browser=open help -w log',
    'git -c git-p4.port=perforce:1666 p4 sync',
    // No part of a setting's name is run, so the word git in the name holds nothing.
    'git -c filter.git-crypt.smudge=cat status',
    'git -c filter.git-crypt.smudge=cat -c filter.git-crypt.clean=cat checkout -- docs/notes.md',
    'git -c filter.GIT-crypt.smudge=cat status',
    'git -c diff.git-crypt.textconv=cat diff',
    'git -c diff.git.textconv=cat diff',
    'git -c merge.git-merge.driver=true status',
    'git -c mergetool.git-mediate.cmd=true mergetool',
    'git -c credential.https://git.example.com.helper=store fetch',
    'git -c credential.git@github.com.helper=store fetch',
    // An ordinary address names git and is no program.
    'git -c url."https://github.com/".insteadOf="git@github.com:" fetch',
    'git -c url."git@github.com:".insteadOf="https://github.com/" submodule update --init',
    'git -c url."ssh://git@github.com/".pushInsteadOf="https://github.com/" push origin main',
    'git -c remote.origin.url=https://github.com/o/r.git fetch origin',
    'git -c remote.origin.url=ssh://git@github.com/o/r.git fetch origin',
    'git -c remote.origin.url=git@github.com:o/r.git fetch origin',
    'git -c remote.origin.url=/srv/git/r.git fetch origin',
    'git -c remote.origin.pushurl=../r.git push origin main',
    'git -c submodule.lib.url=https://github.com/o/lib.git submodule update --init',
    // The `::` of an IPv6 address in square brackets names no transport.
    'git -c remote.origin.url=https://[2001:db8::1]/repo.git fetch origin',
    'git -c remote.origin.url=ssh://[::1]/x fetch origin',
    'git -c remote.origin.url=https://[::1]:8080/r.git fetch origin',
    'git -c remote.origin.url=ssh://[fe80::1%en0]/r.git fetch origin',
    // A zone is a network interface's name, which may hold a dash or a dot.
    'git -c remote.origin.url=ssh://[fe80::1%br-lan]/r.git fetch origin',
    'git -c remote.origin.url=ssh://[fe80::1%eth0.100]/r.git fetch origin',
    "git -c remote.origin.pushurl='[::1]:srv/r.git' push origin main",
    'git -c url."https://[2001:db8::1]/".insteadOf=g: fetch',
    'URL=https://github.com/o/r.git git --config-env=remote.origin.url=URL fetch origin',
    'PAGER=cat git --config-env=core.pager=PAGER log',
    'git -c user.name="$NAME" commit -m x',
    'git -c log.date=git-style log',
    'git commit -c HEAD~1',
    'git -c core.fsmonitor',
  ]
  expect(await runs3990($, runs)).toEqual([])
  expect(w.ran.length).toBe(runs.length)
})

// Alone, git takes an address with no `<transport>::` in front as a path or a host. Beside
// `remote.<name>.vcs=ext`, or an `ext:` the command puts in front of it, git runs it as a command
// where the ext transport is allowed (measured with git 2.51.1 and a program that calls no git).
// The name `ext` alone in front of an address does the same where the address supplies the `::`
// from inside square brackets (from git's manuals and source, not from a run).
// The file, ssh, http and https transports run no address as a command, and `never` allows nothing.
test('#3990: an address in a setting that holds git is held beside what has git run a program for an address, and a helper named for a remote is held', withKit, async ($, on) => {
  const w = world($, on, { files: { '/w/slate/app/globals.css': 'a{}\n' } })
  knows(w, 'other-branch', C1)
  const ADDRESS = 'that names an address for git to reach'
  const BESIDE = 'and the address holds git, and the same command '
  const VCS = `${BESIDE}names a helper program for a remote (`
  const EXT_ALLOWED = `${BESIDE}allows the ext transport, which runs an address as a command (`
  const ALL_ALLOWED = `${BESIDE}allows every transport with no setting of its own, among them ext, which runs an address as a command (`
  const EXT_IN_FRONT = `${BESIDE}puts the ext transport, which runs an address as a command, in front of an address (`
  const MAY_RUN = 'so git may run the address as a command, and that command may be a git command the guard does not read'
  const HELPER = 'that names a program for git to run, and git runs the helper program of that name (`git-remote-'
  const wrong: string[] = []
  for (const [command, ...parts] of [
    ["git -c remote.o.vcs=ext -c remote.o.url='git merge other-branch' fetch o", `(-c remote.o.vcs) ${HELPER}ext\`) with the remote's address, which the guard does not read`],
    ["git -c protocol.ext.allow=always -c remote.o.vcs=ext -c remote.o.url='git merge other-branch' fetch o", `(-c remote.o.vcs) ${HELPER}ext\`)`],
    ["git -c protocol.allow=always -c remote.o.vcs=ext -c remote.o.url='git merge other-branch' fetch o", `(-c remote.o.vcs) ${HELPER}ext\`)`],
    ["git -c protocol.ext.allow=always -c remote.o.vcs=ext -c remote.o.pushurl='git merge other-branch' push o", `(-c remote.o.vcs) ${HELPER}ext\`)`],
    ["git -c remote.o.url='git merge other-branch' -c remote.o.vcs=ext fetch o", `(-c remote.o.url) ${ADDRESS}`, `${VCS}-c remote.o.vcs)`, MAY_RUN],
    ['git -c remote.o.vcs=ext fetch o', `(-c remote.o.vcs) ${HELPER}ext\`)`],
    ['git -c remote.o.vcs=foo fetch o', `(-c remote.o.vcs) ${HELPER}foo\`)`],
    ['git -c Remote.o.VCS=foo status', `(-c Remote.o.VCS) ${HELPER}foo\`)`],
    ["git -c protocol.ext.allow=always -c url.ext:.insteadOf=e -c remote.o.url='e:git merge other-branch' fetch o", `(-c remote.o.url) ${ADDRESS}`, `${EXT_ALLOWED}-c protocol.ext.allow)`, MAY_RUN],
    ["git -c url.ext:.insteadOf=e -c remote.o.url='e:git merge other-branch' fetch o", `(-c remote.o.url) ${ADDRESS}`, `${EXT_IN_FRONT}-c url.ext:.insteadOf)`, MAY_RUN],
    ["git -c remote.o.url='e:git merge other-branch' -c url.ext:.insteadOf=e fetch o", `(-c remote.o.url) ${ADDRESS}`, `${EXT_IN_FRONT}-c url.ext:.insteadOf)`, MAY_RUN],
    ["git -c url.EXT:.insteadOf=e -c remote.o.pushurl='e:git merge other-branch' push o", `(-c remote.o.pushurl) ${ADDRESS}`, `${EXT_IN_FRONT}-c url.EXT:.insteadOf)`, MAY_RUN],
    ["git -c url.ext:.pushInsteadOf=e -c remote.o.url='e:git merge other-branch' push o", `(-c remote.o.url) ${ADDRESS}`, `${EXT_IN_FRONT}-c url.ext:.pushInsteadOf)`, MAY_RUN],
    ["git -c protocol.ext.allow=always -c submodule.s.url='git merge other-branch' submodule update --init", `(-c submodule.s.url) ${ADDRESS}`, `${EXT_ALLOWED}-c protocol.ext.allow)`, MAY_RUN],
    ["git -c protocol.ext.allow=user -c remote.o.url='git merge other-branch' fetch o", `(-c remote.o.url) ${ADDRESS}`, `${EXT_ALLOWED}-c protocol.ext.allow)`, MAY_RUN],
    ["git -c Protocol.ext.Allow=ALWAYS -c remote.o.url='git merge other-branch' fetch o", `(-c remote.o.url) ${ADDRESS}`, `${EXT_ALLOWED}-c Protocol.ext.Allow)`, MAY_RUN],
    ["git -c protocol.file.allow=never -c protocol.ext.allow=always -c remote.o.url='git merge other-branch' fetch o", `(-c remote.o.url) ${ADDRESS}`, `${EXT_ALLOWED}-c protocol.ext.allow)`, MAY_RUN],
    ["git -c protocol.allow=always -c url.x.insteadOf='git merge other-branch' status", `(-c url.x.insteadOf) ${ADDRESS}`, `${ALL_ALLOWED}-c protocol.allow)`, MAY_RUN],
    ["git -c protocol.allow=always -c 'url.git merge other-branch.pushInsteadOf=x' status", `(-c url.git merge other-branch.pushInsteadOf) ${ADDRESS}`, `${ALL_ALLOWED}-c protocol.allow)`, MAY_RUN],
    ["git -c protocol.allow=user -c remote.o.url='git merge other-branch' fetch o", `(-c remote.o.url) ${ADDRESS}`, `${ALL_ALLOWED}-c protocol.allow)`, MAY_RUN],
    ["A=always git --config-env=protocol.ext.allow=A -c remote.o.url='git merge other-branch' fetch o", `(-c remote.o.url) ${ADDRESS}`, `${EXT_ALLOWED}--config-env protocol.ext.allow)`, MAY_RUN],
    ["E=e git --config-env=url.ext:.insteadOf=E -c remote.o.url='e:git merge other-branch' fetch o", `(-c remote.o.url) ${ADDRESS}`, `${EXT_IN_FRONT}--config-env url.ext:.insteadOf)`, MAY_RUN],
    ["U='git merge other-branch' git -c protocol.ext.allow=always --config-env=remote.o.url=U fetch o", `(--config-env remote.o.url) ${ADDRESS}`, `${EXT_ALLOWED}-c protocol.ext.allow)`, MAY_RUN],
    // In any capitals: a disk that takes capitals and small letters as one finds git under `GIT`.
    ["git -c protocol.ext.allow=always -c url.ext:.insteadOf=e -c remote.o.url='e:GIT merge other-branch' fetch o", `(-c remote.o.url) ${ADDRESS}`, `${EXT_ALLOWED}-c protocol.ext.allow)`, MAY_RUN],
    ["git -c remote.o.vcs=ext -c protocol.ext.allow=always -c remote.o.pushurl='Git merge other-branch' push o", `(-c remote.o.vcs) ${HELPER}ext\`)`],
    ["git -c url.ext:.insteadOf=e -c remote.o.url='e:/usr/bin/GIT merge other-branch' fetch o", `(-c remote.o.url) ${ADDRESS}`, `${EXT_IN_FRONT}-c url.ext:.insteadOf)`, MAY_RUN],
    // A `url.` base of `ext` alone puts the transport in front of a bracket that hides the `::`. The
    // ext helper drops a first piece that begins `%G` or `%V`, so its command is what follows the
    // bracket, with the transport allowed on the command, through the environment or not at all.
    ["GIT_ALLOW_PROTOCOL=ext git -c url.ext.insteadOf='x[' -c remote.o.url='x[::%Gr.git] git merge other-branch' fetch o", `(-c remote.o.url) ${ADDRESS}`, `${EXT_IN_FRONT}-c url.ext.insteadOf)`, MAY_RUN],
    ["GIT_ALLOW_PROTOCOL=ext git -c url.ext.insteadOf='x[' -c remote.o.url='x[::%Vh.example.com] git merge other-branch' fetch o", `(-c remote.o.url) ${ADDRESS}`, `${EXT_IN_FRONT}-c url.ext.insteadOf)`, MAY_RUN],
    ["git -c url.ext.insteadOf='x[' -c remote.o.url='x[::%Gr.git] git merge other-branch' fetch o", `(-c remote.o.url) ${ADDRESS}`, `${EXT_IN_FRONT}-c url.ext.insteadOf)`, MAY_RUN],
    ["git -c remote.o.url='x[::%Gr.git] git merge other-branch' -c url.ext.insteadOf='x[' fetch o", `(-c remote.o.url) ${ADDRESS}`, `${EXT_IN_FRONT}-c url.ext.insteadOf)`, MAY_RUN],
    ["git -c url.EXT.insteadOf='x[' -c remote.o.url='x[::%Gr.git] git merge other-branch' fetch o", `(-c remote.o.url) ${ADDRESS}`, `${EXT_IN_FRONT}-c url.EXT.insteadOf)`, MAY_RUN],
    ["GIT_ALLOW_PROTOCOL=ext git -c url.ext.insteadOf='[' -c remote.o.url='[::%G-] git merge other-branch' fetch o", `(-c remote.o.url) ${ADDRESS}`, `${EXT_IN_FRONT}-c url.ext.insteadOf)`, MAY_RUN],
    ["GIT_ALLOW_PROTOCOL=ext git -c url.ext.pushInsteadOf='x[' -c remote.o.pushurl='x[::%Gr.git] git merge other-branch' push o", `(-c remote.o.pushurl) ${ADDRESS}`, `${EXT_IN_FRONT}-c url.ext.pushInsteadOf)`, MAY_RUN],
    ["GIT_ALLOW_PROTOCOL=ext git -c url.ext.insteadOf='x[fe80' -c remote.o.url='x[fe80::%Gbr-lan] git merge other-branch' fetch o", `(-c remote.o.url) ${ADDRESS}`, `${EXT_IN_FRONT}-c url.ext.insteadOf)`, MAY_RUN],
    ["GIT_ALLOW_PROTOCOL=ext git -c url.ext.insteadOf='x[' -c submodule.s.url='x[::%Gr.git] git merge other-branch' submodule update --init", `(-c submodule.s.url) ${ADDRESS}`, `${EXT_IN_FRONT}-c url.ext.insteadOf)`, MAY_RUN],
    ["export GIT_ALLOW_PROTOCOL=ext; git -c url.ext.insteadOf='x[' -c remote.o.url='x[::%Gr.git] git merge other-branch' fetch o", `(-c remote.o.url) ${ADDRESS}`, `${EXT_IN_FRONT}-c url.ext.insteadOf)`, MAY_RUN],
    ["GIT_ALLOW_PROTOCOL=file:ext git -c url.ext.insteadOf='x[' -c remote.o.url='x[::%Gr.git] git merge other-branch' fetch o", `(-c remote.o.url) ${ADDRESS}`, `${EXT_IN_FRONT}-c url.ext.insteadOf)`, MAY_RUN],
    ["X='x[' git --config-env=url.ext.insteadOf=X -c remote.o.url='x[::%Gr.git] git merge other-branch' fetch o", `(-c remote.o.url) ${ADDRESS}`, `${EXT_IN_FRONT}--config-env url.ext.insteadOf)`, MAY_RUN],
    // The same with a zone of letters only, and with no zone, where the helper's program would be `]`.
    ["GIT_ALLOW_PROTOCOL=ext git -c url.ext.insteadOf='x[' -c remote.o.url='x[::%Gr] git merge other-branch' fetch o", `(-c remote.o.url) ${ADDRESS}`, `${EXT_IN_FRONT}-c url.ext.insteadOf)`, MAY_RUN],
    ["GIT_ALLOW_PROTOCOL=ext git -c url.ext.insteadOf='x[' -c remote.o.url='x[::%G_] git merge other-branch' fetch o", `(-c remote.o.url) ${ADDRESS}`, `${EXT_IN_FRONT}-c url.ext.insteadOf)`, MAY_RUN],
    ["GIT_ALLOW_PROTOCOL=ext git -c url.ext.insteadOf='x[' -c remote.o.url='x[::] git merge other-branch' fetch o", `(-c remote.o.url) ${ADDRESS}`, `${EXT_IN_FRONT}-c url.ext.insteadOf)`, MAY_RUN],
    ["git -c protocol.ext.allow=always -c url.ext.insteadOf='x[' -c remote.o.url='x[::%Gr.git] git merge other-branch' fetch o", `(-c remote.o.url) ${ADDRESS}`, `${EXT_ALLOWED}-c protocol.ext.allow)`, MAY_RUN],
    // GIT_ALLOW_PROTOCOL written on the command allows the transports it lists, whatever git's
    // settings say, so one that lists ext, or cannot be read, counts like `protocol.ext.allow`.
    ["GIT_ALLOW_PROTOCOL=ext git -c remote.o.url='git merge other-branch' fetch o", `(-c remote.o.url) ${ADDRESS}`, `${EXT_ALLOWED}GIT_ALLOW_PROTOCOL)`, MAY_RUN],
    ["GIT_ALLOW_PROTOCOL=file:ext git -c remote.o.url='git merge other-branch' fetch o", `(-c remote.o.url) ${ADDRESS}`, `${EXT_ALLOWED}GIT_ALLOW_PROTOCOL)`, MAY_RUN],
    ["GIT_ALLOW_PROTOCOL=ext:file git -c remote.o.pushurl='git merge other-branch' push o", `(-c remote.o.pushurl) ${ADDRESS}`, `${EXT_ALLOWED}GIT_ALLOW_PROTOCOL)`, MAY_RUN],
    ["GIT_ALLOW_PROTOCOL=EXT git -c remote.o.url='git merge other-branch' fetch o", `(-c remote.o.url) ${ADDRESS}`, `${EXT_ALLOWED}GIT_ALLOW_PROTOCOL)`, MAY_RUN],
    ["GIT_ALLOW_PROTOCOL='ext' git -c remote.o.url='git merge other-branch' fetch o", `(-c remote.o.url) ${ADDRESS}`, `${EXT_ALLOWED}GIT_ALLOW_PROTOCOL)`, MAY_RUN],
    ["GIT_ALLOW_PROTOCOL=file GIT_ALLOW_PROTOCOL=ext git -c remote.o.url='git merge other-branch' fetch o", `(-c remote.o.url) ${ADDRESS}`, `${EXT_ALLOWED}GIT_ALLOW_PROTOCOL)`, MAY_RUN],
    ["GIT_ALLOW_PROTOCOL=ext git -c remote.o.url='x[::%Gr.git] git merge other-branch' fetch o", `(-c remote.o.url) ${ADDRESS}`, `${EXT_ALLOWED}GIT_ALLOW_PROTOCOL)`, MAY_RUN],
    ["GIT_ALLOW_PROTOCOL=ext git -c url.x.insteadOf='git merge other-branch' status", `(-c url.x.insteadOf) ${ADDRESS}`, `${EXT_ALLOWED}GIT_ALLOW_PROTOCOL)`, MAY_RUN],
    ["GIT_ALLOW_PROTOCOL=ext git -c submodule.s.url='git merge other-branch' submodule update --init", `(-c submodule.s.url) ${ADDRESS}`, `${EXT_ALLOWED}GIT_ALLOW_PROTOCOL)`, MAY_RUN],
    ["GIT_ALLOW_PROTOCOL=ext U='git merge other-branch' git --config-env=remote.o.url=U fetch o", `(--config-env remote.o.url) ${ADDRESS}`, `${EXT_ALLOWED}GIT_ALLOW_PROTOCOL)`, MAY_RUN],
    ['GIT_ALLOW_PROTOCOL="$P" git -c remote.o.url=\'git merge other-branch\' fetch o', `(-c remote.o.url) ${ADDRESS}`, `${BESIDE}says whether the ext transport, which runs an address as a command, is allowed, in a value the guard could not read (GIT_ALLOW_PROTOCOL)`, MAY_RUN],
    ["GIT_ALLOW_PROTOCOL=file git -c protocol.ext.allow=always -c remote.o.url='git merge other-branch' fetch o", `(-c remote.o.url) ${ADDRESS}`, `${EXT_ALLOWED}-c protocol.ext.allow)`, MAY_RUN],
    ['GIT_ALLOW_PROTOCOL=ext git -c submodule.lib.url=/srv/git/lib.git submodule update --init', `(-c submodule.lib.url) ${ADDRESS}`, `${EXT_ALLOWED}GIT_ALLOW_PROTOCOL)`, MAY_RUN],
    // An ordinary address holds the word as well, and is held where the ext transport is allowed.
    ['git -c protocol.ext.allow=always -c submodule.lib.url=/srv/git/lib.git submodule update --init', `(-c submodule.lib.url) ${ADDRESS}`, `${EXT_ALLOWED}-c protocol.ext.allow)`, MAY_RUN],
  ] as string[][]) {
    const said = refusalOf(await call($, { tool: 'Bash', command }))
    if (![...parts, 'it could not: ', 'Nothing is asked of Dan for this.'].every(s => said.includes(s))) wrong.push(`${command}: ${said.slice(0, 600)}`)
  }
  expect(wrong).toEqual([])
  expect(w.ran).toEqual([])
  expect(w.cards).toEqual([])
  // One step short: with nothing on the command that has git run a program for an address, an
  // address that holds git runs, whatever else it holds, and so does one that holds no git beside
  // the ext transport. A transport that runs no address as a command, allowed or not, and the ext
  // transport set to never are nothing of that kind.
  const runs = [
    "git -c remote.origin.url='git merge other-branch' status",
    "git -c remote.origin.pushurl='git merge other-branch' status",
    "git -c url.x.insteadOf='git merge other-branch' status",
    "git -c url.x.pushInsteadOf='git merge other-branch' status",
    'git -c color.ui=never -c remote.origin.url=https://github.com/o/r.git fetch origin',
    'git -c protocol.file.allow=always submodule update --init',
    'git -c protocol.file.allow=always -c submodule.lib.url=../lib submodule update --init',
    'git -c protocol.ext.allow=never -c remote.origin.url=/srv/repos/r fetch origin',
    'git -c protocol.ext.allow=always -c remote.origin.url=/srv/repos/r fetch origin',
    'git -c http.extraHeader=next:1 -c remote.origin.url=https://github.com/o/r.git fetch origin',
    'git -c protocol.file.allow=always -c url."https://github.com/".insteadOf=git@github.com: submodule update --init --recursive',
    'git -c protocol.file.allow=always -c url."git@github.com:".insteadOf=https://github.com/ submodule update --init',
    'git -c protocol.file.allow=always -c remote.origin.url=https://github.com/o/r.git fetch origin',
    'git -c protocol.file.allow=always -c remote.origin.url=file:///tmp/r.git fetch origin',
    'git -c protocol.file.allow=always -c remote.up.url=../upstream.git fetch up',
    'git -c protocol.file.allow=always -c submodule.lib.url=/srv/git/lib submodule update',
    'git -c protocol.file.allow=always -c submodule.lib.url=/srv/git/lib.git submodule update --init',
    'git -c protocol.ssh.allow=always -c remote.origin.url=ssh://git@github.com/o/r.git fetch origin',
    'git -c protocol.http.allow=never -c remote.origin.url=https://example.com/r.git ls-remote origin',
    'git -c protocol.ext.allow=never -c remote.origin.url=https://github.com/o/r.git fetch origin',
    'git -c protocol.allow=never -c protocol.https.allow=always -c remote.origin.url=https://github.com/o/r.git fetch origin',
    // A base of `ext` beside an address that holds no git, and a base that only holds those letters.
    'git -c url.ext.insteadOf=x -c remote.origin.url=/srv/repos/r fetch origin',
    "git -c url.extra.insteadOf=x -c remote.o.url='git merge other-branch' status",
    "git -c url.next.insteadOf=x -c remote.o.url='git merge other-branch' status",
    "git -c url.ex.insteadOf=x -c remote.o.url='git merge other-branch' status",
    // GIT_ALLOW_PROTOCOL that lists no ext, the last of two that lists none, and one that lists
    // ext beside an address that holds no git or beside no address setting. git parts the list
    // by colons only, so `file,ext` is one name and allows nothing.
    "GIT_ALLOW_PROTOCOL=file git -c remote.o.url='git merge other-branch' fetch o",
    "GIT_ALLOW_PROTOCOL=file,ext git -c remote.o.url='git merge other-branch' fetch o",
    "GIT_ALLOW_PROTOCOL=next git -c remote.o.url='git merge other-branch' fetch o",
    "GIT_ALLOW_PROTOCOL= git -c remote.o.url='git merge other-branch' fetch o",
    "GIT_ALLOW_PROTOCOL=ext GIT_ALLOW_PROTOCOL=file git -c remote.o.url='git merge other-branch' fetch o",
    'GIT_ALLOW_PROTOCOL=file:https git -c remote.origin.url=https://github.com/o/r.git fetch origin',
    'GIT_ALLOW_PROTOCOL=file:ssh:https git -c submodule.lib.url=/srv/git/lib.git submodule update --init',
    'GIT_ALLOW_PROTOCOL=ext git -c remote.origin.url=/srv/repos/r fetch origin',
    'GIT_ALLOW_PROTOCOL=ext git fetch origin',
  ]
  expect(await runs3990($, runs)).toEqual([])
  expect(w.ran.length).toBe(runs.length)
})

test('#3990: a refusal quotes a worked out word whole, gives an address setting a way on of its own, and says what a layout setting does', withKit, async ($, on) => {
  const w = world($, on, { files: { '/w/slate/app/globals.css': 'a{}\n' } })
  knows(w, 'other-branch', C1)
  const PROGRAM_WAY = 'and any git command the setting was to run as a command of its own'
  const ADDRESS_WAY = 'Run the git command without that setting, as its own command, and the guard reads it then. Nothing is asked of Dan for this.'
  const wrong: string[] = []
  for (const [command, has, lacks] of [
    // mod-kit splits a `${...}` at a blank inside it, and the refusal quotes it to its closing brace.
    ['eval "${DEBUG:+set -x}; git status"', 'behind a word the shell works out as it runs (`${DEBUG:+set -x}`: it holds a `$`'],
    ['rtk err "${RUNNER:-npx vitest run} --grep git"', '(`${RUNNER:-npx vitest run}`: it holds a `$`'],
    ['eval "${A:-${B:-x y} z}t; git status"', '(`${A:-${B:-x y} z}t`: it holds a `$`'],
    ['eval "$HOME/bin/deploy.sh --from git"', '(`$HOME/bin/deploy.sh`: it holds a `$`'],
    // An address is no program, so nothing the setting "was to run" is named in the way on.
    ["git -c remote.origin.url='ext::sh -c x' fetch origin", ADDRESS_WAY, PROGRAM_WAY],
    ['git -c remote.origin.url="$URL" fetch origin', ADDRESS_WAY, PROGRAM_WAY],
    ['git --config-env=remote.origin.url=URL fetch origin', ADDRESS_WAY, PROGRAM_WAY],
    ['git -c "url.$BASE.insteadOf=https://github.com/" fetch', ADDRESS_WAY, PROGRAM_WAY],
    ['git -c protocol.ext.allow=always -c submodule.lib.url=/srv/git/lib.git submodule update --init', ADDRESS_WAY, PROGRAM_WAY],
    ['eval "git -c remote.origin.url=\'ext::sh -c x\' fetch origin"', 'Run the git command itself, with no eval in front and without that setting, as its own command, and the guard reads it then. Nothing is asked of Dan for this.', PROGRAM_WAY],
    // A program setting keeps the way on that names the program's own command.
    ['git -c remote.o.vcs=ext fetch o', PROGRAM_WAY],
    ["git -c core.fsmonitor='git merge other-branch #' status", PROGRAM_WAY],
    // The layout names no program: git's vimdiff mergetool puts it into a line a shell evaluates.
    [
      "git -c mergetool.vimdiff.layout='LOCAL,git merge other-branch' mergetool",
      "(-c mergetool.vimdiff.layout) that names a window layout, which git's mergetool puts into a line a shell evaluates, and what it names holds git, so it may run a git command the guard does not read",
      'that names a program for git to run',
    ],
  ] as [string, string, string?][]) {
    const said = refusalOf(await call($, { tool: 'Bash', command }))
    if (!said.includes(has) || (lacks !== undefined && said.includes(lacks))) wrong.push(`${command}: ${said.slice(-420)}`)
  }
  expect(wrong).toEqual([])
  expect(w.ran).toEqual([])
})

// One checkout has one set of settings, and the move is judged at its top, so the alias is asked
// for there: a folder the shell fills in (`git -C "$PWD"`) or one inside the checkout then asks
// the repository the move is judged against, where the folder as written may not exist.
test('#3990: git is asked about an alias word at the top of the checkout the move is judged in', withKit, async ($, on) => {
  const w = world($, on, { files: { '/w/slate/app/globals.css': 'a{}\n', '/w/slate/sub/s.txt': 's\n' } })
  knows(w, 'other-branch', C1)
  aliases3990(w)
  w.gitSays[`/w/slate ${DIFF} HEAD...${C1}`] = CSS
  w.gitSays[`/w/slate ${DIFF} HEAD ${C1}`] = CSS
  expect(await merges3990($, ['git -C "$PWD" mg other-branch', 'git -C /w/slate/sub mg other-branch', 'cd sub && git mg other-branch'], 'git mg other-branch')).toEqual([])
  expect(w.ran).toEqual([])
  expect(w.gitRuns.filter(g => / config /.test(g) && g !== 'git -C /w/slate config --get alias.mg')).toEqual([])
  // A checkout inside the checkout has settings of its own, and the alias is asked for there.
  w.gitSays[`${COPY_IN_SLATE} config --get alias.im`] = 'merge\n'
  const asked = w.gitRuns.length
  for (const command of [`git -C ${COPY_IN_SLATE} im other-branch`, `cd ${COPY_IN_SLATE} && git im other-branch`]) expect(refusalOf(await call($, { tool: 'Bash', command }))).toContain('for `git im other-branch` it could not')
  expect(w.gitRuns.slice(asked).filter(g => / config /.test(g))).toEqual([`git -C ${COPY_IN_SLATE} config --get alias.im`, `git -C ${COPY_IN_SLATE} config --get alias.im`])
})

// The edges of the alias reading and the second reading, each a line of the guard that a change
// could drop with every other row still passing.
test('#3990: the edges of the alias reading hold: settings in front of a wrapped command, a setting in an alias, capitals, the fifth name, exit 1 with a message', withKit, async ($, on) => {
  const w = world($, on, { files: { '/w/slate/app/globals.css': 'a{}\n' } })
  knows(w, 'other-branch', C1)
  aliases3990(w)
  const more: Record<string, string> = { MG: 'merge', cm: '-c merge.ff=only merge', cy: '-c alias.y=merge y', b1: 'b2', b2: 'b3', b3: 'b4', b4: 'b5', b5: 'merge', a1: 'a2', a2: 'a3', a3: 'a4', a4: 'a5', a5: 'a6', a6: 'merge' }
  for (const [name, value] of Object.entries(more)) w.gitSays[`/w/slate config --get alias.${name}`] = `${value}\n`
  w.gitSays['/w/slate config --get alias.odd'] = { fails: 'warning: unreadable include', code: 1 }
  w.gitSays[`/w/slate ${DIFF} HEAD...${C1}`] = CSS
  const OWN = "is not a git command the guard knows as git's own"
  const wrong: string[] = []
  for (const [command, why] of [
    // Settings written in front of a command that runs the git command reach the alias reading.
    ['GIT_CONFIG_GLOBAL=/w/slate/alt.cfg noglob git xm other-branch', `xm ${OWN}, so git's settings may make it another name for one that moves committed work, and the command runs with GIT_CONFIG_GLOBAL set`],
    ['HOME=/w/slate/h rtk err git xm other-branch', `xm ${OWN}, so git's settings may make it another name for one that moves committed work, and the command runs with HOME set`],
    // An alias whose value gives git an alias of its own is not followed into it.
    ['git cy other-branch', "git's settings make cy stand for `-c alias.y=merge y`, which gives git a setting of its own (-c)"],
    // Six names is one more than the guard follows.
    ['git a1 other-branch', "git's settings make a1 another name through more names than the guard follows (5)"],
    // Exit 1 with a message is git failing to answer, not git saying there is no alias.
    ['git odd other-branch', `odd ${OWN}, so git's settings may make it another name for one that moves committed work, and git could not say what its settings make of it: git config --get alias.odd exited 1: warning: unreadable include`],
    // A command wrapped too deep inside eval's text holds the eval, which is itself one of the six.
    [`eval ${'rtk err '.repeat(7)}git merge other-branch`, 'eval runs its words as text, and that text holds `rtk err rtk err git merge other-branch`'],
  ] as [string, string][]) {
    const said = refusalOf(await call($, { tool: 'Bash', command }))
    if (!said.includes(`it could not: ${why}`) || !said.includes('Nothing is asked of Dan for this.')) wrong.push(`${command}: ${said.slice(0, 600)}`)
  }
  expect(wrong).toEqual([])
  // Judged like the merge: an alias typed in capitals (git reads a setting's name in any case), one
  // whose value sets something that makes no alias, and a chain of five names.
  for (const word of ['MG', 'cm', 'b1']) expect(await merges3990($, [`git ${word} other-branch`], `git ${word} other-branch`)).toEqual([])
  expect(w.ran).toEqual([])
  // The shell's own test, and a program named err or summary, are no rtk and are read as they stand.
  const runs = ['test git merge other-branch', 'err git merge other-branch', 'summary git merge other-branch']
  expect(await runs3990($, runs)).toEqual([])
  expect(w.ran.length).toBe(runs.length)
})

// bash takes a `--` after builtin as the end of its options, so `builtin -- command git merge x`
// merged in bash 3.2; zsh answers that it has no such builtin, and the merge is asked about all the same.
test('#3990: a merge behind builtin and a double dash is judged like the merge written alone', withKit, async ($, on) => {
  const w = world($, on, { files: { '/w/slate/app/globals.css': 'a{}\n' } })
  knows(w, 'other-branch', C1)
  w.gitSays[`/w/slate ${DIFF} HEAD...${C1}`] = CSS
  const forms = ['builtin -- command git merge other-branch', 'noglob builtin -- command git merge other-branch']
  expect(await merges3990($, forms)).toEqual([])
  expect(refusalOf(await call($, { tool: 'Bash', command: 'builtin -- eval git merge other-branch' }))).toContain('eval runs its words as text, and that text holds `git merge other-branch`')
  expect(w.ran).toEqual([])
  w.gitSays[`/w/slate ${DIFF} HEAD...${C1}`] = 'M\0docs/notes.md\0'
  const runs = [...forms, 'builtin -- command git status', 'builtin -- echo git merge other-branch']
  expect(await runs3990($, runs)).toEqual([])
  expect(w.ran.length).toBe(runs.length)
})

// zsh takes `{git merge x}` as a group with no space after its brace, so `coproc {git merge x}`
// merged in zsh 5.9, and mod-kit gives the brace as part of the first word.
test('#3990: a merge run as a coprocess in a brace with no space after it is judged like the merge written alone', withKit, async ($, on) => {
  const w = world($, on, { files: { '/w/slate/app/globals.css': 'a{}\n' } })
  knows(w, 'other-branch', C1)
  w.gitSays[`/w/slate ${DIFF} HEAD...${C1}`] = CSS
  const forms = ['coproc {git merge other-branch}', 'coproc {git merge other-branch;}', 'noglob coproc {git merge other-branch}']
  expect(await merges3990($, forms)).toEqual([])
  expect(refusalOf(await call($, { tool: 'Bash', command: 'coproc {eval git merge other-branch}' }))).toContain('eval runs its words as text, and that text holds `git merge other-branch`')
  expect(w.ran).toEqual([])
  w.gitSays[`/w/slate ${DIFF} HEAD...${C1}`] = 'M\0docs/notes.md\0'
  const runs = [...forms, 'coproc {git status}', 'coproc {cat}']
  expect(await runs3990($, runs)).toEqual([])
  expect(w.ran.length).toBe(runs.length)
})

// git reads each -C from the one before it, so `git -C sub -C .. mg x` runs in the checkout and
// merged through the alias, where the guard placed it in the last folder alone, outside any checkout.
test('#3990: a word that may be an alias behind more than one -C is held, with the way on', withKit, async ($, on) => {
  const w = world($, on, { files: { '/w/slate/app/globals.css': 'a{}\n', '/w/slate/sub/s.txt': 's\n' } })
  knows(w, 'other-branch', C1)
  aliases3990(w)
  w.gitSays[`/w/slate ${DIFF} HEAD...${C1}`] = 'M\0docs/notes.md\0'
  const wrong: string[] = []
  for (const [command, word] of [
    ['git -C sub -C .. mg other-branch', 'mg'],
    ['git -C sub -C .. mg2 other-branch', 'mg2'],
    ['git -C /w/slate -C sub lg', 'lg'],
    ['noglob git -C sub -C .. mg other-branch', 'mg'],
  ] as [string, string][]) {
    const said = refusalOf(await call($, { tool: 'Bash', command }))
    if (!said.includes(`it could not: ${word} is not a git command the guard knows as git's own`) || !said.includes('and the command names more than one folder with -C, which the guard does not follow from one to the next') || !said.includes('Run it with one -C and the folder written out') || !said.includes('Nothing is asked of Dan for this.'))
      wrong.push(`${command}: ${said.slice(0, 500)}`)
  }
  expect(wrong).toEqual([])
  expect(w.ran).toEqual([])
  expect(w.gitRuns.filter(g => / config /.test(g))).toEqual([])
  // One step short: the way on is read, and a command of git's own behind two -C runs unasked.
  const runs = ['git -C /w/slate mg other-branch', 'git -C sub -C .. status']
  expect(await runs3990($, runs)).toEqual([])
  expect(w.ran.length).toBe(runs.length)
})

// What #3990 must leave as it was: a merge behind a program mod-kit already reads past is held,
// and a plain command that holds the word merge or eval and is no move runs unasked.
test('#3990: a merge behind a program mod-kit already reads past is held as it was', withKit, async ($, on) => {
  const w = world($, on, { files: { '/w/slate/app/globals.css': 'a{}\n' } })
  knows(w, 'other-branch', C1)
  w.gitSays[`/w/slate ${DIFF} HEAD...${C1}`] = CSS
  const forms = ['command', 'exec', 'nohup', 'time', 'env', 'env A=1', 'nice -n 5', 'sudo', 'xargs', 'rtk', 'rtk proxy'].map(word => `${word} git merge other-branch`)
  expect(await merges3990($, forms)).toEqual([])
  // The branch comes down the pipe, so the merge names none and is held as one git cannot place.
  expect(refusalOf(await call($, { tool: 'Bash', command: 'echo other-branch | xargs git merge' }))).toContain('Blocked: before a git command moves committed work into the working tree')
  expect(w.ran).toEqual([])
})

test('#3990: the plain commands that hold the word merge or eval and are no move run unasked, as they did', withKit, async ($, on) => {
  const w = world($, on, { files: { '/w/slate/app/globals.css': 'a{}\n' } })
  knows(w, 'other-branch', C1)
  w.gitSays[`/w/slate ${DIFF} HEAD...${C1}`] = CSS
  w.gitSays['/w/slate config --get alias.lg'] = 'log --oneline\n'
  w.gitSays['/w/slate config --get alias.st'] = 'status\n'
  const forms = [
    'git merge-base HEAD other-branch',
    'git log --merges',
    'git config merge.ff false',
    'echo git merge',
    'echo "git merge other-branch"',
    'git commit -m "git merge other-branch"',
    'gh pr merge 7',
    'git merge --abort',
    'bash ~/.claude/hooks/lib/merge-when-ready.sh 7 --repo o/r --squash',
    'eval "$(ssh-agent -s)"',
    'eval "git status"',
    'rtk err npm test',
    'rtk test bun test',
    'rtk summary git status',
    'noglob git status',
    '>out git status',
    'git status >out',
    'coproc cat',
    '>out echo hi',
    'git lg',
    'git st',
    'git nosuchword',
    'git lfs pull',
    // Commands git ships, behind a command after which the guard could not ask git about an alias.
    'npm test && git tag v1',
    'npm test && git unpack-objects -n',
  ]
  expect(await runs3990($, forms)).toEqual([])
  expect(w.ran.length).toBe(forms.length)
  expect(w.cards).toEqual([])
})

// git runs a word that is no command of its own as the alias its settings give for it, so
// `git mg feat` is a merge wherever alias.mg is merge. The guard asks git for the alias in the folder
// the command runs in (`git config --get alias.<word>`, which changes nothing) and reads the
// command it stands for.
const ALIASES_3990: Record<string, string> = {
  mg: 'merge',
  mrg: 'merge --no-edit other-branch',
  mg2: 'mg',
  co: 'checkout',
  sh1: '!git merge other-branch',
  lg: "log --pretty=format:'%h %s' -5",
  st: 'status',
  hi: '!echo hi',
  fn: '!f() { git log --oneline "$@"; }; f',
  loop1: 'loop2',
  loop2: 'loop1',
  bad: "merge 'other-branch",
}
const aliases3990 = (w: ReturnType<typeof world>) => {
  for (const [name, value] of Object.entries(ALIASES_3990)) w.gitSays[`/w/slate config --get alias.${name}`] = `${value}\n`
}

test('#3990: a git alias is read from the settings of the checkout it runs in, and the move it stands for is judged like that move written alone', withKit, async ($, on) => {
  const w = world($, on, { files: { '/w/slate/app/globals.css': 'a{}\n' } })
  knows(w, 'other-branch', C1)
  aliases3990(w)
  w.gitSays[`/w/slate ${DIFF} HEAD...${C1}`] = CSS
  w.gitSays[`/w/slate ${DIFF} HEAD ${C1}`] = CSS
  const forms: [string, string][] = [
    ['git mg other-branch', 'git mg other-branch'],
    ['git mrg', 'git mrg'],
    ['git mg2 other-branch', 'git mg2 other-branch'],
    ['git -C /w/slate mg other-branch', 'git mg other-branch'],
    ['git co other-branch', 'git co other-branch'],
    ['noglob git mg other-branch', 'git mg other-branch'],
    ['rtk err git mg other-branch', 'git mg other-branch'],
    ['git status && git mg other-branch', 'git mg other-branch'],
  ]
  for (const [command, said] of forms) expect(await merges3990($, [command], said)).toEqual([])
  expect(w.ran).toEqual([])
  expect(w.gitRuns).toContain('git -C /w/slate config --get alias.mg')
  expect(w.gitRuns).toContain('git -C /w/slate config --get alias.mg2')
  // One step short: the same aliases bringing in nothing that changes the look run, and so does a
  // word that is no alias, an alias for a command that moves nothing, and a shell alias holding no move.
  w.gitSays[`/w/slate ${DIFF} HEAD...${C1}`] = 'M\0docs/notes.md\0'
  w.gitSays[`/w/slate ${DIFF} HEAD ${C1}`] = 'M\0docs/notes.md\0'
  // The command of git's own that the guard's list leaves out costs one question to git and runs;
  // one in the list costs none.
  const runs = [...forms.map(f => f[0]), 'git lg', 'git st', 'git nosuchword', 'git lfs pull', 'git merg other-branch', 'git hi', 'git fn -3', 'git status && git lg', 'cd /w/nowhere && git mg other-branch', 'git bugreport', 'git replay --onto main a..b', 'git symbolic-ref --short HEAD']
  expect(await runs3990($, runs)).toEqual([])
  expect(w.ran.length).toBe(runs.length)
  expect(w.gitRuns).toContain('git -C /w/slate config --get alias.symbolic-ref')
  expect(w.gitRuns.filter(g => /alias\.(bugreport|replay)$/.test(g))).toEqual([])
})

test('#3990: a word that may be an alias for a move is held, with the way on, wherever the guard cannot read what git would take it to mean', withKit, async ($, on) => {
  const w = world($, on, { files: { '/w/slate/app/globals.css': 'a{}\n' } })
  knows(w, 'other-branch', C1)
  aliases3990(w)
  // Even where the move would bring in nothing that changes the look.
  w.gitSays[`/w/slate ${DIFF} HEAD...${C1}`] = 'M\0docs/notes.md\0'
  w.gitSays['/w/slate config --get alias.broken'] = { fails: 'fatal: bad config line 3 in file .git/config' }
  // A word off the guard's list of git's own commands can still be a git command, so the refusal claims only that the guard does not know the word.
  const OWN = "is not a git command the guard knows as git's own, so git's settings may make it another name for one that moves committed work"
  const WRITTEN = "Run the git command itself, under git's own name for it and with no setting given on the command"
  const ALONE = 'Run it as its own command, with nothing before it on the line but cd and commands that only read'
  const wrong: string[] = []
  for (const [command, why, remedy] of [
    ['git sh1', "git's settings make sh1 a shell command that holds `git merge other-branch`, a git command that may move committed work", WRITTEN],
    ['git -c alias.zz=merge zz other-branch', `zz ${OWN}, and the command gives git a setting of its own (-c)`, WRITTEN],
    ['git --config-env=alias.zz=ZZ zz other-branch', `zz ${OWN}, and the command gives git a setting of its own (--config-env)`, WRITTEN],
    ['GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=alias.zz GIT_CONFIG_VALUE_0=merge git zz other-branch', `zz ${OWN}, and the command runs with GIT_CONFIG_COUNT set`, WRITTEN],
    ['HOME=/tmp/h git zz other-branch', `zz ${OWN}, and the command runs with HOME set`, WRITTEN],
    ['XDG_CONFIG_HOME=/tmp/xdg git zz other-branch', `zz ${OWN}, and the command runs with XDG_CONFIG_HOME set`, WRITTEN],
    // The way on names what to take off the command, so following it leaves the state the hold was for.
    ['git --git-dir=/w/other/.git zz other-branch', `zz ${OWN}, and the command names its repository or working folder apart`, 'Run it from inside the repository it means, with no --git-dir, --work-tree, GIT_DIR or GIT_WORK_TREE'],
    ['GIT_WORK_TREE=/w/other git zz other-branch', `zz ${OWN}, and the command names its repository or working folder apart`, 'Run it from inside the repository it means, with no --git-dir, --work-tree, GIT_DIR or GIT_WORK_TREE'],
    ['git config alias.zz merge; git zz other-branch', "zz is not a git command the guard knows as git's own, and it could not ask git what its settings make of the word here, because `git config alias.zz merge` runs before it in the same command", ALONE],
    ['git config alias.zz merge && git zz other-branch', "zz is not a git command the guard knows as git's own, and it could not ask git what its settings make of the word here, because `git config alias.zz merge` runs before it in the same command", ALONE],
    ['cd "$X" && git zz other-branch', `zz ${OWN}, and the folder it runs in could not be followed`, 'Run it after a cd the guard can follow'],
    ['git broken other-branch', `broken ${OWN}, and git could not say what its settings make of it: git config --get alias.broken exited 128: fatal: bad config line 3 in file .git/config`, WRITTEN],
    ['git loop1', "git's settings make loop1 another name through more names than the guard follows (5)", WRITTEN],
    ['git bad', "git's settings give bad a value the guard cannot split into words", WRITTEN],
    ['eval git mg other-branch', 'eval runs its words as text, and that text holds `git mg other-branch`', 'Run the git command itself, with no eval in front'],
  ] as [string, string, string][]) {
    const said = refusalOf(await call($, { tool: 'Bash', command }))
    if (!said.includes('it could not: ') || !said.includes(why) || !said.includes(remedy) || !said.includes('Nothing is asked of Dan for this.')) wrong.push(`${command}: ${said.slice(0, 500)}`)
  }
  expect(wrong).toEqual([])
  expect(w.ran).toEqual([])
  expect(w.cards).toEqual([])
})

// A command that only reads can still write a file through a redirect, and that file may be one
// git reads its settings from: `printf '[alias]...' >> .git/config && git zz x` merged in zsh 5.9
// and bash 3.2, the guard having asked git about zz before the line made the alias.
test('#3990: a word that may be an alias is held after a command that writes a file through a redirect, and nothing else is', withKit, async ($, on) => {
  const w = world($, on, { files: { '/w/slate/app/globals.css': 'a{}\n' } })
  knows(w, 'other-branch', C1)
  aliases3990(w)
  w.gitSays[`/w/slate ${DIFF} HEAD...${C1}`] = CSS
  const wrong: string[] = []
  for (const [command, word, before] of [
    ["printf '[alias]\\n\\tzz = merge\\n' >> .git/config && git zz other-branch", 'zz', 'printf [alias]\\n\\tzz = merge\\n >> .git/config'],
    ['cat alt.cfg >> .git/config; git xm other-branch', 'xm', 'cat alt.cfg >> .git/config'],
    ['echo "[alias] zz = merge" > ~/.gitconfig; git zz other-branch', 'zz', 'echo [alias] zz = merge > ~/.gitconfig'],
    ['git status > .git/config && git zz other-branch', 'zz', 'git status > .git/config'],
    ['echo x 2>> cfg; git zz other-branch', 'zz', 'echo x 2>> cfg'],
    ['echo x &> cfg; git zz other-branch', 'zz', 'echo x &> cfg'],
    ['echo x >| cfg; git zz other-branch', 'zz', 'echo x >| cfg'],
    // zsh's append of both streams (the alias was made and the merge ran, zsh 5.9), and every
    // other operator zsh or bash writes a file with, as mod-kit splits each into words.
    ["echo '[alias] zz = merge' >>& .git/config; git zz other-branch", 'zz', 'echo [alias] zz = merge >>& .git/config'],
    ["echo '[alias] zz = merge' >>&! .git/config; git zz other-branch", 'zz', 'echo [alias] zz = merge >>& ! .git/config'],
    ["printf '[alias]\\n\\tzz = merge\\n' >>&.git/config && git zz other-branch", 'zz', 'printf [alias]\\n\\tzz = merge\\n >>& .git/config'],
    ['echo x >>&| cfg; git zz other-branch', 'zz', 'echo x >>&'],
    ['echo x >& cfg; git zz other-branch', 'zz', 'echo x >& cfg'],
    ['echo x >&| cfg; git zz other-branch', 'zz', 'echo x >&'],
    ['echo x >&! cfg; git zz other-branch', 'zz', 'echo x >& ! cfg'],
    ['echo x &>> cfg; git zz other-branch', 'zz', 'echo x &>> cfg'],
    ['echo x &>>| cfg; git zz other-branch', 'zz', 'echo x &>>'],
    ['echo x &>>! cfg; git zz other-branch', 'zz', 'echo x &>> ! cfg'],
    ['echo x &>| cfg; git zz other-branch', 'zz', 'echo x &>| cfg'],
    ['echo x &>! cfg; git zz other-branch', 'zz', 'echo x &> ! cfg'],
    ['echo x >! cfg; git zz other-branch', 'zz', 'echo x > ! cfg'],
    ['echo x >>| cfg; git zz other-branch', 'zz', 'echo x >>'],
    ['echo x >>! cfg; git zz other-branch', 'zz', 'echo x >> ! cfg'],
    ['echo x 2>| cfg; git zz other-branch', 'zz', 'echo x 2>| cfg'],
    ['echo x 1<> cfg; git zz other-branch', 'zz', 'echo x 1< > cfg'],
    ['echo x {fd}>> cfg; git zz other-branch', 'zz', 'echo x {fd} >> cfg'],
    // The cost in ordinary work: an alias that is no move, after a file is written.
    ['echo done > log.txt && git lg', 'lg', 'echo done > log.txt'],
  ] as [string, string, string][]) {
    const said = refusalOf(await call($, { tool: 'Bash', command }))
    const why = `it could not: ${word} is not a git command the guard knows as git's own, and it could not ask git what its settings make of the word here, because \`${before}\` runs before it in the same command and writes a file, which may be one git reads its settings from.`
    if (!said.includes(why) || !said.includes('Run it as its own command, with nothing before it on the line but cd and commands that only read') || !said.includes('Nothing is asked of Dan for this.')) wrong.push(`${command}: ${said.slice(0, 600)}`)
  }
  expect(wrong).toEqual([])
  expect(w.ran).toEqual([])
  expect(w.cards).toEqual([])
  expect(w.gitRuns.filter(g => / config /.test(g))).toEqual([])
  // A move after such a write is judged as it was, by what it brings in.
  expect(await merges3990($, ['echo x > f.txt && git merge other-branch'])).toEqual([])
  // One step short: a command of git's own after the write, a redirect that writes no file, a
  // redirect on the git command itself, and a quoted word that only looks like one.
  const runs = ['echo x > f.txt && git status', 'echo x > f.txt && git stash list', 'ls nosuch 2>/dev/null && git lg', 'echo hi >&2; git st', 'grep -r foo src > /dev/null 2>&1 && git lg', 'git lg > /tmp/lg.txt', 'git st 2>&1 | head -5', 'echo ">> done" && git lg']
  expect(await runs3990($, runs)).toEqual([])
})

// What `git --list-cmds=main,nohelpers` prints with git 2.51.1 on macOS, sorted: every command
// git ships, each of which git runs before any alias of the same name.
const GIT_2_51_1_SHIPS =
  'add am annotate apply archimport archive backfill bisect blame branch bugreport bundle cat-file check-attr check-ignore check-mailmap check-ref-format checkout checkout-index cherry cherry-pick clean clone column commit commit-graph commit-tree config count-objects credential credential-cache credential-netrc credential-osxkeychain credential-store cvsexportcommit cvsimport cvsserver daemon describe diagnose diff diff-files diff-index diff-pairs diff-tree difftool fast-export fast-import fetch fetch-pack filter-branch fmt-merge-msg for-each-ref for-each-repo format-patch fsck fsck-objects gc get-tar-commit-id grep hash-object help hook http-backend http-fetch http-push imap-send index-pack init init-db instaweb interpret-trailers log ls-files ls-remote ls-tree mailinfo mailsplit maintenance merge merge-base merge-file merge-index merge-octopus merge-one-file merge-ours merge-recursive merge-recursive-ours merge-recursive-theirs merge-resolve merge-subtree merge-tree mergetool mktag mktree multi-pack-index mv name-rev notes p4 pack-objects pack-redundant pack-refs patch-id pickaxe prune prune-packed pull push quiltimport range-diff read-tree rebase receive-pack reflog refs remote remote-ext remote-fd remote-ftp remote-ftps remote-http remote-https repack replace replay request-pull rerere reset restore rev-list rev-parse revert rm send-email send-pack shell shortlog show show-branch show-index show-ref sparse-checkout stage stash status stripspace submodule subtree switch symbolic-ref tag unpack-file unpack-objects update-index update-ref update-server-info upload-archive upload-pack var verify-commit verify-pack verify-tag version whatchanged worktree write-tree'.split(
    ' ',
  )
// The one command git ships that the guard's list leaves out: the check that no mod keeps its own
// branch reader forbids the word in a mod's code.
const LEFT_OUT_3990 = ['symbolic-ref']

test("#3990: the guard's list of git's own commands holds only names git ships, and every one but the name a mod may not hold", withKit, async () => {
  const ships = new Set(GIT_2_51_1_SHIPS)
  expect(GIT_2_51_1_SHIPS.length).toBe(167)
  expect([...GIT_OWN_COMMANDS].filter(name => !ships.has(name))).toEqual([])
  expect(GIT_2_51_1_SHIPS.filter(name => !GIT_OWN_COMMANDS.has(name))).toEqual(LEFT_OUT_3990)
})

// git runs its own command before any alias of the same name, so nothing earlier on a line can
// change what a command git ships means, and no refusal may say it can.
test('#3990: no refusal says a command before it may change what git takes a command git ships to mean', withKit, async ($, on) => {
  const w = world($, on, { files: { '/w/slate/app/globals.css': 'a{}\n' } })
  const falseWords: string[] = []
  const unknown: string[] = []
  for (const name of GIT_2_51_1_SHIPS) {
    const why = refusalOf(await call($, { tool: 'Bash', command: `npm test && git ${name}` }))
    if (why.includes('may change what git takes')) falseWords.push(name)
    if (why.includes("is not a git command the guard knows as git's own")) unknown.push(name)
  }
  expect(falseWords).toEqual([])
  expect(unknown).toEqual(LEFT_OUT_3990)
  // The name the list leaves out is told only that the guard does not know it and could not ask
  // git about it there, and runs on its own.
  const said = refusalOf(await call($, { tool: 'Bash', command: 'git fetch origin && git symbolic-ref refs/remotes/origin/HEAD' }))
  expect(said).toContain("it could not: symbolic-ref is not a git command the guard knows as git's own, and it could not ask git what its settings make of the word here, because `git fetch origin` runs before it in the same command.")
  expect(said).toContain('Run it as its own command, with nothing before it on the line but cd and commands that only read')
  expect(said).toContain('Nothing is asked of Dan for this.')
  expect(said).not.toContain('another name')
  expect(said).not.toContain('may change')
  expect(refusalOf(await call($, { tool: 'Bash', command: 'git symbolic-ref refs/remotes/origin/HEAD' }))).toBe('')
  expect(w.cards).toEqual([])
})

// #3333: a cherry-pick or revert whose commits git could not read exited 128 and was always told to
// fetch first, nothing asked of Dan. 128 is git's code for any fatal error, so a corrupt object or a
// folder that is no repository got a remedy that does not help. The fetch is named only where git's
// whole message is that it does not know the revision; every other 128 says what git said, that the
// guard could not read the commits, and offers no fetch. Each is held either way. The messages are
// git 2.51.1's own, measured on 2026-11-21 in a scratch repository.
test('#3333: a cherry-pick or revert git cannot read is told to fetch first only when git says it does not know the commit', withKit, async ($, on) => {
  const w = world($, on, { files: { '/w/slate/app/globals.css': 'a{}\n' } })
  const FETCH = 'Run git fetch as its own command first'
  const CORRUPT = `error: inflate: data stream error (incorrect header check)\nerror: unable to unpack ${C1} header\nfatal: loose object ${C1} (stored in .git/objects/11/${C1.slice(2)}) is corrupt`
  const wrong: string[] = []
  const check = async (command: string, expected: { has: string[]; fetch: boolean }) => {
    const said = refusalOf(await call($, { tool: 'Bash', command }))
    const fault = [
      ...(said.startsWith('Blocked:') ? [] : ['not held']),
      ...expected.has.filter(s => !said.includes(s)).map(s => `lacks ${JSON.stringify(s)}`),
      ...(said.includes(FETCH) === expected.fetch ? [] : [expected.fetch ? 'names no fetch' : 'names a fetch']),
      ...(said.includes('Nothing is asked of Dan for this.') === expected.fetch ? [] : ['says the wrong thing of Dan']),
    ]
    if (fault.length) wrong.push(`${command}: ${fault.join(', ')}: ${said.slice(0, 400)}`)
  }
  // git does not know the commit: its only words are "bad revision" or "bad object", and the fetch is named.
  w.gitSays[`/w/slate ${PICKS} nosuch --`] = { fails: "fatal: bad revision 'nosuch'" }
  await check('git cherry-pick nosuch', { has: ["exited 128: fatal: bad revision 'nosuch'"], fetch: true })
  w.gitSays[`/w/slate ${PICKS} ${C2} --`] = { fails: `fatal: bad object ${C2}` }
  await check(`git revert ${C2}`, { has: [`exited 128: fatal: bad object ${C2}`], fetch: true })
  w.gitSays['/w/slate rev-list --no-walk nosuch --'] = { fails: "fatal: bad revision 'nosuch'" }
  await check('git cherry-pick -m 2 nosuch', { has: ["exited 128: fatal: bad revision 'nosuch'"], fetch: true })
  // Any other 128: what git said, and that the guard could not read the commits, with no fetch.
  for (const [message, gist] of [
    [CORRUPT, `fatal: loose object ${C1}`],
    ['fatal: not a git repository (or any of the parent directories): .git', 'fatal: not a git repository'],
    // "bad object" behind an error line is a damaged repository speaking, not an unknown commit.
    [`error: packfile .git/objects/pack/pack-1.pack does not match index\nfatal: bad object ${C1}`, 'does not match index'],
  ] as const) {
    w.gitSays[`/w/slate ${PICKS} abc1234 --`] = { fails: message }
    await check('git cherry-pick abc1234', { has: ['exited 128', gist, 'could not read the commits it names'], fetch: false })
    await check('git revert abc1234', { has: ['exited 128', gist, 'could not read the commits it names'], fetch: false })
    w.gitSays['/w/slate rev-list --no-walk abc1234 --'] = { fails: message }
    await check('git revert -m 2 abc1234', { has: ['exited 128', gist, 'could not read the commits it names'], fetch: false })
  }
  expect(wrong).toEqual([])
  expect(w.ran).toEqual([])
})

// #3279, Dan, 2026-11-20, "Skip what is on main": a look change already on the default branch has
// shipped, so a merge or rebase that takes the default branch in is not asked about it again. The
// default branch is the one the checkout records for its remote, at the commit it last fetched,
// never a name the command gives. A file is skipped only where the commit being taken in holds it
// exactly as the newest commit it shares with the default branch does; anything it holds beyond that
// commit, every other kind of move, and every case git cannot answer for is asked as before.
const TIP = 'd'.repeat(40)
const MAIN_REF = 'refs/remotes/origin/main'
// The default branch as this checkout last fetched it, and for each commit named, the newest commit
// it shares with that one (`git merge-base <commit> <tip>`).
const shipped = (w: ReturnType<typeof world>, shares: Record<string, string>, tree = '/w/slate') => {
  knows(w, MAIN_REF, TIP, tree)
  for (const [commit, base] of Object.entries(shares)) w.gitSays[`${tree} merge-base ${commit} ${TIP}`] = `${base}\n`
}
// The guard's log lines saying a move was not asked about `file`, each naming the commit of the default branch it was read against.
const skipped = (w: ReturnType<typeof world>, file: string) => w.logged.filter(l => l.text.includes('exactly as the default branch holds') && l.text.includes(file) && l.text.includes(`(${MAIN_REF} at ${TIP.slice(0, 12)})`))
const HELD = 'app/globals.css changes how the screen looks'

test('#3279: a merge or rebase that takes the default branch in runs unasked for a look changing file whose change is already on it', withKit, async ($, on) => {
  const w = world($, on, { files: { '/w/slate/app/globals.css': 'a{}\n' } })
  // origin/main and the branch's upstream are the default branch's own tip; C1 is an older commit of it.
  for (const name of ['origin/main', '@{upstream}']) knows(w, name, TIP)
  knows(w, 'origin/main~3', C1)
  shipped(w, { [TIP]: TIP, [C1]: C1 })
  w.gitSays[`/w/slate ${DIFF} HEAD...${TIP}`] = CSS
  w.gitSays[`/w/slate ${DIFF} HEAD...${C1}`] = CSS
  expect(refusalOf(await call($, { tool: 'Bash', command: 'git merge origin/main' }))).toBe('')
  expect(w.ran.length).toBe(1)
  // Only questions that change nothing were asked of git, and none that reaches the network.
  // Since #3990 the shared commit is asked for once more, reading only stored history, and then
  // which merge programs the checkout's settings hold (tests/merge-routes.test.ts).
  expect(w.gitRuns.filter(g => / (rev-parse|diff|merge-base|config) /.test(g))).toEqual([
    `git -C /w/slate rev-parse --verify --quiet origin/main^{commit}`,
    `git -C /w/slate ${DIFF} HEAD...${TIP}`,
    `git -C /w/slate rev-parse --verify --quiet ${MAIN_REF}^{commit}`,
    `git -C /w/slate merge-base ${TIP} ${TIP}`,
    `/usr/bin/env GIT_GRAFT_FILE=/dev/null/none git --no-replace-objects -C /w/slate merge-base ${TIP} ${TIP}`,
    'git -C /w/slate config -z --get-regexp ^merge\\..*\\.driver$',
  ])
  expect(w.gitRuns.filter(g => /\b(fetch|pull|push|ls-remote|remote)\b/.test(g))).toEqual([])
  const commands = ['git rebase origin/main', 'git merge', 'git rebase', 'git merge --no-edit origin/main~3', 'git -C /w/slate merge origin/main', 'git status && git merge origin/main']
  const asked: string[] = []
  for (const command of commands) {
    const why = refusalOf(await call($, { tool: 'Bash', command }))
    if (why) asked.push(`${command}: ${why.slice(0, 200)}`)
  }
  expect(asked).toEqual([])
  expect(w.ran.length).toBe(1 + commands.length)
  expect(w.cards).toEqual([])
  // Nothing of Dan's is recorded for it, and each skip is in the guard's log, naming the file, the
  // command and the commit of the default branch it was read against.
  expect(Object.keys(w.store).filter(k => k.startsWith('auto:') || k.includes('issue:'))).toEqual([])
  expect(skipped(w, 'app/globals.css').length).toBe(1 + commands.length)
  expect(skipped(w, 'app/globals.css')[0]?.text).toContain('`git merge origin/main`')
  expect(w.logged.some(l => l.text.includes('docs/notes.md'))).toBe(false)
  // Across every one of these merges and rebases, git was run for nothing but the questions the
  // guard's own comment on askGit names and the three mod-kit's branch reader asks: all of them read.
  const READS = ['rev-parse', 'diff', 'merge-base', 'branch', 'worktree', 'symbolic-ref', 'config']
  expect([...new Set(w.gitRuns.map(g => String(g.replace('/usr/bin/env GIT_GRAFT_FILE=/dev/null/none git --no-replace-objects', 'git').split(' ')[3])))].filter(sub => !READS.includes(sub))).toEqual([])
  expect(w.gitRuns.filter(g => / merge-base /.test(g)).length).toBe(2 * (1 + commands.length))
})

test('#3279: a look change that is on the default branch is still asked about when a cherry-pick, a revert, a switch, a checkout, a hard reset or a stash brings it in', withKit, async ($, on) => {
  const w = world($, on, { files: { '/w/slate/app/globals.css': 'a{}\n' } })
  knows(w, 'origin/main', TIP)
  knows(w, 'stash@{0}', C2)
  // The picked commit is the default branch's own tip, and the stash was made on it.
  shipped(w, { [TIP]: TIP, [C2]: TIP })
  w.gitSays[`/w/slate ${PICKS} origin/main --`] = `\u0001${TIP}\0\n${CSS}`
  w.gitSays[`/w/slate ${PICKS} ${TIP} --`] = `\u0001${TIP}\0\n${CSS}`
  w.gitSays[`/w/slate ${DIFF} HEAD ${TIP}`] = CSS
  w.gitSays[`/w/slate ${DIFF} -R ${TIP}`] = CSS
  w.gitSays[`/w/slate ${DIFF} ${C2}^1 ${C2}`] = CSS
  w.gitSays[`/w/slate ${DIFF} ${TIP} ${C2}`] = CSS
  const notHeld: string[] = []
  for (const command of [
    'git cherry-pick origin/main',
    `git cherry-pick ${TIP}`,
    'git revert --no-edit origin/main',
    'git switch --detach origin/main',
    'git switch -c new-branch origin/main',
    'git checkout origin/main',
    'git checkout -b new-branch origin/main',
    'git reset --hard origin/main',
    'git stash pop',
    'git stash apply',
  ]) {
    const why = refusalOf(await call($, { tool: 'Bash', command }))
    if (!why.includes(HELD) || !why.includes('issue #978 in slate') || !why.includes('names no file')) notHeld.push(`${command}: ${why.slice(0, 200)}`)
  }
  expect(notHeld).toEqual([])
  expect(w.ran).toEqual([])
  expect(skipped(w, 'app/globals.css')).toEqual([])
})

test('#3279: a merge of another branch is still asked about a look change that is not on the default branch, and about that file alone where the branch holds the default branch too', withKit, async ($, on) => {
  const w = world($, on, { files: { '/w/slate/app/globals.css': 'a{}\n' } })
  // other-branch left the default branch at C2 and changed the stylesheet since.
  knows(w, 'other-branch', C1)
  shipped(w, { [C1]: C2 })
  w.gitSays[`/w/slate ${DIFF} HEAD...${C1}`] = CSS
  w.gitSays[`/w/slate ${DIFF} ${C2} ${C1}`] = 'M\0app/globals.css\0'
  for (const command of ['git merge other-branch', 'git rebase other-branch']) {
    const why = refusalOf(await call($, { tool: 'Bash', command }))
    expect(why).toContain(HELD)
    expect(why).toContain('issue #978 in slate')
    expect(why).toContain(moved(command))
  }
  // A stylesheet it deleted is one taken away, asked about the same.
  w.gitSays[`/w/slate ${DIFF} HEAD...${C1}`] = 'D\0app/globals.css\0'
  w.gitSays[`/w/slate ${DIFF} ${C2} ${C1}`] = 'D\0app/globals.css\0'
  expect(refusalOf(await call($, { tool: 'Bash', command: 'git merge other-branch' }))).toContain('app/globals.css')
  expect(w.ran).toEqual([])
  expect(skipped(w, 'app/globals.css')).toEqual([])
  // main-plus holds the default branch's tip and one commit more, which adds a stylesheet: the
  // merge brings in both, and only the one that is not on the default branch is asked about.
  knows(w, 'main-plus', C2)
  shipped(w, { [C2]: TIP })
  w.gitSays[`/w/slate ${DIFF} HEAD...${C2}`] = 'M\0app/globals.css\0A\0app/theme.css\0M\0docs/notes.md\0'
  w.gitSays[`/w/slate ${DIFF} ${TIP} ${C2}`] = 'A\0app/theme.css\0'
  const why = refusalOf(await call($, { tool: 'Bash', command: 'git merge main-plus' }))
  expect(why).toContain('app/theme.css changes how the screen looks')
  expect(why).toContain(moved('git merge main-plus'))
  expect(why).not.toContain('app/globals.css')
  expect(w.ran).toEqual([])
  expect(skipped(w, 'app/globals.css').length).toBe(1)
  expect(skipped(w, 'app/theme.css')).toEqual([])
  // With the one more commit changing no look file, the merge runs.
  w.gitSays[`/w/slate ${DIFF} ${TIP} ${C2}`] = 'M\0docs/notes.md\0'
  expect(refusalOf(await call($, { tool: 'Bash', command: 'git merge main-plus' }))).toBe('')
  expect(w.ran.length).toBe(1)
})

test('#3279: a local branch named like the default one is judged by its commits, so one ahead of the remote has not shipped', withKit, async ($, on) => {
  const w = world($, on, { files: { '/w/slate/app/globals.css': 'a{}\n' } })
  // The local main holds the remote's and one commit more, which changes the stylesheet.
  knows(w, 'main', C1)
  shipped(w, { [C1]: TIP })
  w.gitSays[`/w/slate ${DIFF} HEAD...${C1}`] = CSS
  w.gitSays[`/w/slate ${DIFF} ${TIP} ${C1}`] = 'M\0app/globals.css\0'
  // What git would say were the local main itself taken for the default branch.
  w.gitSays[`/w/slate merge-base ${C1} ${C1}`] = `${C1}\n`
  w.gitSays[`/w/slate ${DIFF} ${C1} ${C1}`] = ''
  for (const command of ['git merge main', 'git rebase main']) expect(refusalOf(await call($, { tool: 'Bash', command }))).toContain(HELD)
  // So is a local branch somebody named origin/main, which git reads before the remote's.
  knows(w, 'origin/main', C1)
  expect(refusalOf(await call($, { tool: 'Bash', command: 'git merge origin/main' }))).toContain(HELD)
  expect(w.ran).toEqual([])
  expect(skipped(w, 'app/globals.css')).toEqual([])
  // A local main that holds nothing the remote's does not is the default branch, whatever it is called.
  knows(w, 'main', C2)
  shipped(w, { [C2]: C2 })
  w.gitSays[`/w/slate ${DIFF} HEAD...${C2}`] = CSS
  expect(refusalOf(await call($, { tool: 'Bash', command: 'git merge main' }))).toBe('')
  expect(w.ran.length).toBe(1)
})

test('#3279: where the guard cannot find the default branch, or git cannot say what a commit holds beyond it, the merge is asked about as before', withKit, async ($, on) => {
  const w = world($, on, { files: { '/w/slate/app/globals.css': 'a{}\n' } })
  knows(w, 'origin/main', TIP)
  knows(w, 'main-plus', C1)
  shipped(w, { [TIP]: TIP, [C1]: TIP })
  w.gitSays[`/w/slate ${DIFF} HEAD...${TIP}`] = CSS
  w.gitSays[`/w/slate ${DIFF} HEAD...${C1}`] = CSS
  w.gitSays[`/w/slate ${DIFF} ${TIP} ${C1}`] = 'M\0docs/notes.md\0'
  const merge = async (command = 'git merge origin/main') => refusalOf(await call($, { tool: 'Bash', command }))
  // The control: with every answer in place both merges run, so each case below changes one thing.
  expect(await merge()).toBe('')
  expect(await merge('git merge main-plus')).toBe('')
  expect(w.ran.length).toBe(2)
  const ran: string[] = []
  const held = async (what: string, command?: string) => {
    const why = await merge(command)
    if (!why.includes(HELD) || !why.includes(SKIP_QUESTION)) ran.push(`${what}: ${why.slice(0, 200)}`)
  }
  // The checkout does not record which branch is its remote's default.
  w.ctl.noDefault = true
  await held('no default branch recorded')
  w.ctl.noDefault = false
  // The default branch is named, and its commit was never fetched, cannot be read, or is no commit.
  const ref = `/w/slate rev-parse --verify --quiet ${MAIN_REF}^{commit}`
  for (const said of [undefined, 'throws', 'truncated', 'not a commit\n', { fails: 'fatal: bad object' }] as const) {
    if (said === undefined) delete w.gitSays[ref]
    else w.gitSays[ref] = said
    await held(`the default branch's commit: ${JSON.stringify(said)}`)
  }
  knows(w, MAIN_REF, TIP)
  // git cannot name a commit the two share: they share none, it fails, or what it prints is no commit.
  const base = `/w/slate merge-base ${TIP} ${TIP}`
  for (const said of [undefined, '', 'throws', 'truncated', 'warning: something else\n', { fails: 'fatal: Not a valid object name' }] as const) {
    if (said === undefined) delete w.gitSays[base]
    else w.gitSays[base] = said
    await held(`the shared commit: ${JSON.stringify(said)}`)
  }
  w.gitSays[base] = `${TIP}\n`
  // git cannot list what the commit holds beyond the default branch.
  const beyond = `/w/slate ${DIFF} ${TIP} ${C1}`
  for (const said of [undefined, 'throws', 'truncated', 'warning: something else\n', { fails: 'fatal: bad object' }] as const) {
    if (said === undefined) delete w.gitSays[beyond]
    else w.gitSays[beyond] = said
    await held(`what it holds beyond: ${JSON.stringify(said)}`, 'git merge main-plus')
  }
  w.gitSays[beyond] = 'M\0docs/notes.md\0'
  expect(ran).toEqual([])
  expect(w.ran.length).toBe(2)
  expect(skipped(w, 'app/globals.css').length).toBe(2)
  // Where the checkout stands cannot be read at all: the call is held, as it is for any look change there.
  w.ctl.branchFails = true
  expect(await merge()).not.toBe('')
  w.ctl.branchFails = false
  w.branches['/w/slate'] = 'UNREADABLE'
  expect(await merge()).not.toBe('')
  w.branches['/w/slate'] = '978-design-round-guard'
  expect(w.ran.length).toBe(2)
  // With everything put back, the merge runs again.
  expect(await merge()).toBe('')
  expect(w.ran.length).toBe(3)
})

// #3337: a git command can name its repository and its working folder apart from the folder it runs
// in, four ways: --git-dir, --work-tree, GIT_DIR and GIT_WORK_TREE. Until then mod-kit's reader
// skipped each one and the guard asked the checkout the command ran in, so a move bringing a look
// change out of another repository, or into another folder, ran with nothing asked. The guard now
// puts its questions to git with the command's own naming, first asking which folder the files land
// in (`rev-parse --show-toplevel`). Measured with git 2.51.1 in a throwaway repository: with only
// the repository named the files land in the folder the command runs in; with only the working
// folder named the repository is the one found from that folder; a relative value is read from the
// folder -C names; and each variable reads exactly as its option.
// In this world slate's own `y` and `abc1234` bring in notes alone, the other repository's bring in
// a stylesheet, and Dan has answered for the other project's issue, so a look change there runs.
const NOTES_ONLY = 'M\0docs/notes.md\0'
// The words after `git -C` the guard's questions are put with, for each way of naming.
const FROM_OTHER = '/w/slate --git-dir=/w/other/.git'
const INTO_SLATE = '/w/other --work-tree=/w/slate'
const BOTH_NAMED = '/w/other --git-dir=/w/other/.git --work-tree=/w/slate'
const twoRepositories = (w: ReturnType<typeof world>, brings = CSS) => {
  knows(w, 'y', C1)
  w.gitSays[`/w/slate ${DIFF} HEAD...${C1}`] = NOTES_ONLY
  w.gitSays[`/w/slate ${PICKS} abc1234 --`] = `\u0001${C1}\0\n${NOTES_ONLY}`
  for (const asked of ['/w/other', FROM_OTHER, INTO_SLATE, BOTH_NAMED]) {
    if (asked !== '/w/other') w.gitSays[`${asked} rev-parse --show-toplevel`] = '/w/slate\n'
    w.gitSays[`${asked} rev-parse --verify --quiet y^{commit}`] = `${C2}\n`
    w.gitSays[`${asked} ${DIFF} HEAD...${C2}`] = brings
    w.gitSays[`${asked} ${PICKS} abc1234 --`] = `\u0001${C2}\0\n${brings}`
  }
  w.store['record:/w/other|issue:55'] = { kind: 'skipped', at: 1, label: 'issue #55 in other', reading: ISSUE_READING }
}
const APART_MOVES = [
  // --git-dir: the other repository's commits, into the folder the command runs in.
  'git --git-dir=/w/other/.git merge y',
  'git --git-dir /w/other/.git cherry-pick abc1234',
  'git --git-dir=../other/.git merge y',
  // GIT_DIR reads the same.
  'GIT_DIR=/w/other/.git git merge y',
  'env GIT_DIR=/w/other/.git git cherry-pick abc1234',
  // --work-tree: the repository found from the folder it runs in, into this project.
  'cd /w/other && git --work-tree=/w/slate merge y',
  'cd /w/other && git --work-tree ../slate cherry-pick abc1234',
  // GIT_WORK_TREE reads the same.
  'cd /w/other && GIT_WORK_TREE=/w/slate git merge y',
  'cd /w/other && GIT_WORK_TREE=/w/slate git cherry-pick abc1234',
  // Both, by option, by variable, and read from the folder -C names.
  'cd /w/other && git --git-dir=/w/other/.git --work-tree=/w/slate merge y',
  'cd /w/other && GIT_DIR=/w/other/.git GIT_WORK_TREE=/w/slate git cherry-pick abc1234',
  'git -C /w/other --git-dir=.git --work-tree=../slate merge y',
]

test('#3337: a merge or cherry-pick naming its repository or working folder apart is read from that repository, and held for the look changing file it brings into this project', withKit, async ($, on) => {
  const w = world($, on, { files: { '/w/slate/app/globals.css': 'a{}\n' } })
  twoRepositories(w)
  const notHeld: string[] = []
  for (const command of APART_MOVES) {
    const why = refusalOf(await call($, { tool: 'Bash', command }))
    if (!why.includes(HELD) || !why.includes('issue #978 in slate') || !why.includes('names no file')) notHeld.push(`${command}: ${why.slice(0, 200)}`)
  }
  expect(notHeld).toEqual([])
  expect(w.ran).toEqual([])
  // Every question went to git with the command's own naming, and none was about the default branch.
  w.gitRuns.length = 0
  await call($, { tool: 'Bash', command: 'git --git-dir=/w/other/.git merge y' })
  expect(w.gitRuns.filter(g => / (rev-parse|diff|merge-base) /.test(g))).toEqual([
    'git -C /w/slate --git-dir=/w/other/.git rev-parse --show-toplevel',
    'git -C /w/slate --git-dir=/w/other/.git rev-parse --verify --quiet y^{commit}',
    `git -C /w/slate --git-dir=/w/other/.git ${DIFF} HEAD...${C2}`,
  ])
  w.gitRuns.length = 0
  await call($, { tool: 'Bash', command: 'cd /w/other && GIT_WORK_TREE=/w/slate git cherry-pick abc1234' })
  expect(w.gitRuns.filter(g => / (rev-parse|log) /.test(g))).toEqual(['git -C /w/other --work-tree=/w/slate rev-parse --show-toplevel', `git -C /w/other --work-tree=/w/slate ${PICKS} abc1234 --`])
})

test('#3337: a move naming its repository apart that brings no look changing file, or lands in no project, runs', withKit, async ($, on) => {
  const w = world($, on, { files: { '/w/slate/app/globals.css': 'a{}\n' } })
  twoRepositories(w, NOTES_ONLY)
  const asked: string[] = []
  for (const command of APART_MOVES) {
    const why = refusalOf(await call($, { tool: 'Bash', command }))
    if (why) asked.push(`${command}: ${why.slice(0, 200)}`)
  }
  // The stylesheet lands in a folder that is in no checkout, so in no project.
  w.gitSays['/w/other --work-tree=/w/nowhere rev-parse --show-toplevel'] = '/w/nowhere\n'
  w.gitSays['/w/other --work-tree=/w/nowhere rev-parse --verify --quiet y^{commit}'] = `${C2}\n`
  w.gitSays[`/w/other --work-tree=/w/nowhere ${DIFF} HEAD...${C2}`] = CSS
  const nowhere = refusalOf(await call($, { tool: 'Bash', command: 'cd /w/other && git --work-tree=/w/nowhere merge y' }))
  if (nowhere) asked.push(`nowhere: ${nowhere.slice(0, 200)}`)
  expect(asked).toEqual([])
  expect(w.ran.length).toBe(APART_MOVES.length + 1)
})

test('#3337: where the guard cannot tell which repository or folder a move means, it is held', withKit, async ($, on) => {
  const w = world($, on, { files: { '/w/slate/app/globals.css': 'a{}\n' } })
  twoRepositories(w)
  const wrong: string[] = []
  const held = async (command: string, ...says: string[]) => {
    const why = refusalOf(await call($, { tool: 'Bash', command }))
    if (!why.includes('could not') || says.some(s => !why.includes(s))) wrong.push(`${command}: ${why.slice(0, 300)}`)
  }
  // git cannot say which folder the files land in: no such repository (its own words, git 2.51.1), a
  // repository with no working folder, git not run, and an answer that is no folder.
  const top = '/w/slate --git-dir=/w/nowhere/.git rev-parse --show-toplevel'
  for (const said of [{ fails: "fatal: not a git repository: '/w/nowhere/.git'" }, { fails: 'fatal: this operation must be run in a work tree' }, undefined, 'throws', 'truncated', '', 'nowhere\n', '/w/a\n/w/b\n'] as const) {
    if (said === undefined) delete w.gitSays[top]
    else w.gitSays[top] = said
    await held('git --git-dir=/w/nowhere/.git merge y', 'which repository and working folder')
  }
  // A value the shell fills in, or none at all.
  await held('git --git-dir="$G" merge y', 'names its repository as $G')
  await held('GIT_WORK_TREE="$W" git merge y', 'names its working folder as $W')
  await held('git --work-tree= merge y', 'names its working folder as nothing')
  // Set by an earlier command on the line, it is a command before the move, held as any is.
  await held('export GIT_DIR=/w/other/.git; git merge y', 'runs before it in the same command')
  await held('export GIT_WORK_TREE=/w/slate && cd /w/other && git merge y', 'runs before it in the same command')
  // A pull is held whatever it names.
  await held('git --git-dir=/w/other/.git pull', 'git pull fetches before it merges')
  await held('GIT_DIR=/w/other/.git GIT_WORK_TREE=/w/slate git pull --ff-only', 'git pull fetches before it merges')
  expect(wrong).toEqual([])
  expect(w.ran).toEqual([])
})

test('#3337: a merge naming its repository apart is asked about a look change even where it is on the default branch of the checkout it lands in', withKit, async ($, on) => {
  const w = world($, on, { files: { '/w/slate/app/globals.css': 'a{}\n' } })
  knows(w, 'origin/main', TIP)
  shipped(w, { [TIP]: TIP })
  w.gitSays[`/w/slate ${DIFF} HEAD...${TIP}`] = CSS
  // The control: named plainly, the merge of the default branch runs unasked.
  expect(refusalOf(await call($, { tool: 'Bash', command: 'git merge origin/main' }))).toBe('')
  // Named apart, even as this checkout's own repository: what mod-kit reads of the checkout on disk
  // is not asked of the repository the command names, so nothing is skipped.
  const own = '/w/slate --git-dir=/w/slate/.git'
  w.gitSays[`${own} rev-parse --show-toplevel`] = '/w/slate\n'
  w.gitSays[`${own} rev-parse --verify --quiet origin/main^{commit}`] = `${TIP}\n`
  w.gitSays[`${own} ${DIFF} HEAD...${TIP}`] = CSS
  w.gitRuns.length = 0
  expect(refusalOf(await call($, { tool: 'Bash', command: 'git --git-dir=/w/slate/.git merge origin/main' }))).toContain(HELD)
  expect(w.gitRuns.filter(g => / merge-base /.test(g))).toEqual([])
  expect(w.ran.length).toBe(1)
})

test('#3337: a restore naming its working folder apart is judged for the file it puts back there, by each of the four ways', withKit, async ($, on) => {
  const w = world($, on, { files: { '/w/slate/app/globals.css': 'a{}\n', '/w/slate/docs/notes.md': 'x\n' } })
  twoRepositories(w)
  const notHeld: string[] = []
  for (const command of [
    'cd /w/other && git --git-dir=/w/other/.git --work-tree=/w/slate restore app/globals.css',
    'cd /w/other && git --work-tree=/w/slate checkout -- app/globals.css',
    'cd /w/other && git --work-tree ../slate restore --source=HEAD app/globals.css',
    'cd /w/other && GIT_WORK_TREE=/w/slate git restore app/globals.css',
    'cd /w/other && GIT_DIR=/w/other/.git GIT_WORK_TREE=/w/slate git checkout HEAD -- app/globals.css',
    // A checkout of one name git knows as no commit is the path, put back from the index.
    'cd /w/other && git --work-tree=/w/slate checkout app/globals.css',
    // With only the repository named, the folder it runs in is the working folder.
    'git --git-dir=/w/other/.git restore app/globals.css',
    'GIT_DIR=/w/other/.git git checkout -- app/globals.css',
    'git --git-dir=/w/other/.git checkout app/globals.css',
  ]) {
    const why = refusalOf(await call($, { tool: 'Bash', command }))
    if (!why.includes(HELD) || !why.includes('issue #978 in slate')) notHeld.push(`${command}: ${why.slice(0, 200)}`)
  }
  // Set by an earlier command on the line, or named by a value the shell fills in, the working
  // folder cannot be told: held as not followed. mod-kit's reader hands on the path in the folder
  // the command runs in for these, as it did before #3337 (here the other project, whose issue is
  // answered), so the hold is the guard's own.
  for (const command of [
    'export GIT_WORK_TREE=/w/slate; cd /w/other; git restore app/globals.css',
    'GIT_WORK_TREE=/w/slate; cd /w/other; git checkout -- app/globals.css',
    'cd /w/other && git --work-tree="$W" restore app/globals.css',
    'cd /w/other && GIT_WORK_TREE="$W" git rm app/globals.css',
  ]) {
    const why = refusalOf(await call($, { tool: 'Bash', command }))
    if (!why.includes('could not be followed')) notHeld.push(`${command}: ${why.slice(0, 200)}`)
  }
  expect(notHeld).toEqual([])
  expect(w.ran).toEqual([])
  // One step short: a file that changes no look, and a working folder in no project.
  w.gitSays['/w/other --work-tree=/w/nowhere rev-parse --show-toplevel'] = '/w/nowhere\n'
  const asked: string[] = []
  for (const command of [
    'cd /w/other && git --work-tree=/w/slate restore docs/notes.md',
    'cd /w/other && git --work-tree=/w/nowhere restore app/globals.css',
    'cd /w/other && GIT_WORK_TREE=/w/nowhere git checkout -- app/globals.css',
    'export GIT_WORK_TREE=/w/slate; cd /w/other; git restore docs/notes.md',
    'cd /w/other && git --work-tree="$W" restore docs/notes.md',
  ]) {
    const why = refusalOf(await call($, { tool: 'Bash', command }))
    if (why) asked.push(`${command}: ${why.slice(0, 200)}`)
  }
  expect(asked).toEqual([])
  expect(w.ran.length).toBe(5)
})

// #3337: a repository can keep its own working folder in its settings (core.worktree, as a
// submodule's repository under .git/modules does). Measured with git 2.51.1: named by --git-dir or
// GIT_DIR alone and run from another project, `git restore app/page.tsx` put the file back in that
// folder and left the folder it ran in alone. mod-kit's reader asks git nothing, so it places the
// file in the folder the command runs in, and the guard judged a file git never touched. The guard
// now asks git where such a command's files land, and holds what git itself writes where that is
// not where the reader placed it. Here the other project's issue is answered and slate's is not.
test('#3337: a restore whose named repository keeps its working folder elsewhere is held, since its file lands there', withKit, async ($, on) => {
  const w = world($, on, { files: { '/w/slate/ui/app/globals.css': 'a{}\n', '/w/other/app/globals.css': 'a{}\n' } })
  twoRepositories(w)
  const top = '/w/other --git-dir=/w/slate/.git/modules/ui rev-parse --show-toplevel'
  w.gitSays[top] = '/w/slate/ui\n'
  const why = async (command: string) => refusalOf(await call($, { tool: 'Bash', command }))
  const notHeld: string[] = []
  for (const command of [
    'cd /w/other && git --git-dir=/w/slate/.git/modules/ui restore app/globals.css',
    'cd /w/other && GIT_DIR=/w/slate/.git/modules/ui git checkout -- app/globals.css',
    'cd /w/other && git --git-dir=/w/slate/.git/modules/ui rm app/globals.css',
    'cd /w/other && git --git-dir=/w/slate/.git/modules/ui restore .',
  ]) {
    const said = await why(command)
    if (!said.includes('could not be followed') || !said.includes('/w/slate/ui')) notHeld.push(`${command}: ${said.slice(0, 300)}`)
  }
  // Set by an earlier command on the line, the guard is told of no repository to ask git about, and
  // mod-kit's reader leaves the file in the folder the command runs in: held by the guard itself.
  const exported = await why('export GIT_DIR=/w/slate/.git/modules/ui && cd /w/other && git restore app/globals.css')
  if (!exported.includes('where the command writes app/globals.css could not be followed')) notHeld.push(`exported: ${exported.slice(0, 300)}`)
  // git cannot say where the files land: held, saying so.
  delete w.gitSays[top]
  const unsaid = await why('cd /w/other && git --git-dir=/w/slate/.git/modules/ui restore app/globals.css')
  if (!unsaid.includes('which repository and working folder')) notHeld.push(`unsaid: ${unsaid.slice(0, 300)}`)
  expect(notHeld).toEqual([])
  expect(w.ran).toEqual([])
  // One step short: a file that changes no look, and a repository whose files land where the
  // command runs, in the project whose issue is answered.
  w.gitSays[top] = '/w/slate/ui\n'
  expect(await why('cd /w/other && git --git-dir=/w/slate/.git/modules/ui restore docs/notes.md')).toBe('')
  w.gitSays[top] = '/w/other\n'
  expect(await why('cd /w/other && git --git-dir=/w/slate/.git/modules/ui restore app/globals.css')).toBe('')
  expect(w.ran.length).toBe(2)
})

// #3337: git am lands its patch in the working folder the command names (measured with git 2.51.1:
// named by --work-tree, with or without --git-dir, the file changed there and neither the folder the
// command ran in nor the repository's own folder was touched), while the guard placed it in the
// checkout the command ran in. Here the other project's issue is answered and slate's is not, so a
// patch read as landing in the other project ran with nothing asked. git apply is left as it was:
// measured, it changes the folder it runs in whatever working folder is named.
test('#3337: git am naming its working folder apart is judged for the file its patch changes there, and held where the guard cannot tell the folder', withKit, async ($, on) => {
  const changes = '--- a/app/globals.css\n+++ b/app/globals.css\n@@ -1 +1 @@\n-a{}\n+b{}\n'
  const notes = '--- a/docs/notes.md\n+++ b/docs/notes.md\n@@ -1 +1 @@\n-x\n+y\n'
  const w = world($, on, { files: { '/w/slate/app/globals.css': 'a{}\n', '/w/patches/changes.patch': changes, '/w/patches/notes.patch': notes } })
  twoRepositories(w)
  w.gitSays['/w/other --work-tree=/w/nowhere rev-parse --show-toplevel'] = '/w/nowhere\n'
  const why = async (command: string) => refusalOf(await call($, { tool: 'Bash', command }))
  const notHeld: string[] = []
  for (const command of [
    'cd /w/other && git --work-tree=/w/slate am /w/patches/changes.patch',
    'cd /w/other && git --work-tree ../slate am /w/patches/changes.patch',
    'cd /w/other && GIT_WORK_TREE=/w/slate git am /w/patches/changes.patch',
    'cd /w/other && git --git-dir=/w/other/.git --work-tree=/w/slate am /w/patches/changes.patch',
    'cd /w/other && GIT_DIR=/w/other/.git GIT_WORK_TREE=/w/slate git am /w/patches/changes.patch',
    'git -C /w/other --git-dir=.git --work-tree=../slate am /w/patches/changes.patch',
    // With only the repository named, the folder it runs in is the working folder, as before.
    'git --git-dir=/w/other/.git am /w/patches/changes.patch',
    // The same words twice with different settings: each is judged, never both by the first one's.
    'cd /w/other && git am /w/patches/changes.patch; GIT_WORK_TREE=/w/slate git am /w/patches/changes.patch',
    'cd /w/other && GIT_WORK_TREE=/w/nowhere git am /w/patches/changes.patch; cd /w/slate && git am /w/patches/changes.patch',
  ]) {
    const said = await why(command)
    if (!said.includes(HELD) || !said.includes('issue #978 in slate')) notHeld.push(`${command}: ${said.slice(0, 200)}`)
  }
  // Where the guard cannot tell the working folder, a patch changing a look file is held, saying why.
  for (const [command, says] of [
    ['cd /w/other && git --work-tree="$W" am /w/patches/changes.patch', 'names its working folder as $W'],
    ['cd /w/other && git --work-tree=/w/gone am /w/patches/changes.patch', 'which repository and working folder'],
    ['export GIT_WORK_TREE=/w/slate; cd /w/other; git am /w/patches/changes.patch', 'GIT_WORK_TREE'],
    ['export GIT_DIR=/w/slate/.git && cd /w/other && git am /w/patches/changes.patch', 'GIT_DIR'],
  ] as const) {
    const said = await why(command)
    if (!said.includes('app/globals.css') || !said.includes(says)) notHeld.push(`${command}: ${said.slice(0, 300)}`)
  }
  expect(notHeld).toEqual([])
  expect(w.ran).toEqual([])
  // One step short: run where its issue is answered, a patch changing no look file wherever it lands,
  // a working folder in no project, and git apply, which changes the folder it runs in.
  const asked: string[] = []
  for (const command of [
    'cd /w/other && git am /w/patches/changes.patch',
    'cd /w/other && git --work-tree=/w/slate am /w/patches/notes.patch',
    'cd /w/other && git --work-tree="$W" am /w/patches/notes.patch',
    'cd /w/other && git --work-tree=/w/nowhere am /w/patches/changes.patch',
    'cd /w/other && git --work-tree=/w/slate apply /w/patches/changes.patch',
  ]) {
    const said = await why(command)
    if (said) asked.push(`${command}: ${said.slice(0, 200)}`)
  }
  expect(asked).toEqual([])
  expect(w.ran.length).toBe(5)
})

// #3337 (Dan, 2026-11-20, added to the issue): a cherry-pick or revert of a merge commit with a
// mainline number brings in what the merge holds against the parent it names. The guard asked
// `git log -m --first-parent` and dropped the number, so a look changing file that differs only
// against the second parent arrived unasked. Measured with git 2.51.1 on a merge whose stylesheet
// differs only against its second parent: `git cherry-pick -m 2`, `--mainline 2`, `--mainline=2` and
// `-m2` each changed the stylesheet alone, `-m 1` the notes alone, and `git diff <merge>^2 <merge>`
// named the stylesheet where the first parent's list named only the notes.
test('#3337: a cherry-pick or revert of a merge with a mainline number is read against the parent it names', withKit, async ($, on) => {
  const w = world($, on, { files: { '/w/slate/app/globals.css': 'a{}\n' } })
  // The merge abc1234 (C1): against its first parent it changes the notes, against its second the stylesheet.
  w.gitSays[`/w/slate ${PICKS} abc1234 --`] = `\u0001${C1}\0\n${NOTES_ONLY}`
  w.gitSays['/w/slate rev-list --no-walk abc1234 --'] = `${C1}\n`
  w.gitSays[`/w/slate ${DIFF} ${C1}^2 ${C1}`] = CSS
  w.gitSays[`/w/slate ${DIFF} ${C1} ${C1}^2`] = CSS
  const notHeld: string[] = []
  for (const command of [
    'git cherry-pick -m 2 abc1234',
    'git cherry-pick --mainline 2 abc1234',
    'git cherry-pick --mainline=2 abc1234',
    'git cherry-pick -x -m2 abc1234',
    'git revert -m 2 abc1234',
    'git revert --no-edit --mainline 2 abc1234',
    'git revert --mainline=2 abc1234',
    'git revert -m2 abc1234',
  ]) {
    const why = refusalOf(await call($, { tool: 'Bash', command }))
    if (!why.includes(HELD) || !why.includes('issue #978 in slate') || !why.includes('names no file')) notHeld.push(`${command}: ${why.slice(0, 200)}`)
  }
  expect(notHeld).toEqual([])
  expect(w.ran).toEqual([])
  // The questions put to git: each commit named, then its files against that parent, turned round for a revert.
  w.gitRuns.length = 0
  await call($, { tool: 'Bash', command: 'git cherry-pick -m 2 abc1234' })
  await call($, { tool: 'Bash', command: 'git revert -m 2 abc1234' })
  expect(w.gitRuns.filter(g => / (rev-list|diff|log) /.test(g))).toEqual([
    'git -C /w/slate rev-list --no-walk abc1234 --',
    `git -C /w/slate ${DIFF} ${C1}^2 ${C1}`,
    'git -C /w/slate rev-list --no-walk abc1234 --',
    `git -C /w/slate ${DIFF} ${C1} ${C1}^2`,
  ])
  // A revert takes away the file the merge added against that parent.
  w.files['/w/slate/app/page.html'] = '<main/>\n'
  w.gitSays[`/w/slate ${DIFF} ${C1} ${C1}^2`] = 'D\0app/page.html\0'
  expect(refusalOf(await call($, { tool: 'Bash', command: 'git revert -m 2 abc1234' }))).toContain('app/page.html')
  // A range is read commit by commit, each against that parent.
  w.gitSays['/w/slate rev-list --no-walk main..other-branch --'] = `${C2}\n${C1}\n`
  w.gitSays[`/w/slate ${DIFF} ${C2}^2 ${C2}`] = NOTES_ONLY
  expect(refusalOf(await call($, { tool: 'Bash', command: 'git cherry-pick -m 2 main..other-branch' }))).toContain(HELD)
  expect(w.ran).toEqual([])
  // One step short: the first parent reads as before, and a second parent that brings no look file runs.
  w.gitSays[`/w/slate ${DIFF} ${C1}^2 ${C1}`] = NOTES_ONLY
  w.gitSays[`/w/slate ${DIFF} ${C1} ${C1}^2`] = NOTES_ONLY
  const asked: string[] = []
  for (const command of ['git cherry-pick -m 1 abc1234', 'git revert --mainline 1 abc1234', 'git cherry-pick -m1 abc1234', 'git cherry-pick -m 2 abc1234', 'git revert --mainline=2 abc1234', 'git cherry-pick -m 2 main..other-branch']) {
    const why = refusalOf(await call($, { tool: 'Bash', command }))
    if (why) asked.push(`${command}: ${why.slice(0, 200)}`)
  }
  expect(asked).toEqual([])
  expect(w.ran.length).toBe(6)
})

test('#3337: a mainline number the guard cannot read, or a commit with no such parent, holds the cherry-pick or revert', withKit, async ($, on) => {
  const w = world($, on, { files: { '/w/slate/app/globals.css': 'a{}\n' } })
  // Read against the first parent, as before, each would run: the merge brings in notes alone there.
  w.gitSays[`/w/slate ${PICKS} abc1234 --`] = `\u0001${C1}\0\n${NOTES_ONLY}`
  w.gitSays['/w/slate rev-list --no-walk abc1234 --'] = `${C1}\n`
  const wrong: string[] = []
  const held = async (command: string, ...says: string[]) => {
    const why = refusalOf(await call($, { tool: 'Bash', command }))
    if (!why.includes('could not') || says.some(s => !why.includes(s))) wrong.push(`${command}: ${why.slice(0, 300)}`)
  }
  const WRITE_IT = 'Write the mainline number as -m and a whole number'
  for (const command of [
    'git cherry-pick -m "$N" abc1234',
    'git cherry-pick --mainline=two abc1234',
    'git cherry-pick -m 0 abc1234',
    'git cherry-pick --mainl=2 abc1234',
    'git cherry-pick -xm2 abc1234',
    'git cherry-pick -m 1 -m 2 abc1234',
    'git cherry-pick -m 2 --no-mainline abc1234',
    'git revert -m "$N" abc1234',
    'git revert --main=2 abc1234',
    'git revert -nm 2 abc1234',
  ])
    await held(command, 'mainline number', WRITE_IT, 'Nothing is asked of Dan for this.')
  // The commit has no second parent (git's own words, 2.51.1): git cannot list its files against one.
  w.gitSays[`/w/slate ${DIFF} ${C1}^2 ${C1}`] = { fails: `fatal: ambiguous argument '${C1}^2': unknown revision or path not in the working tree.` }
  await held('git cherry-pick -m 2 abc1234', `against its parent 2`, 'unknown revision')
  // git cannot name the commits, or names what is no commit.
  delete w.gitSays['/w/slate rev-list --no-walk abc1234 --']
  await held('git cherry-pick -m 2 abc1234', 'git rev-list --no-walk abc1234 -- exited 128')
  w.gitSays['/w/slate rev-list --no-walk abc1234 --'] = 'warning: something else\n'
  await held('git revert -m 2 abc1234', 'could not read as a list of commits')
  // More commits than the guard reads one by one.
  w.gitSays['/w/slate rev-list --no-walk main..other-branch --'] = Array.from({ length: 51 }, (_, i) => `${String(i).padStart(2, '0')}${'a'.repeat(38)}\n`).join('')
  await held('git cherry-pick -m 2 main..other-branch', '51 commits')
  expect(wrong).toEqual([])
  expect(w.ran).toEqual([])
})

// #1136: what git itself changes is judged too (Dan, 2026-10-13): a checkout of a path or a restore
// puts back a look changing file, git rm and git mv take one away, and none had a round asked.
test('git checkout of a path, git restore, git rm and git mv of a look changing file are held without a settled round', withKit, async ($, on) => {
  const w = world($, on)
  for (const [command, shown] of [
    ['git checkout main -- app/globals.css', 'app/globals.css'],
    ['git restore app/page.tsx', 'app/page.tsx'],
    ['git rm components/Header.tsx', 'components/Header.tsx'],
    ['git mv app/old.css app/new.css', 'app/old.css'],
    ['git -C /w/slate checkout HEAD~1 -- tailwind.config.ts', 'tailwind.config.ts'],
  ] as [string, string][]) {
    const why = refusalOf(await call($, { tool: 'Bash', command }))
    expect([command, why.includes('issue #978 in slate'), why.includes(shown)]).toEqual([command, true, true])
  }
  expect(w.ran).toEqual([])
})

test('git putting back a file that changes no look, or a test, runs; a pathspec git matches across folders is held as one it cannot follow', withKit, async ($, on) => {
  const w = world($, on)
  expect(refusalOf(await call($, { tool: 'Bash', command: 'git checkout main -- lib/sync.ts' }))).toBe('')
  expect(refusalOf(await call($, { tool: 'Bash', command: 'git restore app/page.test.tsx' }))).toBe('')
  expect(w.ran.length).toBe(2)
  const why = refusalOf(await call($, { tool: 'Bash', command: "git checkout main -- '*.css'" }))
  expect(why).toContain('*.css')
  expect(w.ran.length).toBe(2)
})

// #2395: a write reaching a whole folder (a find -exec on it, a macOS cp -R of a folder ending in a
// slash, rm -r, a git checkout of a folder) reaches every file under it, as the area check reads it
// (underTree). Judged as the one folder path, which is no look changing name, every one ran unasked.
test('#2395: a write reaching a whole folder is judged by every file under it, and by every file a copy lands there', withKit, async ($, on) => {
  const w = world($, on, {
    files: {
      '/w/slate/app/page.tsx': 'export default function Page() { return <main /> }\n',
      '/w/slate/app/api/route.ts': 'export const GET = () => 1\n',
      '/w/slate/lib/date.ts': 'export const d = 1\n',
      '/w/slate/kit/Card.tsx': 'export const Card = () => <div />\n',
      '/w/slate/docs/notes/a.md': 'notes\n',
      '/w/slate/docs/notes/b.json': '{}\n',
      '/w/slate/other/page.tsx': 'export default function Other() { return <main /> }\n',
    },
  })
  for (const [command, shown] of [
    ['cd /w/slate && cp -R lib/ app/', 'app/page.tsx'],
    ["cd /w/slate && find app -name '*.tsx' -exec sed -i '' 's/a/b/' {} +", 'app/page.tsx'],
    ['cd /w/slate && rm -rf app', 'app/page.tsx'],
    ['cd /w/slate && git checkout main -- app', 'app/page.tsx'],
    // A copy lands its source's files under the destination, which need not hold them yet.
    ['cd /w/slate && cp -R kit/ lib/', 'lib/Card.tsx'],
  ] as [string, string][]) {
    const why = refusalOf(await call($, { tool: 'Bash', command }))
    expect([command, why.includes('issue #978 in slate'), why.includes(shown)]).toEqual([command, true, true])
  }
  expect(w.ran).toEqual([])
  // A folder holding no look changing file runs, and a screen file outside it is never swept in.
  for (const command of [
    "cd /w/slate && find docs/notes -type f -exec sed -i '' 's/a/b/' {} +",
    'cd /w/slate && cp -R lib/ docs/notes/',
    'cd /w/slate && rm -rf docs/notes',
  ])
    expect([command, refusalOf(await call($, { tool: 'Bash', command }))]).toEqual([command, ''])
  expect(w.ran.length).toBe(3)
})

test('#2395: a whole folder whose files git cannot list is held, saying so; one in no checkout is in no project', withKit, async ($, on) => {
  const w = world($, on, { files: { '/w/slate/docs/notes/a.md': 'notes\n', '/tmp/kit/Card.tsx': 'x\n' } })
  w.ctl.lsFilesFails = true
  const why = refusalOf(await call($, { tool: 'Bash', command: "cd /w/slate && find docs/notes -type f -exec sed -i '' 's/a/b/' {} +" }))
  expect(why).toContain('docs/notes')
  expect(why).toContain('cannot be listed')
  expect(w.ran).toEqual([])
  w.ctl.lsFilesFails = false
  // A copy from a folder in no checkout cannot say what it lands, so it is held too.
  const from = refusalOf(await call($, { tool: 'Bash', command: 'cd /w/slate && cp -R /tmp/kit/ docs/notes/' }))
  expect(from).toContain('/tmp/kit')
  expect(w.ran).toEqual([])
  // A folder in no checkout, written from one in no checkout, is in no project.
  expect(refusalOf(await call($, { tool: 'Bash', command: 'cp -R /tmp/kit/ /tmp/out/' }))).toBe('')
  expect(w.ran.length).toBe(1)
})

// #2792: on 2026-11-11 a read only review agent cloned a repository into the session's notes folder
// to read it, and `rm -rf` of that copy was held as an unsettled design change, twice, so two copies
// (about 4 GB) were left behind. Taking away a throwaway copy there, or in the session's scratchpad,
// changes no screen of any product.
test("#2792: taking away a throwaway copy of a repository in the session notes folder, or in the session's scratchpad, runs unasked; a write there, and a delete anywhere else, is held as before", withKit, async ($, on) => {
  const copy = (root: string) => ({ [`${root}/app/page.tsx`]: 'export default function Page() { return <main /> }\n', [`${root}/app/globals.css`]: 'a{}\n' })
  const w = world($, on, { files: { ...copy(COPY_IN_NOTES), ...copy(COPY_IN_SCRATCH), ...copy(COPY_IN_SLATE), ...copy('/w/slate') } })
  const passes = [
    `rm -rf ${COPY_IN_NOTES}`,
    'rm -rf ~/.claude/state/session-notes/-w-slate/s1/review/slate-copy',
    `cd ${NOTES_FOLDER}/review && rm -rf slate-copy`,
    `rm -f ${COPY_IN_NOTES}/app/page.tsx`,
    `rm -rf ${NOTES_FOLDER}/review/slate-*`,
    `rm -rf ${COPY_IN_SCRATCH}`,
    `rm ${COPY_IN_SCRATCH}/app/globals.css`,
  ]
  for (const command of passes) expect([command, refusalOf(await call($, { tool: 'Bash', command }))]).toEqual([command, ''])
  expect(w.ran.length).toBe(passes.length)
  // Listing the copy's files is what a busy Mac is slowest at, so a copy being taken away is never listed.
  expect(w.gitRuns.filter(g => g.includes('ls-files'))).toEqual([])
  // Still held: a write into the copy, which a push could carry to the product; a delete in a folder
  // only shaped like the notes folder; one reaching out of it; and one in the project itself.
  for (const [command, shown] of [
    [`printf 'a{color:red}' > ${COPY_IN_NOTES}/app/globals.css`, 'app/globals.css'],
    [`rm -rf ${COPY_IN_SLATE}`, 'app/page.tsx'],
    [`rm -rf ${NOTES_FOLDER}/../../../../../../../w/slate/app`, 'app/page.tsx'],
    [`rm -rf ${COPY_IN_NOTES} /w/slate/app`, 'app/page.tsx'],
    ['cd /w/slate && rm -rf app', 'app/page.tsx'],
  ] as [string, string][]) {
    const why = refusalOf(await call($, { tool: 'Bash', command }))
    expect([command, why.includes(shown)]).toEqual([command, true])
  }
  expect(w.ran.length).toBe(passes.length)
})

// #2934: a removal whose name the shell fills in, a variable the command never sets or a command's
// output, reached no judged target at all, so `cd /w/slate && rm -rf "$TARGET"` ran unasked in the
// project itself: mod-kit gives such a word neither a path nor a folder. Its value may be any file,
// anywhere, so it is held as a removal the guard cannot follow, after a cd into the session notes
// folder too, where the value may climb out. A variable the command sets to a plain name is judged
// by that name, and one every assignment gives bare mktemp output names a new file (#2171).
test('#2934: a removal of a name a shell variable or a command\'s output fills in is held as one the guard cannot follow; one set to a plain name is judged by it', withKit, async ($, on) => {
  const w = world($, on, { files: { '/w/slate/app/page.tsx': 'export default function Page() { return <main /> }\n', '/w/slate/app/globals.css': 'a{}\n' } })
  for (const [command, word, kind] of [
    ['cd /w/slate && rm -rf "$TARGET"', '$TARGET', "a shell variable's value"],
    ['rm -rf "$TARGET"', '$TARGET', "a shell variable's value"],
    ['cd /w/slate && rm -f app/$NAME', 'app/$NAME', "a shell variable's value"],
    ['cd /w/slate && mv "$FROM" /tmp/kept', '$FROM', "a shell variable's value"],
    ['cd /w/slate && rm -rf $(cat list.txt)', '$(cat list.txt)', "a command's output"],
    ['cd /w/slate && rm -rf `cat list.txt`', '`cat list.txt`', "a command's output"],
    // The rev-parse Dan trusts to name no file a script is handed (#1832) names the checkout itself here.
    ['rm -rf "$(git rev-parse --show-toplevel)"', '$(git rev-parse --show-toplevel)', "a command's output"],
    [`cd ${NOTES_FOLDER} && rm -rf "$TARGET"`, '$TARGET', "a shell variable's value"],
    [`cd ${NOTES_FOLDER}/review && rm -rf $(cat list.txt)`, '$(cat list.txt)', "a command's output"],
    // What git takes away (#1136) the same: git rm, and the source git mv moves.
    ['cd /w/slate && git rm -r "$TARGET"', '$TARGET', "a shell variable's value"],
    ['cd /w/slate && git rm $(cat list.txt)', '$(cat list.txt)', "a command's output"],
    ['cd /w/slate && git mv "$FROM" docs/kept', '$FROM', "a shell variable's value"],
    // A temp variable given another value as well may hold any name.
    ['cd /w/slate && D=$(mktemp -d); D=$OTHER; rm -rf "$D"', '$D', "a shell variable's value"],
  ] as [string, string, string][]) {
    const why = refusalOf(await call($, { tool: 'Bash', command }))
    expect({ command, held: why.includes(`where the command takes away ${word} could not be followed`) && why.includes(kind) }).toEqual({ command, held: true })
  }
  // A screen file under a folder a variable names is said to be taken away too, never written.
  expect(refusalOf(await call($, { tool: 'Bash', command: 'rm -f "$ROOT/app/page.tsx"' }))).toContain('where the command takes away $ROOT/app/page.tsx could not be followed')
  expect(w.ran).toEqual([])
  // Set to a plain name: judged by it, so app waits on the issue's answer as app itself does.
  const app = refusalOf(await call($, { tool: 'Bash', command: 'TARGET=app; cd /w/slate && rm -rf "$TARGET"' }))
  expect([app.includes('app/page.tsx'), app.includes('could not be followed')]).toEqual([true, false])
  for (const command of [
    'TARGET=notes; cd /w/slate && rm -rf "$TARGET"',
    'D=$(mktemp -d); cd /w/slate && rm -rf "$D"',
    'cd /w/slate && T=$(mktemp); git show HEAD:app/page.tsx > "$T"; rm -f "$T"',
    // A folder variable names a folder outside every screen path here, as #1953 reads it.
    'rm -rf "$TMPDIR"',
  ]) expect([command, refusalOf(await call($, { tool: 'Bash', command }))]).toEqual([command, ''])
  expect(w.ran.length).toBe(4)
})

// On 2026-11-13 `find tools tests -name "lr_history*.pyc" -delete`, clearing bytecode before a test
// run, was held as taking away tools/blindtest/template.html: a find -delete was judged as taking away
// every file under the folders it starts from, whatever its -name said. One whose names no look
// changing file can have takes none away; one whose names may be one, or that anything may widen
// (an -o, a !, a -path), or whose name a variable fills in, is judged by every file under it.
test('a find -delete limited to names no look changing file can have runs; one that may reach one is held', withKit, async ($, on) => {
  const w = world($, on, { files: { '/w/slate/tools/blindtest/template.html': '<p>x</p>\n', '/w/slate/tools/__pycache__/lr_history.cpython-312.pyc': 'x', '/w/slate/tests/test_lr.py': 'x\n' } })
  for (const command of [
    'cd /w/slate && find tools tests -name "lr_history*.pyc" -delete',
    "cd /w/slate && find . -type f -iname '*.PYC' -delete",
    "find /w/slate/tools -name '*.pyc' -mtime +1 -delete",
  ]) expect([command, refusalOf(await call($, { tool: 'Bash', command }))]).toEqual([command, ''])
  expect(w.ran.length).toBe(3)
  for (const command of [
    "cd /w/slate && find tools -name '*.html' -delete",
    "cd /w/slate && find tools -iname 'TEMPLATE.*' -delete",
    "cd /w/slate && find tools -name x -o -name '*.pyc' -delete",
    "cd /w/slate && find tools ! -name '*.pyc' -delete",
    'cd /w/slate && find tools -name "$P" -delete',
    'cd /w/slate && find tools -delete',
  ]) expect([command, refusalOf(await call($, { tool: 'Bash', command })).includes('tools/blindtest/template.html')]).toEqual([command, true])
  // A name no look changing file has, which a mod's TypeScript hook file may have, is no such limit.
  expect(refusalOf(await call($, { tool: 'Bash', command: "cd /w/slate && find tools -name '*.ts' -delete" }))).toContain('tools/blindtest/template.html')
  expect(w.ran.length).toBe(3)
})

// #2960: the #2934 hold reached a name a variable or a command's output fills in only where that is
// the last part, so `cd /w/slate && rm -rf "$ROOT/app"` still ran unasked: `app` is no look changing
// name, and mod-kit gives a word built on a variable it cannot follow neither a path nor a folder. A
// removal anywhere under such a folder may take a whole screen folder away, so it is held as one the
// guard cannot follow, wherever it runs. A folder the command makes with bare mktemp (#2171) or the
// temp folder itself names no screen, unless the name climbs out of it.
test("#2960: a removal under a folder a shell variable or a command's output fills in is held as one the guard cannot follow; one in a new temp folder runs", withKit, async ($, on) => {
  const w = world($, on, { files: { '/w/slate/app/page.tsx': 'export default function Page() { return <main /> }\n', '/w/slate/app/globals.css': 'a{}\n' } })
  for (const [command, word, kind] of [
    ['cd /w/slate && rm -rf "$ROOT/app"', '$ROOT/app', "a shell variable's value"],
    ['rm -rf "$ROOT/app"', '$ROOT/app', "a shell variable's value"],
    ['cd /w/slate && rm -rf $ROOT/app', '$ROOT/app', "a shell variable's value"],
    ['cd /w/slate && rm -rf "${ROOT:?}/app"', '${ROOT:?}/app', "a shell variable's value"],
    ['cd /w/slate && rm -rf "$PWD/app"', '$PWD/app', "a shell variable's value"],
    ['cd /w/slate && rm -rf "$OLDPWD/app"', '$OLDPWD/app', "a shell variable's value"],
    ['cd /w/slate && mv "$ROOT/app" /tmp/kept', '$ROOT/app', "a shell variable's value"],
    ['cd /w/slate && git rm -r "$ROOT/app"', '$ROOT/app', "a shell variable's value"],
    ['cd /w/slate && rm -rf "$(git rev-parse --show-toplevel)/app"', '$(git rev-parse --show-toplevel)/app', "a command's output"],
    ['cd /w/slate && rm -rf "$(cat root.txt)/app"', '$(cat root.txt)/app', "a command's output"],
    [`cd ${NOTES_FOLDER} && rm -rf "$ROOT/app"`, '$ROOT/app', "a shell variable's value"],
    // A temp folder's name that climbs out of it, or one given another value too, may be anywhere.
    ['D=$(mktemp -d); cd /w/slate && rm -rf "$D/../app"', '$D/../app', "a shell variable's value"],
    ['cd /w/slate && rm -rf "$TMPDIR/../../w/slate/app"', '$TMPDIR/../../w/slate/app', "a shell variable's value"],
    ['cd /w/slate && D=$(mktemp -d); D=$OTHER; rm -rf "$D/sub"', '$D/sub', "a shell variable's value"],
  ] as [string, string, string][]) {
    const why = refusalOf(await call($, { tool: 'Bash', command }))
    expect({ command, held: why.includes(`where the command takes away ${word} could not be followed`) && why.includes(kind) }).toEqual({ command, held: true })
  }
  expect(w.ran).toEqual([])
  for (const command of [
    'D=$(mktemp -d); cd /w/slate && rm -rf "$D/sub"',
    // A screen file's name in it too, since the folder is new (until #2960 held as one not followed).
    'cd /w/slate && D=$(mktemp -d); rm -f "${D}/page.tsx"',
    'cd /w/slate && rm -rf "$TMPDIR/build-cache"',
    // A variable set to a plain name has a path, judged by it, outside every screen path here.
    'R=/w/slate/notes; rm -rf "$R/old"',
    // Every $ in single quotes is text: the folder is named `$ROOT`, in no screen path.
    "cd /w/slate && rm -rf '$ROOT/old'",
  ]) expect([command, refusalOf(await call($, { tool: 'Bash', command }))]).toEqual([command, ''])
  expect(w.ran.length).toBe(5)
})

test("a subagent is refused like the main session and told to stop and report; Dan's answer in the main session lets its retry through", withKit, async ($, on) => {
  const w = world($, on, { agents: ['agent-a1'] })
  const r = await call($, { tool: 'Edit', file_path: '/w/slate-wt/app/globals.css', old_string: 'a{}', new_string: 'a{color:red}', agentId: 'agent-a1' })
  const why = refusalOf(r)
  expect(why).toContain('app/globals.css')
  expect(why).toContain('Stop')
  expect(why).toContain('report')
  expect(w.ran).toEqual([])
  // A subagent asking Dan itself is refused.
  const own = await askSkip($, w, why, SKIP_YES, { agentId: 'agent-a1' })
  expect(refusalOf(own)).toContain('Only the main session asks Dan')
  const ownSettled = await askSettled($, w, SETTLED_YES, { agentId: 'agent-a1' })
  expect(refusalOf(ownSettled)).toContain('Only the main session asks Dan')
  expect(w.asked).toEqual([])
  // The main session asks about the agent's refused call, and is told to have the agent try again.
  const answered = await askSkip($, w, why, SKIP_YES)
  expect(contextOf(answered)).toContain('agent')
  expect(w.store['record:/w/slate|issue:978']).toMatchObject({ kind: 'skipped' })
  const again = await call($, { tool: 'Edit', file_path: '/w/slate-wt/app/globals.css', old_string: 'a{}', new_string: 'a{color:red}', agentId: 'agent-a1' })
  expect(refusalOf(again)).toBe('')
  expect(w.ran.length).toBe(1)
  // A subagent's shell write is caught too.
  w.branches['/w/slate-wt'] = '980-other'
  const sh = await call($, { tool: 'Bash', command: "echo 'x' > /w/slate-wt/app/a.css", agentId: 'agent-a1' })
  expect(refusalOf(sh)).toContain('Stop')
})

test('it fails closed, saying so, when the issue or branch cannot be told or the record cannot be read', withKit, async ($, on) => {
  const w = world($, on)
  w.branches['/w/slate'] = 'UNREADABLE'
  const a = refusalOf(await call($, PAGE))
  expect(a).toContain('could not tell which issue or branch')
  expect(a).toContain('app/page.tsx')
  // A detached head names no branch.
  w.branches['/w/slate'] = ''
  expect(refusalOf(await call($, PAGE))).toContain('could not tell which issue or branch')
  // A path the disk cannot place in a checkout.
  expect(refusalOf(await call($, { tool: 'Write', file_path: '/w/locked/x.css', content: '' }))).toContain('could not tell which issue or branch')
  // The store cannot be read: refused, never read as no answer, nor as an answer.
  w.branches['/w/slate'] = '978-design-round-guard'
  w.ctl.storeGetFails = true
  expect(refusalOf(await call($, PAGE))).toContain('could not be read')
  expect(w.ran).toEqual([])
  // #1145: every card it drew led in plain words, the file after.
  const reasons = w.cards.map(c => String((c as { reason?: string }).reason))
  expect(reasons.length).toBe(4)
  for (const r of reasons) expect({ r, plain: r.startsWith('Claude wants to make an edit that may change how something looks on screen') }).toEqual({ r, plain: true })
  // Dan's answer that cannot be recorded is said, and records nothing.
  w.ctl.storeGetFails = false
  w.ctl.storeSetFails = true
  expect(contextOf(await askSettled($, w, SETTLED_YES, {}, { path: '/w/slate' }))).toContain('could not be recorded')
  expect(refusalOf(await call($, PAGE))).toContain(SKIP_QUESTION)
})

test('a file in no checkout passes (a design round switcher in the scratchpad), and so does a plain Swift file; a SwiftUI view is held', withKit, async ($, on) => {
  const w = world($, on, { files: { '/w/slate/Sources/Main.swift': 'import SwiftUI\nstruct Main: View { var body: some View { Text("x") } }\n', '/w/slate/Sources/Date.swift': 'import Foundation\n' } })
  expect(refusalOf(await call($, { tool: 'Write', file_path: '/private/tmp/claude-501/x/scratchpad/round1/switcher.html', content: '<!doctype html>' }))).toBe('')
  expect(refusalOf(await call($, { tool: 'Edit', file_path: '/w/slate/Sources/Date.swift', old_string: 'import Foundation', new_string: 'import Foundation\nlet x = 1' }))).toBe('')
  expect(refusalOf(await call($, { tool: 'Edit', file_path: '/w/slate/Sources/Main.swift', old_string: 'Text("x")', new_string: 'Text("y")' }))).toContain(SKIP_QUESTION)
  // A new Swift file declaring a view is held as it is written.
  expect(refusalOf(await call($, { tool: 'Write', file_path: '/w/slate/Sources/New.swift', content: 'import SwiftUI\n' }))).toContain(SKIP_QUESTION)
  expect(w.ran.length).toBe(2)
})

test('the default branch is held for this session only: a no there does not carry into the next session', withKit, async ($, on) => {
  const w = world($, on)
  w.branches['/w/slate'] = 'main'
  const why = refusalOf(await call($, PAGE))
  expect(why).toContain('main in slate, for this session')
  await askSkip($, w, why, SKIP_YES)
  expect(refusalOf(await call($, PAGE))).toBe('')
  expect(Object.keys(w.store)).toEqual(['record:/w/slate|branch:main|session:s1'])
})

// #1306: an agent worktree's branch names no issue, whatever digits its random id holds, so a no there
// is kept under that branch and never under issues its id happens to spell, where every later agent
// whose id spelled them too would inherit it without Dan being asked.
test("an agent worktree's branch is keyed by its own name, so another agent's branch sharing its digits is still asked", withKit, async ($, on) => {
  const w = world($, on)
  w.branches['/w/slate'] = 'worktree-agent-ad4e7831d26de84f8'
  const why = refusalOf(await call($, PAGE))
  expect(why).toContain('branch worktree-agent-ad4e7831d26de84f8 in slate')
  expect(why).not.toContain('issue #')
  await askSkip($, w, why, SKIP_YES)
  expect(Object.keys(w.store)).toEqual(['record:/w/slate|branch:worktree-agent-ad4e7831d26de84f8'])
  expect(refusalOf(await call($, PAGE))).toBe('')
  w.branches['/w/slate'] = 'worktree-agent-a26c84e7831f0b1c2'
  expect(refusalOf(await call($, PAGE))).toContain(SKIP_QUESTION)
})

// #1740: twice on 2026-10-24/25 (#1563, #1727) Dan's Skip them was kept under a builder's starting
// branch, worktree-agent-<id>, the builder then renamed its branch to name the issue, and the guard
// read that issue, found no answer and asked him again. His skip there now carries to the issues the
// SAME worktree's later branch names, and only there: another worktree, the main checkout, and the
// issue itself everywhere else are still asked (#1306's guarantee), and nothing is kept under the
// issue.
const WT2_PAGE = { tool: 'Edit', file_path: '/w/slate-wt2/app/page.tsx', old_string: 'p-4', new_string: 'p-6' }
test("#1740: a skip on a builder's worktree-agent branch carries to the issue its renamed branch names, in that worktree only", withKit, async ($, on) => {
  const w = world($, on)
  w.branches['/w/slate'] = 'main'
  w.branches['/w/slate-wt'] = 'worktree-agent-a7f3c2d1e0b9a8c7d'
  const why = refusalOf(await call($, { ...WT_PAGE }))
  expect(why).toContain('branch worktree-agent-a7f3c2d1e0b9a8c7d in slate')
  await askSkip($, w, why, SKIP_YES)
  // The builder renames its branch to name its issue: the same worktree is not asked again.
  w.branches['/w/slate-wt'] = 'goal-box-1563'
  expect(refusalOf(await call($, { ...WT_PAGE }))).toBe('')
  // Nor after a second rename, to a branch naming two issues.
  w.branches['/w/slate-wt'] = 'late-followups-1563-1727'
  expect(refusalOf(await call($, { ...WT_PAGE }))).toBe('')
  // Another worktree on a branch naming the same issue is asked, as is the main checkout.
  w.branches['/w/slate-wt2'] = 'goal-box-1563'
  const other = refusalOf(await call($, WT2_PAGE))
  expect(other).toContain(SKIP_QUESTION)
  expect(other).toContain('issue #1563 in slate')
  w.branches['/w/slate'] = '1563-goal-box'
  expect(refusalOf(await call($, PAGE))).toContain(SKIP_QUESTION)
  // Nothing is kept under the issue itself, where any checkout would read it.
  expect(Object.keys(w.store).filter(k => k.startsWith('record:')).sort()).toEqual([
    'record:/w/slate|branch:worktree-agent-a7f3c2d1e0b9a8c7d',
    'record:/w/slate|worktree:/w/slate-wt',
  ])
})

test('#1740: only a skip on a worktree-agent branch carries; a skip on any other branch, and a settled round, do not', withKit, async ($, on) => {
  const w = world($, on)
  w.branches['/w/slate'] = 'main'
  // A skip on an ordinary branch of the worktree is that branch's, and a rename is asked again.
  w.branches['/w/slate-wt'] = 'feat-empty-states'
  await askSkip($, w, refusalOf(await call($, { ...WT_PAGE })), SKIP_YES)
  w.branches['/w/slate-wt'] = 'empty-states-1563'
  expect(refusalOf(await call($, { ...WT_PAGE }))).toContain(SKIP_QUESTION)
  // A settled round on an agent branch settles that branch's design, and is not carried.
  w.branches['/w/slate-wt2'] = 'worktree-agent-b8e4d3c2f1a0b9c8e'
  const id = idIn(refusalOf(await call($, WT2_PAGE)))
  if (!id) throw new Error('no refused call named')
  await askSettled($, w, SETTLED_YES, {}, { call: id })
  expect(refusalOf(await call($, WT2_PAGE))).toBe('')
  w.branches['/w/slate-wt2'] = 'chart-1727'
  expect(refusalOf(await call($, WT2_PAGE))).toContain(SKIP_QUESTION)
  expect(Object.keys(w.store).some(k => k.includes('|worktree:'))).toBe(false)
})

// #1904: a refused builder's skip question named its throwaway branch, "branch
// worktree-agent-a09a06788b6ba53ab in claude-config" (2026-10-29, for #1859), rather than the issue Dan
// knows. The main session now names the issue the builder works on, as metadata "issue", and Dan reads
// that issue, said to hold for this builder only. Only the label changes: his answer is kept where it
// was, under the branch and its worktree (#1740), never the issue, so no other checkout reads it (#1306).
test("#1904: a builder's skip question names the issue the main session gives, while the answer stays with that worktree", withKit, async ($, on) => {
  const w = world($, on)
  w.branches['/w/slate'] = 'main'
  w.branches['/w/slate-wt'] = 'worktree-agent-a09a06788b6ba53ab'
  const why = refusalOf(await call($, { ...WT_PAGE, agentId: 'agent-a1' }))
  expect(why).toContain('branch worktree-agent-a09a06788b6ba53ab in slate')
  const answered = await askSkip($, w, why, SKIP_YES, {}, { issue: 1859 })
  const q = w.asked[0]?.questions[0]
  if (!q) throw new Error('Dan was asked no question')
  expect(q.question).toContain('This is for issue #1859 in slate (this builder only);')
  expect(q.question).not.toContain('worktree-agent')
  expect(q.options[0]?.description).toContain('issue #1859 in slate (this builder only)')
  expect(contextOf(answered)).toContain(`Dan answered ${SKIP_YES}`)
  // Kept where it always was: the branch and its worktree, never the issue.
  expect(Object.keys(w.store).filter(k => k.startsWith('record:')).sort()).toEqual([
    'record:/w/slate|branch:worktree-agent-a09a06788b6ba53ab',
    'record:/w/slate|worktree:/w/slate-wt',
  ])
  expect(w.store['record:/w/slate|branch:worktree-agent-a09a06788b6ba53ab']).toMatchObject({ kind: 'skipped', label: 'issue #1859 in slate (this builder only)' })
  // The builder goes on unasked, and after renaming its branch to name the issue; another worktree on
  // the issue's own branch, and the main checkout, are still asked.
  expect(refusalOf(await call($, { ...WT_PAGE, agentId: 'agent-a1' }))).toBe('')
  w.branches['/w/slate-wt'] = 'design-guard-1859'
  expect(refusalOf(await call($, { ...WT_PAGE, agentId: 'agent-a1' }))).toBe('')
  w.branches['/w/slate-wt2'] = 'goal-box-1859'
  expect(refusalOf(await call($, WT2_PAGE))).toContain(SKIP_QUESTION)
  w.branches['/w/slate'] = '1859-design-guard'
  expect(refusalOf(await call($, PAGE))).toContain(SKIP_QUESTION)
})

test('#1904: an issue on the skip question renames only a builder branch, and one that is no number is refused with nothing asked', withKit, async ($, on) => {
  const w = world($, on)
  // An issue's own branch: the question names that issue, whatever the metadata gives.
  await askSkip($, w, refusalOf(await call($, PAGE)), SKIP_YES, {}, { issue: 1859 })
  expect(w.asked[0]?.questions[0]?.question).toContain('This is for issue #978 in slate;')
  expect(Object.keys(w.store).filter(k => k.startsWith('record:'))).toEqual(['record:/w/slate|issue:978'])
  // On a builder's branch, an issue that is no number is refused by name; nothing asked or recorded.
  w.branches['/w/slate-wt'] = 'worktree-agent-a09a06788b6ba53ab'
  const held = refusalOf(await call($, { ...WT_PAGE }))
  for (const issue of ['1859', 0, 2.5]) {
    const r = refusalOf(await askSkip($, w, held, SKIP_YES, {}, { issue }))
    expect([issue, r.includes('is not an issue number')]).toEqual([issue, true])
  }
  expect(w.asked.length).toBe(1)
  expect(Object.keys(w.store).filter(k => k.startsWith('record:'))).toEqual(['record:/w/slate|issue:978'])
  // Without one, the branch, as before.
  await askSkip($, w, held, SKIP_YES)
  expect(w.asked[1]?.questions[0]?.question).toContain('This is for branch worktree-agent-a09a06788b6ba53ab in slate;')
})

// #1322: before #1306, an agent worktree's branch read as the issues its random id spelled, and Dan's
// Skip them there was kept under #7831, #26 and #84 on 2026-10-17, where a real branch for #26 or #84
// would inherit it. Which branch an old answer came from was never kept, so an answer under an issue
// counts only when it carries the branch reading it was written by (ISSUE_READING or newer); any
// other is read as no answer and its issue asked again, while one under a branch or a session, never
// read from digits, still counts.
test('an answer kept under an issue by the old branch reading counts for nothing, so the issue is asked again (#1322)', withKit, async ($, on) => {
  const w = world($, on)
  w.branches['/w/slate'] = '84-real-issue'
  w.store['record:/w/slate|issue:84'] = { kind: 'skipped', at: 1792266094540, label: 'issue #84 in slate' }
  const why = refusalOf(await call($, PAGE))
  expect(why).toContain(SKIP_QUESTION)
  expect(why).toContain('issue #84 in slate')
  // His answer now is kept with the reading it was written by, and counts.
  await askSkip($, w, why, SKIP_YES)
  expect(w.store['record:/w/slate|issue:84']).toMatchObject({ kind: 'skipped', label: 'issue #84 in slate', reading: ISSUE_READING })
  expect(refusalOf(await call($, PAGE))).toBe('')
  // A settled answer is read the same way.
  w.branches['/w/slate'] = '26-other-issue'
  w.store['record:/w/slate|issue:26'] = { kind: 'settled', at: 1792266094540, label: 'issue #26 in slate' }
  expect(refusalOf(await call($, PAGE))).toContain(SKIP_QUESTION)
  // A newer reading's answer counts too, so a later bump never strands every answer (L255).
  w.store['record:/w/slate|issue:26'] = { kind: 'settled', at: 1, label: 'issue #26 in slate', reading: ISSUE_READING + 1 }
  expect(refusalOf(await call($, PAGE))).toBe('')
})

test('an old answer under a branch or a session still counts, since no digits were read for it (#1322)', withKit, async ($, on) => {
  const w = world($, on)
  w.branches['/w/slate'] = 'feat-empty-states'
  w.store['record:/w/slate|branch:feat-empty-states'] = { kind: 'skipped', at: 1, label: 'branch feat-empty-states in slate' }
  expect(refusalOf(await call($, PAGE))).toBe('')
  w.branches['/w/slate'] = 'main'
  w.store['record:/w/slate|branch:main|session:s1'] = { kind: 'settled', at: 1, label: 'main in slate, for this session' }
  expect(refusalOf(await call($, PAGE))).toBe('')
})

test('the settled question may name the issue when the branch does not, and Dan reads that issue in it', withKit, async ($, on) => {
  const w = world($, on)
  w.branches['/w/slate'] = 'main'
  await askSettled($, w, SETTLED_YES, {}, { issue: 978, path: '/w/slate' })
  expect(w.asked[0]?.questions[0]?.question).toContain('issue #978 in slate')
  w.branches['/w/slate'] = '978-design-round-guard'
  expect(refusalOf(await call($, PAGE))).toBe('')
})

// Lessons review of #991: a check asked with no call id ($.tool.check, a preview of what a call would
// meet) was let through unjudged. It is judged like a call, refused when the call would be, and since
// it runs nothing, no card is drawn and nothing waits on Dan.
test('a check asked with no call id is judged like the call: refused for a look changing file, with no card and nothing waiting', withKit, async ($, on) => {
  const w = world($, on)
  const ask = async (input: Record<string, unknown>) => (await $.tool.check({ tool: String(input.tool), input: { ...input, tool: undefined } } as never)) as { decision: string; reason?: string }
  const held = await ask(PAGE)
  expect(held.decision).toBe('deny')
  expect(held.reason).toContain('app/page.tsx')
  expect(held.reason).toContain('issue #978 in slate')
  expect((await ask(ROUTE)).decision).toBe('allow')
  expect(w.cards).toEqual([])
  // Nothing waits under an id the check never had.
  expect(refusalOf(await call($, { tool: 'AskUserQuestion', questions: [{ question: 'Skip design rounds for this issue?', header: 'x', options: [], multiSelect: false }], metadata: { source: 'design-round-guard:' } }))).toContain('No look changing edit is waiting')
})

test('a call a settings hook refuses is refused by that hook, never turned into a question', withKit, async ($, on) => {
  const w = world($, on)
  w.ctl.settingsRefuse = true
  const why = refusalOf(await call($, PAGE))
  expect(why).toBe('Blocked by a settings hook.')
  expect(w.cards).toEqual([])
})

// claude-config#1010, trypennie PR #529: the edit was one prop on a page, `xbc={xbc}` to
// `xbc={leadXbc ?? ''}`, which booking code the page hands its calendar. Nothing on screen changed,
// and the guard held it for a design round because the file is a page.
const RESULT = '/w/slate/src/app/my-offers/result/page.tsx'
const RESULT_TEXT = [
  "import { BookingCalendar } from '@/components/BookingCalendar'",
  '',
  'export default function Result({ xbc, leadXbc, slots }: Props) {',
  '  return (',
  '    <main className="p-4">',
  '      <BookingCalendar slots={slots} xbc={xbc} variant={plain} />',
  '    </main>',
  '  )',
  '}',
  '',
].join('\n')

test('#1010: a data only prop change on a page goes through unasked, judged from the edit; a look change on the same page is still held', withKit, async ($, on) => {
  const w = world($, on, { files: { [RESULT]: RESULT_TEXT } })
  expect(refusalOf(await call($, { tool: 'Edit', file_path: RESULT, old_string: 'xbc={xbc}', new_string: "xbc={leadXbc ?? ''}" }))).toBe('')
  expect(refusalOf(await call($, { tool: 'MultiEdit', file_path: RESULT, edits: [{ old_string: 'slots={slots}', new_string: 'slots={open(slots)}' }] }))).toBe('')
  expect(refusalOf(await call($, { tool: 'Write', file_path: RESULT, content: RESULT_TEXT.replace('xbc={xbc}', 'xbc={lead.xbc}') }))).toBe('')
  expect(w.ran.length).toBe(3)
  // The same page, changed where it shows: held, each one.
  for (const [from, to] of [['className="p-4"', 'className="p-6"'], ['variant={plain}', 'variant={bold}'], ['xbc={xbc}', "xbc={'ABC'}"]] as const)
    expect(refusalOf(await call($, { tool: 'Edit', file_path: RESULT, old_string: from, new_string: to }))).toContain(SKIP_QUESTION)
  // A shell edit is never judged from its words, and a page the disk cannot read is held.
  expect(refusalOf(await call($, { tool: 'Bash', command: `sed -i '' 's/xbc={xbc}/xbc={lead}/' ${RESULT}` }))).toContain(SKIP_QUESTION)
  expect(refusalOf(await call($, { tool: 'Edit', file_path: '/w/slate/app/gone.tsx', old_string: 'xbc={xbc}', new_string: 'xbc={lead}' }))).toContain(SKIP_QUESTION)
  expect(w.ran.length).toBe(3)
  expect(Object.keys(w.store)).toEqual([])
  expect(w.asked).toEqual([])
})

test("#1010: Dan's Not a look change lets that one refused edit through unchanged, records why, and holds the next", withKit, async ($, on) => {
  const w = world($, on, { files: { [RESULT]: RESULT_TEXT }, agents: ['agent-a1'] })
  // A prop whose name can carry a look is never judged from the edit, so Dan is asked.
  const edit = { tool: 'Edit', file_path: RESULT, old_string: 'variant={plain}', new_string: 'variant={lead.variant}' }
  const why = refusalOf(await call($, edit))
  expect(why).toContain(NOT_LOOK)
  const answered = await askSkip($, w, why, NOT_LOOK)
  expect(w.asked[0]?.questions[0]?.options.map(o => o.label)).toEqual([SKIP_YES, SKIP_NO, NOT_LOOK])
  expect(contextOf(answered)).toContain('again now, unchanged')
  // His word is kept for that edit alone, with why; nothing is recorded for the issue.
  const passes = Object.entries(w.store).filter(([k]) => k.startsWith('pass:'))
  expect(passes.length).toBe(1)
  expect(passes[0]?.[1]).toMatchObject({ kind: 'not-look', tool: 'Edit', files: ['src/app/my-offers/result/page.tsx'], subjects: ['issue #978 in slate'] })
  expect(String((passes[0]?.[1] as { why?: string }).why)).toContain(NOT_LOOK)
  expect(w.store['record:/w/slate|issue:978']).toBeUndefined()
  expect(refusalOf(await call($, edit))).toBe('')
  // Any other edit to the same page is judged afresh, and the answered call waits on nobody.
  expect(refusalOf(await call($, { ...edit, new_string: 'variant={bold}' }))).toContain(SKIP_QUESTION)
  expect(refusalOf(await askSkip($, w, why, NOT_LOOK))).toContain('No look changing edit is waiting')
  // A shell edit and a subagent's edit are let through the same way, each once Dan answers.
  const sh = { tool: 'Bash', command: `sed -i '' 's/variant={plain}/variant={v}/' ${RESULT}` }
  await askSkip($, w, refusalOf(await call($, sh)), NOT_LOOK)
  expect(refusalOf(await call($, sh))).toBe('')
  const agents = { ...edit, new_string: 'variant={theirs}', agentId: 'agent-a1' }
  const agentWhy = refusalOf(await call($, agents))
  expect(agentWhy).toContain('Stop')
  expect(contextOf(await askSkip($, w, agentWhy, NOT_LOOK))).toContain('agent')
  expect(refusalOf(await call($, agents))).toBe('')
  expect(w.ran.length).toBe(3)
  expect(w.store['record:/w/slate|issue:978']).toBeUndefined()
})

// Lessons review of #1010: his word was kept under the call's tool and input alone, for ever, so the
// same shell command with a relative path, sent from another checkout or in a later session, would
// have gone through on an answer he gave about a different file.
test("#1010: Dan's Not a look change holds only in the session and the folder the call ran in", withKit, async ($, on) => {
  const w = world($, on)
  w.files['/w/other/app/page.tsx'] = 'x'
  const sh = { tool: 'Bash', command: "sed -i '' 's/a/b/' app/page.tsx" }
  w.at.cwd = '/w/slate'
  await askSkip($, w, refusalOf(await call($, sh)), NOT_LOOK)
  expect(refusalOf(await call($, sh))).toBe('')
  // The same words from another checkout write another file: asked about afresh.
  w.at.cwd = '/w/other'
  expect(refusalOf(await call($, sh))).toContain('issue #55 in other')
  // And the same call in a later session is asked about again.
  w.at.cwd = '/w/slate'
  w.at.session = 's2'
  expect(refusalOf(await call($, sh))).toContain(SKIP_QUESTION)
  expect(w.ran.length).toBe(1)
})

// Lessons review of #1010: a refused call left waiting by the guard before #1010, which kept no
// project, key or call text, survives a mod reload in the same session. It is no longer waiting: the
// edit is made again, never settled or let through on what it lacks.
test('#1010: a refused call left waiting by the earlier guard is asked about afresh, never settled or passed on what it lacks', withKit, async ($, on) => {
  const w = world($, on)
  const old = { id: 't900', tool: 'Write', files: ['app/page.tsx'], subjects: [{ key: 'record:/w/slate|issue:978', label: 'issue #978 in slate' }] }
  on('state.get', ($, e, next) => {
    if ((e as { key?: string }).key === 'pending') return { value: { value: [old], version: 1 } } as never
    return next(e)
  })
  expect(refusalOf(await askSkip($, w, 'design-round-guard:t900', NOT_LOOK))).toContain('No look changing edit is waiting under t900')
  expect(refusalOf(await askSettled($, w, SETTLED_YES, {}, { call: 't900', issue: 978 }))).toContain('No look changing edit is waiting under t900')
  expect(refusalOf(await askSettled($, w, SETTLED_YES))).toContain('"path"')
  expect(w.asked).toEqual([])
  expect(Object.keys(w.store)).toEqual([])
})

// Lessons review of #1010 (L567): his word authorises a call, so it is refused on its age when used,
// not trusted for as long as a session lasts. The call is resent within moments of his answer.
test("#1010: Dan's Not a look change lapses an hour after he gave it", withKit, async ($, on) => {
  const w = world($, on, { files: { [RESULT]: RESULT_TEXT } })
  const edit = { tool: 'Edit', file_path: RESULT, old_string: 'variant={plain}', new_string: 'variant={lead.variant}' }
  await askSkip($, w, refusalOf(await call($, edit)), NOT_LOOK)
  await w.clock.advance(60 * 60 * 1000 - 1)
  expect(refusalOf(await call($, edit))).toBe('')
  await w.clock.advance(1)
  expect(refusalOf(await call($, edit))).toContain(SKIP_QUESTION)
  expect(w.ran.length).toBe(1)
})

// Lessons review of #1010: the key is a hash, and the call's text is Claude's to write, so a record
// found under a call's key lets it through only when it holds that very call.
test("#1010: a Not a look change record found under a call's key lets it through only when it holds that very call", withKit, async ($, on) => {
  const w = world($, on)
  const edit = { tool: 'Edit', file_path: '/w/slate/app/page.tsx', old_string: 'p-4', new_string: 'p-6' }
  const { tool, ...input } = edit
  // A record under this call's key, as a colliding call would have left it, holding another call,
  // given just now so its age is not what refuses it.
  const at = { cwd: '/w/slate', session: 's1' }
  const record = { kind: 'not-look', at: T0, tool, files: ['app/page.tsx'], subjects: [], why: 'x' }
  w.store[`pass:${callKey(tool, input, at)}`] = { ...record, call: 'another call' }
  expect(refusalOf(await call($, edit))).toContain(SKIP_QUESTION)
  expect(w.ran).toEqual([])
  // The same record holding this very call lets it through, so the refusal above is the mismatch.
  w.store[`pass:${callKey(tool, input, at)}`] = { ...record, call: callText(tool, input, at) }
  expect(refusalOf(await call($, edit))).toBe('')
})

// claude-config#1010: Dan's Settled was recorded for Slate issue #2210, the session's folder, while
// the refused edit was on trypennie. Here the session sits in /w/other and the edit is in /w/slate.
test('#1010: Settled and Skip them record for the project and branch of the refused call, never the session folder', withKit, async ($, on) => {
  const w = world($, on, { cwd: '/w/other' })
  expect(refusalOf(await call($, PAGE))).toContain('issue #978 in slate')
  const settled = await askSettled($, w, SETTLED_YES)
  expect(w.asked[0]?.questions[0]?.question).toContain('issue #978 in slate')
  expect(contextOf(settled)).toContain('issue #978 in slate')
  expect(Object.keys(w.store)).toEqual(['record:/w/slate|issue:978'])
  expect(refusalOf(await call($, PAGE))).toBe('')
  // The session's own project is untouched by it.
  const other = refusalOf(await call($, { tool: 'Write', file_path: '/w/other/x.css', content: 'a{}' }))
  expect(other).toContain('issue #55 in other')
  // And a skip about that call is for its project too.
  await askSkip($, w, other, SKIP_YES)
  expect(Object.keys(w.store).sort()).toEqual(['record:/w/other|issue:55', 'record:/w/slate|issue:978'])
})

test('#1010: with refused edits waiting in two projects, Settled is asked only about the one named', withKit, async ($, on) => {
  const w = world($, on, { cwd: '/w/other' })
  const a = idIn(refusalOf(await call($, PAGE)))
  const b = idIn(refusalOf(await call($, { tool: 'Write', file_path: '/w/other/x.css', content: 'a{}' })))
  const unnamed = refusalOf(await askSettled($, w, SETTLED_YES))
  expect(unnamed).toContain(String(a))
  expect(unnamed).toContain(String(b))
  expect(w.asked).toEqual([])
  await askSettled($, w, SETTLED_YES, {}, { call: a })
  expect(w.asked[0]?.questions[0]?.question).toContain('issue #978 in slate')
  expect(Object.keys(w.store)).toEqual(['record:/w/slate|issue:978'])
  // A call that is not waiting is refused by name.
  expect(refusalOf(await askSettled($, w, SETTLED_YES, {}, { call: 't999' }))).toContain('No look changing edit is waiting under t999')
})

test('#1010: with no refused edit waiting, Settled needs the project named by a path, never read from the session folder', withKit, async ($, on) => {
  const w = world($, on, { cwd: '/w/other' })
  expect(refusalOf(await askSettled($, w, SETTLED_YES))).toContain('"path"')
  expect(refusalOf(await askSettled($, w, SETTLED_YES, {}, { path: 'app' }))).toContain('"path"')
  expect(refusalOf(await askSettled($, w, SETTLED_YES, {}, { path: '/tmp/nowhere' }))).toContain('in no git checkout')
  expect(w.asked).toEqual([])
  await askSettled($, w, SETTLED_YES, {}, { path: '/w/slate/app' })
  expect(Object.keys(w.store)).toEqual(['record:/w/slate|issue:978'])
})

// claude-config#1010: a write to src/app/booking/[SO_ID]/page.tsx was refused as a write the guard
// could not follow, relative or absolute, so the proof it was making had to be done in memory.
test('#1010: a Next.js dynamic segment is followed as the folder it names, relative or absolute, by the shell and by inline code', withKit, async ($, on) => {
  const w = world($, on, { files: { '/w/slate/src/app/booking/[SO_ID]/page.tsx': 'export default function P() { return null }\n' } })
  for (const [command, shown] of [
    ['echo x > /w/slate/src/app/booking/[SO_ID]/page.tsx', 'src/app/booking/[SO_ID]/page.tsx'],
    ["cd /w/slate && sed -i '' 's/null/<p\\/>/' 'src/app/booking/[SO_ID]/page.tsx'", 'src/app/booking/[SO_ID]/page.tsx'],
    ['cd /w/slate/src/app && cp /tmp/page.tsx "booking/[SO_ID]/page.tsx"', 'src/app/booking/[SO_ID]/page.tsx'],
    [`cd /w/slate && python3 -c "open('src/app/(shop)/[...slug]/page.tsx','w').write('x')"`, 'src/app/(shop)/[...slug]/page.tsx'],
  ] as const) {
    const why = refusalOf(await call($, { tool: 'Bash', command }))
    expect([command, why.includes('issue #978 in slate') && why.includes(shown) && !why.includes('could not be followed')]).toEqual([command, true])
  }
  // The edit tools were never in doubt, and once Dan answers, the shell write goes through. The Write
  // draws something, since one changing only logic goes ahead unasked (#2294).
  expect(refusalOf(await call($, { tool: 'Write', file_path: '/w/slate/src/app/booking/[SO_ID]/page.tsx', content: 'export default function P() { return <p>x</p> }\n' }))).toContain('issue #978 in slate')
  await askSkip($, w, refusalOf(await call($, { tool: 'Bash', command: 'echo x > /w/slate/src/app/booking/[SO_ID]/page.tsx' })), SKIP_YES)
  expect(refusalOf(await call($, { tool: 'Bash', command: 'echo x > /w/slate/src/app/booking/[SO_ID]/page.tsx' }))).toBe('')
  // A bracket that is a pattern is no route segment: since #1015 its folder is followed, so it is held
  // as a look changing file of that checkout's issue, which Dan can answer for.
  w.branches['/w/slate'] = '979-next'
  const pattern = refusalOf(await call($, { tool: 'Bash', command: 'echo x > /w/slate/app/page.ts[x]' }))
  expect(pattern).toContain('app/page.ts[x]')
  expect(pattern).toContain('issue #979 in slate')
})

// claude-config#1015: a shell write whose file NAME is a pattern that may expand to a design tokens
// or Tailwind config file was let through: its extension is literal, and its literal name is no look
// changing file. Every name a pattern may expand to is now judged. And the other way, seen on
// 2026-10-12: `rm -f ~/.claude/state/ai-review/shown/timing-test-post.*`, a scratch file in Claude's
// own state folder in no project, was refused as "a pattern that may name a look changing file".
test('#1015: a pattern in a written name is held where it may expand to a tokens or Tailwind config file', withKit, async ($, on) => {
  const w = world($, on)
  // A folder held in a variable leaves only the folder unknown, never the name (lessons review of #1015).
  for (const command of ['cd "$D" && echo x > [t]ailwind.config.ts', 'echo x > $D/app/page.ts[x]', 'echo x > "$D/[t]ailwind.config.ts"']) {
    const why = refusalOf(await call($, { tool: 'Bash', command }))
    expect([command, why.includes('a pattern that may name a look changing file')]).toEqual([command, true])
  }
  // A relative one is placed in the session's folder, a checkout, so it waits on that issue (#1123).
  for (const command of ['echo x > [t]ailwind.config.ts', 'echo x > app/[t]okens.json', "printf '{}' > design-[t]okens.json", 'rm -f tailwind.config.*']) {
    const why = refusalOf(await call($, { tool: 'Bash', command }))
    expect([command, why.includes('issue #978 in slate'), why.includes('could not be followed')]).toEqual([command, true, false])
  }
  // Its folder followed into the checkout, it waits on that issue's answer like any look changing file.
  const why = refusalOf(await call($, { tool: 'Bash', command: 'echo x > /w/slate/[t]ailwind.config.ts' }))
  expect(why).toContain('[t]ailwind.config.ts')
  expect(why).toContain('issue #978 in slate')
  BOTH_WAYS(why)
  await askSkip($, w, why, SKIP_YES)
  expect(refusalOf(await call($, { tool: 'Bash', command: 'echo x > /w/slate/[t]ailwind.config.ts' }))).toBe('')
  expect(w.ran.length).toBe(1)
})

test('#1015: a pattern in a folder outside every checkout, or whose literal parts rule out every look changing file, runs', withKit, async ($, on) => {
  const w = world($, on)
  for (const command of [
    'rm -f ~/.claude/state/ai-review/shown/timing-test-post.*',
    'rm -f $HOME/.claude/state/ai-review/shown/*',
    'echo x > /tmp/scratch/[t]ailwind.config.ts',
    'rm -f logs/run-*.log',
    'rm -f /w/slate/logs/*.l?g',
    'echo x > notes-[0-9].md',
    'rm -f /w/slate/tests/*.tsx',
  ]) {
    expect([command, refusalOf(await call($, { tool: 'Bash', command }))]).toEqual([command, ''])
  }
  expect(w.ran.length).toBe(7)
})

// claude-config#1123: the guard could not place a RELATIVE pattern (a cd before it moves its folder,
// and only mod-kit's write reader follows a cd), so it held one as a write it could not follow. The
// reader now gives the folder a pattern lands in, the cd followed, and the guard places it there.
test('#1123: a relative pattern after a cd is placed in its folder: in a checkout it waits on that issue, outside every checkout it runs', withKit, async ($, on) => {
  const w = world($, on, { cwd: '/w/other' })
  for (const [command, shown] of [
    ['cd /w/slate && echo x > app/[t]okens.json', 'app/[t]okens.json'],
    ['cd /w/slate/src && rm -f *.css', 'src/*.css'],
  ] as [string, string][]) {
    const why = refusalOf(await call($, { tool: 'Bash', command }))
    expect([command, why.includes('issue #978 in slate'), why.includes(shown), why.includes('could not be followed')]).toEqual([command, true, true, false])
  }
  // A relative pattern in the session's own folder is placed there too.
  const here = refusalOf(await call($, { tool: 'Bash', command: 'echo x > [t]ailwind.config.ts' }))
  expect(here).toContain('issue #55 in other')
  // Outside every checkout, it is in no project and runs.
  expect(refusalOf(await call($, { tool: 'Bash', command: 'cd /tmp/scratch && rm -f *.css' }))).toBe('')
  // Once Dan answers for the issue, the placed pattern goes through.
  await askSkip($, w, refusalOf(await call($, { tool: 'Bash', command: 'cd /w/slate && echo x > app/[t]okens.json' })), SKIP_YES)
  expect(refusalOf(await call($, { tool: 'Bash', command: 'cd /w/slate && echo x > app/[t]okens.json' }))).toBe('')
})

test('#1015: a pattern the guard cannot read is held, saying so, and in a known checkout waits on its issue', withKit, async ($, on) => {
  world($, on)
  // zsh's globbing flags are read by no rule (a group was until #1773, which reads groups).
  const why = refusalOf(await call($, { tool: 'Bash', command: `cd "$D" && echo x > '(#i)*.md'` }))
  expect(why).toContain('a pattern the design round guard cannot read')
  // The folder followed (mod-kit places a pattern in the folder it names), it is that issue's to answer.
  const known = refusalOf(await call($, { tool: 'Bash', command: "echo x > 'app/(#i)*.md'" }))
  expect(known).toContain('app/(#i)*.md')
  expect(known).toContain('issue #978 in slate')
  // A group is read as the names it can spell (#1773), so one that may spell a screen file is held as
  // that issue's, and one that cannot runs.
  expect(refusalOf(await call($, { tool: 'Bash', command: "echo x > 'app/x.@(css|md)'" }))).toContain('issue #978 in slate')
  expect(refusalOf(await call($, { tool: 'Bash', command: "echo x > 'app/x.@(txt|md)'" }))).toBe('')
})

// claude-config#1046, from a pet session: the session in the project's main checkout, the edit in a
// worktree whose branch names the issue. Dan answered Settled with metadata "call" naming the refused
// edit, and the same edit sent again (with a new id) was refused again, naming the same issue.
const WT_PAGE = { tool: 'Edit', file_path: '/w/slate-wt/app/page.tsx', old_string: 'p-4', new_string: 'p-6' }
const WT_STYLE = { tool: 'Edit', file_path: '/w/slate-wt/app/globals.css', old_string: 'a{}', new_string: 'a{color:red}' }
for (const [form, metadataOf] of [
  ['"call" naming the refused edit', (id: string) => ({ call: id })],
  ['"path" naming the worktree and "issue"', () => ({ path: '/w/slate-wt', issue: 1548 })],
  ['"path" naming a file in the worktree', () => ({ path: '/w/slate-wt/app/page.tsx' })],
  ['nothing but the source', () => ({})],
] as const)
  test(`#1046: Settled with ${form} lets the resent edit and every later look changing edit on the issue through`, withKit, async ($, on) => {
    const w = world($, on, { cwd: '/w/slate' })
    w.branches['/w/slate'] = 'main'
    w.branches['/w/slate-wt'] = '1548-enrollment-chart'
    const why = refusalOf(await call($, WT_PAGE))
    expect(why).toContain('issue #1548 in slate')
    const id = idIn(why)
    if (!id) throw new Error(`no refused call named in: ${why}`)
    const settled = await askSettled($, w, SETTLED_YES, {}, metadataOf(id))
    expect(refusalOf(settled)).toBe('')
    expect(w.asked[0]?.questions[0]?.question).toContain('issue #1548 in slate')
    expect(contextOf(settled)).toContain('recorded as settled for issue #1548 in slate')
    // The edit sent again arrives with a new id, and goes through; so does another look change there.
    expect(refusalOf(await call($, WT_PAGE))).toBe('')
    expect(refusalOf(await call($, WT_STYLE))).toBe('')
    expect(w.ran.map(x => x.input.file_path)).toEqual(['/w/slate-wt/app/page.tsx', '/w/slate-wt/app/globals.css'])
  })

// claude-config#1046: "issue" given beside "call" recorded only the issue named, never what the refused
// edit waits on, so when the two differed the edit sent again was refused again, and every answer
// after that looped. Naming a call now always records what that call waits on, as Skip them does.
test('#1046: Settled naming a refused call records what that call waits on, whatever "issue" also names', withKit, async ($, on) => {
  const w = world($, on, { cwd: '/w/slate' })
  w.branches['/w/slate'] = 'main'
  w.branches['/w/slate-wt'] = '1548-enrollment-chart'
  const id = idIn(refusalOf(await call($, WT_PAGE)))
  if (!id) throw new Error('no refused call named')
  const r = await askSettled($, w, SETTLED_YES, {}, { call: id, issue: 1549 })
  expect(w.asked[0]?.questions[0]?.question).toContain('issue #1548 in slate and issue #1549 in slate')
  expect(contextOf(r)).toContain('Send the Edit call to app/page.tsx again now')
  expect(Object.keys(w.store).sort()).toEqual(['record:/w/slate|issue:1548', 'record:/w/slate|issue:1549'])
  expect(refusalOf(await call($, WT_PAGE))).toBe('')
})

// claude-config#1046: a refused edit on the default branch waits on that branch for this session, and
// the skill says to add the issue there, so Settled naming both recorded only the issue and the edit
// was held again.
test('#1046: on the default branch, Settled naming the refused call and its issue lets the edit through now and on the issue branch later', withKit, async ($, on) => {
  const w = world($, on, { cwd: '/w/slate' })
  w.branches['/w/slate'] = 'main'
  const id = idIn(refusalOf(await call($, PAGE)))
  if (!id) throw new Error('no refused call named')
  const r = await askSettled($, w, SETTLED_YES, {}, { call: id, issue: 978 })
  expect(w.asked[0]?.questions[0]?.question).toContain('main in slate, for this session and issue #978 in slate')
  expect(contextOf(r)).toContain('Send the Write call to app/page.tsx again now')
  expect(refusalOf(await call($, PAGE))).toBe('')
  w.branches['/w/slate'] = '978-design-round-guard'
  expect(refusalOf(await call($, STYLE))).toBe('')
  expect(w.ran.length).toBe(2)
})

// claude-config#1046: a path that is not absolute was refused with "No refused edit is waiting",
// whether one was or not, which read as the path being ignored in favour of "call".
test('#1046: a path that is not absolute is refused by name, naming the refused edits that are waiting', withKit, async ($, on) => {
  const w = world($, on, { cwd: '/w/slate' })
  w.branches['/w/slate-wt'] = '1548-enrollment-chart'
  const id = idIn(refusalOf(await call($, WT_PAGE)))
  const why = refusalOf(await askSettled($, w, SETTLED_YES, {}, { path: 'slate-wt', issue: 1548 }))
  expect(why).toContain('"slate-wt" is not an absolute path')
  expect(why).toContain(`${id}: issue #1548 in slate`)
  expect(why).not.toContain('No refused edit is waiting')
  expect(w.asked).toEqual([])
})

test('#1046: with no refused edit waiting, a path that is not absolute is still refused by name, asking only for an absolute path', withKit, async ($, on) => {
  const w = world($, on, { cwd: '/w/slate' })
  const why = refusalOf(await askSettled($, w, SETTLED_YES, {}, { path: 42 }))
  expect(why).toContain('"42" is not an absolute path')
  expect(why).toContain('"path" as the absolute path')
  expect(why).not.toContain('"call"')
  expect(w.asked).toEqual([])
})

// claude-config#1057: the design rounds skill is read fresh each time it is used, while a session keeps
// the guard it loaded at its start. On 2026-10-09 a session followed the new skill (Settled naming
// the refused call) against the guard from before it, which ignored the call, recorded Settled for
// the wrong subject, and refused the edit again, so the answer looped (#1046). The two are stamped
// with one contract version: the skill's `<!-- design-round-guard contract: N -->` and the guard's
// CONTRACT, and the skill has every question carry its version as metadata "contract".
const SKILL_MD = `${HOME}/.claude/skills/design-rounds/SKILL.md`
const stamped = (n: number) => `---\nname: design-rounds\n---\n<!-- design-round-guard contract: ${n} -->\n# Design rounds\n`

test('#1057: an answer in a form newer than this guard knows is refused, naming the remedy, with nothing asked or recorded', withKit, async ($, on) => {
  const w = world($, on, { cwd: '/w/slate', files: { [SKILL_MD]: stamped(CONTRACT) } })
  const id = idIn(refusalOf(await call($, PAGE)))
  if (!id) throw new Error('no refused call')
  const newer = [
    () => askSettled($, w, SETTLED_YES, {}, { call: id, contract: CONTRACT + 1 }),
    () => askSkip($, w, `design-round-guard:${id}`, SKIP_YES, { metadata: { source: `design-round-guard:${id}`, contract: CONTRACT + 1 } }),
  ]
  for (const ask of newer) {
    const why = refusalOf(await ask())
    expect(why).toContain("this session's design round guard predates the design rounds steps you read")
    expect(why).toContain('start a new session')
  }
  expect(w.asked).toEqual([])
  expect(Object.keys(w.store)).toEqual([])
  // Asked again the same way, it says the same, rather than looping through a record and a refusal.
  expect(refusalOf(await askSettled($, w, SETTLED_YES, {}, { call: id, contract: CONTRACT + 1 }))).toContain('start a new session')
  expect(refusalOf(await call($, PAGE))).toContain(SKIP_QUESTION)
})

// Lessons review of #1057: a contract that is not a whole number ("2", 2.5) read as no claim, so the
// question was answered as current. It is refused by name, before Dan is asked.
test('#1057: a contract that is not a whole number is refused by name, with nothing asked or recorded', withKit, async ($, on) => {
  const w = world($, on, { cwd: '/w/slate' })
  const id = idIn(refusalOf(await call($, PAGE)))
  if (!id) throw new Error('no refused call')
  for (const contract of ['2', 2.5, 0, null]) {
    const why = refusalOf(await askSettled($, w, SETTLED_YES, {}, { call: id, contract }))
    expect([contract, why.includes('is not a contract version')]).toEqual([contract, true])
  }
  expect(w.asked).toEqual([])
  expect(Object.keys(w.store)).toEqual([])
})

test('#1057: the design rounds skill on disk stamped newer than this guard is refused the same way, even with no contract given', withKit, async ($, on) => {
  const w = world($, on, { cwd: '/w/slate', files: { [SKILL_MD]: stamped(CONTRACT + 1) } })
  const id = idIn(refusalOf(await call($, PAGE)))
  if (!id) throw new Error('no refused call')
  const why = refusalOf(await askSettled($, w, SETTLED_YES, {}, { call: id }))
  expect(why).toContain("this session's design round guard predates the design rounds steps you read")
  expect(w.asked).toEqual([])
})

test('#1057: the same contract on both sides, or a skill not on disk, is answered as before', withKit, async ($, on) => {
  const w = world($, on, { cwd: '/w/slate', files: { [SKILL_MD]: stamped(CONTRACT) } })
  const id = idIn(refusalOf(await call($, PAGE)))
  if (!id) throw new Error('no refused call')
  const r = await askSettled($, w, SETTLED_YES, {}, { call: id, contract: CONTRACT })
  expect(refusalOf(r)).toBe('')
  expect(contextOf(r)).toContain('recorded as settled for issue #978 in slate')
  expect(refusalOf(await call($, PAGE))).toBe('')
  // No skill on disk at all: nothing to compare against, so nothing is refused for it.
  delete w.files[SKILL_MD]
  w.branches['/w/slate'] = '979-next'
  const id2 = idIn(refusalOf(await call($, STYLE)))
  expect(refusalOf(await askSettled($, w, SETTLED_YES, {}, { call: id2 }))).toBe('')
})

// #1138. Dan, 2026-10-13, on "Skip design rounds for this issue? Claude wants to change how
// hooks/register.tsx looks, on issue #1135 ...": "I don't know what the file name means or what this
// change will do. Can we have the question presented in plain terms so I actually know what is going
// to change? So like 'this will change the look of x button on y page' or something."
const questionOf = (w: W) => w.asked[w.asked.length - 1]?.questions[0]?.question ?? ''

test('#1138: a real look change: the question leads with what changes on screen, and names the file second', withKit, async ($, on) => {
  const w = world($, on)
  const why = refusalOf(await call($, PAGE))
  // The refusal tells Claude what the question needs.
  expect(why).toContain('"onScreen"')
  const shows = 'The Save button on the invoice screen turns from grey to blue.'
  await askSkip($, w, why, SKIP_YES, {}, { onScreen: shows })
  const q = questionOf(w)
  expect(q.startsWith(shows)).toBe(true)
  expect(q.indexOf(SKIP_QUESTION)).toBeGreaterThan(q.indexOf(shows))
  expect(q.indexOf('app/page.tsx')).toBeGreaterThan(q.indexOf(SKIP_QUESTION))
  expect(q).toContain('issue #978 in slate')
  expect(q).not.toContain('Claude wants to change how')
  // A sentence with no full stop of its own is given one, so the question does not run on.
  w.branches['/w/slate'] = '979-next'
  const why2 = refusalOf(await call($, { ...STYLE, new_string: 'a{color:blue}' }))
  await askSkip($, w, why2, SKIP_NO, {}, { onScreen: 'Links on every page turn blue' })
  expect(questionOf(w).startsWith(`Links on every page turn blue. ${SKIP_QUESTION}`)).toBe(true)
})

// #4512: the sentence the skip question leads with is the session's, so it can set facts in columns
// by runs of spaces. The phone app shows a question in a font where spaces line nothing up, so it is
// asked as labeled lines, and his answer comes back under the question the dialog was handed.
test('#4512: a skip question whose sentence sets facts in columns is asked as labeled lines, and Skip them is recorded', withKit, async ($, on) => {
  const w = world($, on)
  const why = refusalOf(await call($, PAGE))
  const shows = `The Save button on the invoice screen changes:\n${'Color'.padEnd(9)}blue\n${'Size'.padEnd(9)}larger`
  await askSkip($, w, why, SKIP_YES, {}, { onScreen: shows })
  expect(w.asked.length).toBe(1)
  const q = questionOf(w)
  const lead = `The Save button on the invoice screen changes:\nColor: blue\nSize: larger. ${SKIP_QUESTION}`
  expect(q.slice(0, lead.length)).toBe(lead)
  expect(q).toContain('app/page.tsx')
  expect(q).not.toContain('Color  ')
  expect(w.store['record:/w/slate|issue:978']).toMatchObject({ kind: 'skipped' })
  expect(refusalOf(await call($, PAGE))).toBe('')
})

test('#4512: a skip question about a file whose name holds a run of spaces names that file exactly, never closed up', withKit, async ($, on) => {
  const w = world($, on)
  const spaced = { ...PAGE, file_path: '/w/slate/app/my  page.tsx' }
  const why = refusalOf(await call($, spaced))
  await askSkip($, w, why, SKIP_YES, {}, { onScreen: 'The Save button on the invoice screen turns blue.' })
  expect(w.asked.length).toBe(1)
  expect(questionOf(w)).toContain('app/my  page.tsx')
  expect(w.store['record:/w/slate|issue:978']).toMatchObject({ kind: 'skipped' })
})

test('#1138: a no visible change edit: the question leads with that, and Not a look change keeps the sentence with his word', withKit, async ($, on) => {
  const w = world($, on, { files: { [RESULT]: RESULT_TEXT } })
  const edit = { tool: 'Edit', file_path: RESULT, old_string: 'variant={plain}', new_string: 'variant={lead.variant}' }
  const why = refusalOf(await call($, edit))
  const shows = 'Nothing on screen changes: the offer page reads its variant from the lead instead of a constant with the same value.'
  await askSkip($, w, why, NOT_LOOK, {}, { onScreen: shows })
  const q = questionOf(w)
  expect(q.startsWith(shows)).toBe(true)
  expect(q.indexOf('src/app/my-offers/result/page.tsx')).toBeGreaterThan(q.indexOf(SKIP_QUESTION))
  const pass = Object.entries(w.store).find(([k]) => k.startsWith('pass:'))?.[1] as { onScreen?: string } | undefined
  expect(pass?.onScreen).toBe(shows)
  expect(refusalOf(await call($, edit))).toBe('')
})

test('#1138: with no plain sentence, or one that only names the file, nothing is asked and the call stays waiting', withKit, async ($, on) => {
  const w = world($, on)
  const why = refusalOf(await call($, PAGE))
  for (const onScreen of [undefined, '', '   ', 7]) {
    const r = await askSkip($, w, why, SKIP_YES, {}, { onScreen })
    expect(refusalOf(r)).toContain('"onScreen"')
    expect(refusalOf(r)).toContain('which control or area')
  }
  for (const onScreen of ['Changes app/page.tsx.', 'This edits page.tsx so it looks different.', 'Edits the file globals.css']) expect(refusalOf(await askSkip($, w, why, SKIP_YES, {}, { onScreen }))).toContain('names a file')
  expect(refusalOf(await askSkip($, w, why, SKIP_YES, {}, { onScreen: 'x'.repeat(301) }))).toContain('one sentence')
  expect(w.asked.length).toBe(0)
  expect(Object.keys(w.store)).toEqual([])
  // Asked with one, the same refused call is asked about and answered.
  expect(contextOf(await askSkip($, w, why, SKIP_YES))).toContain(`Dan answered ${SKIP_YES}`)
  expect(refusalOf(await call($, PAGE))).toBe('')
})

// #3321: his answer covers the words he read, so the guard's two pickers are held to the one check
// of text a person approves in a picker (mod-kit's hooks/shown.ts), every field of the call
// included, before he is asked anything. No refused character is written here: it is made from
// its code point.
test('#3321: a question Dan could not read as written is refused before he is asked, and nothing is recorded', withKit, async ($, on) => {
  const w = world($, on)
  const why = refusalOf(await call($, PAGE))
  const zw = String.fromCodePoint(0x200b)
  const faults: [string, Record<string, unknown>, Record<string, unknown>, string][] = [
    ['a zero width space in the sentence', {}, { onScreen: `The heading gets more${zw} space above it.` }, 'is U+200B, a zero width space'],
    ['a placeholder in angle brackets', {}, { onScreen: 'The heading on <page> gets more space above it.' }, 'it holds "<page>"'],
    ['a field sent beside the questions', { title: `Design${zw}` }, {}, 'Field "title" would not reach Dan as written'],
  ]
  for (const [name, extra, metadata, said] of faults) {
    const r = await askSkip($, w, why, SKIP_YES, extra, metadata)
    expect(`${name}: ${refusalOf(r)}`).toContain(said)
    expect(`${name}: ${refusalOf(r)}`).toContain('would not reach Dan as written')
    expect(`${name}: ${refusalOf(r)}`).toContain('"onScreen"')
  }
  // The closing question is asked through the same check.
  expect(refusalOf(await askSettled($, w, SETTLED_YES, { title: `Design${zw}` }))).toContain('Field "title" would not reach Dan as written')
  expect(w.asked.length).toBe(0)
  expect(Object.keys(w.store)).toEqual([])
  // Asked in words he can read, the same refused call is asked about and answered.
  expect(contextOf(await askSkip($, w, why, SKIP_YES))).toContain(`Dan answered ${SKIP_YES}`)
  expect(w.asked.length).toBe(1)
  expect(refusalOf(await call($, PAGE))).toBe('')
})

test("#1138: a subagent is told to report what on screen its change alters, for the main session's question", withKit, async ($, on) => {
  const w = world($, on, { agents: ['agent-a1'] })
  const why = refusalOf(await call($, { ...PAGE, agentId: 'agent-a1' }))
  expect(why).toContain('what on screen')
  expect(w.ran).toEqual([])
})

test('#1138: a typed answer is not recorded, Dan is told so, and Claude is told to say so and ask again', withKit, async ($, on) => {
  const w = world($, on)
  const why = refusalOf(await call($, PAGE))
  const typed = contextOf(await askSkip($, w, why, 'which page is this?'))
  expect(typed).toContain('which page is this?')
  expect(typed).toContain('not recorded')
  expect(typed).toContain('ask him the same question again')
  expect(w.toasts.some(t => t.includes('not recorded'))).toBe(true)
  expect(Object.keys(w.store)).toEqual([])
  expect(refusalOf(await call($, PAGE))).toContain(SKIP_QUESTION)
  // A mod-kit that cannot say it (loaded before it had the member): Claude is still told, and told
  // that Dan was not.
  const unsaid = contextOf(await askSkip($, w, why, 'BREAKS'))
  expect(unsaid).toContain('nothing is recorded')
  expect(unsaid).toContain('could not tell him')
  expect(unsaid).toContain('the same question again')
  expect(w.toasts.length).toBe(1)
  // Asked again and answered by choosing, it is recorded.
  await askSkip($, w, why, SKIP_YES)
  expect(refusalOf(await call($, PAGE))).toBe('')
})

// #1336: a typed answer to the settled question is nearly always feedback on the design ("not yet,
// there is too much dead space in the boxes", Slate, 2026-10-19), so it counts as Not yet (Dan,
// 2026-10-19: "a typed response should always count as not settled"). Nothing is settled, only
// choosing Settled ever settles, and Claude takes his words as the next round's feedback rather than
// asking the same question again. Typing the word itself, in any other case, settles nothing either.
test('#1336: a typed answer to the settled question counts as Not yet, and is the next round\'s feedback', withKit, async ($, on) => {
  const w = world($, on)
  expect(refusalOf(await call($, PAGE))).toContain(SKIP_QUESTION)
  expect(contextOf(await askSettled($, w, SETTLED_NO))).toContain(settledNotYet)
  for (const said of ['not yet, there is too much dead space in the boxes', 'settled', 'BREAKS']) {
    const typed = contextOf(await askSettled($, w, said))
    expect(typed).toContain(`"${said}"`)
    expect(typed).toContain(`counts as ${SETTLED_NO}`)
    expect(typed).toContain('feedback for the next design round')
    expect(typed).not.toContain(`ask him "${SETTLED_QUESTION}" again`)
    expect(typed).not.toContain('not recorded')
    // Exactly what choosing Not yet does: nothing recorded, no toast, the edit still held.
    expect(typed).toContain(settledNotYet)
    expect(w.toasts.length).toBe(0)
    expect(Object.keys(w.store)).toEqual([])
    expect(refusalOf(await call($, PAGE))).toContain(SKIP_QUESTION)
  }
  // Only choosing Settled settles it.
  expect(contextOf(await askSettled($, w, SETTLED_YES))).toContain(`Dan answered ${SETTLED_YES}`)
  expect(refusalOf(await call($, PAGE))).toBe('')
})

// #1299: a typed answer with a mod-kit older than the guard, which has no typedAnswer: Claude is told
// the two mods are out of step, in the one sentence, never the raw TypeError.
test('#1299: a mod-kit with no typedAnswer is said as out of step, never as a TypeError', withOldKit, async ($, on) => {
  const w = world($, on)
  const why = refusalOf(await call($, PAGE))
  const unsaid = contextOf(await askSkip($, w, why, 'looks fine to me'))
  expect(unsaid).toContain('nothing is recorded')
  expect(unsaid).toContain('design-round-guard and mod-kit are out of step in this session: the mod-kit loaded here has no typedAnswer')
  expect(unsaid).not.toContain('is not a function')
  expect(Object.keys(w.store)).toEqual([])
})

// #1138: a mod's own hook files draw Claude Code's panels through JSX (Box, Text, Button) and through
// mod-kit's frames, so they count as screen files; an edit to one is judged by what it touches. The
// fixture is shaped after the real mods (simpler's reply button, manual steps' band frame);
// tests/test-mod-hook-render-reader.sh reads every real mod hook file with the same reader.
const MOD_HOOK = '/w/slate/payload/mods/demo/hooks/register.tsx'
const MOD_TEXT = `import type { EngineInterface, Register } from 'claude-code'
import { AMBER } from './rules.ts'

// Whether the reply is the one offered.
const sameReply = (a: string, b: string): boolean => a.trim() === b.trim()

const publishBand = async ($: EngineInterface): Promise<string | undefined> => {
  await $.modkit.bandRow({ mod: 'demo', id: 'steps', frame: { kind: 'left-rule', color: AMBER }, lines: [] as never })
  return undefined
}

export const register: Register = on => {
  on('ui.render', { component: 'AssistantMessage' }, async ($, e, next) => {
    if (!sameReply(e.props.text, 'x')) return next(e)
    const { Box, Button, Text } = $.ui.resolve(e)
    const button = e.props.isFirstOfReply ? (
      <Button key="simpler" label="Simpler" onPress={() => publishBand($)} />
    ) : (
      <Text key="simpler-typed">
        <Text dimColor>type: </Text>/simpler
      </Text>
    )
    return (
      <Box flexDirection="column">
        {button}
        {await next(e)}
      </Box>
    )
  })
}
`

test("#1138: a mod hook file: a logic edit outside its JSX passes unasked; its JSX, its colours and frames, and the same edit in an app's page are asked", withKit, async ($, on) => {
  const w = world($, on, { files: { [MOD_HOOK]: MOD_TEXT, '/w/slate/payload/mods/demo/.claude-plugin/plugin.json': '{ "name": "demo" }', '/w/slate/app/page.tsx': MOD_TEXT, '/w/slate/src/mods/shop/hooks/useCart.tsx': MOD_TEXT } })
  const edit = (old_string: string, new_string: string, file_path = MOD_HOOK) => ({ tool: 'Edit', file_path, old_string, new_string })
  // Logic: what a function decides, a comment, a value a condition compares.
  expect(refusalOf(await call($, edit('a.trim() === b.trim()', 'a.trim().toLowerCase() === b.trim().toLowerCase()')))).toBe('')
  expect(refusalOf(await call($, edit('// Whether the reply is the one offered.', '// Whether the reply is the one offered, read in any case or colour.')))).toBe('')
  expect(refusalOf(await call($, edit("if (!sameReply(e.props.text, 'x')) return next(e)", "if (!sameReply(e.props.text, 'y')) return next(e)")))).toBe('')
  expect(w.ran.length).toBe(3)
  // What it draws: a prop, a tag's child text on its own line, a new element, the band's colour and frame.
  const drawn: [string, string][] = [
    ['<Box flexDirection="column">\n        {button}', '<Box flexDirection="row">\n        {button}'],
    ['</Text>/simpler', '</Text>/simpler now'],
    ['        {button}\n        {await', '        {button}\n        <Text>more</Text>\n        {await'],
    ['color: AMBER', 'color: RED'],
    ["kind: 'left-rule'", "kind: 'box'"],
  ]
  for (const [from, to] of drawn) expect(refusalOf(await call($, edit(from, to)))).toContain(SKIP_QUESTION)
  // The same logic edit in an app's screen file was asked until #2294: it now goes ahead by the app
  // reading (rules.ts logicOnlyChange), never the mod one, so it is kept as an automatic pass, which a
  // mod hook file's pass never is. The mod one's comment edit above would be held there (Tailwind
  // reads comments), and so would its quoted 'y'.
  expect(Object.keys(w.store).some(k => k.startsWith('auto:'))).toBe(false)
  expect(refusalOf(await call($, edit('a.trim() === b.trim()', 'a === b', '/w/slate/app/page.tsx')))).toBe('')
  // So does an app's own hooks folder under a folder named mods, which no plugin.json beside it makes
  // a Claude Code mod (lessons review): read as an app's file, never a mod's.
  expect(refusalOf(await call($, edit('a.trim() === b.trim()', 'a === b', '/w/slate/src/mods/shop/hooks/useCart.tsx')))).toBe('')
  expect(Object.keys(w.store).filter(k => k.startsWith('auto:')).length).toBe(2)
  expect(refusalOf(await call($, edit("if (!sameReply(e.props.text, 'x')) return next(e)", "if (!sameReply(e.props.text, 'y')) return next(e)", '/w/slate/app/page.tsx')))).toContain(SKIP_QUESTION)
  expect(w.ran.length).toBe(5)
  // A mod hook file whose text the reader cannot follow is asked about, never passed.
  w.files[MOD_HOOK] = MOD_TEXT.replace('// Whether the reply is the one offered.', 'const unclosed = <Box>')
  expect(refusalOf(await call($, edit('a.trim() === b.trim()', 'a === b')))).toContain(SKIP_QUESTION)
  expect(w.ran.length).toBe(5)
})

// #1248: a logic line added directly above a line that draws was asked about for that untouched line.
// Through the whole guard, as the session's Edit reaches it.
test('#1248: a logic line added above one that draws passes unasked; changing that line, or adding one that names the card, is asked', withKit, async ($, on) => {
  const w = world($, on, { files: { [MOD_HOOK]: MOD_TEXT, '/w/slate/payload/mods/demo/.claude-plugin/plugin.json': '{ "name": "demo" }' } })
  const resolve = '    const { Box, Button, Text } = $.ui.resolve(e)\n'
  const edit = (old_string: string, new_string: string) => ({ tool: 'Edit', file_path: MOD_HOOK, old_string, new_string })
  expect(refusalOf(await call($, edit(resolve, `    if (e.props.text === 'z') return next(e)\n${resolve}`)))).toBe('')
  expect(w.ran.length).toBe(1)
  // The drawing line itself, and an added line naming what is drawn, as Dan chose for #1248.
  expect(refusalOf(await call($, edit(resolve, '    const { Box, Button, Text, Newline } = $.ui.resolve(e)\n')))).toContain(SKIP_QUESTION)
  expect(refusalOf(await call($, edit(resolve, `    const card = e.props.text\n${resolve}`)))).toContain(SKIP_QUESTION)
  expect(w.ran.length).toBe(1)
})

// #1823: the #1811 builder's Edit to manual steps' register.tsx (held call
// toolu_01F5RzQjX5PsNPoecZroB4fp) only added names to its imports, word for word below, and was held
// for "card" and "StepsCard" in them. Through the whole guard, beside the mod's card.ts.
const STEPS_HOOK = '/w/slate/payload/mods/manual-steps/hooks/register.tsx'
const STEPS_IMPORTS_OLD = `import type { ManualSteps, StepsCard, StepsPaneId } from '../types/index.d.ts'
import { cardFrom, cardLines, carriedNote, donePrompt, DROPPED_AFTER_MS, finish, fold, keepAdded, keepFinished, nextStep, paneColumns, pressed, sent, VERDICTS } from './card.ts'
import type { DrawnAt, StepsVerdict } from './card.ts'
import { ASKED_PANE, FOLLOW_MS, follow, PANES, UNASKED_PANE } from './place.ts'
import { PROSE_MARK, turnAt } from './turn.ts'
import { waitingPhrase } from './waiting.ts'`
const STEPS_IMPORTS_NEW = `import type { ManualSteps, StepsCard, StepsPages, StepsPaneId } from '../types/index.d.ts'
import { cardFrom, cardLines, carriedNote, donePrompt, DROPPED_AFTER_MS, finish, fold, keepAdded, keepFinished, nextStep, paneColumns, pressed, sent, VERDICTS } from './card.ts'
import type { DrawnAt, StepsVerdict } from './card.ts'
import { isStepsPage, pageRefusal, signsOf } from './page.ts'
import { ASKED_PANE, FOLLOW_MS, follow, PANES, UNASKED_PANE } from './place.ts'
import { PROSE_MARK, turnAt } from './turn.ts'
import { saysNoneNow, waitingPhrase } from './waiting.ts'`
const STEPS_TEXT = `import type { EngineInterface, Register } from 'claude-code'
${STEPS_IMPORTS_OLD}

const publishBand = async ($: EngineInterface, card: StepsCard) => {
  await $.modkit.bandRow({ mod: 'manual-steps', id: 'steps', lines: cardLines(card) })
}

export const register: Register = on => {
  on('ui.render', { component: 'AssistantMessage' }, async ($, e, next) => {
    const { Box, Text } = $.ui.resolve(e)
    return (
      <Box flexDirection="column">
        <Text dimColor>steps left</Text>
        {await next(e)}
      </Box>
    )
  })
}
`

test('#1823: the held Edit adding names to a mod hook file imports passes unasked; one changing what its card draws is still asked', withKit, async ($, on) => {
  const w = world($, on, {
    files: {
      [STEPS_HOOK]: STEPS_TEXT,
      '/w/slate/payload/mods/manual-steps/hooks/card.ts': 'export const cardLines = (card: { heading: string }) => [[{ text: card.heading, bold: true }]]\n',
      '/w/slate/payload/mods/manual-steps/.claude-plugin/plugin.json': '{ "name": "manual-steps" }',
    },
  })
  const edit = (old_string: string, new_string: string) => ({ tool: 'Edit', file_path: STEPS_HOOK, old_string, new_string })
  expect(refusalOf(await call($, edit(STEPS_IMPORTS_OLD, STEPS_IMPORTS_NEW)))).toBe('')
  expect(w.ran.length).toBe(1)
  // What the card's band row is handed, which names the card too, is still asked.
  expect(refusalOf(await call($, edit('lines: cardLines(card) })', 'lines: cardLines(card).slice(1) })')))).toContain(SKIP_QUESTION)
  expect(w.ran.length).toBe(1)
})

// #1823 held a toast's new words in a mod's .tsx hook file (Dan, 2026-10-27: "message wording should
// be asked about"); #2845 reverses that (Dan, 2026-11-12: "any words"): the words pass and are
// recorded, named, while a placement change passes unrecorded.
test("#1823, #2845: a placement change passes; the same Write also rewording a toast passes too, recorded naming the words", withKit, async ($, on) => {
  const text = `import type { EngineInterface, Register } from 'claude-code'

const PANE_COLUMNS = 144
export const placeFor = (columns: number) => (columns >= PANE_COLUMNS ? 'pane' : 'band')

// Step numbers are counted from one where they are said.
const shown = (n: number) => n + 1

const copied = ($: EngineInterface, n: number) => {
  $.ui.toast(\`Copied the value for step \${shown(n)}.\`)
}

export const register: Register = on => {
  on('ui.render', { component: 'AssistantMessage' }, async ($, e, next) => {
    const { Text } = $.ui.resolve(e)
    return <Text dimColor>steps</Text>
  })
}
`
  const w = world($, on, {
    files: {
      [STEPS_HOOK]: text,
      '/w/slate/payload/mods/manual-steps/hooks/card.ts': 'export const cardLines = () => []\n',
      '/w/slate/payload/mods/manual-steps/.claude-plugin/plugin.json': '{ "name": "manual-steps" }',
    },
  })
  const write = (content: string) => ({ tool: 'Write', file_path: STEPS_HOOK, content })
  const placed = text.replace('const PANE_COLUMNS = 144', 'const PANE_COLUMNS = 110')
  expect(refusalOf(await call($, write(placed)))).toBe('')
  expect(w.ran.length).toBe(1)
  expect(autosOf(w)).toEqual([])
  expect(refusalOf(await call($, write(placed.replace('Copied the value for step', 'Copied that value for step'))))).toBe('')
  expect(w.ran.length).toBe(2)
  const autos = autosOf(w)
  expect(autos.map(a => a.files)).toEqual([['payload/mods/manual-steps/hooks/register.tsx']])
  expect(autos[0]?.why).toContain('Copied that value for step')
})

// #1275: the #1263 divider was added to manual steps' card.ts, which builds every line the steps card
// draws, and the guard never saw it, since only a mod's .tsx and .jsx files counted. A mod's .ts hook
// file is judged by what in it reaches what the mod draws (rules.ts drawsChange), read beside the
// mod's other hook files. The fixture is shaped after manual steps: card.ts builds, register.tsx draws.
const DEMO = '/w/slate/payload/mods/demo/hooks'
const LINES = `${DEMO}/card.ts`
const LINES_TEXT = `export const DROPPED_AFTER_MS = 2 * 60_000
const AMBER = 'warning'
export const cardLines = (card: { heading: string; steps: { title: string }[] }) => {
  const lines: unknown[] = [[{ text: card.heading, color: AMBER }]]
  card.steps.forEach((s, i) => {
    lines.push([{ text: \`\${i + 1}. \${s.title}\`, bold: true }])
  })
  return lines
}
`
const KEYS_TEXT = "export const keyOf = (repo: string): string => `steps:${repo}`\n"
const DRAWS_TEXT = `import type { Register } from 'claude-code'
import { cardLines, DROPPED_AFTER_MS } from './card.ts'
import { keyOf } from './keys.ts'

export const register: Register = on => {
  on('session.start', async ($, e, next) => {
    const card = await $.store.get(keyOf(e.repo))
    if (DROPPED_AFTER_MS < 0) return next(e)
    await $.modkit.bandRow({ mod: 'demo', id: 'steps', slot: 'steps', lines: cardLines(card) as never })
    return next(e)
  })
}
`
const DEMO_FILES = { [LINES]: LINES_TEXT, [`${DEMO}/keys.ts`]: KEYS_TEXT, [`${DEMO}/register.tsx`]: DRAWS_TEXT, '/w/slate/payload/mods/demo/.claude-plugin/plugin.json': '{ "name": "demo" }' }
const DIVIDER = { tool: 'Edit', file_path: LINES, old_string: '  card.steps.forEach((s, i) => {\n', new_string: '  card.steps.forEach((s, i) => {\n    if (i > 0) lines.push({ divider: true })\n' }
const LOGIC = { tool: 'Edit', file_path: LINES, old_string: '2 * 60_000', new_string: '3 * 60_000' }

test('#1275: a look change in a mod line builder file is asked about; a logic only edit there, and any edit to a .ts file that draws nothing, pass', withKit, async ($, on) => {
  const w = world($, on, { files: { ...DEMO_FILES } })
  const why = refusalOf(await call($, DIVIDER))
  expect(why).toContain(SKIP_QUESTION)
  expect(why).toContain('payload/mods/demo/hooks/card.ts')
  // Undoing an edit of its own is judged by what it changes there too, and the refusal says so.
  expect(why).toContain('undoing an earlier edit of your own is judged by the lines it changes')
  // So is a value the builder uses, though its line names no drawing word.
  expect(refusalOf(await call($, { tool: 'Edit', file_path: LINES, old_string: "const AMBER = 'warning'", new_string: "const AMBER = 'error'" }))).toContain(SKIP_QUESTION)
  expect(refusalOf(await call($, LOGIC))).toBe('')
  expect(refusalOf(await call($, { tool: 'Edit', file_path: `${DEMO}/keys.ts`, old_string: '`steps:${repo}`', new_string: '`manual-steps:${repo}`' }))).toBe('')
  // A new .ts file: one building a run is asked about, one that draws nothing passes.
  expect(refusalOf(await call($, { tool: 'Write', file_path: `${DEMO}/row.ts`, content: "export const row = (t: string) => [{ text: t, color: 'warning' }]\n" }))).toContain(SKIP_QUESTION)
  expect(refusalOf(await call($, { tool: 'Write', file_path: `${DEMO}/twice.ts`, content: 'export const twice = (n: number) => n * 2\n' }))).toBe('')
  expect(w.ran.map(r => r.input.file_path)).toEqual([LINES, `${DEMO}/keys.ts`, `${DEMO}/twice.ts`])
})

test("#1275: a shell write making a line builder file draw differently is undone and asked about, to one that draws nothing passes, and an app's .ts or a mod's test file is never read so", withKit, async ($, on) => {
  const w = world($, on, { files: { ...DEMO_FILES, [`${SCRATCH}/.keep`]: '', '/w/slate/src/mods/shop/hooks/card.ts': LINES_TEXT, '/w/slate/payload/mods/demo/tests/card.test.ts': LINES_TEXT } })
  // What sed leaves is read once it ran (#1576, judged after as #1296 judges a file that drew nothing).
  w.ctl.shell = { [LINES]: LINES_TEXT.replace('bold: true', 'bold: false') }
  const why = refusalOf(await call($, { tool: 'Bash', command: "sed -i '' 's/bold: true/bold: false/' payload/mods/demo/hooks/card.ts" }))
  expect(why).toContain(SKIP_QUESTION)
  expect(why).toContain('was undone')
  expect(w.files[LINES]).toBe(LINES_TEXT)
  w.ctl.shell = {}
  expect(refusalOf(await call($, { tool: 'Bash', command: "sed -i '' 's/steps:/s:/' payload/mods/demo/hooks/keys.ts" }))).toBe('')
  // Under a folder named mods with no plugin.json, and a mod's own test: no mod hook file, as before.
  expect(refusalOf(await call($, { ...DIVIDER, file_path: '/w/slate/src/mods/shop/hooks/card.ts' }))).toBe('')
  expect(refusalOf(await call($, { ...DIVIDER, file_path: '/w/slate/payload/mods/demo/tests/card.test.ts' }))).toBe('')
  expect(w.ran.length).toBe(4)
})

// #1841 held a toast reworded in a mod's .ts hook file (Dan, 2026-10-27: "message wording should be
// asked about"); #2845 reverses it (Dan, 2026-11-12: "any words"). Shaped after mods/secret-guard's
// register.ts, which draws nothing.
const GUARD_HOOK = `${DEMO}/guard.ts`
const GUARD_TEXT = `import type { EngineInterface } from 'claude-code'
export const KEEP_SPEC = { name: 'keep_job', description: 'Keep a background job running on purpose.' }
export const refuse = async ($: EngineInterface, what: string) => {
  if (what.length > 3) await $.ui.toast('Blocked a command that would print a secret.')
}
`
test("#1841, #2845: a toast reworded in a mod's .ts hook file passes, recorded; a logic change there and a tool description pass with no record", withKit, async ($, on) => {
  const w = world($, on, { files: { ...DEMO_FILES, [GUARD_HOOK]: GUARD_TEXT, [`${SCRATCH}/.keep`]: '' } })
  const edit = (from: string, to: string) => ({ tool: 'Edit', file_path: GUARD_HOOK, old_string: from, new_string: to })
  expect(refusalOf(await call($, edit('what.length > 3', 'what.length > 5')))).toBe('')
  expect(refusalOf(await call($, edit('running on purpose.', 'up on purpose.')))).toBe('')
  expect(autosOf(w)).toEqual([])
  expect(refusalOf(await call($, edit('Blocked a command that', 'Stopped a command that')))).toBe('')
  expect(w.ran.length).toBe(3)
  expect(autosOf(w).length).toBe(1)
})

// #2294: Dan, 2026-11-05: "If you're confident that nothing on screen changes don't ask me to make a
// decision and just skip design rounds automatically". Decided by the guard's own reading of the edit
// (rules.ts logicOnlyChange), never by what a session says, and each pass is recorded with why.
test('#2294: a logic only edit to an app page goes through unasked and is recorded as an automatic pass; text, a look, unreadable text and a failed record are still held', withKit, async ($, on) => {
  const w = world($, on, { files: { [RESULT]: RESULT_TEXT } })
  const edit = (from: string, to: string) => ({ tool: 'Edit', file_path: RESULT, old_string: from, new_string: to })
  expect(refusalOf(await call($, edit('}: Props)', '}: ResultProps)')))).toBe('')
  expect(w.ran.length).toBe(1)
  const autos = Object.entries(w.store).filter(([k]) => k.startsWith('auto:'))
  expect(autos.length).toBe(1)
  expect(autos[0]?.[1]).toMatchObject({ kind: 'no-screen-change', tool: 'Edit', files: ['src/app/my-offers/result/page.tsx'], subjects: ['issue #978 in slate'] })
  expect(String((autos[0]?.[1] as { why?: string }).why)).toContain('#2294')
  // Nothing asked, no card, no answer for the issue, and Dan's own passes are never written.
  expect(w.asked).toEqual([])
  expect(w.cards).toEqual([])
  expect(w.store['record:/w/slate|issue:978']).toBeUndefined()
  expect(Object.keys(w.store).some(k => k.startsWith('pass:'))).toBe(false)
  // Held: a new message, a look word, text the reader cannot follow.
  expect(refusalOf(await call($, edit('  return (', "  if (!slots) throw new Error('No slots to book')\n  return (")))).toContain(SKIP_QUESTION)
  expect(refusalOf(await call($, edit('  return (', '  const theme = pick(slots)\n  return (')))).toContain(SKIP_QUESTION)
  expect(refusalOf(await call($, edit('  return (', "  const a = 'x\n  return (")))).toContain(SKIP_QUESTION)
  // An import swapped for another is held even split into two runs of lines, one taking the old
  // import away at the top and one adding the new at the end (lessons review of #2294): the
  // logic reading judges the whole change, never a run at a time.
  const page = String(w.files[RESULT])
  const swapped = `${page.replace("import { BookingCalendar } from '@/components/BookingCalendar'\n", '')}import { BookingCalendar } from '@/components/OtherCalendar'\n`
  expect(refusalOf(await call($, { tool: 'Write', file_path: RESULT, content: swapped }))).toContain(SKIP_QUESTION)
  expect(w.ran.length).toBe(1)
  // A pass that cannot be recorded is not made: held and asked, as before.
  w.ctl.storeSetFails = true
  expect(refusalOf(await call($, edit('}: Props)', '}: PageProps)')))).toContain(SKIP_QUESTION)
  w.ctl.storeSetFails = false
  expect(w.ran.length).toBe(1)
})

// #2348: an automatic pass that could not be recorded held the call without looking for Dan's own
// Not a look or wording change for it (named Not a look change since #2845), so a call he had
// already let through was asked about again.
test('#2348: a logic only edit whose automatic pass cannot be recorded goes through on Dan\'s earlier Not a look change, and is held without one', withKit, async ($, on) => {
  const w = world($, on, { files: { [RESULT]: RESULT_TEXT } })
  const edit = (from: string, to: string) => ({ tool: 'Edit', file_path: RESULT, old_string: from, new_string: to })
  // Only the automatic pass fails to save; Dan's own answers save as usual.
  w.ctl.storeSetFailKey = 'auto:'
  // No earlier answer: held and asked, as today.
  const why = refusalOf(await call($, edit('}: Props)', '}: ResultProps)')))
  expect(why).toContain(SKIP_QUESTION)
  // Said as what the guard found, never as a look change (L11, folded into #2845).
  expect(why).toContain('as leaving the look unchanged, but its automatic pass could not be recorded (')
  expect(why).not.toContain('changes how the screen looks')
  expect(w.ran.length).toBe(0)
  // Dan lets this very call through; resent, it is not asked about again though the automatic pass
  // still cannot be saved.
  await askSkip($, w, why, NOT_LOOK)
  expect(Object.keys(w.store).some(k => k.startsWith('pass:'))).toBe(true)
  const asked = w.asked.length
  expect(refusalOf(await call($, edit('}: Props)', '}: ResultProps)')))).toBe('')
  expect(w.asked.length).toBe(asked)
  expect(w.ran.length).toBe(1)
  expect(Object.keys(w.store).some(k => k.startsWith('auto:'))).toBe(false)
  // A different logic only edit he never answered for is still held.
  expect(refusalOf(await call($, edit('}: Props)', '}: PageProps)')))).toContain(SKIP_QUESTION)
  expect(w.ran.length).toBe(1)
})

// #2845: Dan, 2026-11-12, "any words": added, reworded or removed message text in a mod passes with
// nothing asked, kept on record as an automatic pass naming the words; only a change to how something
// looks stops. This reverses the wording holds of #1837 and #1841 (#1823), #1859, #1925 and #1934.
const autosOf = (w: { store: Record<string, unknown> }) => Object.entries(w.store).filter(([k]) => k.startsWith('auto:')).map(([, v]) => v as { kind: string; files: string[]; subjects: string[]; why: string })
test("#2845: a mod hook edit that only changes a message's words passes unasked and is recorded naming them; one changing what the mod draws is still held", withKit, async ($, on) => {
  const w = world($, on, { files: { ...DEMO_FILES, [GUARD_HOOK]: GUARD_TEXT, [ANSWERS_HOOK]: ANSWERS_TEXT, [`${SCRATCH}/.keep`]: '' } })
  const edit = (file: string, from: string, to: string) => ({ tool: 'Edit', file_path: file, old_string: from, new_string: to })
  // A new sentence added, a toast reworded, a sentence taken away, a picker's label changed: each
  // judged against the file as it stands (the stand in tool writes nothing).
  expect(refusalOf(await call($, edit(GUARD_HOOK, '  if (what', "  if (!what) return { deny: 'Blocked: there was nothing to check.' }\n  if (what")))).toBe('')
  expect(refusalOf(await call($, edit(GUARD_HOOK, 'Blocked a command that', 'Stopped a command that')))).toBe('')
  expect(refusalOf(await call($, edit(GUARD_HOOK, "  if (what.length > 3) await $.ui.toast('Blocked a command that would print a secret.')\n", '')))).toBe('')
  expect(refusalOf(await call($, edit(ANSWERS_HOOK, "label: 'Skip them'", "label: 'Skip the rounds'")))).toBe('')
  expect(w.ran.length).toBe(4)
  expect(w.asked).toEqual([])
  expect(w.cards).toEqual([])
  const autos = autosOf(w)
  expect(autos.length).toBe(4)
  for (const a of autos) {
    expect(a).toMatchObject({ kind: 'no-screen-change', tool: 'Edit', subjects: ['issue #978 in slate'] })
    expect(a.why).toContain('#2845')
    expect(a.why).toContain('only the words of a message')
  }
  expect(autos.map(a => a.files)).toEqual([[`payload/mods/demo/hooks/guard.ts`], [`payload/mods/demo/hooks/guard.ts`], [`payload/mods/demo/hooks/guard.ts`], [`payload/mods/demo/hooks/answers.ts`]])
  expect(autos[0]?.why).toContain('Blocked: there was nothing to check.')
  expect(autos[1]?.why).toContain('Stopped a command that')
  expect(autos[2]?.why).toContain('Blocked a command that')
  expect(autos[3]?.why).toContain('Skip the rounds')
  // A logic change records nothing, as before.
  expect(refusalOf(await call($, edit(GUARD_HOOK, 'what.length > 3', 'what.length > 5')))).toBe('')
  expect(autosOf(w).length).toBe(4)
  // A shell write changing only words runs, is not undone, and is recorded.
  w.ctl.shell = { [GUARD_HOOK]: GUARD_TEXT.replace('Blocked a command that', 'Halted a command that') }
  expect(refusalOf(await call($, { tool: 'Bash', command: "sed -i '' 's/Blocked a command/Halted a command/' payload/mods/demo/hooks/guard.ts" }))).toBe('')
  expect(w.files[GUARD_HOOK]).toContain('Halted a command that')
  expect(autosOf(w).length).toBe(5)
  expect(autosOf(w).some(a => a.why.includes('Halted a command that'))).toBe(true)
  w.ctl.shell = {}
  // What a mod draws is still held: a line builder's style, by an Edit and by a shell write.
  expect(refusalOf(await call($, { tool: 'Edit', file_path: LINES, old_string: 'bold: true', new_string: 'bold: false' }))).toContain(SKIP_QUESTION)
  w.ctl.shell = { [LINES]: LINES_TEXT.replace('bold: true', 'bold: false') }
  expect(refusalOf(await call($, { tool: 'Bash', command: "sed -i '' 's/bold: true/bold: false/' payload/mods/demo/hooks/card.ts" }))).toContain('was undone')
  expect(w.files[LINES]).toBe(LINES_TEXT)
})

// Dan, 2026-11-12, for #2845: a refused command leaves nothing behind, so a file it changed only in a
// message's words is put back beside the one it changed the look of, and nothing is recorded; run
// again once Dan answers, the words pass and are recorded then.
test('#2845: a shell write changing a look and a message\'s words is refused, both files put back, nothing recorded', withKit, async ($, on) => {
  const w = world($, on, { files: { ...DEMO_FILES, [GUARD_HOOK]: GUARD_TEXT, [`${SCRATCH}/.keep`]: '' } })
  w.ctl.shell = { [GUARD_HOOK]: GUARD_TEXT.replace('Blocked a command that', 'Halted a command that'), [LINES]: LINES_TEXT.replace('bold: true', 'bold: false') }
  const why = refusalOf(await call($, { tool: 'Bash', command: "sed -i '' -e 's/Blocked a command/Halted a command/' -e 's/bold: true/bold: false/' payload/mods/demo/hooks/guard.ts payload/mods/demo/hooks/card.ts" }))
  expect(why).toContain(SKIP_QUESTION)
  expect(why).toContain('payload/mods/demo/hooks/guard.ts was undone')
  expect(w.files[GUARD_HOOK]).toBe(GUARD_TEXT)
  expect(w.files[LINES]).toBe(LINES_TEXT)
  expect(autosOf(w)).toEqual([])
  w.ctl.shell = {}
})

// The refusal for a pass that could not be recorded says what the guard found, never that the edit
// changes the look (L11; Dan folded this into #2845, 2026-11-12).
const UNRECORDED = 'as leaving the look unchanged, but its automatic pass could not be recorded ('
test('#2845: a words only pass that cannot be recorded is not made, and one on an issue Dan let skip records nothing', withKit, async ($, on) => {
  const w = world($, on, { files: { ...DEMO_FILES, [GUARD_HOOK]: GUARD_TEXT, [`${SCRATCH}/.keep`]: '' } })
  const edit = (from: string, to: string) => ({ tool: 'Edit', file_path: GUARD_HOOK, old_string: from, new_string: to })
  w.ctl.storeSetFailKey = 'auto:'
  const why = refusalOf(await call($, edit('Blocked a command that', 'Stopped a command that')))
  expect(why).toContain(SKIP_QUESTION)
  expect(why).toContain(UNRECORDED)
  expect(why).not.toContain('changes how the screen looks')
  expect(JSON.stringify(w.cards)).not.toContain('may change how something looks')
  expect(w.ran.length).toBe(0)
  // A shell write changing only words, whose pass cannot be recorded, is put back, saying so as what
  // the guard found, never as a change to what the mod draws.
  w.ctl.shell = { [GUARD_HOOK]: GUARD_TEXT.replace('Blocked a command that', 'Halted a command that') }
  const shell = refusalOf(await call($, { tool: 'Bash', command: "sed -i '' 's/Blocked a command/Halted a command/' payload/mods/demo/hooks/guard.ts" }))
  expect(shell).toContain('was undone: the guard read it as leaving the look unchanged, but its automatic pass could not be recorded.')
  expect(shell).toContain(UNRECORDED)
  expect(shell).not.toContain('changes how the screen looks')
  expect(shell).not.toContain('what the mod draws')
  expect(w.files[GUARD_HOOK]).toBe(GUARD_TEXT)
  w.ctl.shell = {}
  w.ctl.storeSetFailKey = undefined
  const ran = w.ran.length
  await askSkip($, w, why, SKIP_YES)
  expect(refusalOf(await call($, edit('Blocked a command that', 'Stopped a command that')))).toBe('')
  expect(w.ran.length).toBe(ran + 1)
  expect(autosOf(w)).toEqual([])
})

// #1925 held an answer's description, which Dan reads in the picker, as a message's words; #2845
// reverses that hold (Dan, 2026-11-12: "any words"): it passes, recorded naming the words, by an Edit
// or a shell write, and a tool's description passes with no record.
const ANSWERS_HOOK = `${DEMO}/answers.ts`
const ANSWERS_TEXT = `export const TOOL_SPEC = { name: 'skip_rounds', description: 'Ask Dan whether to skip design rounds.' }
export const skipOptions = () => [
  { label: 'Skip them', description: 'Edits that change the look go ahead' },
  { label: 'Run /design-rounds', description: 'Nothing that changes the look is edited until you settle a design round' },
]
`
test("#1925, #2845: an answer's description reworded in a mod's .ts hook file passes, recorded, by an Edit or a shell write; a tool's description passes with no record", withKit, async ($, on) => {
  const w = world($, on, { files: { ...DEMO_FILES, [ANSWERS_HOOK]: ANSWERS_TEXT, [`${SCRATCH}/.keep`]: '' } })
  const edit = (from: string, to: string) => ({ tool: 'Edit', file_path: ANSWERS_HOOK, old_string: from, new_string: to })
  expect(refusalOf(await call($, edit('Ask Dan whether to skip', 'Ask Dan if he wants to skip')))).toBe('')
  expect(autosOf(w)).toEqual([])
  expect(refusalOf(await call($, edit('changes the look is edited', 'changes the look or wording is edited')))).toBe('')
  expect(autosOf(w)[0]?.why).toContain('or wording')
  w.ctl.shell = { [ANSWERS_HOOK]: ANSWERS_TEXT.replace('the look go ahead', 'the look or wording go ahead') }
  expect(refusalOf(await call($, { tool: 'Bash', command: "sed -i '' 's/the look go/the look or wording go/' payload/mods/demo/hooks/answers.ts" }))).toBe('')
  expect(w.files[ANSWERS_HOOK]).toContain('the look or wording go ahead')
  expect(w.ran.length).toBe(3)
  expect(autosOf(w).length).toBe(2)
})

// #1934 held a reworded question a mod hands AskUserQuestion through next(), or the header above it,
// as a message's words; #2845 reverses that: it passes, recorded naming the words.
const QUESTION_HOOK = `${DEMO}/question.ts`
const QUESTION_TEXT = `export const askSettled = (next: (e: object) => Promise<unknown>) =>
  next({ questions: [{ question: 'Is this design settled?', header: 'Settled', options: [{ label: 'Yes', description: 'It is settled' }], multiSelect: false }] })
`
test("#1934, #2845: a question's text or header reworded in a mod's .ts hook file passes, recorded naming the words; the logic beside it passes with no record", withKit, async ($, on) => {
  const w = world($, on, { files: { ...DEMO_FILES, [QUESTION_HOOK]: QUESTION_TEXT, [`${SCRATCH}/.keep`]: '' } })
  const edit = (from: string, to: string) => ({ tool: 'Edit', file_path: QUESTION_HOOK, old_string: from, new_string: to })
  expect(refusalOf(await call($, edit('multiSelect: false', 'multiSelect: true')))).toBe('')
  expect(autosOf(w)).toEqual([])
  expect(refusalOf(await call($, edit('Is this design settled?', 'Is the design settled?')))).toBe('')
  expect(refusalOf(await call($, edit("header: 'Settled'", "header: 'Design settled'")))).toBe('')
  expect(w.ran.length).toBe(3)
  expect(autosOf(w).map(a => a.why.includes('Is the design settled?') || a.why.includes('Design settled'))).toEqual([true, true])
})

// #1933: on 2026-10-29 the #1925 builder copied rules.ts to hooks/rules-before-1925.tmp.ts by mistake,
// and its rm was undone as words of a message Dan reads taken away, leaving the copy stranded in the
// hooks folder until Dan answered. A file git has never tracked holds no words of the mod as it ships,
// so taking it away passes, by git's own index (ls-files). A tracked hook file's removal is still undone
// and asked about, and so is one git cannot answer for.
const SCRATCH_COPY = `${DEMO}/guard-before-1933.tmp.ts`
const OLD_DRAWS = `${DEMO}/register-old.tsx`
test('#1933: removing a mod hook file git has never tracked passes; removing a tracked one, or one git cannot answer for, is still undone and asked about', withKit, async ($, on) => {
  const w = world($, on, { files: { ...DEMO_FILES, [GUARD_HOOK]: GUARD_TEXT, [SCRATCH_COPY]: GUARD_TEXT, [OLD_DRAWS]: DRAWS_TEXT, [`${SCRATCH}/.keep`]: '' } })
  w.ctl.untracked = [SCRATCH_COPY, OLD_DRAWS]
  w.ctl.gone = [SCRATCH_COPY]
  expect(refusalOf(await call($, { tool: 'Bash', command: 'rm payload/mods/demo/hooks/guard-before-1933.tmp.ts' }))).toBe('')
  expect(w.files[SCRATCH_COPY]).toBeUndefined()
  expect(w.gitRuns).toContain('git -C /w/slate ls-files -z -- :(literal,icase)payload/mods/demo/hooks/guard-before-1933.tmp.ts')
  // A TSX one that draws, untracked, the same.
  w.ctl.gone = [OLD_DRAWS]
  expect(refusalOf(await call($, { tool: 'Bash', command: 'rm -f payload/mods/demo/hooks/register-old.tsx' }))).toBe('')
  expect(w.files[OLD_DRAWS]).toBeUndefined()
  // A tracked hook file that draws: put back and asked about, as before. (One that only sends a
  // message is taken away as words alone since #2845, and passes.)
  w.ctl.gone = [LINES]
  const why = refusalOf(await call($, { tool: 'Bash', command: 'rm payload/mods/demo/hooks/card.ts' }))
  expect(why).toContain(SKIP_QUESTION)
  expect(why).toContain('was undone')
  expect(w.files[LINES]).toBe(LINES_TEXT)
  // Where git cannot say, the file counts as tracked.
  w.files[SCRATCH_COPY] = LINES_TEXT
  w.ctl.gone = [SCRATCH_COPY]
  w.ctl.lsFilesFails = true
  expect(refusalOf(await call($, { tool: 'Bash', command: 'rm payload/mods/demo/hooks/guard-before-1933.tmp.ts' }))).toContain('was undone')
  expect(w.files[SCRATCH_COPY]).toBe(LINES_TEXT)
  expect(w.ran.length).toBe(4)
})

// A look change, by an Edit or a shell write, says the look (the refusal wording #1859 kept for it).
test('a look change to a mod hook file says the look, by an Edit or a shell write', withKit, async ($, on) => {
  const w = world($, on, { files: { ...DEMO_FILES, [`${SCRATCH}/.keep`]: '' } })
  const LOOK = 'changes how the screen looks'
  const look = refusalOf(await call($, DIVIDER))
  expect(look).toContain(`payload/mods/demo/hooks/card.ts ${LOOK}`)
  const divided = LINES_TEXT.replace('  card.steps.forEach((s, i) => {\n', '  card.steps.forEach((s, i) => {\n    if (i > 0) lines.push({ divider: true })\n')
  w.ctl.shell = { [LINES]: divided }
  const drawn = refusalOf(await call($, { tool: 'Bash', command: "sed -i '' 's/x/y/' payload/mods/demo/hooks/card.ts" }))
  expect(drawn).toContain('was undone: it changed what the mod draws on screen')
  expect(drawn).toContain(`payload/mods/demo/hooks/card.ts ${LOOK}`)
})

// An edit the guard cannot apply to the file as it stands cannot be read before it runs, so it is
// held where the file draws now. One to a file that only sends a message passes since #2845 (it was
// held as a message's words from #1859). Since #1954 that is only an edit Claude Code's Edit may
// still apply, its curly quotes matched to the file's straight ones: one that would not apply at all
// is told so instead (below).
const CURLY = (s: string) => s.replace(/'/g, '’')
test("#2845: an edit that may apply only by Claude Code's quote matching passes to a mod's .ts hook file that only sends a message, and is held as the look in one that draws", withKit, async ($, on) => {
  world($, on, { files: { ...DEMO_FILES, [GUARD_HOOK]: GUARD_TEXT } })
  const LOOK = 'changes how the screen looks'
  expect(refusalOf(await call($, { tool: 'Edit', file_path: GUARD_HOOK, old_string: CURLY("toast('Blocked"), new_string: "toast('Stopped" }))).toBe('')
  const lines = LINES_TEXT.split('\n').find(l => l.includes("'")) as string
  const look = refusalOf(await call($, { tool: 'Edit', file_path: LINES, old_string: CURLY(lines), new_string: lines }))
  expect(look).toContain(`payload/mods/demo/hooks/card.ts ${LOOK}`)
  expect(look.includes('the words of a message')).toBe(false)
})

// #1954: the #1951 builder's Edit to mod-kit's commands.ts was held as one that "changes the words of a
// message Dan reads" (design-round-guard:toolu_01B72rWoH2k6ViHLqnKXaapK, 2026-10-30). Reproduced from
// its transcript: the regex constant and the comment it added changed no message's words, and the same
// edit with its text right passes. Its old_string had lost the parenthesis before `$NAME`, so it would
// not apply, and the guard held it as an edit it could not read, worded as a message change, for Dan
// to answer. An edit that would not apply at all changes nothing (the Edit tool refuses it), so it is
// told so and to send it again with the file's own text, which is judged as any edit is; Dan is asked
// nothing.
const COMMENTED = `${GUARD_TEXT}// A word holding a pattern character only inside quotes ('*push*', "app/*.css") is handed on as written.
const GLOB_CHAR = /[*?[\\]{}()~^#]/
export const quotedGlob = (w: string) => GLOB_CHAR.test(w)
`
// Since #2845 a file that only sends a message draws nothing, so an edit there that would not apply
// is not held at all and goes to the Edit tool, which refuses it; only one to a file that draws is
// told it would not apply.
test("#1954, #2845: an edit that would not apply is told so where the guard would hold it, and passes to a file that draws nothing; a regex and a comment pass, a message's words pass recorded", withKit, async ($, on) => {
  const w = world($, on, { files: { ...DEMO_FILES, [GUARD_HOOK]: COMMENTED } })
  // The #1951 builder's slip: a comment's line missing its parenthesis, whatever the edit adds.
  const slip = {
    tool: 'Edit',
    file_path: GUARD_HOOK,
    old_string: '// A word holding a pattern character only inside quotes \'*push*\', "app/*.css") is handed on as written.',
    new_string: '// A word holding a pattern character only inside quotes is handed on as written.',
  }
  const why = refusalOf(await call($, { tool: 'Edit', file_path: LINES, old_string: 'no such text', new_string: 'anything' }))
  expect({ stale: why.includes('would not apply'), asked: why.includes(SKIP_QUESTION) }).toEqual({ stale: true, asked: false })
  for (const input of [
    slip,
    { tool: 'MultiEdit', file_path: GUARD_HOOK, edits: [{ old_string: 'Blocked a command', new_string: 'Stopped a command' }, { old_string: 'Blocked a command', new_string: 'x' }] },
    // Twice in the file, with no replace_all: Claude Code's Edit refuses it too.
    { tool: 'Edit', file_path: GUARD_HOOK, old_string: 'GLOB_CHAR', new_string: 'PATTERN_CHAR' },
  ])
    expect({ input, why: refusalOf(await call($, input)) }).toEqual({ input, why: '' })
  // No card for Dan, nothing left waiting on him, and nothing recorded for edits never read.
  expect(w.cards).toEqual([])
  expect(w.ran.length).toBe(3)
  expect(autosOf(w)).toEqual([])
  // The same edit with its text right: a comment and a regex literal change no message's words.
  expect(refusalOf(await call($, { ...slip, old_string: slip.old_string.replace("quotes '", "quotes ('") }))).toBe('')
  const added = { tool: 'Edit', file_path: GUARD_HOOK, old_string: 'export const refuse = async (', new_string: "// Shell examples: '*push*', \"app/*.css\" and app/\\*x are handed on; ''*x'' is not.\nconst ESCAPED = /[\\\\'\"]/\nexport const refuse = async (" }
  expect(refusalOf(await call($, added))).toBe('')
  expect(autosOf(w)).toEqual([])
  // A message's words changed, alone or beside them, pass, each recorded naming the words.
  const reword = { old_string: "toast('Blocked a command that", new_string: "toast('Stopped a command that" }
  for (const input of [
    { tool: 'Edit', file_path: GUARD_HOOK, ...reword },
    { tool: 'MultiEdit', file_path: GUARD_HOOK, edits: [{ old_string: added.old_string, new_string: added.new_string }, reword] },
  ])
    expect(refusalOf(await call($, input))).toBe('')
  expect(w.ran.length).toBe(7)
  expect(autosOf(w).map(a => a.why.includes('Stopped a command that'))).toEqual([true, true])
})

// #1341: a python heredoc that only reflowed a comment in this guard's own register.ts was refused as a
// look change. A change to comments alone draws nothing, by any tool the guard can read before it runs.
test('#1341: an edit to comments alone in a mod hook file passes unasked by Edit, MultiEdit or Write; beside a look change, or in what only looks like a comment, it is asked', withKit, async ($, on) => {
  const w = world($, on, { files: { ...DEMO_FILES, '/w/slate/app/page.tsx': MOD_TEXT } })
  // A comment inside a line builder in a mod's .ts hook file, among what it draws (register.tsx draws
  // its lines here, until MOD_TEXT takes that file's place below).
  expect(refusalOf(await call($, { tool: 'Edit', file_path: LINES, old_string: '    lines.push(', new_string: '    // One numbered, bold line a step.\n    lines.push(' }))).toBe('')
  w.files[MOD_HOOK] = MOD_TEXT
  const edit = (old_string: string, new_string: string, file_path = MOD_HOOK) => ({ tool: 'Edit', file_path, old_string, new_string })
  // A JSX comment on a line of its own among what the hook draws.
  expect(refusalOf(await call($, edit('        {button}\n', '        {/* the button, or what to type where a click may not land */}\n        {button}\n')))).toBe('')
  // A comment reflowed onto two lines, and a JSX comment, in one MultiEdit.
  const multi = {
    tool: 'MultiEdit',
    file_path: MOD_HOOK,
    edits: [
      { old_string: '// Whether the reply is the one offered.', new_string: '// Whether the reply is the one\n// offered.' },
      { old_string: '      <Box flexDirection="column">\n', new_string: '      <Box flexDirection="column">\n        {/* the reply, under its button */}\n' },
    ],
  }
  expect(refusalOf(await call($, multi))).toBe('')
  // A Write leaving the file as it was but for a header comment.
  expect(refusalOf(await call($, { tool: 'Write', file_path: MOD_HOOK, content: `// The demo mod's reply button.\n${MOD_TEXT}` }))).toBe('')
  expect(w.ran.length).toBe(4)
  // A comment beside a look change is asked about.
  expect(refusalOf(await call($, edit('<Box flexDirection="column">\n        {button}', '<Box flexDirection="row">\n        {/* side by side */}\n        {button}')))).toContain(SKIP_QUESTION)
  // JSX text and a quoted prop spelled like a comment are what the screen shows.
  expect(refusalOf(await call($, edit('</Text>/simpler', '</Text>// simpler')))).toContain(SKIP_QUESTION)
  expect(refusalOf(await call($, edit('label="Simpler"', 'label="// Simpler"')))).toContain(SKIP_QUESTION)
  // A JSX comment put inside a line of text, which leaves a space more on screen.
  expect(refusalOf(await call($, edit('<Text dimColor>type: </Text>', '<Text dimColor>type: {/* the command */} </Text>')))).toContain(SKIP_QUESTION)
  // An app's own screen file is not read so: a comment there may be what Tailwind scans for a class.
  expect(refusalOf(await call($, edit('        {button}\n', '        {/* bg-red-500 */}\n        {button}\n', '/w/slate/app/page.tsx')))).toContain(SKIP_QUESTION)
  expect(w.ran.length).toBe(4)
})

// #1576 (its comment, from the #1524 builder on 2026-10-23): a shell edit of this guard's own
// register.ts, drawing nothing new, was held as a possible look change while the same change by the
// Edit tool passed, since what a shell command leaves cannot be read before it runs and a file that
// draws was held whole (#1341). A shell write to a mod's hook file, .ts, .tsx or .jsx, is now judged
// by what it leaves, by the rule its Edit is judged by: read once it ran, as #1296 reads one that drew
// nothing (Dan, 2026-10-17: judge after, and undo). One that changes what the mod draws, on an issue
// Dan has not answered for, is put back, its text kept in the scratchpad, and waits on him.
test('#1576: a shell write to a mod hook file that draws is judged by what it leaves, as the Edit tool is: logic and comments stand, a look change is undone', withKit, async ($, on) => {
  const w = world($, on, { files: { ...DEMO_FILES, [`${SCRATCH}/.keep`]: '', '/w/slate/app/page.tsx': MOD_TEXT } })
  const python = (file: string) => ({
    tool: 'Bash',
    command: `python3 - <<'EOF'\np = '${file}'\nt = open(p).read()\nopen(p, 'w').write(t.replace('x', 'y'))\nEOF`,
  })
  const sed = (file: string) => ({ tool: 'Bash', command: `sed -i '' 's/x/y/' ${file}` })
  // A .ts line builder: a logic change by sed and a comment by a python heredoc stand.
  const logic = LINES_TEXT.replace('2 * 60_000', '3 * 60_000')
  w.ctl.shell = { [LINES]: logic }
  expect(refusalOf(await call($, sed('payload/mods/demo/hooks/card.ts')))).toBe('')
  expect(w.files[LINES]).toBe(logic)
  const noted = `// Dan's picker answer: the card's colour, frame and words stay as they are.\n${logic}`
  w.ctl.shell = { [LINES]: noted }
  expect(refusalOf(await call($, python('payload/mods/demo/hooks/card.ts')))).toBe('')
  expect(w.files[LINES]).toBe(noted)
  // A change to what it draws is put back, its text kept, and waits on Dan.
  const divided = noted.replace('  card.steps.forEach((s, i) => {\n', '  card.steps.forEach((s, i) => {\n    if (i > 0) lines.push({ divider: true })\n')
  w.ctl.shell = { [LINES]: divided }
  const why = refusalOf(await call($, sed('payload/mods/demo/hooks/card.ts')))
  expect(why).toContain('was undone')
  BOTH_WAYS(why)
  expect(w.files[LINES]).toBe(noted)
  expect(w.files[KEPT(idIn(why) as string, 'card.ts')]).toBe(divided)
  // A .tsx hook file, by the rule its Edit is judged by: a logic line stands, a frame is undone.
  const DRAWS = `${DEMO}/register.tsx`
  const tested = DRAWS_TEXT.replace('DROPPED_AFTER_MS < 0', 'DROPPED_AFTER_MS <= 0')
  w.ctl.shell = { [DRAWS]: tested }
  expect(refusalOf(await call($, sed('payload/mods/demo/hooks/register.tsx')))).toBe('')
  expect(w.files[DRAWS]).toBe(tested)
  w.ctl.shell = { [DRAWS]: tested.replace("slot: 'steps',", "slot: 'steps', frame: { kind: 'box' },") }
  expect(refusalOf(await call($, sed('payload/mods/demo/hooks/register.tsx')))).toContain('was undone')
  expect(w.files[DRAWS]).toBe(tested)
  expect(w.ran.length).toBe(5)
  // An app's screen file is not read so: a shell write there is held before it runs, promising nothing.
  w.ctl.shell = {}
  const page = refusalOf(await call($, sed('app/page.tsx')))
  expect(page).toContain(SKIP_QUESTION)
  expect(page).not.toContain('Edit tool')
  expect(w.ran.length).toBe(5)
})

test('#1275: a mod whose hook files cannot be listed or read is asked about rather than passed', withKit, async ($, on) => {
  const w = world($, on, { files: { ...DEMO_FILES } })
  w.ctl.listFails = true
  expect(refusalOf(await call($, LOGIC))).toContain(SKIP_QUESTION)
  w.ctl.listFails = false
  w.files[`${DEMO}/keys.ts`] = 'UNREADABLE'
  expect(refusalOf(await call($, LOGIC))).toContain(SKIP_QUESTION)
  w.files[`${DEMO}/keys.ts`] = KEYS_TEXT
  expect(refusalOf(await call($, LOGIC))).toBe('')
  expect(w.ran.length).toBe(1)
})

test('#1275: undoing a logic edit to a line builder file with git restore passes; putting back a look change is asked', withKit, async ($, on) => {
  const rel = 'payload/mods/demo/hooks/card.ts'
  const logic = LINES_TEXT.replace('2 * 60_000', '3 * 60_000')
  const look = LINES_TEXT.replace("const AMBER = 'warning'", "const AMBER = 'error'")
  const w = world($, on, { files: { ...DEMO_FILES, [LINES]: logic }, blobs: { [`/w/slate :${rel}`]: LINES_TEXT, [`/w/slate main:${rel}`]: look } })
  expect(refusalOf(await call($, { tool: 'Bash', command: `git restore ${rel}` }))).toBe('')
  const why = refusalOf(await call($, { tool: 'Bash', command: `git restore --source=main ${rel}` }))
  expect(why).toContain(SKIP_QUESTION)
  // One git cannot read is judged whole, and the refusal says why.
  expect(refusalOf(await call($, { tool: 'Bash', command: `git restore --source=gone ${rel}` }))).toContain('could not read what git puts back')
  expect(w.ran.length).toBe(1)
})

// #1756: on 2026-10-26 the #1747 builder gave a loop in the guard's own register.ts braces and a
// `continue` in one Edit, to close the brace in the next, and the guard held the first: the text it
// left had a brace open, which the reader cannot follow, and a file it cannot follow was held whole.
// Such a text is no TypeScript at all (rules.ts bracketsOpen), so the Edit leaving it passes, and the
// Edit closing it is judged against the file as it was before the first, so a look change made across
// the two is still asked about. The demo mod's gate.ts draws nothing; its card.ts builds what it draws.
const GATE = `${DEMO}/gate.ts`
const GATE_TEXT = "export const gate = (xs: string[]) => {\n  for (const x of xs)\n    if (x) return x\n  return ''\n}\n"
const OPEN_LOOP = { tool: 'Edit', file_path: GATE, old_string: '  for (const x of xs)\n', new_string: '  for (const x of xs) {\n    if (!x) continue\n' }
const CLOSE_LOOP = { tool: 'Edit', file_path: GATE, old_string: '    if (x) return x\n', new_string: '    if (x) return x\n  }\n' }
const edited = (text: string, e: { old_string: string; new_string: string }) => {
  if (text.split(e.old_string).length !== 2) throw new Error(`the text holds ${e.old_string} other than once`)
  return text.replace(e.old_string, e.new_string)
}

test('#1756: a logic change made across two Edits, the first leaving a brace open, passes both', withKit, async ($, on) => {
  const w = world($, on, { files: { ...DEMO_FILES, [GATE]: GATE_TEXT } })
  expect(refusalOf(await call($, OPEN_LOOP))).toBe('')
  w.files[GATE] = edited(GATE_TEXT, OPEN_LOOP)
  expect(refusalOf(await call($, CLOSE_LOOP))).toBe('')
  w.files[GATE] = edited(w.files[GATE] as string, CLOSE_LOOP)
  expect(w.ran.map(r => r.input.file_path)).toEqual([GATE, GATE])
})

test('#1756 controls: a look change made across two Edits is asked about at the second, and a brace open with no earlier text is held', withKit, async ($, on) => {
  const w = world($, on, { files: { ...DEMO_FILES } })
  // The first leaves a brace open and changes a run's look; the second closes it.
  const open = { tool: 'Edit', file_path: LINES, old_string: "    lines.push([{ text: `${i + 1}. ${s.title}`, bold: true }])\n", new_string: "    if (s.title) {\n    lines.push([{ text: `${i + 1}. ${s.title}`, bold: false }])\n" }
  expect(refusalOf(await call($, open))).toBe('')
  w.files[LINES] = edited(LINES_TEXT, open)
  const close = { tool: 'Edit', file_path: LINES, old_string: '  })\n  return lines', new_string: '  }\n  })\n  return lines' }
  expect(refusalOf(await call($, close))).toContain(SKIP_QUESTION)
  // A file left with a brace open by something else, with no earlier text of it, is held as before.
  const left = `${DEMO}/left.ts`
  w.files[left] = edited(GATE_TEXT, OPEN_LOOP)
  expect(refusalOf(await call($, { ...CLOSE_LOOP, file_path: left }))).toContain(SKIP_QUESTION)
  // A text the reader cannot follow for another reason (an unclosed string) is held as before.
  expect(refusalOf(await call($, { tool: 'Edit', file_path: `${DEMO}/keys.ts`, old_string: '`steps:${repo}`', new_string: "'steps:" }))).toContain(SKIP_QUESTION)
  expect(w.ran.map(r => r.input.file_path)).toEqual([LINES])
})

// #1296: what a shell write leaves cannot be read before it runs, so one to a mod's .ts hook file that
// draws nothing yet runs, and the file is read again after it (Dan, 2026-10-17: judge after, and
// undo). One the command made draw, on an issue Dan has not answered for, is put back as it was, with
// what the command wrote kept in the session's scratchpad first, and waits on Dan as a refused edit does.
const SCRATCH = '/tmp/claude-501/-w-slate/s1/scratchpad'
const KEPT = (id: string, name: string) => `${SCRATCH}/design-round-guard/${id}-${name}`
const KEYS = `${DEMO}/keys.ts`
const ROW = "export const row = (t: string) => [{ text: t, color: 'warning' }]\n"
const DRAWN_KEYS = KEYS_TEXT + ROW
const SED = { tool: 'Bash', command: "sed -i '' 's/x/y/' payload/mods/demo/hooks/keys.ts" }
const WITH_SCRATCH = { ...DEMO_FILES, [`${SCRATCH}/.keep`]: '' }

test('#1296: a shell write making a .ts file that drew nothing draw is undone and held, its text kept; once Dan answers, the same command stands', withKit, async ($, on) => {
  const w = world($, on, { files: { ...WITH_SCRATCH } })
  w.ctl.shell = { [KEYS]: DRAWN_KEYS }
  const why = refusalOf(await call($, SED))
  expect(why).toContain('was undone')
  BOTH_WAYS(why)
  expect(why).toContain('payload/mods/demo/hooks/keys.ts')
  const id = idIn(why) as string
  expect(w.files[KEYS]).toBe(KEYS_TEXT)
  expect(w.files[KEPT(id, 'keys.ts')]).toBe(DRAWN_KEYS)
  expect(why).toContain(KEPT(id, 'keys.ts'))
  expect(w.cards.length).toBe(1)
  // Dan answers Skip them, and the same command, sent again, stands.
  expect(refusalOf(await askSkip($, w, why, SKIP_YES))).toBe('')
  expect(refusalOf(await call($, SED))).toBe('')
  expect(w.files[KEYS]).toBe(DRAWN_KEYS)
})

// #3190: the call such a hold is kept under is its tool and its own arguments, read with mod-kit's
// toolArgs, so Dan's Not a look change finds the same command sent again under a new call id.
test('#3190: a shell write held for making a .ts file draw stands once Dan answers Not a look change, sent again under a new call id', withKit, async ($, on) => {
  const w = world($, on, { files: { ...WITH_SCRATCH } })
  w.ctl.shell = { [KEYS]: DRAWN_KEYS }
  const why = refusalOf(await call($, { ...SED, consent: 'granted' }))
  expect(why).toContain('was undone')
  expect(contextOf(await askSkip($, w, why, NOT_LOOK))).toContain('again now, unchanged')
  expect(refusalOf(await call($, SED))).toBe('')
  expect(w.files[KEYS]).toBe(DRAWN_KEYS)
})

test('#1296 (lessons review): a command writing one file twice is undone once, and what it printed is never repeated in the refusal', withKit, async ($, on) => {
  const w = world($, on, { files: { ...WITH_SCRATCH } })
  w.ctl.shell = { [KEYS]: DRAWN_KEYS }
  const why = refusalOf(await call($, { tool: 'Bash', command: "sed -i '' 's/x/y/' payload/mods/demo/hooks/keys.ts && truncate -s 0 payload/mods/demo/hooks/keys.ts" }))
  expect(why).toContain('was undone')
  expect(why).not.toContain('NOT undone')
  expect(w.files[KEYS]).toBe(KEYS_TEXT)
  // The command's own output could hold a secret, and only its result passes the secret guard's scrub.
  expect(why).not.toContain('written')
})

test('#1296: a shell write leaving a .ts file drawing nothing stands untouched, and a new file it makes draw is taken away, its text kept', withKit, async ($, on) => {
  const w = world($, on, { files: { ...WITH_SCRATCH } })
  w.ctl.shell = { [KEYS]: KEYS_TEXT.replace('steps:', 's:') }
  expect(refusalOf(await call($, SED))).toBe('')
  expect(w.files[KEYS]).toBe(KEYS_TEXT.replace('steps:', 's:'))
  expect(w.writes).toEqual([])
  const row = `${DEMO}/row.ts`
  w.ctl.shell = { [row]: ROW }
  const why = refusalOf(await call($, { tool: 'Bash', command: "cat > payload/mods/demo/hooks/row.ts <<'EOF'\nx\nEOF" }))
  expect(why).toContain('was undone')
  expect(w.removed).toEqual([row])
  expect(w.files[row]).toBeUndefined()
  expect(w.files[KEPT(idIn(why) as string, 'row.ts')]).toBe(ROW)
})

test('#1296: when its text cannot be kept, the change is left in place and said so, never called undone', withKit, async ($, on) => {
  // The copy cannot be written.
  const w = world($, on, { files: { ...WITH_SCRATCH } })
  w.ctl.shell = { [KEYS]: DRAWN_KEYS }
  w.ctl.writeFails = p => p.startsWith(SCRATCH)
  const why = refusalOf(await call($, SED))
  expect(why).toContain('NOT undone')
  expect(why).not.toContain('was undone')
  expect(why).toContain('could not keep a copy')
  BOTH_WAYS(why)
  expect(w.files[KEYS]).toBe(DRAWN_KEYS)
  expect(w.cards.length).toBe(1)
  // No scratchpad to keep it in.
  delete w.files[`${SCRATCH}/.keep`]
  w.ctl.writeFails = undefined
  w.files[KEYS] = KEYS_TEXT
  const none = refusalOf(await call($, SED))
  expect(none).toContain('NOT undone')
  expect(none).toContain('could not keep a copy')
  expect(w.files[KEYS]).toBe(DRAWN_KEYS)
})

test('#1296: a file changed again after the command wrote it is not put back, and the reason is said', withKit, async ($, on) => {
  const w = world($, on, { files: { ...WITH_SCRATCH } })
  w.ctl.shell = { [KEYS]: DRAWN_KEYS }
  const other = 'export const other = 1\n'
  w.ctl.afterWrite = p => {
    if (p.startsWith(SCRATCH)) w.files[KEYS] = other
  }
  const why = refusalOf(await call($, SED))
  expect(why).toContain('NOT undone')
  expect(why).not.toContain('was undone')
  expect(why).toContain('changed again')
  expect(w.files[KEYS]).toBe(other)
  expect(w.files[KEPT(idIn(why) as string, 'keys.ts')]).toBe(DRAWN_KEYS)
  expect(w.cards.length).toBe(1)
})

test('#1296: a put back that fails, a file that cannot be taken away, and one unreadable after the command are said loudly, never called undone', withKit, async ($, on) => {
  const w = world($, on, { files: { ...WITH_SCRATCH } })
  w.ctl.shell = { [KEYS]: DRAWN_KEYS }
  w.ctl.writeFails = p => p === KEYS
  const why = refusalOf(await call($, SED))
  expect(why).toContain('NOT undone')
  expect(why).not.toContain('was undone')
  // A failing hook is skipped by the engine, so the reason given is that nothing could write it.
  expect(why).toContain('putting the earlier text back failed (no implementation for fs.write)')
  expect(w.files[KEYS]).toBe(DRAWN_KEYS)
  // A new file rm cannot take away.
  w.ctl.writeFails = undefined
  w.ctl.rmFails = true
  w.ctl.shell = { [`${DEMO}/row.ts`]: ROW }
  const kept = refusalOf(await call($, { tool: 'Bash', command: "cat > payload/mods/demo/hooks/row.ts <<'EOF'\nx\nEOF" }))
  expect(kept).toContain('NOT undone')
  expect(kept).toContain('Operation not permitted')
  expect(w.files[`${DEMO}/row.ts`]).toBe(ROW)
  // A file that cannot be read once the command ran.
  w.ctl.rmFails = false
  w.files[KEYS] = KEYS_TEXT
  w.ctl.shell = { [KEYS]: DRAWN_KEYS }
  w.ctl.readFailsAfterRun = KEYS
  const unread = refusalOf(await call($, SED))
  expect(unread).toContain('could not read')
  expect(unread).not.toContain('was undone')
  BOTH_WAYS(unread)
  expect(w.cards.length).toBe(3)
})

test('#1296 (lessons review): with one checkout whose issue cannot be told beside one Dan has not answered for, the refusal says why', withKit, async ($, on) => {
  const other = '/w/other/payload/mods/demo/hooks/keys.ts'
  const w = world($, on, { files: { ...WITH_SCRATCH, [other]: KEYS_TEXT, '/w/other/payload/mods/demo/.claude-plugin/plugin.json': '{ "name": "demo" }' } })
  w.branches['/w/other'] = 'UNREADABLE'
  w.ctl.shell = { [KEYS]: DRAWN_KEYS, [other]: DRAWN_KEYS }
  const why = refusalOf(await call($, { tool: 'Bash', command: `sed -i '' 's/x/y/' ${KEYS} ${other}` }))
  expect(why).toContain('could not tell which issue or branch')
  expect(w.files[KEYS]).toBe(KEYS_TEXT)
  expect(w.files[other]).toBe(KEYS_TEXT)
  // A record of Dan's answers that cannot be read is said as such, and the change is still put back.
  w.branches['/w/other'] = '55-other'
  w.ctl.storeGetFails = true
  const unread = refusalOf(await call($, SED))
  expect(unread).toContain("record of Dan's answers could not be read")
  expect(unread).toContain('was undone')
  expect(w.files[KEYS]).toBe(KEYS_TEXT)
})

test('#1296 (lessons review): a shell write beside a look file whose issue Dan has answered is still read again once it ran', withKit, async ($, on) => {
  const css = '/w/other/app/globals.css'
  const w = world($, on, { files: { ...WITH_SCRATCH, [css]: 'a{}' } })
  // Dan skips design rounds for the other project's issue.
  const first = refusalOf(await call($, { tool: 'Edit', file_path: css, old_string: 'a{}', new_string: 'a{color:red}' }))
  expect(refusalOf(await askSkip($, w, first, SKIP_YES))).toBe('')
  w.ctl.shell = { [KEYS]: DRAWN_KEYS, [css]: 'a{color:red}' }
  const why = refusalOf(await call($, { tool: 'Bash', command: `sed -i '' 's/x/y/' ${KEYS} ${css}` }))
  expect(why).toContain('was undone')
  expect(w.files[KEYS]).toBe(KEYS_TEXT)
})

test('#1296: a check after the command that itself fails says so beside the result, and undoes nothing', withKit, async ($, on) => {
  const w = world($, on, { files: { ...WITH_SCRATCH } })
  w.ctl.shell = { [KEYS]: DRAWN_KEYS }
  w.ctl.branchFails = true
  const r = await call($, SED)
  expect(refusalOf(r)).toBe('')
  expect(contextOf(r)).toContain('could not check afterwards')
  expect(contextOf(r)).toContain('nothing was undone')
  expect(w.files[KEYS]).toBe(DRAWN_KEYS)
})

test("#1296: a subagent's shell write is undone alike, and it is told to stop and report", withKit, async ($, on) => {
  const w = world($, on, { files: { ...WITH_SCRATCH }, agents: ['a1'] })
  w.ctl.shell = { [KEYS]: DRAWN_KEYS }
  const why = refusalOf(await call($, { ...SED, agentId: 'a1' }))
  expect(why).toContain('was undone')
  expect(why).toContain('A subagent never asks Dan')
  expect(w.files[KEYS]).toBe(KEYS_TEXT)
})

// #1158: on 2026-10-13 the guard let a subagent's logic Edit to account room's hook file through,
// then refused the `git checkout HEAD -- <that file>` that tried to undo it, judging the restore as a
// look change by the whole file, and told it not to change the file any other way, so the unwanted
// edit stayed. A restore is judged by the lines it changes, as the edit was.
const MOD_REL = 'payload/mods/demo/hooks/register.tsx'
const MOD_PLUGIN = { '/w/slate/payload/mods/demo/.claude-plugin/plugin.json': '{ "name": "demo" }' }
const LOGIC_EDIT = { tool: 'Edit', file_path: MOD_HOOK, old_string: 'a.trim() === b.trim()', new_string: 'a.trim().toLowerCase() === b.trim().toLowerCase()' }
const EDITED = MOD_TEXT.replace('a.trim() === b.trim()', 'a.trim().toLowerCase() === b.trim().toLowerCase()')

test('#1158: undoing a logic edit to a mod hook file with git checkout or git restore passes, as the edit did', withKit, async ($, on) => {
  const w = world($, on, { files: { [MOD_HOOK]: MOD_TEXT, ...MOD_PLUGIN }, blobs: { [`/w/slate HEAD:${MOD_REL}`]: MOD_TEXT, [`/w/slate :${MOD_REL}`]: MOD_TEXT, [`/w/slate main:${MOD_REL}`]: MOD_TEXT } })
  expect(refusalOf(await call($, LOGIC_EDIT))).toBe('')
  // The stand-in core writes nothing, so the edit is made here.
  w.files[MOD_HOOK] = EDITED
  const undo = [`git checkout HEAD -- ${MOD_REL}`, `git restore ${MOD_REL}`, `git checkout -- ${MOD_HOOK}`, `git -C /w/slate restore --source=main ${MOD_REL}`, `cd payload/mods/demo && git checkout HEAD -- hooks/register.tsx`]
  for (const command of undo) expect({ command, refusal: refusalOf(await call($, { tool: 'Bash', command })) }).toEqual({ command, refusal: '' })
  expect(w.ran.length).toBe(1 + undo.length)
  // Each read what git puts back from the place the command names.
  expect([...new Set(w.gitRuns.filter(r => r.includes('cat-file')))]).toEqual([
    `git -C /w/slate cat-file blob HEAD:${MOD_REL}`,
    `git -C /w/slate cat-file blob :${MOD_REL}`,
    `git -C /w/slate cat-file blob main:${MOD_REL}`,
  ])
  // Two logic edits apart, undone by one restore, pass too: each run of changed lines is judged as
  // the edit that made it was.
  w.files[MOD_HOOK] = EDITED.replace("e.props.text, 'x')", "e.props.text, 'y')")
  expect(refusalOf(await call($, { tool: 'Bash', command: `git checkout HEAD -- ${MOD_REL}` }))).toBe('')
  // A restore that changes nothing changes nothing on screen.
  w.files[MOD_HOOK] = MOD_TEXT
  expect(refusalOf(await call($, { tool: 'Bash', command: `git checkout HEAD -- ${MOD_REL}` }))).toBe('')
})

test('#1158: a restore that changes what a file draws is asked about, as the same edit would be', withKit, async ($, on) => {
  const drawnElsewhere = MOD_TEXT.replace("kind: 'left-rule'", "kind: 'box'")
  const w = world($, on, { files: { [MOD_HOOK]: MOD_TEXT, ...MOD_PLUGIN, [RESULT]: RESULT_TEXT }, blobs: { [`/w/slate HEAD:${MOD_REL}`]: drawnElsewhere } })
  const restore = (path: string) => call($, { tool: 'Bash', command: `git checkout HEAD -- ${path}` })
  const why = refusalOf(await restore(MOD_REL))
  expect(why).toContain(SKIP_QUESTION)
  expect(why).toContain(MOD_REL)
  // A logic change and a drawn one in the same restore: the drawn one holds it.
  w.files[MOD_HOOK] = EDITED
  expect(refusalOf(await restore(MOD_REL))).toContain(SKIP_QUESTION)
  // An app page, by the same rule as its edits (#1010): a data prop put back passes, a class asked.
  const RESULT_REL = 'src/app/my-offers/result/page.tsx'
  w.blobs[`/w/slate HEAD:${RESULT_REL}`] = RESULT_TEXT.replace('xbc={xbc}', "xbc={leadXbc ?? ''}")
  expect(refusalOf(await restore(RESULT_REL))).toBe('')
  w.blobs[`/w/slate HEAD:${RESULT_REL}`] = RESULT_TEXT.replace('className="p-4"', 'className="p-8"')
  expect(refusalOf(await restore(RESULT_REL))).toContain(SKIP_QUESTION)
  // A stylesheet has no lines that draw nothing, so putting one back is asked about whole, as before.
  expect(refusalOf(await restore('app/globals.css'))).toContain(SKIP_QUESTION)
  expect(w.ran.length).toBe(1)
})

test('#1158: a restore git cannot read is held as a look change, and the refusal says why', withKit, async ($, on) => {
  const w = world($, on, { files: { [MOD_HOOK]: EDITED, ...MOD_PLUGIN }, agents: ['agent-a1'] })
  // The ref is missing: git exits 128.
  const missing = refusalOf(await call($, { tool: 'Bash', command: `git checkout gone -- ${MOD_REL}` }))
  expect(missing).toContain(SKIP_QUESTION)
  expect(missing).toContain(`could not read what git puts back in ${MOD_REL}`)
  expect(missing).toContain(`fatal: path 'gone:${MOD_REL}' does not exist`)
  // A subagent is told the same.
  const agent = refusalOf(await call($, { tool: 'Bash', command: `git checkout gone -- ${MOD_REL}`, agentId: 'agent-a1' }))
  expect(agent).toContain('Stop')
  expect(agent).toContain(`could not read what git puts back in ${MOD_REL}`)
  // git that cannot be run, and an answer too long to read whole, say so too.
  w.blobs[`/w/slate HEAD:${MOD_REL}`] = MOD_TEXT
  w.ctl.gitBlob = 'throws'
  expect(refusalOf(await call($, { tool: 'Bash', command: `git checkout HEAD -- ${MOD_REL}` }))).toContain(`git cat-file blob HEAD:${MOD_REL} could not be run`)
  w.ctl.gitBlob = 'truncated'
  expect(refusalOf(await call($, { tool: 'Bash', command: `git checkout HEAD -- ${MOD_REL}` }))).toContain('gave more than could be read whole')
  // A source spelled like an option is never handed to git, which would read it as one (lessons review).
  w.ctl.gitBlob = undefined
  const blobReads = () => w.gitRuns.filter(r => r.includes('cat-file')).length
  const reads = blobReads()
  expect(refusalOf(await call($, { tool: 'Bash', command: `git restore --source=--textconv ${MOD_REL}` }))).toContain('names its source as an option')
  expect(blobReads()).toBe(reads)
  expect(w.ran).toEqual([])
})

// #2704: on 2026-11-10 main was merged into a pull request's branch and the merge left a guard's
// hook files unmerged. `git checkout --conflict=diff3` on them was held: the guard read the index's
// copy with `git cat-file blob :<path>`, which an unmerged file has none of (git exits 128, "is in
// the index, but not at stage 0", measured on a real conflict), so it judged the whole file. An
// unmerged file is read by the sides the index does hold: ':2', this branch's own, is what the file
// was before the merge, and what a checkout or restore of it is judged against. The file as the
// merge left it, on main's side a toast reworded:
const GUARD_REL = 'payload/mods/demo/hooks/guard.ts'
const OURS = GUARD_TEXT.replace('what.length > 3', 'what.length > 5')
const THEIRS_LOGIC = GUARD_TEXT.replace('what.length > 3', 'what.length > 7')
const THEIRS_WORDS = THEIRS_LOGIC.replace('print a secret.', 'print a secret, and told Dan.')
const lineOf = (text: string) => text.split('\n').find(l => l.includes('what.length')) as string
const conflicted = (theirs: string) => OURS.replace(lineOf(OURS), ['<<<<<<< HEAD', lineOf(OURS), '=======', lineOf(theirs), '>>>>>>> main'].join('\n'))
const sides = (theirs: string) => ({ [`/w/slate :1:${GUARD_REL}`]: GUARD_TEXT, [`/w/slate :2:${GUARD_REL}`]: OURS, [`/w/slate :3:${GUARD_REL}`]: theirs })

test("#2704: on a file a merge left unmerged, a checkout that writes the conflict again or takes this branch's side passes, read from this branch's side", withKit, async ($, on) => {
  const w = world($, on, { files: { ...DEMO_FILES, [GUARD_HOOK]: conflicted(THEIRS_WORDS) }, blobs: sides(THEIRS_WORDS) })
  // The conflict written again, which settles nothing; then this branch's side taken whole.
  const commands = [`git checkout --conflict=diff3 -- ${GUARD_REL}`, `git checkout -m -- ${GUARD_REL}`, `git restore --merge ${GUARD_REL}`, `git checkout --ours -- ${GUARD_REL}`, `git restore --ours ${GUARD_REL}`]
  for (const command of commands) expect({ command, refusal: refusalOf(await call($, { tool: 'Bash', command })) }).toEqual({ command, refusal: '' })
  expect(w.ran.length).toBe(commands.length)
  // The index's own copy is asked for first, and this branch's side only once git has none.
  expect([...new Set(w.gitRuns.filter(r => r.includes('cat-file')))]).toEqual([`git -C /w/slate cat-file blob :${GUARD_REL}`, `git -C /w/slate cat-file blob :2:${GUARD_REL}`])
  // An app page alike: its conflict written again, and this branch's side taken, pass.
  const RESULT_REL = 'src/app/my-offers/result/page.tsx'
  const wider = RESULT_TEXT.replace('className="p-4"', 'className="p-8"')
  w.files[RESULT] = `<<<<<<< HEAD\n${RESULT_TEXT}=======\n${wider}>>>>>>> main\n`
  w.blobs[`/w/slate :2:${RESULT_REL}`] = RESULT_TEXT
  w.blobs[`/w/slate :3:${RESULT_REL}`] = wider
  expect(refusalOf(await call($, { tool: 'Bash', command: `git checkout --conflict=diff3 -- ${RESULT_REL}` }))).toBe('')
  expect(refusalOf(await call($, { tool: 'Bash', command: `git checkout --ours -- ${RESULT_REL}` }))).toBe('')
})

test("#2704, #2845: taking the side merged in is judged against this branch's side: new words for a message pass recorded, a new look is asked about, and a logic change passes", withKit, async ($, on) => {
  const w = world($, on, { files: { ...DEMO_FILES, [GUARD_HOOK]: conflicted(THEIRS_WORDS) }, blobs: sides(THEIRS_WORDS) })
  const theirs = () => call($, { tool: 'Bash', command: `git checkout --theirs -- ${GUARD_REL}` })
  expect(refusalOf(await theirs())).toBe('')
  // Named against this branch's side, never the conflict as it stands in the file.
  expect(autosOf(w).map(a => a.why.includes('and told Dan'))).toEqual([true])
  // Main's side differing from this branch's only in logic passes, as that edit would, unrecorded.
  w.files[GUARD_HOOK] = conflicted(THEIRS_LOGIC)
  w.blobs[`/w/slate :3:${GUARD_REL}`] = THEIRS_LOGIC
  expect(refusalOf(await theirs())).toBe('')
  expect(autosOf(w).length).toBe(1)
  // An app page whose side on main changes a class is asked about; one changing a data prop passes.
  const RESULT_REL = 'src/app/my-offers/result/page.tsx'
  const wider = RESULT_TEXT.replace('className="p-4"', 'className="p-8"')
  w.files[RESULT] = `<<<<<<< HEAD\n${RESULT_TEXT}=======\n${wider}>>>>>>> main\n`
  w.blobs[`/w/slate :2:${RESULT_REL}`] = RESULT_TEXT
  w.blobs[`/w/slate :3:${RESULT_REL}`] = wider
  expect(refusalOf(await call($, { tool: 'Bash', command: `git checkout --theirs -- ${RESULT_REL}` }))).toContain(SKIP_QUESTION)
  w.blobs[`/w/slate :3:${RESULT_REL}`] = RESULT_TEXT.replace('xbc={xbc}', "xbc={leadXbc ?? ''}")
  expect(refusalOf(await call($, { tool: 'Bash', command: `git checkout --theirs -- ${RESULT_REL}` }))).toBe('')
  expect(w.ran.length).toBe(3)
})

test("#2704: an unmerged file whose side on this branch cannot be read is held whole as before, the refusal naming each read and what git said of it", withKit, async ($, on) => {
  // Deleted on this branch and changed on main: the index holds stages 1 and 3 alone.
  const w = world($, on, { files: { ...DEMO_FILES, [GUARD_HOOK]: THEIRS_WORDS }, blobs: { [`/w/slate :1:${GUARD_REL}`]: GUARD_TEXT, [`/w/slate :3:${GUARD_REL}`]: THEIRS_WORDS } })
  const again = () => call($, { tool: 'Bash', command: `git checkout --conflict=diff3 -- ${GUARD_REL}` })
  const why = refusalOf(await again())
  expect(why).toContain(SKIP_QUESTION)
  expect(why).toContain(`could not read what git puts back in ${GUARD_REL}`)
  expect(why).toContain(`git cat-file blob :${GUARD_REL} exited 128: fatal: path '${GUARD_REL}' is in the index, but not at stage 0`)
  expect(why).toContain(`git cat-file blob :2:${GUARD_REL} exited 128: fatal: path '${GUARD_REL}' is in the index, but not at stage 2`)
  // A file the index holds at no stage at all says so of both reads.
  delete w.blobs[`/w/slate :1:${GUARD_REL}`]
  delete w.blobs[`/w/slate :3:${GUARD_REL}`]
  const absent = refusalOf(await call($, { tool: 'Bash', command: `git checkout -- ${GUARD_REL}` }))
  expect(absent).toContain(SKIP_QUESTION)
  expect(absent).toContain(`git cat-file blob :${GUARD_REL} exited 128: fatal: path ':${GUARD_REL}' does not exist`)
  expect(absent).toContain(`git cat-file blob :2:${GUARD_REL} exited 128: fatal: path ':2:${GUARD_REL}' does not exist`)
  // This branch's side there, but too long to read whole, or git not run at all: held, saying which.
  Object.assign(w.blobs, sides(THEIRS_WORDS))
  w.files[GUARD_HOOK] = conflicted(THEIRS_WORDS)
  w.ctl.gitBlob = 'truncated'
  expect(refusalOf(await again())).toContain(`git cat-file blob :2:${GUARD_REL} gave more than could be read whole`)
  expect(refusalOf(await call($, { tool: 'Bash', command: `git checkout --theirs -- ${GUARD_REL}` }))).toContain(`git cat-file blob :3:${GUARD_REL} gave more than could be read whole`)
  w.ctl.gitBlob = 'throws'
  expect(refusalOf(await again())).toContain(`git cat-file blob :2:${GUARD_REL} could not be run`)
  // --ours on a file no merge left unmerged has no such side, and is held as it was.
  w.ctl.gitBlob = undefined
  w.files[GUARD_HOOK] = THEIRS_WORDS
  for (const key of Object.keys(sides(''))) delete w.blobs[key]
  w.blobs[`/w/slate :${GUARD_REL}`] = OURS
  expect(refusalOf(await call($, { tool: 'Bash', command: `git checkout --ours -- ${GUARD_REL}` }))).toContain(`git cat-file blob :2:${GUARD_REL} exited 128: fatal: path '${GUARD_REL}' is in the index, but not at stage 2`)
  expect(w.ran).toEqual([])
})

// Lessons review of #1158: git's source is read before the call runs, so anything else on the line
// may change what it names first (a branch switch, a staged copy, a script that runs git). Since
// #2830 a command beside it that only reads (`| cat`) no longer makes it whole; these still do.
test('#1158: a restore beside a command that may change its source is judged whole, saying why; one alone after a cd is measured', withKit, async ($, on) => {
  const w = world($, on, { files: { [MOD_HOOK]: EDITED, ...MOD_PLUGIN }, blobs: { [`/w/slate HEAD:${MOD_REL}`]: MOD_TEXT, [`/w/slate :${MOD_REL}`]: MOD_TEXT } })
  // Since #3279 the switch itself is read first: here to a branch git knows, differing in no file.
  knows(w, 'other', C1)
  w.gitSays[`/w/slate ${DIFF} HEAD ${C1}`] = ''
  const chained = [`git switch other && git checkout HEAD -- ${MOD_REL}`, `git add ${MOD_REL} && git restore ${MOD_REL}`, `./sync.sh; git checkout HEAD -- ${MOD_REL}`, `git fetch | git checkout HEAD -- ${MOD_REL}`]
  // So does git told to read another index, repository or setting, by the environment or its own
  // options before the subcommand (lessons review). Since #3337 git is first asked where such a
  // command's files land: here in this checkout, as the words say.
  w.gitSays['/w/slate --git-dir=/other rev-parse --show-toplevel'] = '/w/slate\n'
  w.gitSays['/w/slate --work-tree=/w/slate rev-parse --show-toplevel'] = '/w/slate\n'
  const elsewhere = [`GIT_INDEX_FILE=/tmp/idx git restore ${MOD_REL}`, `GIT_DIR=/other git checkout HEAD -- ${MOD_REL}`, `env GIT_DIR=/other git checkout HEAD -- ${MOD_REL}`, `git -c core.autocrlf=true checkout HEAD -- ${MOD_REL}`, `git --git-dir=/other checkout HEAD -- ${MOD_REL}`, `git --work-tree=/w/slate checkout HEAD -- ${MOD_REL}`]
  for (const [commands, said] of [[chained, 'the git checkout or restore and may change what it puts back'], [elsewhere, 'the command sets how git reads its repository']] as const)
    for (const command of commands) {
      const why = refusalOf(await call($, { tool: 'Bash', command }))
      expect({ command, held: why.includes(SKIP_QUESTION), said: why.includes(said) }).toEqual({ command, held: true, said: true })
    }
  expect(w.ran).toEqual([])
  expect(refusalOf(await call($, { tool: 'Bash', command: `cd /w/slate && git checkout HEAD -- ${MOD_REL}` }))).toBe('')
})

// #2777: on 2026-11-11 a builder's `git checkout origin/main -- payload/mods/goal-box && git status
// --short` was judged whole, and a design round question went to Dan, though it put back four files
// changing no wording. Nothing that runs after a restore can change what it puts back, so a restore
// that runs first on its line, the only one there and in no pipe or background, is read by the lines
// it changes, as one alone is: what git holds at the source it names, against the file on disk.
test('#2777: a restore run first on its line is judged by the lines it changes: logic and changed wording put back pass', withKit, async ($, on) => {
  const changedLogic = GUARD_TEXT.replace('what.length > 3', 'what.length > 5')
  const w = world($, on, { files: { ...DEMO_FILES, [GUARD_HOOK]: changedLogic }, blobs: { [`/w/slate HEAD:${GUARD_REL}`]: GUARD_TEXT, [`/w/slate origin/main:${GUARD_REL}`]: GUARD_TEXT } })
  // Since #3279 the merge after a restore is read too: here of a commit that brings in no file.
  knows(w, 'origin/main', C1)
  w.gitSays[`/w/slate ${DIFF} HEAD...${C1}`] = ''
  const first = [
    `git checkout HEAD -- ${GUARD_REL} && git status --short`,
    `git checkout origin/main -- ${GUARD_REL} && git merge origin/main`,
    `git restore --source=HEAD ${GUARD_REL}; git status`,
    `cd /w/slate && git checkout HEAD -- ${GUARD_REL} && git diff --stat`,
  ]
  for (const command of first) expect({ command, refusal: refusalOf(await call($, { tool: 'Bash', command })) }).toEqual({ command, refusal: '' })
  expect(w.ran.length).toBe(first.length)
  // The source read as git names it, from where the command puts it back.
  expect([...new Set(w.gitRuns.filter(r => r.includes('cat-file')))]).toEqual([`git -C /w/slate cat-file blob HEAD:${GUARD_REL}`, `git -C /w/slate cat-file blob origin/main:${GUARD_REL}`])
  // The same restores bringing back changed words for a message Dan reads pass too since #2845, each
  // read by its lines and recorded naming the words.
  const worded = GUARD_TEXT.replace('print a secret.', 'print a secret, and told Dan.')
  w.blobs[`/w/slate HEAD:${GUARD_REL}`] = worded
  w.blobs[`/w/slate origin/main:${GUARD_REL}`] = worded
  for (const command of first) expect({ command, refusal: refusalOf(await call($, { tool: 'Bash', command })) }).toEqual({ command, refusal: '' })
  expect(w.ran.length).toBe(2 * first.length)
  expect(autosOf(w).map(a => a.why.includes('and told Dan'))).toEqual(first.map(() => true))
  // Still judged whole: a command that may move what the restore reads from, run before it or beside
  // it in the background (#2830 keeps these).
  w.blobs[`/w/slate HEAD:${GUARD_REL}`] = GUARD_TEXT
  w.blobs[`/w/slate main:${GUARD_REL}`] = GUARD_TEXT
  // Since #3279 each switch is read first: here to a branch git knows, differing in no file.
  knows(w, 'other', C1)
  w.gitSays[`/w/slate ${DIFF} HEAD ${C1}`] = ''
  const whole = [`git switch other && git checkout HEAD -- ${GUARD_REL}`, `git checkout HEAD -- ${GUARD_REL} & git switch other`]
  for (const command of whole) {
    const why = refusalOf(await call($, { tool: 'Bash', command }))
    expect({ command, held: why.includes(SKIP_QUESTION), said: why.includes('`git switch other` runs') }).toEqual({ command, held: true, said: true })
  }
  expect(w.ran.length).toBe(2 * first.length)
  // #3279: the merge after the restore was read each time, and with a look changing file in what it
  // brings in the same line is held for that file.
  expect(w.gitRuns).toContain(`git -C /w/slate ${DIFF} HEAD...${C1}`)
  w.gitSays[`/w/slate ${DIFF} HEAD...${C1}`] = 'M\0app/globals.css\0'
  expect(refusalOf(await call($, { tool: 'Bash', command: first[1] as string }))).toContain('app/globals.css changes how the screen looks')
  expect(w.ran.length).toBe(2 * first.length)
})

// #2830: #2777 measured a restore only where it ran first on its line, so one chained after another
// command, piped, backgrounded or paired with a second restore was still judged whole as a look
// change, even where nothing else on the line can change what it puts back. Each is now read by what
// git holds at the source it names, wherever every other command that runs before or beside it cannot
// move a ref or change the index: a command that reads only, git reading only, or another restore of
// paths from a ref. Anything else, and two restores where one puts back from the index, stays whole.
test('#2830: a restore chained, piped, backgrounded or paired is judged by its lines where nothing beside it can change its source', withKit, async ($, on) => {
  const changedLogic = GUARD_TEXT.replace('what.length > 3', 'what.length > 5')
  const drawn = GUARD_TEXT + "export const row = (t: string) => [{ text: t, color: 'warning' }]\n"
  const w = world($, on, {
    files: { ...DEMO_FILES, [GUARD_HOOK]: changedLogic },
    blobs: {
      [`/w/slate HEAD:${GUARD_REL}`]: GUARD_TEXT,
      [`/w/slate origin/main:${GUARD_REL}`]: GUARD_TEXT,
      [`/w/slate main:${GUARD_REL}`]: GUARD_TEXT,
      [`/w/slate :${GUARD_REL}`]: GUARD_TEXT,
      [`/w/slate origin/main:payload/mods/demo/hooks/card.ts`]: LINES_TEXT,
    },
  })
  const measured = [
    `git status --short && git checkout origin/main -- ${GUARD_REL}`,
    `git diff --stat; git log -1 --oneline && git restore --source=HEAD ${GUARD_REL}`,
    `git checkout HEAD -- ${GUARD_REL} 2>&1 | tail -1`,
    `cat list | git checkout HEAD -- ${GUARD_REL}`,
    `git checkout HEAD -- ${GUARD_REL} & wait`,
    `git checkout HEAD -- ${GUARD_REL} && git checkout main -- ${GUARD_REL}`,
    `git checkout origin/main -- payload/mods/demo/hooks/card.ts && git checkout origin/main -- ${GUARD_REL}`,
  ]
  for (const command of measured) expect({ command, refusal: refusalOf(await call($, { tool: 'Bash', command })) }).toEqual({ command, refusal: '' })
  expect(w.ran.length).toBe(measured.length)
  // Measured, a restore bringing back what the mod draws is still held, for that.
  w.blobs[`/w/slate HEAD:${GUARD_REL}`] = drawn
  const look = refusalOf(await call($, { tool: 'Bash', command: `git status && git checkout HEAD -- ${GUARD_REL}` }))
  expect(look).toContain(SKIP_QUESTION)
  expect(look).not.toContain('runs before')
  w.blobs[`/w/slate HEAD:${GUARD_REL}`] = GUARD_TEXT
  // Whole, naming what may change the source: a command that moves a ref or the index, anything the
  // guard cannot tell does neither, a write inside .git, and two restores where one reads the index.
  const whole: [string, string][] = [
    [`git add ${GUARD_REL} && git restore ${GUARD_REL}`, `\`git add ${GUARD_REL}\` runs before`],
    [`python3 tools/x.py && git checkout HEAD -- ${GUARD_REL}`, '`python3 tools/x.py` runs before'],
    [`git checkout main && git checkout HEAD -- ${GUARD_REL}`, '`git checkout main` runs before'],
    [`git fetch | git checkout origin/main -- ${GUARD_REL}`, '`git fetch` runs beside'],
    [`echo x > .git/HEAD && git checkout HEAD -- ${GUARD_REL}`, 'inside .git'],
    [`git restore --staged ${GUARD_REL} && git restore ${GUARD_REL}`, 'from the index'],
  ]
  for (const [command, said] of whole) {
    const why = refusalOf(await call($, { tool: 'Bash', command }))
    expect({ command, held: why.includes(SKIP_QUESTION), said: why.includes(said) }).toEqual({ command, held: true, said: true })
  }
  expect(w.ran.length).toBe(measured.length)
})

// #3280 (Dan, 2026-11-21, "Allow exact restore (Recommended)"): on 2026-11-19 a builder could not put
// a mod's .tsx hook file back to what main holds to see a new test fail on the unchanged file, and ran
// the test on an archive of main instead. A file put back exactly as the default branch holds it
// changes no look that has not already shipped, so a git checkout or restore of a named file is not
// asked about where the guard itself finds, from git, that the commit the command names is the one
// the checkout's record of its remote's default branch stands at, and that commit holds the file.
// Here each file on disk differs from the default branch's copy in what it draws, so by its lines
// every one of these restores is a look change, and was held.
const BUILT = MOD_TEXT.replace("kind: 'left-rule'", "kind: 'box'")
const PAGE_REL = 'src/app/my-offers/result/page.tsx'
const BUILT_FILES = { [MOD_HOOK]: BUILT, ...MOD_PLUGIN, [RESULT]: RESULT_TEXT.replace('className="p-4"', 'className="p-8"'), '/w/slate/app/globals.css': 'a{color:red}\n' }
// What git holds of each file at every source these tests name: the default branch's copy.
const MAIN_COPIES = (sources: readonly string[]) =>
  Object.fromEntries(sources.flatMap(s => [[`/w/slate ${s}:${MOD_REL}`, MOD_TEXT], [`/w/slate ${s}:${PAGE_REL}`, RESULT_TEXT], [`/w/slate ${s}:app/globals.css`, 'a{}\n']]))
// The default branch as this checkout last fetched it, at TIP, holding each file named.
const mainHolds = (w: ReturnType<typeof world>, rels: readonly string[], tree = '/w/slate') => {
  knows(w, MAIN_REF, TIP, tree)
  for (const rel of rels) w.gitSays[`${tree} ls-tree -z ${TIP} -- ${rel}`] = `100644 blob ${'a'.repeat(40)}\t${rel}\0`
}
// The guard's log lines saying a restore of `file` was not asked about, each naming the commit of the default branch it was read against.
const restored = (w: ReturnType<typeof world>, file: string) => w.logged.filter(l => l.text.includes('byte for byte') && l.text.includes(file) && l.text.includes(`(${MAIN_REF} at ${TIP.slice(0, 12)})`))

test('#3280: a look changing file put back exactly as the default branch holds it runs unasked', withKit, async ($, on) => {
  const w = world($, on, { files: { ...BUILT_FILES }, blobs: MAIN_COPIES(['origin/main', 'main', TIP]), agents: ['agent-a1'] })
  // origin/main, a local main level with it and the commit's own name are all the default branch's tip.
  for (const name of ['origin/main', 'main', TIP]) knows(w, name, TIP)
  mainHolds(w, [MOD_REL, PAGE_REL, 'app/globals.css'])
  const exact = [
    `git checkout origin/main -- ${MOD_REL}`,
    `git checkout origin/main ${MOD_REL}`,
    `git restore --source origin/main -- ${MOD_REL}`,
    `git restore --source=origin/main ${MOD_REL}`,
    `git restore -s origin/main ${MOD_REL}`,
    `git -C /w/slate checkout origin/main -- ${MOD_REL}`,
    'cd payload/mods/demo && git checkout origin/main -- hooks/register.tsx',
    `git checkout ${TIP} -- ${MOD_REL}`,
    `git checkout main -- ${MOD_REL}`,
    // An app's screen file and a stylesheet, which is judged whole however it is put back.
    `git checkout origin/main -- ${PAGE_REL}`,
    'git checkout origin/main -- app/globals.css',
    `git restore --source origin/main -- ${MOD_REL} ${PAGE_REL} app/globals.css`,
    // Beside commands that cannot change what it puts back, and before anything at all.
    `git status --short && git checkout origin/main -- ${MOD_REL}`,
    `git checkout origin/main -- ${MOD_REL} && git status --short; git diff --stat`,
    // A builder's ordinary line: the restore, then the test run piped to its last lines. The pipe
    // joins commands that run once the restore has finished.
    `git checkout origin/main -- ${MOD_REL} && claude plugin test payload/mods/demo 2>&1 | tail -5`,
    `git checkout origin/main -- ${MOD_REL}; git status --short | head -3`,
    // A folder, by each look changing file under it.
    'git checkout origin/main -- payload/mods/demo/hooks',
  ]
  for (const command of exact) expect({ command, refusal: refusalOf(await call($, { tool: 'Bash', command })) }).toEqual({ command, refusal: '' })
  expect(w.ran.length).toBe(exact.length)
  // A subagent's runs the same.
  expect(refusalOf(await call($, { tool: 'Bash', command: exact[0] as string, agentId: 'agent-a1' }))).toBe('')
  // Nothing of Dan's is asked or recorded for it, and each is in the guard's log, naming the file and
  // the commit of the default branch it was read against.
  expect(w.cards).toEqual([])
  expect(Object.keys(w.store).filter(k => k.startsWith('auto:') || k.includes('issue:'))).toEqual([])
  expect(restored(w, MOD_REL).length).toBe(exact.length - 2 + 1)
  expect(restored(w, PAGE_REL).length).toBe(2)
  expect(restored(w, 'app/globals.css').length).toBe(2)
  // git was asked only questions that change nothing, none reaching the network, and never for the
  // file's lines: what the restore changes on screen is not what lets it through.
  const READS = ['rev-parse', 'ls-tree', 'ls-files', 'branch', 'worktree', 'symbolic-ref']
  expect([...new Set(w.gitRuns.map(g => String(g.split(' ')[3])))].filter(sub => !READS.includes(sub))).toEqual([])
  expect(w.gitRuns).toContain(`git -C /w/slate rev-parse --verify --quiet ${MAIN_REF}^{commit}`)
  expect(w.gitRuns).toContain(`git -C /w/slate ls-tree -z ${TIP} -- ${MOD_REL}`)
})

test('#3280: a restore from anywhere but the default branch as last fetched is judged as before', withKit, async ($, on) => {
  const sources = ['origin/main', 'HEAD', 'other', 'v1.0', 'main', C1, '']
  const w = world($, on, { files: { ...BUILT_FILES }, blobs: MAIN_COPIES(sources), agents: ['agent-a1'] })
  knows(w, 'origin/main', TIP)
  mainHolds(w, [MOD_REL, PAGE_REL, 'app/globals.css'])
  const judged = async (command: string, said?: string) => {
    const why = refusalOf(await call($, { tool: 'Bash', command }))
    return { command, held: why.includes(SKIP_QUESTION), said: said === undefined || why.includes(said) }
  }
  const held = async (command: string, said?: string) => expect(await judged(command, said)).toEqual({ command, held: true, said: true })
  // Another commit, whatever names it: HEAD, a branch, a tag, a commit's own name, and a local main
  // that is ahead of what was fetched.
  for (const name of ['HEAD', 'other', 'v1.0', 'main', C1]) knows(w, name, C1)
  for (const command of [`git checkout HEAD -- ${MOD_REL}`, `git checkout other -- ${MOD_REL}`, `git restore --source v1.0 -- ${MOD_REL}`, `git checkout main -- ${MOD_REL}`, `git restore --source=${C1} ${MOD_REL}`, 'git checkout main -- app/globals.css'])
    await held(command)
  // A local branch somebody named origin/main, which git reads before the remote's.
  knows(w, 'origin/main', C1)
  await held(`git checkout origin/main -- ${MOD_REL}`)
  knows(w, 'origin/main', TIP)
  // The index, which is no commit.
  await held(`git checkout -- ${MOD_REL}`)
  await held(`git restore ${MOD_REL}`)
  // A subagent is stopped as before.
  expect(refusalOf(await call($, { tool: 'Bash', command: `git checkout HEAD -- ${MOD_REL}`, agentId: 'agent-a1' }))).toContain('Stop')
  // The same text reached another way is no restore: a Write of the default branch's copy is an edit.
  expect(refusalOf(await call($, { tool: 'Write', file_path: MOD_HOOK, content: MOD_TEXT }))).toContain(SKIP_QUESTION)
  expect(restored(w, MOD_REL)).toEqual([])
  // A restore read by its lines is read as it was: a pipe anywhere on its line still leaves it
  // judged whole, though here the lines it puts back change only logic.
  w.files[MOD_HOOK] = EDITED
  expect(await judged(`git checkout HEAD -- ${MOD_REL} && claude plugin test payload/mods/demo 2>&1 | tail -5`, 'runs beside the git checkout or restore and may change what it puts back')).toMatchObject({ held: true, said: true })
  expect(refusalOf(await call($, { tool: 'Bash', command: `git checkout HEAD -- ${MOD_REL} && git status --short` }))).toBe('')
  // Nor is a move (#3279), which is asked as before for what it brings in, even where the same
  // call also puts a file back from the very commit the move takes the working tree to: that one
  // file is read as put back whole, and the stylesheet the move brings in still holds the call.
  knows(w, TIP, TIP)
  w.gitSays[`/w/slate ${DIFF} -R ${TIP}`] = CSS
  w.files[MOD_HOOK] = MOD_TEXT
  for (const command of ['git reset --hard origin/main', `git checkout ${TIP} -- ${MOD_REL} && git reset --hard origin/main`]) {
    const why = refusalOf(await call($, { tool: 'Bash', command }))
    expect({ command, held: why.includes('app/globals.css changes how the screen looks'), moved: why.includes('names no file') }).toEqual({ command, held: true, moved: true })
  }
  expect(w.ran.length).toBe(1)
  expect(restored(w, MOD_REL).length).toBe(1)
  expect(restored(w, 'app/globals.css')).toEqual([])
})

test('#3280: where the guard cannot tell from git that the file ends up as the default branch holds it, the restore is judged as before', withKit, async ($, on) => {
  const w = world($, on, { files: { ...BUILT_FILES }, blobs: MAIN_COPIES(['origin/main']) })
  knows(w, 'origin/main', TIP)
  mainHolds(w, [MOD_REL, PAGE_REL, 'app/globals.css'])
  const exact = `git checkout origin/main -- ${MOD_REL}`
  const held = async (command: string, said?: string) => {
    const why = refusalOf(await call($, { tool: 'Bash', command }))
    expect({ command, held: why.includes(SKIP_QUESTION), said: said === undefined || why.includes(said) }).toEqual({ command, held: true, said: true })
  }
  const MAIN_ASKED = `/w/slate rev-parse --verify --quiet ${MAIN_REF}^{commit}`
  const NAME_ASKED = '/w/slate rev-parse --verify --quiet origin/main^{commit}'
  const HOLDS_ASKED = `/w/slate ls-tree -z ${TIP} -- ${MOD_REL}`
  const HOLDS = w.gitSays[HOLDS_ASKED] as string
  // The checkout records no default branch for its remote, or never fetched it.
  w.ctl.noDefault = true
  await held(exact)
  w.ctl.noDefault = false
  delete w.gitSays[MAIN_ASKED]
  await held(exact)
  // git fails, cannot be run, or prints more than can be read, for each of the three questions.
  for (const asked of [MAIN_ASKED, NAME_ASKED, HOLDS_ASKED]) {
    const answer = asked === MAIN_ASKED ? `${TIP}\n` : (w.gitSays[asked] as string)
    for (const fails of [{ fails: 'fatal: bad object' }, 'throws', 'truncated'] as const) {
      w.gitSays[asked] = fails
      await held(exact)
    }
    w.gitSays[asked] = answer
  }
  // The default branch does not hold the file (git restore would take it away), holds a folder of
  // that name, or git lists anything but that one file.
  for (const listed of ['', `040000 tree ${'a'.repeat(40)}\t${MOD_REL}\0`, `100644 blob ${'a'.repeat(40)}\t${MOD_REL}.bak\0`, `${HOLDS}100644 blob ${'b'.repeat(40)}\t${MOD_REL}/x.tsx\0`, `160000 commit ${'a'.repeat(40)}\t${MOD_REL}\0`]) {
    w.gitSays[HOLDS_ASKED] = listed
    await held(exact)
  }
  w.gitSays[HOLDS_ASKED] = HOLDS
  // Any option but the one naming the source: patch mode puts back part of a file (measured with git
  // 2.51.1, answers piped in), so the guard reads no option here as leaving the file whole.
  for (const command of [
    `git checkout -p origin/main -- ${MOD_REL}`,
    `git checkout --patch origin/main -- ${MOD_REL}`,
    `printf 'y\\nn\\n' | git checkout -p origin/main -- ${MOD_REL}`,
    `git checkout -f origin/main -- ${MOD_REL}`,
    `git restore -p --source origin/main -- ${MOD_REL}`,
    `git restore --source origin/main --staged --worktree ${MOD_REL}`,
    `git restore -s origin/main -W ${MOD_REL}`,
    `git restore --source origin/main --source origin/main ${MOD_REL}`,
    // One restore so written holds every file the call puts back, a second one's from the same source too.
    `git checkout origin/main -- ${PAGE_REL} && git checkout -p origin/main -- ${MOD_REL}`,
  ])
    await held(command)
  // A command that may change what the name means, or what git writes, before or beside it. The
  // first is the shape the builder ran on 2026-11-19: a copy of the file set aside in the same call.
  w.gitSays['/w/slate --git-dir=/other rev-parse --show-toplevel'] = '/w/slate\n'
  const beside: [string, string][] = [
    [`cp ${MOD_REL} /tmp/aside/register.tsx && git checkout origin/main -- ${MOD_REL}`, `\`cp ${MOD_REL} /tmp/aside/register.tsx\` runs before`],
    [`git fetch origin && git checkout origin/main -- ${MOD_REL}`, '`git fetch origin` runs before'],
    [`./sync.sh; git checkout origin/main -- ${MOD_REL}`, '`./sync.sh` runs before'],
    [`git checkout origin/main -- ${MOD_REL} & git fetch`, '`git fetch` runs beside'],
    [`echo x > .git/refs/remotes/origin/main && git checkout origin/main -- ${MOD_REL}`, 'inside .git'],
    [`git -c core.autocrlf=true checkout origin/main -- ${MOD_REL}`, 'the command sets how git reads its repository'],
    [`GIT_DIR=/other git checkout origin/main -- ${MOD_REL}`, 'the command sets how git reads its repository'],
    [`git checkout origin/main -- ${MOD_REL} && git restore ${PAGE_REL}`, 'from the index'],
    // Piped from the restore, straight, through another command or out of a group, runs beside it.
    [`git checkout origin/main -- ${MOD_REL} | git fetch`, '`git fetch` runs beside'],
    [`git checkout origin/main -- ${MOD_REL} | cat | git fetch`, '`git fetch` runs beside'],
    [`{ git checkout origin/main -- ${MOD_REL}; } | git fetch`, 'the git checkout or restore and may change what it puts back'],
    [`{ git checkout origin/main -- ${MOD_REL}; echo put back; } | git fetch`, 'the git checkout or restore and may change what it puts back'],
    [`(git checkout origin/main -- ${MOD_REL}) | git fetch`, 'the git checkout or restore and may change what it puts back'],
    // A line that puts anything in the background is read as before, whatever runs after the restore.
    [`git checkout origin/main -- ${MOD_REL} && claude plugin test payload/mods/demo & wait`, '`claude plugin test payload/mods/demo` runs beside'],
    // A command the shell runs to fill in a word runs before the command it is a word of.
    [`X=$(git fetch origin) git checkout origin/main -- ${MOD_REL}`, 'git fetch origin'],
    [`echo "$(git update-ref refs/remotes/origin/main HEAD)" && git checkout origin/main -- ${MOD_REL}`, 'git update-ref'],
    [`git checkout origin/main -- ${MOD_REL} > >(git fetch)`, 'git fetch'],
  ]
  for (const [command, said] of beside) await held(command, said)
  // A set of paths the guard cannot list: a pattern, and a folder git cannot list the files of.
  expect(refusalOf(await call($, { tool: 'Bash', command: "git checkout origin/main -- 'payload/mods/demo/hooks/*.tsx'" }))).toContain('its name is a pattern that may name a look changing file')
  w.ctl.lsFilesFails = true
  expect(refusalOf(await call($, { tool: 'Bash', command: 'git checkout origin/main -- payload/mods/demo/hooks' }))).toContain('cannot be listed')
  w.ctl.lsFilesFails = false
  // A folder holding a look changing file the default branch does not hold is held, for that file.
  w.files['/w/slate/payload/mods/demo/hooks/panel.tsx'] = BUILT
  const folder = refusalOf(await call($, { tool: 'Bash', command: 'git checkout origin/main -- payload/mods/demo/hooks' }))
  expect(folder).toContain(SKIP_QUESTION)
  expect(folder).toContain('payload/mods/demo/hooks/panel.tsx')
  expect(folder).not.toContain(`${MOD_REL} `)
  delete w.files['/w/slate/payload/mods/demo/hooks/panel.tsx']
  expect(w.ran).toEqual([])
  // With every answer back as it was, the same restore runs.
  expect(refusalOf(await call($, { tool: 'Bash', command: exact }))).toBe('')
  expect(w.ran.length).toBe(1)
})

// #3401: #3280 read any brace, parenthesis or backtick anywhere in the call's text as grouping, so
// the restore followed by a test piped through a search for "(fail|pass)" stayed held: the
// parentheses there sit in a quoted pattern and group nothing. Such a character is read as text
// where mod-kit's own reading of the line shows it so (rules.ts plainLine), and only there: every
// command after the restore still has to be one that runs once it has finished.
test('#3401: an exact restore, then a test piped through a search that quotes a parenthesis, runs unasked', withKit, async ($, on) => {
  const w = world($, on, { files: { ...BUILT_FILES }, blobs: MAIN_COPIES(['origin/main']) })
  knows(w, 'origin/main', TIP)
  mainHolds(w, [MOD_REL, PAGE_REL, 'app/globals.css'])
  const R = `git checkout origin/main -- ${MOD_REL}`
  const lines = [
    // The issue's own line, in double and in single quotes, and piped on.
    `${R} && claude plugin test payload/mods/demo 2>&1 | grep -E "(fail|pass)"`,
    `${R} && claude plugin test payload/mods/demo 2>&1 | grep -E '(fail|pass)'`,
    `${R} && claude plugin test payload/mods/demo 2>&1 | grep -E "(fail|pass)" | tail -3`,
    // A quoted parenthesis in a word of the test command itself, a quoted brace, an escaped one.
    `${R} && claude plugin test payload/mods/demo -t "renders (dark)" 2>&1 | tail -3`,
    `${R} && claude plugin test payload/mods/demo | grep -E "a{2}"`,
    `${R} && claude plugin test payload/mods/demo | grep fail\\(`,
    `${R}; claude plugin test payload/mods/demo | awk '{print}'`,
  ]
  for (const command of lines) expect({ command, refusal: refusalOf(await call($, { tool: 'Bash', command })) }).toEqual({ command, refusal: '' })
  expect(w.ran.length).toBe(lines.length)
  expect(w.cards).toEqual([])
  expect(restored(w, MOD_REL).length).toBe(lines.length)
})

test('#3401: after an exact restore, a line that groups, substitutes or hands text to a shell is held with the words it had', withKit, async ($, on) => {
  const w = world($, on, { files: { ...BUILT_FILES }, blobs: MAIN_COPIES(['origin/main']) })
  knows(w, 'origin/main', TIP)
  mainHolds(w, [MOD_REL, PAGE_REL, 'app/globals.css'])
  const R = `git checkout origin/main -- ${MOD_REL}`
  const T = 'claude plugin test payload/mods/demo'
  // Each line, and the command its refusal names as running beside the restore.
  const held: [string, string][] = [
    // A subshell, a group, and a pipe out of either.
    [`${R} && (${T} | tail -5)`, '('],
    [`${R} && { ${T}; } | tail -5`, T],
    [`${R} && ${T} | grep "(x)" | (cat)`, T],
    // A command the shell runs to fill in a word, double quoted or not, and a process substitution.
    [`${R} && ${T} | grep "$(cat pattern.txt)"`, T],
    [`${R} && ${T} | grep \`cat pattern.txt\``, T],
    [`${R} && ${T} | grep "\`cat pattern.txt\`"`, T],
    [`${R} && ${T} | diff <(cat a.txt) -`, T],
    // Arithmetic, as a word and as a command.
    [`${R} && ${T} | head -$((1+2))`, T],
    [`${R} && (( x = 1 )); ${T} | tail -5`, '('],
    // A function, and every word a compound command is written with.
    [`t() { ${T}; }; ${R} && t | tail -5`, 't()'],
    [`${R}; if true; then ${T} | grep "(x)"; fi`, T],
    [`${R}; for f in a; do ${T} | grep "(x)"; done`, 'for f in a'],
    [`${R}; while true; do ${T} | grep "(x)"; break; done`, T],
    [`${R}; until false; do ${T} | grep "(x)"; break; done`, T],
    [`${R}; case x in x) ${T} | grep "(x)";; esac`, 'case x in'],
    [`${R}; select f in a; do ${T} | grep "(x)"; break; done`, 'select f in a'],
    [`${R}; coproc ${T} | grep "(x)"`, `coproc ${T}`],
    [`${R}; time ${T} | grep "(x)"`, T],
    // A heredoc whose body holds the characters.
    [`${R} && ${T} | grep -f - <<EOF\n(fail|pass)\nEOF`, T],
    // Text another shell reads: eval, a shell's -c, xargs.
    [`${R} && eval "(${T})" | tail -5`, `eval (${T})`],
    [`${R} && bash -c '(${T}) | tail -5'`, '('],
    [`${R} && bash -c '${T} | grep "(x)"' | tail -5`, T],
    [`${R} && sh -c '${T} | grep "(x)"' | tail -5`, T],
    [`${R} && ls | xargs -I'{}' claude plugin test '{}'`, 'claude plugin test {}'],
    // A parenthesis in an unquoted pattern, and braces that make more words.
    [`${R} && ${T} | grep -f @(a|b)`, T],
    [`${R} && ${T} | grep -f !(x)`, T],
    [`${R} && ${T} | grep -e {fail,pass}`, T],
    // A word holding a $, awk's own program included, and a $'...' string.
    [`${R} && ${T} | grep "$PATTERN (x)"`, T],
    [`${R} && ${T} | awk '{print $1}'`, T],
    [`${R} && ${T} | grep $'(fail|pass)'`, T],
    // A comment holding one.
    [`${R} && ${T} | tail -5 # (the last five)`, T],
    // A line that puts anything in the background, whatever it quotes.
    [`${R} && ${T} | grep "(x)" & wait`, T],
    // Piped from the restore itself.
    [`${R} | ${T} | grep "(x)"`, T],
  ]
  const said: [string, string][] = []
  for (const [command] of held) {
    const why = refusalOf(await call($, { tool: 'Bash', command }))
    said.push([command, !why.includes(SKIP_QUESTION) ? 'not held' : (/`(.*)` runs beside the git checkout or restore and may change what it puts back/s.exec(why)?.[1] ?? 'held, naming no command beside it')])
  }
  expect(said).toEqual(held)
  expect(w.ran).toEqual([])
  // With nothing grouped, the same restore and test run.
  expect(refusalOf(await call($, { tool: 'Bash', command: `${R} && ${T} | tail -5` }))).toBe('')
  expect(w.ran.length).toBe(1)
})

// #3280 (Dan, 2026-11-21, "Keep it held, say how (Recommended)"): a copy of the file set aside before
// an exact restore in the same call stays held, and the refusal says how to get the same result. Only
// where the restore would have gone through but for what runs before it: no other refusal changes.
test('#3280: a restore held only for what runs before it says how to put the file back in its own call', withKit, async ($, on) => {
  const w = world($, on, { files: { ...BUILT_FILES }, blobs: MAIN_COPIES(['origin/main', 'HEAD']) })
  knows(w, 'origin/main', TIP)
  knows(w, 'HEAD', C1)
  mainHolds(w, [MOD_REL, PAGE_REL, 'app/globals.css'])
  const WAY = 'in an earlier call (a copy of the file set aside in a folder outside the repository, such as the scratchpad, included), then run the git checkout or restore by itself or followed by a test run'
  const judged = async (command: string) => {
    const why = refusalOf(await call($, { tool: 'Bash', command }))
    return { command, held: why.includes(SKIP_QUESTION), way: why.includes(WAY), names: why.includes(`To put ${command.includes('globals') ? 'app/globals.css' : MOD_REL} back as the default branch holds it`) }
  }
  // The builder's shapes of 2026-11-19: a copy set aside, then the restore, alone or followed by the
  // test; a stylesheet the same; and any other command before it.
  for (const command of [
    `cp ${MOD_REL} /tmp/aside/register.tsx && git checkout origin/main -- ${MOD_REL}`,
    `cp ${MOD_REL} /tmp/aside/register.tsx && git checkout origin/main -- ${MOD_REL} && claude plugin test payload/mods/demo 2>&1 | tail -5`,
    'cp app/globals.css /tmp/aside/globals.css && git restore --source origin/main app/globals.css',
    `git fetch origin && git checkout origin/main -- ${MOD_REL}`,
  ])
    expect(await judged(command)).toEqual({ command, held: true, way: true, names: true })
  // Held for anything else, it says nothing of the kind: another source, a command beside or after it
  // in a pipe, how git reads its repository, an option, the index.
  for (const command of [
    `cp ${MOD_REL} /tmp/aside/register.tsx && git checkout HEAD -- ${MOD_REL}`,
    `git checkout origin/main -- ${MOD_REL} | git fetch`,
    `git checkout origin/main -- ${MOD_REL} & git fetch`,
    `{ git checkout origin/main -- ${MOD_REL}; } | git fetch`,
    `git -c core.autocrlf=true checkout origin/main -- ${MOD_REL}`,
    `cp ${MOD_REL} /tmp/aside/register.tsx && git checkout -p origin/main -- ${MOD_REL}`,
    `cp ${MOD_REL} /tmp/aside/register.tsx && git checkout -- ${MOD_REL}`,
  ])
    expect(await judged(command)).toEqual({ command, held: true, way: false, names: false })
  // Nor where the restore on its own would not go through either: here the default branch does not
  // hold the file.
  w.gitSays[`/w/slate ls-tree -z ${TIP} -- ${MOD_REL}`] = ''
  const command = `cp ${MOD_REL} /tmp/aside/register.tsx && git checkout origin/main -- ${MOD_REL}`
  expect(await judged(command)).toEqual({ command, held: true, way: false, names: false })
  expect(w.ran).toEqual([])
  expect(restored(w, MOD_REL)).toEqual([])
})

// #3323 with #3280: a program run after an exact restore and handed the same file is a write of its
// own, judged as it is anywhere else. The restore passing unasked lets through only what the restore
// puts back, never what a program the write reader does not know (prettier typed bare) or one it
// reads as a run (npx prettier, the baseline main already held) does to the file afterwards.
test('#3323: a program the write reader does not know, handed a file an exact restore just put back, is still judged', withKit, async ($, on) => {
  const w = world($, on, { files: { ...BUILT_FILES, [`${SCRATCH}/.keep`]: '' }, blobs: MAIN_COPIES(['origin/main']) })
  knows(w, 'origin/main', TIP)
  mainHolds(w, [MOD_REL, PAGE_REL, 'app/globals.css'])
  for (const command of [
    `git checkout origin/main -- ${PAGE_REL} && prettier --write ${PAGE_REL}`,
    `git checkout origin/main -- ${PAGE_REL} && npx prettier --write ${PAGE_REL}`,
    'git restore --source origin/main app/globals.css && prettier --write app/globals.css',
    'git restore --source origin/main app/globals.css && npx prettier --write app/globals.css',
  ])
    expect({ command, held: refusalOf(await call($, { tool: 'Bash', command })).includes(SKIP_QUESTION) }).toEqual({ command, held: true })
  expect(w.ran).toEqual([])
  // The restore alone still runs unasked: only the program's write is judged.
  expect(refusalOf(await call($, { tool: 'Bash', command: `git checkout origin/main -- ${PAGE_REL}` }))).toBe('')
  expect(w.ran.length).toBe(1)
  // A mod's hook file is judged by what the whole call leaves against what it held before: one that
  // ends drawing something new has the change undone, bare or through npx, and one that ends as it
  // began stands.
  const OTHER = MOD_TEXT.replace("kind: 'left-rule'", "kind: 'card'")
  for (const command of [`git checkout origin/main -- ${MOD_REL} && prettier --write ${MOD_REL}`, `git checkout origin/main -- ${MOD_REL} && npx prettier --write ${MOD_REL}`]) {
    w.files[MOD_HOOK] = BUILT
    w.ctl.shell = { [MOD_HOOK]: OTHER }
    expect({ command, undone: refusalOf(await call($, { tool: 'Bash', command })).includes('was undone') }).toEqual({ command, undone: true })
    expect(w.files[MOD_HOOK]).toBe(BUILT)
  }
  w.ctl.shell = {}
})

// #3491: mod-kit's reader took `$'...'` for a plain single quoted string, so `x=$'it\'s'` left a
// quote open to the end of the script and the reader gave no command at all: a program handed a
// screen file on the next line was judged by nothing. Bash, zsh and sh close that string and run the
// next line. And a script the reader cannot read to its end (a quote that never closes) is held,
// where it was read as a script with nothing in it to judge.
test("#3491: a program handed a screen file after a $'...' string holding an escaped quote is judged, and a script that stops in a quote is held", withKit, async ($, on) => {
  const w = world($, on, { cwd: '/w/slate', files: { ...WITH_SCRATCH } })
  const BS = '\\'
  const held = async (command: string) => ({ command, held: refusalOf(await call($, { tool: 'Bash', command })) !== '' })
  // The control: the line typed alone is held, so the lines below are held for it and nothing else.
  expect(await held('prettier --write app/page.tsx')).toEqual({ command: 'prettier --write app/page.tsx', held: true })
  for (const command of [`x=$'it${BS}'s'\nprettier --write app/page.tsx`, `echo $'it${BS}'s'\nprettier --write /w/slate/app/page.tsx`, `x='abc\nprettier --write app/page.tsx`, `x="abc\nprettier --write app/page.tsx`])
    expect(await held(command)).toEqual({ command, held: true })
  // A string the shell closes holds nothing by itself.
  for (const command of [`x=$'it${BS}'s'\necho done`, `x=$'it${BS}'s'; echo "it's" 'done'`]) expect(await held(command)).toEqual({ command, held: false })
  expect(w.ran.length).toBe(2)
})

// #3280: the way back is not loosened. Once main's copy has served its purpose, putting the changed
// file back over it is a write like any other: one that changes what the file draws is judged as it
// was before, whichever way it is put back, and only a change that draws nothing new goes back unasked.
test('#3280: putting the changed file back over the default branch\'s copy is judged as any write of it', withKit, async ($, on) => {
  const w = world($, on, { files: { ...BUILT_FILES, [MOD_HOOK]: MOD_TEXT, [RESULT]: RESULT_TEXT, [`${SCRATCH}/.keep`]: '' }, blobs: { [`/w/slate HEAD:${MOD_REL}`]: BUILT, [`/w/slate HEAD:${PAGE_REL}`]: BUILT_FILES[RESULT] } })
  knows(w, 'origin/main', TIP)
  knows(w, 'HEAD', C1)
  mainHolds(w, [MOD_REL, PAGE_REL])
  // From the branch's own commit, by the lines it changes: held.
  expect(refusalOf(await call($, { tool: 'Bash', command: `git checkout HEAD -- ${MOD_REL}` }))).toContain(SKIP_QUESTION)
  expect(refusalOf(await call($, { tool: 'Bash', command: `git checkout HEAD -- ${PAGE_REL}` }))).toContain(SKIP_QUESTION)
  // Written whole, or edited: held.
  expect(refusalOf(await call($, { tool: 'Write', file_path: MOD_HOOK, content: BUILT }))).toContain(SKIP_QUESTION)
  expect(w.ran).toEqual([])
  // Copied back from where it was set aside: an app's screen file is held before the copy runs, and
  // a mod's hook file is judged by what the copy leaves, and put back as it was.
  expect(refusalOf(await call($, { tool: 'Bash', command: `cp /tmp/aside/page.tsx ${PAGE_REL}` }))).toContain(SKIP_QUESTION)
  w.ctl.shell = { [MOD_HOOK]: BUILT }
  expect(refusalOf(await call($, { tool: 'Bash', command: `cp /tmp/aside/register.tsx ${MOD_REL}` }))).toContain('was undone')
  expect(w.files[MOD_HOOK]).toBe(MOD_TEXT)
  w.ctl.shell = {}
  expect(restored(w, MOD_REL)).toEqual([])
  // A change that draws nothing new goes back unasked, as it always did.
  w.blobs[`/w/slate HEAD:${MOD_REL}`] = EDITED
  expect(refusalOf(await call($, { tool: 'Bash', command: `git checkout HEAD -- ${MOD_REL}` }))).toBe('')
})

test('#1158: a refusal holds the change it refused, never the file, so undoing an earlier edit stays open', withKit, async ($, on) => {
  world($, on, { agents: ['agent-a1'] })
  for (const extra of [{}, { agentId: 'agent-a1' }]) {
    const why = refusalOf(await call($, { ...STYLE, ...extra }))
    expect(why).toContain('Blocked')
    expect(why).not.toContain('Do not change app/globals.css any other way')
    expect(why).toContain('Do not make this change to app/globals.css any other way')
    // A stylesheet is judged whole, so its refusal never claims an undo is judged by its lines
    // (lessons review); a React file's is, and says so.
    expect(why).not.toContain('judged by the lines it changes')
    expect(refusalOf(await call($, { ...PAGE, ...extra }))).toContain('undoing an earlier edit of your own is judged by the lines it changes')
  }
})

// #1151: the two commands a design round in a NurseDex session was refused on, 2026-10-13, word for
// word with the home folder renamed: its own files in the scratchpad, named through a cd to a
// variable, by a python script on standard input, and inside a JSON spec written by heredoc.
const NURSEDEX_ROUND1 = "D=/private/tmp/claude-501/-Users-dan-Non-icloudDocuments-Apps-NurseDex/ac526795-9960-4d45-83e5-9aecae814348/scratchpad/consent/design; cd $D && python3 - <<'EOF'\nd=\"/private/tmp/claude-501/-Users-dan-Non-icloudDocuments-Apps-NurseDex/ac526795-9960-4d45-83e5-9aecae814348/scratchpad/consent/design\"\nc=open(f\"{d}/screen.css\").read()\nc=c.replace(\".nd-slim { left: 0; right: 0; bottom: 0; background: #2d3436; color: #fbf9f7; padding: 8px 24px; font-size: 13px; }\",\n \".nd-slim { left: 0; right: 0; bottom: 0; background: #fbf9f7; border-top: 1px solid rgba(196,217,207,.5); box-shadow: 0 -6px 18px rgba(0,0,0,.08); padding: 8px 24px; font-size: 13px; }\")\nc=c.replace(\".nd-slim a { color: #c4d9cf; }\\n\",\"\")\nc=c.replace(\".nd-slim .nd-btn { height: 28px; padding: 0 10px; font-size: 13px; background: transparent; color: #fbf9f7; border-color: #636e72; }\",\n \".nd-slim .nd-btn { height: 28px; padding: 0 10px; font-size: 13px; }\")\nopen(f\"{d}/screen.css\",\"w\").write(c)\nEOF\ngrep -c \"2d3436; color: #fbf9f7\" screen.css\ncat > builder.js <<'EOF'\nvar COPY = \"We'd like to run analytics and session recording in your browser to see where NurseDex is confusing and fix it. None of it runs unless you accept.\";\n\nfunction el(tag, cls, text) {\n  var n = document.createElement(tag);\n  if (cls) n.className = cls;\n  if (text) n.textContent = text;\n  return n;\n}\n\nfunction bar(shape) {\n  var b = el(\"div\", \"nd-bar nd-\" + shape);\n  var inner = el(\"div\", \"nd-in\");\n  var p = el(\"p\", null, COPY + \" \");\n  p.style.margin = \"0\";\n  var a = el(\"a\", null, \"Privacy policy\");\n  a.href = \"#\";\n  p.append(a);\n  var btns = el(\"div\", \"nd-btns\");\n  btns.append(el(\"button\", \"nd-btn\", \"Decline\"), el(\"button\", \"nd-btn\", \"Accept\"));\n  inner.append(p, btns);\n  b.append(inner);\n  return b;\n}\n\nfunction frame(kind, scale, caption, shape) {\n  var col = el(\"div\", \"nd-col\");\n  var w = kind === \"desktop\" ? 1280 : 390;\n  var h = kind === \"desktop\" ? 800 : 844;\n  var clip = el(\"div\", \"nd-clip\");\n  clip.style.width = Math.round(w * scale) + \"px\";\n  clip.style.height = Math.round(h * scale) + \"px\";\n  var shot = el(\"div\", \"nd-shot nd-\" + kind);\n  shot.style.transform = \"scale(\" + scale + \")\";\n  shot.append(bar(shape));\n  clip.append(shot);\n  col.append(el(\"div\", \"nd-cap\", caption), clip);\n  return col;\n}\n\nfunction buildScreen(variant) {\n  var pair = el(\"div\", \"nd-pair\");\n  pair.append(\n    frame(\"desktop\", 0.66, \"Desktop, home page, 1280 wide, drawn at 66%\", variant.shape),\n    frame(\"phone\", 0.75, \"Phone, Find a Nurse, 390 wide, drawn at 75%\", variant.shape)\n  );\n  return pair;\n}\nEOF\ncat > spec.json <<'EOF'\n{\n  \"title\": \"NurseDex, cookie consent banner\",\n  \"round\": \"What shape should the banner take\",\n  \"asks\": \"It must be impossible to miss, keep the page usable behind it, and give Decline and Accept equal weight.\",\n  \"measurement\": \"Copy, buttons and colours are identical in all three; only the banner's shape changes. Pages are real NurseDex screenshots.\",\n  \"builder\": \"builder.js\",\n  \"styles\": \"screen.css\",\n  \"variants\": [\n    {\"key\": \"1\", \"name\": \"Full width bar\", \"why\": \"Edge to edge along the bottom, like a site notice. Most noticeable; takes the most height on a phone.\", \"measured\": \"About 70px tall on desktop, 180px on a phone.\", \"shape\": \"full\"},\n    {\"key\": \"2\", \"name\": \"Floating card\", \"why\": \"A card in the bottom corner, leaving most of the page visible. Feels lighter, but sits over content in that corner.\", \"measured\": \"420px wide on desktop; full width less margins on a phone.\", \"shape\": \"card\"},\n    {\"key\": \"3\", \"name\": \"Slim strip\", \"why\": \"The full width bar with less padding and smaller buttons, so it takes the least room. Easiest to ignore.\", \"measured\": \"About 44px tall on desktop.\", \"shape\": \"slim\"}\n  ]\n}\nEOF\npython3 ~/.claude/skills/design-rounds/make-switcher.py spec.json round1.html"
const NURSEDEX_ROUND2 = `D=/private/tmp/claude-501/-Users-dan-Non-icloudDocuments-Apps-NurseDex/ac526795-9960-4d45-83e5-9aecae814348/scratchpad/consent/design; cat >> /private/tmp/claude-501/-Users-dan-Non-icloudDocuments-Apps-NurseDex/ac526795-9960-4d45-83e5-9aecae814348/scratchpad/consent/design/screen.css <<'EOF'\n.nd-btn.teal { background: #2a7b6f; border-color: #2a7b6f; color: #fff; }\n.nd-btn.dark { background: #2d3436; border-color: #2d3436; color: #fff; }\nEOF\npython3 - <<'EOF'\nd="/private/tmp/claude-501/-Users-dan-Non-icloudDocuments-Apps-NurseDex/ac526795-9960-4d45-83e5-9aecae814348/scratchpad/consent/design"\nb=open(d+"/builder.js").read()\nb=b.replace('function bar(shape) {','function bar(shape, btn) {')\nb=b.replace('btns.append(el("button", "nd-btn", "Decline"), el("button", "nd-btn", "Accept"));','var bc = "nd-btn" + (btn ? " " + btn : "");\\n  btns.append(el("button", bc, "Decline"), el("button", bc, "Accept"));')\nb=b.replace('function frame(kind, scale, caption, shape) {','function frame(kind, scale, caption, variant) {')\nb=b.replace('shot.append(bar(shape));','shot.append(bar(variant.shape || "full", variant.btn));')\nb=b.replace('variant.shape),\\n','variant),\\n').replace('variant.shape)\\n','variant)\\n')\nopen(d+"/builder.js","w").write(b)\nEOF\ngrep -n "variant\\|btn" $D/builder.js | head; cat > /private/tmp/claude-501/-Users-dan-Non-icloudDocuments-Apps-NurseDex/ac526795-9960-4d45-83e5-9aecae814348/scratchpad/consent/design/spec2.json <<'EOF'\n{\n  "title": "NurseDex, cookie consent banner",\n  "round": "How should Decline and Accept look",\n  "asks": "Both buttons must carry the same weight, so neither answer is nudged; the question is which equal treatment reads best on NurseDex.",\n  "measurement": "Full width bar from round 1 in all three; copy identical; only the two buttons' treatment changes, and they always match each other.",\n  "builder": "builder.js",\n  "styles": "screen.css",\n  "variants": [\n    {"key": "1", "name": "Both outlined", "why": "White buttons with a light border, quiet against the page. The bar's text leads; the buttons do not shout.", "measured": "Same as round 1.", "shape": "full", "btn": ""},\n    {"key": "2", "name": "Both teal", "why": "Both filled in NurseDex's own teal, matching Sign up and Browse nurses. Clearly buttons, clearly NurseDex.", "measured": "White on teal, the site's existing button pairing.", "shape": "full", "btn": "teal"},\n    {"key": "3", "name": "Both dark", "why": "Both filled in the dark grey of Join NurseDex free. Strong and neutral, without reusing the site's call to action colour.", "measured": "White on dark grey.", "shape": "full", "btn": "dark"}\n  ]\n}\nEOF\npython3 ${'/Users'}/dan/.claude/skills/design-rounds/make-switcher.py /private/tmp/claude-501/-Users-dan-Non-icloudDocuments-Apps-NurseDex/ac526795-9960-4d45-83e5-9aecae814348/scratchpad/consent/design/spec2.json /private/tmp/claude-501/-Users-dan-Non-icloudDocuments-Apps-NurseDex/ac526795-9960-4d45-83e5-9aecae814348/scratchpad/consent/design/round2.html`

test("#1151: a design round's own files in the scratchpad pass, however the command names them, with the session in a project", withKit, async ($, on) => {
  const w = world($, on, { cwd: '/w/slate' })
  const SCRATCH = '/private/tmp/claude-501/-Users-dan-Non-icloudDocuments-Apps-NurseDex/ac526795-9960-4d45-83e5-9aecae814348/scratchpad/consent/design'
  // The two commands refused in the NurseDex session, word for word.
  expect(refusalOf(await call($, { tool: 'Bash', command: NURSEDEX_ROUND1 }))).toBe('')
  expect(refusalOf(await call($, { tool: 'Bash', command: NURSEDEX_ROUND2 }))).toBe('')
  // The issue's own shapes: a cd to a variable before the switcher, and a stylesheet named in a spec.
  expect(refusalOf(await call($, { tool: 'Bash', command: `D=${SCRATCH}; cd $D && python3 make-switcher.py spec.json round1.html` }))).toBe('')
  expect(refusalOf(await call($, { tool: 'Bash', command: `D=${SCRATCH}; cat > $D/spec.json <<'EOF'\n{ "builder": "builder.js", "styles": "screen.css" }\nEOF` }))).toBe('')
  // A spec's own name is no look file wherever its folder is, so one written into a folder the
  // reader cannot follow passes too, whatever its data names.
  expect(refusalOf(await call($, { tool: 'Bash', command: `cat > $D/spec.json <<'EOF'\n{ "styles": "screen.css" }\nEOF` }))).toBe('')
  // A program run in the scratchpad that writes a stylesheet by a bare name writes it there.
  expect(refusalOf(await call($, { tool: 'Bash', command: `cd ${SCRATCH} && python3 - <<'EOF'\nf = "screen.css"\nopen(f, "w").write("a{}")\nEOF` }))).toBe('')
  expect(w.ran.length).toBe(6)
})

test('#1151: a look edit in the project is still held, however the command names it', withKit, async ($, on) => {
  const w = world($, on, { cwd: '/w/slate' })
  // A stylesheet handed to a program as an argument, which it writes through sys.argv (lessons review).
  expect(refusalOf(await call($, { tool: 'Bash', command: `cd /w/slate && python3 - app/site.css <<'EOF'\nimport sys\nopen(sys.argv[1], 'w').write('a{}')\nEOF` }))).toContain(SKIP_QUESTION)
  // A program on standard input writing a stylesheet the session's project holds, by a bare name.
  const sh = (command: string) => call($, { tool: 'Bash', command })
  expect(refusalOf(await sh(`cd /w/slate && python3 - <<'EOF'\nf = "app/site.css"\nopen(f, "w").write("a{}")\nEOF`))).toContain(SKIP_QUESTION)
  expect(refusalOf(await sh(`python3 - <<'EOF'\nf = "app/site.css"\nopen(f, "w").write("a{}")\nEOF`))).toContain(SKIP_QUESTION)
  // The same program after a cd the reader cannot follow: where it writes cannot be told, so it is held.
  expect(refusalOf(await sh(`cd $D && python3 - <<'EOF'\nf = "site.css"\nopen(f, "w").write("a{}")\nEOF`))).toContain('could not')
  // A copy or move of a stylesheet into a folder the reader cannot follow lands under the source's own
  // name, a look file wherever that folder is, so it is held (lessons review of #1151).
  for (const command of ['cp app/site.css $D/', 'mv app/site.css "$D"/', 'cp app/site.css $D', 'cp app/site.css "$(dirname x)"/'])
    expect({ command, held: refusalOf(await sh(command)).includes('could not') }).toEqual({ command, held: true })
  // A write whose own name is a variable may be a look file, so its data still counts.
  expect(refusalOf(await sh(`cat > $F <<'EOF'\napp/site.css\nEOF`))).toContain('could not')
  // And a stylesheet written into the project by a heredoc is a look edit, as ever.
  expect(refusalOf(await sh(`cat > /w/slate/app/site.css <<'EOF'\na{}\nEOF`))).toContain(SKIP_QUESTION)
  expect(w.ran).toEqual([])
})

// #3021: a command typed whole that mod-kit marks `unread` (eval, a command a value names, an alias)
// runs what its words do not say, so it is judged by the look files its words name, as a program
// the reader could not read is. Until then the words were read as an argument list writing nothing.
test('#3021: a command whose effect cannot be read is held on the look file its words name', withKit, async ($, on) => {
  const w = world($, on, { cwd: '/w/slate' })
  const sh = (command: string) => call($, { tool: 'Bash', command })
  for (const command of [`eval "printf 'a{}' > app/site.css"`, '$TOOL --write app/site.css', `alias fix='sed -i "" s/a/b/ app/site.css'; fix`, 'builtin eval "cp /tmp/x app/site.css"'])
    expect({ command, held: refusalOf(await sh(command)) !== '' }).toEqual({ command, held: true })
  expect(w.ran).toEqual([])
  // One whose words name no look file passes, as before: nothing it is seen to name is judged.
  for (const command of ['"$@"', 'eval "$(ssh-agent -s)"', '$TOOL --version', "alias ll='ls -l'"])
    expect({ command, refusal: refusalOf(await sh(command)) }).toEqual({ command, refusal: '' })
  expect(w.ran.length).toBe(4)
})

// #1191: Slate, 2026-10-14, running /design-rounds for slate#3718. Round one's files were in the
// session's scratchpad (<scratchpad>/3718/round1/: builder.js, screen.base.css, screen.css, spec.json),
// and a Bash call embedding the fonts into screen.css and running make-switcher.py was refused twice:
// from the shared checkout on a detached head ("could not tell which issue or branch it belongs to")
// and from a worktree on the issue's branch ("issue #3718 ... has no design round Dan has settled").
// The program named the round's folder and joined each bare name onto it, and the guard placed those
// names in the folder the program ran in, the checkout. The session's id is s1, so its scratchpad is
// <temp>/claude-<uid>/<project>/s1/scratchpad, wherever the temp folder is.
const ROUND = '/private/tmp/claude-501/-Users-dan-slate/s1/scratchpad/3718/round1'
const ROUND_SPACED = `${'/Users'}/dan/Temp Dir/claude-501/-Users-dan-slate/s1/scratchpad/3718/round1`
const SWITCHER = 'python3 ~/.claude/skills/design-rounds/make-switcher.py'
// The ways a program names a round's files without a cd: joined onto the folder by os.path.join, by
// pathlib, through a variable the shell fills in, and from a program that also runs the switcher.
const roundShapes = (round: string) => [
  `python3 - <<'PY'\nimport base64, os\nd = '${round}'\nfont = base64.b64encode(open('${'/Users'}/dan/Library/Fonts/Inter.woff2', 'rb').read()).decode()\ncss = open(os.path.join(d, 'screen.base.css')).read().replace('INTER_WOFF2', font)\nopen(os.path.join(d, 'screen.css'), 'w').write(css)\nPY\n${SWITCHER} '${round}/spec.json' '${round}/switcher.html'`,
  `python3 - <<'PY'\nfrom pathlib import Path\nd = Path('${round}')\n(d / 'screen.css').write_text((d / 'screen.base.css').read_text())\nPY`,
  `R='${round}'; python3 - <<PY\ncss = open("$R/screen.base.css").read()\nopen("$R/screen.css", "w").write(css)\nPY\n${SWITCHER} "$R/spec.json" "$R/switcher.html"`,
  `python3 - <<'PY'\nimport os, subprocess\nd = '${round}'\nopen(os.path.join(d, 'screen.css'), 'w').write(open(os.path.join(d, 'screen.base.css')).read())\nsubprocess.run(['python3', '${'/Users'}/dan/.claude/skills/design-rounds/make-switcher.py', d + '/spec.json', d + '/switcher.html'], check=True)\nPY`,
]

test("#1191: a design round's own files in the session's scratchpad pass on an issue with no settled round, with no issue or branch asked for", withKit, async ($, on) => {
  const w = world($, on, { cwd: '/w/slate-wt', files: { '/w/slate/src/app/globals.css': 'a{}', '/w/slate-wt/src/app/globals.css': 'a{}' } })
  w.branches['/w/slate-wt'] = 'feat/3718-inline-booker'
  // The issue's second refusal: from a worktree on the issue's branch.
  for (const command of roundShapes(ROUND)) expect({ command, why: refusalOf(await call($, { tool: 'Bash', command })) }).toEqual({ command, why: '' })
  // The first: from the shared checkout on a detached head. A command touching only the scratchpad
  // needs no issue or branch, so none is read.
  w.branches['/w/slate'] = ''
  w.at.cwd = '/w/slate'
  w.gitRuns.length = 0
  for (const command of roundShapes(ROUND)) expect({ command, why: refusalOf(await call($, { tool: 'Bash', command })) }).toEqual({ command, why: '' })
  expect(refusalOf(await call($, { tool: 'Write', file_path: `${ROUND}/switcher.html`, content: '<!doctype html>' }))).toBe('')
  expect(w.gitRuns.filter(g => g.includes('branch --show-current'))).toEqual([])
  expect(w.ran.length).toBe(9)
  expect(Object.keys(w.store)).toEqual([])
})

// Claude Code keeps its temp folder in CLAUDE_CODE_TMPDIR when that is set, so the scratchpad is
// found there, a space in its name included, and only there.
test("#1191: the session's scratchpad is found under Claude Code's own temp folder, a space in its name included", withKit, async ($, on) => {
  const w = world($, on, { cwd: '/w/slate-wt', env: { CLAUDE_CODE_TMPDIR: `${'/Users'}/dan/Temp Dir/` } })
  w.branches['/w/slate-wt'] = 'feat/3718-inline-booker'
  for (const command of roundShapes(ROUND_SPACED)) expect({ command, why: refusalOf(await call($, { tool: 'Bash', command })) }).toEqual({ command, why: '' })
  expect(refusalOf(await call($, { tool: 'Bash', command: `cat > "${ROUND_SPACED}/screen.css" <<'EOF'\na{}\nEOF` }))).toBe('')
  // /tmp is not this session's temp folder here, so a folder shaped like its scratchpad there is any folder.
  expect(refusalOf(await call($, { tool: 'Bash', command: roundShapes(ROUND)[0] as string }))).toContain('issue #3718 in slate')
  expect(w.ran.length).toBe(5)
})

// Lessons review of #1191: the session's id is no secret from Claude, so a folder shaped like the
// scratchpad must not let a project's own screen through.
test("#1191: a folder shaped like the session's scratchpad anywhere but Claude Code's temp folder is held, inside a checkout or naming another session", withKit, async ($, on) => {
  const w = world($, on, { cwd: '/w/slate' })
  expect(refusalOf(await call($, { tool: 'Write', file_path: '/w/slate/app/claude-1/x/s1/scratchpad/page.tsx', content: 'x' }))).toContain(SKIP_QUESTION)
  expect(refusalOf(await call($, { tool: 'Write', file_path: '/w/slate/tmp/claude-501/-w-slate/s1/scratchpad/3718/round1/screen.css', content: 'a{}' }))).toContain(SKIP_QUESTION)
  expect(refusalOf(await call($, { tool: 'Bash', command: roundShapes('/w/slate/tmp/claude-501/-w-slate/s1/scratchpad/3718/round1')[0] as string }))).toContain('screen.css')
  expect(refusalOf(await call($, { tool: 'Bash', command: roundShapes('/private/tmp/claude-501/-Users-dan-slate/s2/scratchpad/3718/round1')[0] as string }))).toContain('screen.css')
  // A folder merely called scratchpad is no session's scratchpad.
  expect(refusalOf(await call($, { tool: 'Write', file_path: '/w/slate/scratchpad/screen.css', content: 'a{}' }))).toContain(SKIP_QUESTION)
  expect(w.ran).toEqual([])
})

// #1765: a command reading a device (/dev/stdin, /dev/fd/0) or a fifo as its patch never has it
// opened: a read of one waits for ever, so the call hung before any hook or prompt. The call is raced
// against any such read, so one attempted fails at once rather than at the hang ceiling. A patch fed
// on standard input is the heredoc, read in the command itself; a patch file is still read.
test('a patch read from /dev/stdin, /dev/fd/0 or a fifo is never opened, and settles with the right verdict; a patch file is still read (#1765)', withKit, async ($, on) => {
  // The patch file carries git's a/ and b/, which git apply strips (#3022 judges it by where git puts it).
  const w = world($, on, { fifos: ['/w/slate/ui.fifo'], files: { '/w/slate/ui.patch': '--- a/app/page.tsx\n+++ b/app/page.tsx\n@@ -1 +1 @@\n-x\n+y\n' } })
  const settles = async (command: string) => Promise.race([awaitAtEnd(call($, { tool: 'Bash', command })).then(r => ({ settled: r })), w.readAttempted])
  for (const source of ['/dev/stdin', '/dev/fd/0', 'ui.fifo']) {
    const page = await settles(`git apply ${source} <<'EOF'\n--- app/page.tsx\n+++ app/page.tsx\n@@ -1 +1 @@\n-x\n+y\nEOF`)
    expect(`${source}: ${page === 'read attempted' ? page : 'settled'}`).toBe(`${source}: settled`)
    expect(refusalOf((page as { settled: Result }).settled)).toContain('app/page.tsx')
    const other = await settles(`git apply ${source} <<'EOF'\n--- README.md\n+++ README.md\n@@ -1 +1 @@\n-x\n+y\nEOF`)
    expect(`${source}: ${other === 'read attempted' ? other : 'settled'}`).toBe(`${source}: settled`)
    expect(refusalOf((other as { settled: Result }).settled)).toBe('')
  }
  expect(w.opened).toEqual([])
  // A patch file is read, and what it names is held.
  expect(refusalOf(await call($, { tool: 'Bash', command: 'git apply ui.patch' }))).toContain('app/page.tsx')
  expect(w.reads).toContain('/w/slate/ui.patch')
})

// #1814: a Write or Edit whose target is a device or a fifo. The guard reads a look file's text now
// to judge an edit by its lines, a Swift file for SwiftUI, a settled design to check its seal, and a
// mod hook file a shell write changes; a read of a fifo there waited for ever, so the call never ran.
// Its text now is unreadable, never empty: the file is held whole, and the refusal says why. Raced
// against any such read, as above.
test('a Write or Edit to /dev/stdin, /dev/fd/0 or a fifo never opens it, and a look file that is one is held whole, saying why (#1814)', withKit, async ($, on) => {
  const SWIFT = '/w/slate/Sources/Row.swift'
  const w = world($, on, { fifos: ['/w/slate/app/page.tsx', SWIFT, RECORD, MOD_HOOK], files: { ...MOD_PLUGIN } })
  const settled = async (input: Record<string, unknown>, what: string) => {
    const r = await Promise.race([awaitAtEnd(call($, input)).then(x => ({ settled: x })), w.readAttempted])
    expect(`${what}: ${r === 'read attempted' ? r : 'settled'}`).toBe(`${what}: settled`)
    return refusalOf((r as { settled: Result }).settled)
  }
  for (const path of ['/dev/stdin', '/dev/fd/0']) {
    expect(await settled({ tool: 'Write', file_path: path, content: 'x\n' }, `Write ${path}`)).toBe('')
    expect(await settled({ tool: 'Edit', file_path: path, old_string: 'x', new_string: 'y' }, `Edit ${path}`)).toBe('')
  }
  expect(w.ran.map(r => r.input.file_path)).toEqual(['/dev/stdin', '/dev/stdin', '/dev/fd/0', '/dev/fd/0'])
  const NOT_FILE = 'it is not an ordinary file (a fifo, a socket or a link to a device)'
  const page = await settled({ tool: 'Edit', file_path: '/w/slate/app/page.tsx', old_string: 'p-4', new_string: 'p-6' }, 'Edit page.tsx fifo')
  expect(page).toContain(SKIP_QUESTION)
  expect(page).toContain(`could not read what app/page.tsx holds before this call (${NOT_FILE}), so it judged the whole file as a look change`)
  const swift = await settled({ tool: 'Edit', file_path: SWIFT, old_string: 'a', new_string: 'b' }, 'Edit Row.swift fifo')
  expect(swift).toContain(SKIP_QUESTION)
  expect(swift).toContain(`could not read what Sources/Row.swift holds before this call (${NOT_FILE})`)
  const record = await settled({ tool: 'Edit', file_path: RECORD, old_string: 'a', new_string: 'b' }, 'Edit settled design fifo')
  expect(record).toContain(SKIP_QUESTION)
  expect(record).toContain(NOT_FILE)
  const shell = await settled({ tool: 'Bash', command: `echo x > ${MOD_HOOK}` }, 'shell write to a mod hook fifo')
  expect(shell).toContain(SKIP_QUESTION)
  expect(shell).toContain(`could not read ${MOD_REL} before the command ran (${NOT_FILE})`)
  // A settled design copied in whole from /dev/stdin: what it copies is never opened, and is said.
  const copied = await settled({ tool: 'Bash', command: `cp /dev/stdin ${RECORD}` }, 'cp /dev/stdin onto a settled design')
  expect(copied).toContain(SKIP_QUESTION)
  expect(copied).toContain('/dev/stdin, which it copies, could not be read: it is a device, not a file')
  expect(w.ran.length).toBe(4)
  expect(w.opened).toEqual([])
})

// Claude Code 2.1.312 (measured headless): a stat with links followed of a link to /dev/stdin THROWS
// EBADF. The throw is unreadable with the error named, never empty: each file is held whole, and the
// refusal names the error. Every case is gathered before one comparison, so a red shows them all.
// The test kit skips a stand-in hook that throws and hands the mod its own error in place of EBADF
// (mod-kit's inputs test pins the EBADF text), so the refusal is checked for naming the look's failure.
test('a look file that is a link to /dev/stdin, whose look throws EBADF, is held whole, naming the error (#1814)', withKit, async ($, on) => {
  const SWIFT = '/w/slate/Sources/Row.swift'
  const PAGE_LINK = '/w/slate/app/page.tsx'
  const SOURCE = '/w/slate/in.html'
  const w = world($, on, { stdinLinks: [PAGE_LINK, SWIFT, RECORD, MOD_HOOK, SOURCE], files: { ...MOD_PLUGIN } })
  const failed = 'it could not be looked at ('
  const cases: [string, Record<string, unknown>, string][] = [
    ['Edit page.tsx', { tool: 'Edit', file_path: PAGE_LINK, old_string: 'p-4', new_string: 'p-6' }, `could not read what app/page.tsx holds before this call (${failed}`],
    ['Edit Row.swift', { tool: 'Edit', file_path: SWIFT, old_string: 'a', new_string: 'b' }, `could not read what Sources/Row.swift holds before this call (${failed}`],
    ['Edit settled design', { tool: 'Edit', file_path: RECORD, old_string: 'a', new_string: 'b' }, `the file could not be read: ${failed}`],
    ['shell write to a mod hook', { tool: 'Bash', command: `echo x > ${MOD_HOOK}` }, `could not read ${MOD_REL} before the command ran (${failed}`],
    ['cp onto a settled design', { tool: 'Bash', command: `cp ${SOURCE} ${RECORD}` }, `${SOURCE}, which it copies, could not be read: ${failed}`],
  ]
  const seen: string[] = []
  for (const [what, input, says] of cases) {
    const r = await Promise.race([awaitAtEnd(call($, input)).then(x => ({ settled: x })), w.readAttempted])
    if (r === 'read attempted') {
      seen.push(`${what}: read attempted`)
      continue
    }
    const why = refusalOf(r.settled)
    seen.push(`${what}: ${why.includes(SKIP_QUESTION) ? 'held' : 'not held'}, ${why.includes(says) ? 'names it' : `says: ${why}`}`)
  }
  expect(seen).toEqual(cases.map(([what]) => `${what}: held, names it`))
  expect(w.ran).toEqual([])
  expect(w.opened).toEqual([])
})

test("#1191: the product's own files stay held, alone or in one command with a round's files", withKit, async ($, on) => {
  const w = world($, on, { cwd: '/w/slate-wt', files: { '/w/slate-wt/src/app/globals.css': 'a{}', '/w/slate-wt/src/app/page.tsx': 'x' } })
  w.branches['/w/slate-wt'] = 'feat/3718-inline-booker'
  const held = async (command: string) => refusalOf(await call($, { tool: 'Bash', command }))
  // The same write, to the checkout's globals.css.
  expect(await held(`python3 - <<'PY'\nimport os\nd = '/w/slate-wt/src/app'\nopen(os.path.join(d, 'globals.css'), 'w').write('a{}')\nPY`)).toContain('issue #3718 in slate')
  expect(refusalOf(await call($, { tool: 'Write', file_path: '/w/slate-wt/src/app/globals.css', content: 'a{}' }))).toContain('issue #3718 in slate')
  expect(refusalOf(await call($, { tool: 'Edit', file_path: '/w/slate-wt/src/app/globals.css', old_string: 'a{}', new_string: 'a{color:red}' }))).toContain(SKIP_QUESTION)
  // One command writing a round's file and a product file: the product file is held, by a name the
  // program opens, a new file in one of the product's folders, a name the shell writes, or a path.
  const mixed = (product: string) => `python3 - <<'PY'\nimport os\nd = '${ROUND}'\nopen(os.path.join(d, 'screen.css'), 'w').write('a{}')\nopen(${product}, 'w').write('a{}')\nPY`
  expect(await held(mixed("'src/app/globals.css'"))).toContain('src/app/globals.css')
  expect(await held(mixed("'src/app/booker.css'"))).toContain('src/app/booker.css')
  expect(await held(mixed("'/w/slate-wt/src/app/globals.css'"))).toContain('src/app/globals.css')
  expect(await held(`cat > ${ROUND}/screen.css <<'EOF'\na{}\nEOF\ncp ${ROUND}/screen.css src/app/globals.css`)).toContain('src/app/globals.css')
  // A program naming another session's scratchpad is read as before: its bare names are in its folder.
  expect(await held(`python3 - <<'PY'\nimport os\nd = '/private/tmp/claude-501/-Users-dan-slate/s2/scratchpad/3718/round1'\nopen(os.path.join(d, 'screen.css'), 'w').write('a{}')\nPY`)).toContain('screen.css')
  // Lessons review: naming the scratchpad in a comment or a string lets nothing else through. A new
  // file the program opens as written, by a name that is not joined onto a folder, is the project's.
  // Each a program whose files mod-kit cannot all name, so it is judged by the names its text
  // mentions, as a join is: one opening from a list, and one beside a round's joined file.
  expect(await held(`python3 - <<'PY'\n# the round is in ${ROUND}\nfor f in ['index.html']:\n    open(f, 'w').write('x')\nPY`)).toContain('index.html')
  expect(await held(`python3 - <<'PY'\nimport os\nd = '${ROUND}'\nopen(os.path.join(d, 'screen.css'), 'w').write('a{}')\nopen('booker.css', 'w').write('a{}')\nPY`)).toContain('booker.css')
  expect(await held(`python3 - <<'PY'\nimport os\nd = '${ROUND}'\nopen(os.path.join(d, 'screen.css'), 'w').write('a{}')\nopen('screen.css', 'w').write('a{}')\nPY`)).toContain('screen.css')
  // Lessons review: a name through a shell variable lands where the command sets it, so the project's
  // folder in one is the project's, however the scratchpad is named beside it; and one the command
  // does not set is read in the program's folder, as before.
  expect(await held(`APP=/w/slate-wt/src/app; R='${ROUND}'; python3 - <<PY\nopen("$R/screen.css", "w").write("a{}")\nopen("$APP/booker.css", "w").write("a{}")\nPY`)).toContain('src/app/booker.css')
  expect(await held(`R='${ROUND}'; python3 - <<PY\nopen("$R/screen.css", "w").write("a{}")\nopen("$APP/booker.css", "w").write("a{}")\nPY`)).toContain('booker.css')
  // Where the disk cannot say whether a name is the project's, it is read as the project's, and held.
  w.ctl.existsFails = true
  expect(await held(roundShapes(ROUND)[0] as string)).toContain('screen.css')
  expect(w.ran).toEqual([])
})

// #1191: a refused round file sent Claude to /design-rounds, which it was already running, and Dan's
// "Run /design-rounds" sent it there again: every way on led back to the refusal. Each now says where
// a round's own files go, which the guard never holds.
test("#1191: the refusal and Dan's Run /design-rounds both say where a round's own files go", withKit, async ($, on) => {
  const w = world($, on, { cwd: '/w/slate' })
  const why = refusalOf(await call($, STYLE))
  expect(why).toContain("this session's scratchpad")
  const agent = refusalOf(await call($, { ...STYLE, agentId: 'agent-a1' }))
  expect(agent).toContain("this session's scratchpad")
  const told = contextOf(await askSkip($, w, why, SKIP_NO))
  expect(told).toContain("this session's scratchpad")
  w.branches['/w/slate'] = ''
  expect(refusalOf(await call($, STYLE))).toContain("this session's scratchpad")
  w.branches['/w/slate'] = '978-design-round-guard'
  w.ctl.storeGetFails = true
  const unread = refusalOf(await call($, STYLE))
  expect(unread).toContain('could not be read')
  expect(unread).toContain("this session's scratchpad")
})

// #1165: since #1151 a program was judged by every look file name its text holds, so a python
// heredoc an agent on #1158 ran in a claude-config worktree, 2026-10-13, editing a test file whose new
// test data quotes app/page.tsx, was held as a change to app/page.tsx. Word for word.
const HELD_1158 = "python3 - <<'EOF'\np='payload/mods/mod-kit/tests/writes.test.ts'\ns=open(p).read()\nold_start=s.index(\"  test('a checkout of a path, or a restore, writes what it names\")\nold_end=s.index(\"  test('a branch switch, a checkout of one name\")\nnew='''  test('a checkout of a path, or a restore, writes what it names, a folder with everything under it', () => {\n    expect(byGit('git checkout main -- app/page.tsx')).toEqual([{ word: 'app/page.tsx', path: `${CWD}/app/page.tsx`, does: 'write', tree: true, from: 'main' }])\n    expect(byGit('git checkout -- .')).toEqual([{ word: '.', path: CWD, does: 'write', tree: true, from: '' }])\n    expect(byGit('git checkout HEAD~1 a.ts b.ts')).toEqual([\n      { word: 'a.ts', path: `${CWD}/a.ts`, does: 'write', tree: true, from: 'HEAD~1' },\n      { word: 'b.ts', path: `${CWD}/b.ts`, does: 'write', tree: true, from: 'HEAD~1' },\n    ])\n    expect(byGit('git restore --source=HEAD~2 -W src')).toEqual([{ word: 'src', path: `${CWD}/src`, does: 'write', tree: true, from: 'HEAD~2' }])\n    expect(byGit('git restore -s main app.ts')).toEqual([{ word: 'app.ts', path: `${CWD}/app.ts`, does: 'write', tree: true, from: 'main' }])\n  })\n  // claude-config#1158: the design round guard judges a restore by the lines it changes, so each\n  // carries where git puts the file back from, in the spelling `git cat-file blob <from>:<path>`\n  // reads: a ref, '' for the index, ':2' and ':3' for the two sides of a conflict.\n  test('a checkout of a path, or a restore, says where git puts the file back from (#1158)', () => {\n    const from = (command: string) => byGit(command).map(g => g.from)\n    expect(from('git restore app.ts')).toEqual([''])\n    expect(from('git restore -W app.ts')).toEqual([''])\n    expect(from('git restore -SW app.ts')).toEqual(['HEAD'])\n    expect(from('git restore --staged --worktree --source main app.ts')).toEqual(['main'])\n    expect(from('git restore --source main -- app.ts')).toEqual(['main'])\n    expect(from('git checkout HEAD -- app.ts')).toEqual(['HEAD'])\n    expect(from('git checkout -- app.ts')).toEqual([''])\n    expect(from('git checkout --theirs -- app.ts')).toEqual([':3'])\n    expect(from('git restore --ours app.ts')).toEqual([':2'])\n    // git mv and git rm put nothing back.\n    expect(from('git rm app.ts')).toEqual([undefined])\n  })\n  test('the same file put back twice from two places is given once for each (#1158)', () => {\n    expect(byGit('git checkout main -- app.ts && git checkout HEAD~3 -- app.ts').map(g => g.from)).toEqual(['main', 'HEAD~3'])\n  })\n'''\ns=s[:old_start]+new+s[old_end:]\nopen(p,'w').write(s)\nEOF\nclaude plugin test payload/mods/mod-kit 2>&1 | grep -E \"^\\(fail\\)| pass$| fail$\""
// A program that does write screen files (an Ovation session's, word for word with the checkout
// renamed): it patches three design pages, each named on one line where it opens it, and the blocks it
// puts in them span lines.
const OVATION_PAGES = "cd /w/slate && python3 - <<'EOF'\nimport re\nrule=open('docs/design/rules/rail-foot.js').read()\ndef patch(path, anchor, old_foot, new_foot, draw_old, draw_new):\n    s=open(path).read()\n    assert s.count(anchor)==1, (path,'anchor')\n    s=s.replace(anchor, rule+\"\\n\"+anchor)\n    assert s.count(old_foot)==1, (path,'foot')\n    s=s.replace(old_foot,new_foot)\n    assert s.count(draw_old)==1, (path,'draw')\n    s=s.replace(draw_old,draw_new)\n    open(path,'w').write(s)\n\n# invoice-list.html\npatch('docs/design/invoice-list.html',\n 'function windowFor(layout) {',\n '''  var st = el(\"div\", \"status\");\n  var f = el(\"div\", \"fault\");\n  f.append(el(\"b\", null, \"Backup failed 3 days ago\"), el(\"span\", \"read\", \"Read\"));\n  st.append(f, el(\"div\", \"also\", \"1 other problem\"),\n    el(\"div\", \"looked\", \"Last looked for bookings and receipts 2 minutes ago. Ovation only looks while it is open.\"));\n  side.append(st);\n''',\n '''  /* THE FOOT NAMES EACH OPEN THING, and Read opens a popover beside it (PRD 44c\n     to 44f), drawn by rules/rail-foot.js, whose record says why. */\n  var foot = railFootFor(QUIET, drawList);\n  if (foot.foot) side.append(foot.foot);\n''',\n '''  app.append(tb, side, main);\n  win.append(app);''',\n '''  app.append(tb, side, main);\n  if (foot.pop) app.append(foot.pop);\n  win.append(app);''')\ns=open('docs/design/invoice-list.html').read()\nold='function drawList() { document.getElementById(\"stage\").replaceChildren(windowFor(\"\")); }'\nassert s.count(old)==1\ns=s.replace(old,'function drawList() { document.getElementById(\"stage\").replaceChildren(windowFor(\"\")); placeRailPop(); }')\nopen('docs/design/invoice-list.html','w').write(s)\n\n# invoice.html\npatch('docs/design/invoice.html',\n '/* THE NUMBER A DURATION IS WRITTEN AS, ON THE SCREEN AND ON THE PDF (Dan,',\n '''  var st = el(\"div\", \"status\");\n  var fault = el(\"div\", \"fault\");\n  fault.append(el(\"b\", null, \"Backup failed 3 days ago\"), el(\"span\", \"read\", \"Read\"));\n  st.append(fault, el(\"div\", \"also\", \"1 other problem\"),\n    el(\"div\", \"looked\", \"Last looked for bookings and receipts 2 minutes ago. Ovation only looks while it is open.\"));\n  side.append(st);\n''',\n '''  /* THE FOOT NAMES EACH OPEN THING, and Read opens a popover beside it (PRD 44c\n     to 44f), drawn by rules/rail-foot.js, whose record says why. These rounds were\n     drawn on this screen, with the Cedar Hill draft open. */\n  var foot = railFootFor(QUIET, redraw);\n  if (foot.foot) side.append(foot.foot);\n''',\n '''  app.append(side, tb, main);\n  if (SHEET) app.append(paymentSheet(LAST_TOTAL));''',\n '''  app.append(side, tb, main);\n  if (foot.pop) app.append(foot.pop);\n  if (SHEET) app.append(paymentSheet(LAST_TOTAL));''')\ns=open('docs/design/invoice.html').read()\nold='''  document.getElementById(\"stage\").replaceChildren(buildInvoiceScreen());\n  if (after) after();'''\nassert s.count(old)==1\ns=s.replace(old,'''  document.getElementById(\"stage\").replaceChildren(buildInvoiceScreen());\n  placeRailPop();\n  if (after) after();''')\nopen('docs/design/invoice.html','w').write(s)\n\n# clients.html\npatch('docs/design/clients.html',\n '// ----------------------------------------------------------------- the window',\n '''  var st = el(\"div\", \"status\");\n  var f = el(\"div\", \"fault\");\n  f.append(el(\"b\", null, \"Backup failed 3 days ago\"), el(\"span\", \"read\", \"Read\"));\n  st.append(f, el(\"div\", \"also\", \"1 other problem\"),\n    el(\"div\", \"looked\", \"Last looked for bookings and receipts 2 minutes ago. Ovation only looks while it is open.\"));\n  side.append(st);\n''',\n '''  /* THE FOOT NAMES EACH OPEN THING, and Read opens a popover beside it (PRD 44c\n     to 44f), drawn by rules/rail-foot.js, whose record says why. */\n  var foot = railFootFor(QUIET, draw);\n  if (foot.foot) side.append(foot.foot);\n''',\n '''  app.append(side, tb, onRoster ? rosterScreen() : clientsScreen());''',\n '''  app.append(side, tb, onRoster ? rosterScreen() : clientsScreen());\n  if (foot.pop) app.append(foot.pop);''')\ns=open('docs/design/clients.html').read()\nold='function draw() { stage.replaceChildren(buildClientsScreen()); }'\nassert s.count(old)==1\ns=s.replace(old,'function draw() { stage.replaceChildren(buildClientsScreen()); placeRailPop(); }')\nopen('docs/design/clients.html','w').write(s)\nprint(\"ok\")\nEOF\nsed -i '' 's#   CARRIED BY: invoice.html, invoice-pdf.html \\*/#   CARRIED BY: invoice.html, invoice-pdf.html, review-send.html, clients.html */#' docs/design/rules/hours-figure.js; tail -5 docs/design/rules/hours-figure.js"

test('#1165: a program is judged by the names it can open, never those the text it puts in a file quotes', withKit, async ($, on) => {
  const w = world($, on, { cwd: '/w/slate' })
  expect(refusalOf(await call($, { tool: 'Bash', command: HELD_1158 }))).toBe('')
  // A comment naming a page is no write to it either.
  expect(refusalOf(await call($, { tool: 'Bash', command: "python3 - <<'EOF'\n# keeps app/page.tsx in step\nopen('notes.txt', 'w').write('x')\nEOF" }))).toBe('')
  expect(w.ran.length).toBe(2)
})

test('#1165: a program that writes a screen file is still held, and so is one whose data cannot be told from code', withKit, async ($, on) => {
  const w = world($, on, { cwd: '/w/slate' })
  const held = async (command: string) => refusalOf(await call($, { tool: 'Bash', command }))
  const asked = await held(OVATION_PAGES)
  expect(asked).toContain(SKIP_QUESTION)
  for (const page of ['invoice-list.html', 'invoice.html', 'clients.html']) expect(asked).toContain(`docs/design/${page}`)
  // The page the held program's data quotes, written by a name on one line, through a variable.
  expect(await held("python3 - <<'EOF'\np = 'app/page.tsx'\nopen(p, 'w').write('''x\n''')\nEOF")).toContain(SKIP_QUESTION)
  // The last word of a block spanning lines may be one it opens, a .strip() making it the whole.
  expect(await held(`python3 - <<'EOF'\np = """\napp/page.tsx\n""".strip()\nopen(p, 'w').write('x')\nEOF`)).toContain(SKIP_QUESTION)
  // Where data cannot be told from code, the whole text is the guess, so the same block is held: a
  // program that runs a process (which may run what a string holds), one that builds code at run time,
  // one whose text the shell may have changed (an unquoted heredoc holding a $), and any other language.
  const block = "'''  expect(byGit('git checkout -- app/page.tsx'))\n'''"
  expect(await held(`python3 - <<'EOF'\nimport subprocess\nsubprocess.run(['true'])\nopen(p, 'w').write(${block})\nEOF`)).toContain(SKIP_QUESTION)
  expect(await held(`python3 - <<'EOF'\nexec(compile('x=1', 'x', 'exec'))\nopen(p, 'w').write(${block})\nEOF`)).toContain(SKIP_QUESTION)
  expect(await held(`python3 - <<EOF\np = '$P'\nopen(p, 'w').write(${block})\nEOF`)).toContain(SKIP_QUESTION)
  expect(await held(`node -e "require('fs').writeFileSync(p, 'x\\n  git(app/page.tsx)\\n')"`)).toContain(SKIP_QUESTION)
  // A program that cuts a block into the names it opens (lessons review).
  expect(await held(`python3 - <<'EOF'\nfor f in """app/a.css\napp/b.css""".split():\n    open(f, 'w').write('')\nEOF`)).toContain('app/a.css')
  expect(w.ran).toEqual([])
})

// #1194: mod-kit kept a one line string literal whole (#1165), so a sentence in one read as a name the
// program opens. An agent on #1191, 2026-10-14, writing the README entry from a claude-config
// worktree, was held for "screen.css and src/app/globals.css" because a line its script puts into
// README.md quotes both as text. Word for word.
const HELD_1191 = "python3 - <<'EOF'\np='README.md'\ns=open(p).read()\ndef rep(old,new):\n    global s\n    assert s.count(old)==1, old\n    s=s.replace(old,new,1)\nrep(\"A design round's own files in the scratchpad pass however the command names them. Since #1165\",\n\"A design round's own files in the scratchpad pass however the command names them. Since #1191 the session's scratchpad (`<temp>/claude-<uid>/<project>/<session id>/scratchpad`, known by `$.session.id()`, the temp folder wherever it is, a folder with a space in its name included) is never held and asks for no issue or branch, even inside a checkout, while another session's is judged as any folder; and where a command names that scratchpad, a relative name a program only mentions (a round's `screen.css` joined onto the round's folder by `os.path.join` or pathlib, or through a variable the shell fills in) is read as the round's file, not the project's, unless the project has something of that name's first part on the disk (`src/app/globals.css`, a new file under `src/app/`), which is held as before, as is any name when the disk cannot answer. The gap, decided there: a new look changing file at the very top of a checkout, written by a program in the same command as a round's files, passes. Every refusal, and Dan's Run /design-rounds, says a round's files go in the scratchpad, so a held round is never sent back to /design-rounds, which held it. Since #1165\")\nrep(\"held only the change it refused, never the file, so an earlier edit can still be undone (#1158)\", \"held only the change it refused, never the file, so an earlier edit can still be undone (#1158)\") if False else None\nrep(\"Answers kept in the mod's store on this Mac. | #978, #1138, #1158 |\",\"Answers kept in the mod's store on this Mac. | #978, #1138, #1158, #1191 |\")\nopen(p,'w').write(s)\n\np='docs/mods-design.md'\ns=open(p).read()\nanchor=\"## Picker manners (#615), built 2026-10-04\"\nnew='''### What #1191 changed, 2026-10-14\n\nRunning /design-rounds for Slate's #3718, round one's files sat in the session's scratchpad\n(`<scratchpad>/3718/round1/`), and one Bash call embedding the fonts into `screen.css` and running\n`make-switcher.py` was refused twice: from the shared checkout on a detached head (\"could not tell\nwhich issue or branch it belongs to\"), and from a worktree on the issue's branch (\"issue #3718 in\nSlate has no design round Dan has settled\"). The only way through was the skip question's Not a\nlook change, a stretch of what it means, and Dan first read it as a choice to run design rounds,\nwhich looped straight back to the refusal. The program named the round's folder and joined each\nbare name onto it (`os.path.join(d, 'screen.css')`), and the guard placed those names in the folder\nthe program ran in, the checkout (#1151's reading). Reproduced as the guard's tests with four\nshapes: os.path.join, pathlib, a variable the shell fills in, and a program that also runs the\nswitcher; a cd to the round's folder already passed.\n\n- **The session's scratchpad is never held.** Claude Code hands every session\n  `<temp>/claude-<uid>/<project>/<session id>/scratchpad`. The guard knows it by the session's id\n  from `$.session.id()`, the temp folder left open since TMPDIR or CLAUDE_CODE_TMPDIR can move it,\n  a space in its name included. A write there passes before any checkout or branch is read, so a\n  command touching only it needs no issue or branch; another session's scratchpad, and a project\n  folder merely called scratchpad, are judged as any folder.\n- **A mentioned name is read in the scratchpad when the command names it and the project has no\n  such name.** A guess from a program's text (or a command's, where the program is not read) is a\n  relative name; where the command names this session's scratchpad and the name's first part is\n  not on the disk in the folder the guess would place it, it is the round's file. A first part\n  that is there (`src/app/globals.css`, a new `src/app/booker.css`, an existing top level file) is\n  read in the project and held as before, and so is any name the disk cannot answer for.\n- **The gap, chosen over holding every round.** A new look changing file at the very top of a\n  checkout, written by a program in the same command as a round's files, passes. Reading the\n  folder a program joins a name onto would mean following python's values, which mod-kit does not.\n- **Where a round's files go is now said.** The design rounds skill never named a place; it now\n  says the session's scratchpad under `<issue number>/round<N>/`. Every refusal says so too, as does\n  Dan's Run /design-rounds, so a session sent to run rounds is told where their files go rather\n  than meeting the same refusal again.\n\n'''\nassert s.count(anchor)==1\ns=s.replace(anchor,new+anchor,1)\nopen(p,'w').write(s)\nEOF\ngit diff --stat"

test('#1194: a sentence on one line of a program that mentions a look file is no write to it', withKit, async ($, on) => {
  const w = world($, on, { cwd: '/w/slate' })
  expect(refusalOf(await call($, { tool: 'Bash', command: HELD_1191 }))).toBe('')
  expect(w.ran.length).toBe(1)
})

test('#1194: a one line path the program opens is still held, a space in it or not', withKit, async ($, on) => {
  const w = world($, on, { cwd: '/w/slate' })
  const held = async (command: string) => refusalOf(await call($, { tool: 'Bash', command }))
  expect(await held(OVATION_PAGES)).toContain(SKIP_QUESTION)
  expect(await held("python3 - <<'EOF'\nopen('app/page.tsx', 'w').write('see app/page.tsx for the look')\nEOF")).toContain(SKIP_QUESTION)
  expect(await held("python3 - <<'EOF'\nopen('/w/slate/app/my page.tsx', 'w').write('x')\nEOF")).toContain(SKIP_QUESTION)
  expect(await held("python3 - <<'EOF'\nimport os\np = os.path.join('app', 'my page.tsx')\nopen(p, 'w').write('x')\nEOF")).toContain(SKIP_QUESTION)
  expect(w.ran).toEqual([])
})

// #1194, measured: an Ovation session's program (2026-09-27, the checkout renamed) edits a design page
// it names by adding it onto a folder held in a variable, `W+"/docs/design/clients.html"`, and was held
// only because a sentence it puts into PRD.md mentions docs/design/clients.html. The name it opens
// reads as one at the disk's root, in no checkout, so with the sentence blanked it passed. A name
// added onto a folder by `+` or an f-string's brace is the folder's, read as any joined name.
const JOINED_PAGE = 'W=/w/slate; python3 - $W <<\'EOF\'\nimport sys\nW=sys.argv[1]\np=W+"/docs/design/clients.html"; s=open(p).read()\nold=\'\'\'  box.append(el("div", null, sent))\'\'\'\nassert old in s; s=s.replace(old,\'\')\nopen(p,"w").write(s)\np=W+"/PRD.md"; s=open(p).read()\nold="The wording of the sentence is drafted in `docs/design/clients.html` and was not chosen in a round."\nnew="The wording of the sentence, drafted in `docs/design/clients.html`, was approved by Dan."\nassert old in s; s=s.replace(old,new); open(p,"w").write(s)\nEOF'

test('#1194: a look file added onto a folder held in a variable is that folder\'s, held in a checkout and passed in the scratchpad', withKit, async ($, on) => {
  const w = world($, on, { cwd: '/w/slate', files: { '/w/slate/docs/design/clients.html': '<p>' } })
  const held = async (command: string) => refusalOf(await call($, { tool: 'Bash', command }))
  expect(await held(JOINED_PAGE)).toContain('docs/design/clients.html')
  expect(await held("python3 - <<'EOF'\nW = '/w/slate'\nopen(f\"{W}/app/page.tsx\", 'w').write('x')\nEOF")).toContain('app/page.tsx')
  expect(await held("python3 - <<'EOF'\nW = '/w/slate'\nopen(W + '/app/page.tsx', 'w').write('x')\nEOF")).toContain('app/page.tsx')
  // Lessons review: the shell's `${APP}/booker.css` is its `$APP/booker.css`, judged where the
  // command sets APP, however the scratchpad is named beside it; never as a joined name.
  expect(await held(`APP=/w/slate/src/app; R='${ROUND}'; python3 - <<PY\nopen("$R/screen.css", "w").write("a{}")\nopen("\${APP}/booker.css", "w").write("a{}")\nPY`)).toContain('src/app/booker.css')
  expect(await held(`R='${ROUND}'; python3 - <<PY\nopen("$R/screen.css", "w").write("a{}")\nopen("\${APP}/booker.css", "w").write("a{}")\nPY`)).toContain('booker.css')
  // A shell variable and a python one before one name: read in the program's folder, never joined.
  expect(await held(`R='${ROUND}'; python3 - <<PY\nd = "$R"\nopen(f"{d}/booker.css", "w").write(open("\${APP}/booker.css").read())\nPY`)).toContain('booker.css')
  // Two variables before one name: neither is followed, so it is read in the program's folder.
  expect(await held(`R='${ROUND}'; python3 - <<PY\nopen("$R/screen.css", "w").write(open("\${A}/booker.css").read())\nopen("\${B}/booker.css", "w").write("a{}")\nPY`)).toContain('booker.css')
  expect(w.ran).toEqual([])
  // A design round's program writing its files into the scratchpad the same ways (an Ovation round,
  // 2026-09-14) passes, as a round's joined names do (#1191).
  for (const command of [
    `R=${ROUND} && mkdir -p "$R" && python3 - "$R" <<'PY'\nimport sys\nout = sys.argv[1]\nopen(f"{out}/builder.js", "w", encoding="utf-8").write("x")\nopen(f"{out}/screen.css", "w", encoding="utf-8").write("a{}")\nprint("builder.js", 1, "chars; screen.css", 3, "chars")\nPY`,
    `python3 - <<'PY'\nout = '${ROUND}'\nopen(out + "/screen.css", "w").write("a{}")\nPY`,
  ])
    expect({ command, why: await held(command) }).toEqual({ command, why: '' })
})

// #1524: on 2026-10-22 in Slate, committing the settled design for the Slack channel picker
// (docs/design/slack-channel-picker.html, written by make-settled.py after Dan answered Settled for
// #2438) on its follow up issue #4074 was held as a look change and needed his Skip them. Dan,
// 2026-10-23, on #1524: "Let it through". A settled design under docs/design passes unasked, whatever
// the issue's answers, while its text is exactly what make-settled.py sealed, which the design rounds
// skill's own check says (`python3 -I design_file.py --sealed`, the text on its input); any hand edit
// to it is still held.
const SETTLED_PAGE =
  '<!doctype html>\n<html lang="en"><head><meta charset="utf-8"><title>Slack channel picker, the settled design</title></head>\n' +
  '<body><div class="dr-doc"><h1>Slack channel picker</h1><h2>Frames</h2><h3>Picker open <span class="dr-meta">f1, 1280 wide</span></h3></div>\n' +
  '<script type="application/json" id="decision-map">\n{"decisions": [{"id": "D1", "decision": "Channels are listed by name", "requirement": "1"}]}\n</script>\n' +
  '<script type="application/json" id="design-frames">\n{"frames": [{"id": "f1", "title": "Picker open", "width": 1280}]}\n</script>\n' +
  '</body></html>\n<!-- design-settled sha256:' + 'a'.repeat(64) + ' -->\n'
const RECORD = '/w/slate/docs/design/slack-channel-picker.html'
const EDITED_FRAME = SETTLED_PAGE.replace('<h3>Picker open ', '<h3>Picker open, wider ')
const SEAL_CHECK = ['python3', '-I', `${HOME}/.claude/skills/design-rounds/design_file.py`, '--sealed']

test('#1524: a settled design make-settled.py wrote passes under docs/design, with no answer recorded for the issue', withKit, async ($, on) => {
  const w = world($, on, { files: { [`${ROUND}/settled.html`]: SETTLED_PAGE }, blobs: { '/w/slate 2438-picker:docs/design/slack-channel-picker.html': SETTLED_PAGE } })
  w.ctl.sealed = [SETTLED_PAGE]
  w.branches['/w/slate'] = '4074-slack-channel-picker'
  // Written whole by the Write tool, the skill's check asked, run as the guard runs it, of the text.
  expect(refusalOf(await call($, { tool: 'Write', file_path: RECORD, content: SETTLED_PAGE }))).toBe('')
  expect(w.sealChecks).toEqual([{ argv: SEAL_CHECK, stdin: SETTLED_PAGE }])
  // Put back by a git checkout alone, read from where git puts it back.
  expect(refusalOf(await call($, { tool: 'Bash', command: 'git checkout 2438-picker -- docs/design/slack-channel-picker.html' }))).toBe('')
  // Copied in whole by a cp alone from where make-settled.py wrote it, read before it runs.
  expect(refusalOf(await call($, { tool: 'Bash', command: `cp ${ROUND}/settled.html ${RECORD}` }))).toBe('')
  expect(w.sealChecks.map(c => c.stdin === SETTLED_PAGE)).toEqual([true, true, true])
  expect(w.ran.length).toBe(3)
  // Nothing was recorded, and the issue still holds a look change of its own.
  expect(Object.keys(w.store)).toEqual([])
  expect(refusalOf(await call($, PAGE))).toContain('issue #4074 in slate')
  // On the default branch, where every answer is for the session only, the same.
  w.branches['/w/slate'] = 'main'
  expect(refusalOf(await call($, { tool: 'Write', file_path: RECORD, content: SETTLED_PAGE }))).toBe('')
})

test('#1524: the same path with an edited frame is held, by any tool, and the refusal says why', withKit, async ($, on) => {
  const w = world($, on, { files: { [RECORD]: SETTLED_PAGE, [`${ROUND}/settled.html`]: EDITED_FRAME } })
  w.ctl.sealed = [SETTLED_PAGE]
  const written = refusalOf(await call($, { tool: 'Write', file_path: RECORD, content: EDITED_FRAME }))
  expect(written).toContain(SKIP_QUESTION)
  expect(written).toContain('docs/design/slack-channel-picker.html is not a settled design exactly as make-settled.py wrote it (it has changed since make-settled.py sealed it)')
  // An Edit is judged by the text it leaves: the check is asked of the file with the edit made.
  expect(refusalOf(await call($, { tool: 'Edit', file_path: RECORD, old_string: '<h3>Picker open ', new_string: '<h3>Picker open, wider ' }))).toContain(SKIP_QUESTION)
  expect(w.sealChecks[1]?.stdin).toBe(EDITED_FRAME)
  expect(refusalOf(await call($, { tool: 'Bash', command: `cp ${ROUND}/settled.html ${RECORD}` }))).toContain(SKIP_QUESTION)
  expect(w.ran).toEqual([])
})

test('#1524: a file carrying the blocks and the seal but not under docs/design is held, the check never asked', withKit, async ($, on) => {
  const w = world($, on)
  w.ctl.sealed = [SETTLED_PAGE]
  // A stylesheet or component under docs/design is no record either, however it is sealed (lessons review).
  for (const file_path of ['/w/slate/app/settled.html', '/w/slate/src/docs/design/slack-channel-picker.html', '/w/slate/docs/designs/slack-channel-picker.html', '/w/slate/docs/design/picker.css', '/w/slate/docs/design/Picker.tsx'])
    expect({ file_path, held: refusalOf(await call($, { tool: 'Write', file_path, content: SETTLED_PAGE })).includes(SKIP_QUESTION) }).toEqual({ file_path, held: true })
  expect(w.sealChecks).toEqual([])
  expect(w.ran).toEqual([])
})

test('#1524: what cannot be read or checked before it runs is held as any look change is, saying so', withKit, async ($, on) => {
  const w = world($, on, { files: { [`${ROUND}/settled.html`]: SETTLED_PAGE } })
  w.ctl.sealed = [SETTLED_PAGE]
  // A cp beside another command, with an option, or into a name the shell spells: what it leaves
  // cannot be read before it runs, so it is held, saying which ways go through.
  const after = refusalOf(await call($, { tool: 'Bash', command: `cd /w/slate && cp ${ROUND}/settled.html docs/design/slack-channel-picker.html` }))
  expect(after).toContain(SKIP_QUESTION)
  expect(after).toContain('could not read what this call leaves in docs/design/slack-channel-picker.html')
  expect(after).toContain('copied in whole by a cp alone')
  expect(refusalOf(await call($, { tool: 'Bash', command: `cp -R ${ROUND}/settled.html ${RECORD}` }))).toContain(SKIP_QUESTION)
  expect(refusalOf(await call($, { tool: 'Bash', command: `D=/w/slate/docs/design; cp ${ROUND}/settled.html $D/slack-channel-picker.html` }))).toContain(SKIP_QUESTION)
  expect(refusalOf(await call($, { tool: 'Bash', command: `printf x >> ${RECORD}` }))).toContain(SKIP_QUESTION)
  expect(w.sealChecks).toEqual([])
  // A script file run with the record as its argument is judged once it ran since #1593, below.
  expect(Object.keys(w.store)).toEqual([])
  expect(w.ran).toEqual([])
  // A check that cannot be run holds the file, never passes it.
  w.ctl.sealFails = true
  const unchecked = refusalOf(await call($, { tool: 'Write', file_path: RECORD, content: SETTLED_PAGE }))
  expect(unchecked).toContain(SKIP_QUESTION)
  expect(unchecked).toContain('docs/design/slack-channel-picker.html is a settled design exactly as make-settled.py wrote it could not be checked (')
  // A design_file.py older than #1524 runs, ignores --sealed and exits 0 saying nothing: no pass.
  w.ctl.sealFails = false
  w.ctl.sealSilent = true
  const silent = refusalOf(await call($, { tool: 'Write', file_path: RECORD, content: SETTLED_PAGE }))
  expect(silent).toContain(SKIP_QUESTION)
  expect(silent).toContain('design_file.py --sealed exited 0: with no message')
  expect(w.ran).toEqual([])
  expect(w.ran).toEqual([])
})

// #1586: measured live on 2026-10-23 by the #1524 builder, a script FILE run with a screen file named
// only as its argument (`python3 some/script.py <checkout>/app/page.tsx`, make-settled.py handed a page
// under docs/design) was not held on a branch with no answer for its issue: mod-kit's write reader
// read no write from a script file's arguments. What a script writes cannot be read before it runs, so
// a screen file it is handed is judged as a write of it, as an Edit of that file would be.
const GEN = (args: string) => ({ tool: 'Bash', command: `python3 /w/slate/scripts/gen.py ${args}` })

test('#1586: a script run handed a screen file as its argument is held, on a branch with no answer, saying why', withKit, async ($, on) => {
  const w = world($, on)
  for (const command of [
    'python3 /w/slate/scripts/gen.py /w/slate/app/page.tsx',
    'cd /w/slate && python3 scripts/gen.py app/globals.css',
    'bash /w/slate/scripts/fix.sh -v app/page.tsx',
    'node /w/slate/build.mjs --out=/w/slate/app/site.css',
    './scripts/fix app/page.tsx',
    'P=/w/slate/app/page.tsx; python3 scripts/gen.py "$P"',
  ]) {
    const why = refusalOf(await call($, { tool: 'Bash', command }))
    expect({ command, held: why.includes(SKIP_QUESTION) }).toEqual({ command, held: true })
    expect({ command, said: why.includes('which it is handed as an argument') }).toEqual({ command, said: true })
  }
  const why = refusalOf(await call($, GEN('/w/slate/app/page.tsx')))
  BOTH_WAYS(why)
  expect(why).toContain('app/page.tsx')
  expect(why).toContain('The design round guard cannot read what scripts/gen.py does with app/page.tsx, which it is handed as an argument, before it runs')
  expect(w.ran).toEqual([])
})

test('#1586: a script handed no screen file, a test, a file in no checkout, or on an issue Dan answered runs', withKit, async ($, on) => {
  const w = world($, on)
  for (const command of [
    'python3 /w/slate/scripts/gen.py /w/slate/data.json',
    'python3 /w/slate/scripts/gen.py /w/slate/app/page.test.tsx',
    `python3 ~/.claude/skills/design-rounds/make-switcher.py ${ROUND}/spec.json ${ROUND}/switcher.html`,
    'python3 /w/slate/scripts/fetch.py https://example.com/page.html',
    'bash /w/slate/payload/hooks/run-all-tests.sh',
  ])
    expect({ command, why: refusalOf(await call($, { tool: 'Bash', command })) }).toEqual({ command, why: '' })
  expect(w.ran.length).toBe(5)
  w.store['record:/w/slate|issue:978'] = { kind: 'settled', at: 1, label: 'issue #978 in slate', reading: ISSUE_READING }
  expect(refusalOf(await call($, GEN('/w/slate/app/page.tsx')))).toBe('')
  expect(w.ran.length).toBe(6)
})

// #2847: on 2026-11-12 the #2845 builder ran python3 on scripts kept in its notes folder that opened
// and rewrote the design round guard's own rules.ts, named only inside their code (`p = '<path>'`,
// `open(p, 'w').write(s)`), four times, and none was read: a script file was judged only by the files
// it is handed as arguments (#1586). Each python or node script file a command runs is now read as
// mod-kit reads inline code, and each guarded file its own code writes is judged as a write of it.
const NOTES = '/w/notes/2845'
const REWRITE_KEYS = "p = '/w/slate/payload/mods/demo/hooks/keys.ts'\ns = open(p).read()\nopen(p, 'w').write(s + 'x')\n"

test('#2847: a script rewriting a mod hook file by a path in its own code is read, and a look change it made is undone and held', withKit, async ($, on) => {
  const w = world($, on, { files: { ...WITH_SCRATCH, [`${NOTES}/step1.py`]: REWRITE_KEYS } })
  w.ctl.shell = { [KEYS]: DRAWN_KEYS }
  const why = refusalOf(await call($, { tool: 'Bash', command: `python3 ${NOTES}/step1.py` }))
  expect(why).toContain('was undone')
  expect(w.files[KEYS]).toBe(KEYS_TEXT)
  // A script whose writes are not all named, naming the hook file relatively in the folder it runs in.
  w.files[`${NOTES}/step2.py`] = "import subprocess\nsubprocess.run(['true'])\np = 'payload/mods/demo/hooks/keys.ts'\nopen(p, 'w').write(open(p).read() + 'x')\n"
  expect(refusalOf(await call($, { tool: 'Bash', command: `cd /w/slate && python3 ${NOTES}/step2.py` }))).toContain('was undone')
  expect(w.files[KEYS]).toBe(KEYS_TEXT)
})

test('#2847: a python or node script writing a screen file its own code names is held before it runs, saying why', withKit, async ($, on) => {
  const w = world($, on, {
    files: {
      [`${NOTES}/gen.py`]: "open('/w/slate/app/page.tsx', 'w').write('<main/>')\n",
      [`${NOTES}/gen.mjs`]: "import { writeFileSync } from 'node:fs'\nwriteFileSync('/w/slate/app/page.tsx', '<main/>')\n",
      '/w/slate/scripts/edit.py': "#!/usr/bin/env python3\nopen('app/globals.css', 'w').write('body {}')\n",
      // Its writes not all named (it runs a process), a screen file named from the top of the disk.
      [`${NOTES}/build.py`]: "import subprocess\nsubprocess.run(['true'])\nopen('/w/slate/app/page.tsx', 'w').write('<main/>')\n",
    },
  })
  for (const command of [`python3 ${NOTES}/gen.py`, `node ${NOTES}/gen.mjs`, 'cd /w/slate && ./scripts/edit.py', `cd ${NOTES} && python3 gen.py --dry`, `python3 ${NOTES}/build.py`]) {
    const why = refusalOf(await call($, { tool: 'Bash', command }))
    expect({ command, held: why.includes(SKIP_QUESTION), said: why.includes('which its own code names') }).toEqual({ command, held: true, said: true })
  }
  expect(refusalOf(await call($, { tool: 'Bash', command: `python3 ${NOTES}/gen.py` }))).toContain(
    `The design round guard cannot read what ${NOTES}/gen.py writes to app/page.tsx, which its own code names, before it runs`,
  )
  expect(w.ran).toEqual([])
})

// Lessons review of #3144: a script whose folder a variable names is placed by the command's own
// assignment of it, read leniently (shellVarPath), since one it cannot place is not read at all. A
// stricter reading there, as spelledThrough's, let these run unasked.
test('#3144: a script placed through a variable the command sets, however it sets it, is still read and held', withKit, async ($, on) => {
  const w = world($, on, { files: { [`${NOTES}/gen.py`]: "open('/w/slate/app/page.tsx', 'w').write('<main/>')\n" } })
  for (const command of [
    `N=${NOTES}; python3 $N/gen.py`,
    `true && N=${NOTES}; python3 $N/gen.py`,
    `N=${NOTES}; export N; python3 $N/gen.py`,
  ])
    expect({ command, held: refusalOf(await call($, { tool: 'Bash', command })).includes(SKIP_QUESTION) }).toEqual({ command, held: true })
  expect(w.ran).toEqual([])
})

test('#2847: a script writing only files the guard does not judge, only reading a screen file, or leaving a mod hook file as it was runs', withKit, async ($, on) => {
  const w = world($, on, {
    files: {
      ...WITH_SCRATCH,
      [`${NOTES}/data.py`]: "import json\njson.dump({}, open('/w/slate/data.json', 'w'))\n",
      [`${NOTES}/read.py`]: "print(open('/w/slate/app/page.tsx').read())\n",
      [`${NOTES}/count.py`]: "src = open('/w/slate/app/page.tsx').read()\nopen('/w/slate/notes.txt', 'w').write(str(len(src)))\n",
      [`${NOTES}/test.py`]: "open('/w/slate/app/page.test.tsx', 'w').write('x')\n",
      [`${NOTES}/away.mjs`]: "import { writeFileSync } from 'node:fs'\nwriteFileSync('/tmp/page.tsx', 'x')\n",
      [`${NOTES}/keys.py`]: REWRITE_KEYS,
      [`${NOTES}/gen.py`]: "open('/w/slate/app/page.tsx', 'w').write('<main/>')\n",
    },
  })
  // A script whose writes are not all named (it runs a process) passes a look changing file it names
  // only relatively, as make-switcher.py's usage text names `<out.html>`: over 14 days of this Mac's
  // commands every such name was usage, a docstring or a scratch repository's fixture.
  w.files[`${NOTES}/usage.py`] = '"""Usage: python3 usage.py <spec.json> <out.html>, styles from screen.css."""\nimport subprocess, sys\nsubprocess.run(["make", sys.argv[1]])\n'
  const commands = ['data.py', 'read.py', 'count.py', 'test.py', 'keys.py'].map(s => `python3 ${NOTES}/${s}`).concat(`node ${NOTES}/away.mjs`, 'python3 /w/notes/none.py', `cd /w/slate && python3 ${NOTES}/usage.py`)
  for (const command of commands) expect({ command, why: refusalOf(await call($, { tool: 'Bash', command })) }).toEqual({ command, why: '' })
  expect(w.ran.length).toBe(commands.length)
  expect(w.files[KEYS]).toBe(KEYS_TEXT)
  // On an issue Dan answered, a script writing a screen file runs as any write there does.
  w.store['record:/w/slate|issue:978'] = { kind: 'settled', at: 1, label: 'issue #978 in slate', reading: ISSUE_READING }
  expect(refusalOf(await call($, { tool: 'Bash', command: `python3 ${NOTES}/gen.py` }))).toBe('')
})

test('#2847: a script whose own code names a screen file where it cannot be followed, or that cannot be read, is held as could not check', withKit, async ($, on) => {
  const w = world($, on, { files: { [`${NOTES}/rel.py`]: "open('app/page.tsx', 'w').write('<main/>')\n", [`${NOTES}/locked.py`]: 'UNREADABLE' } })
  const unplaced = refusalOf(await call($, { tool: 'Bash', command: `cd "$X" && python3 ${NOTES}/rel.py` }))
  expect(unplaced).toContain('Blocked')
  expect(unplaced).toContain(`${NOTES}/rel.py names app/page.tsx in its own code, and where that file is could not be followed`)
  const locked = refusalOf(await call($, { tool: 'Bash', command: `python3 ${NOTES}/locked.py` }))
  expect(locked).toContain('Blocked')
  expect(locked).toContain(`${NOTES}/locked.py could not be read for the files its own code writes`)
  expect(w.ran).toEqual([])
})

// #2847 (folded in, Dan 2026-11-12): a write the guard could not follow was refused saying it "could
// not tell which issue or branch it belongs to", the words of a different cause (L11). Each such
// cause now says it could not check the call and why, and asks for the file named where it can be
// read; only a checkout the disk cannot answer for, or an issue or branch that cannot be told, keeps
// the issue or branch sentence.
const UNFOLLOWED = 'the design round guard could not check'
test('#2847: a write the guard could not follow is refused for that, never as an issue or branch it could not tell', withKit, async ($, on) => {
  const w = world($, on, { files: { '/w/slate/docs/notes/a.md': 'notes\n', [`${NOTES}/rel.py`]: "open('app/page.tsx', 'w').write('<main/>')\n", [`${NOTES}/locked.py`]: 'UNREADABLE' } })
  w.ctl.lsFilesFails = true
  const causes: [string, string][] = [
    // A folder whose files git cannot list (#2395).
    ["cd /w/slate && find docs/notes -type f -exec sed -i '' 's/a/b/' {} +", 'cannot be listed'],
    // A destination named by a pattern, a variable's value or a command's output.
    ['python3 scripts/gen.py "$TARGET"', "a shell variable's value"],
    ['npx prettier --write $(git ls-files src)', "a command's output"],
    // A script whose code names a file where it cannot be placed, and one that cannot be read (#2847).
    [`cd "$X" && python3 ${NOTES}/rel.py`, 'where that file is could not be followed'],
    [`python3 ${NOTES}/locked.py`, 'could not be read for the files its own code writes'],
  ]
  for (const [command, cause] of causes) {
    const why = refusalOf(await call($, { tool: 'Bash', command }))
    expect({ command, cause: why.includes(cause), unfollowed: why.includes(UNFOLLOWED), branch: why.includes('could not tell which issue or branch') }).toEqual({ command, cause: true, unfollowed: true, branch: false })
  }
  expect(w.cards.every(c => !String(c.reason).includes('could not tell which issue or branch'))).toBe(true)
  // The issue or branch sentence stays for a checkout the disk cannot answer for.
  expect(refusalOf(await call($, { tool: 'Write', file_path: '/w/locked/x.css', content: '' }))).toContain('could not tell which issue or branch')
  expect(w.ran).toEqual([])
})

// #2855: four routes by which a script still changed a guarded file unread after #2847: a shell
// script's own commands (`bash x.sh` running sed -i on a mod hook file), a script named through a
// variable the command sets (`N=...; python3 "$N/step.py"`), a script the same command writes first
// from a heredoc (read as it stood on disk, or not at all where it was new), and a local module a
// script imports. Each is now read as #2847 reads a script file, and judged the same way.
const EDIT_KEYS_SH = `sed -i '' 's/steps/rows/' ${KEYS}\n`
const WRITE_PAGE_PY = "open('/w/slate/app/page.tsx', 'w').write('<main/>')\n"
const WRITE_DATA_PY = "import json\njson.dump({}, open('/w/slate/data.json', 'w'))\n"

test('#2855: a shell script whose own commands rewrite a mod hook file, or write a screen file, is held', withKit, async ($, on) => {
  const w = world($, on, { files: { ...WITH_SCRATCH, [`${NOTES}/edit.sh`]: EDIT_KEYS_SH, [`${NOTES}/page.sh`]: "printf '<main/>' > /w/slate/app/page.tsx\n", [`${NOTES}/outer.sh`]: `bash ${NOTES}/edit.sh\n` } })
  w.ctl.shell = { [KEYS]: DRAWN_KEYS }
  for (const command of [`bash ${NOTES}/edit.sh`, `cd ${NOTES} && ./edit.sh`, `source ${NOTES}/edit.sh`, `sh ${NOTES}/outer.sh`]) {
    expect({ command, undone: refusalOf(await call($, { tool: 'Bash', command })).includes('was undone') }).toEqual({ command, undone: true })
    expect(w.files[KEYS]).toBe(KEYS_TEXT)
  }
  const ran = w.ran.length
  for (const command of [`bash ${NOTES}/page.sh`, `cd /w/slate && bash ${NOTES}/page.sh`]) {
    const why = refusalOf(await call($, { tool: 'Bash', command }))
    expect({ command, held: why.includes(SKIP_QUESTION), said: why.includes(`cannot read what ${NOTES}/page.sh writes to app/page.tsx, which its own code names`) }).toEqual({ command, held: true, said: true })
  }
  expect(w.ran.length).toBe(ran)
})

test('#2855: a shell script writing only files the guard does not judge, a file named by a variable, or leaving a mod hook file as it was runs', withKit, async ($, on) => {
  const w = world($, on, {
    files: {
      ...WITH_SCRATCH,
      [`${NOTES}/notes.sh`]: "printf 'x' > /w/slate/notes.txt\nrm -f /w/slate/build/out.log\n",
      // A destination named by a variable the script's own text does not set to one value is not read:
      // its arguments are judged as #1586 judges them, and a fixture folder is no project's screen.
      [`${NOTES}/fixture.sh`]: 'T=$(mktemp -d)\nprintf x > "$T/app/page.tsx"\nfor f in "$@"; do cat "$f"; done\n',
      [`${NOTES}/edit.sh`]: EDIT_KEYS_SH,
    },
  })
  const commands = [`bash ${NOTES}/notes.sh`, `bash ${NOTES}/fixture.sh`, `bash ${NOTES}/edit.sh`, 'bash /w/notes/none.sh']
  for (const command of commands) expect({ command, why: refusalOf(await call($, { tool: 'Bash', command })) }).toEqual({ command, why: '' })
  expect(w.ran.length).toBe(commands.length)
  expect(w.files[KEYS]).toBe(KEYS_TEXT)
})

// #3036: a command mod-kit marks `unread` (eval, a command a value names, an alias) inside a shell
// script the call runs was judged by nothing: the script's writes are read from its commands' words,
// and an unread command's words are not what runs. `bash fix.sh`, with fix.sh holding the eval that
// #3021 holds when typed whole, ran unasked. It is judged as one typed whole is, by the look files
// its words name, each placed in the folder the script's command runs in.
test('#3036: an unread command inside a shell script the call runs is held on the look file its words name', withKit, async ($, on) => {
  const scripts: Record<string, string> = {
    'eval.sh': `eval "printf 'a{}' > /w/slate/app/site.css"\n`,
    'tool.sh': '$TOOL --write /w/slate/app/site.css\n',
    'alias.sh': `alias fix='sed -i "" s/a/b/ /w/slate/app/site.css'\nfix\n`,
    'builtin.sh': 'set -e\nbuiltin eval "cp /tmp/x /w/slate/app/site.css"\n',
    // A name placed by the folder the script's own cd puts the command in, and by the one it is run in.
    'cd.sh': 'cd /w/slate\neval "cp /tmp/x app/site.css"\n',
    'here.sh': `eval "printf 'a{}' > app/site.css"\n`,
    // And one in a script that script runs.
    'outer.sh': `bash ${NOTES}/eval.sh\n`,
    // One whose words name no look file passes, as one typed whole does.
    'agent.sh': 'eval "$(ssh-agent -s)"\n"$@"\nalias ll=\'ls -l\'\n$TOOL --version\n',
    'notes.sh': `eval "printf x > /w/slate/notes.txt"\n`,
  }
  const w = world($, on, { files: { ...WITH_SCRATCH, ...Object.fromEntries(Object.entries(scripts).map(([name, text]) => [`${NOTES}/${name}`, text])) } })
  const sh = (command: string) => call($, { tool: 'Bash', command })
  for (const command of [`bash ${NOTES}/eval.sh`, `bash ${NOTES}/tool.sh`, `zsh ${NOTES}/alias.sh`, `bash ${NOTES}/builtin.sh`, `bash ${NOTES}/cd.sh`, `bash ${NOTES}/here.sh`, `source ${NOTES}/eval.sh`, `cd ${NOTES} && ./eval.sh`, `sh ${NOTES}/outer.sh`])
    expect({ command, held: refusalOf(await sh(command)) !== '' }).toEqual({ command, held: true })
  expect(w.ran).toEqual([])
  // Run where the folder cannot be followed, the name it would write there is held as could not check.
  expect(refusalOf(await sh(`cd "$SOMEWHERE" && bash ${NOTES}/here.sh`))).toContain('could not')
  expect(w.ran).toEqual([])
  const passes = [`bash ${NOTES}/agent.sh`, `bash ${NOTES}/notes.sh`]
  for (const command of passes) expect({ command, refusal: refusalOf(await sh(command)) }).toEqual({ command, refusal: '' })
  expect(w.ran.length).toBe(passes.length)
})

// #3416: #3323's rule stopped at a script's edge. Typed whole, `prettier --write app/page.tsx` was
// held as a program the write reader does not know handed a screen file; the same line inside a
// script the call runs was judged by nothing, since a script's text was read only for the files its
// commands write by the reader's own tables. Each file a shell script's own text hands such a
// program, by a path the reader places, is now judged as a write of it, as the line typed whole is,
// and the refusal names the script, the program and what to do.
test('#3416: a shell script whose own text hands a screen file to a program the write reader does not know is held, naming the script and the program', withKit, async ($, on) => {
  const scripts: Record<string, string> = {
    'fmt.sh': 'set -e\nprettier --write /w/slate/app/page.tsx\n',
    // Through a variable the script sets to one value, and by a name placed where the script moves to.
    'var.sh': 'PAGE=/w/slate/app/page.tsx\nmystery "$PAGE"\n',
    'cd.sh': 'cd /w/slate\nmystery app/globals.css\n',
    'here.sh': 'mystery app/globals.css\n',
    // `[[` only reads (#3602), so what holds this one is the program its test lets run.
    'test.sh': '[[ -f /w/slate/app/page.tsx ]] && mystery /w/slate/app/page.tsx\n',
    // A program that only reads, in a form of it that runs a program.
    'pre.sh': 'rg --pre ./tool x /w/slate/app/page.tsx\n',
    // In a script that script runs, and in a file it reads in.
    'outer.sh': `bash ${NOTES}/fmt.sh\n`,
    'sources.sh': `source ${NOTES}/fmt.sh\n`,
    'hook.sh': `mystery ${KEYS}\n`,
  }
  const w = world($, on, { files: { ...WITH_SCRATCH, ...Object.fromEntries(Object.entries(scripts).map(([name, text]) => [`${NOTES}/${name}`, text])) } })
  const sh = (command: string) => call($, { tool: 'Bash', command })
  for (const command of [
    `bash ${NOTES}/fmt.sh`,
    `bash ${NOTES}/var.sh`,
    `bash ${NOTES}/cd.sh`,
    `cd /w/slate && bash ${NOTES}/here.sh`,
    `bash ${NOTES}/test.sh`,
    `bash ${NOTES}/pre.sh`,
    `sh ${NOTES}/outer.sh`,
    `bash ${NOTES}/sources.sh`,
    `source ${NOTES}/fmt.sh`,
    `cd ${NOTES} && ./fmt.sh`,
  ])
    expect({ command, held: refusalOf(await sh(command)).includes(SKIP_QUESTION) }).toEqual({ command, held: true })
  const why = refusalOf(await sh(`bash ${NOTES}/fmt.sh`))
  BOTH_WAYS(why)
  expect(why).toContain(`The design round guard judged app/page.tsx, which ${NOTES}/fmt.sh hands prettier, as a write of that file: prettier is a program the mods do not know, so what it does with a file it is handed cannot be read before it runs.`)
  expect(why).toContain('If prettier only reads too, ask Dan to add it to that list: only he may.')
  // Never the sentence for a file the script's own commands write, nor the one for its argument.
  expect(why).not.toContain('which its own code names')
  expect(why).not.toContain('which it is handed as an argument')
  expect(refusalOf(await sh(`bash ${NOTES}/pre.sh`))).toContain(`which ${NOTES}/pre.sh hands rg, as a write of that file: rg with --pre runs a program on each file. Without --pre, rg only reads.`)
  // Run where the folder cannot be followed, the name it would hand over there is held as could not check.
  expect(refusalOf(await sh(`cd "$SOMEWHERE" && bash ${NOTES}/here.sh`))).toContain(`${NOTES}/here.sh names app/globals.css in its own code, and where that file is could not be followed`)
  expect(w.ran).toEqual([])
  // A mod hook file handed over so is judged once the command ran, as a shell write to it is: a
  // look change the program made is undone and held. One left as it was passes (the test below).
  w.ctl.shell = { [KEYS]: DRAWN_KEYS }
  expect(refusalOf(await sh(`bash ${NOTES}/hook.sh`))).toContain('was undone')
  expect(w.files[KEYS]).toBe(KEYS_TEXT)
})

test('#3416: a shell script handing a screen file only to programs on the list of those that only read, or an unknown one no screen file, runs as before', withKit, async ($, on) => {
  const scripts: Record<string, string> = {
    'reads.sh': 'cat /w/slate/app/page.tsx\ngrep -n main /w/slate/app/page.tsx | head -5\nwc -l /w/slate/app/globals.css\n[ -f /w/slate/app/page.tsx ] || exit 1\ntest -f /w/slate/app/page.tsx\nrg main /w/slate/app/page.tsx\njq . /w/slate/data.json\n',
    // Not on the list, and handed no look changing file: a number, a test file, a file of no look kind.
    'other.sh': 'sleep 2\ngh pr view 5\nmystery /w/slate/app/page.test.tsx\nmystery /w/slate/data.json\nexit 1\n',
    // How deep the reading goes is the script reading's own depth (rules.ts SHELL_DEPTH), kept: the
    // script the call runs and each script that one runs. A third is not opened by any rule here.
    'third.sh': `bash ${NOTES}/second.sh\n`,
    'second.sh': `bash ${NOTES}/first.sh\n`,
    'first.sh': 'prettier --write /w/slate/app/page.tsx\n',
    // A mod hook file the program leaves as it was: judged once the command ran, and passed.
    'hook.sh': `mystery ${KEYS}\n`,
  }
  const w = world($, on, { files: { ...WITH_SCRATCH, ...Object.fromEntries(Object.entries(scripts).map(([name, text]) => [`${NOTES}/${name}`, text])) } })
  const sh = (command: string) => call($, { tool: 'Bash', command })
  const commands = [`bash ${NOTES}/reads.sh`, `cd /w/slate && bash ${NOTES}/reads.sh`, `bash ${NOTES}/other.sh`, `source ${NOTES}/other.sh`, `bash ${NOTES}/third.sh`, `bash ${NOTES}/hook.sh`]
  for (const command of commands) expect({ command, why: refusalOf(await sh(command)) }).toEqual({ command, why: '' })
  expect(w.ran.length).toBe(commands.length)
  // The same third script one level nearer is read, and held.
  expect(refusalOf(await sh(`bash ${NOTES}/second.sh`))).toContain(SKIP_QUESTION)
  // An answer for the issue lets the unknown one through, as it does the line typed whole.
  w.store['record:/w/slate|issue:978'] = { kind: 'settled', at: 1, label: 'issue #978 in slate', reading: ISSUE_READING }
  expect(refusalOf(await sh(`bash ${NOTES}/first.sh`))).toBe('')
})

// #3416, Dan 2026-11-22 ("Build the exemption (Recommended)"): all 31 newly judged calls in the
// count were a test suite calling a helper its own text defines, with a label or a needle that
// ends in a screen file's name. Such a call is read as the helper's own commands with the call's
// words in place (rules.ts withoutOwnCalls), so one that only compares and prints runs unasked.
const OWN_CHECK = 'check() { if [[ "$2" == "ok" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 ($2)"; fi; }\n'
const OWN_SAYS = `says() { case "$ERR" in *"$2"*) check "$1" ok ;; *) check "$1" "stderr did not say '$2': \${ERR:0:400}" ;; esac; }\n`
test('#3416: a script calling a function its own text defines, which hands what it was handed to nothing the reader judges, runs as before', withKit, async ($, on) => {
  const scripts: Record<string, string> = {
    'suite.sh': `${OWN_CHECK}${OWN_SAYS}ERR=x\nsays "the refusal names /w/slate/app/page.tsx" "refused app/page.tsx"\ncheck "a write to /w/slate/app/globals.css is held" ok\n`,
    'fn.sh': 'function note {\n  [ -n "$1" ] || { echo "no file"; return 1; }\n  printf \'%s\\n\' "$1" | grep -c tsx\n}\nnote /w/slate/app/page.tsx\n',
    // Read in by another script, and with a file read in after the definition that leaves it alone.
    'lib.sh': 'helper() { echo "$1"; }\n',
    'after.sh': `note() { echo "$1"; }\n. ${NOTES}/lib.sh\nnote /w/slate/app/page.tsx\n`,
    'outer.sh': `bash ${NOTES}/suite.sh\n`,
    // A mod hook file the helper only prints.
    'hook.sh': `note() { echo "$1"; }\nnote ${KEYS}\n`,
  }
  const w = world($, on, { files: { ...WITH_SCRATCH, ...Object.fromEntries(Object.entries(scripts).map(([name, text]) => [`${NOTES}/${name}`, text])) } })
  const sh = (command: string) => call($, { tool: 'Bash', command })
  const commands = [`bash ${NOTES}/suite.sh`, `cd /w/slate && bash ${NOTES}/suite.sh`, `bash ${NOTES}/fn.sh`, `bash ${NOTES}/after.sh`, `sh ${NOTES}/outer.sh`, `source ${NOTES}/suite.sh`, `bash ${NOTES}/hook.sh`]
  for (const command of commands) expect({ command, why: refusalOf(await sh(command)) }).toEqual({ command, why: '' })
  expect(w.ran.length).toBe(commands.length)
})

// #3416, Dan 2026-11-22 ("Read the files a suite reads in (Recommended)"): the guard reads a file
// a suite reads in from beside it (rules.ts readInFile) and checks it as it checks the suite's own
// text, so a file read in after a helper no longer leaves the helper's calls held, and a helper
// that comes from such a file is read as its own commands with the call's words in place.
test('#3416: a suite that reads in a file beside it runs as before where the file hands the page to nothing judged, and is held where it does, is rewritten first, or cannot be read', withKit, async ($, on) => {
  const DIR = 'DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"\n'
  const scripts: Record<string, string> = {
    // The shape the count found six times: DIR set once as a command, and again in text the suite
    // writes into a fixture; the helper its own, a file read in under DIR after it.
    'gate.sh': `${DIR}${OWN_CHECK}${OWN_SAYS}top='DIR=/elsewhere'\nprintf '%s\\n' "$top" 'DIR=/x' > "$T/fixture.sh"\nERR=x\n. "$DIR/lib/settings.sh"\nsays "the refusal names /w/slate/app/page.tsx" "refused app/page.tsx"\n`,
    'lib/settings.sh': 'settings_file() { echo "$HOME/.claude/settings.json"; }\n',
    // A helper from the file read in, which only prints what it is handed.
    'helper.sh': `${DIR}. "$DIR/lib/fns.sh"\nlib_note /w/slate/app/page.tsx\n`,
    'plain.sh': `. ${NOTES}/lib/fns.sh\nlib_note /w/slate/app/page.tsx\n`,
    'lib/fns.sh': 'lib_note() { echo "$1"; }\nlib_fmt() { prettier --write "$1"; }\n',
    // Held: the file's helper hands the page on; the file defines the suite's helper again; the
    // suite writes the file before it reads it in; the file is not there; it is outside the folder.
    'hands.sh': `${DIR}. "$DIR/lib/fns.sh"\nlib_fmt /w/slate/app/page.tsx\n`,
    'again.sh': `${DIR}note() { echo "$1"; }\n. "$DIR/lib/redefines.sh"\nnote /w/slate/app/page.tsx\n`,
    'lib/redefines.sh': 'note() { mystery "$1"; }\n',
    'rewrites.sh': `${DIR}echo 'lib_note() { rm "$1"; }' > ${NOTES}/lib/fns.sh\n. "$DIR/lib/fns.sh"\nlib_note /w/slate/app/page.tsx\n`,
    'missing.sh': `${DIR}. "$DIR/lib/none.sh"\nlib_note /w/slate/app/page.tsx\n`,
    'outside.sh': '. /w/elsewhere/fns.sh\nlib_note /w/slate/app/page.tsx\n',
  }
  const w = world($, on, { files: { ...WITH_SCRATCH, '/w/elsewhere/fns.sh': scripts['lib/fns.sh'] as string, ...Object.fromEntries(Object.entries(scripts).map(([name, text]) => [`${NOTES}/${name}`, text])) } })
  const sh = (command: string) => call($, { tool: 'Bash', command })
  const cleared = [`bash ${NOTES}/gate.sh`, `bash ${NOTES}/helper.sh`, `bash ${NOTES}/plain.sh`]
  for (const command of cleared) expect({ command, why: refusalOf(await sh(command)) }).toEqual({ command, why: '' })
  expect(w.ran.length).toBe(cleared.length)
  for (const command of [
    ...['hands', 'again', 'rewrites', 'missing', 'outside'].map(name => `bash ${NOTES}/${name}.sh`),
    // The command itself writes the file before it runs the suite that reads it in.
    `echo 'lib_note() { rm "$1"; }' > ${NOTES}/lib/fns.sh; bash ${NOTES}/helper.sh`,
    `rm -rf ${NOTES}/lib && bash ${NOTES}/helper.sh`,
  ])
    expect({ command, held: refusalOf(await sh(command)).includes(SKIP_QUESTION) }).toEqual({ command, held: true })
  expect(w.ran.length).toBe(cleared.length)
  expect(refusalOf(await sh(`bash ${NOTES}/hands.sh`))).toContain(`${NOTES}/hands.sh hands lib_fmt, as a write of that file: lib_fmt is a program the mods do not know`)
})

test('#3416: a function of the script that hands on what it was handed, or that the text does not surely define, is still held as the direct call is', withKit, async ($, on) => {
  const scripts: Record<string, string> = {
    // A wrapper, by "$@", by "$1", through a variable, and through another function of the script.
    'wrap.sh': 'run() { someunknownprogram "$@"; }\nrun /w/slate/app/page.tsx\n',
    'one.sh': 'run() { prettier --write "$1"; }\ncd /w/slate\nrun app/page.tsx\n',
    'var.sh': 'run() { local f="$1"; prettier --write "$f"; }\nrun /w/slate/app/page.tsx\n',
    'two.sh': 'inner() { mystery "$1"; }\nrun() { inner "$1"; }\nrun /w/slate/app/page.tsx\n',
    // Its body writes the file itself.
    'writes.sh': 'run() { sed -i s/a/b/ "$1"; }\nrun /w/slate/app/page.tsx\n',
    // Defined after the call, only in a branch that may not run, unset, or defined twice.
    'late.sh': 'run /w/slate/app/page.tsx\nrun() { true; }\n',
    'branch.sh': 'if [ -n "$X" ]; then\n  run() { true; }\nfi\nrun /w/slate/app/page.tsx\n',
    'unset.sh': 'run() { true; }\nunset -f run\nrun /w/slate/app/page.tsx\n',
    'twice.sh': 'run() { true; }\nrun /w/slate/app/page.tsx\nrun() { mystery "$1"; }\n',
    // A function from a file the script reads in, and one a file read in afterwards defines again.
    'lib.sh': 'run() { mystery "$1"; }\n',
    'reads.sh': `. ${NOTES}/lib.sh\nrun /w/slate/app/page.tsx\n`,
    'again.sh': `run() { true; }\n. ${NOTES}/lib.sh\nrun /w/slate/app/page.tsx\n`,
    'hook.sh': `run() { mystery "$1"; }\nrun ${KEYS}\n`,
  }
  const w = world($, on, { files: { ...WITH_SCRATCH, ...Object.fromEntries(Object.entries(scripts).map(([name, text]) => [`${NOTES}/${name}`, text])) } })
  const sh = (command: string) => call($, { tool: 'Bash', command })
  for (const name of ['wrap', 'one', 'var', 'two', 'writes', 'late', 'branch', 'unset', 'twice', 'reads', 'again']) {
    const command = `bash ${NOTES}/${name}.sh`
    expect({ command, held: refusalOf(await sh(command)).includes(SKIP_QUESTION) }).toEqual({ command, held: true })
  }
  // Said as it was before: the script, the name it hands the file to, and that the mods do not know it.
  expect(refusalOf(await sh(`bash ${NOTES}/wrap.sh`))).toContain(`The design round guard judged app/page.tsx, which ${NOTES}/wrap.sh hands run, as a write of that file: run is a program the mods do not know`)
  expect(w.ran).toEqual([])
  // A mod hook file a wrapper hands on is judged once the command ran, and a look change is undone.
  w.ctl.shell = { [KEYS]: DRAWN_KEYS }
  expect(refusalOf(await sh(`bash ${NOTES}/hook.sh`))).toContain('was undone')
  expect(w.files[KEYS]).toBe(KEYS_TEXT)
})

// #3461: the reading that says which helpers stand at the top of a script writes a probe into its
// text at every place a definition, a read in command or an assignment is typed (rules.ts
// withoutOwnCalls). Written where it changed how the rest was read, it made a helper typed inside a
// function, which the shell defines only when that function is called, read as standing at the top,
// and the call below it, a run of a program named run, ran unasked.
test('#3461: a script whose text a probe would change is held where the helper it calls stands inside a function, and runs as before where it stands at the top', withKit, async ($, on) => {
  const NESTED = 'wrap () {\n  true\n  run() { true; }\n}\nrun /w/slate/app/page.tsx\n'
  const TOP = 'run() { true; }\nrun /w/slate/app/page.tsx\n'
  const LOAD = `load () {\n  true\n  . ${NOTES}/lib.sh\n}\nlib_note /w/slate/app/page.tsx\n`
  const held: Record<string, string> = {
    // The brace written in ends the heredoc, and its body is read as commands.
    'brace-heredoc.sh': `cat <<'}'\nb() { c; }; }\n}\n${NESTED}`,
    // The newline written in starts the heredoc's body there, and the `if` after it is read as text.
    'heredoc-line.sh': 'cat <<EOF; b() { :; }; if false; then\nbody\nEOF\n  run() { true; }\nfi\nrun /w/slate/app/page.tsx\n',
    // The words after an escaped separator read as a command of their own, a read in at the top.
    'escaped.sh': `echo \\; . ${NOTES}/lib.sh\n${LOAD}`,
    // A closing word the reader takes for a group's end closes the group the reading wrote around the script.
    'expansion.sh': `x=\${y%;}\n${NESTED}`,
    'replacement.sh': `echo \${list//;/ . y; fi }\n${LOAD}`,
    'brackets.sh': `[[ $a == x ||\n  fi == $a ]]\n${NESTED}`,
    'array.sh': `arr=(\nfunction b {\n}\n}\n)\n${NESTED}`,
    'arithmetic.sh': `((\nb() { c; }; }\n)) || true\n${NESTED}`,
    // The controls, held before as now: nothing above the function, and a probe in a quote.
    'nested.sh': NESTED,
    'quoted.sh': `x="one\nb() { c; }; }\n"\n${NESTED}`,
  }
  const cleared: Record<string, string> = {
    'top.sh': TOP,
    'quoted-top.sh': `x="one\nb() { c; }; }\n"\n${TOP}`,
    'fixture-top.sh': `cat > "$T/g.sh" <<'EOF'\nb() { c; }\n. lib.sh\nEOF\n${TOP}`,
    'reads-top.sh': `. ${NOTES}/lib.sh\nlib_note /w/slate/app/page.tsx\n`,
  }
  const scripts = { ...held, ...cleared, 'lib.sh': 'lib_note() { echo "$1"; }\n' }
  const w = world($, on, { files: { ...WITH_SCRATCH, ...Object.fromEntries(Object.entries(scripts).map(([name, text]) => [`${NOTES}/${name}`, text])) } })
  const sh = (command: string) => call($, { tool: 'Bash', command })
  const notHeld: string[] = []
  for (const name of Object.keys(held)) if (!refusalOf(await sh(`bash ${NOTES}/${name}`)).includes(SKIP_QUESTION)) notHeld.push(name)
  expect(notHeld).toEqual([])
  expect(w.ran).toEqual([])
  const notCleared: string[] = []
  for (const name of Object.keys(cleared)) if (refusalOf(await sh(`bash ${NOTES}/${name}`)) !== '') notCleared.push(name)
  expect(notCleared).toEqual([])
  expect(w.ran.length).toBe(Object.keys(cleared).length)
})

// #3460: a trap whose text the shell fills in (`trap "$LATER" DEBUG`) runs text nobody can read
// before then, and that text can define the helper's name again before the call. Measured in bash
// and zsh on 2026-11-23: with LATER holding a second definition of run, the call below ran that
// definition on DEBUG and on ERR, set before the helper's definition or after it. Until this, the
// call was read as the helper's typed body and ran unasked. A trap whose text is typed is read as
// the commands it runs, as it was: held where they define the name again, let be where they do not.
test('#3460: a trap whose text the shell fills in holds a call of a helper the script defines, on any signal, set before the definition or after', withKit, async ($, on) => {
  const RUN = 'run() { true; }\n'
  const CALL = 'run /w/slate/app/page.tsx\n'
  const SIGNALS = ['DEBUG', 'ERR', 'RETURN', 'EXIT']
  const scripts: Record<string, string> = {
    ...Object.fromEntries(SIGNALS.flatMap(sig => [[`before-${sig}.sh`, `trap "$LATER" ${sig}\n${RUN}${CALL}`], [`after-${sig}.sh`, `${RUN}trap "$LATER" ${sig}\n${CALL}`]])),
    // Typed: its text is read. One that defines the name again was held already and still is.
    'typed-defines.sh': `trap 'run() { mystery "$@"; }' DEBUG\n${RUN}${CALL}`,
    // Typed, and harmless: runs as before.
    'typed.sh': `T=$(mktemp -d)\ntrap 'rm -rf "$T"' EXIT\n${RUN}${CALL}`,
    'reset.sh': `trap - DEBUG\ntrap '' INT\n${RUN}${CALL}`,
  }
  const w = world($, on, { files: { ...WITH_SCRATCH, ...Object.fromEntries(Object.entries(scripts).map(([name, text]) => [`${NOTES}/${name}`, text])) } })
  const sh = (command: string) => call($, { tool: 'Bash', command })
  const cleared = [`bash ${NOTES}/typed.sh`, `bash ${NOTES}/reset.sh`]
  for (const command of cleared) expect({ command, why: refusalOf(await sh(command)) }).toEqual({ command, why: '' })
  expect(w.ran.length).toBe(cleared.length)
  // Every case is run, and each one that ran unasked is named, so one wrong case does not hide the rest.
  const unasked: string[] = []
  for (const name of [...SIGNALS.flatMap(sig => [`before-${sig}`, `after-${sig}`]), 'typed-defines']) {
    if (!refusalOf(await sh(`bash ${NOTES}/${name}.sh`)).includes(SKIP_QUESTION)) unasked.push(name)
  }
  expect(unasked).toEqual([])
  expect(w.ran.length).toBe(cleared.length)
  // Said as any other call of a program the reader does not know is.
  expect(refusalOf(await sh(`bash ${NOTES}/before-DEBUG.sh`))).toContain(`The design round guard judged app/page.tsx, which ${NOTES}/before-DEBUG.sh hands run, as a write of that file: run is a program the mods do not know`)
})

// #3602: on 2026-11-24 and 2026-11-25 the guard refused nine plain runs of four of this
// repository's suites, each for a command the suite hands one of its own helpers as text, to be
// judged by the gate under test and never run. Every one holds a `$(` the shell hands on as written
// (after a backslash, or in single quotes) with a pipe inside it. mod-kit's reader gives such a
// word as the one name it spells and marks it `unexpanded`; the guard dropped that mark at a
// script's edge, read the `$(` as a command substitution, and held the word as a name a command's
// output fills in, which may be any screen file. The lines below are cut from those suites as
// written on 2026-11-25: the helper each line calls, and the lines the refusals named.
const PUBLISH_3602 = [
  "run(){   # $1 = the command; output in out, exit code in rc, the decision in decision",
  "  # RUN_DIR, when set, is the directory the session runs the command from (the checkout otherwise).",
  "  local payload dir=\"${RUN_DIR:-$CO}\"",
  "  payload=\"$(jq -nc --arg c \"$1\" --arg d \"$dir\" '{hook_event_name:\"PreToolUse\",tool_name:\"Bash\",tool_input:{command:$c},cwd:$d}')\"",
  "  : > \"$CALLS\"",
  "  out=\"$(cd \"$dir\" && printf '%s' \"$payload\" | PATH=\"$BIN:$PATH\" HOME=\"$HOMEDIR\" FAKE_CALLS=\"$CALLS\" FAKE_LIST=\"$LIST\" \\",
  "    FAKE_VIS=\"$VIS\" WORK_NAMES_EXTRA_HASHES=\"$FAKE_HASH,$WORD_HASH\" WORK_NAMES_PROJECT_LIST=\"$PROJECTS\" \\",
  "    HOOK_TESTS_RUNNING=1 WORK_NAMES_PROJECT_HASHES=\"$PROJ_HASHES\" WN_SHELL_SNAPSHOTS=\"$SNAPS\" bash \"$GATE\" 2>&1)\"; rc=$?",
  "  decision=\"$(printf '%s' \"$out\" | jq -r '.hookSpecificOutput.permissionDecision // empty' 2>/dev/null)\"",
  "}",
  "run \"gh issue create --repo danwright-test/public-notes --title \\\"\\$(pwd | tr a-z A-Z)\\\" --body x\"",
].join('\n')
const SHAPES_3602 = [
  "RUN_IN=\"$T\"",
  "run_here() { run_raw \"$(payload Bash \"$(bash_input \"$1\")\" \"$RUN_IN\")\"; }",
  "run_here 'bash -c \"echo \\$(sort ok.sh | bash)\"'",
].join('\n')
const LOADERS_3602 = [
  "run_pg() { run_raw \"$(payload Bash \"$(bash_input \"$1\")\" \"${2:-$PG}\")\"; }",
  "run_pg \"perl -ne print \\\"\\$(printf 'bash post.sh|')\\\"\"",
  "run_pg \"perl -ne print \\\"\\$NOPE_2912\\\" \\\"\\$(printf 'bash post.sh|')\\\"\"",
  "run_pg \"perl -ne print \\\"\\$NOPE_2912/\\$(printf 'bash post.sh|')\\\"\"",
  "run_pg \"perl -ae print \\\"\\$(printf 'bash post.sh|')\\\"\"",
  "run_pg \"perl -F, -e print \\\"\\$(printf 'bash post.sh|')\\\"\"",
  "run_pg \"perl -0777ne print \\\"\\$(printf 'bash post.sh|')\\\"\"",
  "run_pg \"perl -00pe print \\\"\\$(printf 'bash post.sh|')\\\"\"",
  "run_pg \"perl -0x1Fne print \\\"\\$(printf 'bash post.sh|')\\\"\"",
].join('\n')
const DBWRITE_3602 = [
  "expect_bash() { expect \"Bash [$3]: $1\" \"$2\" \"$(bash_payload \"$3\")\"; }  # <label> <want> <command>",
  "expect_bash \"eval of what a read only client command prints\" none 'eval \"$(supabase status -o env | grep API_URL)\"'",
].join('\n')
const HOOKS_3602 = '/w/slate/payload/hooks'
const textStillRead = (command: string) => command.replace(/\bbash (?=\S*test-)/g, 'timeout 600 bash ')
test('#3602: a suite handing its own helper a command as text, whose $( ) the shell hands on as written, runs unasked, run plainly and where its text is still read (behind timeout)', withKit, async ($, on) => {
  const suites: Record<string, string> = {
    'test-work-names-publish.sh': `${PUBLISH_3602}\n`,
    'test-slack-drafts-unread-shapes.sh': `${SHAPES_3602}\n`,
    'test-slack-drafts-code-loaders.sh': `${LOADERS_3602}\n`,
    'test-db-write-ask.sh': `${DBWRITE_3602}\n`,
  }
  const w = world($, on, { files: { ...WITH_SCRATCH, ...Object.fromEntries(Object.entries(suites).map(([name, text]) => [`${HOOKS_3602}/${name}`, text])) } })
  const sh = (command: string) => call($, { tool: 'Bash', command })
  const commands = [
    ...Object.keys(suites).map(name => `bash payload/hooks/${name}`),
    `bash ${HOOKS_3602}/test-slack-drafts-unread-shapes.sh > ${SCRATCH}/suite.txt 2>&1; echo "exit $?"`,
    // The four in one command, in the form the first refused call ran them.
    `cd /w/slate && ${Object.keys(suites).map(name => `bash payload/hooks/${name} 2>&1 | cut -c1-300 | grep -E "^FAIL|SUITE-RESULT"`).join('; ')}`,
  ].flatMap(command => [command, textStillRead(command)])
  for (const command of commands) expect({ command, why: refusalOf(await sh(command)) }).toEqual({ command, why: '' })
  expect(w.ran.length).toBe(commands.length)
})

// The controls beside it: the same reading still holds every word that spells a screen file and a
// suite that writes one. The same words typed whole on a command line were left held by that
// change and are read by the mark since #3620, in the tests below.
test('#3602: a word a script hands on as written is still held where it spells a screen file, beside one, and in a script that writes one', withKit, async ($, on) => {
  const scripts: Record<string, string> = {
    // The text the helper is handed ends in a screen file's name.
    'spells.sh': "run_here 'cat \\$(a | b) > app/page.tsx'\n",
    // A group, read as each name it can spell, with a `$` the shell hands on as written.
    'group.sh': "mystery '/w/slate/app/(page|site)$.css'\n",
    'escaped.sh': 'mystery "/w/slate/app/\\$(a|b).css"\n',
    // The text is no file, and the screen file handed over beside it is still one.
    'beside.sh': "mystery 'say $(a | b)' /w/slate/app/page.tsx\n",
    // The suite's own lines, in a script that also writes a stylesheet.
    'writes.sh': `${PUBLISH_3602}\nprintf 'a{}' > /w/slate/app/globals.css\n`,
  }
  const w = world($, on, { files: { ...WITH_SCRATCH, ...Object.fromEntries(Object.entries(scripts).map(([name, text]) => [`${HOOKS_3602}/${name}`, text])) } })
  const sh = (command: string) => call($, { tool: 'Bash', command })
  for (const name of Object.keys(scripts)) {
    const command = `bash payload/hooks/${name}`
    expect({ command, held: refusalOf(await sh(command)).includes(SKIP_QUESTION) }).toEqual({ command, held: true })
  }
  const beside = refusalOf(await sh('bash payload/hooks/beside.sh'))
  expect(beside).toContain('app/page.tsx')
  expect(beside).not.toContain('say $(a | b)')
  expect(refusalOf(await sh('bash payload/hooks/writes.sh'))).not.toContain('gh issue create')
  expect(w.ran).toEqual([])
})

// #3620: the same word typed whole on a command line was still held. A program is handed an
// argument whose every `$` and backtick the shell hands on as written (after a backslash, or in
// single quotes), holding a parenthesis with a bar inside it. mod-kit's reader gives the word as
// the one name it spells and marks it `unexpanded`; the guard read that mark only for a script's
// own text (#3602), so here it took the parenthesis for a group pattern and the `$(` for a
// command's output, and held the word as a name that may be any screen file. The mark is now read
// on a command line too, whichever kind of run is handed the word: a program the reader does not
// know, a script file, or a tool.
const TYPED_3620 = [
  'mystery "x \\$(a | b) y"',
  'run "gh issue create --repo danwright-test/public-notes --title \\"\\$(pwd | tr a-z A-Z)\\" --body x"',
  "mystery 'x $(a | b) y'",
  'mystery "x \\`a | b\\` (c|d)"',
  'mystery x\\$\\(a\\|b\\)y',
  'timeout 5 mystery "x \\$(a | b) y"',
  'python3 tools/gen.py "x \\$(a | b) y"',
  'npx sometool "x \\$(a | b) y"',
]
const FILES_3620 = { ...WITH_SCRATCH, '/w/slate/tools/gen.py': 'print(1)\n', [`${HOOKS_3602}/shapes.sh`]: `${SHAPES_3602}\n` }
test('#3620: a word typed whole on a command line that the shell hands on as written is read as the name it spells, and runs unasked', withKit, async ($, on) => {
  const w = world($, on, { files: FILES_3620 })
  const sh = (command: string) => call($, { tool: 'Bash', command })
  // The last is the script text #3602 fixed, which must pass as it did.
  const commands = [...TYPED_3620, 'bash payload/hooks/shapes.sh']
  for (const command of commands) expect({ command, why: refusalOf(await sh(command)) }).toEqual({ command, why: '' })
  expect(w.ran.length).toBe(commands.length)
})

// The controls: everything below was held before the mark was read here and is held after.
test('#3620: such a word typed whole is still held where it spells or names a screen file, beside one, where its substitution really runs, and where the mark cannot be read', withKit, async ($, on) => {
  const w = world($, on, { files: FILES_3620 })
  const sh = (command: string) => call($, { tool: 'Bash', command })
  const held = async (command: string, note = '') => expect({ command, note, held: refusalOf(await sh(command)) !== '' }).toEqual({ command, note, held: true })
  // It spells a screen file: its last part, read as each name its group can spell, is one.
  for (const command of ['mystery "/w/slate/app/\\$(a|b).css"', 'mystery "x \\$(a | b).css"', 'mystery "echo \\$(cat a.txt | tee page.css)"']) await held(command)
  // It names a screen file anywhere in its text. A program that runs what it is handed as a
  // command (a remote shell, a helper that evaluates its argument) would write that file, so on a
  // command line such a word is judged as it was before the mark was read.
  for (const command of ['mystery "cp x app/page.css; echo y/\\$(a|b)"', 'mystery "tee app/page.css < x; echo \\$(a|b)"', 'mystery "fix page.tsx \\$(a|b)"']) await held(command)
  // A screen file beside it is still one, and is the only file the refusal names.
  for (const command of ["mystery 'say $(a | b)' /w/slate/app/page.tsx", 'mystery "x \\$(a | b) y" > app/page.css', 'mystery "x \\$(a | b) y" --out=app/page.css']) await held(command)
  const beside = refusalOf(await sh("mystery 'say $(a | b)' /w/slate/app/page.tsx"))
  expect(beside).toContain('app/page.tsx')
  expect(beside).not.toContain('say $(a | b)')
  // A substitution with no backslash before it really runs, so the reader puts no mark on the
  // word, and a script file or a tool handed it is held as handed a command's output.
  for (const command of ['python3 tools/gen.py "$(a | b)"', 'python3 tools/gen.py "x $(a | b) y"', 'npx sometool "x $(a | b) y"']) {
    await held(command)
    expect(refusalOf(await sh(command))).toContain("its name is a command's output")
  }
  // The mark taken off the word, or anything but the reader's own `true` in its place: the guard
  // cannot tell that the shell hands the word on as written, so it holds every one of the words
  // the test above lets run.
  for (const mark of [undefined, 'yes', 'true', 1, {}, null, false]) {
    w.ctl.reading = r => ({
      ...r,
      runs: r.runs?.map(run => ({
        ...run,
        args: run.args.map(a => {
          const { unexpanded: _, ...rest } = a
          return mark === undefined ? rest : { ...rest, unexpanded: mark }
        }),
      })),
    })
    for (const command of TYPED_3620) await held(command, `mark ${JSON.stringify(mark)}`)
  }
  expect(w.ran).toEqual([])
})

test('#2855: a script named through a variable the command sets is read, and since #5755 one a loop names by a word written out is too', withKit, async ($, on) => {
  const w = world($, on, { files: { ...WITH_SCRATCH, [`${NOTES}/gen.py`]: WRITE_PAGE_PY, [`${NOTES}/keys.py`]: REWRITE_KEYS, [`${NOTES}/data.py`]: WRITE_DATA_PY } })
  for (const command of [`N=${NOTES}; python3 "$N/gen.py"`, `N=${NOTES} && python3 "\${N}/gen.py" --dry`, `export N=${NOTES}\npython3 "$N/gen.py"`]) {
    const why = refusalOf(await call($, { tool: 'Bash', command }))
    expect({ command, held: why.includes(SKIP_QUESTION), said: why.includes('which its own code names') }).toEqual({ command, held: true, said: true })
  }
  expect(w.ran).toEqual([])
  w.ctl.shell = { [KEYS]: DRAWN_KEYS }
  expect(refusalOf(await call($, { tool: 'Bash', command: `N=${NOTES}; python3 "$N/keys.py"` }))).toContain('was undone')
  expect(w.files[KEYS]).toBe(KEYS_TEXT)
  w.ctl.shell = {}
  const looped = `for d in ${NOTES}; do python3 "$d/gen.py"; done`
  expect({ command: looped, held: refusalOf(await call($, { tool: 'Bash', command: looped })).includes(SKIP_QUESTION) }).toEqual({ command: looped, held: true })
  const commands = [`N=${NOTES}; python3 "$N/data.py"`, `for d in ${NOTES}; do python3 "$d/data.py"; done`, `for d in $(ls ${NOTES}); do python3 "$d/gen.py"; done`]
  for (const command of commands) expect({ command, why: refusalOf(await call($, { tool: 'Bash', command })) }).toEqual({ command, why: '' })
})

// #3214: `python3 $N/gen.py`, gen.py writing app/page.tsx and nothing in the command setting N, ran
// unasked: the guard could not find the script, so it never read what it writes, and #2855 had left a
// variable only the environment holds out as one it could not judge precisely. A script the guard
// cannot find it cannot read, so it is held as could not check, as a script it cannot open is. Over
// the 14 days to 2026-11-18 one of this Mac's 63,461 recorded Bash calls ran a script so.
test('#3214: a script run through a variable the command never sets is held as could not check; one the command places, or names outright, is read as before', withKit, async ($, on) => {
  const w = world($, on, { files: { ...WITH_SCRATCH, [`${NOTES}/gen.py`]: WRITE_PAGE_PY, [`${NOTES}/data.py`]: WRITE_DATA_PY, [`${NOTES}/run.sh`]: 'python3 "$TOOLS/gen.py"\n' } })
  for (const [command, v] of [
    ['python3 $N/gen.py', 'N'],
    ['python3 "$UNSET_DIR/gen.py"', 'UNSET_DIR'],
    ['cd /w/slate && node "${N}/gen.mjs" --dry', 'N'],
    ['bash $SCRIPT', 'SCRIPT'],
    [`D=${NOTES}; python3 $D/$NAME.py`, 'NAME'],
    // What it writes is not known either way, so one that would write only data is held the same.
    ['python3 $N/data.py', 'N'],
  ] as [string, string][]) {
    const why = refusalOf(await call($, { tool: 'Bash', command }))
    expect({ command, held: why.includes('the design round guard could not check where this call writes'), said: why.includes(`the command never sets ${v}, so where the script is could not be followed`) }).toEqual({ command, held: true, said: true })
    expect(why).not.toContain('could not tell which issue or branch')
  }
  expect(w.ran).toEqual([])
  // Not held: a folder the command sets to one literal, and a script named outright, each read and
  // found to write data only. Nor, as before, one a shell script the command runs names through a
  // variable its own text never sets (run.sh), which a file it sources or what runs it may set.
  const passes = [`N=${NOTES}; python3 $N/data.py`, `N=${NOTES} && python3 "\${N}/data.py"`, `python3 ${NOTES}/data.py`, `cd ${NOTES} && python3 data.py`, `python3 $HOME/none.py`, `bash ${NOTES}/run.sh`]
  for (const command of passes) expect({ command, why: refusalOf(await call($, { tool: 'Bash', command })) }).toEqual({ command, why: '' })
  expect(w.ran.length).toBe(passes.length)
  // And one the command places is still held for the screen file its own code names.
  expect(refusalOf(await call($, { tool: 'Bash', command: `N=${NOTES}; python3 $N/gen.py` }))).toContain('which its own code names')
})

// #3214: the read only query #3144 let run names its script outright and spells only an argument
// through a variable, so the hold on a script the guard cannot find leaves it alone.
test('#3214: the read only query from #3144, its script named outright, still runs', withKit, async ($, on) => {
  const w = world($, on, { cwd: '/w/slate' })
  const CLI = '/opt/homebrew/Cellar/db-cli/3.27.0/libexec/bin/python -m db.cli._app sql -c c'
  const passes = [`T=db.sc.tbl; ${CLI} -q "select count(*) as n from $T; select * from $T limit 8"`, 'T=db.sc.tbl; python3 scripts/q.py "select count(*) from $T"', 'T=db.sc.tbl; ./scripts/q.py "select count(*) from $T"']
  for (const command of passes) expect({ command, why: refusalOf(await call($, { tool: 'Bash', command })) }).toEqual({ command, why: '' })
  expect(w.ran.length).toBe(passes.length)
})

test('#2855: a script the same command writes from a heredoc is read as the text it writes', withKit, async ($, on) => {
  // fresh.py is not on disk before the command; stale.py is, writing a screen file, and the command replaces it.
  const w = world($, on, { files: { ...WITH_SCRATCH, [`${NOTES}/stale.py`]: WRITE_PAGE_PY } })
  const heredoc = (file: string, text: string, run: string) => `cat > ${NOTES}/${file} <<'EOF'\n${text}EOF\n${run} ${NOTES}/${file}`
  for (const command of [heredoc('fresh.py', WRITE_PAGE_PY, 'python3'), heredoc('fresh.sh', "printf x > /w/slate/app/page.tsx\n", 'bash'), `cd ${NOTES} && cat <<'EOF' > fresh.mjs\nimport { writeFileSync } from 'node:fs'\nwriteFileSync('/w/slate/app/page.tsx', 'x')\nEOF\nnode fresh.mjs`]) {
    const why = refusalOf(await call($, { tool: 'Bash', command }))
    expect({ command, held: why.includes(SKIP_QUESTION), said: why.includes('which its own code names') }).toEqual({ command, held: true, said: true })
  }
  expect(w.ran).toEqual([])
  // What the command writes is what runs, so a script it rewrites to write data only runs, whatever stood there before.
  for (const command of [heredoc('fresh.py', WRITE_DATA_PY, 'python3'), heredoc('stale.py', WRITE_DATA_PY, 'python3')])
    expect({ command, why: refusalOf(await call($, { tool: 'Bash', command })) }).toEqual({ command, why: '' })
})

test('#2855: a local module a python or node script imports is read for what its own code writes', withKit, async ($, on) => {
  const w = world($, on, {
    files: {
      ...WITH_SCRATCH,
      [`${NOTES}/step.py`]: 'import helper\nhelper.go()\n',
      [`${NOTES}/helper.py`]: `def go():\n    ${WRITE_PAGE_PY}`,
      [`${NOTES}/pkg_step.py`]: 'from tools.edit import go\ngo()\n',
      [`${NOTES}/tools/__init__.py`]: '',
      [`${NOTES}/tools/edit.py`]: `def go():\n    p = '${KEYS}'\n    open(p, 'w').write(open(p).read() + 'x')\n`,
      [`${NOTES}/gen.mjs`]: "import { go } from './lib/write.mjs'\ngo()\n",
      [`${NOTES}/lib/write.mjs`]: "import { writeFileSync } from 'node:fs'\nexport const go = () => writeFileSync('/w/slate/app/page.tsx', 'x')\n",
      [`${NOTES}/safe.py`]: 'import json, store\nstore.save()\n',
      [`${NOTES}/store.py`]: `def save():\n    ${WRITE_DATA_PY.split('\n')[1]}\nimport json\n`,
      [`${NOTES}/locked_step.py`]: 'import locked\n',
      [`${NOTES}/locked.py`]: 'UNREADABLE',
    },
  })
  for (const command of [`python3 ${NOTES}/step.py`, `node ${NOTES}/gen.mjs`]) {
    const why = refusalOf(await call($, { tool: 'Bash', command }))
    expect({ command, held: why.includes(SKIP_QUESTION), said: why.includes('imports, writes to app/page.tsx, which its own code names') }).toEqual({ command, held: true, said: true })
  }
  expect(w.ran).toEqual([])
  w.ctl.shell = { [KEYS]: DRAWN_KEYS }
  expect(refusalOf(await call($, { tool: 'Bash', command: `python3 ${NOTES}/pkg_step.py` }))).toContain('was undone')
  expect(w.files[KEYS]).toBe(KEYS_TEXT)
  w.ctl.shell = {}
  const locked = refusalOf(await call($, { tool: 'Bash', command: `python3 ${NOTES}/locked_step.py` }))
  expect(locked).toContain('locked.py, which')
  expect(locked).toContain('could not be read for the files its own code writes')
  expect(refusalOf(await call($, { tool: 'Bash', command: `python3 ${NOTES}/safe.py` }))).toBe('')
  expect(w.ran.length).toBe(2)
})

// #1747: on 2026-10-25 a builder recording a finding with the spool helper's note was refused as a
// look change. Its text named payload/hooks/lib/__pycache__/*.pyc, so the text, handed to the script
// as an argument (#1586), read as a pattern that may name a screen file. A note appends one record to
// the issue spool, outside every project, and writes none of the words it is handed.
const NOTE_1747 =
  'test-scanners-before-push.sh #1734 control (from PR #1741) copies payload/hooks/lib with cp -R into a fixture repo and commits it with add -A, so any ignored payload/hooks/lib/__pycache__/*.pyc on the machine (left by test-pr-review.sh importing review-answered.py, or any script importing shell_code_lines without dont_write_bytecode) is committed too; the repository then lists 2 more files than check-home-paths reads (90 against 88) and the control fails. Copy only tracked files (git ls-files) into the fixture, or exclude __pycache__.'
const SPOOL_NOTE = (text: string) => `bash ~/.claude/hooks/lib/issue-spool.sh note . "${text}" "late-followups builder"`

test('#1747: a finding noted with the spool helper runs, whatever files its text names', withKit, async ($, on) => {
  const w = world($, on)
  for (const command of [
    SPOOL_NOTE(NOTE_1747),
    SPOOL_NOTE('the button colour in app/globals.css'),
    SPOOL_NOTE('app/page.tsx and app/(shop)/[id]/page.tsx both draw the header'),
    `bash ${HOME}/.claude/hooks/lib/issue-spool.sh note . "tokens.json drifted from app/site.css" "a builder"`,
    `${HOME}/.claude/hooks/lib/issue-spool.sh note . "app/page.tsx" "a builder"`,
  ])
    expect({ command, why: refusalOf(await call($, { tool: 'Bash', command })) }).toEqual({ command, why: '' })
  expect(w.ran.length).toBe(5)
})

test('#1747 control: the same helper writing a screen file another way, another of its commands, or a lookalike is still held', withKit, async ($, on) => {
  const w = world($, on)
  for (const command of [
    // A redirect is the shell's write, whatever runs.
    `${SPOOL_NOTE('a finding')} > app/page.tsx`,
    // Only its note is known to write nothing it is handed.
    'bash ~/.claude/hooks/lib/issue-spool.sh append app/page.tsx "{}"',
    // A script of the same name anywhere else is any script.
    'bash /w/slate/scripts/issue-spool.sh note . app/globals.css',
    'bash ~/elsewhere/hooks/lib/issue-spool.sh note . app/globals.css',
    // Another script in the same command is judged as before.
    `${SPOOL_NOTE('a finding')} && python3 scripts/gen.py app/page.tsx`,
  ]) {
    const why = refusalOf(await call($, { tool: 'Bash', command }))
    expect({ command, held: why.includes(SKIP_QUESTION) }).toEqual({ command, held: true })
  }
  expect(w.ran).toEqual([])
})

// #1773: on 2026-10-26 a Worker only Bidspoke change ran a throwaway mutation script with quoted code
// snippets as its arguments, and the guard held it twice. Each argument a script is handed is judged
// as a file it may write (#1586), and a snippet holding parentheses or a `|` was read as a pattern
// group, which no rule read, so it was held as one that may name a screen file. A group is now read
// as the names it can spell, so a snippet whose every spelling ends in no look changing name runs.
const MUTATE = (find: string, put: string) => `node /tmp/mutate.mjs src/lib/engine.ts '${find}' '${put}'`

test('#1773: a script handed quoted code snippets as its arguments runs, whatever parentheses or bars they hold', withKit, async ($, on) => {
  const w = world($, on, { cwd: '/w/slate/apps/worker' })
  for (const command of [
    MUTATE('if (a || b) {', 'if (a && b) {'),
    MUTATE('if (!(a)) return', 'if (a) return'),
    MUTATE('if (ms > CONTINUATION_WINDOW_MS) {', 'if (ms >= CONTINUATION_WINDOW_MS) {'),
    MUTATE('children.filter(c => c.failed)', 'children.filter(c => !c.failed)'),
    MUTATE('return retries > 0 ? (n | 1) : 0', 'return 0'),
  ])
    expect({ command, why: refusalOf(await call($, { tool: 'Bash', command })) }).toEqual({ command, why: '' })
  expect(w.ran.length).toBe(5)
})

test('#1773 control: a screen file written by the shell, handed to a script, or named by a pattern a group may spell is still held', withKit, async ($, on) => {
  const w = world($, on, { cwd: '/w/slate' })
  for (const command of [
    // The shell's own writes, beside a run of the same script.
    `${MUTATE('if (a || b) {', 'x')} > app/page.tsx`,
    `${MUTATE('if (a || b) {', 'x')} | tee app/globals.css`,
    "sed -i '' 's/(a|b)/c/' app/page.tsx",
    'cp /tmp/page.tsx app/page.tsx',
    // A script handed the screen file it edits, beside a snippet.
    "node /tmp/mutate.mjs app/page.tsx 'if (a || b) {' 'x'",
    // A pattern a group in it may spell as a screen file, quoted for a tool that expands it itself.
    "npx prettier --write 'app/page.(tsx|md)'",
    "npx prettier --write 'app/**/*.@(ts|tsx)'",
    "python3 scripts/gen.py 'app/(shop)/page.?(tsx)'",
    // The names a command substitution gives a tool, which its own text does not spell.
    "npx prettier --write $(git ls-files 'app/*.tsx')",
  ]) {
    // Held asking Dan, or, where the folder a pattern lands in cannot be followed, held as unsure.
    const why = refusalOf(await call($, { tool: 'Bash', command }))
    expect({ command, held: why.includes(SKIP_QUESTION) || why.includes('could not be followed') }).toEqual({ command, held: true })
  }
  expect(w.ran).toEqual([])
})

// #1951: on 2026-10-30 the #1944 builder ran its own sweep script handed a search term, the quoted
// glob '*push*', and the guard held it as a write to every file payload/hooks/*push* matches
// (refusal design-round-guard:toolu_01QzpH83vSprUViUt7b1kBxC). With every pattern character quoted
// the shell matches it against no file: the script is handed the characters as written, which name
// the one file of that name, as every other argument a script is handed is read (#1586). Text a
// command only receives is no write to the files it would match.
const SWEEP_1951 = `cd /w/slate/payload/hooks && python3 /tmp/sweep.py check-style-guide.sh SKIP_STYLE_CHECK "a push" '*push*'`

test('#1951: a quoted glob handed to a script, or searched for by grep, runs', withKit, async ($, on) => {
  const w = world($, on, { cwd: '/w/slate' })
  for (const command of [
    SWEEP_1951,
    // Quoted either way, or escaped, the shell matches it against nothing.
    `python3 /tmp/sweep.py "payload/hooks/*push*"`,
    'python3 /tmp/sweep.py payload/hooks/\\*push\\*',
    "bash /w/slate/scripts/helper.sh --term 'app/*push*'",
    `bash /w/slate/scripts/helper.sh "app/*[0-9]?"`,
    // grep only reads, whatever pattern it is handed.
    "grep -n '*push*' /w/slate/payload/hooks/check-style-guide.sh",
    "grep -rl '*.css' /w/slate/app",
    "cd /w/slate/payload/hooks && grep -c '*push*' *.sh",
  ])
    expect({ command, why: refusalOf(await call($, { tool: 'Bash', command })) }).toEqual({ command, why: '' })
  expect(w.ran.length).toBe(8)
})

// #3051: on 2026-11-16 a read only call handing a script a double quoted search pattern holding an
// escaped dollar (`"wall mount|flush|\$[0-9],[0-9]{3}|price"`) was held as a write whose name the
// shell fills in, because the command names a page elsewhere. The shell hands that dollar on as
// written (mod-kit's unexpanded), so the pattern is the name it spells, and that is no look changing
// file. #3070: the call itself wrote `\\$[0-9]`, where the $ is bare and `$[0-9]` is the shell's old
// arithmetic expansion. mod-kit works that sum out, so the script is handed one of two known texts
// (`\-9` from bash and zsh, the word as typed from dash and ksh), neither a variable's value, and it
// runs too. One mod-kit does not work out, or that spells a screen file, stays held below.
const PATTERN_3051 = (part: string) => `S=/private/tmp/s; python3 -I "$S/scripts/rt2.py" "$S/tvpages/lg-g6.html" "wall mount|flush|bezel|${part}|price|tilt" | cut -c1-400 | head -50`
test('#3051: a search pattern holding an escaped dollar, handed to a script, runs', withKit, async ($, on) => {
  const w = world($, on, { cwd: '/w/slate' })
  const commands = [PATTERN_3051('\\$[0-9],[0-9]{3}'), PATTERN_3051("'\\$'[0-9]"), PATTERN_3051('[0-9],[0-9]{3}'), PATTERN_3051('ends in \\$'), PATTERN_3051('\\\\$[0-9],[0-9]{3}')]
  for (const command of commands) expect({ command, why: refusalOf(await call($, { tool: 'Bash', command })) }).toEqual({ command, why: '' })
  expect(w.ran.length).toBe(commands.length)
})

test('#3051 control: a pattern or name holding a dollar the shell expands is still held', withKit, async ($, on) => {
  world($, on, { cwd: '/w/slate' })
  for (const command of [
    PATTERN_3051('$N[0-9]'),
    PATTERN_3051('\\$[0-9]$N'),
    // #3070: a sum of a variable, a sum beside a variable, and a worked sum spelling a screen file.
    PATTERN_3051('\\\\$[N-9],[0-9]{3}'),
    PATTERN_3051('\\\\$[0-9]$N'),
    'python3 /tmp/x.py "app/page$[1+1].tsx"',
    'python3 /tmp/x.py "app/$N.tsx"',
    'python3 /tmp/x.py "app/\\$N.tsx"',
  ])
    expect({ command, held: refusalOf(await call($, { tool: 'Bash', command })) !== '' }).toEqual({ command, held: true })
})

// #3088: the newer arithmetic spelling, `\\$((0-9))`, beside a page name elsewhere in the command,
// was held as a name a command's output fills in: its two parentheses were read as a command
// substitution. Every shell works out a sum of whole numbers in one (`\-9`), so the script is handed
// that one text and runs. A sum of a variable, one spelling a screen file, and a real command
// substitution in a page name stay held.
test('#3088: a search pattern holding an arithmetic sum, handed to a script, runs', withKit, async ($, on) => {
  const w = world($, on, { cwd: '/w/slate' })
  const commands = [PATTERN_3051('\\\\$((0-9)),[0-9]{3}'), PATTERN_3051('\\\\$(( 1 + 2 ))'), 'python3 s.py "a|\\\\$((0-9)),[0-9]{3}|b"']
  for (const command of commands) expect({ command, why: refusalOf(await call($, { tool: 'Bash', command })) }).toEqual({ command, why: '' })
  expect(w.ran.length).toBe(commands.length)
})

test('#3088 control: arithmetic of a variable, a sum spelling a screen file, and a command substitution in a page name are still held', withKit, async ($, on) => {
  world($, on, { cwd: '/w/slate' })
  for (const command of [
    PATTERN_3051('\\\\$((N-9)),[0-9]{3}'),
    'python3 /tmp/x.py "app/page$((1+1)).tsx"',
    'python3 /tmp/x.py "app/page$((N)).tsx"',
    'python3 /tmp/x.py "app/page$(( $(cat n) )).tsx"',
    'python3 /tmp/x.py "app/$(git ls-files app)"',
    'python3 /tmp/x.py "app/page$(cat n).tsx"',
  ])
    expect({ command, held: refusalOf(await call($, { tool: 'Bash', command })) !== '' }).toEqual({ command, held: true })
  // Arithmetic of a variable is held as a value the shell fills in, never as a command's output.
  const why = refusalOf(await call($, { tool: 'Bash', command: 'python3 /tmp/x.py "app/page$((N)).tsx"' }))
  expect({ output: why.includes("its name is a command's output"), variable: why.includes("its name is a shell variable's value") }).toEqual({ output: false, variable: true })
})

test('#1951 control: a glob the shell expands, or a quoted one that may still name a screen file, is still held', withKit, async ($, on) => {
  const w = world($, on, { cwd: '/w/slate' })
  for (const command of [
    // The shell's own write through a glob.
    "sed -i '' 's/a/b/' app/*.tsx",
    "sed -i '' 's/a/b/' payload/mods/x/hooks/*.ts",
    'cp /tmp/x.css app/*/',
    // A glob the shell expands into the files a script is handed.
    'python3 /tmp/sweep.py app/*push*',
    'cd /w/slate/app && python3 /tmp/sweep.py *push*',
    // The same characters both quoted and bare in one command, read the safe way for both.
    "python3 /tmp/sweep.py 'app/*push*' app/*push*",
    // Quotes that leave the pattern itself bare: empty ones around it, or quoting only its folder.
    "python3 /tmp/sweep.py ''app/*push*''",
    'python3 /tmp/sweep.py "app/"*push*',
    // A quoted name that is itself a screen file's, which the script may match itself.
    "python3 /tmp/sweep.py 'app/*.tsx'",
    // A tool, whose operands are by its own convention patterns it expands (#1815).
    "npx prettier --write 'app/*push*'",
  ]) {
    // Held asking Dan, or, where the folder a pattern lands in cannot be followed, held as unsure.
    const why = refusalOf(await call($, { tool: 'Bash', command }))
    expect({ command, held: why.includes(SKIP_QUESTION) || why.includes('could not be followed') }).toEqual({ command, held: true })
  }
  // A quoted pattern in the plugin store, which a script may match against the guard's own record,
  // is refused as a forged answer, as one it could not follow always was.
  expect(refusalOf(await call($, { tool: 'Bash', command: `python3 /tmp/sweep.py '${HOME}/.claude/plugins/store/*'` }))).toContain('own record')
  expect(w.ran).toEqual([])
})

// #1815: a tool handed a command substitution whose own text holds no pattern was let through:
// `npx prettier --write $(git ls-files src)` rewrites every screen file under src, but the argument
// named no path and no look changing name, so nothing was judged (measured 2026-10-27 on main). A
// name the shell fills in from a command's output cannot be read before it runs, so it is held as
// the unreadable name it is, as `$(git ls-files 'app/*.tsx')` already was. Only for a tool run through
// npx or a module run with python -m, whose operands are by convention the files it works on: over
// this Mac's 104,832 distinct Bash commands (2026-09-26 to 2026-10-27) a script file was handed one
// 182 times, every one a commit (`pr-review.sh --sha $(git rev-parse HEAD)`), a test scope
// (`run-tests-locked.sh $(cat scope.txt)`) or quoted text, and a tool 3 times, each prettier handed
// `$(git diff --name-only ...)`.
test('#1815: a tool or module handed a name a command substitution fills in is held as unreadable', withKit, async ($, on) => {
  const w = world($, on, { cwd: '/w/slate' })
  for (const command of [
    'npx prettier --write $(git ls-files src)',
    'npx prettier --write "$(git ls-files src)"',
    'npx eslint --fix `git ls-files src`',
    'npx prettier --write src/$(cat name)',
    'python3 -m black $(git diff --name-only main)',
  ]) {
    const why = refusalOf(await call($, { tool: 'Bash', command }))
    expect({ command, held: why.includes('could not be followed') && why.includes('cannot read') }).toEqual({ command, held: true })
  }
  expect(w.ran).toEqual([])
})

test('#1815 control: a script file handed a git rev-parse substitution, or a tool handed one only in a folder, passes', withKit, async ($, on) => {
  const w = world($, on, { cwd: '/w/slate/apps/worker' })
  for (const command of [
    // #1802's releases: code, a query string after a closed substitution.
    MUTATE('if (a || b) {', 'if (a && b) {'),
    'python3 sentry.py "/api/0/issues/$(cat id)/events/?full=true"',
    // A script file handed a commit git rev-parse prints (#1832 keeps trusting that one).
    'bash ~/.claude/hooks/lib/pr-review.sh start --dir "$PWD" --sha "$(git rev-parse HEAD)"',
    // A name the command spells itself, in a folder a substitution gives.
    'npx prettier --write "$(git rev-parse --show-toplevel)/notes.md"',
    'npx prettier --write src/lib/engine.ts',
  ])
    expect({ command, why: refusalOf(await call($, { tool: 'Bash', command })) }).toEqual({ command, why: '' })
  expect(w.ran.length).toBe(5)
})

// #1832: after #1815 a script file handed a name a substitution fills in still passed, so
// `python3 scripts/gen.py $(git diff --name-only main)` could write screen files unasked. Dan decided
// on 2026-10-27 (picker answer "git rev-parse only") that only `git rev-parse`'s output is trusted
// to name no file; every other substitution handed to a script is held, test scope lists included.
test('#1832: a script handed a name a substitution fills in is held unless git rev-parse alone fills it', withKit, async ($, on) => {
  const w = world($, on, { cwd: '/w/slate' })
  for (const command of [
    'python3 scripts/gen.py $(git diff --name-only main)',
    'mac/scripts/run-tests-locked.sh $(cat /tmp/scope.txt)',
    'bash scripts/fmt.sh `git ls-files src`',
    'node build.js "$(git rev-parse HEAD; cat names)"',
  ]) {
    const why = refusalOf(await call($, { tool: 'Bash', command }))
    expect({ command, held: why.includes('could not be followed') && why.includes('cannot read') }).toEqual({ command, held: true })
  }
  for (const command of ['python3 scripts/stamp.py $(git rev-parse HEAD)', 'bash scripts/tag.sh `git rev-parse --short HEAD`'])
    expect({ command, why: refusalOf(await call($, { tool: 'Bash', command })) }).toEqual({ command, why: '' })
  expect(w.ran.length).toBe(2)
})

// #1953: a script handed an unquoted variable holding a glob passed unheld (`P='app/*push*'; python3
// /tmp/sweep.py $P`, measured by the #1951 builder on 2026-10-30): mod-kit placed the pattern in app,
// but the guard read the word `$P` as a name holding no pattern. The shell expands it to every file
// the glob matches. A name a variable fills in is now held as one the guard cannot read, as a
// command's output is (#1832), whether the variable holds a glob, a loop's words or what a read
// takes in; one the command sets to a plain name is judged by that name, and a folder variable
// ($PWD, $HOME) names a folder.
test('#1953: a script or tool handed a name a shell variable fills in is held as unreadable, unless the command sets it to a plain name', withKit, async ($, on) => {
  const w = world($, on, { cwd: '/w/slate' })
  // A glob the command sets: placed in app, a checkout with no answer, so it waits on the issue's.
  expect(refusalOf(await call($, { tool: 'Bash', command: "P='app/*push*'; python3 /tmp/sweep.py $P" }))).toContain(SKIP_QUESTION)
  for (const command of [
    'for f in app/*push*; do python3 /tmp/sweep.py $f; done',
    'git ls-files | while read f; do python3 scripts/gen.py $f; done',
    'python3 scripts/gen.py "$TARGET"',
    'npx prettier --write ${FILES}',
    'python3 scripts/gen.py src/$NAME',
  ]) {
    const why = refusalOf(await call($, { tool: 'Bash', command }))
    expect({ command, held: why.includes('could not be followed') && why.includes("a shell variable's value") }).toEqual({ command, held: true })
  }
  expect(w.ran).toEqual([])
  for (const command of [
    // A plain name the command sets, judged by that name: no look changing file.
    'P=notes.md; python3 /tmp/sweep.py $P',
    // A glob the command sets in a test folder, which a test's change passes as.
    "P='tests/*push*'; python3 /tmp/sweep.py $P",
    // A folder variable names a folder, as a folder spelled out does.
    'python3 scripts/check.py --dir "$PWD" $HOME',
    // A for loop over plain words hands the script each word, judged as named: no look changing file.
    'for t in a.sh b.sh; do python3 scripts/run.py tests/$t; done',
    // A $ in single quotes or after a backslash is no variable: a regex, prose, an escaped name.
    `python3 scripts/grep.py 'x$' 'costs $5' \\$NAME`,
  ])
    expect({ command, why: refusalOf(await call($, { tool: 'Bash', command })) }).toEqual({ command, why: '' })
  expect(w.ran.length).toBe(5)
  // A loop's word that is a screen file is judged as that file.
  expect(refusalOf(await call($, { tool: 'Bash', command: 'for f in page.tsx; do python3 scripts/gen.py app/$f; done' }))).toContain(SKIP_QUESTION)
  expect(w.ran.length).toBe(5)
})

// #2527: on 2026-11-09 a read only probe over search terms (`for t in "*push*" gate; do bash probe.sh
// --like "$t"; done`) was held as writing "$t": mod-kit left a loop over a quoted pattern as written,
// so the guard read its variable as a name it cannot read. mod-kit now hands the script each term as
// its characters, judged as the one file they name (#1951), as the term spelled out is. A folder a
// script is handed (`bash tools/check-mods.sh <payload/mods>`) is the one path it names, never every
// file under it, as it always was here. A loop whose words cannot be read, a quoted term naming a
// screen file, and a screen file a script is handed are still held.
test('#2527: a loop handing a script quoted search terms, or a script handed a folder of mods, runs; an unreadable loop or a screen file is still held', withKit, async ($, on) => {
  const w = world($, on, { cwd: '/w/slate' })
  for (const command of [
    `for t in "*push*" 'gate'; do bash scripts/probe.sh --like "$t"; done`,
    'for t in "a" "b"; do bash scripts/probe.sh --like "$t"; done',
    'bash tools/check-mods.sh /w/slate/payload/mods',
  ])
    expect({ command, why: refusalOf(await call($, { tool: 'Bash', command })) }).toEqual({ command, why: '' })
  expect(w.ran.length).toBe(3)
  for (const command of [
    'for t in $(cat list); do bash scripts/probe.sh "$t"; done',
    `for t in "app/page.tsx" 'x'; do python3 scripts/gen.py "$t"; done`,
    'python3 scripts/gen.py app/page.tsx',
    `for t in "*push*"; do echo x > "app/$t.tsx"; done`,
  ]) {
    const why = refusalOf(await call($, { tool: 'Bash', command }))
    expect({ command, held: why.includes(SKIP_QUESTION) || why.includes('could not be followed') }).toEqual({ command, held: true })
  }
  expect(w.ran.length).toBe(3)
})

test("#1586: a script handed the guard's own record is refused as a forged answer", withKit, async ($, on) => {
  const w = world($, on)
  expect(refusalOf(await call($, GEN(STORE)))).toContain('own record')
  expect(w.ran).toEqual([])
})

test('#1586: a script handed a mod .ts hook file that draws nothing runs, and one it made draw is undone and held', withKit, async ($, on) => {
  const w = world($, on, { files: { ...WITH_SCRATCH } })
  w.ctl.shell = { [KEYS]: DRAWN_KEYS }
  const why = refusalOf(await call($, { tool: 'Bash', command: 'python3 scripts/gen.py payload/mods/demo/hooks/keys.ts' }))
  expect(why).toContain('was undone')
  expect(w.files[KEYS]).toBe(KEYS_TEXT)
  expect(w.ran.length).toBe(1)
})

// #1682: a tool run through npx and a module run with python -m were read as writing nothing by
// mod-kit's write reader, so `npx prettier --write app/page.tsx` changed a screen file unasked on an
// issue with no answer. Each is now a run, as a script file is, and a screen file it is handed is
// judged as a write of it.
test('#1682: a tool run through npx or a module run with python -m handed a screen file is held, on a branch with no answer, saying why', withKit, async ($, on) => {
  const w = world($, on)
  for (const command of ['npx prettier --write /w/slate/app/page.tsx', 'cd /w/slate && npx --yes eslint --fix app/page.tsx', 'cd /w/slate && python3 -m tool app/globals.css'])
    expect({ command, held: refusalOf(await call($, { tool: 'Bash', command })).includes(SKIP_QUESTION) }).toEqual({ command, held: true })
  const why = refusalOf(await call($, { tool: 'Bash', command: 'npx prettier --write /w/slate/app/page.tsx' }))
  expect(why).toContain('The design round guard cannot read what prettier does with app/page.tsx, which it is handed as an argument, before it runs')
  // A test, or a file of no look kind, runs as it did.
  expect(refusalOf(await call($, { tool: 'Bash', command: 'npx vitest run /w/slate/app/page.test.tsx' }))).toBe('')
  expect(refusalOf(await call($, { tool: 'Bash', command: 'python3 -m json.tool /w/slate/data.json' }))).toBe('')
  expect(w.ran.length).toBe(2)
})

// #3323 (Dan, 2026-11-21, "Turn it round, with the list (Recommended)"): a program mod-kit's write
// reader does not know was read as writing nothing, so the next writer nobody had listed (prettier
// typed without npx, a formatter installed last week) changed a screen file unasked on an issue with
// no answer. The reader now gives such a program as a run marked unknown wherever it is handed a
// word that spells a path, and a screen file it is handed is judged as a write of it. The refusal
// names the program, says why it was read so and what to do, in the reader's own words, so every
// guard says the same.
test('#3323: a program the write reader does not know, handed a screen file, is held on a branch with no answer, naming the program and what to do', withKit, async ($, on) => {
  const w = world($, on)
  for (const command of [
    'prettier --write /w/slate/app/page.tsx',
    'cd /w/slate && mystery app/globals.css',
    // `[[` only reads (#3602): a line with one in it is held for the write beside the test.
    '[[ -f /w/slate/app/page.tsx ]] && mystery /w/slate/app/page.tsx',
    '[[ -f /w/slate/app/page.tsx ]] > /w/slate/app/page.tsx',
    // A program that only reads, in a form of it that runs a program or writes a file.
    'rg --pre ./tool x /w/slate/app/page.tsx',
    'cd /w/slate && file -C -m app/page.tsx',
  ])
    expect({ command, held: refusalOf(await call($, { tool: 'Bash', command })).includes(SKIP_QUESTION) }).toEqual({ command, held: true })
  const why = refusalOf(await call($, { tool: 'Bash', command: 'prettier --write /w/slate/app/page.tsx' }))
  BOTH_WAYS(why)
  expect(why).toContain('The design round guard judged app/page.tsx, which prettier is handed, as a write of that file: prettier is a program the mods do not know, so what it does with a file it is handed cannot be read before it runs.')
  expect(why).toContain('To only read a file, use a program the mods know only reads (cat, grep, head, tail, wc, diff and the others listed under "The programs that only read" in claude-config\'s docs/mods-design.md). If prettier only reads too, ask Dan to add it to that list: only he may.')
  // Never the sentence for a script file, which names what nobody ran.
  expect(why).not.toContain('which it is handed as an argument')
  const pre = refusalOf(await call($, { tool: 'Bash', command: 'rg --pre ./tool x /w/slate/app/page.tsx' }))
  expect(pre).toContain('as a write of that file: rg with --pre runs a program on each file. Without --pre, rg only reads.')
  expect(w.ran).toEqual([])
})

test('#3323: a program on the list of those that only read, and an unknown one handed no screen file, run as before', withKit, async ($, on) => {
  const w = world($, on)
  const commands = [
    'cat /w/slate/app/page.tsx',
    'grep -n main /w/slate/app/page.tsx',
    'rg main /w/slate/app/page.tsx',
    '[ -f /w/slate/app/page.tsx ]',
    'test -f /w/slate/app/page.tsx',
    '[[ -f /w/slate/app/page.tsx ]] && echo yes',
    'wc -l /w/slate/app/globals.css',
    'jq . /w/slate/data.json',
    // Not on the list, and handed no look changing file: a test, a file of no look kind, no file.
    'mystery /w/slate/app/page.test.tsx',
    'mystery /w/slate/data.json',
    'sleep 2',
    'gh pr view 5',
  ]
  for (const command of commands) expect({ command, why: refusalOf(await call($, { tool: 'Bash', command })) }).toEqual({ command, why: '' })
  expect(w.ran.length).toBe(commands.length)
  // An answer for the issue lets the unknown one through, as it does an Edit.
  w.store['record:/w/slate|issue:978'] = { kind: 'settled', at: 1, label: 'issue #978 in slate', reading: ISSUE_READING }
  expect(refusalOf(await call($, { tool: 'Bash', command: 'prettier --write /w/slate/app/page.tsx' }))).toBe('')
})

// #3323 (Dan, 2026-11-21, "Yes, in the same change (Recommended)"): unpacking an archive was read as
// writing nothing. A member named on the command line is now a write of that file where it lands.
// An unpack naming no member is judged as a download a server names is: by the look changing files
// the command's own words name, since the archive is not text the guard can read.
test('#3323: an unpack that names a screen file as a member is held, and one naming none runs', withKit, async ($, on) => {
  const w = world($, on)
  for (const command of ['cd /w/slate && tar -xzf /tmp/a.tgz app/page.tsx', 'tar -xf /tmp/a.tar -C /w/slate app/globals.css', 'unzip /tmp/a.zip app/page.tsx -d /w/slate', 'cd /w/slate && cpio -i app/page.tsx < /tmp/a.cpio'])
    expect({ command, held: refusalOf(await call($, { tool: 'Bash', command })).includes(SKIP_QUESTION) }).toEqual({ command, held: true })
  expect(w.ran).toEqual([])
  for (const command of ['tar -xzf /tmp/a.tgz -C /tmp/out', 'cd /w/slate && tar -xzf /tmp/a.tgz data.json'])
    expect({ command, why: refusalOf(await call($, { tool: 'Bash', command })) }).toEqual({ command, why: '' })
  expect(w.ran.length).toBe(2)
})

// #1593: since #1586 a script run handed a settled page under docs/design was held on an issue with no
// answer, read only scripts too (check-decision-map.py, capture-web.mjs --design), since what a script
// writes cannot be read before it runs and so could not be seal checked. Now such a run runs, and the
// page is read again once it ran, as #1296 reads a mod's .ts hook file: unchanged, or still a settled
// design exactly as make-settled.py sealed it, it stands; otherwise it is put back as it was, what the
// script wrote kept in the session's scratchpad first, and the call waits on Dan as a refused edit does.
const RECORD_KEPT = (id: string) => KEPT(id, 'slack-channel-picker.html')
const RECORD_FILES = { [`${SCRATCH}/.keep`]: '' }

test('#1593: a script handed a settled page that leaves it unchanged or still sealed runs and stands, with no answer for the issue', withKit, async ($, on) => {
  const w = world($, on, { files: { ...RECORD_FILES, [RECORD]: SETTLED_PAGE } })
  w.ctl.sealed = [SETTLED_PAGE]
  // Read only: the page is as it was, so the seal check is not even asked.
  for (const command of [`python3 ~/.claude/skills/design-rounds/check-decision-map.py ${RECORD}`, `node ~/.claude/skills/design-rounds/capture-web.mjs --design ${RECORD} ${ROUND}/shots`])
    expect({ command, why: refusalOf(await call($, { tool: 'Bash', command })) }).toEqual({ command, why: '' })
  expect(w.sealChecks).toEqual([])
  expect(w.files[RECORD]).toBe(SETTLED_PAGE)
  // make-settled.py writing a new settled page straight into docs/design: sealed, so it stands.
  delete w.files[RECORD]
  w.ctl.shell = { [RECORD]: SETTLED_PAGE }
  expect(refusalOf(await call($, { tool: 'Bash', command: `python3 ~/.claude/skills/design-rounds/make-settled.py ${ROUND}/settled.json ${RECORD}` }))).toBe('')
  expect(w.sealChecks).toEqual([{ argv: SEAL_CHECK, stdin: SETTLED_PAGE }])
  expect(w.files[RECORD]).toBe(SETTLED_PAGE)
  expect(w.ran.length).toBe(3)
  expect(w.cards).toEqual([])
  expect(Object.keys(w.store)).toEqual([])
})

test('#1593: a script that leaves a settled page unsealed has it put back, its text kept, says why, and waits on Dan', withKit, async ($, on) => {
  const w = world($, on, { files: { ...RECORD_FILES, [RECORD]: SETTLED_PAGE } })
  w.ctl.sealed = [SETTLED_PAGE]
  w.ctl.shell = { [RECORD]: EDITED_FRAME }
  const command = `python3 /w/slate/scripts/retitle.py ${RECORD}`
  const why = refusalOf(await call($, { tool: 'Bash', command }))
  expect(w.ran.length).toBe(1)
  expect(why).toContain('docs/design/slack-channel-picker.html was undone')
  expect(why).toContain('it has changed since make-settled.py sealed it')
  expect(why).not.toContain('what the mod draws')
  BOTH_WAYS(why)
  const id = idIn(why) as string
  expect(w.files[RECORD]).toBe(SETTLED_PAGE)
  expect(w.files[RECORD_KEPT(id)]).toBe(EDITED_FRAME)
  expect(why).toContain(RECORD_KEPT(id))
  expect(w.cards.length).toBe(1)
  // Dan answers Skip them, and the same command, sent again, stands.
  expect(refusalOf(await askSkip($, w, why, SKIP_YES))).toBe('')
  expect(refusalOf(await call($, { tool: 'Bash', command }))).toBe('')
  expect(w.files[RECORD]).toBe(EDITED_FRAME)
})

test('#1593: a new page a script makes unsealed is taken away, and on an issue Dan answered an unsealed page stands', withKit, async ($, on) => {
  const w = world($, on, { files: { ...RECORD_FILES } })
  w.ctl.sealed = [SETTLED_PAGE]
  w.ctl.shell = { [RECORD]: EDITED_FRAME }
  const why = refusalOf(await call($, { tool: 'Bash', command: `python3 /w/slate/scripts/draft.py ${RECORD}` }))
  expect(why).toContain('was undone')
  expect(w.removed).toEqual([RECORD])
  expect(w.files[RECORD]).toBeUndefined()
  w.store['record:/w/slate|issue:978'] = { kind: 'settled', at: 1, label: 'issue #978 in slate', reading: ISSUE_READING }
  expect(refusalOf(await call($, { tool: 'Bash', command: `python3 /w/slate/scripts/draft.py ${RECORD}` }))).toBe('')
  expect(w.files[RECORD]).toBe(EDITED_FRAME)
})

test('#1593: a seal check that cannot run after the script, or a page unreadable before it, holds the page, saying so, never passed', withKit, async ($, on) => {
  const w = world($, on, { files: { ...RECORD_FILES, [RECORD]: SETTLED_PAGE } })
  w.ctl.sealed = [SETTLED_PAGE]
  w.ctl.shell = { [RECORD]: `${SETTLED_PAGE}\n` }
  w.ctl.sealFails = true
  const why = refusalOf(await call($, { tool: 'Bash', command: `python3 /w/slate/scripts/fix.py ${RECORD}` }))
  expect(why).toContain('was undone')
  expect(why).toContain('could not be checked (')
  expect(w.files[RECORD]).toBe(SETTLED_PAGE)
  // A page that cannot be read before the script runs is held before it runs, saying so.
  w.ctl.sealFails = false
  w.ctl.unreadable = RECORD
  const before = refusalOf(await call($, { tool: 'Bash', command: `python3 /w/slate/scripts/fix.py ${RECORD}` }))
  expect(before).toContain(SKIP_QUESTION)
  expect(before).toContain('could not read docs/design/slack-channel-picker.html before the command ran')
  expect(w.ran.length).toBe(1)
})

// #2726: a hook Claude Code's lost hooks worker failed still holds a shell command, the main
// session's and a subagent's, naming the loss, and never runs it; the same command, sent again once
// the worker answers, is judged and runs as ever. Nothing about a missed heartbeat lets a call through
// that the guard would have had to read.
const WEDGED_WORDS = 'no answer to a heartbeat within 5000ms: the hooks worker is wedged (a hook spinning without yielding)'
test('#2726: a shell command a lost hooks worker left unjudged is held naming the loss, and runs once it is judged', withStalls(2), async ($, on) => {
  const w = world($, on)
  const command = "echo 'x' > /w/slate/app/__tests__/Header.tsx"
  for (const extra of [{}, { agentId: 'agent-a1' }]) {
    const r = refusalOf(await call($, { tool: 'Bash', command, ...extra }))
    expect(r).toContain('could not check this call')
    expect(r).toContain(WEDGED_WORDS)
  }
  expect(w.ran).toEqual([])
  expect(refusalOf(await call($, { tool: 'Bash', command, agentId: 'agent-a1' }))).toBe('')
  expect(w.ran.map(x => x.input.command)).toEqual([command])
})

// #2727: a held call that a lost hooks worker left unjudged says it is no refusal, so it is told
// apart from one that will be refused again; any other failure keeps its own words. Since #4591 it
// says the worker every mod shares was restarted, and never that this guard timed out: the restart
// fails every hook in flight, whichever mod's hook held the worker.
test('#2727, #4591: a call a lost hooks worker left unjudged is said to have met a restarted worker, never to have timed out, and not to be refused', withStalls(1), async ($, on) => {
  world($, on)
  const r = refusalOf(await call($, { tool: 'Bash', command: "echo 'x' > /w/slate/app/__tests__/Header.tsx" }))
  expect([r.includes('Claude Code restarted the hooks worker every mod shares'), r.includes('not a refusal'), r.includes('try the same call again')]).toEqual([true, true, true])
  expect(r.replace(WEDGED_WORDS, '')).not.toMatch(/timed out|timing out|out of time/)
})

// #2727: an inline script that only reads and prints changes no screen. On 2026-11-10 a node script
// requiring a JSON file by a name built at run time and printing its keys, and on 2026-11-13 an awk
// program printing the function above two lines of a component (`print "88 -> " h`), were each held
// as a write of the file they read: mod-kit read the first as one that may load anything and the
// second as printing to a file, so the guard read every name either named as one it may write. A
// program that writes, or prints to a file after its string, is held as before.
test('#2727: an inline script that only reads and prints passes, whatever look changing file it reads', withKit, async ($, on) => {
  const w = world($, on, { files: { '/w/slate/app/components/Panel.tsx': 'export function Panel() { return <div /> }\n', '/w/slate/app/tokens.json': '{}\n' } })
  for (const command of [
    `cd /w/slate && awk 'NR<=130 { if ($0 ~ /^(export )?(function|const) /) h=NR": "$0 } NR==88 { print "88 -> " h } NR==130 { print "130 -> " h }' app/components/Panel.tsx | cut -c1-200; gh issue list --limit 5`,
    `cd /w/slate && node -e "const j=require(process.argv[1]); console.log(Object.keys(j))" ./app/tokens.json`,
    `cd /w/slate && node -e "const path=require('path'); const j=require(path.resolve('app/tokens.json')); console.log(JSON.stringify(j, null, 2).slice(0, 400))"`,
  ]) expect([command, refusalOf(await call($, { tool: 'Bash', command }))]).toEqual([command, ''])
  expect(w.ran.length).toBe(3)
  for (const command of [
    `cd /w/slate && awk '{ print "88 -> " $0 > "app/globals.css" }' notes.txt`,
    `cd /w/slate && node -e "require('fs').writeFileSync(process.argv[1], 'x')" app/tokens.json`,
    `cd /w/slate && node -e "const m=require(process.argv[1]); require('fs').writeFileSync('app/components/Panel.tsx', m.x)" ./data.json`,
  ]) expect([command, refusalOf(await call($, { tool: 'Bash', command })).includes('issue #978 in slate')]).toEqual([command, true])
  expect(w.ran.length).toBe(3)
})

// #2924: on 2026-11-13, in a repository with no screens, a command tidying a test file through a
// python program and then running sed on a builder script was held as a write of page.html: one block
// the program put in the test held `open(os.path.join(self.out, "img", name), "w")`, which mod-kit read
// as the program's own open of a name it could not tell, so the guard read every name the program's
// text quoted. The program names the one file it writes, so it is judged by that file alone. Word for
// word but for its names.
const TIDY_2924 = `python3 -I - <<'EOF'\nimport re\np = "tests/test_gallery_page.py"\ns = open(p).read()\ns = s.replace('''        page = open(os.path.join(self.out, "page.html")).read()\n''', '''        with open(os.path.join(self.out, "page.html")) as fh:\n            page = fh.read()\n''')\ns = s.replace('''            open(os.path.join(self.out, "img", name), "w").write("old")\n''', '''            with open(os.path.join(self.out, "img", name), "w") as fh:\n                fh.write("old")\n''')\nopen(p, "w").write(s)\nEOF\nP=work/gallery/page.py\nrun() { python3 -I -m unittest discover -s tests -k GalleryPage 2>&1 | grep -E "^(FAIL|ERROR|OK|FAILED|Ran)" ; }\necho "== baseline"; run\necho "== mutation 1: size check off"; sed -i '' 's/if size(a) != size(b):/if False:/' $P; run; git checkout -- $P\necho "== restored"; git status --short $P; run`
test('#2924: a program writing a test file whose text quotes a page passes; one writing the page is held', withKit, async ($, on) => {
  const w = world($, on)
  expect(refusalOf(await call($, { tool: 'Bash', command: TIDY_2924 }))).toBe('')
  expect(w.ran.length).toBe(1)
  // The same program opening the page in its own code, by name or by a name it cannot tell, is held.
  for (const command of [
    TIDY_2924.replace('open(p, "w").write(s)', 'open(p, "w").write(s)\nopen("app/page.html", "w").write(s)'),
    TIDY_2924.replace('open(p, "w").write(s)', 'open(p, "w").write(s)\nopen(os.path.join("app", "page.html"), "w").write(s)'),
  ]) expect([command.slice(-60), refusalOf(await call($, { tool: 'Bash', command })).includes('page.html')]).toEqual([command.slice(-60), true])
  expect(w.ran.length).toBe(1)
})

// #2948: on 2026-11-13 and 14, in a work repository, one git apply of a 2,234 line patch changing seven
// files under docs/design (three 720 line captured pages, four edits) failed five times, the hooks
// worker missing its heartbeat. Measured 2026-11-14 on Claude Code 2.1.325 with every mod loaded: a
// captured page is what capture-chrome.js writes, one stylesheet rule a line with each font inlined as
// base64, and the guard's name reader before #2972 read such a patch for minutes, the engine's own log
// naming the design round guard. The patch is still read whole, a piece at a time with a pause
// between, and judged exactly as before: held on an issue Dan has not answered, from the main session
// and a subagent alike, and run once he has said Skip them.
const base64Of = (bytes: number): string => {
  let seed = 2948
  let s = ''
  for (let i = 0; i < bytes; i++) {
    seed = (seed * 1103515245 + 12345) >>> 0
    s += String.fromCharCode((seed >>> 16) & 255)
  }
  return btoa(s)
}
const capturedPage = (name: string): string[] => {
  const rules = [0, 1, 2, 3, 4].map(i => `@font-face { font-family: Inter; font-weight: ${300 + i * 100}; src: url("data:font/woff2;base64,${base64Of(110_000)}") format("woff2"); }`)
  for (let k = 0; rules.length < 715; k++) rules.push(`.c-${k} { display: flex; gap: ${k % 16}px; color: var(--ink-${k % 5}); }`)
  const body = Array.from({ length: 136 }, (_, i) => `<div class="flex"><img src="data:image/png;base64,${base64Of(300)}" alt=""><span>Agent ${i}</span></div>`).join('')
  return ['<!doctype html>', `<!-- the ${name} page at 1280px; every stylesheet, font and image inlined -->`, `<html lang="en"><head><meta charset="utf-8"><style>${rules[0]}`, ...rules.slice(1), `</style></head><body><main>${body}</main></body></html>`]
}
const capturesPatch = (): string => {
  const out: string[] = []
  for (const name of ['before', 'after', 'settled']) {
    const lines = capturedPage(name)
    out.push(`diff --git a/docs/design/capture-${name}.html b/docs/design/capture-${name}.html`, 'new file mode 100644', '--- /dev/null', `+++ b/docs/design/capture-${name}.html`, `@@ -0,0 +1,${lines.length} @@`, ...lines.map(l => `+${l}`))
  }
  for (const name of ['build.ts', 'settled.json', 'checks.ts', 'sealed.html'])
    out.push(`diff --git a/docs/design/${name} b/docs/design/${name}`, `--- a/docs/design/${name}`, `+++ b/docs/design/${name}`, '@@ -1,3 +1,3 @@', ' first', '-old', '+new', ' last')
  return `${out.join('\n')}\n`
}
test('#2948: a git apply of a 2,000 line patch of captured pages under docs/design is read whole and judged as before', withKit, async ($, on) => {
  const patch = capturesPatch()
  expect(patch.split('\n').length).toBeGreaterThanOrEqual(2000)
  expect(patch.match(/^diff --git /gm)?.length).toBe(7)
  expect(patch.length).toBeGreaterThan(2_000_000)
  const edited = Object.fromEntries(['build.ts', 'settled.json', 'checks.ts', 'sealed.html'].map(n => [`/w/slate/docs/design/${n}`, 'first\nold\nlast\n']))
  const w = world($, on, { files: { '/w/slate/design.patch': patch, ...edited } })
  const apply = { tool: 'Bash', command: 'git apply design.patch' }
  for (const extra of [{}, { agentId: 'agent-a1' }]) {
    const why = refusalOf(await call($, { ...apply, ...extra }))
    expect({ extra, held: why !== '', captures: ['before', 'after', 'settled'].every(n => why.includes(`capture-${n}.html`)) }).toEqual({ extra, held: true, captures: true })
  }
  expect(w.reads).toContain('/w/slate/design.patch')
  expect(w.ran).toEqual([])
  w.store['record:/w/slate|issue:978'] = { kind: 'skipped', at: T0, label: 'issue #978 in slate', reading: ISSUE_READING }
  for (const extra of [{}, { agentId: 'agent-a1' }]) expect(refusalOf(await call($, { ...apply, ...extra }))).toBe('')
  expect(w.ran.length).toBe(2)
})

// #2948: a program carrying a font inlined as base64 (a heredoc writing a captured page) was read for
// minutes by the mod hook file reader, whose one pattern read a long run to its end and back from
// every place in it: 4 to 5 s for 80,000 characters, about 200 s for this one. It is now read in
// linear time, in pieces, and the mod hook file the program names and rewrites is judged as it was.
test('#2948: a program holding a font inlined as base64 is read in time, and the mod hook file it rewrites is judged as before', withKit, async ($, on) => {
  const w = world($, on, { files: WITH_SCRATCH })
  w.ctl.shell = { [KEYS]: DRAWN_KEYS }
  const program = (font: string) =>
    `cd /w/slate && python3 - <<'EOF'\nimport subprocess\nsubprocess.run(['true'])\nfont = "${font}"\np = 'payload/mods/demo/hooks/keys.ts'\nopen(p, 'w').write(open(p).read() + 'x')\nEOF`
  const plain = refusalOf(await call($, { tool: 'Bash', command: program('') }))
  expect(plain).toContain('was undone')
  expect(w.files[KEYS]).toBe(KEYS_TEXT)
  const font = base64Of(400_000)
  expect(font.length).toBeGreaterThan(500_000)
  const withFont = refusalOf(await call($, { tool: 'Bash', command: program(font) }))
  expect(withFont.replace(/t\d+/g, 't')).toBe(plain.replace(/t\d+/g, 't'))
  expect(w.files[KEYS]).toBe(KEYS_TEXT)
})

// #2991: on 2026-11-14 a plain run of the design rounds skill's adapter suite (bash on
// test-score-adapters.sh) was held as a write of chrome.html, app/index.html, edit.html and view.html.
// The suite writes those only under its own mktemp folder, through python programs that add each
// name onto a folder in a variable (`open(ch + "/app/index.html", "w")`). Such a name looks absolute
// only to mentionedLookFiles; it is the variable's folder's, which the guard cannot read, so a script
// whose writes are not all named is judged by the names it spells from the top of the disk or home,
// as #2847 meant, and never by these. The suite below is lines 41 to 48 and 166 to 315 of the real
// one, word for word, the lines the SUITE_2991-LINES comment names. A test here cannot read the real
// file (its runner gives no way to), so tests/test-design-guard-suite-fixture.sh compares the two on
// every run and fails when they differ (#3231). Until #3231 it left out lines 41 to 45, which set
// SKILL and ADAPTER, so it ran make-settled.py and the adapter through variables it never set where
// the real suite sets both; that suite also fails a fixture leaving out a line that sets a variable
// it runs a script through. The one `${'$'}{` below is the template's spelling of a dollar sign
// before a brace.
// SUITE_2991-LINES payload/skills/design-rounds/score/test-score-adapters.sh 41-48 166-315
const SUITE_2991 = String.raw`
HERE="$(cd "$(dirname "${'$'}{BASH_SOURCE[0]}")" && pwd)"
SKILL="$(cd "$HERE/.." && pwd)"
SCORE="$HERE/design_score.py"
ADAPTER="$HERE/capture-web.mjs"
SWIFT_HELPER="$HERE/swiftui/DesignScoreTests/DesignScoreCapture.swift"
T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
pass=0; fail=0
if [ -z "$PW" ] || ! command -v node >/dev/null 2>&1 || [ ! -x "$CHROME_APP" ]; then
  unmeasured_part "no Playwright package, node or Chrome here, so a settled file was not scored end to end"
else
  CH="$T/chain"
  mkdir -p "$CH"
  cat > "$CH/chrome.html" <<'HTML'
<!doctype html>
<html lang="en"><head><meta charset="utf-8"><title>App</title>
<style>html, body { margin: 0; font: 16px/1.4 Helvetica, Arial, sans-serif; } header { height: 40px; background: #14213d; color: #fff; padding: 8px; } main { padding: 12px; }</style>
</head><body><header>App</header><main id="main"></main></body></html>
HTML
  cat > "$CH/builder.js" <<'JS'
function buildScreen(variant) {
  var box = document.createElement("div");
  var h = document.createElement("h1");
  h.textContent = window.HEADING || "Team capacity";
  var p = document.createElement("p");
  p.textContent = variant.day + ": " + window.DESIGN_FIXTURE.open[variant.day] + " calls open";
  box.append(h, p);
  return box;
}
JS
  printf '{"open": {"Tue": 42, "Wed": 17}}\n' > "$CH/fixture.json"
  cat > "$CH/settled.json" <<'JSON'
{"title": "Chain", "howFar": {"none": "A fixture design, with no further direction to take it in"}, "builder": "builder.js", "fixture": "fixture.json",
 "chrome": {"captured": "chrome.html", "from": "the fixture app, 2026-10-19", "slot": "#main", "width": 600},
 "frames": [{"id": "f1", "title": "Tuesday", "width": 600, "height": 200, "variant": {"day": "Tue"}},
            {"id": "f2", "title": "Wednesday", "width": 600, "height": 200, "variant": {"day": "Wed"}}],
 "decisions": [{"id": "D1", "decision": "The heading reads Team capacity", "requirement": "1",
                "frames": ["f1", "f2"], "check": "the h1 reads Team capacity"}],
 "exceptions": []}
JSON
  printf '%s\n' "window.DESIGN_CHECKS = [{id: 'D1', frames: ['f1', 'f2'], check: function (doc) { var h = doc.querySelector('h1'); return {ok: !!h && h.textContent === 'Team capacity', detail: h ? h.textContent : 'no heading'}; }}];" > "$CH/settled.checks.js"
  python3 "$SKILL/make-settled.py" "$CH/settled.json" "$CH/settled.html" > "$CH/make.log" 2>&1 \
    || bad "make-settled.py writes the chain's settled design" "$(cat "$CH/make.log")"
  # The app: the same chrome, the same builder and fixture, the frame chosen by ?frame=<id>.
  build_app() {  # build_app <heading>
    python3 - "$CH" "$1" <<'PY'
import json, sys
ch, heading = sys.argv[1], sys.argv[2]
page = open(ch + "/chrome.html").read()
script = ("<script>window.DESIGN_FIXTURE = %s; window.HEADING = %s;</script><script>%s</script>"
          "<script>var V = {f1: {day: 'Tue'}, f2: {day: 'Wed'}}[new URLSearchParams(location.search).get('frame')];"
          "document.getElementById('main').replaceChildren(buildScreen(V));</script>"
          % (open(ch + "/fixture.json").read(), json.dumps(heading), open(ch + "/builder.js").read()))
open(ch + "/app/index.html", "w").write(page.replace("</body>", script + "</body>"))
PY
  }
  mkdir -p "$CH/app"
  build_app "Team capacity"
  DESIGN_SCORE_PLAYWRIGHT="$PW" node "$ADAPTER" --design "$CH/settled.html" --build "file://$CH/app/index.html" \
    --fixture "$CH/fixture.json" --out "$CH/match" --channel chrome --repo "$APP" > "$CH/match.log" 2>&1; rc=$?
  if [ "$rc" -eq 0 ] && said "MATCHED: both halves are 100%" "$CH/match.log"; then ok; else bad "a settled file make-settled.py wrote, against an app drawing the same fixture, scores 100% on both halves (rc=$rc)" "$(cat "$CH/match.log")"; fi
  build_app "Capacity"
  DESIGN_SCORE_PLAYWRIGHT="$PW" node "$ADAPTER" --design "$CH/settled.html" --build "file://$CH/app/index.html" \
    --fixture "$CH/fixture.json" --out "$CH/off" --channel chrome --repo "$APP" > "$CH/off.log" 2>&1; rc=$?
  if [ "$rc" -eq 1 ] && said "UNMET D1" "$CH/off.log" && said "Capacity" "$CH/off.log"; then ok; else bad "the same app with its heading changed fails the decision, naming what it found (rc=$rc)" "$(cat "$CH/off.log")"; fi
  # The same design written from a builder whose screenShown throws on f2 (claude-config#1539): its f2 is
  # drawn without whatever screenShown draws, so it is not the design, and the score says so by frame in
  # the builder's own words, as no score, though the app draws exactly the same pictures.
  { cat "$CH/builder.js"; printf '%s\n' 'function screenShown(variant) { if (variant.day === "Wed") throw new Error("no partner list for Wed"); }'; } > "$CH/builder-shown.js"
  sed 's/"builder.js"/"builder-shown.js"/' "$CH/settled.json" > "$CH/settled-shown.json"
  cp "$CH/settled.checks.js" "$CH/settled-shown.checks.js"
  python3 "$SKILL/make-settled.py" "$CH/settled-shown.json" "$CH/settled-shown.html" > "$CH/make-shown.log" 2>&1 \
    || bad "make-settled.py writes the design whose screenShown throws on f2" "$(cat "$CH/make-shown.log")"
  build_app "Team capacity"
  DESIGN_SCORE_PLAYWRIGHT="$PW" node "$ADAPTER" --design "$CH/settled-shown.html" --build "file://$CH/app/index.html" \
    --fixture "$CH/fixture.json" --out "$CH/shown" --channel chrome --repo "$APP" > "$CH/shown.log" 2>&1; rc=$?
  if [ "$rc" -eq 2 ] && said "frame f2" "$CH/shown.log" && said "screenShown threw (no partner list for Wed)" "$CH/shown.log" && ! said "frame f1:" "$CH/shown.log"; then ok; else bad "a settled frame whose builder's screenShown throws is no score, naming that frame and the builder's words (rc=$rc)" "$(cat "$CH/shown.log")"; fi
fi

# --- 3g. the chain for a design whose frames were captured from different pages (claude-config#1474) ----
# One settled file, its f1 drawn in a page captured in edit mode and its f2 in one captured in view mode,
# as Bidspoke's lead validation design was (bidspoke#2590). The app draws each frame in the
# matching mode and scores 100% on both halves; drawing f2 in edit mode instead takes f2's picture below
# 100% and leaves f1's whole, so each frame is scored against its own page and no other.
if [ -z "$PW" ] || ! command -v node >/dev/null 2>&1 || [ ! -x "$CHROME_APP" ]; then
  unmeasured_part "no Playwright package, node or Chrome here, so a settled file of several captured pages was not scored end to end"
else
  MC="$T/multi"
  mkdir -p "$MC/app"
  cat > "$MC/edit.html" <<'HTML'
<!doctype html>
<html lang="en"><head><meta charset="utf-8"><title>App</title>
<style>html, body { margin: 0; font: 16px/1.4 Helvetica, Arial, sans-serif; } header { height: 40px; background: #14213d; color: #fff; padding: 8px; } main { padding: 12px; }</style>
</head><body><header>Editing lead 7</header><main id="main"></main></body></html>
HTML
  cat > "$MC/view.html" <<'HTML'
<!doctype html>
<html lang="en"><head><meta charset="utf-8"><title>App</title>
<style>html, body { margin: 0; font: 16px/1.4 Helvetica, Arial, sans-serif; } header { height: 64px; background: #2d6a4f; color: #fff; padding: 8px; } .card { margin: 24px; padding: 12px; background: #f6efe3; }</style>
</head><body><header>Lead 7</header><section class="card" id="card"></section></body></html>
HTML
  cat > "$MC/builder.js" <<'JS'
function buildScreen(variant) {
  var box = document.createElement("div");
  var h = document.createElement("h1");
  h.textContent = "Team capacity";
  var p = document.createElement("p");
  p.textContent = variant.day + ": " + window.DESIGN_FIXTURE.open[variant.day] + " calls open";
  box.append(h, p);
  return box;
}
JS
  printf '{"open": {"Tue": 42, "Wed": 17}}\n' > "$MC/fixture.json"
  cat > "$MC/settled.json" <<'JSON'
{"title": "Lead validation", "howFar": {"none": "A fixture design, with no further direction to take it in"}, "builder": "builder.js", "fixture": "fixture.json",
 "chromes": [{"name": "edit", "captured": "edit.html", "from": "the fixture app, edit mode, 2026-10-22", "slot": "#main", "width": 600},
             {"name": "view", "captured": "view.html", "from": "the fixture app, view mode, 2026-10-22", "slot": "#card", "width": 600}],
 "frames": [{"id": "f1", "title": "The panel, editing", "chrome": "edit", "width": 600, "height": 200, "variant": {"day": "Tue"}},
            {"id": "f2", "title": "The card", "chrome": "view", "width": 600, "height": 240, "variant": {"day": "Wed"}}],
 "decisions": [{"id": "D1", "decision": "The heading reads Team capacity", "requirement": "1",
                "frames": ["f1", "f2"], "check": "the h1 reads Team capacity"}],
 "exceptions": []}
JSON
  printf '%s\n' "window.DESIGN_CHECKS = [{id: 'D1', frames: ['f1', 'f2'], check: function (doc) { var h = doc.querySelector('h1'); return {ok: !!h && h.textContent === 'Team capacity', detail: h ? h.textContent : 'no heading'}; }}];" > "$MC/settled.checks.js"
  python3 "$SKILL/make-settled.py" "$MC/settled.json" "$MC/settled.html" > "$MC/make.log" 2>&1 \
    || bad "make-settled.py writes a settled design of several captured pages" "$(cat "$MC/make.log")"
  # The app's fixture route: the frame picked by ?frame=<id> is drawn in the page its mode shows, f1 in
  # edit mode and f2 in view mode, or, given edit, f2 in edit mode too.
  multi_app() {  # multi_app <f2's mode: view or edit>
    python3 - "$MC" "$1" <<'PY'
import json, sys
mc, f2 = sys.argv[1], sys.argv[2]
pages = {"edit": [open(mc + "/edit.html").read(), "main"], "view": [open(mc + "/view.html").read(), "card"]}
safe = lambda v: json.dumps(v).replace("</", "<\\/")
page = ("<!doctype html><html><head><meta charset=\"utf-8\"></head><body>"
        "<script>window.DESIGN_FIXTURE = %s;</script><script>%s</script><script>"
        "var frame = new URLSearchParams(location.search).get('frame');"
        "var mode = {f1: 'edit', f2: %s}[frame], day = {f1: 'Tue', f2: 'Wed'}[frame], P = %s[mode];"
        "var doc = new DOMParser().parseFromString(P[0], 'text/html');"
        "document.head.replaceWith(document.importNode(doc.head, true));"
        "document.body.replaceWith(document.importNode(doc.body, true));"
        "document.getElementById(P[1]).replaceChildren(buildScreen({day: day}));"
        "</script></body></html>"
        % (open(mc + "/fixture.json").read(), open(mc + "/builder.js").read(), safe(f2), safe(pages)))
open(mc + "/app/index.html", "w").write(page)
PY
  }
  multi_app view
  DESIGN_SCORE_PLAYWRIGHT="$PW" node "$ADAPTER" --design "$MC/settled.html" --build "file://$MC/app/index.html" \
    --fixture "$MC/fixture.json" --out "$MC/match" --channel chrome --repo "$APP" > "$MC/match.log" 2>&1; rc=$?
  if [ "$rc" -eq 0 ] && said "MATCHED: both halves are 100%" "$MC/match.log" && said "f1 .* wide in edit" "$MC/match.log" && said "f2 .* wide in view" "$MC/match.log"; then ok; else bad "a settled file of several captured pages, against an app drawing each frame in its own mode, scores 100% on both halves and names each frame's page (rc=$rc)" "$(cat "$MC/match.log")"; fi
  multi_app edit
  DESIGN_SCORE_PLAYWRIGHT="$PW" node "$ADAPTER" --design "$MC/settled.html" --build "file://$MC/app/index.html" \
    --fixture "$MC/fixture.json" --out "$MC/off" --channel chrome --repo "$APP" > "$MC/off.log" 2>&1; rc=$?
  if [ "$rc" -eq 1 ] && python3 -c 'import json,sys; s=json.load(open(sys.argv[1])); f={x["id"]: x for x in s["pictures"]["frames"]}; sys.exit(0 if f["f1"]["matched"] == f["f1"]["compared"] and f["f2"]["matched"] < f["f2"]["compared"] and f["f2"]["chrome"] == "view" else 1)' "$MC/off/score.json" 2>/dev/null; then ok; else bad "the same app drawing f2 in edit mode takes f2's picture below 100% and leaves f1's whole (rc=$rc)" "$(cat "$MC/off.log")"; fi
fi

# --- 3c. the same chain for a design with no product page around it (claude-config#1393) ---------------
`
const SUITE_2991_AT = '/w/slate/payload/skills/design-rounds/score/test-score-adapters.sh'
test('#2991: a suite whose programs write only under a folder in a variable runs; one writing a screen file by its full name is still held', withKit, async ($, on) => {
  const w = world($, on, { files: { [SUITE_2991_AT]: SUITE_2991, '/w/slate/app/index.html': '<main></main>\n' } })
  const plain = ['bash payload/skills/design-rounds/score/test-score-adapters.sh', `bash ${SUITE_2991_AT}`, 'cd /w/slate && bash payload/skills/design-rounds/score/test-score-adapters.sh 2>&1 | tail -5']
  const runs = [...plain.map(textStillRead), ...plain]
  for (const command of runs) expect({ command, why: refusalOf(await call($, { tool: 'Bash', command })) }).toEqual({ command, why: '' })
  expect(w.ran.length).toBe(runs.length)
  // Controls: the same suite's program writing the project's screen file by its full name, and its
  // own shell writing one, are held as before.
  for (const text of [
    SUITE_2991.replace('open(ch + "/app/index.html", "w")', 'open("/w/slate/app/index.html", "w")'),
    SUITE_2991.replace('open(mc + "/app/index.html", "w")', 'open("/w/slate/app/index.html", "w")'),
    `${SUITE_2991}printf x > /w/slate/app/index.html\n`,
  ]) {
    w.files[SUITE_2991_AT] = text
    const why = refusalOf(await call($, { tool: 'Bash', command: runs[0] }))
    expect({ held: why.includes(SKIP_QUESTION), named: why.includes('app/index.html') }).toEqual({ held: true, named: true })
  }
  // A name added onto a variable passes only where that variable holds a folder the script made with
  // mktemp -d: one holding the folder the script runs in, the checkout itself, or a value set anywhere
  // else, is judged where it lands, as before.
  for (const text of [
    SUITE_2991.replace('CH="$T/chain"', 'CH="$(pwd)"'),
    SUITE_2991.replace('CH="$T/chain"', 'CH=.'),
    SUITE_2991.replace('CH="$T/chain"', 'CH="$T/chain"\n  CH=/w/slate'),
    SUITE_2991.replace('T="$(mktemp -d)"', 'T="$(pwd)"'),
    SUITE_2991.replace('ch, heading = sys.argv[1], sys.argv[2]', 'ch, heading = ".", sys.argv[2]'),
    SUITE_2991.replace('ch, heading = sys.argv[1], sys.argv[2]', 'ch, heading = sys.argv[1], sys.argv[2]\nch = os.getcwd()'),
  ]) {
    w.files[SUITE_2991_AT] = text
    const why = refusalOf(await call($, { tool: 'Bash', command: runs[0] }))
    expect({ changed: text.split('\n').find((l, i) => l !== SUITE_2991.split('\n')[i]), held: why.includes(SKIP_QUESTION), named: why.includes('app/index.html') }).toEqual({ changed: text.split('\n').find((l, i) => l !== SUITE_2991.split('\n')[i]), held: true, named: true })
  }
  // Nor where the command tells mktemp where to make its folder.
  w.files[SUITE_2991_AT] = SUITE_2991
  expect(refusalOf(await call($, { tool: 'Bash', command: `TMPDIR=/w/slate/app ${runs[0]}` }))).toContain('app/index.html')
  // And a program whose name follows the shell's braces, which the shell fills in before it runs.
  w.files[SUITE_2991_AT] = `${SUITE_2991}python3 - <<PY\nopen("\${APP}/index.html", "w").write("x")\nPY\n`
  expect(refusalOf(await call($, { tool: 'Bash', command: runs[0] }))).toContain(SKIP_QUESTION)
  expect(w.ran.length).toBe(runs.length)
})

// #3057: on 2026-11-16 a run of payload/hooks/test-check-duplication.sh with a case writing
// src/feat.tsx inside a throwaway repository under the suite's own mktemp folder was held as a
// screen change. The suite below is the shape of that one: its folder from mktemp with a template,
// a repository made under it by a function, and files written after a cd into it.
const SUITE_3057 = String.raw`
WORKDIR="$(mktemp -d "${'$'}{TMPDIR:-/tmp}/claude-sync-work.dupcheck-test.XXXXXXXX")" || WORKDIR=""
trap 'rm -rf "$WORKDIR"' EXIT
G=(git -c user.name=t -c user.email=t@t)
mk_repo(){
  local name="$1"; shift
  local root="$WORKDIR/repo-$name"
  mkdir -p "$root"
  "${'$'}{G[@]}" init -q -b main "$root/work"
  (
    cd "$root/work" || exit 1
    mkdir -p "$(dirname "$1")"; printf '%s\n' "$2" > "$1"; shift 2
    "${'$'}{G[@]}" add -A; "${'$'}{G[@]}" commit -qm base
  ) >/dev/null 2>&1
  printf '%s' "$root/work"
}
W="$(mk_repo feat src/clean.ts 'export const clean = 1;')"
( cd "$W" && printf '%s\n' "x" > src/feat.tsx )
printf '%s\n' "x" > "$W/src/feat.tsx"
"${'$'}{G[@]}" -C "$W" add src/feat.tsx >/dev/null 2>&1
"${'$'}{G[@]}" -C "$W" commit -qm "feat copies a line" >/dev/null 2>&1
`
const SUITE_3057_AT = '/w/slate/payload/hooks/test-check-duplication.sh'
test('#3057: a suite running git through an array of plain words, handed a screen named file in its fixture repository, runs', withKit, async ($, on) => {
  const w = world($, on, { files: { [SUITE_3057_AT]: SUITE_3057, '/w/slate/src/feat.tsx': 'export const F = () => <main />\n' } })
  for (const command of ['timeout 600 bash payload/hooks/test-check-duplication.sh', 'bash payload/hooks/test-check-duplication.sh']) expect({ command, why: refusalOf(await call($, { tool: 'Bash', command })) }).toEqual({ command, why: '' })
  // Typed whole, the same command runs too.
  const typed = 'G=(git -c user.name=t)\ncd /w/slate/.claude/fixture && "${G[@]}" add src/feat.tsx'
  expect({ typed, why: refusalOf(await call($, { tool: 'Bash', command: typed })) }).toEqual({ typed, why: '' })
  expect(w.ran.length).toBe(3)
})

test('#3057 control: an array that writes, or whose words the guard cannot be sure of, is judged as before', withKit, async ($, on) => {
  const w = world($, on, { files: { '/w/slate/src/feat.tsx': 'export const F = () => <main />\n' } })
  const use = '"${G[@]}" -C "$W" add src/feat.tsx'
  for (const text of [
    // Read as it runs: a copy into the checkout's screen file.
    'G=(cp /tmp/x)\n"${G[@]}" src/feat.tsx\n',
    // Another value, or one the guard cannot be sure of, and the words are judged as before.
    `G=(git -c user.name=t)\nG=(cp /tmp/x)\n${use}\n`,
    `G=(git -c user.name=t)\nG+=(x)\n${use}\n`,
    `G=(git -c user.name=t)\nread -a G\n${use}\n`,
    `G=(git -c "$X")\n${use}\n`,
    `G=($T -c x)\n${use}\n`,
    `G=(FOO=1 git)\n${use}\n`,
    `${use}\nG=(git -c user.name=t)\n`,
    `G=(git -c user.name=t)\neval "$1"\n${use}\n`,
    `G=(git -c user.name=t)\ndeclare -n R=G\n${use}\n`,
    // A heredoc's body the spelling would reach is left as written.
    `G=(git -c user.name=t)\ncat > /tmp/notes.txt <<'EOF'\n"\${G[@]}" src/feat.tsx\nEOF\n${use}\n`,
  ]) {
    w.files[SUITE_3057_AT] = text
    const why = refusalOf(await call($, { tool: 'Bash', command: 'timeout 600 bash payload/hooks/test-check-duplication.sh' }))
    expect({ text, held: why.includes(SKIP_QUESTION), named: why.includes('src/feat.tsx') }).toEqual({ text, held: true, named: true })
  }
  expect(w.ran).toEqual([])
})

// #2991: on 2026-11-14 a builder made an untracked copy of the mods folder in its worktree
// (.claude/onemod) to run tools/check-mods.sh on one mod, and its rm -rf and mv of that copy were held
// because the copy's mod-kit/hooks/register.tsx "changes how the screen looks". A file git has never
// had in its index (never committed, never staged) is no screen of the product, so taking it away,
// by rm or as the source mv moves, passes, as #1933 already let a mod hook file's scratch copy go.
// What mv writes is judged as ever, and a tracked or staged file, or one git cannot answer for, stays held.
const ONEMOD = '/w/slate-wt/.claude/onemod'
const ONEMOD_FILES = {
  [`${ONEMOD}/mod-kit/hooks/register.tsx`]: 'export const register = () => <Box />\n',
  [`${ONEMOD}/mod-kit/hooks/card.tsx`]: 'export const Card = () => <Text>card</Text>\n',
  [`${ONEMOD}/mod-kit/.claude-plugin/plugin.json`]: '{ "name": "mod-kit" }\n',
}
test('#2991: taking away an untracked copy of the mods folder in a worktree runs; a tracked or staged screen file, a write, and a file git cannot answer for stay held', withKit, async ($, on) => {
  const w = world($, on, { cwd: '/w/slate-wt', files: { ...ONEMOD_FILES, '/w/slate-wt/app/page.tsx': 'export default function Page() { return <main /> }\n', [`${SCRATCH}/.keep`]: '' } })
  w.ctl.untracked = Object.keys(ONEMOD_FILES)
  const passes = [`rm -rf ${ONEMOD}`, 'rm -rf .claude/onemod', 'cd /w/slate-wt && rm -rf .claude/onemod', `mv ${ONEMOD} ${SCRATCH}/onemod`, `rm ${ONEMOD}/mod-kit/hooks/card.tsx`]
  for (const command of passes) expect({ command, why: refusalOf(await call($, { tool: 'Bash', command })) }).toEqual({ command, why: '' })
  expect(w.ran.length).toBe(passes.length)
  // Still held: the copy's file moved onto a screen path of the product, a tracked screen file taken
  // away beside the copy, the copy once one of its files is staged, and a file git cannot answer for.
  for (const [command, shown] of [
    [`mv ${ONEMOD}/mod-kit/hooks/card.tsx /w/slate-wt/app/card.tsx`, 'app/card.tsx'],
    ['rm -f /w/slate-wt/app/page.tsx', 'app/page.tsx'],
    [`rm -rf ${ONEMOD} /w/slate-wt/app`, 'app/page.tsx'],
  ] as [string, string][]) {
    const why = refusalOf(await call($, { tool: 'Bash', command }))
    expect({ command, held: why.includes(shown) }).toEqual({ command, held: true })
  }
  w.ctl.untracked = [`${ONEMOD}/mod-kit/hooks/card.tsx`]
  expect(refusalOf(await call($, { tool: 'Bash', command: `rm -rf ${ONEMOD}` }))).toContain('register.tsx')
  w.ctl.untracked = Object.keys(ONEMOD_FILES)
  w.ctl.lsFilesFails = true
  expect(refusalOf(await call($, { tool: 'Bash', command: `rm ${ONEMOD}/mod-kit/hooks/card.tsx` }))).toContain('card.tsx')
  expect(w.ran.length).toBe(passes.length)
})

// #2924: on 2026-11-13, in a repository with no screens, `bash milestone-candidates.sh <repo> --like
// "Design round guard holds a command that only mentions page.html"` was held as a write of a file
// named by that sentence: every argument a script is handed was judged as a write of it (#1586). A
// shell script whose own commands, as mod-kit reads them, write only names its own text spells or
// temporary files it made, take nothing that runs later from outside (eval, a command a variable
// names, a trap body unread, a file sourced unread), and run no other script, cannot write what it
// is handed, so its arguments are not judged as writes. The fixture copies the real script's lines
// that write or read in (its folder idiom, the sourced catch-all.sh, both mktemp files and the trap
// that removes them, and a python program handed the title), with its scoring left out.
const MC_DIR = `${HOME}/.claude/skills/milestone`
const MC = `${MC_DIR}/milestone-candidates.sh`
const MC_TEXT = [
  'set -uo pipefail',
  'HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"',
  'if [[ ! -f "$HERE/catch-all.sh" ]]; then',
  '  echo "Cannot resolve the holding pen\'s name: $HERE/catch-all.sh is missing. Refusing to guess it." >&2',
  '  exit 6',
  'fi',
  'source "$HERE/catch-all.sh"',
  'repo="${1:-}"',
  // A test holding ||, which mod-kit keeps whole since #3021; before, it split the test there and
  // read `"$repo" == --* ]]` as a command, a command a value names.
  'if [[ -z "$repo" || "$repo" == --* ]]; then',
  '  echo "Usage: milestone-candidates.sh <owner/name> --like \\"<the idea\'s title>\\"" >&2',
  '  exit 2',
  'fi',
  'shift',
  'like=""',
  'closed_since=""',
  'while [[ $# -gt 0 ]]; do',
  '  case "$1" in',
  '    --like) like="${2:-}"; shift 2 ;;',
  '    --closed-since) closed_since="${2:-}"; shift 2 ;;',
  '    *) echo "Unknown option: $1" >&2; exit 2 ;;',
  '  esac',
  'done',
  'gh_err="$(mktemp)"',
  "trap 'rm -f \"$gh_err\"' EXIT",
  'issues_raw="$(gh issue list --repo "$repo" --state open --json number,title 2>"$gh_err")"',
  'closed_file=""',
  'if [[ -n "$closed_since" ]]; then',
  '  closed_file="$(mktemp)"',
  "  trap 'rm -f \"$gh_err\" \"$closed_file\"' EXIT",
  '  gh issue list --repo "$repo" --state closed --json number,title >"$closed_file" 2>"$gh_err"',
  'fi',
  "siblings_out=\"$(printf '%s' \"$issues_raw\" | python3 -c '",
  'import json, sys',
  'like, catch_all = sys.argv[1], sys.argv[2]',
  'closed_path = sys.argv[3] if len(sys.argv) > 3 else ""',
  'if closed_path:',
  '    with open(closed_path, errors="replace") as fh:',
  '        print(len(json.loads(fh.read() or "[]")))',
  'print(like, catch_all)',
  "' \"$like\" \"$CATCH_ALL\" \"$closed_file\" 2>\"$gh_err\")\"",
  'printf \'%s\\n\' "$siblings_out"',
  '',
].join('\n')
const CATCH_ALL_TEXT = 'CATCH_ALL="Ungrouped"\nis_catch_all() {\n  local norm_want\n  norm_want="$(printf \'%s\' "$1" | tr \'A-Z\' \'a-z\')"\n  [[ "$norm_want" == "ungrouped" ]]\n}\n'
const MC_FILES = { [MC]: MC_TEXT, [`${MC_DIR}/catch-all.sh`]: CATCH_ALL_TEXT }
const MC_RUN = (like: string, script = MC) => `bash ${script} "danwright32/claude-config" --like "${like}"`

test('#2924: a sentence naming a page handed to a shell script that cannot write what it is handed runs', withKit, async ($, on) => {
  const w = world($, on, { files: MC_FILES })
  const commands = [
    MC_RUN('Design round guard holds a command that only mentions page.html'),
    `${MC_RUN('Design round guard holds a shell command that only mentions a page file name')} | grep -v "^OPEN-MILESTONE" | tail -20`,
    `bash ~/.claude/skills/milestone/milestone-candidates.sh "danwright32/claude-config" --like "Fix the header in app/page.tsx" --closed-since 2026-11-01`,
    `cd ${MC_DIR} && bash milestone-candidates.sh danwright32/claude-config --like app/page.tsx`,
  ]
  for (const command of commands) expect({ command, why: refusalOf(await call($, { tool: 'Bash', command })) }).toEqual({ command, why: '' })
  expect(w.ran.length).toBe(commands.length)
})

test('#2924 control: a script that may write what it is handed, or that the guard cannot read whole, is still held as writing its argument', withKit, async ($, on) => {
  const at = (n: string) => `${MC_DIR}/${n}.sh`
  // Each one line added to the real shape, or one part of it taken away, and what it does.
  const variants: Record<string, string> = {
    // The argument written, copied onto, emptied, taken away or moved onto, as a plain write is.
    copies: `${MC_TEXT}cp "$HERE/t.html" "$like"\n`,
    redirects: `${MC_TEXT}printf '<main/>' > "$like"\n`,
    removes: `${MC_TEXT}rm -f "$like"\n`,
    moves: `${MC_TEXT}mv "$gh_err" "$like"\n`,
    // Through a variable that also holds a temporary file, a function, or a folder the argument names.
    reused: `${MC_TEXT}gh_err="$like"\nprintf x > "$gh_err"\n`,
    function: `${MC_TEXT}keep() { cat > "$1"; }\nkeep "$like" < "$gh_err"\n`,
    cds: `${MC_TEXT}cd "$like" && printf x > index.html\n`,
    // What runs later from text: eval, a command a variable names, a trap body naming it.
    evals: `${MC_TEXT}eval "$like"\n`,
    named: `${MC_TEXT}"$@"\n`,
    traps: `${MC_TEXT}trap 'rm -f "$like"' EXIT\n`,
    trapVar: `${MC_TEXT}cleanup="rm -f $like"\ntrap "$cleanup" EXIT\n`,
    // A program whose writes are not all named, and another script handed it.
    program: `${MC_TEXT}python3 -c 'import sys; open(sys.argv[1], "w").write("x")' "$like"\n`,
    runs: `${MC_TEXT}bash "$HERE/other.sh" "$like"\n`,
    xargs: `${MC_TEXT}printf '%s' "$like" | xargs -I{} cp "$gh_err" {}\n`,
    // Inline code the shell writes the argument into, with no word after it (#4332).
    inlineCode: `${MC_TEXT}deno eval "Deno.writeTextFileSync('$like', '<main/>')"\n`,
    // A file sourced that is not there, or that itself writes the argument.
    unsourced: MC_TEXT.replace('source "$HERE/catch-all.sh"', 'source "$HERE/missing.sh"'),
    sourcedWrites: MC_TEXT.replace('source "$HERE/catch-all.sh"', 'source "$HERE/writes.sh"'),
    // The folder idiom after a cd, which may then name another folder.
    cdFirst: `cd /tmp\n${MC_TEXT}`,
  }
  const files: Record<string, string> = { ...MC_FILES, [at('writes')]: `${CATCH_ALL_TEXT}printf x > "$2"\n` }
  for (const [n, text] of Object.entries(variants)) files[at(n)] = text
  const w = world($, on, { files })
  for (const n of Object.keys(variants)) {
    const command = MC_RUN('Fix the header in app/page.tsx', at(n))
    const why = refusalOf(await call($, { tool: 'Bash', command }))
    expect({ n, held: why.includes(SKIP_QUESTION) && why.includes('app/page.tsx') }).toEqual({ n, held: true })
  }
  // A python script, whose writes are not read this way, and a shell script that is not there.
  for (const command of ['python3 /w/slate/scripts/check.py --title "Fix app/page.tsx"', 'bash /w/slate/scripts/absent.sh --like "Fix app/page.tsx"']) {
    const why = refusalOf(await call($, { tool: 'Bash', command }))
    expect({ command, held: why.includes(SKIP_QUESTION) }).toEqual({ command, held: true })
  }
  expect(w.ran).toEqual([])
})

// #3017: on 2026-11-15 the conflict fixes for #3008 and #3011 in this guard's own hooks/register.ts
// were held as look changes (design-round-guard:toolu_01KmiW39jfkxkeHsC7KYRzb7 and
// toolu_01UJepFgEhh5JTiFYp8davXi): the merge had left rules.ts beside it as text no reader can follow,
// and a mod hook file read beside one was judged whole as drawing. The guard draws nothing, so its
// hook files are judged as code; a mod registering a band, a pane or a card stays held. Shaped after
// the guard: register.ts toasts and logs, rules.ts holds the conflict, hooks/mod-kit holds a copy.
const DRG = '/w/slate/payload/mods/design-round-guard'
const DRG_REL = 'payload/mods/design-round-guard/hooks'
const DRG_RULES_OURS = 'export const tooLong = (what: string): boolean => {\n  if (what.length > 3) {\n    return true\n  }\n  return false\n}\n'
const DRG_RULES_CONFLICT = DRG_RULES_OURS.replace('  if (what.length > 3) {\n', "<<<<<<< HEAD\n  if (what.length > 3) {\n=======\n  if (what.length > 3 && what !== 'ok') {\n>>>>>>> main\n")
const DRG_LOG = "  $.ui.log('design-round-guard: refused', { to: 'debug' })"
const DRG_REGISTER = [
  "import type { EngineInterface } from 'claude-code'",
  "import { tooLong } from './rules.ts'",
  'export const refuse = async ($: EngineInterface, what: string) => {',
  "  if (tooLong(what)) await $.ui.toast('Blocked an edit that changes the look.')",
  DRG_LOG,
  '}',
  '',
].join('\n')
const DRG_FILES = {
  [`${DRG}/.claude-plugin/plugin.json`]: '{ "name": "design-round-guard" }',
  [`${DRG}/hooks/register.ts`]: DRG_REGISTER,
  [`${DRG}/hooks/rules.ts`]: DRG_RULES_CONFLICT,
  [`${DRG}/hooks/mod-kit/hold.ts`]: 'export const hold = async (ms: number) => ms\n',
  [`${SCRATCH}/.keep`]: '',
}
const DRG_LOGIC = { tool: 'Edit', file_path: `${DRG}/hooks/register.ts`, old_string: 'tooLong(what)', new_string: 'tooLong(what.trim())' }

test('#3017: an edit, a shell write and a conflict rewrite of a hook file of a mod that draws nothing pass beside a sibling no reader can follow', withKit, async ($, on) => {
  const w = world($, on, {
    files: { ...DRG_FILES },
    blobs: {
      [`/w/slate :2:${DRG_REL}/register.ts`]: DRG_REGISTER,
      [`/w/slate :3:${DRG_REL}/register.ts`]: DRG_REGISTER.replace("'debug'", "'transcript'"),
      [`/w/slate :2:${DRG_REL}/rules.ts`]: DRG_RULES_OURS,
      [`/w/slate :3:${DRG_REL}/rules.ts`]: DRG_RULES_OURS.replace('> 3', '> 5'),
    },
  })
  expect(refusalOf(await call($, DRG_LOGIC))).toBe('')
  // The conflict written again, and this branch's side of both files taken, as #3008's fix was.
  for (const command of [`git checkout --conflict=diff3 -- ${DRG_REL}/register.ts`, `git checkout --ours -- ${DRG_REL}/register.ts ${DRG_REL}/rules.ts`])
    expect({ command, why: refusalOf(await call($, { tool: 'Bash', command })) }).toEqual({ command, why: '' })
  // A shell write there, judged by what it leaves once it ran.
  w.ctl.shell = { [`${DRG}/hooks/register.ts`]: String(w.files[`${DRG}/hooks/register.ts`]).replace("'debug'", "'transcript'") }
  expect(refusalOf(await call($, { tool: 'Bash', command: `sed -i '' 's/debug/transcript/' ${DRG_REL}/register.ts` }))).toBe('')
  expect(w.ran.length).toBe(4)
  expect(w.asked).toEqual([])
})

test('#3017: beside a sibling no reader can follow, a mod registering a band, a pane or a card, or an edit adding one, is still held', withKit, async ($, on) => {
  const surfaces = [
    "  await $.modkit.bandRow({ mod: 'g', id: 'x', slot: 'steps', lines: [] })",
    "  await $.modkit.pane({ mod: 'g', id: 'x', lines: [] })",
    "  await $.modkit.card({ toolUseId: 'x', title: what })",
  ]
  const w = world($, on, { files: { ...DRG_FILES } })
  const held = (input: Record<string, unknown>) => call($, input).then(r => refusalOf(r).includes(SKIP_QUESTION))
  for (const line of surfaces) {
    // Registered in register.ts itself.
    w.files[`${DRG}/hooks/register.ts`] = DRG_REGISTER.replace(DRG_LOG, line)
    expect({ line, own: await held(DRG_LOGIC) }).toEqual({ line, own: true })
    // Registered only in a copy inside its hooks folder.
    w.files[`${DRG}/hooks/register.ts`] = DRG_REGISTER
    w.files[`${DRG}/hooks/mod-kit/band.ts`] = `export const show = async ($: never) => {\n${line}\n}\n`
    expect({ line, copy: await held(DRG_LOGIC) }).toEqual({ line, copy: true })
    delete w.files[`${DRG}/hooks/mod-kit/band.ts`]
    // Added by the edit itself.
    expect({ line, added: await held({ tool: 'Edit', file_path: `${DRG}/hooks/register.ts`, old_string: DRG_LOG, new_string: line }) }).toEqual({ line, added: true })
  }
  // A pane opened from a plain JavaScript file beside it (lessons review).
  w.files[`${DRG}/hooks/open.mjs`] = "export const open = ($) => $.ui.open({ id: 'panel' })\n"
  expect(await held(DRG_LOGIC)).toBe(true)
  delete w.files[`${DRG}/hooks/open.mjs`]
  // A panel drawn through JSX beside it.
  w.files[`${DRG}/hooks/panel.tsx`] = 'export const Panel = () => <Box />\n'
  expect(await held(DRG_LOGIC)).toBe(true)
  expect(w.ran).toEqual([])
})

// #3027: #3017's drawsNothing read every file in the folders inside a mod's hooks folder on every
// judgement of a hook .ts change, used or not. They are read only when the judgement needs them (a
// sibling no reader can follow), once per mod for the call; a comment only edit, or any edit in a mod
// read whole, reads none of them.
test('#3027: the folders inside a mod hooks folder are read only when the draws nothing check needs them, once per mod for the call', withKit, async ($, on) => {
  const HOLD = `${DRG}/hooks/mod-kit/hold.ts`
  const w = world($, on, {
    files: { ...DRG_FILES, [`${DRG}/hooks/rules.ts`]: DRG_RULES_OURS },
    blobs: { [`/w/slate :2:${DRG_REL}/register.ts`]: DRG_REGISTER, [`/w/slate :2:${DRG_REL}/rules.ts`]: DRG_RULES_OURS },
  })
  const holdReads = () => w.reads.filter(p => p === HOLD).length
  // Read whole: a logic edit and a comment only edit read nothing inside.
  expect(refusalOf(await call($, DRG_LOGIC))).toBe('')
  expect(refusalOf(await call($, { tool: 'Edit', file_path: `${DRG}/hooks/register.ts`, old_string: DRG_LOG, new_string: `  // say so\n${DRG_LOG}` }))).toBe('')
  expect(holdReads()).toBe(0)
  // A sibling no reader can follow: needed, and read once for the call however many files it judges.
  w.files[`${DRG}/hooks/rules.ts`] = DRG_RULES_CONFLICT
  expect(refusalOf(await call($, DRG_LOGIC))).toBe('')
  expect(holdReads()).toBe(1)
  expect(refusalOf(await call($, { tool: 'Bash', command: `git checkout --ours -- ${DRG_REL}/register.ts ${DRG_REL}/rules.ts` }))).toBe('')
  expect(holdReads()).toBe(2)
})

// #3920: a reader shaped after mod-kit's hooks/commands.ts, which draws nothing, in a mod that draws
// (DEMO_FILES' register.tsx and card.ts), as a merge left it: both sides change only its logic. The
// lines in conflict open a block each, so no reader can follow the file while the markers stand.
const READER = `${DEMO}/commands.ts`
const READER_REL = 'payload/mods/demo/hooks/commands.ts'
const READER_IF = '  if (command.length > 3) {\n'
const READER_IF_THEIRS = "  if (command.length > 3 && command !== 'ok') {\n"
const READER_OURS = `export const words = (command: string): string[] => {\n${READER_IF}    return command.split(' ')\n  }\n  return []\n}\n`
const marked = (ours: string, theirs: string) => `<<<<<<< HEAD\n${ours}=======\n${theirs}>>>>>>> main\n`
const READER_MARKED = marked(READER_IF, READER_IF_THEIRS)
const READER_FILES = { ...DEMO_FILES, [READER]: READER_OURS.replace(READER_IF, READER_MARKED) }
const READER_SIDES = { [`/w/slate :2:${READER_REL}`]: READER_OURS, [`/w/slate :3:${READER_REL}`]: READER_OURS.replace(READER_IF, READER_IF_THEIRS) }
const READER_BOTH = "  if (command.length > 5 && command !== 'ok') {\n"
const resolveReader = (to: string) => ({ tool: 'Edit', file_path: READER, old_string: READER_MARKED, new_string: to })
// The mod's panel and its line builder, each left in conflict by the same merge.
const PANEL = `${DEMO}/register.tsx`
const PANEL_REL = 'payload/mods/demo/hooks/register.tsx'
const PANEL_ON = "  on('session.start', async ($, e, next) => {\n"
const PANEL_MARKED = marked(PANEL_ON, PANEL_ON.replace('session.start', 'session.end'))
const LINES_REL = 'payload/mods/demo/hooks/card.ts'
const LINES_EACH = '  card.steps.forEach((s, i) => {\n'
const LINES_DIVIDED = `${LINES_EACH}    if (i > 0) lines.push({ divider: true })\n`
const LINES_MARKED = marked(LINES_EACH, LINES_DIVIDED)
const CONFLICT_UNREAD = "could not read this branch's side of every such file"

test("#3920: an Edit, MultiEdit or Write resolving the conflict a merge left in a mod hook file that draws nothing passes, judged against this branch's side, and so does one beside other hook files the merge left in conflict", withKit, async ($, on) => {
  const w = world($, on, { files: { ...READER_FILES }, blobs: { ...READER_SIDES } })
  expect(refusalOf(await call($, resolveReader(READER_BOTH)))).toBe('')
  expect(refusalOf(await call($, { tool: 'MultiEdit', file_path: READER, edits: [{ old_string: READER_MARKED, new_string: READER_IF_THEIRS }] }))).toBe('')
  expect(refusalOf(await call($, { tool: 'Write', file_path: READER, content: READER_OURS.replace(READER_IF, READER_BOTH) }))).toBe('')
  expect(w.ran.length).toBe(3)
  // The panel and the line builder in conflict too: each is read from this branch's side.
  w.files[PANEL] = DRAWS_TEXT.replace(PANEL_ON, PANEL_MARKED)
  w.blobs[`/w/slate :2:${PANEL_REL}`] = DRAWS_TEXT
  w.files[LINES] = LINES_TEXT.replace(LINES_EACH, LINES_MARKED)
  w.blobs[`/w/slate :2:${LINES_REL}`] = LINES_TEXT
  expect(refusalOf(await call($, resolveReader(READER_BOTH)))).toBe('')
  expect(w.ran.length).toBe(4)
  expect(w.asked).toEqual([])
  // Each side is asked for once, and only of a file holding a conflict: keys.ts is never asked for.
  const sidesRead = w.gitRuns.filter(r => r.includes('cat-file blob :2:'))
  expect(new Set(sidesRead.slice(3))).toEqual(new Set([READER_REL, PANEL_REL, LINES_REL].map(rel => `git -C /w/slate cat-file blob :2:${rel}`)))
  expect(sidesRead.length).toBe(6)
  // A file holding no conflict asks git nothing.
  w.files[READER] = READER_OURS
  w.files[PANEL] = DRAWS_TEXT
  w.files[LINES] = LINES_TEXT
  const asked = w.gitRuns.length
  expect(refusalOf(await call($, { tool: 'Edit', file_path: READER, old_string: 'command.length > 3', new_string: 'command.length > 4' }))).toBe('')
  expect(w.gitRuns.slice(asked).filter(r => r.includes('cat-file') || r.includes('REBASE_HEAD'))).toEqual([])
})

test("#3920: a resolution that brings in drawing code this branch's side lacks is still held, in the reader and in the mod's line builder", withKit, async ($, on) => {
  const w = world($, on, { files: { ...READER_FILES }, blobs: { ...READER_SIDES } })
  const held = (input: Record<string, unknown>) => call($, input).then(r => refusalOf(r).includes(SKIP_QUESTION))
  // A run of styled text built in the reader, by the Edit that takes the markers out and by a Write.
  const ROW = "export const row = (t: string) => [{ text: t, color: 'warning' }]\n"
  const HEAD = 'export const words = (command: string): string[] => {\n'
  expect(await held({ tool: 'Edit', file_path: READER, old_string: `${HEAD}${READER_MARKED}`, new_string: `${ROW}${HEAD}${READER_IF}` })).toBe(true)
  expect(await held({ tool: 'Write', file_path: READER, content: `${READER_OURS}${ROW}` })).toBe(true)
  // The line builder the panel draws from: the other side's divider is asked about, this branch's own lines pass.
  w.files[LINES] = LINES_TEXT.replace(LINES_EACH, LINES_MARKED)
  w.blobs[`/w/slate :2:${LINES_REL}`] = LINES_TEXT
  w.blobs[`/w/slate :3:${LINES_REL}`] = LINES_TEXT.replace(LINES_EACH, LINES_DIVIDED)
  const lines = (to: string) => ({ tool: 'Edit', file_path: LINES, old_string: LINES_MARKED, new_string: to })
  expect(await held(lines(LINES_DIVIDED))).toBe(true)
  expect(w.ran).toEqual([])
  expect(await held(lines(LINES_EACH))).toBe(false)
  expect(w.ran.length).toBe(1)
})

test("#3920: a conflict resolved one hunk at a time passes edit by edit where nothing drawn changes, and the Edit taking the last markers out with drawing code brought in is still held", withKit, async ($, on) => {
  const LAST = '  return []\n'
  const LAST_MARKED = marked(LAST, "  return ['']\n")
  const TWO = READER_OURS.replace(READER_IF, READER_MARKED).replace(LAST, LAST_MARKED)
  const ROW = "export const row = (t: string) => [{ text: t, color: 'warning' }]\n"
  const w = world($, on, { files: { ...DEMO_FILES, [READER]: TWO }, blobs: { ...READER_SIDES } })
  const held = (input: Record<string, unknown>) => call($, input).then(r => refusalOf(r).includes(SKIP_QUESTION))
  // The second hunk first, which leaves the first standing, its lines opening a block each (#1756).
  const second = { tool: 'Edit', file_path: READER, old_string: LAST_MARKED, new_string: "  return ['']\n" }
  expect(await held(second)).toBe(false)
  w.files[READER] = edited(TWO, second)
  const HEAD = 'export const words = (command: string): string[] => {\n'
  expect(await held({ tool: 'Edit', file_path: READER, old_string: `${HEAD}${READER_MARKED}`, new_string: `${ROW}${HEAD}${READER_IF}` })).toBe(true)
  expect(await held(resolveReader(READER_BOTH))).toBe(false)
  // The first hunk first, which leaves the second standing between lines that close.
  w.files[READER] = TWO
  expect(await held(resolveReader(READER_BOTH))).toBe(false)
  w.files[READER] = edited(TWO, resolveReader(READER_BOTH))
  expect(await held({ tool: 'Edit', file_path: READER, old_string: `${LAST_MARKED}}\n`, new_string: `${LAST}}\n${ROW}` })).toBe(true)
  expect(await held({ tool: 'Edit', file_path: READER, old_string: LAST_MARKED, new_string: LAST })).toBe(false)
  expect(w.ran.length).toBe(4)
})

test("#3920: an Edit or Write resolving a conflict in a screen file is judged against this branch's side: one changing what it draws is still held, one changing only data or nothing passes", withKit, async ($, on) => {
  const RESULT_REL = 'src/app/my-offers/result/page.tsx'
  const MAIN = '    <main className="p-4">\n'
  const MAIN_MARKED = marked(MAIN, MAIN.replace('p-4', 'p-8'))
  const BAND = "    await $.modkit.bandRow({ mod: 'demo', id: 'steps', slot: 'steps', lines: cardLines(card) as never })\n"
  const BAND_MARKED = marked(BAND, BAND.replace("slot: 'steps'", "slot: 'top'"))
  const w = world($, on, {
    files: { ...DEMO_FILES, [RESULT]: RESULT_TEXT.replace(MAIN, MAIN_MARKED), [PANEL]: DRAWS_TEXT.replace(BAND, BAND_MARKED) },
    blobs: { [`/w/slate :2:${RESULT_REL}`]: RESULT_TEXT, [`/w/slate :2:${PANEL_REL}`]: DRAWS_TEXT },
  })
  const held = (input: Record<string, unknown>) => call($, input).then(r => refusalOf(r).includes(SKIP_QUESTION))
  // An app page: the other side's wider padding is asked about, by Edit and by Write.
  expect(await held({ tool: 'Edit', file_path: RESULT, old_string: MAIN_MARKED, new_string: MAIN.replace('p-4', 'p-8') })).toBe(true)
  expect(await held({ tool: 'Write', file_path: RESULT, content: RESULT_TEXT.replace('p-4', 'p-8') })).toBe(true)
  // A mod's panel: the other side's slot for its band row is asked about.
  expect(await held({ tool: 'Edit', file_path: PANEL, old_string: BAND_MARKED, new_string: BAND.replace("slot: 'steps'", "slot: 'top'") })).toBe(true)
  expect(w.ran).toEqual([])
  // This branch's own lines kept, or a data prop alone changed with them, show nothing new.
  expect(await held({ tool: 'Edit', file_path: RESULT, old_string: MAIN_MARKED, new_string: MAIN })).toBe(false)
  expect(await held({ tool: 'Write', file_path: RESULT, content: RESULT_TEXT.replace('xbc={xbc}', "xbc={leadXbc ?? ''}") })).toBe(false)
  expect(await held({ tool: 'Edit', file_path: PANEL, old_string: BAND_MARKED, new_string: BAND })).toBe(false)
  expect(w.ran.length).toBe(3)
})

test("#3920: with this branch's side of a conflict not to be read (no such side in the index, git failing, a rebase under way), the edit is held as before and the refusal says why", withKit, async ($, on) => {
  // Changed on the other side only, as git holds a file this branch deleted: stages 1 and 3 alone.
  const w = world($, on, { files: { ...READER_FILES }, blobs: { [`/w/slate :3:${READER_REL}`]: READER_SIDES[`/w/slate :3:${READER_REL}`] as string } })
  const why = async (input: Record<string, unknown> = resolveReader(READER_BOTH)) => refusalOf(await call($, input))
  const none = await why()
  expect(none).toContain(SKIP_QUESTION)
  expect(none).toContain(CONFLICT_UNREAD)
  expect(none).toContain(`git cat-file blob :2:${READER_REL} exited 128: fatal: path '${READER_REL}' is in the index, but not at stage 2`)
  // No side of it in the index at all: conflict markers in a file git holds merged, or does not hold.
  delete w.blobs[`/w/slate :3:${READER_REL}`]
  expect(await why()).toContain(`git cat-file blob :2:${READER_REL} exited 128: fatal: path ':2:${READER_REL}' does not exist`)
  // git not run at all, or its answer too long to read whole.
  Object.assign(w.blobs, READER_SIDES)
  w.ctl.gitBlob = 'throws'
  expect(await why()).toContain(`git cat-file blob :2:${READER_REL} could not be run`)
  w.ctl.gitBlob = 'truncated'
  expect(await why()).toContain(`git cat-file blob :2:${READER_REL} gave more than could be read whole`)
  w.ctl.gitBlob = undefined
  expect(await why()).toBe('')
  // A rebase under way, where the side git keeps as this branch's is the branch rebased onto: no
  // side is asked for. Nor where git cannot say whether one is under way.
  const REBASING = '/w/slate rev-parse --verify --quiet REBASE_HEAD^{commit}'
  const sidesRead = () => w.gitRuns.filter(r => r.includes('cat-file')).length
  const before = sidesRead()
  w.gitSays[REBASING] = `${'3f5c1cd5a8'.repeat(4)}\n`
  const rebase = await why()
  expect(rebase).toContain(SKIP_QUESTION)
  expect(rebase).toContain(CONFLICT_UNREAD)
  expect(rebase).toContain('a rebase is under way')
  w.gitSays[REBASING] = { fails: 'fatal: not a git repository', code: 128 }
  expect(await why()).toContain('whether a rebase is under way could not be read: git rev-parse --verify --quiet REBASE_HEAD^{commit} exited 128: fatal: not a git repository')
  w.gitSays[REBASING] = 'throws'
  expect(await why()).toContain('whether a rebase is under way could not be read: git rev-parse --verify --quiet REBASE_HEAD^{commit} could not be run')
  expect(sidesRead()).toBe(before)
  delete w.gitSays[REBASING]
  // Another hook file in conflict whose side cannot be read leaves the mod unread: held, naming that file.
  w.files[PANEL] = DRAWS_TEXT.replace(PANEL_ON, PANEL_MARKED)
  const beside = await why()
  expect(beside).toContain(SKIP_QUESTION)
  expect(beside).toContain(CONFLICT_UNREAD)
  expect(beside).toContain(`git cat-file blob :2:${PANEL_REL} exited 128`)
  expect(beside.includes(`git cat-file blob :2:${READER_REL} `)).toBe(false)
  // A screen file alike: its own side not to be read, it is judged against the conflict, saying why.
  const RESULT_REL = 'src/app/my-offers/result/page.tsx'
  const MAIN = '    <main className="p-4">\n'
  w.files[RESULT] = RESULT_TEXT.replace(MAIN, marked(MAIN, MAIN.replace('p-4', 'p-8')))
  const page = await why({ tool: 'Write', file_path: RESULT, content: RESULT_TEXT })
  expect(page).toContain(SKIP_QUESTION)
  expect(page).toContain(CONFLICT_UNREAD)
  expect(page).toContain(`git cat-file blob :2:${RESULT_REL} exited 128`)
  expect(w.ran.length).toBe(1)
})

test('#3017: an untracked scratch copy of a rendering mod file is judged as #2991 left it: written, held; taken away, run', withKit, async ($, on) => {
  const w = world($, on, { cwd: '/w/slate-wt', files: { ...ONEMOD_FILES, [`${SCRATCH}/.keep`]: '' } })
  w.ctl.untracked = Object.keys(ONEMOD_FILES)
  const write = { tool: 'Write', file_path: `${ONEMOD}/mod-kit/hooks/register.tsx`, content: 'export const register = () => <Box padding={2} />\n' }
  expect(refusalOf(await call($, write))).toContain(SKIP_QUESTION)
  expect(w.ran).toEqual([])
  expect(refusalOf(await call($, { tool: 'Bash', command: `rm -rf ${ONEMOD}` }))).toBe('')
  expect(w.ran.length).toBe(1)
})

// #3022: a git apply was judged by every look changing name its patch's text mentions, not only the
// files it changes: measured 2026-11-14 on a patch adding captured pages under docs/design, whose
// added lines named stylesheets and pages the patch never touched. A patch is now read through
// mod-kit's patch reader (hooks/mod-kit/patch.ts) and judged by the files it changes, placed as git
// apply and patch place them. A patch the reader cannot read whole, and a command whose folder cannot
// be followed, are judged by every name they mention, as before (failing closed).
test('#3022: a patch is judged by the files it changes, never by a name its text only mentions', withKit, async ($, on) => {
  const mentions = '--- a/README.md\n+++ b/README.md\n@@ -1 +1,2 @@\n x\n+see app/page.tsx and app/globals.css\n'
  const changes = '--- a/app/page.tsx\n+++ b/app/page.tsx\n@@ -1 +1 @@\n-x\n+y\n'
  const broken = '--- a/README.md\n+++ b/README.md\n@@ -1 +1,5 @@\n x\n+see app/page.tsx\n'
  const w = world($, on, { files: { '/w/slate/mentions.patch': mentions, '/w/slate/changes.patch': changes, '/w/slate/broken.patch': broken, '/w/slate/docs/.keep': '' } })
  const why = async (command: string) => refusalOf(await call($, { tool: 'Bash', command }))
  // Changes only README.md: runs, for git apply and patch alike.
  for (const command of ['git apply mentions.patch', 'patch -p1 < mentions.patch', 'git apply --index /w/slate/mentions.patch'])
    expect({ command, why: await why(command) }).toEqual({ command, why: '' })
  // Changes app/page.tsx: held, from the top of the checkout and from a folder inside it, and in reverse.
  for (const command of ['git apply changes.patch', 'cd /w/slate/docs && git apply ../changes.patch', 'git apply -R changes.patch', 'patch -p1 < changes.patch'])
    expect({ command, named: (await why(command)).includes('app/page.tsx') }).toEqual({ command, named: true })
  // A patch whose hunk does not add up is read for every name it mentions, as before.
  expect((await why('git apply broken.patch')).includes('app/page.tsx')).toBe(true)
  // A checkout the disk cannot answer for: read for every name it mentions, as before.
  w.files['/w/locked/repo/mentions.patch'] = mentions
  expect((await why('cd /w/locked/repo && git apply mentions.patch')).includes('app/page.tsx')).toBe(true)
  expect(w.ran.length).toBe(3)
})

// #3022: the untracked removal pass (#1933, #2991) ran one git ls-files per file, so rm -rf of a large
// screen folder spawned hundreds of git calls. Git is now asked once per checkout for the whole set,
// and answers for each file as before: an untracked folder taken away runs, one with a tracked file in
// it stays held, and one git cannot answer for stays held.
test('#3022: taking away a folder of untracked screen files asks git once for the whole set', withKit, async ($, on) => {
  const big = Object.fromEntries(Array.from({ length: 40 }, (_, i) => [`${ONEMOD}/screens/s${i}/page.tsx`, 'export default () => <main />\n']))
  const w = world($, on, { cwd: '/w/slate-wt', files: { ...big, [`${SCRATCH}/.keep`]: '' } })
  w.ctl.untracked = Object.keys(big)
  const lsFiles = () => w.gitRuns.filter(r => / ls-files -z -- /.test(r)).length
  expect(refusalOf(await call($, { tool: 'Bash', command: `rm -rf ${ONEMOD}` }))).toBe('')
  expect(lsFiles()).toBe(1)
  expect(w.ran.length).toBe(1)
  // One of them tracked: held, naming it, still in one run.
  w.ctl.untracked = Object.keys(big).filter(f => !f.includes('/s7/'))
  expect(refusalOf(await call($, { tool: 'Bash', command: `rm -rf ${ONEMOD}` }))).toContain('s7/page.tsx')
  expect(lsFiles()).toBe(2)
  // Git cannot answer: held.
  w.ctl.untracked = Object.keys(big)
  w.ctl.lsFilesFails = true
  expect(refusalOf(await call($, { tool: 'Bash', command: `rm ${ONEMOD}/screens/s3/page.tsx ${ONEMOD}/screens/s4/page.tsx` }))).toContain('page.tsx')
  expect(w.ran.length).toBe(1)
})

// #3144: on 2026-11-17 a read only query run through a database command line tool as a python
// module (`T=<table>; <python> -m <cli> sql -q "select count(*) as n from $T; select * from $T limit
// 8"`) was held as changing how the screen looks. Measured through this file on 2026-11-18: neither
// the word select, the two statements nor the shell variable alone was held; the `*` and a variable
// the command sets, together, were. mod-kit follows the variable to its literal value and places the
// pattern that makes in the command's folder, but hands the word on as written, and the guard read
// a word holding `$T` as a name no rule reads. Spelled through the value the command gives the
// variable, it is judged as the same word written out is: a pattern naming no look changing file
// runs, one that may name one is held as before.
test('#3144: a pattern spelled through a variable the command sets is judged by its value: a read only query runs, a look changing pattern is still held', withKit, async ($, on) => {
  const w = world($, on, { cwd: '/w/slate' })
  const CLI = '/opt/homebrew/Cellar/db-cli/3.27.0/libexec/bin/python -m db.cli._app sql -c c'
  for (const command of [
    `T=db.sc.tbl; ${CLI} -q "select count(*) as n from $T; select * from $T limit 8"`,
    `T=db.sc.tbl; ${CLI} -q "select count(*) as n from $T"`,
    `T=db.sc.tbl && ${CLI} -q "select * from \${T} limit 8"`,
    `T=db.sc.tbl; python3 scripts/q.py "select count(*) from $T"`,
    `T=db.sc.tbl; npx db-cli query "select * from $T"`,
  ])
    expect({ command, why: refusalOf(await call($, { tool: 'Bash', command })) }).toEqual({ command, why: '' })
  expect(w.ran.length).toBe(5)
  // The nearest look changes written the same way are still held: a pattern whose value may name a
  // screen or style file, a glob the variable holds (#1953), and a variable the command never sets,
  // sets twice, or builds from another value.
  for (const command of [
    `T=tsx; ${CLI} "app/*.$T"`,
    `T=.css; npx prettier --write "app/*$T"`,
    `A=app; B=css; npx prettier --write "$A/*.$B"`,
    `P='app/*page*'; python3 scripts/gen.py $P`,
    `${CLI} -q "select * from $T"`,
    `T=a; T=.tsx; npx prettier --write "app/*$T"`,
    `T="$X.css"; npx prettier --write "app/*$T"`,
    // Lessons review: a variable the command also changes another way than a whole literal
    // assignment holds another value when the tool runs. mod-kit already places none of the first
    // seven; the rest it placed, spelled from `txt`.
    ...[
      'T+=sx',
      'for T in tsx; do true; done',
      'read T < f',
      'printf -v T tsx',
      'unset T',
      'mapfile T < f',
      'getopts ab T',
      'let T=txt',
      '((T=txt))',
      'declare T',
      'local T',
      'typeset T',
      'export -n T',
    ].map(change => `T=txt; ${change}; npx prettier --write "app/*.$T"`),
    // Lessons review at d77d5c0: an assignment the tool is not handed the value of. Each spells
    // `app/*.md` from the text, but the shell hands the tool `app/*` (T empty), or may.
    ...[
      'npx prettier --write "app/*$T"; T=.md',
      'T=.md npx prettier --write "app/*$T"',
      '(T=.md); npx prettier --write "app/*$T"',
      '{ T=.md; }; npx prettier --write "app/*$T"',
      'false && T=.md; npx prettier --write "app/*$T"',
      'true || T=.md; npx prettier --write "app/*$T"',
      'T=.md & npx prettier --write "app/*$T"',
      'echo x | T=.md; npx prettier --write "app/*$T"',
      'if false; then T=.md; fi; npx prettier --write "app/*$T"',
      'while false; do T=.md; done; npx prettier --write "app/*$T"',
      'case x in y) T=.md;; esac; npx prettier --write "app/*$T"',
      'f() { T=.md; }; npx prettier --write "app/*$T"',
    ],
  ]) {
    const why = refusalOf(await call($, { tool: 'Bash', command }))
    expect({ command, held: why.includes(SKIP_QUESTION) || why.includes('could not be followed') || why.includes('could not check') }).toEqual({ command, held: true })
  }
  expect(w.ran.length).toBe(5)
})

test('#5709: the way to try first is given only where the respelled command passes outright. One whose pass still needs a record kept, or a mod hook file read again once it ran, is told no way, since neither is known before it is sent, and a hold that is only for a record that could not be kept is told none', withKit, async ($, on) => {
  const worded = GUARD_TEXT.replace('print a secret.', 'print a secret, and told Dan.')
  const w = world($, on, {
    files: { ...DEMO_FILES, [GUARD_HOOK]: GUARD_TEXT, [`${SCRATCH}/.keep`]: '', '/w/slate/tools/says.sh': 'echo ok\n', '/w/slate/tools/writes.sh': "printf 'a{}' > app/page.tsx\n", '/w/slate/app/page.tsx': 'x\n' },
    blobs: { [`/w/slate HEAD:${GUARD_REL}`]: worded },
  })
  const WAY = 'send this command again'
  const TRIED = 'If it is held then too'
  const PAGE = 'app/page.tsx changes how the screen looks'
  const saidTo = async (command: string, extra: Record<string, unknown> = {}) => refusalOf(await call($, { tool: 'Bash', command, ...extra }))
  const checked = async (command: string) => String(((await $.tool.check({ tool: 'Bash', input: { command } } as never)) as { reason?: string }).reason ?? '')
  const both = [{}, { agentId: 'agent-a1' }]
  const plain = await saidTo('bash -n tools/writes.sh')
  expect({ held: plain.includes(PAGE), way: plain.includes('with the check spelled `/bin/bash -n tools/writes.sh`: only') && plain.includes(TRIED) }).toEqual({ held: true, way: true })
  expect(await saidTo('/bin/bash -n tools/writes.sh')).toBe('')
  expect(w.ran.length).toBe(1)
  const RESTORE = `git checkout HEAD -- ${GUARD_REL}`
  w.ctl.storeSetFailKey = 'auto:'
  for (const extra of both) {
    const said = await saidTo(`${RESTORE} && bash -n tools/says.sh`, extra)
    expect({ extra, heldForTheRecord: said.includes(UNRECORDED), way: said.includes(WAY), triedFirst: said.includes(TRIED) }).toEqual({ extra, heldForTheRecord: true, way: false, triedFirst: false })
  }
  expect((await saidTo(`${RESTORE} && /bin/bash -n tools/says.sh`)).includes(UNRECORDED)).toBe(true)
  w.ctl.storeSetFailKey = undefined
  for (const extra of both) {
    const said = await saidTo(`${RESTORE} && bash -n tools/writes.sh`, extra)
    expect({ extra, held: said.includes(PAGE), way: said.includes(WAY), triedFirst: said.includes(TRIED) }).toEqual({ extra, held: true, way: false, triedFirst: false })
  }
  const preview = await checked(`${RESTORE} && bash -n tools/writes.sh`)
  expect({ held: preview.includes(PAGE), way: preview.includes(WAY) }).toEqual({ held: true, way: false })
  expect(w.ran.length).toBe(1)
  expect(autosOf(w)).toEqual([])
  expect(await saidTo(`${RESTORE} && /bin/bash -n tools/writes.sh`)).toBe('')
  expect({ ran: w.ran.length, kept: autosOf(w).map(a => a.why.includes('and told Dan')) }).toEqual({ ran: 2, kept: [true] })
  w.ctl.storeSetFailKey = 'auto:'
  expect((await saidTo(`${RESTORE} && /bin/bash -n tools/writes.sh`)).includes(UNRECORDED)).toBe(true)
  w.ctl.storeSetFailKey = undefined
  expect(w.ran.length).toBe(2)
  const SED = "sed -i '' 's/bold: true/bold: false/' payload/mods/demo/hooks/card.ts"
  for (const extra of both) {
    const said = await saidTo(`${SED}; bash -n tools/writes.sh`, extra)
    expect({ extra, held: said.includes(PAGE), way: said.includes(WAY), triedFirst: said.includes(TRIED) }).toEqual({ extra, held: true, way: false, triedFirst: false })
  }
  expect(w.ran.length).toBe(2)
  w.ctl.shell = { [LINES]: LINES_TEXT.replace('bold: true', 'bold: false') }
  const undone = await saidTo(`${SED}; /bin/bash -n tools/writes.sh`)
  expect({ ran: w.ran.length, undone: undone.includes('payload/mods/demo/hooks/card.ts was undone'), putBack: w.files[LINES] === LINES_TEXT }).toEqual({ ran: 3, undone: true, putBack: true })
  w.ctl.shell = {}
  expect(w.logged.filter(l => l.text.includes('could not be read, so the refusal does not say'))).toEqual([])
})
