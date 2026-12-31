import { expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import type { On } from 'claude-code'
import { asleepRecord, closingChecks, command, CURRENT, MIN, type Opts, say, SLEEP, start, T0, type $T, withDeps, world } from './engine-harness.tsx'
import { answeredAt, ctxOf, morningOf, REPORT_UNREAD, turnEnd, turnStart } from './register-shared.ts'

const NOTES = `${SLEEP}/notes/g0.jsonl`
const TOOL = 'mcp__scope-modes__morning_picker'
const LIMIT = 'Keep the limit at 5?'
const COLOR = 'Keep the color blue?'
const noted = (text: string) => JSON.stringify({ v: 1, generation: 'g0', at: T0 - MIN, kind: 'question', by: 's1', repo: 'o/r', text, options: ['Keep it', 'Drop it'] })
const files = (...asks: string[]) => ({ [CURRENT]: asleepRecord({ workers: ['s1'] }), [NOTES]: `${asks.map(noted).join('\n')}\n` })
const alone = (n: string, text: string) => ({ questions: [{ question: `${n} ${text}`, header: 'Pick', multiSelect: false, options: ['Keep it', 'Drop it'].map(label => ({ label, description: 'x' })) }] })
const askWith = async ($: unknown, input: unknown, id: string) => (await ($ as $T).tool.call({ tool: 'AskUserQuestion', tool_use_id: id, ...(input as object) } as never)) as { deny?: string; context?: string[]; isError?: boolean }
const callTool = async ($: unknown, input: Record<string, unknown>, id: string) => (await ($ as $T).tool.call({ tool: TOOL, tool_use_id: id, ...input } as never)) as { deny?: string; result?: string }
const pickerIn = (text = '') => {
  const line = text.split('\n').find(l => l.includes('exactly this input:')) ?? ''
  return JSON.parse(line.slice(line.indexOf('exactly this input:') + 'exactly this input:'.length)) as { questions: { question: string; options: { label: string }[] }[] }
}
const tick = (n: string, needs = 'design') => ({ n, kind: 'look', says: `Whether to keep ${n}`, recommend: true, needs, yes: 'Keep it', no: 'Drop it' })
const refusing = (on: On, keys: Set<string>, holds: Record<string, unknown> = {}) =>
  on('state.get', ($, e, next) => {
    const { key } = e as { key: string }
    if (keys.has(key)) return { deny: 'state store unavailable' } as never
    return key in holds ? ({ value: { value: holds[key], version: 1 } } as never) : next(e)
  })
const stored = (on: On, seen: Record<string, unknown>[]) =>
  on('state.set', ($, e, next) => {
    const { key, value } = e as { key: string; value: unknown }
    if (key === 'morningRows') seen.push(value as Record<string, unknown>)
    return next(e)
  })
const morning = async ($: unknown, on: On, o: Opts) => {
  const { w, clock } = world(on, o)
  await start($ as never, clock)
  await command($ as never, 'wake')
  await clock.settle()
  return { w, clock }
}
const KEPT = (n: string, text: string) => ({
  required: [[n, ['Keep it', 'Drop it']]],
  put: [],
  facts: [],
  key: 'k0',
  keys: ['k0'],
  his: [],
  unsettled: [],
  ticked: [],
  numbered: [[n, { q: { by: 's1', repo: 'o/r', issue: null, cwd: null, text, options: ['Keep it', 'Drop it'] }, repo: 'o/r' }]],
})

test("a row of an earlier night's report takes nothing from an old row that had its number: it is asked with its recommendation (#5873)", withDeps, async ($, on) => {
  const generation = `${T0 - 2 * MIN}-s9`
  const rows = [
    { section: 'look', text: 'Merged overnight in o/r', by: null, repo: 'o/r' },
    { section: 'parked', text: 'Parked o/r#30: two hours with no fix', by: null, repo: 'o/r' },
  ]
  refusing(on, new Set(), { morningRows: { ...KEPT('3.1', LIMIT), required: [], facts: ['3.1', '7.1', '8.1'] } })
  const { w, clock } = world(on, {
    files: {
      [`${SLEEP}/notes/${generation}.jsonl`]: '\n',
      [`${SLEEP}/notes/${generation}.needs.json`]: JSON.stringify({ v: 1, generation, final: true, rows }),
      [`${SLEEP}/offered/${generation}/_rows`]: 's3',
    },
  })
  await start($ as never, clock)
  await clock.advance(MIN)
  await clock.settle()
  expect(w.prompts).toHaveLength(1)
  const { deny, result } = await callTool($, { rows: [tick('7.1'), tick('8.1')] }, 'm1')
  expect(deny).toBeUndefined()
  const asked = pickerIn(result).questions[0]?.question
  expect(asked).toContain('Recommended: tick 7.1 and 8.1.')
  expect(asked).not.toContain('yours to say')
})

test('rows that could not be read are never written over: nothing is stored until they are read, and then both the ones kept before and the new ones are there (#5873)', withDeps, async ($, on) => {
  const seen: Record<string, unknown>[] = []
  const off = new Set(['morningRows'])
  stored(on, seen)
  refusing(on, off, { morningRows: KEPT('3.1', LIMIT) })
  const { w } = await morning($, on, { files: files(COLOR) })
  expect(morningOf(w)[0]).toContain(COLOR)
  expect(seen).toEqual([])
  off.clear()
  const n = /(3\.\d+) o\/r: Keep the color blue\?/.exec(morningOf(w)[0] as string)?.[1] as string
  expect(n).not.toBe('3.1')
  await askWith($, alone(n, COLOR), 'q1')
  expect(JSON.parse(w.files[answeredAt('o/r', null, COLOR)] as string)).toMatchObject({ answer: 'Yes', text: COLOR })
  const last = seen[seen.length - 1] as { numbered: [string, unknown][] }
  expect(last.numbered.map(x => x[0])).toEqual(['3.1', n])
})

test('an answer to a number whose question cannot be read is said on screen with his words, and handed to the session with the reason (#5873)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { ask: 'Drop it', files: {} })
  refusing(on, new Set(['morningRows']))
  await start($ as never, clock)
  const r = await askWith($, alone('3.1', LIMIT), 'q1')
  expect(w.asked).toHaveLength(1)
  expect(ctxOf(r)).toContain("3.1 is recorded for no question: the rows this session's morning holds could not be read (")
  expect(ctxOf(r)).toContain('His answer is "Drop it": go by it now')
  expect(w.drawn.join('\n')).toMatch(/3\.1[^\n]*"Drop it"/)
})

test('an answer under a number this morning never gave is said on screen with his words (#5873)', withDeps, async ($, on) => {
  const { w } = await morning($, on, { ask: 'Drop it', files: files(LIMIT) })
  const r = await askWith($, alone('3.9', COLOR), 'q1')
  expect(ctxOf(r)).toContain('3.9 is recorded for no question: this session numbered none so. His answer is "Drop it"')
  expect(w.drawn.join('\n')).toMatch(/3\.9[^\n]*"Drop it"/)
})

test('an answer whose recording fails outright is said on screen with his words, and the question that could not be checked is still asked (#5873)', withDeps, async ($, on) => {
  const { w } = await morning($, on, { ask: 'Drop it', files: files(LIMIT) })
  w.homeGone = true
  const r = await askWith($, alone('3.1', LIMIT), 'q1')
  expect(w.asked).toHaveLength(1)
  expect(w.drawn.join('\n')).toContain('Whether you already answered 3.1 could not be checked (')
  expect(w.drawn.join('\n')).toMatch(/Your answer "Drop it" could not be recorded \([^\n]+\), so it may be asked again\./)
  expect(ctxOf(r)).toContain('Go by what he answered now.')
})

test('a picker of a 3.n number that is no morning question at all, in a session that gave none, stays quiet (#5873)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { files: {} })
  await start($ as never, clock)
  const r = await askWith($, alone('3.1', LIMIT), 'q1')
  expect(ctxOf(r)).not.toContain('recorded for no question')
  expect(w.drawn.join('\n')).not.toContain('3.1')
})

test('a question only Dan can answer is still asked as his to say, with no recommendation, when the next morning starts and carries it (#5873)', withDeps, async ($, on) => {
  const { w, clock } = await morning($, on, { pickerAnswers: {}, files: files(LIMIT) })
  expect((await callTool($, { rows: [{ ...tick('3.1', 'only-dan-knows'), recommend: false }] }, 'm1')).deny).toBeUndefined()
  w.files[NOTES.replace('g0', 'g1')] = `${noted(COLOR).replace('"g0"', '"g1"')}\n${noted(LIMIT).replace('"g0"', '"g1"')}\n`
  w.files[CURRENT] = asleepRecord({ workers: ['s1'], generation: 'g1' })
  await command($ as never, 'wake')
  await clock.settle()
  const again = pickerIn((await callTool($, { rows: [{ ...tick('3.1'), needs: undefined, recommend: false }, tick('3.2')] }, 'm2')).result)
  expect(again.questions[0]?.question).toMatch(/3\.1 is yours to say\.$/)
  expect(again.questions[0]?.options.find(o => o.label.startsWith('3.1'))?.label).not.toContain('(Recommended)')
})

test('a morning picker that comes back as a failed call leaves its rows waiting, hands over what he ticked before, and says so on screen (#5873)', withDeps, async ($, on) => {
  const parked = [1, 2, 3, 4].map(k => ({ section: 'parked', text: `Parked o/r#${30 + k}: no fix yet`, by: 's1', repo: 'o/r' }))
  const given: Record<string, unknown> = {}
  const { w } = await morning($, on, { pickerAnswers: given, files: { ...files(LIMIT), [NOTES]: '', [NOTES.replace('.jsonl', '.needs.json')]: JSON.stringify({ v: 1, generation: 'g0', final: true, rows: parked }) } })
  const rows = [1, 2, 3, 4].map(k => ({ n: `8.${k}`, kind: 'do', says: `Take up issue ${30 + k}`, recommend: false, needs: 'message-to-people' }))
  const one = pickerIn((await callTool($, { rows }, 'm1')).result)
  given[String(one.questions[0]?.question)] = '8.1 Take up issue 31'
  const two = pickerIn(ctxOf(await askWith($, one, 'q1')))
  w.o.pickerAnswers = undefined
  w.o.issueAnswers = { [String(two.questions[0]?.question).replace(/\nRecommended: .*$/, '')]: '__failed' }
  const r = await askWith($, two, 'q2')
  expect(ctxOf(r)).toContain('Nothing is recorded for 8.4: the picker came back as a failed call, with no answer. It is still owed to him.')
  expect(ctxOf(r)).toContain('He ticked 8.1 (Take up issue 31) in the pickers he answered before. Do it now')
  expect(w.drawn.join('\n')).toContain('Nothing is recorded for 8.4: the picker came back as a failed call, so it is asked again the next time you write here.')
  expect(pickerIn((await callTool($, {}, 'm2')).result)).toEqual(two)
})

for (const isReplaced of [false, true])
  test(`an answer given while the kept pickers cannot be read is recorded and writes nothing over them, and once they can be read ${isReplaced ? 'the set built meanwhile is still there' : 'the picker he answered is not asked again'} (#5873)`, withDeps, async ($, on) => {
    const kept: { broken: boolean; sets: unknown[]; other?: unknown } = { broken: false, sets: [] }
    on('state.get', ($, e, next) => {
      if ((e as { key: string }).key !== 'morningPicker') return next(e)
      if (kept.broken) return { deny: 'state store unavailable' } as never
      return kept.other === undefined ? next(e) : ({ value: { value: kept.other, version: 1 } } as never)
    })
    on('state.set', ($, e, next) => {
      const { key, value } = e as { key: string; value: unknown }
      if (key === 'morningPicker') kept.sets.push(value)
      return next(e)
    })
    const parked = [1, 2, 3, 4].map(k => ({ section: 'parked', text: `Parked o/r#${30 + k}: no fix yet`, by: 's1', repo: 'o/r' }))
    const { w } = await morning($, on, { files: { ...files(LIMIT), [NOTES]: '', [NOTES.replace('.jsonl', '.needs.json')]: JSON.stringify({ v: 1, generation: 'g0', final: true, rows: parked }) } })
    const rows = [1, 2, 3, 4].map(k => ({ n: `8.${k}`, kind: 'do', says: `Take up issue ${30 + k}`, recommend: false, needs: 'message-to-people' }))
    const one = pickerIn((await callTool($, { rows }, 'm1')).result)
    const built = kept.sets.at(-1) as { later: { questions: unknown }[] }
    let answers: (a: string) => void = () => undefined
    w.o.issueAnswers = { [String(one.questions[0]?.question).replace(/\nRecommended: .*$/, '')]: new Promise<string>(resolve => (answers = resolve)) }
    const answering = askWith($, one, 'q1')
    while (!w.asked.length) await Promise.resolve()
    const before = kept.sets.length
    kept.broken = true
    answers('8.1 Take up issue 31')
    const r = await answering
    expect(ctxOf(r)).toContain('Dan ticked 8.1 (Take up issue 31). Do it now')
    expect(ctxOf(r)).toContain(`The pickers this session's morning still holds could not be read (`)
    expect(ctxOf(r)).toContain(`call ${TOOL} with nothing in it for the picker still to ask`)
    expect(ctxOf(r)).not.toContain('That was the last picker')
    expect(kept.sets).toHaveLength(before)
    kept.broken = false
    if (isReplaced) kept.other = { ...built, ...built.later[0], id: 'm9', later: [] }
    const next = pickerIn((await callTool($, {}, 'm2')).result)
    expect(next.questions).toEqual(built.later[0]?.questions)
    if (isReplaced) expect(kept.sets).toHaveLength(before)
  })

test("a turn that ends while the kept pickers cannot be read still says the night's report went unread (#5873)", withDeps, async ($, on) => {
  const off = new Set<string>()
  refusing(on, off)
  const { w } = await morning($, on, { files: files(LIMIT) })
  await turnStart($, 'm1', morningOf(w)[0])
  off.add('morningPicker')
  await turnEnd($, 'm1')
  expect(w.toasts.some(t => t.startsWith(REPORT_UNREAD))).toBe(true)
  expect(ctxOf(await say($ as never, 'morning'))).toContain(`${REPORT_UNREAD}, so what in it needs Dan has not been put to him.`)
})

closingChecks({ holds: ['earlier night', 'morning'] })
