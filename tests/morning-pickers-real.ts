import { register as pickerManners } from '../payload/mods/picker-manners/hooks/register.ts'
import * as live from '../payload/mods/scope-modes/hooks/morningwire.ts'

type Wire = typeof live
const WIRE = new URL('../payload/mods/scope-modes/hooks/morningwire.ts', import.meta.url).href
const reloaded = async (tag: string) => (await import(`${WIRE}?reloaded=${tag}`)) as Wire

type Question = { question: string; options: { label: string }[] }
type Call = { questions: Question[]; metadata: { source: string } }
type Result = { deny?: string; result?: unknown; context?: string[] }
type Hook = ($: unknown, e: unknown, next: (e: unknown) => Promise<Result>) => Promise<Result>

let pass = 0
let fail = 0
const check = (name: string, ok: boolean, got: unknown = '') => {
  if (ok) pass++
  else {
    fail++
    console.log(`FAIL: ${name}${got === '' ? '' : ` / got: ${String(got).slice(0, 400)}`}`)
  }
}

const asks: Hook[] = []
;(pickerManners as unknown as (on: unknown) => void)((event: string, second: unknown, third?: unknown) => {
  const matcher = third === undefined ? undefined : (second as { tool?: string })
  if (event === 'tool.call' && matcher?.tool === 'AskUserQuestion') asks.push(third as Hook)
  return { catch: () => undefined }
})
check('picker manners registers one hook on AskUserQuestion', asks.length === 1, asks.length)

const world = async () => {
  let wire: Wire = live
  const state = new Map<string, unknown>()
  const written: string[] = []
  const texts: string[] = []
  const drawn: string[] = []
  const $ = {
    state: {
      get: async (r: { plugin: string; key: string }) => ({ value: state.get(`${r.plugin}/${r.key}`) }),
      set: async (r: { plugin: string; key: string }, v: unknown) => void state.set(`${r.plugin}/${r.key}`, v),
    },
    clock: { now: async () => 1, after: () => undefined },
    ui: { log: (t: string) => void drawn.push(t), toast: async (t: string) => void texts.push(t) },
  }
  const breaks = { state: false, keeping: false }
  const get = $.state.get
  $.state.get = async r => {
    if (breaks.state && r.plugin === 'scope-modes') throw new Error('the state is gone')
    return get(r)
  }
  const set = $.state.set
  $.state.set = async (r, v) => {
    if (breaks.keeping && r.key === 'morningRows') throw new Error('the state is full')
    return set(r, v)
  }
  const answered: string[] = []
  const settled: string[] = []
  const io = {
    sleepDir: async () => '/sleep',
    writeWhole: async (path: string) => {
      written.push(path)
      return null
    },
    his: async () => ({ said: [], interview: false }),
    leftUnfiled: async () => null,
    questionAnswered: async (_: string, n: string, answer: string) => {
      answered.push(`${n}=${answer}`)
      return { said: [], kept: true }
    },
    questionSettled: async (_: string, n: string, answer: string) => {
      settled.push(`${n}=${answer}`)
      return { said: [], kept: true }
    },
  }
  const asked: string[] = []
  const build = async (input: Record<string, unknown>, id: string) => {
    const r = (await wire.morningPickerTool($ as never, io as never, input, id)) as { deny?: string; result?: string }
    texts.push(r.deny ?? r.result ?? '')
    return r
  }
  const ask = async (call: Call, answer: (q: Question) => unknown): Promise<Result> => {
    const r = await (asks[0] as Hook)($, { tool: 'AskUserQuestion', tool_use_id: 'q', ...call }, async e => {
      const kept = await wire.morningKeptFor($ as never, e as never)
      if (kept === undefined) return { deny: 'scope modes keeps no such picker' }
      const first = (e as Call).questions[0] as Question
      asked.push(first.question)
      const given = await answer(first)
      const result = { result: { answers: given === undefined ? {} : { [first.question]: given } } }
      await wire.morningAsked($ as never, kept as never)
      const { told, handed } = await wire.morningRecorded($ as never, io as never, kept as never, result)
      drawn.push(...told)
      return { ...result, context: handed }
    })
    texts.push(r.deny ?? '', ...(r.context ?? []))
    return r
  }
  const morning = (o: { merges: number; look: string[]; banned: number } = { merges: 5, look: [1, 2, 3, 4].map(k => `Kind ${k}: a row`), banned: 5 }) =>
    wire.setMorningRows($ as never, { questions: questions as never, parked: [], merges: o.merges, look: o.look, banned: Array.from({ length: o.banned }, () => ({})) as never })
  const reload = async (tag: string) => {
    wire = await reloaded(tag)
    return wire
  }
  await live.morningEnded($ as never)
  return { build, ask, asked, answered, settled, written, texts, drawn, breaks, state, $, morning, reload }
}
const NO_ROWS = { merges: 0, look: [], banned: 0 }

const HANDED = 'exactly this input:'
const handedIn = (text: string | undefined): Call | undefined => {
  const at = text === undefined ? -1 : text.indexOf(HANDED)
  if (text === undefined || at < 0) return undefined
  const call = JSON.parse((text.slice(at + HANDED.length).split('\n')[0] as string).trim()) as Call
  return { questions: call.questions, metadata: { source: call.metadata.source } }
}
const same = (a: Call | undefined, b: Call | undefined) => JSON.stringify(a) === JSON.stringify(b)
const none = (q: Question) => q.options.find(o => o.label.startsWith('None'))?.label

const questions = [1, 2].map(k => ({ by: 's1', repo: 'o/r', issue: k, cwd: null, text: `Keep flag ${k}?`, options: ['Keep it', 'Drop it'] }))
const rows = [
  ...[1, 2].map(k => ({ n: `3.${k}`, kind: 'look', says: `Whether to keep flag ${k}`, recommend: false, needs: 'design', yes: 'Keep it', no: 'Drop it' })),
  ...[1, 2, 3, 4, 5].map(k => ({ n: `4.${k}`, kind: 'merge', says: `Merge pull request ${k}`, recommend: false, needs: 'design', pr: k, control: 'what a gate decides', workCount: false })),
  ...[1, 2, 3, 4].map(k => ({ n: `7.${k}`, kind: 'look', says: `Row ${k} of the report: look into it`, recommend: false, needs: 'design' })),
  ...[1, 2, 3, 4, 5].map(k => ({ n: `9.${k}`, kind: 'do', says: `Run held action ${k}`, recommend: false, needs: 'design' })),
]
const pickerOf = (text: string | undefined): Call => handedIn(text) ?? { questions: [], metadata: { source: '' } }
const names = (question: string, n: string) => new RegExp(`(^|[^0-9.])${n.replace('.', '\\.')}(?![0-9])`).test(question)

{
  const w = await world()
  await w.morning()
  const made = await w.build({ rows }, 'm1')
  let call = handedIn(made.result)
  const refused: string[] = []
  const sizes: number[] = []
  const labels: string[] = []
  for (let k = 0; k < 40 && call !== undefined; k++) {
    sizes.push(call.questions.length)
    labels.push(...call.questions.flatMap(q => q.options.map(o => o.label)))
    const r = await w.ask(call, none)
    if (r.deny !== undefined) refused.push(r.deny)
    call = r.deny !== undefined ? undefined : handedIn(r.context?.join('\n'))
  }
  check('a morning of 16 rows sends no picker the one question rule refuses', refused.length === 0, refused[0])
  check('every picker of it holds one question', sizes.length > 1 && sizes.every(n => n === 1), sizes.join(', '))
  const missing = rows.filter(r => labels.filter(l => names(l, r.n)).length !== 1).map(r => r.n)
  check('every row of it is asked, each in exactly one picker', missing.length === 0 && w.asked.length === sizes.length, missing.join(', '))
  check('both questions noted overnight hold the answer he gave', w.answered.join() === '3.1=Drop it,3.2=Drop it', w.answered.join())
  check('no file is written for him', w.written.length === 0, w.written.join())
  const named = [...w.texts, ...w.drawn].find(t => /\bpages?\b|\bChrome\b|\bpaste/i.test(t))
  check('nothing the session is handed names a page', named === undefined, named)
  const inner = w.drawn.find(t => /mcp__|exactly this input|\{"|AskUserQuestion|\bDan\b/.test(t))
  check('nothing drawn on his screen holds an input, a tool name or words meant for the session', w.drawn.length > 1 && inner === undefined, inner ?? w.drawn.length)
}

for (const [how, answer, said] of [
  ['closed with no answer', () => undefined, 'he gave that question no answer'],
  ['typed into', () => 'what is this one?', 'he typed "what is this one?"'],
] as const) {
  const w = await world()
  await w.morning()
  const first = handedIn((await w.build({ rows }, 'm2')).result) as Call
  const r = await w.ask(first, answer)
  check(`a picker ${how} is handed back to ask again`, same(handedIn(r.context?.join('\n')), first), r.deny ?? r.context?.join('\n'))
  check(`a picker ${how} says why nothing is recorded, and records nothing`, (r.context ?? []).join('\n').includes(said) && w.answered.length === 0, r.context?.join('\n'))
}

{
  const w = await world()
  await w.morning()
  const first = handedIn((await w.build({ rows }, 'm3')).result) as Call
  const r = await w.ask({ ...first, metadata: { source: first.metadata.source, needs: 'design' } as never }, () => undefined)
  check('a picker sent with a word added is refused as no picker of the morning, never with advice to settle it without him', r.deny !== undefined && r.deny.includes('mcp__scope-modes__morning_picker') && !/take the one you recommend|Decided for you/.test(r.deny), r.deny)
  check('and nothing of it was asked', w.asked.length === 0)
  check('the tool called with nothing hands the same picker back', same(handedIn((await w.build({}, 'm4')).result), first))
  w.breaks.state = true
  const unread = await w.ask(first, none)
  check('where what scope modes keeps cannot be read, the refusal says that and that the rows are still owed', /^Whether this is the morning picker scope modes built could not be read \(the state is gone\), so nothing was asked and its rows are still owed to Dan\./.test(unread.deny ?? ''), unread.deny)
  w.breaks.state = false
  check('which is then asked', (await w.ask(first, none)).deny === undefined && w.asked.length === 1)
}

for (const [meant, held] of [
  ['Only what I ticked', '3.1=Keep it,3.2=Drop it'],
  ['None of them', '3.1=Drop it,3.2=Drop it'],
] as const) {
  const w = await world()
  await w.morning(NO_ROWS)
  const first = pickerOf((await w.build({ rows: rows.slice(0, 2) }, 'm5')).result)
  const mixed = await w.ask(first, q => [none(q), q.options.find(o => names(o.label, '3.1'))?.label])
  const settle = pickerOf(mixed.context?.join('\n'))
  check('None ticked beside a row records nothing and hands a question of two answers', w.answered.length === 0 && settle.questions[0]?.options.map(o => o.label).join('|') === 'Only what I ticked|None of them', JSON.stringify(settle))
  const r = await w.ask(settle, () => meant)
  check(`"${meant}" is then recorded, and nothing is left to ask`, w.answered.join() === held && handedIn(r.context?.join('\n')) === undefined, `${w.answered.join()} ${r.deny ?? r.context?.join('\n')}`)
}

for (const [how, answer] of [
  ['answered', none],
  ['ticked both ways', (q: Question) => [q.options[0]?.label, q.options[1]?.label]],
] as const) {
  const w = await world()
  await w.morning()
  const first = pickerOf((await w.build({ rows }, 'm6')).result)
  let during: Call | undefined
  const r = await w.ask(first, async q => {
    during = handedIn((await w.build({ rows: rows.map(x => ({ ...x, says: `${x.says} again` })) }, 'm7')).result)
    return answer(q)
  })
  check(`the picker handed after one ${how} is the first of the set built while it was open`, during !== undefined && same(handedIn(r.context?.join('\n')), during), r.context?.join('\n'))
  check(`and that set still stands after one ${how}`, during !== undefined && same(handedIn((await w.build({}, 'm8')).result), during))
}

{
  const w = await world()
  await w.morning()
  const first = pickerOf((await w.build({ rows }, 'm9')).result)
  const { later: _, ...old } = w.state.get('scope-modes/morningPicker') as Record<string, unknown>
  w.state.set('scope-modes/morningPicker', old)
  const r = await w.ask(first, none).catch((err: unknown): Result => ({ context: [`threw ${String(err)}`] }))
  check('a picker kept in the shape from before is read as none, never answered into an error', r.deny === 'scope modes keeps no such picker', r.deny ?? r.context?.join())
}

{
  const w = await world()
  await w.morning(NO_ROWS)
  const first = pickerOf((await w.build({ rows: rows.slice(0, 2) }, 'm10')).result)
  const kept = w.state.get('scope-modes/morningPicker') as { rows: object[] }
  w.state.set('scope-modes/morningPicker', { ...kept, rows: kept.rows.map(r => ({ ...r, of: 'a morning from before the mods reloaded' })) })
  const r = await w.ask(first, none)
  check('a question numbered before the mods reloaded is never recorded under a number given since', r.deny === undefined && w.answered.length === 0 && (r.context ?? []).join('\n').includes('3.1 (Whether to keep flag 1) is recorded for no question'), `${w.answered.join()} ${r.deny ?? r.context?.join('\n')}`)
  check('and he is told so', w.drawn.some(t => t.startsWith('Your answer to 3.1, "Drop it", could not be matched to its question')), w.drawn.join('\n'))
}

{
  const w = await world()
  await w.morning()
  await w.reload('before-the-tool')
  const r = await w.build({ rows }, 'r1')
  check('the rows a wake prompt numbered are still there when the mods reload before the tool is called', r.deny === undefined && handedIn(r.result)?.questions.length === 1, r.deny ?? r.result)
}

{
  const w = await world()
  await w.morning()
  let call = handedIn((await w.build({ rows }, 'r2')).result)
  const refused: string[] = []
  const labels: string[] = []
  for (let k = 0; k < 40 && call !== undefined; k++) {
    labels.push(...call.questions.flatMap(q => q.options.map(o => o.label)))
    const r = await w.ask(call, none)
    if (r.deny !== undefined) refused.push(r.deny)
    call = r.deny !== undefined ? undefined : handedIn(r.context?.join('\n'))
    if (k === 0 || k === 2) await w.reload(`between-pickers-${k}`)
  }
  const missing = rows.filter(r => labels.filter(l => names(l, r.n)).length !== 1).map(r => r.n)
  check('a morning whose mods reload between two pickers, twice, still asks every row once and refuses none', refused.length === 0 && missing.length === 0, refused[0] ?? missing.join(', '))
  check('and a question numbered before a reload holds the answer he gave after it', w.answered.join() === '3.1=Drop it,3.2=Drop it', `${w.answered.join()} ${w.texts.find(t => t.includes('recorded for no question')) ?? ''}`)
  const after = await w.build({}, 'r3')
  check('and once the last is answered the tool says no row is left, never that there was no morning', after.deny === 'No row of this morning is left to ask Dan.', after.deny ?? after.result)
}

{
  const w = await world()
  await w.morning()
  const first = pickerOf((await w.build({ rows }, 'r4')).result)
  const one = await w.ask(first, q => q.options.find(o => names(o.label, '4.1'))?.label)
  await w.reload('ticked-before')
  const closed = await w.ask(pickerOf(one.context?.join('\n')), () => undefined)
  check('what he ticked before a reload is handed over to do when the next picker is closed', (closed.context ?? []).join('\n').includes('He ticked 4.1 (Merge pull request 1) in the pickers he answered before. Do it now'), closed.deny ?? closed.context?.join('\n'))
}

{
  const w = await world()
  await w.morning(NO_ROWS)
  const noted = rows.slice(0, 2)
  const first = pickerOf((await w.build({ rows: noted }, 'r5')).result)
  await w.ask(first, () => undefined)
  await w.reload('his-question')
  await w.morning(NO_ROWS)
  const again = await w.build({ rows: noted.map(({ needs: _, ...r }) => ({ ...r, recommend: true })) }, 'r6')
  const asked = handedIn(again.result)?.questions.flatMap(q => q.options.map(o => o.label)) ?? []
  check('a night question put to him before a reload is still his on the next morning: it is asked, never settled for him', again.deny === undefined && w.settled.length === 0 && ['3.1', '3.2'].every(n => asked.some(l => names(l, n))), `${w.settled.join()} ${again.deny ?? again.result}`)
}

{
  const w = await world()
  const [q1, q2] = questions.map(q => ({ q, repo: q.repo }))
  const before = await live.numberAsked(w.$ as never, [q1] as never)
  const wire = await w.reload('numbered')
  const after = await wire.numberAsked(w.$ as never, [q2, q1] as never)
  check('a number given to a question before a reload is never given to another after it', before.map(q => q.n).join() === '3.1' && after.map(q => `${q.n} ${q.text}`).join() === '3.2 Keep flag 2?,3.1 Keep flag 1?', after.map(q => `${q.n} ${q.text}`).join())
  check('and the question behind a number is still found', (await wire.questionNumbered(w.$ as never, '3.1'))?.q.text === 'Keep flag 1?')
  await wire.morningEnded(w.$ as never)
  const fresh = await w.reload('ended')
  check('a session that ended keeps no number, row or picker for the next', (await fresh.numbersGiven(w.$ as never)).given.size === 0 && (await w.build({}, 'r7')).deny === 'There is no morning to ask about in this session: sleep mode handed it no rows.')
}

{
  const w = await world()
  await w.morning()
  await w.reload('unread')
  w.breaks.state = true
  const unread = await w.build({ rows }, 'r8')
  check('where the rows kept cannot be read after a reload, the tool says so and that they are still owed, never that there was no morning', /^The rows this session's morning holds could not be read \(the state is gone\), so no picker was built or handed back and every row is still owed to Dan\./.test(unread.deny ?? ''), unread.deny ?? unread.result)
  w.breaks.state = false
  check('and they are built once it can', (await w.build({ rows }, 'r9')).deny === undefined)
}

{
  const w = await world()
  w.breaks.keeping = true
  await w.morning()
  const r = await w.build({ rows }, 'r10')
  check('where the rows cannot be kept, the morning still asks them, and the debug log says a reload would lose them', r.deny === undefined && handedIn(r.result)?.questions.length === 1 && w.drawn.some(t => t.includes("the morning's rows could not be kept in this session's state (the state is full)")), `${r.deny ?? ''} ${w.drawn.join(' ')}`)
}

console.log(`SUITE-RESULT passed=${pass} failed=${fail}`)
process.exitCode = fail ? 1 : 0
