import { expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { STORED_FORMAT, TWO_VERSION_ROWS, WINDOW_ROWS, askInput, offerProblem, pickedBy, pickerFault, pickerOf, pickerRows, readOffer, storedOffer } from '../hooks/offer.ts'
import { rowsAt } from '../hooks/mod-kit/shown.ts'
import { PAGE_WAITING, documentOf, pageOf } from '../hooks/page.ts'
import { NOT_SHOWN_LINES } from '../hooks/page-state.ts'
import { TOLD_BEFORE, tooOldLine } from '../hooks/records.ts'
import { STORE_VERSIONS_SINCE, TRIES } from '../hooks/versions.ts'
import offerSample from './bigger-is-better-offer.fixture.ts'
import { NONE, TWO, TWO_APART, TWO_APART_QUESTION, TWO_DELETES, TWO_DELETES_QUESTION, TWO_QUESTION, settledOffer, withPath } from './fixtures.ts'
import { FORMAT_1_PICKED } from './stored-format-1.ts'
import { FORMAT_3_CHOSE, FORMAT_3_DECLINED, FORMAT_3_PICKED } from './stored-format-3.ts'
import { DIR, KIT, OLD_RELEASE, T0, ask, atRest, engine, handed, offer, offeredUnread, said, start, world, type W } from './world.ts'

// The picker of two versions, one decision a test, on the settled design's own sample offer
// (docs/design/bigger-is-better-offer.html). Its facts are labeled lines laid out by mod-kit's
// hooks/questionlayout.ts, because the phone app shows a question in a proportional font and can
// draw neither columns nor rules (#4501); the tests named #4501 hold D5, D6 and D7. D13, D16, D17
// and D18 are proved elsewhere, as the design says: D13 by the tests of the Explain in a page
// answer below, D16 by mod-kit's rowsAt tests, D17 by mod-kit's tests/questionlayout.test.ts and
// tests/test-mod-question-layout.sh, and D18 by tests/asked.test.ts.

const SAMPLE = settledOffer(offerSample)
const sample = () => readOffer(SAMPLE)
const question = (input: unknown = SAMPLE) => pickerOf(readOffer(input)).question
const lines = (input: unknown = SAMPLE) => question(input).split('\n')
// Each fact of the question: the lines between two blank lines, the recommendation left out.
const facts = (input: unknown = SAMPLE) =>
  question(input)
    .split('\n\n')
    .slice(0, -1)
    .map(fact => fact.split('\n'))
// The label each fact is said under: its first line, less the version a joined line names after it.
const labels = (input: unknown = SAMPLE) => facts(input).map(([first = '']) => first.replace(/, (as asked|bigger|both): .*$/, ''))
const BOX_DRAWING = /[─-╿]/

test('the picker of the settled sample is these lines, to the character', () => {
  expect(question()).toBe(
    [
      'Risk',
      'As asked: a stale figure for up to a minute',
      'Bigger: the new query may get a figure wrong (checked against the old page)',
      '',
      'Recurring cost',
      'Both: none',
      '',
      'You get (now 4.1 s)',
      'As asked: Loads in 3.7 s (10% faster)',
      'Bigger: Loads in 0.6 s (85% faster)',
      '',
      'Recommended: Bigger. It makes the page as fast as it can go, at no new cost.',
    ].join('\n'),
  )
})

test('D1: each version shows its risk and its recurring cost, and no size, no safety controls and no line of what it does', () => {
  expect(labels()).toEqual(['Risk', 'Recurring cost', 'You get (now 4.1 s)'])
  const text = question()
  for (const absent of ['Size', 'Safety controls', 'none touched', SAMPLE.asked.what, SAMPLE.bigger.what]) expect(text).not.toContain(absent)
})

test('D2: the words ceiling and promise never appear, whatever the ceiling rests on', () => {
  expect(question()).not.toMatch(/ceiling|promis/i)
  expect(question(TWO)).not.toMatch(/ceiling|promis/i)
})

test('D3: no fact is labeled Stops at', () => {
  expect(question()).not.toContain('Stops at')
})

test('D4: a Takes away fact shows, first, only when a version takes away something people use', () => {
  expect(question()).not.toContain('Takes away')
  const biting = withPath(SAMPLE, 'bigger.removes', ['the export to a spreadsheet'])
  expect(labels(biting)).toEqual(['Takes away', 'Risk', 'Recurring cost', 'You get (now 4.1 s)'])
  expect(facts(biting)[0]).toEqual(['Takes away, as asked: nothing', 'Takes away, bigger: the export to a spreadsheet'])
})

test('D4: the things a version takes away are said on its one line, with a semicolon between them', () => {
  const two = withPath(SAMPLE, 'asked.removes', ['the old export', 'the print view'])
  expect(facts(two)[0]).toEqual(['Takes away, as asked: the old export; the print view', 'Takes away, bigger: nothing'])
})

test('#4501: a fact is its label on a line of its own, then a line for each version that starts with the version, and nothing is placed by spaces', () => {
  expect(facts().map(fact => fact.map(line => line.replace(/: .*$/, ':')))).toEqual([
    ['Risk', 'As asked:', 'Bigger:'],
    ['Recurring cost', 'Both:'],
    ['You get (now 4.1 s)', 'As asked:', 'Bigger:'],
  ])
  for (const input of [SAMPLE, TWO, TWO_DELETES])
    for (const line of lines(input)) {
      expect(line).not.toMatch(/ {2}/)
      expect(line).toBe(line.trim())
    }
})

test('#4501: one blank line stands between each two facts and above the recommendation, and no rule is drawn', () => {
  const all = lines()
  expect(all.filter(line => line === '')).toHaveLength(facts().length)
  expect(question()).not.toContain('\n\n\n')
  expect(all.slice(-2)).toEqual(['', 'Recommended: Bigger. It makes the page as fast as it can go, at no new cost.'])
  for (const input of [SAMPLE, TWO, TWO_DELETES]) expect(question(input)).not.toMatch(BOX_DRAWING)
})

test('#4501: where the facts apart would take more than the rows of two versions, each label is joined to its lines, and where that is still too tall the facts close up', () => {
  // Three facts stand apart, four are joined, and five are joined with no blank line between them.
  expect(question(TWO_APART)).toBe(TWO_APART_QUESTION)
  expect(question(TWO)).toBe(TWO_QUESTION)
  expect(question(TWO_DELETES)).toBe(TWO_DELETES_QUESTION)
  expect([TWO_APART, TWO, TWO_DELETES].map(input => rowsAt(question(input)))).toEqual([13, 14, 12])
  for (const input of [TWO_APART, TWO, TWO_DELETES]) expect(pickerFault(readOffer(input))).toBeUndefined()
})

test('D8: a fact the same in both versions is said once, on a line that starts Both', () => {
  expect(facts()[1]).toEqual(['Recurring cost', 'Both: none'])
  expect(question().match(/none/g)).toHaveLength(1)
  expect(facts(withPath(SAMPLE, 'bigger.removes', ['the print view']))[2]).toEqual(['Recurring cost, both: none'])
})

test('D9: You get compares both versions, the figure they start from in its label and each change after its result', () => {
  expect(facts()[2]).toEqual(['You get (now 4.1 s)', 'As asked: Loads in 3.7 s (10% faster)', 'Bigger: Loads in 0.6 s (85% faster)'])
})

test('D9: an offer with no figure to start from and no change has a You get fact of the two results alone', () => {
  const plain = withPath(withPath(withPath(SAMPLE, 'now', undefined), 'asked.change', undefined), 'bigger.change', undefined)
  const wordsOnly = withPath(withPath(plain, 'asked.gets', { text: 'a shorter wait' }), 'bigger.promises', { text: 'no visible wait' })
  expect(facts(wordsOnly)[2]).toEqual(['You get', 'As asked: a shorter wait', 'Bigger: no visible wait'])
})

test('D10: there is no question sentence and no opening line: the question starts with the label of its first fact', () => {
  expect(lines()[0]).toBe('Risk')
  expect(lines().some(l => l.trimEnd().endsWith('?'))).toBe(false)
  expect(question()).not.toContain('number goal')
})

test('D11: the recommendation is the last line, and names the version and gives the reason', () => {
  expect(lines().at(-1)).toBe('Recommended: Bigger. It makes the page as fast as it can go, at no new cost.')
  expect(lines(withPath(SAMPLE, 'recommended', 'asked')).at(-1)).toBe('Recommended: As asked. It makes the page as fast as it can go, at no new cost.')
})

test('D12: three answers, labels only, the recommended one first and marked', () => {
  expect(pickerOf(sample()).options).toEqual([
    { label: 'Bigger (Recommended)', description: '' },
    { label: 'As asked', description: '' },
    { label: 'Explain in a page', description: '' },
  ])
  expect(pickerOf(readOffer(withPath(SAMPLE, 'recommended', 'asked'))).options.map(o => o.label)).toEqual(['As asked (Recommended)', 'Bigger', 'Explain in a page'])
  expect(question()).not.toContain('Explain in a page')
})

test('D12: an answer is read by its label, wherever it stands, and Explain in a page is no pick of a version', () => {
  expect(pickedBy(sample(), 'Bigger (Recommended)')).toBe('bigger')
  expect(pickedBy(sample(), 'As asked')).toBe('asked')
  expect(pickedBy(sample(), 'Explain in a page')).toBe('explain')
  const asked = readOffer(withPath(SAMPLE, 'recommended', 'asked'))
  expect(pickedBy(asked, 'As asked (Recommended)')).toBe('asked')
  expect(pickedBy(asked, 'Bigger')).toBe('bigger')
  // The label of the other recommendation is words he typed, and no pick.
  expect(pickedBy(asked, 'Bigger (Recommended)')).toBeUndefined()
  expect(pickedBy(asked, 'As asked')).toBeUndefined()
})

test('D14: the settled picker is 25 rows of dialog in a 24 row window, so only its top blank row is above the edge', () => {
  expect(rowsAt(question())).toBe(12)
  expect(pickerRows(pickerOf(sample()))).toEqual({ question: 12, options: 3, dialog: 10, total: 25, hidden: 1 })
  expect(WINDOW_ROWS).toBe(24)
  expect(pickerFault(sample())).toBeUndefined()
})

test('D14: a picker whose first line would still be in the window is taken at 15 rows of question, and refused at 16 naming the fields that run past a row', () => {
  // Five facts, with a risk, the things taken away and the reason each running to a second row.
  const five = withPath(withPath(SAMPLE, 'bigger.removes', ['the export to a spreadsheet', 'the print view', 'the weekly email', 'the saved filters']), 'bigger.removesPaths', ['src/report/old-query.ts', 'src/report/old-range.ts'])
  const fits = withPath(withPath(five, 'asked.risk', 'a stale figure for up to a minute, on a page somebody may be reading a total from'), 'reason', `${SAMPLE.reason} Nothing else about the page changes.`)
  expect(rowsAt(question(fits))).toBe(15)
  // The number the skill gives a session is the one the refusal turns on.
  expect(TWO_VERSION_ROWS).toBe(15)
  expect(pickerFault(readOffer(fits))).toBeUndefined()
  const tall = withPath(fits, 'bigger.recurringCost', 'about 5 dollars a month')
  expect(offerProblem(tall)).toBeUndefined()
  expect(rowsAt(question(tall))).toBe(16)
  const fault = pickerFault(readOffer(tall))
  expect(fault).toContain('its picker would not reach Dan as written')
  expect(fault).toContain('16 rows')
  expect(fault).toContain('up to 15')
  // The Takes away fact is there only for the bigger version's four entries, so their two rows are counted with the row the other version's line takes.
  expect(fault).toContain(`"bigger.removes" (3 rows, with the other version's line of that fact)`)
  expect(fault).toContain('"asked.risk" (2 rows)')
  expect(fault).toContain('"bigger.risk" (2 rows)')
  expect(fault).toContain('"reason" (2 rows)')
  expect(fault).not.toContain('"asked.recurringCost"')
  expect(fault).not.toContain('"bigger.recurringCost"')
  expect(fault).toContain('Nothing was stored')
})

test('D15: the chip reads Two versions', () => {
  expect(pickerOf(sample()).header).toBe('Two versions')
})

// ---- Offers already in the store ----

for (const kept of [FORMAT_3_PICKED, FORMAT_3_DECLINED])
  test(`an offer that format 3 stored as ${kept.state} reads whole under this version, the paths each version deletes and what explains it with it, and its picker is refused naming the answer Dan gave`, KIT, async ($, on) => {
    const stored = engine({ [`offer:${kept.id}`]: kept })
    expect(await storedOffer(stored.$ as never, kept.id)).toEqual(kept)
    const w = world($, on)
    await start($, w)
    w.store[`offer:${kept.id}`] = JSON.parse(JSON.stringify(kept))
    const r = await ask($, askInput(kept.id, pickerOf(kept.offer as never)))
    expect(r.deny).toContain(`Offer ${kept.id} was already answered: Dan chose ${FORMAT_3_CHOSE[kept.id as keyof typeof FORMAT_3_CHOSE]}.`)
    expect(w.asked).toEqual([])
    expect(w.logs).toEqual([])
  })

test('an offer of two versions that format 1 stored, still waiting, is asked with what it holds: no line of what the version asked for gets, and no page to explain it', KIT, async ($, on) => {
  const waiting = { ...FORMAT_1_PICKED, id: 'f1waiting', state: 'pending', picked: undefined }
  const w = world($, on)
  await start($, w)
  w.store['offer:f1waiting'] = JSON.parse(JSON.stringify(waiting))
  const own = pickerOf(waiting.offer as never)
  expect(own.options.map(o => o.label)).toEqual(['Bigger (Recommended)', 'As asked'])
  expect(own.question.split('\n').filter(l => l.startsWith('You get'))).toEqual(['You get, bigger: the page loads in 0.4 seconds'])
  expect(pickedBy(waiting.offer as never, 'Explain in a page')).toBeUndefined()
  w.ctl.answer = 'As asked'
  const r = await ask($, askInput('f1waiting', own))
  expect(r.deny).toBeUndefined()
  expect(w.store['offer:f1waiting']).toMatchObject({ v: 1, state: 'picked', picked: { picked: 'asked', recommended: 'bigger' } })
  expect(said(r)).toContain('Dan chose As asked: build the version he asked for')
})

// ---- D13: the Explain in a page answer ----

const AT = new Date(T0).toISOString()
const PAGE = `${DIR}/pages/o1.html`

test('D13: choosing Explain in a page records no pick, writes the page from the stored offer, and hands the same question back', KIT, async ($, on) => {
  const w = world($, on)
  await start($, w)
  const call = handed(await offer($, SAMPLE))
  w.ctl.answer = 'Explain in a page'
  const r = await ask($, call)
  expect(r.deny).toBeUndefined()
  expect(w.store['offer:o1']).toMatchObject({ v: STORED_FORMAT, state: 'pending' })
  expect(STORED_FORMAT).toBe(4)
  expect((w.store['offer:o1'] as { picked?: unknown }).picked).toBeUndefined()
  expect(w.decisions().map(l => l.kind)).toEqual(['offered', 'explained'])
  expect(w.decisions()[1]).toMatchObject({ kind: 'explained', offer: 'o1', page: PAGE, route: 'Artifact', listed: ['Artifact'] })
  // The page is the stored offer's own, drawn by pageOf and by nothing else.
  expect(w.pages[PAGE]).toBe(pageOf(sample() as never, (w.store['offer:o1'] as { at: string }).at, 'o1'))
  expect(w.pages[PAGE]).toContain(PAGE_WAITING)
  const told = said(r)
  expect(told).toContain('Dan chose Explain in a page, which is no pick')
  expect(told).toContain('offer o1 is still waiting on his choice')
  expect(told).toContain(PAGE)
  expect(told).toContain('private')
  expect(told).toContain(`with the Artifact tool (file_path "${PAGE}")`)
  // A publish opened the page by itself on both Macs when it was measured (2026-12-12), so the
  // session is told to open nothing: no command, no browser and no open action.
  expect(told).not.toMatch(/open -a|Google Chrome|open action|then open/)
  expect(told).toContain('the guard refuses a publish of that file once it is changed')
  expect(told).toContain(`AskUserQuestion with ${JSON.stringify(call)}`)
  expect(w.store['page:o1']).toMatchObject({ v: 1, offer: 'o1', state: 'asked' })
})

test('an offered line says Dan was shown the picker, and the explained line after it claims no page shown: it says where the page was written and which tool publishes it', KIT, async ($, on) => {
  const w = world($, on)
  await start($, w)
  const call = handed(await offer($, SAMPLE))
  expect(w.decisions()[0]).toMatchObject({ kind: 'offered', offer: 'o1', shown: 'picker' })
  w.ctl.answer = 'Explain in a page'
  await ask($, call)
  expect(w.decisions()[1]).toEqual({ v: 1, kind: 'explained', at: AT, session: 's1', headless: false, offer: 'o1', page: PAGE, route: 'Artifact', listed: ['Artifact'] })
})

// ---- The page as backup to nothing, and the picker as backup to the page (#4195) ----

type Call = ReturnType<typeof handed>
// The call the guard hands over where the page was not shown: the same facts, the line that says
// so and why, and no answer that asks for the page.
const unshownCall = (call: Call, why: keyof typeof NOT_SHOWN_LINES): Call => {
  const q = call.questions[0] as { question: string; options: { label: string }[] }
  return { ...call, questions: [{ ...q, question: `${q.question}\n${NOT_SHOWN_LINES[why]}`, options: q.options.filter(o => o.label !== 'Explain in a page') }] }
}
const SERVED = ['Bash', 'Read', 'AskUserQuestion', 'mcp__claude-artifacts__publish_version', 'mcp__claude-artifacts__publish_files', 'mcp__claude-artifacts__edit_version', 'mcp__claude-artifacts__read_artifact']
const publish = async ($: Parameters<typeof ask>[0], tool: string, input: object) => (await $.tool.call({ tool, tool_use_id: 'p1', ...input } as never)) as { deny?: string; context?: string[] }

test('R13: when the page cannot be written, Explain in a page says so, claims no page, and hands over the picker that tells Dan the page was not shown and why', KIT, async ($, on) => {
  const w = world($, on)
  await start($, w)
  const call = handed(await offer($, SAMPLE))
  w.ctl.pageFails = true
  w.ctl.answer = 'Explain in a page'
  const r = await ask($, call)
  expect(w.pages[PAGE]).toBeUndefined()
  expect(w.decisions().map(l => l.kind)).toEqual(['offered', 'page-not-shown'])
  expect(w.decisions()[1]).toMatchObject({ kind: 'page-not-shown', offer: 'o1', shown: 'picker', why: 'unwritten' })
  expect(w.store['offer:o1']).toMatchObject({ state: 'pending' })
  expect(w.store['page:o1']).toMatchObject({ state: 'unshown', why: 'unwritten' })
  expect(w.logs.join(' ')).toContain('write the page that explains offer o1')
  const told = said(r)
  expect(told).toContain('no page was written')
  expect(told).not.toContain('Publish')
  expect(told).toContain(`AskUserQuestion with ${JSON.stringify(unshownCall(call, 'unwritten'))}`)
})

test('in a session with the claude-artifacts tools and no Artifact tool, the page is written as one whole document and the session is told to publish that text with the tool it has, under the page\'s own name', KIT, async ($, on) => {
  const w = world($, on)
  w.ctl.tools = SERVED
  await start($, w)
  const call = handed(await offer($, SAMPLE))
  w.ctl.answer = 'Explain in a page'
  const told = said(await ask($, call))
  const whole = documentOf(sample() as never, (w.store['offer:o1'] as { at: string }).at, 'o1')
  expect(w.pages[PAGE] === whole).toBe(true)
  expect(whole.startsWith('<!DOCTYPE html>\n')).toBe(true)
  expect(told).toContain('mcp__claude-artifacts__publish_version')
  expect(told).toContain('title exactly "Two versions of making the report page faster"')
  expect(told).toContain('no slug')
  // The text to send is handed over whole, since a session may not be let read the guard's folder.
  expect(told.includes(whole)).toBe(true)
  expect(told).toContain(PAGE)
  expect(told).not.toMatch(/Artifact tool|open -a|Google Chrome|open action|then open/)
  expect(told).toContain(`AskUserQuestion with ${JSON.stringify(call)}`)
  expect(w.decisions()[1]).toMatchObject({ kind: 'explained', offer: 'o1', page: PAGE, route: 'mcp__claude-artifacts__publish_version' })
})

test('in a session whose only publishing tool takes a page from a file, the session is told to copy the page unchanged and publish the copy', KIT, async ($, on) => {
  const w = world($, on)
  w.ctl.tools = ['Bash', 'AskUserQuestion', 'mcp__claude-artifacts__publish_files']
  await start($, w)
  const call = handed(await offer($, SAMPLE))
  w.ctl.answer = 'Explain in a page'
  const told = said(await ask($, call))
  expect(w.pages[PAGE]?.startsWith('<!DOCTYPE html>\n')).toBe(true)
  expect(told).toContain('mcp__claude-artifacts__publish_files')
  expect(told).toContain(`cp "${PAGE}"`)
  expect(told).toContain('as "index.html"')
  expect(told).toContain('title exactly "Two versions of making the report page faster"')
  expect(told).not.toMatch(/Artifact tool|open -a|Google Chrome|open action/)
  expect(w.decisions()[1]).toMatchObject({ kind: 'explained', route: 'mcp__claude-artifacts__publish_files' })
})

test('R13: in a session with no tool that publishes a page, no page is written, the record says the picker and why, and the session is handed the picker that tells Dan so', KIT, async ($, on) => {
  const w = world($, on)
  w.ctl.tools = ['Bash', 'Read', 'AskUserQuestion', 'mcp__claude-artifacts__read_artifact']
  await start($, w)
  const call = handed(await offer($, SAMPLE))
  w.ctl.answer = 'Explain in a page'
  const told = said(await ask($, call))
  expect(w.pages[PAGE]).toBeUndefined()
  expect(w.decisions().map(l => l.kind)).toEqual(['offered', 'page-not-shown'])
  expect(w.decisions()[1]).toMatchObject({ kind: 'page-not-shown', offer: 'o1', shown: 'picker', why: 'no-tool' })
  expect(w.store['page:o1']).toMatchObject({ state: 'unshown', why: 'no-tool' })
  expect(told).toContain('Dan chose Explain in a page, which is no pick')
  expect(told).toContain('this session has no tool that publishes a page')
  expect(told).not.toMatch(/Publish that|publish_version|Artifact tool|open -a/)
  const backup = unshownCall(call, 'no-tool')
  expect(told).toContain(`AskUserQuestion with ${JSON.stringify(backup)}`)
  // The picker that says so carries every fact the first picker did, to the character, and is the only one asked now.
  expect((backup.questions[0] as { question: string }).question.startsWith(`${(call.questions[0] as { question: string }).question}\n`)).toBe(true)
  const plain = await ask($, call)
  expect(plain.deny).toContain('This is not the picker')
  expect(plain.deny).toContain(JSON.stringify(backup))
  w.ctl.answer = 'As asked'
  const r = await ask($, backup)
  expect(r.deny).toBeUndefined()
  expect(w.asked.at(-1)?.questions?.[0]?.question).toBe((backup.questions[0] as { question: string }).question)
  expect(w.store['offer:o1']).toMatchObject({ state: 'picked', picked: { picked: 'asked' } })
  expect(w.decisions().at(-1)).toMatchObject({ kind: 'picked', offer: 'o1', picked: 'asked', shown: 'picker', pageNotShown: 'no-tool', question: (backup.questions[0] as { question: string }).question })
})

test('R13: where the session\'s tools cannot be read, the guard says so as its own failure and names both ways to publish, each for the session that has it', KIT, async ($, on) => {
  const w = world($, on)
  w.ctl.tools = null
  await start($, w)
  const call = handed(await offer($, SAMPLE))
  w.ctl.answer = 'Explain in a page'
  const told = said(await ask($, call))
  expect(w.logs.join(' ')).toContain('The bigger is better guard could not read which tools this session has')
  expect(told).toContain(`with the Artifact tool (file_path "${PAGE}")`)
  expect(told).toContain('mcp__claude-artifacts__publish_version')
  expect(told).not.toMatch(/open -a|Google Chrome|open action/)
  expect(w.pages[PAGE]?.startsWith('<title>')).toBe(true)
  expect(w.decisions()[1]).toMatchObject({ kind: 'explained', route: null, listed: w.ctl.tools === null ? null : ['ToolSearch'] })
})

test('R13: a tool of either family that the guard has on neither of its lists is said, at the moment a page is asked for, as a tool nothing checks', KIT, async ($, on) => {
  const w = world($, on)
  w.ctl.tools = [...SERVED, 'mcp__claude-artifacts__publish_folder']
  await start($, w)
  const call = handed(await offer($, SAMPLE))
  w.ctl.answer = 'Explain in a page'
  await ask($, call)
  expect(w.logs.join(' ')).toContain('mcp__claude-artifacts__publish_folder')
  expect(w.logs.join(' ')).toContain('The bigger is better guard could not check every tool that can publish a page')
})

test('R13: after Explain in a page, the picker with no word of the page is asked only once a publish of the page has come back, and until then the only picker asked says no publish reached the guard', KIT, async ($, on) => {
  const w = world($, on)
  await start($, w)
  const call = handed(await offer($, SAMPLE))
  w.ctl.answer = 'Explain in a page'
  await ask($, call)
  const before = await ask($, call)
  expect(before.deny).toContain('This is not the picker')
  expect(before.deny).toContain(JSON.stringify(unshownCall(call, 'no-publish')))
  expect(w.asked).toHaveLength(1)
  expect((await publish($, 'Artifact', { file_path: PAGE })).deny).toBeUndefined()
  expect(w.store['page:o1']).toMatchObject({ state: 'shown', tool: 'Artifact' })
  // Now the page is shown, the picker that says it was not is the one refused.
  expect((await ask($, unshownCall(call, 'no-publish'))).deny).toContain('This is not the picker')
  w.ctl.answer = 'Bigger (Recommended)'
  const again = await ask($, call)
  expect(again.deny).toBeUndefined()
  expect(w.store['offer:o1']).toMatchObject({ state: 'picked', picked: { picked: 'bigger' } })
  expect(w.decisions().map(l => l.kind)).toEqual(['offered', 'explained', 'page-shown', 'picked'])
  expect(w.decisions().at(-1)).toMatchObject({ kind: 'picked', shown: 'page' })
  expect(w.decisions().at(-1)).not.toHaveProperty('pageNotShown')
})

test('with publishing made to fail, the picker carries every fact and the record says picker', KIT, async ($, on) => {
  const failing = { isError: true, result: 'the server could not be reached', text: 'the server could not be reached' }
  const w = world($, on, {}, { call: e => (e.tool === 'mcp__claude-artifacts__publish_version' ? failing : undefined) })
  w.ctl.tools = SERVED
  await start($, w)
  const call = handed(await offer($, SAMPLE))
  w.ctl.answer = 'Explain in a page'
  await ask($, call)
  const r = await publish($, 'mcp__claude-artifacts__publish_version', { title: 'Two versions of making the report page faster', content: w.pages[PAGE] })
  const backup = unshownCall(call, 'failed')
  expect((r.context ?? []).join(' ')).toContain(`AskUserQuestion with ${JSON.stringify(backup)}`)
  w.ctl.answer = 'Bigger (Recommended)'
  expect((await ask($, backup)).deny).toBeUndefined()
  const shown = w.asked.at(-1)?.questions?.[0]
  // Every fact of the first picker, to the character, and then the line.
  expect(shown?.question).toBe(`${(call.questions[0] as { question: string }).question}\nPage not shown: the publishing tool answered with an error.`)
  expect(shown?.options.map(o => o.label)).toEqual(['Bigger (Recommended)', 'As asked'])
  expect(w.decisions().map(l => l.kind)).toEqual(['offered', 'explained', 'page-not-shown', 'picked'])
  expect(w.decisions().at(-1)).toMatchObject({ kind: 'picked', picked: 'bigger', shown: 'picker', pageNotShown: 'failed' })
})

test('a pick made with no page ever asked for says the picker and names no page', KIT, async ($, on) => {
  const w = world($, on)
  await start($, w)
  const call = handed(await offer($, SAMPLE))
  w.ctl.answer = 'As asked'
  await ask($, call)
  expect(w.decisions().at(-1)).toMatchObject({ kind: 'picked', picked: 'asked', shown: 'picker' })
  expect(w.decisions().at(-1)).not.toHaveProperty('pageNotShown')
  expect(w.store['page:o1']).toBeUndefined()
})

test('the line that says the page was not shown costs the window nothing: it takes one row, the answer that asked for the page gives its row up, and the tallest picker still shows its first fact', () => {
  for (const line of Object.values(NOT_SHOWN_LINES)) {
    expect(rowsAt(line)).toBe(1)
    expect(line.startsWith('Page not shown: ')).toBe(true)
    expect(line.split(' ').every(word => word.length <= 30)).toBe(true)
  }
  expect(new Set(Object.values(NOT_SHOWN_LINES)).size).toBe(5)
  for (const offer of [sample(), readOffer(TWO), readOffer(TWO_APART), readOffer(TWO_DELETES)]) {
    const plain = pickerOf(offer)
    for (const why of Object.keys(NOT_SHOWN_LINES) as (keyof typeof NOT_SHOWN_LINES)[]) {
      const backup = pickerOf(offer, why)
      expect(backup.question).toBe(`${plain.question}\n${NOT_SHOWN_LINES[why]}`)
      expect(backup.options.map(o => o.label)).toEqual(plain.options.map(o => o.label).filter(l => l !== 'Explain in a page'))
      expect(pickerRows(backup).total).toBe(pickerRows(plain).total)
      expect(pickerRows(backup).hidden).toBeLessThanOrEqual(4)
    }
  }
})

test('R5: what a version takes away and its new recurring cost each stand on a line of their own in every picker Dan can be asked, the one that says the page was not shown included', () => {
  const taking = readOffer(withPath(withPath(withPath(SAMPLE, 'bigger.removes', ['the per user report cache', 'the CSV export button']), 'bigger.recurringCost', 'a nightly job somebody must watch'), 'asked.recurringCost', 'none'))
  for (const picker of [pickerOf(taking), ...(Object.keys(NOT_SHOWN_LINES) as (keyof typeof NOT_SHOWN_LINES)[]).map(why => pickerOf(taking, why))]) {
    const lines = picker.question.split('\n')
    expect(lines.filter(l => l.includes('the per user report cache') && l.includes('the CSV export button') && /^Bigger: |^Takes away, bigger: /.test(l))).toHaveLength(1)
    expect(lines.filter(l => l.includes('a nightly job somebody must watch'))).toHaveLength(1)
    expect(lines.some(l => l.includes('Takes away'))).toBe(true)
    expect(lines.some(l => l.includes('Recurring cost'))).toBe(true)
    // The line of one is never the line of the other.
    expect(lines.filter(l => l.includes('the CSV export button') && l.includes('a nightly job'))).toEqual([])
  }
})

test('Explain in a page from a dialog that answered for other words than the guard sent writes no page and no explained line, and says so', KIT, async ($, on) => {
  const w = world($, on)
  await start($, w)
  const call = handed(await offer($, SAMPLE))
  w.ctl.drawnAs = 'Which one?'
  w.ctl.answer = 'Explain in a page'
  const r = await ask($, call)
  expect(w.pages[PAGE]).toBeUndefined()
  expect(w.decisions().map(l => l.kind)).toEqual(['offered'])
  expect(w.store['offer:o1']).toMatchObject({ state: 'pending' })
  expect(w.logs).toHaveLength(1)
  expect(w.logs[0]).toContain('write the page that explains offer o1 (the dialog answered for other words than the guard sent), so no page was written')
  const told = said(r)
  expect(told).toContain('no page was written')
  expect(told).not.toContain('Publish')
  expect(told).toContain(`where the offer still waits, ask him again with the same call: AskUserQuestion with ${JSON.stringify(call)}`)
})

// The offer as another dialog on it, answered while this one was open, would leave it in the store.
const answeredMeanwhile = (stored: unknown): unknown => ({ ...(stored as object), state: 'picked', picked: { picked: 'asked', recommended: 'bigger', at: AT, session: 's2' } })

test('Explain in a page on an offer answered while the dialog was open writes no page and no explained line, and does not say the offer still waits', KIT, async ($, on) => {
  let during: (() => void) | undefined
  const w = world($, on, {}, { call: e => (e.tool === 'AskUserQuestion' ? (during?.(), undefined) : undefined) })
  await start($, w)
  const call = handed(await offer($, SAMPLE))
  during = () => {
    w.store['offer:o1'] = answeredMeanwhile(w.store['offer:o1'])
  }
  w.ctl.answer = 'Explain in a page'
  const r = await ask($, call)
  expect(r.deny).toBeUndefined()
  expect(w.pages[PAGE]).toBeUndefined()
  expect(w.decisions().map(l => l.kind)).toEqual(['offered'])
  expect(w.store['offer:o1']).toMatchObject({ state: 'picked', picked: { picked: 'asked' } })
  expect(w.logs).toHaveLength(1)
  expect(w.logs[0]).toContain('write the page that explains offer o1 (the offer was answered while this dialog was open (')
  const told = said(r)
  expect(told).toContain('no page was written')
  expect(told).not.toContain('Publish')
  expect(told).not.toContain('is still waiting on his choice')
})

test('Explain in a page on an offer gone from the store while the dialog was open writes no page and no explained line', KIT, async ($, on) => {
  let during: (() => void) | undefined
  const w = world($, on, {}, { call: e => (e.tool === 'AskUserQuestion' ? (during?.(), undefined) : undefined) })
  await start($, w)
  const call = handed(await offer($, SAMPLE))
  during = () => {
    delete w.store['offer:o1']
  }
  w.ctl.answer = 'Explain in a page'
  const r = await ask($, call)
  expect(w.pages[PAGE]).toBeUndefined()
  expect(w.decisions().map(l => l.kind)).toEqual(['offered'])
  expect(w.logs.join(' ')).toContain('write the page that explains offer o1 (the offer is no longer in the store), so no page was written')
  expect(said(r)).not.toContain('Publish')
})

for (const answer of ['Bigger (Recommended)', 'As asked'])
  test(`${answer} on an offer the store came to hold in other words while its dialog was open is refused: no pick and no picked line are written, and the changed offer still waits`, KIT, async ($, on) => {
    const w = world($, on)
    await start($, w)
    const call = handed(await offer($, SAMPLE))
    // What he read is no longer what the store holds: the bigger version's risk was written over while he chose.
    const changed = () => {
      const s = w.store['offer:o1'] as { offer: { bigger: { risk: string } } }
      return { ...s, offer: { ...s.offer, bigger: { ...s.offer.bigger, risk: 'every figure on the page is a day old' } } }
    }
    const after = changed()
    w.ctl.whileOpen = () => {
      w.store['offer:o1'] = after
      w.ctl.whileOpen = undefined
    }
    w.ctl.answer = answer
    const r = await ask($, call)
    expect(r.deny).toBeUndefined()
    expect(w.store['offer:o1']).toEqual(after)
    expect(w.store['offer:o1']).toMatchObject({ state: 'pending' })
    expect(w.decisions().map(l => l.kind)).toEqual(['offered'])
    expect(w.logs).toHaveLength(1)
    expect(w.logs[0]).toContain(`record Dan's choice on offer o1 (the stored offer changed while this dialog was open), so his choice of ${answer} is not recorded`)
    expect(said(r)).toContain(`Dan chose ${answer}, and it is not recorded as his pick.`)
    expect(said(r)).not.toMatch(/Recorded on offer o1|build the (bigger version|version he asked for)/)
  })

test('the control for the offer changed while its dialog was open: the same answer on the offer as it was asked is recorded as his pick', KIT, async ($, on) => {
  const w = world($, on)
  await start($, w)
  const call = handed(await offer($, SAMPLE))
  w.ctl.answer = 'As asked'
  const r = await ask($, call)
  expect(w.store['offer:o1']).toMatchObject({ state: 'picked', picked: { picked: 'asked' } })
  expect(w.decisions().map(l => l.kind)).toEqual(['offered', 'picked'])
  expect(said(r)).toContain('Recorded on offer o1.')
})

// The offer as another session's dialog on it leaves it in the store once Dan answers there: the
// write of his answer takes the record of an open dialog off with it.
const pickedElsewhere = (stored: unknown, picked: 'asked' | 'bigger'): unknown => ({ ...atRest(stored as object), state: 'picked', picked: { picked, recommended: 'bigger', at: AT, session: 's2' } })
const declinedElsewhere = (stored: unknown): unknown => ({ ...atRest(stored as object), state: 'declined', declined: { at: AT, session: 's2' } })
const BUILDS = { asked: 'build the version he asked for', bigger: 'build the bigger version' }
const LABEL = { asked: 'As asked', bigger: 'Bigger (Recommended)' }

for (const [answer, held] of [
  ['As asked', 'asked'],
  ['Bigger (Recommended)', 'bigger'],
  ['As asked', 'bigger'],
  ['Bigger (Recommended)', 'asked'],
] as const) {
  const same = LABEL[held] === answer
  test(`#4553 ${same ? 'R1' : 'R2'} R3: ${answer} on an offer that came to hold ${same ? 'that same choice' : `${LABEL[held]}`} while its dialog was open ${same ? 'is said as recorded and not asked again, and nothing is written' : 'is never written over it, and is said as not recorded'}`, KIT, async ($, on) => {
    const w = world($, on)
    await start($, w)
    const call = handed(await offer($, SAMPLE))
    let after: unknown
    w.ctl.whileOpen = () => {
      after = pickedElsewhere(w.store['offer:o1'], held)
      w.store['offer:o1'] = after
      w.ctl.whileOpen = undefined
    }
    w.ctl.answer = answer
    const r = await ask($, call)
    expect(r.deny).toBeUndefined()
    // Whichever answer he gave here, the one the store held first is the one it holds, as it was written.
    expect(w.store['offer:o1']).toEqual(after)
    expect(w.decisions().map(l => l.kind)).toEqual(['offered'])
    const told = said(r)
    const stood = w.events().filter(e => e.kind === 'answer-stood')
    if (same) {
      expect(w.logs).toEqual([])
      expect(told).toContain(`Dan chose ${answer}: ${BUILDS[held]}`)
      expect(told).toContain('Recorded on offer o1. Offer o1 already held this choice of his when this dialog was answered, so nothing was written and it is not asked again.')
      expect(told).not.toMatch(/is not recorded|ask him again/)
      expect(stood).toMatchObject([{ offer: 'o1', picked: held }])
    } else {
      expect(w.logs).toHaveLength(1)
      expect(w.logs[0]).toContain(`record Dan's choice on offer o1 (the offer was answered while this dialog was open (Offer o1 was already answered: Dan chose ${LABEL[held]}. The answer refused here is ${answer}.)), so his choice of ${answer} is not recorded`)
      expect(told).toContain(`Dan chose ${answer}, and it is not recorded as his pick.`)
      expect(told).not.toMatch(/Recorded on offer o1|already held this choice|build the (bigger version|version he asked for)/)
      expect(stood).toEqual([])
    }
  })
}

for (const [answer, same] of [['Look for a bigger version', true], ['Go ahead as asked', false]] as const)
  test(`#4553 ${same ? 'R1' : 'R2'} R3: ${answer} on an offer of one version that came to be closed by Look for a bigger version while its dialog was open ${same ? 'is said as recorded, and nothing is written' : 'is never written over it, and is said as not recorded'}`, KIT, async ($, on) => {
    const w = world($, on)
    await start($, w)
    const call = handed(await offer($, NONE))
    let after: unknown
    w.ctl.whileOpen = () => {
      after = declinedElsewhere(w.store['offer:o1'])
      w.store['offer:o1'] = after
      w.ctl.whileOpen = undefined
    }
    w.ctl.answer = answer
    const r = await ask($, call)
    expect(r.deny).toBeUndefined()
    expect(w.store['offer:o1']).toEqual(after)
    expect(w.decisions().map(l => l.kind)).toEqual(['offered'])
    const told = said(r)
    if (same) {
      expect(w.logs).toEqual([])
      expect(told).toContain('Dan chose Look for a bigger version: he does not accept that there is no bigger version, so offer o1 is closed with no pick and nothing is built on it.')
      expect(told).toContain('Offer o1 already held this choice of his when this dialog was answered, so nothing was written and it is not asked again.')
      expect(told).not.toMatch(/is not recorded|ask him again/)
    } else {
      expect(w.logs).toHaveLength(1)
      expect(w.logs[0]).toContain('the offer was answered while this dialog was open (Offer o1 was already answered: Dan chose Look for a bigger version. The answer refused here is Go ahead as asked.)')
      expect(told).toContain('Dan chose Go ahead as asked, and it is not recorded as his pick.')
      expect(told).not.toMatch(/already held this choice|build the version he asked for/)
    }
  })

// ---- His choice is written only over the offer as this hook read it (#4581) ----

type Hooks = Parameters<typeof world>[1]
const confirmedElsewhere = (stored: unknown): unknown => ({ ...atRest(stored as object), state: 'picked', picked: { picked: 'none-bigger-confirmed', recommended: 'none-bigger', at: AT, session: 's2' } })

// A world where another writer gets to offer o1 between this hook's read of it and its write of
// Dan's choice, before each of the first `times` such writes. `lands` is handed what the store
// holds and answers what that writer leaves there, or undefined where it removes the offer.
const between = ($: unknown, on: Hooks, lands: (stored: unknown) => unknown, times = 1) => {
  const seen = { landed: 0, after: undefined as unknown }
  const held: { w?: W } = {}
  const w = world($, on, {}, {
    storeSet: e => {
      const answers = (e.value as { state?: string } | undefined)?.state !== 'pending'
      if (e.key !== 'offer:o1' || !answers || held.w === undefined || seen.landed >= times) return undefined
      seen.landed += 1
      seen.after = lands(held.w.store['offer:o1'])
      if (seen.after === undefined) delete held.w.store['offer:o1']
      else held.w.land('offer:o1', seen.after)
      return undefined
    },
  })
  held.w = w
  return { w, seen }
}

for (const [answer, other] of [
  ['Bigger (Recommended)', 'asked'],
  ['As asked', 'bigger'],
  ['As asked', 'asked'],
  ['Bigger (Recommended)', 'bigger'],
] as const) {
  const same = LABEL[other] === answer
  test(`#4581 ${same ? 'R3' : 'R1 R2'}: ${answer} on an offer another session answers ${same ? 'the same' : LABEL[other]} between this hook's read of it and its write ${same ? 'is said as recorded, and that first write stands as it was made' : 'is refused as a conflict: the first pick stands and the session is told his choice is not recorded'}`, KIT, async ($, on) => {
    const { w, seen } = between($, on, stored => pickedElsewhere(stored, other))
    await start($, w)
    const call = handed(await offer($, SAMPLE))
    w.ctl.answer = answer
    const r = await ask($, call)
    expect(r.deny).toBeUndefined()
    expect(seen.landed).toBe(1)
    // The pick that landed first is the one the store holds, by the session that wrote it, as it was written.
    expect((w.store['offer:o1'] as { picked?: unknown }).picked).toEqual({ picked: other, recommended: 'bigger', at: AT, session: 's2' })
    expect(w.store['offer:o1']).toEqual(seen.after)
    expect(w.decisions().map(l => l.kind)).toEqual(['offered'])
    const told = said(r)
    const stood = w.events().filter(e => e.kind === 'answer-stood')
    if (same) {
      expect(w.logs).toEqual([])
      expect(told).toContain(`Dan chose ${answer}: ${BUILDS[other]}`)
      expect(told).toContain('Recorded on offer o1. Offer o1 already held this choice of his when this dialog was answered, so nothing was written and it is not asked again.')
      expect(told).not.toMatch(/is not recorded|ask him again/)
      expect(stood).toMatchObject([{ offer: 'o1', picked: other }])
    } else {
      expect(w.logs).toHaveLength(1)
      expect(w.logs[0]).toContain(`record Dan's choice on offer o1 (the offer was answered while this dialog was open (Offer o1 was already answered: Dan chose ${LABEL[other]}. The answer refused here is ${answer}.)), so his choice of ${answer} is not recorded`)
      expect(told).toContain(`Dan chose ${answer}, and it is not recorded as his pick.`)
      expect(told).not.toMatch(/Recorded on offer o1|already held this choice|build the (bigger version|version he asked for)/)
      expect(stood).toEqual([])
    }
  })
}

for (const [answer, lands, held] of [
  ['Go ahead as asked', declinedElsewhere, 'Look for a bigger version'],
  ['Look for a bigger version', confirmedElsewhere, 'Go ahead as asked'],
  ['Look for a bigger version', declinedElsewhere, 'Look for a bigger version'],
] as const) {
  const same = held === answer
  test(`#4581 ${same ? 'R3' : 'R1 R2'}: ${answer} on an offer of one version another session answers ${same ? 'the same' : held} between this hook's read of it and its write ${same ? 'is said as recorded, and that first write stands' : 'is refused as a conflict, and the first answer stands'}`, KIT, async ($, on) => {
    const { w, seen } = between($, on, lands)
    await start($, w)
    const call = handed(await offer($, NONE))
    w.ctl.answer = answer
    const r = await ask($, call)
    expect(r.deny).toBeUndefined()
    expect(seen.landed).toBe(1)
    // The answer that landed first is the one the store holds, by the session that gave it.
    const now = w.store['offer:o1'] as { state: string; picked?: { session: string }; declined?: { session: string } }
    expect({ state: now.state, by: (now.picked ?? now.declined)?.session }).toEqual({ state: held === 'Go ahead as asked' ? 'picked' : 'declined', by: 's2' })
    expect(w.store['offer:o1']).toEqual(seen.after)
    expect(w.decisions().map(l => l.kind)).toEqual(['offered'])
    const told = said(r)
    if (same) {
      expect(w.logs).toEqual([])
      expect(told).toContain('Offer o1 already held this choice of his when this dialog was answered, so nothing was written and it is not asked again.')
      expect(told).not.toMatch(/is not recorded|ask him again/)
    } else {
      expect(w.logs).toHaveLength(1)
      expect(w.logs[0]).toContain(`the offer was answered while this dialog was open (Offer o1 was already answered: Dan chose ${held}. The answer refused here is ${answer}.)), so his choice of ${answer} is not recorded`)
      expect(told).toContain(`Dan chose ${answer}, and it is not recorded as his pick.`)
      expect(told).not.toMatch(/Recorded on offer o1|already held this choice|build the version he asked for|is closed with no pick/)
    }
  })
}

test("#4581 R1 R2: his choice on an offer written in other words between this hook's read of it and its write is refused, and the offer as it was changed still waits", KIT, async ($, on) => {
  const { w, seen } = between($, on, stored => {
    const s = stored as { offer: { bigger: { risk: string } } }
    return { ...s, offer: { ...s.offer, bigger: { ...s.offer.bigger, risk: 'every figure on the page is a day old' } } }
  })
  await start($, w)
  const call = handed(await offer($, SAMPLE))
  w.ctl.answer = 'Bigger (Recommended)'
  const r = await ask($, call)
  expect(seen.landed).toBe(1)
  const now = w.store['offer:o1'] as { state: string; offer: { bigger: { risk: string } } }
  expect({ state: now.state, risk: now.offer.bigger.risk }).toEqual({ state: 'pending', risk: 'every figure on the page is a day old' })
  // An offer sent again in other words keeps the record of the dialog open on it, and this dialog takes its own off as it ends.
  expect((seen.after as { asking?: unknown }).asking).toMatchObject({ session: 's1' })
  expect(w.store['offer:o1']).toEqual(atRest(seen.after))
  expect(w.decisions().map(l => l.kind)).toEqual(['offered'])
  expect(w.logs).toHaveLength(1)
  expect(w.logs[0]).toContain("record Dan's choice on offer o1 (the stored offer changed while this dialog was open), so his choice of Bigger (Recommended) is not recorded")
  expect(said(r)).toContain('Dan chose Bigger (Recommended), and it is not recorded as his pick.')
  expect(said(r)).not.toMatch(/Recorded on offer o1|build the bigger version/)
})

test("#4581 R2: his choice on an offer removed from the store between this hook's read of it and its write puts no offer back, and is said as not recorded", KIT, async ($, on) => {
  const { w, seen } = between($, on, () => undefined)
  await start($, w)
  const call = handed(await offer($, SAMPLE))
  w.ctl.answer = 'As asked'
  const r = await ask($, call)
  expect(seen.landed).toBe(1)
  expect(Object.keys(w.store).filter(k => k.startsWith('offer:'))).toEqual([])
  expect(w.decisions().map(l => l.kind)).toEqual(['offered'])
  expect(w.logs).toHaveLength(1)
  expect(w.logs[0]).toContain("record Dan's choice on offer o1 (the offer is no longer in the store), so his choice of As asked is not recorded")
  expect(said(r)).toContain('Dan chose As asked, and it is not recorded as his pick.')
  expect(said(r)).not.toMatch(/Recorded on offer o1|build the version he asked for/)
})

test('#4581: a write that leaves the offer waiting as it was asked, landing between the read and the write of his choice, costs one more try: his choice is recorded once, over that write', KIT, async ($, on) => {
  const { w, seen } = between($, on, stored => stored)
  await start($, w)
  const call = handed(await offer($, SAMPLE))
  w.ctl.answer = 'Bigger (Recommended)'
  const r = await ask($, call)
  expect(seen.landed).toBe(1)
  // The offer, the record that its dialog is open, the write that landed between, and his choice.
  expect(w.versions['offer:o1']).toBe(4)
  expect(w.store['offer:o1']).toMatchObject({ state: 'picked', picked: { picked: 'bigger', session: 's1' } })
  expect(w.decisions().map(l => l.kind)).toEqual(['offered', 'picked'])
  expect(w.logs).toEqual([])
  expect(said(r)).toContain('Dan chose Bigger (Recommended): build the bigger version')
  expect(said(r)).toContain('Recorded on offer o1.')
  expect(said(r)).not.toContain('already held this choice')
})

test('#4581 R2: his choice that loses to another write on every try is given up, never written without a read it stands on, and is said as not recorded', KIT, async ($, on) => {
  const { w, seen } = between($, on, stored => stored, Number.POSITIVE_INFINITY)
  await start($, w)
  const call = handed(await offer($, SAMPLE))
  w.ctl.answer = 'Bigger (Recommended)'
  const r = await ask($, call)
  expect(seen.landed).toBe(TRIES)
  expect(w.store['offer:o1']).toMatchObject({ state: 'pending' })
  expect(w.decisions().map(l => l.kind)).toEqual(['offered'])
  expect(w.logs).toHaveLength(1)
  expect(w.logs[0]).toContain("record Dan's choice on offer o1 (the offer was changed by another write each time it was tried), so his choice of Bigger (Recommended) is not recorded")
  expect(said(r)).toContain('Dan chose Bigger (Recommended), and it is not recorded as his pick.')
  expect(said(r)).toContain(`where the offer still waits, ask him again with the same call: AskUserQuestion with ${JSON.stringify(call)}`)
  expect(said(r)).not.toMatch(/Recorded on offer o1|build the bigger version/)
})

const TOO_OLD = tooOldLine(OLD_RELEASE, STORE_VERSIONS_SINCE, 'the error is kept in ~/.claude-bigger-is-better/errors.jsonl')

test('#4581 R2: on a Claude Code whose store takes no write over a version, the picker is refused before Dan is asked, in the one line he is shown, and the offer still waits', KIT, async ($, on) => {
  const w = world($, on)
  await start($, w)
  // The release is read once a load of the mod, so the offer is made with it unread and the world
  // is put on the old one before the first read of it.
  const call = handed(await offeredUnread($, w, SAMPLE))
  w.logs.length = 0
  w.ctl.release = OLD_RELEASE
  w.ctl.answer = 'Bigger (Recommended)'
  const first = await ask($, call)
  expect(first.deny).toBe(TOO_OLD)
  const after = await ask($, call)
  expect(after.deny).toBe(TOLD_BEFORE)
  expect(w.asked).toEqual([])
  expect(w.logs).toEqual([TOO_OLD])
  expect(w.store['offer:o1']).toMatchObject({ state: 'pending' })
  expect(w.decisions().map(l => l.kind)).toEqual(['offered'])
  expect(w.events().filter(e => e.kind === 'picker-refused')).toMatchObject([{ offer: 'o1', why: 'too-old' }, { offer: 'o1', why: 'too-old' }])
})

test('#4581 R2: where the release could not be read before he was asked and is too old once he answers, his choice is said as not recorded, with no advice to ask him again', KIT, async ($, on) => {
  const w = world($, on)
  await start($, w)
  const call = handed(await offeredUnread($, w, SAMPLE))
  w.logs.length = 0
  w.ctl.release = null
  w.ctl.whileOpen = () => {
    w.ctl.release = OLD_RELEASE
    w.ctl.whileOpen = undefined
  }
  w.ctl.answer = 'Bigger (Recommended)'
  const r = await ask($, call)
  expect(r.deny).toBeUndefined()
  expect(w.asked).toHaveLength(1)
  expect((w.store['offer:o1'] as { state: string }).state).toBe('pending')
  expect(w.decisions().map(l => l.kind)).toEqual(['offered'])
  expect(w.logs).toEqual([TOO_OLD])
  expect(said(r)).toContain(`${TOO_OLD} Dan chose Bigger (Recommended), and it is not recorded as his pick. Tell him so in one line.`)
  expect(said(r)).not.toMatch(/ask him again|Recorded on offer o1|build the bigger version/)
})

test('the page is written again whole each time he asks for it, never added to', KIT, async ($, on) => {
  const w = world($, on)
  await start($, w)
  const call = handed(await offer($, SAMPLE))
  w.ctl.answer = 'Explain in a page'
  await ask($, call)
  const first = w.pages[PAGE]
  // The page is published, so the same picker comes back, and he asks for the page again.
  await $.tool.call({ tool: 'Artifact', tool_use_id: 'p1', file_path: PAGE } as never)
  await ask($, call)
  expect(w.pages[PAGE]).toBe(first)
  expect(w.decisions().map(l => l.kind)).toEqual(['offered', 'explained', 'page-shown', 'explained'])
  // He asked again, and no publish has come back since: the page stands as asked for.
  expect(w.store['page:o1']).toMatchObject({ state: 'asked' })
})

test('R13: a session that lists no publishing tool and can load tools it has not loaded is never told it can publish no page: it is told each way to publish, and the picker until then says no publish reached the guard', KIT, async ($, on) => {
  const w = world($, on)
  w.ctl.tools = ['Bash', 'Read', 'AskUserQuestion', 'ToolSearch']
  await start($, w)
  const call = handed(await offer($, SAMPLE))
  w.ctl.answer = 'Explain in a page'
  const told = said(await ask($, call))
  expect(w.logs).toEqual([])
  expect(w.pages[PAGE]?.startsWith('<title>')).toBe(true)
  expect(w.decisions().map(l => l.kind)).toEqual(['offered', 'explained'])
  expect(w.decisions()[1]).toMatchObject({ kind: 'explained', route: null, listed: w.ctl.tools === null ? null : ['ToolSearch'] })
  expect(told).toContain(`with the Artifact tool (file_path "${PAGE}")`)
  expect(told).toContain('mcp__claude-artifacts__publish_version (load it with ToolSearch first')
  expect(told).not.toContain('this session has no tool that publishes a page')
  expect(told).toContain(`AskUserQuestion with ${JSON.stringify(unshownCall(call, 'no-publish'))}`)
})
