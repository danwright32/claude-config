import { register as pickerManners } from '../payload/mods/picker-manners/hooks/register.ts'
import { morningAsked, morningKeptFor, morningPickerTool, morningRecorded, setMorningRows } from '../payload/mods/scope-modes/hooks/morningwire.ts'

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

const world = () => {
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
  const breaks = { state: false }
  const get = $.state.get
  $.state.get = async r => {
    if (breaks.state && r.plugin === 'scope-modes') throw new Error('the state is gone')
    return get(r)
  }
  const answered: string[] = []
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
    questionSettled: async () => ({ said: [], kept: true }),
  }
  const asked: string[] = []
  const build = async (input: Record<string, unknown>, id: string) => {
    const r = (await morningPickerTool($ as never, io as never, input, id)) as { deny?: string; result?: string }
    texts.push(r.deny ?? r.result ?? '')
    return r
  }
  const ask = async (call: Call, answer: (q: Question) => unknown): Promise<Result> => {
    const r = await (asks[0] as Hook)($, { tool: 'AskUserQuestion', tool_use_id: 'q', ...call }, async e => {
      const kept = await morningKeptFor($ as never, e as never)
      if (kept === undefined) return { deny: 'scope modes keeps no such picker' }
      const first = (e as Call).questions[0] as Question
      asked.push(first.question)
      const given = await answer(first)
      const result = { result: { answers: given === undefined ? {} : { [first.question]: given } } }
      morningAsked(kept as never)
      const { told, handed } = await morningRecorded($ as never, io as never, kept as never, result)
      drawn.push(...told)
      return { ...result, context: handed }
    })
    texts.push(r.deny ?? '', ...(r.context ?? []))
    return r
  }
  return { build, ask, asked, answered, written, texts, drawn, breaks, state }
}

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
const morning = () => setMorningRows({ questions: questions as never, merges: 5, look: [1, 2, 3, 4].map(k => `Kind ${k}: a row`), parked: [], banned: 5 })
const pickerOf = (text: string | undefined): Call => handedIn(text) ?? { questions: [], metadata: { source: '' } }
const names = (question: string, n: string) => new RegExp(`(^|[^0-9.])${n.replace('.', '\\.')}(?![0-9])`).test(question)

{
  const w = world()
  morning()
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
  const w = world()
  morning()
  const first = handedIn((await w.build({ rows }, 'm2')).result) as Call
  const r = await w.ask(first, answer)
  check(`a picker ${how} is handed back to ask again`, same(handedIn(r.context?.join('\n')), first), r.deny ?? r.context?.join('\n'))
  check(`a picker ${how} says why nothing is recorded, and records nothing`, (r.context ?? []).join('\n').includes(said) && w.answered.length === 0, r.context?.join('\n'))
}

{
  const w = world()
  morning()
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
  const w = world()
  setMorningRows({ questions: questions as never, merges: 0, look: [], parked: [], banned: 0 })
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
  const w = world()
  morning()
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
  const w = world()
  morning()
  const first = pickerOf((await w.build({ rows }, 'm9')).result)
  const { later: _, ...old } = w.state.get('scope-modes/morningPicker') as Record<string, unknown>
  w.state.set('scope-modes/morningPicker', old)
  const r = await w.ask(first, none).catch((err: unknown): Result => ({ context: [`threw ${String(err)}`] }))
  check('a picker kept in the shape from before is read as none, never answered into an error', r.deny === 'scope modes keeps no such picker', r.deny ?? r.context?.join())
}

{
  const w = world()
  setMorningRows({ questions: questions as never, merges: 0, look: [], parked: [], banned: 0 })
  const first = pickerOf((await w.build({ rows: rows.slice(0, 2) }, 'm10')).result)
  const kept = w.state.get('scope-modes/morningPicker') as { rows: object[] }
  w.state.set('scope-modes/morningPicker', { ...kept, rows: kept.rows.map(r => ({ ...r, of: 'a morning from before the mods reloaded' })) })
  const r = await w.ask(first, none)
  check('a question numbered before the mods reloaded is never recorded under a number given since', r.deny === undefined && w.answered.length === 0 && (r.context ?? []).join('\n').includes('3.1 (Whether to keep flag 1) is recorded for no question'), `${w.answered.join()} ${r.deny ?? r.context?.join('\n')}`)
  check('and he is told so', w.drawn.some(t => t.startsWith('Your answer to 3.1, "Drop it", could not be matched to its question')), w.drawn.join('\n'))
}

console.log(`SUITE-RESULT passed=${pass} failed=${fail}`)
process.exit(fail ? 1 : 0)
