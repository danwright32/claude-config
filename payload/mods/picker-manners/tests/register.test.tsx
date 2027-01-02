import { expect, mock } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { MORNING_CHANGED } from '../hooks/pickers.ts'
import type { On, Register } from 'claude-code'
import type {} from '../types/index.d.ts'
import { AS_IT_REALLY_WAS, REFUSED, type Before, type Picker } from './refused-questions.ts'
import { isDans } from './mod-kit/hooks/origin.ts'
import { checkOffAnswered, offTheDialog } from '../hooks/register.ts'
import { GO_TO_SLEEP, itemChoices, openQuestionsIn, SKIP_QUESTION } from '../hooks/mod-kit/openquestions.ts'
import { NEEDS_LISTED } from '../hooks/mod-kit/needsdan.ts'
import { dialogOf } from '../hooks/mod-kit/asked.ts'
import { rowsAt } from '../hooks/mod-kit/shown.ts'
import { allowanceCall } from '../hooks/mod-kit/ghallowance.ts'

// Picker manners (#615) leaves the asking to Claude Code's own dialog (#744, decided with Dan on
// 2026-10-05): its band question waited for a press through the mod's own $ noun, which Claude Code
// cuts off at 10 seconds in a live session, so the dialog then asked every question a second time.
// What the mod still does: one question per call, and next issue pickers off for the session on
// request, back with /pickers on.

const QUESTION = {
  question: "How long should the registry keep a closed session's record?",
  header: 'Retention',
  multiSelect: false,
  options: [
    { label: '1 day', description: 'Smallest folder, but a Friday session is gone by Monday.' },
    { label: '7 days', description: 'Covers a long weekend and a week away.' },
  ],
}

// mod-kit, standing in (#1135): whether a prompt is Dan's words is mod-kit's one answer. A plugin in a
// test runs in its own environment, so the stand-in asks the world (`__modkit`), which reads with a
// byte for byte copy of mod-kit's reader under tests/mod-kit, held to mod-kit's by
// tools/check-mod-shared-parts.sh. The kit's other members are never reached here.
const modKit: { name: string; register: Register } = {
  name: 'mod-kit',
  register: on => {
    on('engine.create', async ($, e, next) => {
      const built = await next(e)
      const isDans = async (input: unknown) => {
        // A mod-kit loaded before it had the reader (a reload can leave one, standing rule 5).
        if ((input as { origin?: { breaks?: true } }).origin?.breaks) throw new TypeError('$.modkit.isDans is not a function')
        const r = await built.process.run(['__modkit', 'isDans', JSON.stringify(input)])
        if (r.exitCode !== 0) throw new Error(r.stderr)
        return JSON.parse(r.stdout) as boolean
      }
      const commands = async (input: unknown) => [String((input as { command?: unknown }).command ?? '').split(' ')]
      const git = async ({ words }: { words: string[] }) => ({ sub: words[1], args: words.slice(2), dir: undefined })
      const gh = async ({ words }: { words: string[] }) => ({ sub: words[1], act: words[2], flags: [], positionals: words.slice(3), unreadable: false })
      const modkit: Record<string, unknown> = { isDans, commands, git, gh }
      // #1299: a mod-kit loaded before it had a member, named by a plugin in the fold,
      // kit-lacks-<member in kebab case>, since this plugin runs apart from the test's module; the
      // call site then throws in the mod itself, as the runtime words it.
      for (const p of e.plugins) {
        const lacks = /^kit-lacks-([a-z-]+)$/.exec(p)?.[1]?.replace(/-([a-z])/g, (_m: string, c: string) => c.toUpperCase())
        if (lacks) delete (modkit as Record<string, unknown>)[lacks]
      }
      return { ...built, modkit: modkit as never }
    })
  },
}
const KIT = { plugins: [modKit] }
// #1299: the same, with a mod-kit loaded before it had isDans.
const OLD_KIT = { plugins: [modKit, { name: 'kit-lacks-is-dans', register: (() => undefined) as Register }] }

// Claude Code beneath the mod: its own question dialog, the transcript's dim lines, the memory
// section of the system prompt, and the commands registered.
const world = (on: On, his: { answer?: string; response?: string; away?: true } = {}) => {
  const logs: string[] = []
  const reachedEngine: string[] = []
  on('tool.call', ($, e) => {
    reachedEngine.push(String(e.tool))
    const asked = String((e as { questions?: { question?: string }[] }).questions?.[0]?.question)
    if (his.away) return { result: { questions: [], answers: {}, afkTimeoutMs: 60_000 } } as never
    return { result: { questions: [], answers: his.answer === undefined ? { engine: 'picker' } : { [asked]: his.answer }, ...(his.response === undefined ? {} : { response: his.response }) } } as never
  })
  const beneath: { drops?: string } = {}
  on('prompt.submit', ($, e) => {
    delivered = e.context ?? []
    return beneath.drops === undefined ? { text: e.text } : { drop: beneath.drops }
  })
  on('prompt.section', ($, e) => ({ text: e.text }))
  on('ui.invalidate', () => ({ value: undefined }) as never)
  on('session.start', ($, e) => ({ cwd: e.cwd }))
  on('command.register', ($, e) => ({ value: { command: e.name } }) as never)
  on('ui.log', ($, e) => {
    logs.push(String((e as { text?: string }).text))
    return { value: undefined } as never
  })
  // mod-kit's reader, as the stand-in above asks it: mod-kit's own copy.
  on('process.run', ($, e) => {
    if (e.argv[0] !== '__modkit' || e.argv[1] !== 'isDans') throw new Error(`unexpected run: ${e.argv.join(' ')}`)
    const { origin } = JSON.parse(e.argv[2] as string)
    return { value: { exitCode: 0, stdout: JSON.stringify(isDans(origin)), stderr: '', isStdoutTruncated: false, isStderrTruncated: false } } as never
  })
  return Object.assign(beneath, { logs, reachedEngine })
}

type T$ = {
  tool: { call: (e: never) => Promise<unknown> }
  prompt: { submit: (e: never) => Promise<unknown>; section: (e: never) => Promise<{ text: string | null }> }
  session: { start: (e: never) => Promise<unknown> }
  command: { run: (e: never) => Promise<unknown> }
}
type Answered = { result?: { answers: Record<string, string> }; deny?: string; text?: string }
const WHY = '\n\nNeeds you: only you know what the team needs.'
const NEEDS_DAN = { metadata: { needs: 'only-dan-knows' } }
const ask = ($: T$, q: object = { ...QUESTION, question: `${QUESTION.question}${WHY}` }, extra: object = NEEDS_DAN) => $.tool.call({ tool: 'AskUserQuestion', tool_use_id: 'q1', questions: [q], ...extra } as never) as Promise<Answered>
const type = ($: T$, text: string, kind: string | object = 'composer') => $.prompt.submit({ text, origin: typeof kind === 'string' ? { kind } : kind, wait: false } as never)
const memory = async ($: T$) => (await $.prompt.section({ name: 'memory', text: 'core memory' } as never)).text
const refused = (r: Answered) => r.deny ?? r.text

test("a question goes to Claude Code's own dialog, which asks it once", KIT, async ($, on) => {
  const w = world(on)
  const r = await ask($ as never)
  expect(r.result?.answers).toEqual({ engine: 'picker' })
  expect(w.reachedEngine).toEqual(['AskUserQuestion'])
})

// The limit on asking a question again counted Dan passing over it in the band (#703), which is
// gone, so nothing counts a pass. One counted by an earlier build and left in the session's state
// is never acted on: the question is asked (L377).
test('a question counted as talked past twice by an earlier build is still asked', KIT, async ($, on) => {
  const w = world(on)
  on('state.get', ($, e, next) => {
    if ((e as { key?: string }).key === 'passed') return { value: { value: [{ question: "how long should the registry keep a closed session s record", header: 'retention', count: 2 }], version: 2 } } as never
    return next(e)
  })
  const r = await ask($ as never)
  expect(r.result?.answers).toEqual({ engine: 'picker' })
  expect(w.reachedEngine).toEqual(['AskUserQuestion'])
})

test('a question that does not say why it needs Dan never reaches the dialog', KIT, async ($, on) => {
  const w = world(on)
  expect(refused(await ask($ as never, QUESTION, {}))).toMatch(/^Nothing was asked: this question does not say why it needs Dan/)
  expect(w.reachedEngine).toEqual([])
})

const HE_ASKED = { ...QUESTION, question: "Which retention should I pick for a closed session's record?\n\nNeeds you: you said you would choose this." }
const quoting = (quote: string) => ({ metadata: { needs: 'he-asked', quote } })

test('words he typed that are not about the choice do not get a question asked as his (#5960)', KIT, async ($, on) => {
  const w = world(on)
  await type($ as never, 'From now on stop putting approvals on a card and ask me in a picker.')
  await type($ as never, 'Go ahead, but let me pick the retention.')
  const said = refused(await ask($ as never, HE_ASKED, quoting('stop putting approvals on a card and ask me in a picker')))
  expect(said).toContain('not about this choice')
  expect(said).toContain('ask it under that kind')
  expect(w.reachedEngine).toEqual([])
  expect((await ask($ as never, HE_ASKED, quoting('let me pick the retention'))).deny).toBeUndefined()
  expect(w.reachedEngine).toEqual(['AskUserQuestion'])
})

const PINNED = { ...QUESTION, question: 'Should the retention you pick skip pinned sessions?\n\nNeeds you: you said you would choose this.', options: [{ label: 'Skip them' }, { label: 'Include them' }] }

test('one quote serves one question: once he chose an answer under it, a different question is refused and the same one is asked again (#5960)', KIT, async ($, on) => {
  const his: { answer?: string } = { answer: '7 days' }
  const w = world(on, his)
  await type($ as never, 'Go ahead, but let me pick the retention.')
  expect((await ask($ as never, HE_ASKED, quoting('let me pick the retention'))).deny).toBeUndefined()
  const said = refused(await ask($ as never, PINNED, quoting('let me pick the retention')))
  expect(said).toContain('One quote serves one question')
  expect(said).toContain('taken by another one ("which retention should i pick for a closed sessions record")')
  expect(refused(await ask($ as never, PINNED, quoting('pick the retention')))).toContain('One quote serves one question')
  expect(w.reachedEngine).toEqual(['AskUserQuestion'])
  expect((await ask($ as never, HE_ASKED, quoting('let me pick the retention'))).deny).toBeUndefined()
  await type($ as never, 'And let me pick whether the retention skips pinned sessions.')
  his.answer = 'Skip them'
  expect((await ask($ as never, PINNED, quoting('let me pick whether the retention skips pinned sessions'))).deny).toBeUndefined()
  expect(w.reachedEngine.length).toBe(3)
})

test('a quote is not spent by a question he typed at, talked past or was away for (#5960)', KIT, async ($, on) => {
  const his: { answer?: string; response?: string; away?: true } = { answer: 'what does 7 days cost us?' }
  const w = world(on, his)
  await type($ as never, 'Go ahead, but let me pick the retention.')
  await ask($ as never, HE_ASKED, quoting('let me pick the retention'))
  delete his.answer
  his.response = 'explain the options first'
  await ask($ as never, HE_ASKED, quoting('let me pick the retention'))
  delete his.response
  his.away = true
  await ask($ as never, HE_ASKED, quoting('let me pick the retention'))
  delete his.away
  expect((await ask($ as never, PINNED, quoting('let me pick the retention'))).deny).toBeUndefined()
  expect(w.reachedEngine.length).toBe(4)
})

test('a spent quote that could not be kept still lets the question through, and he is told once (#5960)', KIT, async ($, on) => {
  const w = world(on, { answer: '7 days' })
  on('state.set', async ($, e, next) => ((e as { key?: string }).key === 'quoted' ? ({ deny: 'state store unavailable' } as never) : next(e)))
  await type($ as never, 'Go ahead, but let me pick the retention.')
  for (let i = 0; i < 2; i++) expect((await ask($ as never, HE_ASKED, quoting('let me pick the retention'))).result?.answers).toEqual({ [HE_ASKED.question]: '7 days' })
  expect(w.logs.filter(l => l.includes('could not keep which question your words were quoted for')).length).toBe(1)
})

const HIS = { question: 'Delete the stored recordings? There is no backup.\n\nNeeds you: the recordings cannot be put back.', header: 'Delete', multiSelect: false, options: [{ label: 'Yes (Recommended)' }, { label: 'No' }] }
const NOT_HIS = { ...HIS, question: 'Delete the old branch from GitHub? It was merged into main in the last release.\n\nNeeds you: this cannot be taken back.' }
const DELETES = { metadata: { needs: 'cannot-be-undone', does: 'Yes (Recommended)' } }

test('words of his that ask to choose each one still ask him after the first of them (#5960)', KIT, async ($, on) => {
  const w = world(on, { answer: '7 days' })
  await type($ as never, 'Go ahead, but ask me about every retention you pick.')
  expect((await ask($ as never, HE_ASKED, quoting('ask me about every retention you pick'))).deny).toBeUndefined()
  expect((await ask($ as never, PINNED, quoting('ask me about every retention you pick'))).deny).toBeUndefined()
  expect(w.reachedEngine).toEqual(['AskUserQuestion', 'AskUserQuestion'])
})

test('a call of two questions says which one is not his, and never names the one that is (#5960)', KIT, async ($, on) => {
  const w = world(on)
  const said = refused(await ask($ as never, HIS, { ...DELETES, questions: [HIS, NOT_HIS] })) ?? ''
  expect(said).toMatch(/^Ask one question per call: Dan answers pickers one at a time\./)
  expect(said).toContain('Of the 2 questions here, 1 is not to be asked as written, and the other one passed this check.')
  expect(said).toContain('Question 2 ("Delete the old branch from GitHub? It was merged into mai...")')
  expect(said).not.toContain('Question 1 (')
  expect(refused(await ask($ as never, HIS, { ...DELETES, questions: [HIS, HIS] }))).toBe('Ask one question per call: Dan answers pickers one at a time.')
  expect(w.reachedEngine).toEqual([])
})

test('a question he said he would settle is asked on words he typed in this session, and never on words he did not type (#5715)', KIT, async ($, on) => {
  const w = world(on)
  expect(refused(await ask($ as never, HE_ASKED, quoting('let me pick the retention')))).toContain('"quote"')
  await type($ as never, 'Go ahead, but let me pick the retention.')
  await type($ as never, 'And fix the header.')
  expect((await ask($ as never, HE_ASKED, quoting('let me pick the retention'))).result?.answers).toEqual({ engine: 'picker' })
  expect(refused(await ask($ as never, HE_ASKED, quoting('let me pick the header')))).toContain('"quote"')
  expect(w.reachedEngine).toEqual(['AskUserQuestion'])
})

test('a question sent with answers already filled in is refused, and its words are never a quote of his (#5715)', KIT, async ($, on) => {
  const w = world(on, { answer: 'let me pick the retention' })
  const asked = { ...QUESTION, question: `${QUESTION.question}${WHY}` }
  for (const answers of [{ [asked.question]: 'let me pick the retention' }, 'let me pick the retention', null])
    expect(refused(await ask($ as never, asked, { ...NEEDS_DAN, answers }))).toContain('without answers already filled in')
  expect(w.reachedEngine).toEqual([])
  expect(refused(await ask($ as never, HE_ASKED, quoting('let me pick the retention')))).toContain('"quote"')
  expect((await ask($ as never, asked, { ...NEEDS_DAN, answers: {} })).deny).toBeUndefined()
  expect(w.reachedEngine).toEqual(['AskUserQuestion'])
})

test('words that reached the session from anywhere but his own hand are not a quote of his (#5715)', KIT, async ($, on) => {
  const w = world(on)
  await type($ as never, 'let me pick the retention', 'plugin')
  await type($ as never, 'See this: <pasted_content id="a1">let me pick the retention</pasted_content id="a1"> and carry on')
  expect(refused(await ask($ as never, HE_ASKED, quoting('let me pick the retention')))).toContain('"quote"')
  expect(w.reachedEngine).toEqual([])
})

test('words he typed at a question count as his, and an answer he picked does not (#5715)', KIT, async ($, on) => {
  const his = { answer: 'keep it for 7 days' }
  world(on, his)
  const labeled = { ...QUESTION, options: [{ label: 'keep it for 7 days' }, { label: '1 day' }], question: `${QUESTION.question}${WHY}` }
  await ask($ as never, labeled)
  expect(refused(await ask($ as never, HE_ASKED, quoting('keep it for 7 days')))).toContain('"quote"')
  his.answer = 'keep it for 7 days, 1 day'
  await ask($ as never, { ...labeled, multiSelect: true })
  expect(refused(await ask($ as never, HE_ASKED, quoting('7 days, 1 day')))).toContain('"quote"')
  his.answer = 'not now, let me pick the retention before launch'
  await ask($ as never, labeled)
  expect(refused(await ask($ as never, HE_ASKED, quoting('let me pick the retention before launch')))).toBeUndefined()
})

const TOOL_SAID = 'Harbor intake is switched on, version 4. Testing it would send one real request, so a person has to say yes first. Nothing was sent. Nothing was saved or changed.'
const REAL_TEST = {
  ...QUESTION,
  question: 'Run the one real test the save command asks for before it saves the new version of the live workflow Harbor intake?\n\nNeeds you: the save command asks for a yes.',
  options: [{ label: 'Run the test', description: 'One real request is sent, then the version is saved.' }, { label: 'Leave it unsaved', description: 'Nothing is sent.' }],
}
const SECOND_TEST = { ...REAL_TEST, question: 'Run the real test of Harbor intake a second time, for the version saved after it?\n\nNeeds you: the save command asks for a yes.' }
const toolAsked = (quote: string, needs = 'tool-asked') => ({ metadata: { needs, quote } })
let said = 0
const toolSays = async ($: T$, tool: string, input: object, result: unknown, { agentId, refused: isRefused = false }: { agentId?: string; refused?: boolean } = {}) => {
  const id = `said-${++said}`
  const { session } = $ as unknown as { session: { append: (e: never) => Promise<unknown> } }
  const row = { origin: { kind: 'engine' }, ...(agentId ? { agentId } : {}) }
  await session.append({ ...row, door: 'response', uuid: `${id}-call`, message: { type: 'assistant', role: 'assistant', content: [{ type: 'tool_use', id, name: tool, input }] } } as never)
  await session.append({ ...row, door: 'tool-result', uuid: `${id}-result`, message: { type: 'user', role: 'user', content: [{ type: 'tool_result', tool_use_id: id, ...(isRefused ? { is_error: true } : {}), content: result }] } } as never)
}
const SAVE = { command: 'shipit save harbor-intake', description: 'Save the new version of the workflow' }

const says = async ($: T$, text: string, agentId?: string) => {
  const { session } = $ as unknown as { session: { append: (e: never) => Promise<unknown> } }
  await session.append({ origin: { kind: 'engine' }, ...(agentId ? { agentId } : {}), door: 'response', uuid: `reply-${++said}`, message: { type: 'assistant', role: 'assistant', content: [{ type: 'text', text }] } } as never)
}
const handsOver = (on: On, carried: unknown) =>
  on('state.get', ($, e, next) => ((e as { plugin?: string; key?: string }).plugin === 'handoff' && (e as { key?: string }).key === 'carried' ? ({ value: { value: carried, version: 1 } } as never) : next(e)))
const pickerOf = (p: Picker) => ({ question: p.question, header: 'Pick', multiSelect: false, options: [...p.options] })
const goesThrough = async ($: T$, before: readonly Before[]) => {
  for (const b of before) {
    if ('he' in b) await type($, b.he)
    if ('pasted' in b) await type($, `${b.around ?? ''}\n\n<pasted_content id="p1">\n${b.pasted}\n</pasted_content id="p1">`)
    if ('session' in b) await says($, b.session)
    if ('tool' in b) await toolSays($, b.tool, b.input, b.result)
    if ('refused' in b) expect(refused(await ask($, pickerOf(b.refused), { metadata: b.refused.metadata ?? {} }))).toMatch(/^Nothing was asked/)
  }
}

for (const one of [...REFUSED, ...AS_IT_REALLY_WAS])
  test(`a real refusal, in invented words: ${one.name} ${one.reaches ? 'reaches him' : 'is still refused'} (#6126, #5797)`, KIT, async ($, on) => {
    const w = world(on, { answer: one.asks.options[0]?.label ?? '' })
    handsOver(on, one.before.flatMap(b => ('handedOver' in b ? [b.handedOver] : [])))
    await goesThrough($ as never, one.before)
    const answer = refused(await ask($ as never, pickerOf(one.asks), { metadata: one.asks.metadata ?? {} }))
    expect(answer === undefined).toBe(one.reaches)
    if (one.says !== undefined) expect(answer).toContain(one.says)
    expect(w.reachedEngine).toEqual(one.reaches ? ['AskUserQuestion'] : [])
  })

test('after he asks where the picker is, the refused question goes through once, and a different one never does (#6126)', KIT, async ($, on) => {
  const w = world(on, { answer: '7 days' })
  const UNSTATED = { ...QUESTION }
  const OTHER = { ...QUESTION, question: 'Should the Harbor header be blue or green on the new page?' }
  expect(refused(await ask($ as never, UNSTATED, {}))).toMatch(/^Nothing was asked/)
  await type($ as never, 'why no picker?')
  expect(refused(await ask($ as never, OTHER, {}))).toMatch(/^Nothing was asked/)
  expect((await ask($ as never, UNSTATED, {})).result?.answers).toEqual({ [UNSTATED.question]: '7 days' })
  expect(refused(await ask($ as never, UNSTATED, {}))).toMatch(/^Nothing was asked/)
  expect(w.reachedEngine).toEqual(['AskUserQuestion'])
})

test('a question he was away for or typed at stays let through until he answers it (#6126)', KIT, async ($, on) => {
  const his: { answer?: string; away?: true } = { away: true }
  const w = world(on, his)
  await ask($ as never, QUESTION, {})
  await type($ as never, 'no picker?')
  expect((await ask($ as never, QUESTION, {})).deny).toBeUndefined()
  delete his.away
  his.answer = 'what does 7 days cost?'
  expect((await ask($ as never, QUESTION, {})).deny).toBeUndefined()
  his.answer = '7 days'
  expect((await ask($ as never, QUESTION, {})).deny).toBeUndefined()
  expect(refused(await ask($ as never, QUESTION, {}))).toMatch(/^Nothing was asked/)
  expect(w.reachedEngine.length).toBe(3)
})

test('a message not typed by him, and one about something else, let nothing through (#6126)', KIT, async ($, on) => {
  const w = world(on)
  await ask($ as never, QUESTION, {})
  await type($ as never, 'no picker?', 'plugin')
  await type($ as never, '<pasted_content id="a">no picker?</pasted_content id="a">')
  await type($ as never, 'the picker manners mod is missing a test')
  expect(refused(await ask($ as never, QUESTION, {}))).toMatch(/^Nothing was asked/)
  expect(w.reachedEngine).toEqual([])
})

test('the checks on how a picker is laid out and read still hold a question he asked to see (#6126)', KIT, async ($, on) => {
  const w = world(on)
  await ask($ as never, QUESTION, {})
  await type($ as never, 'no picker?')
  expect(refused(await ask($ as never, QUESTION, { questions: [QUESTION, QUESTION] }))).toMatch(/^Ask one question per call/)
  expect(refused(await ask($ as never, QUESTION, { answers: { [QUESTION.question]: '7 days' } }))).toContain('without answers already filled in')
  const UNREAD = { ...QUESTION, question: `${QUESTION.question} It is for o/r#12. ${'The registry keeps every record it is given. '.repeat(60)}` }
  await ask($ as never, UNREAD, {})
  await type($ as never, 'no picker?')
  expect(refused(await ask($ as never, UNREAD, {}))).toContain('would not reach Dan as written')
  expect(w.reachedEngine).toEqual([])
})

let delivered: readonly string[] = []
const beside = async ($: T$, text: string, kind: string | object = 'composer') => {
  delivered = []
  await type($, text, kind)
  return delivered.join('\n')
}

test('a message that brings a refused question back tells the session, beside it, which question to ask again now, and that it may be wanting none (#6182)', KIT, async ($, on) => {
  const w = world(on, { answer: '7 days' })
  await ask($ as never, QUESTION, {})
  const line = await beside($ as never, 'no picker?')
  expect(line).toContain(`"${QUESTION.question}"`)
  for (const part of ['is not checked this once', 'AskUserQuestion', 'in the same words', 'wants no question']) expect(line).toContain(part)
  expect(await beside($ as never, 'still no picker?')).toContain(`"${QUESTION.question}"`)
  expect((await ask($ as never, QUESTION, {})).deny).toBeUndefined()
  expect(w.reachedEngine).toEqual(['AskUserQuestion'])
  expect(await beside($ as never, 'no picker?')).toBe('')
})

const OTHER = { ...QUESTION, question: 'Which folder should the harbor copy go to first?' }
const THIRD = { ...QUESTION, question: 'Should the quarry backup be switched off on weekends?' }
const ON_ISSUE = 'It is for o/r#12.'
const BACKGROUND = Array.from({ length: 100 }, (_, i) => `The registry tells keeper${'abcdefghij'[i % 10]}${'klmnopqrst'[Math.floor(i / 10)]} of it.`).join(' ')
const TOO_LONG = { ...QUESTION, question: `${QUESTION.question} ${ON_ISSUE} ${BACKGROUND}` }
const HIDDEN = { ...QUESTION, question: `${QUESTION.question} It is for\u200b o/r#12.` }
const HIDDEN_IN_A_WORD = { ...QUESTION, question: `${QUESTION.question.replace('record', 'rec\u200bord')} ${ON_ISSUE}` }
const KINDS_REFUSED: readonly { kind: string; first: object; words: RegExp; says: readonly string[]; fixed: object }[] = [
  { kind: 'for its reason', first: { questions: [QUESTION] }, words: /^Nothing was asked/, says: ['for its reason', 'in the same words'], fixed: QUESTION },
  { kind: 'for several questions in one call', first: { questions: [QUESTION, OTHER] }, words: /^Ask one question per call/, says: ['more than one question', 'by itself in the call'], fixed: QUESTION },
  { kind: 'for answers filled in', first: { questions: [QUESTION], answers: { [QUESTION.question]: '7 days' } }, words: /answers already filled in/, says: ['answers already filled in', 'with no answers filled in'], fixed: QUESTION },
  { kind: 'as too long to read', first: { questions: [TOO_LONG] }, words: /would not reach Dan as written/, says: ['would not reach him as written', `word for word: "${QUESTION.question}"`], fixed: { ...QUESTION, question: `${QUESTION.question} ${ON_ISSUE}` } },
  { kind: 'as holding a hidden character', first: { questions: [HIDDEN] }, words: /would not reach Dan as written/, says: ['would not reach him as written', `word for word: "${QUESTION.question}"`], fixed: { ...QUESTION, question: `${QUESTION.question} ${ON_ISSUE}` } },
  { kind: 'as holding a hidden character inside a word', first: { questions: [HIDDEN_IN_A_WORD] }, words: /would not reach Dan as written/, says: ['would not reach him as written', `word for word: "${QUESTION.question}"`], fixed: { ...QUESTION, question: `${QUESTION.question} ${ON_ISSUE}` } },
]
for (const one of KINDS_REFUSED)
  test(`a question refused ${one.kind}: the line says what to put right, the same call is still refused, and following the line gets it asked (#6182)`, KIT, async ($, on) => {
    const w = world(on, { answer: '7 days' })
    expect(refused(await ask($ as never, {}, one.first))).toMatch(one.words)
    const line = await beside($ as never, 'no picker?')
    for (const part of [...one.says, 'every other check still holds']) expect(line).toContain(part)
    expect(line).not.toMatch(/whatever it was refused for|\u200b/)
    if (one.kind !== 'for its reason') {
      expect(refused(await ask($ as never, {}, one.first))).toMatch(one.words)
      expect(w.reachedEngine).toEqual([])
    }
    expect(refused(await ask($ as never, THIRD, {}))).toMatch(/^Nothing was asked/)
    expect((await ask($ as never, one.fixed, {})).deny).toBeUndefined()
    expect(w.reachedEngine).toEqual(['AskUserQuestion'])
    expect(refused(await ask($ as never, one.fixed, {}))).toMatch(/^Nothing was asked/)
  })

test('one of several questions that is also too long is asked once both are put right, and a different question on the same subject is not (#6182)', KIT, async ($, on) => {
  const w = world(on, { answer: '7 days' })
  await ask($ as never, {}, { questions: [TOO_LONG, OTHER] })
  await beside($ as never, 'no picker?')
  expect(refused(await ask($ as never, TOO_LONG, {}))).toContain('would not reach Dan as written')
  expect(refused(await ask($ as never, { ...QUESTION, question: `Should the registry keep every record it is given? ${ON_ISSUE}` }, {}))).toMatch(/^Nothing was asked/)
  expect(refused(await ask($ as never, { ...QUESTION, question: `${QUESTION.question} It is for o/r#13.` }, {}))).toMatch(/^Nothing was asked/)
  expect((await ask($ as never, { ...QUESTION, question: `${QUESTION.question} ${ON_ISSUE}` }, {})).deny).toBeUndefined()
  expect(w.reachedEngine).toEqual(['AskUserQuestion'])
})

test('a question too long to read with no sentence that ends in a question mark is promised nothing about its reason (#6182)', KIT, async ($, on) => {
  world(on)
  await ask($ as never, { ...QUESTION, question: `Pick how long o/r#12 keeps a record. ${BACKGROUND}` }, {})
  const line = await beside($ as never, 'no picker?')
  expect(line).toContain('give it a true reason')
  expect(line).not.toContain('is not checked')
})

test('a question written in plain words is named the same way, one refused before it is named too, and a long one is cut short (#6182)', KIT, async ($, on) => {
  world(on)
  const PLAIN = 'Want me to list the files in the Harbor reports folder once, using the uploads connection?'
  await says($ as never, `It works.\n\n${PLAIN}`)
  const one = await beside($ as never, 'where is the picker?')
  expect(one).toContain(`"${PLAIN}"`)
  expect(one).not.toContain('" or "')
  await ask($ as never, QUESTION, {})
  expect(await beside($ as never, 'where is the picker?')).toContain(`"${QUESTION.question}" or "${PLAIN}"`)
  const LONG = `Should the Harbor registry keep ${'every one of the old records '.repeat(20)}for 7 days?`
  await ask($ as never, { ...QUESTION, question: LONG }, {})
  const long = await beside($ as never, 'where is the picker?')
  expect(long).toContain(LONG.slice(0, 150))
  expect(long).not.toContain(LONG.slice(0, 250))
})

test('no line goes beside a message with nothing refused, one about something else, one that is not his typing, or one that was dropped (#6182)', KIT, async ($, on) => {
  const w = world(on)
  expect(await beside($ as never, 'no picker?')).toBe('')
  await ask($ as never, QUESTION, {})
  expect(await beside($ as never, 'the picker manners mod is missing a test')).toBe('')
  for (const kind of ['plugin', 'peer', 'task-notification', { kind: 'peer', from: 'agent-1' }]) expect(await beside($ as never, 'no picker?', kind)).toBe('')
  expect(await beside($ as never, '<pasted_content id="a">no picker?</pasted_content id="a">')).toBe('')
  expect(w.reachedEngine).toEqual([])
  w.drops = 'a hook beneath dropped it'
  expect(await type($ as never, 'no picker?')).toEqual({ drop: 'a hook beneath dropped it' } as never)
})

test('no line goes beside a message whose mark could not be kept, since the question would be refused again (#6182)', KIT, async ($, on) => {
  world(on)
  on('state.set', async ($, e, next) => {
    const kept = e as unknown as { key?: string; value?: { wanted?: unknown } }
    return kept.key === 'missed' && kept.value?.wanted !== undefined ? ({ deny: 'state store unavailable' } as never) : next(e)
  })
  await ask($ as never, QUESTION, {})
  expect(await beside($ as never, 'no picker?')).toBe('')
  expect(refused(await ask($ as never, QUESTION, {}))).toMatch(/^Nothing was asked/)
})

test("a question an agent of the session wrote in its own reply is not one put to him (#6126)", KIT, async ($, on) => {
  const w = world(on)
  await says($ as never, QUESTION.question, 'agent-1')
  await type($ as never, 'no picker?')
  expect(refused(await ask($ as never, QUESTION, {}))).toMatch(/^Nothing was asked/)
  await says($ as never, QUESTION.question)
  await type($ as never, 'no picker?')
  expect((await ask($ as never, QUESTION, {})).deny).toBeUndefined()
  expect(w.reachedEngine).toEqual(['AskUserQuestion'])
})

test('what was refused could not be kept: he is told once, and the refusal stands as before (#6126)', KIT, async ($, on) => {
  const w = world(on)
  on('state.set', async ($, e, next) => ((e as { key?: string }).key === 'missed' ? ({ deny: 'state store unavailable' } as never) : next(e)))
  for (let i = 0; i < 2; i++) expect(refused(await ask($ as never, QUESTION, {}))).toMatch(/^Nothing was asked/)
  await type($ as never, 'no picker?')
  expect(w.logs.filter(l => l.includes('could not keep which question was refused')).length).toBe(1)
})

test('words carried over that he pasted there count only where they tell the session to ask him, and what the handoff could not carry is said (#5797)', KIT, async ($, on) => {
  const w = world(on)
  const carried: unknown[] = [{ said: ['Go ahead, but let me pick the retention.'], pasted: ['Ask me before the retention of a closed session is set.'] }]
  handsOver(on, carried)
  expect((await ask($ as never, HE_ASKED, quoting('let me pick the retention'))).deny).toBeUndefined()
  expect((await ask($ as never, HE_ASKED, quoting('Ask me before the retention of a closed session is set'))).deny).toBeUndefined()
  carried.splice(0, 1, { missing: 'that handoff was saved without them' })
  expect(refused(await ask($ as never, HE_ASKED, quoting('let me pick the retention')))).toContain('could not be read (that handoff was saved without them)')
  await type($ as never, 'let me pick the retention')
  expect((await ask($ as never, HE_ASKED, quoting('let me pick the retention'))).deny).toBeUndefined()
  expect(w.reachedEngine.length).toBe(3)
})

test('a handoff record that cannot be read is said in the refusal, and the words of this session still count (#5797)', KIT, async ($, on) => {
  world(on)
  on('state.get', ($, e, next) => {
    if ((e as { plugin?: string }).plugin === 'handoff') return { deny: 'state store unavailable' } as never
    return next(e)
  })
  expect(refused(await ask($ as never, HE_ASKED, quoting('let me pick the retention')))).toContain('What he typed in the session that handed over to this one could not be read (')
  await type($ as never, 'let me pick the retention')
  expect((await ask($ as never, HE_ASKED, quoting('let me pick the retention'))).deny).toBeUndefined()
})

test("a step a tool will not take without a person's yes is asked on the tool's own words, and refused without them (#6058)", KIT, async ($, on) => {
  const w = world(on, { answer: 'Run the test' })
  expect(refused(await ask($ as never, REAL_TEST, toolAsked('a person has to say yes first')))).toContain('"tool-asked" is not true of this question. No tool or check returned those words')
  expect(w.reachedEngine).toEqual([])
  await toolSays($ as never, 'Bash', SAVE, TOOL_SAID)
  expect((await ask($ as never, REAL_TEST, toolAsked('a person has to say yes first'))).deny).toBeUndefined()
  expect(w.reachedEngine).toEqual(['AskUserQuestion'])
})

test("the tool's words are taken under the rules' own words for the kind, and from a refusal or a list of text blocks (#6058)", KIT, async ($, on) => {
  const w = world(on, { answer: 'Run the test' })
  await toolSays($ as never, 'mcp__shipit__save', { workflow: 'harbor-intake' }, [{ type: 'text', text: TOOL_SAID }], { refused: true })
  expect((await ask($ as never, REAL_TEST, toolAsked('a person has to say yes first', "a step a tool or check will not take without a person's own yes"))).deny).toBeUndefined()
  expect(w.reachedEngine).toEqual(['AskUserQuestion'])
})

test('what git or gh said is kept from a step it would not take, and not from a read of what is stored (#6058)', KIT, async ($, on) => {
  const w = world(on, { answer: 'Run the test' })
  for (const command of ['git show main:notes.md', 'gh issue view 12']) await toolSays($ as never, 'Bash', { command }, TOOL_SAID)
  expect(refused(await ask($ as never, REAL_TEST, toolAsked('a person has to say yes first')))).toContain('No tool or check returned those words')
  for (const command of ['git reset --hard', 'gh workflow run release.yml']) {
    await toolSays($ as never, 'Bash', { command }, TOOL_SAID)
    expect((await ask($ as never, REAL_TEST, toolAsked('a person has to say yes first'))).deny).toBeUndefined()
  }
  expect(w.reachedEngine.length).toBe(2)
})

test('one piece of proof serves one question: once he chose an answer, the same words ask nothing more until a tool says them again (#6058)', KIT, async ($, on) => {
  const his: { answer?: string } = { answer: 'Run the test' }
  const w = world(on, his)
  await toolSays($ as never, 'Bash', SAVE, TOOL_SAID)
  expect((await ask($ as never, REAL_TEST, toolAsked('a person has to say yes first'))).deny).toBeUndefined()
  expect(refused(await ask($ as never, SECOND_TEST, toolAsked('a person has to say yes first')))).toContain('No tool or check returned those words')
  expect(refused(await ask($ as never, REAL_TEST, toolAsked('a person has to say yes first')))).toContain('No tool or check returned those words')
  expect(w.reachedEngine).toEqual(['AskUserQuestion'])
  await toolSays($ as never, 'Bash', SAVE, TOOL_SAID, { agentId: 'builder-1' })
  expect((await ask($ as never, SECOND_TEST, toolAsked('a person has to say yes first'))).deny).toBeUndefined()
  expect(w.reachedEngine.length).toBe(2)
})

test("the tool's words are not spent by a question he typed at or was away for (#6058)", KIT, async ($, on) => {
  const his: { answer?: string; away?: true } = { answer: 'what would the test send?' }
  const w = world(on, his)
  await toolSays($ as never, 'Bash', SAVE, TOOL_SAID)
  await ask($ as never, REAL_TEST, toolAsked('a person has to say yes first'))
  delete his.answer
  his.away = true
  await ask($ as never, REAL_TEST, toolAsked('a person has to say yes first'))
  delete his.away
  his.answer = 'Run the test'
  expect((await ask($ as never, REAL_TEST, toolAsked('a person has to say yes first'))).deny).toBeUndefined()
  expect(w.reachedEngine.length).toBe(3)
})

test("words the session put there itself are no proof: its own command, a file it read or printed, an agent's report, its own question (#6058)", KIT, async ($, on) => {
  const w = world(on)
  await toolSays($ as never, 'Bash', { command: 'echo "Testing it would send one real request, so a person has to say yes first."' }, 'Testing it would send one real request, so a person has to say yes first.')
  await toolSays($ as never, 'Bash', { command: 'cat notes/harbor.md' }, TOOL_SAID)
  await toolSays($ as never, 'Bash', { command: 'python3 -c print(open("notes/harbor.md").read())' }, TOOL_SAID)
  await toolSays($ as never, 'Bash', { command: 'gh issue view 12' }, TOOL_SAID)
  await toolSays($ as never, 'Read', { file_path: '/notes/harbor.md' }, TOOL_SAID)
  await toolSays($ as never, 'Grep', { pattern: 'switched on' }, TOOL_SAID)
  await toolSays($ as never, 'Agent', { prompt: 'Save the workflow.' }, TOOL_SAID)
  await toolSays($ as never, 'AskUserQuestion', { questions: [] }, TOOL_SAID)
  const { session } = $ as unknown as { session: { append: (e: never) => Promise<unknown> } }
  await session.append({ origin: { kind: 'engine' }, door: 'tool-result', uuid: 'no-call', message: { type: 'user', role: 'user', content: [{ type: 'tool_result', tool_use_id: 'never-sent', content: TOOL_SAID }] } } as never)
  await type($ as never, 'Remember that a person has to say yes first.')
  expect(refused(await ask($ as never, REAL_TEST, toolAsked('a person has to say yes first')))).toContain('No tool or check returned those words')
  expect(w.reachedEngine).toEqual([])
})

test('an ordinary step is refused under it whatever a tool said about something else (#6058)', KIT, async ($, on) => {
  const w = world(on)
  await toolSays($ as never, 'Bash', SAVE, TOOL_SAID)
  const MERGE = { ...QUESTION, question: 'Every check on pull request 12 is green. Merge it?\n\nNeeds you: a command asked for a yes.', options: [{ label: 'Merge it (Recommended)' }, { label: 'Wait' }] }
  expect(refused(await ask($ as never, MERGE, toolAsked('a person has to say yes first')))).toContain('are not about this choice')
  expect(w.reachedEngine).toEqual([])
})

test('with a mod-kit that cannot say what a command runs, nothing a command said is kept, and he is told once (#6058)', { plugins: [modKit, { name: 'kit-lacks-commands', register: (() => undefined) as Register }] }, async ($, on) => {
  const w = world(on)
  for (let i = 0; i < 2; i++) await toolSays($ as never, 'Bash', SAVE, TOOL_SAID)
  expect(w.logs.filter(l => l.includes('could not ask mod-kit what a command runs')).length).toBe(1)
  expect(refused(await ask($ as never, REAL_TEST, toolAsked('a person has to say yes first')))).toContain('No tool or check returned those words')
  await toolSays($ as never, 'mcp__shipit__save', { workflow: 'harbor-intake' }, TOOL_SAID)
  expect((await ask($ as never, REAL_TEST, toolAsked('a person has to say yes first'))).deny).toBeUndefined()
})

test('tool words that could not be kept leave every other hook working, and he is told once (#6058)', KIT, async ($, on) => {
  const w = world(on)
  on('state.set', async ($, e, next) => ((e as { key?: string }).key === 'toolSaid' ? ({ deny: 'state store unavailable' } as never) : next(e)))
  for (let i = 0; i < 2; i++) await toolSays($ as never, 'Bash', SAVE, TOOL_SAID)
  expect(w.logs.filter(l => l.includes('could not keep what a tool said')).length).toBe(1)
  expect(refused(await ask($ as never, REAL_TEST, toolAsked('a person has to say yes first')))).toContain('No tool or check returned those words')
})

test('a message that could not be kept still goes on, and he is told once (#5715)', KIT, async ($, on) => {
  const w = world(on)
  on('state.set', async ($, e, next) => ((e as { key?: string }).key === 'said' ? ({ deny: 'state store unavailable' } as never) : next(e)))
  for (let i = 0; i < 2; i++) expect(((await type($ as never, 'let me pick the retention')) as { text?: string }).text).toBe('let me pick the retention')
  expect(w.logs.filter(l => l.includes('could not keep what you typed')).length).toBe(1)
})

const RECOMMENDS = { ...QUESTION, options: [{ label: '7 days (Recommended)' }, { label: '1 day' }] }
const loads = ($: T$, skill: string, extra: object = {}) => $.tool.call({ tool: 'Skill', tool_use_id: 's1', skill, ...extra } as never)
let rows = 0
const jobTool = async ($: T$, tool: string, input: object = {}, { agentId, refused: isRefused = false }: { agentId?: string; refused?: boolean } = {}) => {
  const id = `job-${++rows}`
  const { session } = $ as unknown as { session: { append: (e: never) => Promise<unknown> } }
  const row = { origin: { kind: 'engine' }, ...(agentId ? { agentId } : {}) }
  await session.append({ ...row, door: 'response', uuid: `${id}-call`, message: { type: 'assistant', role: 'assistant', content: [{ type: 'tool_use', id, name: `mcp__bigger-is-better__${tool}`, input }] } } as never)
  await session.append({ ...row, door: 'tool-result', uuid: `${id}-result`, message: { type: 'user', role: 'user', content: [{ type: 'tool_result', tool_use_id: id, ...(isRefused ? { is_error: true } : {}), content: 'said' }] } } as never)
}
const runs = ($: T$, command: string, origin: object = { kind: 'composer' }) => $.command.run({ command, args: '', origin } as never)

for (const skill of ['feature-discovery', 'grilling', 'plan-lite', 'plan-council', 'writing-prds', 'userSettings:grilling'])
  test(`every question of an interview is put to him, a recommended answer included: ${skill} (#5715)`, KIT, async ($, on) => {
    const w = world(on)
    expect(refused(await ask($ as never, RECOMMENDS, {}))).toMatch(/^Nothing was asked/)
    await type($ as never, 'Interview me about this first.')
    await loads($ as never, skill)
    expect((await ask($ as never, RECOMMENDS, {})).result?.answers).toEqual({ engine: 'picker' })
    expect((await ask($ as never, { ...RECOMMENDS, question: `Another?${WHY}` })).result?.answers).toEqual({ engine: 'picker' })
    expect(await memory($ as never)).toContain('An interview Dan asked for is running')
    expect(w.reachedEngine.filter(t => t === 'AskUserQuestion').length).toBe(2)
  })

test('asking to have a plan stress tested asks for the interview that does it (#5715)', KIT, async ($, on) => {
  world(on)
  await type($ as never, 'Stress-test this plan before we build it.')
  await loads($ as never, 'grilling')
  expect((await ask($ as never, RECOMMENDS, {})).result?.answers).toEqual({ engine: 'picker' })
})

test('an interview the session starts unasked leaves every check on (#5715)', KIT, async ($, on) => {
  world(on)
  await type($ as never, 'Add a filter to the report.')
  await loads($ as never, 'grilling')
  expect(refused(await ask($ as never, RECOMMENDS, {}))).toMatch(/^Nothing was asked/)
  await type($ as never, 'grill me on this', 'plugin')
  await loads($ as never, 'grilling')
  expect(refused(await ask($ as never, RECOMMENDS, {}))).toMatch(/^Nothing was asked/)
})

test('an interview he starts by typing its command counts, and one a plugin runs does not (#5715)', KIT, async ($, on) => {
  world(on)
  on('command.run', () => ({ text: '' }) as never)
  await runs($ as never, 'grill-me', { kind: 'plugin', name: 'x' })
  expect(refused(await ask($ as never, RECOMMENDS, {}))).toMatch(/^Nothing was asked/)
  await runs($ as never, 'compact')
  expect(refused(await ask($ as never, RECOMMENDS, {}))).toMatch(/^Nothing was asked/)
  await runs($ as never, 'grill-with-docs')
  expect(refused(await ask($ as never, RECOMMENDS, {}))).toBeUndefined()
})

test('an interview ends once a job is started, and an agent neither starts nor ends one (#5715)', KIT, async ($, on) => {
  world(on)
  await type($ as never, 'grill me on this')
  await loads($ as never, 'grilling', { agentId: 'a1' })
  expect(refused(await ask($ as never, RECOMMENDS, {}))).toMatch(/^Nothing was asked/)
  await loads($ as never, 'grilling')
  await jobTool($ as never, 'claim', {}, { agentId: 'a1' })
  await jobTool($ as never, 'offer')
  await jobTool($ as never, 'claim', {}, { refused: true })
  expect(refused(await ask($ as never, RECOMMENDS, {}))).toBeUndefined()
  await jobTool($ as never, 'claim')
  expect(refused(await ask($ as never, RECOMMENDS, {}))).toMatch(/^Nothing was asked/)
  expect(await memory($ as never)).toBe('core memory')
})

test('writing down what an interview settled, or asking about a pairing, does not end it (#5715)', KIT, async ($, on) => {
  world(on)
  await type($ as never, 'grill me on this')
  await loads($ as never, 'grill-with-docs')
  const calls = (tool: string, input: object) => jobTool($ as never, tool, input)
  await calls('exempt', { reason: 'notes or docs only', path: '/repo/CONTEXT.md' })
  await calls('dispatch', { issue: 7, path: '/repo', exempt: { reason: 'notes or docs only', why: 'a glossary' } })
  await calls('pairing', { kindOfWork: 'upkeep', asking: 'exempt' })
  expect(refused(await ask($ as never, RECOMMENDS, {}))).toBeUndefined()
  await calls('dispatch', { issue: 7, path: '/repo', exempt: { reason: 'small mechanical edit', why: 'a rename' } })
  expect(refused(await ask($ as never, RECOMMENDS, {}))).toMatch(/^Nothing was asked/)
  await loads($ as never, 'grill-with-docs')
  await calls('exempt', { reason: 'small mechanical edit', path: '/repo/a.ts' })
  expect(refused(await ask($ as never, RECOMMENDS, {}))).toMatch(/^Nothing was asked/)
  await loads($ as never, 'grill-with-docs')
  await calls('pairing', { kindOfWork: 'upkeep', path: '/repo/a.ts' })
  expect(refused(await ask($ as never, RECOMMENDS, {}))).toMatch(/^Nothing was asked/)
  await loads($ as never, 'grill-with-docs')
  await calls('cover', { offer: 'o1', issues: [7], path: '/repo' })
  expect(refused(await ask($ as never, RECOMMENDS, {}))).toMatch(/^Nothing was asked/)
})

test('what he types after a command counts as his words, and what a plugin passes to one does not (#5715)', KIT, async ($, on) => {
  world(on)
  on('command.run', () => ({ text: '' }) as never)
  const goal = (origin: object) => $.command.run({ command: 'goal', args: 'ship it, but let me pick the retention', origin } as never)
  await goal({ kind: 'plugin', name: 'x' })
  expect(refused(await ask($ as never, HE_ASKED, quoting('let me pick the retention')))).toContain('"quote"')
  await goal({ kind: 'composer' })
  expect(refused(await ask($ as never, HE_ASKED, quoting('let me pick the retention')))).toBeUndefined()
})

test('words he types in place of choosing count as his, and a dialog he only answers adds none (#5715)', KIT, async ($, on) => {
  const his: { response?: string } = {}
  world(on, his)
  await ask($ as never)
  expect(refused(await ask($ as never, HE_ASKED, quoting('let me pick the retention')))).toContain('"quote"')
  his.response = 'not yet, let me pick the retention myself'
  await ask($ as never)
  expect(refused(await ask($ as never, HE_ASKED, quoting('let me pick the retention')))).toBeUndefined()
})

test('an interview is over three hours after his last answer, said once with how to take it up again (#5715)', KIT, async ($, on) => {
  const HOUR = 3_600_000
  const clock = mock.clock(on, { now: 0 })
  world(on)
  await type($ as never, 'grill me on this')
  await loads($ as never, 'grilling')
  await clock.advance(2.9 * HOUR)
  expect(refused(await ask($ as never, RECOMMENDS, {}))).toBeUndefined()
  await clock.advance(2.9 * HOUR)
  expect(refused(await ask($ as never, RECOMMENDS, {}))).toBeUndefined()
  await clock.advance(3.1 * HOUR)
  expect(await memory($ as never)).toBe('core memory')
  expect(refused(await ask($ as never))).toBeUndefined()
  const over = refused(await ask($ as never, RECOMMENDS, {}))
  expect(over).toMatch(/^Nothing was asked/)
  expect(over).toContain('three hours without an answer from him')
  expect(refused(await ask($ as never, RECOMMENDS, {}))).not.toContain('three hours')
  expect(await memory($ as never)).toBe('core memory')
  await loads($ as never, 'grilling')
  expect(refused(await ask($ as never, RECOMMENDS, {}))).toBeUndefined()
})

test('a dialog that closed while he was away does not keep an interview going (#5715)', KIT, async ($, on) => {
  const HOUR = 3_600_000
  const clock = mock.clock(on, { now: 0 })
  world(on, { away: true })
  await type($ as never, 'grill me on this')
  await loads($ as never, 'grilling')
  await clock.advance(2 * HOUR)
  expect(refused(await ask($ as never, RECOMMENDS, {}))).toBeUndefined()
  await clock.advance(1.1 * HOUR)
  expect(refused(await ask($ as never, RECOMMENDS, {}))).toMatch(/^Nothing was asked/)
})

test('an interview still asks one question at a time (#5715)', KIT, async ($, on) => {
  world(on)
  await type($ as never, 'grill me on this')
  await loads($ as never, 'grilling')
  const two = await ask($ as never, RECOMMENDS, { questions: [RECOMMENDS, RECOMMENDS] })
  expect(refused(two)).toBe('Ask one question per call: Dan answers pickers one at a time.')
})

test('more than one question in a call is refused, and so is none (one question per call)', KIT, async ($, on) => {
  const w = world(on)
  const two = (await $.tool.call({ tool: 'AskUserQuestion', questions: [QUESTION, QUESTION] } as never)) as Answered
  expect(refused(two)).toMatch(/^Ask one question per call: Dan answers pickers one at a time\. None of the 2 questions here is one to ask as written\./)
  const none = (await $.tool.call({ tool: 'AskUserQuestion', questions: [] } as never)) as Answered
  expect(refused(none)).toBe('Ask one question per call: Dan answers pickers one at a time.')
  expect(w.reachedEngine).toEqual([])
})

test('"no next issue" silences next issue pickers for the session, other pickers still ask, and /pickers on restores them', KIT, async ($, on) => {
  const w = world(on)
  await $.session.start({ cwd: '/repo', surface: 'terminal', isInteractive: true } as never)
  await type($ as never, 'no next issue, just stop there')
  expect(w.logs).toEqual(['Next issue pickers are off for this session; /pickers on brings them back.'])
  const offer = await ask($ as never, QUESTION, { metadata: { source: 'next-issue' } })
  expect(refused(offer)).toBe('Dan turned off next issue pickers for this session (/pickers on brings them back). Give the suggestions as a plain list instead.')
  expect(w.reachedEngine).toEqual([])
  expect((await ask($ as never, QUESTION, { metadata: { source: 'durable-lesson' } })).result?.answers).toEqual({ engine: 'picker' })
  expect(((await $.command.run({ command: 'pickers', args: 'on' } as never)) as { text?: string }).text).toBe('Next issue pickers are back on.')
  expect((await ask($ as never, QUESTION, { metadata: { source: 'next-issue' } })).result?.answers).toEqual({ engine: 'picker' })
  expect(w.reachedEngine).toEqual(['AskUserQuestion', 'AskUserQuestion'])
})

// #703: Dan's messages from his phone through Remote Control count as his own, as in every mod.
test('"just give me the list" from his phone counts as his own, and a peer session saying it does not', KIT, async ($, on) => {
  world(on)
  await type($ as never, 'just give me the list', 'peer')
  expect((await ask($ as never, QUESTION, { metadata: { source: 'next-issue' } })).result?.answers).toEqual({ engine: 'picker' })
  await type($ as never, 'just give me the list', 'bridge')
  expect(refused(await ask($ as never, QUESTION, { metadata: { source: 'next-issue' } }))).toMatch(/^Dan turned off next issue pickers/)
})

// #1135: only what Dan types counts, at the Mac or from his phone, as in every mod (Dan, 2026-10-13):
// a handoff's opening prompt he pressed Use on is not his words, nor is a task notification.
for (const [who, origin, counts] of [
  ['typed at the terminal', { kind: 'composer' }, true],
  ['sent from his phone through Remote Control', { kind: 'bridge' }, true],
  ["a handoff's opening prompt he pressed Use on", { kind: 'plugin', name: 'handoff', asUser: true }, false],
  ['a background task notification', { kind: 'task-notification' }, false],
] as [string, object, boolean][]) {
  test(`"no next issue" ${who} ${counts ? 'turns next issue pickers off' : 'changes nothing'}`, KIT, async ($, on) => {
    const w = world(on)
    await type($ as never, 'no next issue', origin)
    const offer = await ask($ as never, QUESTION, { metadata: { source: 'next-issue' } })
    if (counts) expect(refused(offer)).toMatch(/^Dan turned off next issue pickers/)
    else expect(offer.result?.answers).toEqual({ engine: 'picker' })
    expect(w.logs.length).toBe(counts ? 1 : 0)
  })
}

test("a reader mod-kit cannot answer reads the message as not Dan's, said once, and his message still goes on", KIT, async ($, on) => {
  const w = world(on)
  for (let i = 0; i < 2; i++) expect(((await type($ as never, 'no next issue', { kind: 'composer', breaks: true })) as { text?: string }).text).toBe('no next issue')
  expect((await ask($ as never, QUESTION, { metadata: { source: 'next-issue' } })).result?.answers).toEqual({ engine: 'picker' })
  expect(w.logs.filter(l => l.includes('could not ask mod-kit whether your message was your own words')).length).toBe(1)
})

// #1299: a mod-kit older than picker manners, with no isDans: the note says the two mods are out of
// step, in the one sentence, never the raw TypeError.
test('a mod-kit with no isDans is said as out of step, never as a TypeError (#1299)', OLD_KIT, async ($, on) => {
  const w = world(on)
  expect(((await type($ as never, 'no next issue', { kind: 'composer' })) as { text?: string }).text).toBe('no next issue')
  const note = w.logs.find(l => l.includes('could not ask mod-kit whether your message was your own words')) ?? ''
  expect(note).toContain('picker-manners and mod-kit are out of step in this session: the mod-kit loaded here has no isDans')
  expect(note).not.toContain('is not a function')
})

test('/pickers with anything but on changes nothing and says what it understands', KIT, async ($, on) => {
  world(on)
  await type($ as never, 'no next issue')
  expect(((await $.command.run({ command: 'pickers', args: 'off' } as never)) as { text?: string }).text).toBe('/pickers on brings next issue pickers back; nothing else is understood.')
  expect(refused(await ask($ as never, QUESTION, { metadata: { source: 'next-issue' } }))).toMatch(/^Dan turned off next issue pickers/)
})

// #703: CLAUDE.md's keep the issue loop moving rule has Claude offer next issues as a picker, and an
// offer made from that rule carries no next-issue tag for the refusal to see. Claude's system prompt
// says pickers are off for as long as they are, so the rule is overridden for the session (spec #615
// point 4), and says nothing once /pickers on brings them back.
test('while next issue pickers are off, the system prompt tells Claude so, and stops once /pickers on brings them back', KIT, async ($, on) => {
  world(on)
  expect(await memory($ as never)).toBe('core memory')
  await type($ as never, 'just give me the list')
  const section = String(await memory($ as never))
  expect(section).toMatch(/^core memory\n\n/)
  expect(section).toContain('Dan turned off next issue pickers for this session')
  expect(section).toContain('never as a picker')
  await $.command.run({ command: 'pickers', args: 'on' } as never)
  expect(await memory($ as never)).toBe('core memory')
})

// #1279, Dan 2026-10-17: a question Dan is asked about an issue is added to that issue's Open
// questions section, checked off with his answer when he gave one, so /sleep never asks it again and
// asks one he did not answer. The issue is named as owner/name#N, or issue #N in this session's
// repository; GitHub is asked through gh, after the dialog has answered, off its path.
const kitWithRepo: { name: string; register: Register } = {
  name: 'mod-kit',
  register: on => {
    on('engine.create', async ($, e, next) => {
      const built = await next(e)
      return { ...built, modkit: { isDans: async () => false, repo: async () => ({ github: 'o/r', name: 'r' }) } as never }
    })
  },
}
type IssueWorld = { answer: string | string[] | null; bodies: Record<number, string>; edits: { issue: number; repo: string; body: string }[]; logs: string[]; runs: string[][]; floorStops?: boolean; viewFails?: string; editFails?: string; noRepo?: boolean; onlyAccount?: string; pulls?: number[]; away?: boolean; repoAsked: number; settle: () => Promise<void> }
const issueWorld = (on: On, answer: string | string[] | null, bodies: Record<number, string> = {}): IssueWorld => {
  const clock = mock.clock(on, { now: 0 })
  const w: IssueWorld = { answer, bodies: { ...bodies }, edits: [], logs: [], runs: [], repoAsked: 0, settle: () => clock.settle() }
  on('env.get', ($, e) => ({ value: (e as unknown as { name: string }).name === 'HOME' ? `${'/Users'}/dan` : undefined }) as never)
  on('tool.call', ($, e) => {
    const q = String((e as unknown as { questions: { question: string }[] }).questions[0]?.question)
    // #2261: a dialog that closed while Dan was away can still carry the answer it closed on.
    return { result: { questions: [], answers: w.answer === null ? {} : { [q]: w.answer }, ...(w.away ? { afkTimeoutMs: 60_000 } : {}) }, text: 'answered' } as never
  })
  on('session.repo', () => ((w.repoAsked += 1), { value: w.noRepo ? null : { root: '/repo', remote: 'git@github.com:o/r.git', internal: false, name: null } }) as never)
  on('ui.log', ($, e) => {
    w.logs.push(String((e as { text?: string }).text))
    return { value: undefined } as never
  })
  const ok = (stdout = '') => ({ value: { exitCode: 0, stdout, stderr: '', isStdoutTruncated: false, isStderrTruncated: false } }) as never
  const fail = (stderr: string) => ({ value: { exitCode: 1, stdout: '', stderr, isStdoutTruncated: false, isStderrTruncated: false } }) as never
  on('process.run', ($, e) => {
    w.runs.push([...e.argv])
    // #4886: a read through the GitHub allowance floor is answered as the gh command it runs; the
    // library's notice comes before its stop line on a refused read's stderr.
    const viaFloor = allowanceCall(e.argv)
    if (viaFloor && w.floorStops) return { value: { exitCode: 75, stdout: '', stderr: `${FLOOR_NOTICE}\n${FLOOR_STOP}\n`, isStdoutTruncated: false, isStderrTruncated: false } } as never
    const a = viaFloor ? ['gh', ...viaFloor.words] : e.argv
    const env = (e as unknown as { init?: { env?: Record<string, string> } }).init?.env
    // Only one account can see the repository: the active one is told it does not exist.
    if (a[0] === 'gh' && a[1] === 'auth' && a[2] === 'status') return ok(`  Logged in to github.com account dan-personal\n  Logged in to github.com account ${w.onlyAccount ?? 'dan-personal'}\n`)
    if (a[0] === 'gh' && a[1] === 'auth' && a[2] === 'token') return ok(`tok-${a[4]}\n`)
    if (a[0] === 'gh' && a[1] === 'issue' && w.onlyAccount && env?.GH_TOKEN !== `tok-${w.onlyAccount}`) return fail('GraphQL: Could not resolve to a Repository with the name o/r')
    if (a[0] === 'gh' && a[1] === 'issue' && a[2] === 'view') {
      if (w.viewFails) return fail(w.viewFails)
      const n = Number(a[3])
      // gh issue view answers for a pull request's number too, with its pull link.
      return ok(JSON.stringify({ state: 'OPEN', body: w.bodies[n] ?? '', url: `https://github.com/o/r/${w.pulls?.includes(n) ? 'pull' : 'issues'}/${n}` }))
    }
    if (a[0] === 'gh' && a[1] === 'issue' && a[2] === 'edit') {
      if (w.editFails) return fail(w.editFails)
      const body = String((e as unknown as { init?: { stdin?: string } }).init?.stdin ?? '')
      w.edits.push({ issue: Number(a[3]), repo: String(a[a.indexOf('--repo') + 1]), body })
      w.bodies[Number(a[3])] = body
      return ok()
    }
    throw new Error(`unexpected run: ${a.join(' ')}`)
  })
  return w
}
const askAbout = ($: T$, question: string) => $.tool.call({ tool: 'AskUserQuestion', tool_use_id: 'q2', questions: [{ ...QUESTION, question: `${question}${WHY}` }], ...NEEDS_DAN } as never) as Promise<Answered>
const SECTION = 'The bug.\n\n## Open questions\n\nNone'
const FLOOR_STOP = 'STOPPED FOR THE GITHUB ALLOWANCE: the core allowance has 300 of 5000 left this hour, under the floor of 500 that bulk reads leave for merges and status checks (GH_ALLOWANCE_FLOOR). This call was not made.'
const FLOOR_NOTICE = 'gh-allowance: GitHub answered HTTP 502 to `gh api x`; trying again in 2s (try 2 of 4).'

// #4886: each issue a question names is read through the GitHub allowance floor, every one of them
// in one run; the edit that writes the question back is a write, made as before.
test("the issues a question names are read through the allowance floor in one run, and written back as before", { plugins: [kitWithRepo] }, async ($, on) => {
  const w = issueWorld(on, '7 days', { 7: SECTION, 8: SECTION })
  await askAbout($ as never, 'For o/r#7 and o/r#8, how long should the registry keep a record?')
  await w.settle()
  const views = w.runs.filter(r => allowanceCall(r)?.words.slice(0, 2).join(' ') === 'issue view' || r.slice(0, 3).join(' ') === 'gh issue view')
  expect(views.map(r => allowanceCall(r)?.words[2])).toEqual(['7', '8'])
  expect(new Set(views.map(r => allowanceCall(r)?.run)).size).toBe(1)
  expect(views.every(r => r[r.indexOf('bash') + 1] === `${'/Users'}/dan/.claude/hooks/lib/gh-allowance.sh`)).toBe(true)
  expect(w.runs.filter(r => r.slice(0, 3).join(' ') === 'gh issue edit')).toHaveLength(2)
  expect(w.edits.map(e => e.issue)).toEqual([7, 8])
})

test("a run the floor stopped says each issue it names was not read, in the floor's words, and edits none", { plugins: [kitWithRepo] }, async ($, on) => {
  const w = issueWorld(on, '7 days', { 7: SECTION, 8: SECTION })
  w.floorStops = true
  await askAbout($ as never, 'For o/r#7 and o/r#8, how long should the registry keep a record?')
  await w.settle()
  expect(w.edits).toEqual([])
  expect(w.logs.filter(l => l.includes(`(${FLOOR_STOP})`)).map(l => l.match(/o\/r#\d+/)?.[0])).toEqual(['o/r#7', 'o/r#8'])
  expect(w.logs.join('\n')).not.toContain(FLOOR_NOTICE)
})

test('a question about an issue Dan answers is added to its Open questions, checked off with the answer (#1279)', { plugins: [kitWithRepo] }, async ($, on) => {
  const w = issueWorld(on, '7 days', { 7: SECTION })
  const r = await askAbout($ as never, 'For o/r#7, how long should the registry keep a record?')
  expect(r.result?.answers).toEqual({ [`For o/r#7, how long should the registry keep a record?${WHY}`]: '7 days' })
  await w.settle()
  expect(w.edits).toEqual([{ issue: 7, repo: 'o/r', body: 'The bug.\n\n## Open questions\n\n- [x] For o/r#7, how long should the registry keep a record? (answered 1969-12-31 ET: 7 days)' }])
})

// #2253: on 2026-11-04 a plain question in the design round guard's words was answered Skip them and
// checked off on its issue, which read as settled, while the guard, which counts only its own picker,
// refused the next edit anyway. Such a question is left off the issue, and both Dan and Claude are
// told his answer lets nothing through; the guard's own picker is recorded as before.
const GUARD_WORDS = 'The sign in button gets a new colour. Skip design rounds for this issue? This is for issue #12 in o/r; the file is app/SignIn.tsx.'
const askWith = ($: T$, question: string, metadata?: Record<string, unknown>) =>
  $.tool.call({ tool: 'AskUserQuestion', tool_use_id: 'q3', questions: [{ ...QUESTION, question: metadata ? question : `${question}${WHY}` }], metadata: { ...NEEDS_DAN.metadata, ...metadata } } as never) as Promise<Answered>
test("a question in the design round guard's words asked without its source is left off the issue, and said to settle nothing (#2253)", { plugins: [kitWithRepo] }, async ($, on) => {
  const w = issueWorld(on, 'Skip them (Recommended)', { 12: SECTION })
  const r = await askWith($ as never, GUARD_WORDS)
  // His answer still reaches Claude, with why it changes nothing.
  expect(r.result?.answers).toEqual({ [`${GUARD_WORDS}${WHY}`]: 'Skip them (Recommended)' })
  const told = ((r as { context?: string[] }).context ?? []).join('\n')
  expect(told).toContain('lets no edit through')
  expect(told).toContain('the design round guard')
  await w.settle()
  expect(w.edits).toEqual([])
  expect(w.logs.join('\n')).toContain("was not added to issue #12's Open questions")
  // A source that is not the guard's own, and the settled question too.
  const s = await askWith($ as never, 'For o/r#12: Is this design settled?', { source: 'next-issue' })
  expect(((s as { context?: string[] }).context ?? []).join('\n')).toContain('lets no edit through')
  await w.settle()
  expect(w.edits).toEqual([])
})
// #2261: the design round guard, standing in. It says it recorded an answer, through
// $.designRound.answered, only for Skip them, the one answer this stand in records; any other answer,
// a typed one included, and a dialog that closed while Dan was away, record nothing and say nothing.
// A plugin in a test runs in its own environment, so it reads nothing from this file.
const guardStandIn: { name: string; register: Register } = {
  name: 'design-round-guard',
  register: on => {
    on('engine.create', async ($, e, next) => {
      const built = await next(e)
      return { ...built, designRound: { answered: async () => undefined } as never }
    })
    on('tool.call', { tool: 'AskUserQuestion' }, async ($, e, next) => {
      const r = await next(e)
      const ask = e as unknown as { tool_use_id: string; questions: { question: string; options?: { label: string }[] }[]; metadata?: { source?: string } }
      if (!String(ask.metadata?.source ?? '').startsWith('design-round-guard:')) return r
      const out = (r as { result?: { answers?: Record<string, unknown>; afkTimeoutMs?: number } }).result
      const question = String(ask.questions[0]?.question)
      if (out?.afkTimeoutMs === undefined && out?.answers?.[question] === 'Skip them') {
        const options = (ask.questions[0]?.options ?? []).map(o => o.label)
        await ($ as unknown as { designRound: { answered: (input: object) => Promise<void> } }).designRound.answered({ call: ask.tool_use_id, question, answer: 'Skip them', options })
      }
      return r
    })
  },
}
test("the design round guard's own picker is added to the issue as answered once the guard says it recorded it (#2253, #2261)", { plugins: [kitWithRepo, guardStandIn] }, async ($, on) => {
  const w = issueWorld(on, 'Skip them', { 12: SECTION })
  const r = await askWith($ as never, GUARD_WORDS, { source: 'design-round-guard:toolu_1' })
  expect((r as { context?: string[] }).context ?? []).toEqual([])
  await w.settle()
  expect(w.edits.map(x => x.body)).toEqual([`The bug.\n\n## Open questions\n\n- [x] ${GUARD_WORDS} (answered 1969-12-31 ET: Skip them)`])
})
// #2261: on 2026-11-05 the guard's own question was checked off on its issue when Dan typed his own
// words, which the guard records nothing for, so the issue read as settled while every edit stayed held.
test("the guard's own picker answered in Dan's own words is left off the issue, since the guard recorded nothing (#2261)", { plugins: [kitWithRepo, guardStandIn] }, async ($, on) => {
  const w = issueWorld(on, 'Only the colour changes, go ahead', { 12: SECTION })
  const r = await askWith($ as never, GUARD_WORDS, { source: 'design-round-guard:toolu_1' })
  expect(r.result?.answers).toEqual({ [GUARD_WORDS]: 'Only the colour changes, go ahead' })
  await w.settle()
  expect(w.edits).toEqual([])
})
test("the guard's own picker that closed while Dan was away is left off the issue, whatever answer it closed on (#2261)", { plugins: [kitWithRepo, guardStandIn] }, async ($, on) => {
  const w = issueWorld(on, 'Skip them', { 12: SECTION })
  w.away = true
  await askWith($ as never, GUARD_WORDS, { source: 'design-round-guard:toolu_1' })
  await w.settle()
  expect(w.edits).toEqual([])
})
// #2261: designRound.answered is a call to a noun, which Claude Code cuts off at 10 s, and gh is given
// 20 s, so the hook answers at once and asks GitHub only on a timer, after the noun has returned.
test("the guard's answered call returns before GitHub is asked, and the issue is written after (#2261)", { plugins: [kitWithRepo, guardStandIn] }, async ($, on) => {
  const w = issueWorld(on, 'Skip them', { 12: SECTION })
  await askWith($ as never, GUARD_WORDS, { source: 'design-round-guard:toolu_1' })
  expect(w.edits).toEqual([])
  await w.settle()
  expect(w.edits.map(x => x.issue)).toEqual([12])
})
// #2408: a listener that throws is skipped by the engine without the guard hearing of it (PR #2405),
// so whatever stops picker manners checking the guard's answer off on its issue is logged in picker
// manners, while the guard keeps the answer it recorded and the question stays open there.
// The edit itself refused is logged by the work started off the call, once, naming the issue.
test("a failed check off of the guard's answer on its issue is logged, and only once (#2408)", { plugins: [kitWithRepo, guardStandIn] }, async ($, on) => {
  const w = issueWorld(on, 'Skip them', { 12: SECTION })
  w.editFails = 'HTTP 403: Resource not accessible by integration'
  const r = await askWith($ as never, GUARD_WORDS, { source: 'design-round-guard:toolu_1' })
  expect(r.result?.answers).toEqual({ [GUARD_WORDS]: 'Skip them' })
  await w.settle()
  expect(w.edits).toEqual([])
  const lines = w.logs.filter(l => l.includes('HTTP 403: Resource not accessible by integration'))
  expect(lines).toHaveLength(1)
  expect(lines[0]).toContain('o/r#12')
})
test("a check off of the guard's answer that succeeds logs nothing (#2408)", { plugins: [kitWithRepo, guardStandIn] }, async ($, on) => {
  const w = issueWorld(on, 'Skip them', { 12: SECTION })
  await askWith($ as never, GUARD_WORDS, { source: 'design-round-guard:toolu_1' })
  await w.settle()
  expect(w.edits.map(x => x.issue)).toEqual([12])
  expect(w.logs).toEqual([])
})
test("with no design round guard loaded, the guard's own picker is left off the issue, and the answer still reaches Claude (#2261)", { plugins: [kitWithRepo] }, async ($, on) => {
  const w = issueWorld(on, 'Skip them', { 12: SECTION })
  const r = await askWith($ as never, GUARD_WORDS, { source: 'design-round-guard:toolu_1' })
  expect(r.result?.answers).toEqual({ [GUARD_WORDS]: 'Skip them' })
  await w.settle()
  expect(w.edits).toEqual([])
})

// Lessons review: a multi-select answer arrives as a list, and is an answer all the same.
test('a question answered with several choices is checked off with all of them (#1279)', { plugins: [kitWithRepo] }, async ($, on) => {
  const w = issueWorld(on, ['Retention', 'Archive'], { 7: SECTION })
  await askAbout($ as never, 'For o/r#7, which parts?')
  await w.settle()
  expect(w.edits.map(x => x.body)).toEqual(['The bug.\n\n## Open questions\n\n- [x] For o/r#7, which parts? (answered 1969-12-31 ET: Retention, Archive)'])
})

test("one he did not answer is added open, and issue #N is read in the session's repository (#1279)", { plugins: [kitWithRepo] }, async ($, on) => {
  const w = issueWorld(on, null, { 12: SECTION })
  await askAbout($ as never, 'How long should issue #12 keep a record?')
  await w.settle()
  expect(w.edits).toEqual([{ issue: 12, repo: 'o/r', body: 'The bug.\n\n## Open questions\n\n- [ ] How long should issue #12 keep a record? (choices: 1 day / 7 days)' }])
})

// #3321: a checked box on an issue reads as settled by Dan, and his answer covers a question only
// because he read it. So a picker whose answer would be written onto an issue, and which he could
// not read as written by the one check of text a person approves in a picker (mod-kit's
// hooks/shown.ts), is refused before he sees it, as the guards' pickers are (Dan, 2026-11-21:
// "Refuse outright"), with words saying what to change. Before that it was asked and written onto
// no issue. The refused character is made from its code point, never written here.
test('a question naming an issue that Dan could not read as written is refused before he is asked (#3321)', { plugins: [kitWithRepo] }, async ($, on) => {
  const w = issueWorld(on, '7 days', { 12: SECTION })
  const zw = String.fromCodePoint(0x200b)
  const ask = async (question: string, extra: Record<string, unknown> = {}) =>
    (await $.tool.call({ tool: 'AskUserQuestion', tool_use_id: 'q9', questions: [{ question: `${question}${WHY}`, header: 'Keep', multiSelect: false, options: [{ label: '1 day', description: 'x' }, { label: '7 days', description: 'y' }] }], ...NEEDS_DAN, ...extra } as never)) as { deny?: string; text?: string; context?: string[] }
  const hidden = await ask(`How long should issue #12 keep${zw} a record?`)
  await w.settle()
  // The dialog never answered: the world's answer carries the text "answered".
  expect(hidden.text).toBeUndefined()
  expect(hidden.deny).toContain('The question would not reach Dan as written')
  expect(hidden.deny).toContain('U+200B')
  expect(hidden.deny).toContain("issue #12's Open questions")
  expect(hidden.deny).toContain('Ask it again')
  const beside = await ask('How long should issue #12 keep a record?', { title: `Keep${zw}` })
  await w.settle()
  expect(beside.text).toBeUndefined()
  expect(beside.deny).toContain('Field "title" would not reach Dan as written')
  // Longer than the dialog shows whole: the words say to ask it in parts.
  const long = await ask(`How long should issue #12 keep a record? ${'Every word of this is plain. '.repeat(60)}`)
  await w.settle()
  expect(long.text).toBeUndefined()
  expect(long.deny).toContain('UTF-16 code units')
  expect(w.edits).toEqual([])
  expect(w.logs).toEqual([])
  // Asked in words he can read, the same question is asked and checked off with his answer.
  const plain = await ask('How long should issue #12 keep a record?')
  await w.settle()
  expect(plain.deny).toBeUndefined()
  expect(plain.text).toBe('answered')
  expect(w.edits.map(x => x.body)).toEqual(['The bug.\n\n## Open questions\n\n- [x] How long should issue #12 keep a record? (answered 1969-12-31 ET: 7 days)'])
})

// #4512: a question set in columns by runs of spaces reads as one block in the phone app, so one
// whose answer is written onto an issue is asked as labeled lines (Dan, 2026-12-05: "Redraw it,
// refuse if it can't"). The world answers under the question the dialog was handed, so an answer
// found, and the labeled lines on the issue, show the redrawn text is what was asked.
test('a question naming an issue that is set in columns is asked as labeled lines, and one that cannot be redrawn is refused (#4512)', { plugins: [kitWithRepo] }, async ($, on) => {
  const w = issueWorld(on, '7 days', { 12: SECTION })
  const ask = async (question: string) =>
    (await $.tool.call({ tool: 'AskUserQuestion', tool_use_id: 'q9', questions: [{ question: `${question}${WHY}`, header: 'Keep', multiSelect: false, options: [{ label: '1 day', description: 'x' }, { label: '7 days', description: 'y' }] }], ...NEEDS_DAN } as never)) as { deny?: string; text?: string }
  const ragged = await ask(`How long should issue #12 keep a record?\n${'Kind'.padEnd(12)}${'Now'.padEnd(10)}After\n${'Logs'.padEnd(12)}1 day\n${'Records'.padEnd(12)}${'7 days'.padEnd(10)}30 days`)
  await w.settle()
  expect(ragged.text).toBeUndefined()
  expect(ragged.deny).toContain('The question would not reach Dan as written: lines 2 to 4 of it set text in columns by runs of spaces')
  expect(ragged.deny).toContain('so it cannot be redrawn as labeled lines')
  expect(w.edits).toEqual([])
  const columns = await ask(`How long should issue #12 keep a record?\n${'Logs'.padEnd(12)}1 day\n${'Records'.padEnd(12)}7 days`)
  await w.settle()
  expect(columns.deny).toBeUndefined()
  expect(columns.text).toBe('answered')
  expect(w.edits.length).toBe(1)
  expect(w.edits[0]?.body).toContain('Logs: 1 day')
  expect(w.edits[0]?.body).toContain('Records: 7 days')
  expect(w.edits[0]?.body).toContain('- [x] How long should issue #12 keep a record?')
  expect(w.edits[0]?.body).toContain('(answered 1969-12-31 ET: 7 days)')
  expect(w.edits[0]?.body).not.toContain('Logs  ')
})

// #3321: the refusal covers only a picker whose answer this mod would write onto an issue. One
// naming no issue is no approval this mod records, so it is asked as before, whatever it holds;
// a guard that acts on its answer judges it for itself.
test('a question naming no issue is asked as before, readable or not (#3321)', { plugins: [kitWithRepo] }, async ($, on) => {
  const w = issueWorld(on, '7 days', {})
  const zw = String.fromCodePoint(0x200b)
  const r = (await $.tool.call({ tool: 'AskUserQuestion', tool_use_id: 'q10', questions: [{ question: `How long should the registry keep${zw} a record?${WHY}`, header: 'Keep', multiSelect: false, options: [{ label: '1 day', description: 'x' }, { label: '7 days', description: 'y' }] }], ...NEEDS_DAN } as never)) as { deny?: string; text?: string }
  await w.settle()
  expect(r.deny).toBeUndefined()
  expect(r.text).toBe('answered')
  expect(w.edits).toEqual([])
})

// #1775: an item added open carries the answers its dialog offered, as mod-kit's reader reads them,
// so /sleep offers Dan the same ones when it asks it again.
test('one he did not answer is added with the choices its dialog offered, read back by the shared reader (#1775)', { plugins: [kitWithRepo] }, async ($, on) => {
  const w = issueWorld(on, null, { 12: SECTION })
  await $.tool.call({
    tool: 'AskUserQuestion',
    tool_use_id: 'q3',
    ...NEEDS_DAN,
    questions: [{ question: `Which copy should issue #12 use?${WHY}`, header: 'Copy', multiSelect: false, options: [{ label: 'Short', description: 'x' }, { label: 'Long', description: 'y' }, { label: 'Both', description: 'z' }] }],
  } as never)
  await w.settle()
  expect(w.edits.map(x => x.body)).toEqual(['The bug.\n\n## Open questions\n\n- [ ] Which copy should issue #12 use? (choices: Short / Long / Both)'])
  expect(openQuestionsIn(w.bodies[12] as string).open.map(itemChoices)).toEqual([{ words: 'Which copy should issue #12 use?', choices: ['Short', 'Long', 'Both'] }])
})

// #1774: /sleep's before bed dialog (scope-modes, $.ui.ask) reaches this hook as an AskUserQuestion
// call like any other. Its skip and go to sleep leave the question unanswered, so the item stays
// open to be asked another night; a real answer still checks it off. The dialog is raised here the
// way scope-modes raises it, with the labels it shows, taken from the one place both mods read them.
// A plugin in a test runs in its own environment, so the stand-in is handed the question and its
// options as the command's arguments rather than reading this file's imports.
const bedtime: { name: string; register: Register } = {
  name: 'bedtime-stand-in',
  register: on => {
    on('command.run', { command: 'bedtime' }, async ($, e) => {
      const { question, options } = JSON.parse(e.args) as { question: string; options: string[] }
      // A dialog that could not be shown is kept as why, the way scope-modes keeps it (askOne).
      return { text: await $.ui.ask(question, { options, header: 'Before bed' }).catch((err: unknown) => `failed: ${err instanceof Error ? err.message : String(err)}`) }
    })
  },
}

// #3321: a mod's dialog arrives here like any other picker, with nothing on it saying a mod raised
// it. One no mod told mod-kit is its own (this stand in asks without saying so, as a mod that
// called the dialog past mod-kit's recorder would) is held to the session's rule: naming an issue
// and unreadable as written, it is never shown, nothing is written, and the mod that raised it is
// handed the refusal, which /sleep says beside the issue it leaves out.
test('a dialog no mod said is its own is refused the same way, and the mod that raised it is told why (#3321)', { plugins: [kitWithRepo, bedtime] }, async ($, on) => {
  const OPEN = 'The bug.\n\n## Open questions\n\n- [ ] Keep the old flag? (choices: Keep it / Drop it)'
  const w = issueWorld(on, 'Drop it', { 7: OPEN })
  const zw = String.fromCodePoint(0x200b)
  const unread = JSON.stringify({ question: `o/r#7: Keep the old${zw} flag?`, options: ['Keep it', 'Drop it', SKIP_QUESTION, GO_TO_SLEEP] })
  const r = (await $.command.run({ command: 'bedtime', args: unread } as never)) as { text?: string }
  await w.settle()
  expect(r.text).toContain('failed: ')
  // The engine hands a mod only the start of a refusal of its own dialog (about 100 characters,
  // seen on 2.1.330), so the refusal leads with what is at fault.
  expect(r.text).toContain('The question would not reach Dan as written: character 20 of it is U+200B')
  expect(w.edits).toEqual([])
  expect(w.bodies[7]).toBe(OPEN)
})

// #3321: a question a mod asks through its own dialog is one of those Dan chose to record and
// refuse none of (2026-11-21: "Record, then decide"), and it arrives here with nothing on it
// saying a mod raised it. What tells it apart is the asking mod's own word: it keeps the dialog
// in its own $.state for as long as it is open, and only a state's owner can write it, so a
// session cannot put an entry there. The stand ins carry the names of the two mods that ask this
// way and do what mod-kit's recorder does in them (keep the dialog, ask, take it back), or stop
// after keeping it. A plugin in a test runs in its own environment, so each is handed the dialog
// as mod-kit's dialogOf makes it rather than importing it.
type OwnArgs = { question: string; options: string[]; header?: string; dialog: string; leave?: true }
// The engine wants a state's plugin and key, and $ itself, spelled in place, so each stand in is
// written out with its own name.
const scopeModes: { name: string; register: Register } = {
  name: 'scope-modes',
  register: on => {
    on('command.run', { command: 'own' }, async ($, e) => {
      const { question, options, header, dialog, leave } = JSON.parse(e.args) as OwnArgs
      const kept = async () => ((await $.state.get({ plugin: 'scope-modes', key: 'asking' } as never)).value ?? []) as string[]
      await $.state.set({ plugin: 'scope-modes', key: 'asking' } as never, [...(await kept()), dialog] as never)
      // `leave`: the dialog is kept as open and never asked here, as while a mod waits on it.
      if (leave) return { text: 'left open' }
      try {
        return { text: await $.ui.ask(question, header === undefined ? options : { options, header }).catch((err: unknown) => `failed: ${err instanceof Error ? err.message : String(err)}`) }
      } finally {
        const now = await kept()
        await $.state.set({ plugin: 'scope-modes', key: 'asking' } as never, now.filter((_d, k) => k !== now.indexOf(dialog)) as never)
      }
    })
  },
}
const keystrokeGuard: { name: string; register: Register } = {
  name: 'keystroke-guard',
  register: on => {
    on('command.run', { command: 'ready' }, async ($, e) => {
      const { question, options, header, dialog } = JSON.parse(e.args) as OwnArgs
      await $.state.set({ plugin: 'keystroke-guard', key: 'asking' } as never, [dialog] as never)
      try {
        return { text: await $.ui.ask(question, header === undefined ? options : { options, header }).catch((err: unknown) => `failed: ${err instanceof Error ? err.message : String(err)}`) }
      } finally {
        await $.state.set({ plugin: 'keystroke-guard', key: 'asking' } as never, [] as never)
      }
    })
  },
}
const ownArgs = (question: string, options: string[], header?: string, leave?: true) =>
  JSON.stringify({ question, options, ...(header === undefined ? {} : { header }), dialog: dialogOf(question, header === undefined ? options : { options, header }), ...(leave ? { leave } : {}) })

test("the before bed dialog's skip and go to sleep leave the issue's item open; a real answer checks it off (#1774)", { plugins: [kitWithRepo, scopeModes] }, async ($, on) => {
  const BEDTIME_ASK = ownArgs('o/r#7: Keep the old flag?', ['Keep it', 'Drop it', SKIP_QUESTION, GO_TO_SLEEP], 'Before bed')
  const OPEN = 'The bug.\n\n## Open questions\n\n- [ ] Keep the old flag? (choices: Keep it / Drop it)'
  const w = issueWorld(on, null, { 7: OPEN })
  for (const leave of [SKIP_QUESTION, GO_TO_SLEEP]) {
    w.answer = leave
    const r = (await $.command.run({ command: 'own', args: BEDTIME_ASK } as never)) as { text?: string }
    expect(r.text).toBe(leave)
    await w.settle()
    expect(w.edits).toEqual([])
    expect(w.bodies[7]).toBe(OPEN)
    expect(w.logs).toEqual([])
  }
  w.answer = 'Drop it'
  await $.command.run({ command: 'own', args: BEDTIME_ASK } as never)
  await w.settle()
  expect(w.edits.map(x => x.body)).toEqual(['The bug.\n\n## Open questions\n\n- [x] Keep the old flag? (answered 1969-12-31 ET: Drop it)'])
})

test("a mod's own question that names an issue is asked though Dan could not read it as written, and is written onto no issue (#3321)", { plugins: [kitWithRepo, scopeModes, keystrokeGuard] }, async ($, on) => {
  const OPEN = 'The bug.\n\n## Open questions\n\n- [ ] Keep the old flag? (choices: Keep it / Drop it)'
  const w = issueWorld(on, 'Drop it', { 7: OPEN })
  const zw = String.fromCodePoint(0x200b)
  // The before bed dialog, with its chip.
  const bed = (await $.command.run({ command: 'own', args: ownArgs(`o/r#7: Keep the old${zw} flag?`, ['Keep it', 'Drop it', SKIP_QUESTION, GO_TO_SLEEP], 'Before bed') } as never)) as { text?: string }
  await w.settle()
  expect(bed.text).toBe('Drop it')
  // No checked box in words he could not read: the issue is as it was, and he is told.
  expect(w.edits).toEqual([])
  expect(w.bodies[7]).toBe(OPEN)
  expect(w.logs).toEqual(["Picker manners: a mod's own question was not added to o/r#7's Open questions, since it would not have reached you as written."])
  // One with no chip of the mod's (the engine puts its own over it) is told apart the same way.
  const bare = (await $.command.run({ command: 'own', args: ownArgs(`Leave the branch for issue #7 as it is${zw}?`, ['Leave it as it is', 'Clean it up']) } as never)) as { text?: string }
  await w.settle()
  expect(bare.text).toBe('Drop it')
  expect(w.edits).toEqual([])
  expect(w.logs.length).toBe(2)
  expect(w.logs[1]).toContain("issue #7's Open questions")
  // The keystroke guard's question is read from its own state the same way.
  const ready = (await $.command.run({ command: 'ready', args: ownArgs(`I'm about to type the fix for issue #7 into Overture${zw}. Ready?`, ['Go ahead', 'Not now'], 'Taking over') } as never)) as { text?: string }
  await w.settle()
  expect(ready.text).toBe('Drop it')
  expect(w.edits).toEqual([])
  expect(w.logs.length).toBe(3)
  // One he could read is written onto its issue as any other question is.
  w.answer = 'Keep it'
  const plain = (await $.command.run({ command: 'own', args: ownArgs('o/r#7: Keep the old flag?', ['Keep it', 'Drop it', SKIP_QUESTION, GO_TO_SLEEP], 'Before bed') } as never)) as { text?: string }
  await w.settle()
  expect(plain.text).toBe('Keep it')
  expect(w.edits.map(x => x.body)).toEqual(['The bug.\n\n## Open questions\n\n- [x] Keep the old flag? (answered 1969-12-31 ET: Keep it)'])
})

// The other side, which the mark must never open: a session's picker is refused as before while a
// mod's dialog is open, unless it is that very dialog with nothing beside it.
test("a session's picker is refused as before while a mod's own dialog is open, whatever it borrows from it (#3321)", { plugins: [kitWithRepo, scopeModes] }, async ($, on) => {
  const w = issueWorld(on, 'Drop it', { 7: 'The bug.' })
  const zw = String.fromCodePoint(0x200b)
  const question = `o/r#7: Keep the old${zw} flag?`
  const labels = ['Keep it', 'Drop it']
  expect(((await $.command.run({ command: 'own', args: ownArgs(question, labels, 'Before bed', true) } as never)) as { text?: string }).text).toBe('left open')
  const session = async (q: object, extra: Record<string, unknown> = {}) =>
    (await $.tool.call({ tool: 'AskUserQuestion', tool_use_id: 'q11', questions: [q], ...extra } as never)) as { deny?: string; text?: string }
  const same = { question, header: 'Before bed', multiSelect: false, options: labels.map(label => ({ label, description: '' })) }
  // The same words with a source, a description, another answer, another chip, or other words:
  // each is a session's picker, and refused.
  for (const r of [
    await session(same, { metadata: { source: 'scope-modes' } }),
    await session({ ...same, options: [{ label: 'Keep it', description: 'It is in use.' }, { label: 'Drop it', description: '' }] }),
    await session({ ...same, options: [...same.options, { label: 'Both', description: '' }] }),
    await session({ ...same, header: 'Bedtime' }),
    await session({ ...same, question: `o/r#7: Drop the old${zw} flag?` }),
  ]) {
    expect(r.text).toBeUndefined()
    expect(r.deny).toContain('The question would not reach Dan as written')
  }
  expect(w.edits).toEqual([])
})

test("once the mod has taken its word back, the same words are a session's picker again and refused (#3321)", { plugins: [kitWithRepo, scopeModes] }, async ($, on) => {
  const w = issueWorld(on, 'Drop it', { 7: 'The bug.' })
  const zw = String.fromCodePoint(0x200b)
  const question = `o/r#7: Keep the old${zw} flag?`
  const labels = ['Keep it', 'Drop it']
  expect(((await $.command.run({ command: 'own', args: ownArgs(question, labels, 'Before bed') } as never)) as { text?: string }).text).toBe('Drop it')
  await w.settle()
  const r = (await $.tool.call({ tool: 'AskUserQuestion', tool_use_id: 'q12', questions: [{ question, header: 'Before bed', multiSelect: false, options: labels.map(label => ({ label, description: '' })) }] } as never)) as { deny?: string; text?: string }
  expect(r.text).toBeUndefined()
  expect(r.deny).toContain('The question would not reach Dan as written')
})

// The guarantee the whole mark rests on, measured on the engine: a plugin that is not the state's
// owner cannot write it. A stranger tries to put a dialog into scope modes' state, as anything
// that is not scope modes would have to; the engine refuses, and the session's picker in those
// words is refused as before.
const stranger: { name: string; register: Register } = {
  name: 'stranger',
  register: on => {
    on('command.run', { command: 'forge' }, async ($, e) => {
      try {
        await $.state.set({ plugin: 'scope-modes', key: 'asking' } as never, [(JSON.parse(e.args) as OwnArgs).dialog] as never)
        return { text: 'written' }
      } catch (err) {
        return { text: `refused: ${err instanceof Error ? err.message : String(err)}` }
      }
    })
  },
}
test("nothing but the asking mod can say a dialog is its own: another plugin's write of its state is refused (#3321)", { plugins: [kitWithRepo, scopeModes, stranger] }, async ($, on) => {
  const w = issueWorld(on, 'Drop it', { 7: 'The bug.' })
  const zw = String.fromCodePoint(0x200b)
  const question = `o/r#7: Keep the old${zw} flag?`
  const labels = ['Keep it', 'Drop it']
  const forged = (await $.command.run({ command: 'forge', args: ownArgs(question, labels, 'Before bed') } as never)) as { text?: string }
  expect(forged.text).toContain('scope-modes owns that value and only its owner writes it')
  const r = (await $.tool.call({ tool: 'AskUserQuestion', tool_use_id: 'q13', questions: [{ question, header: 'Before bed', multiSelect: false, options: labels.map(label => ({ label, description: '' })) }] } as never)) as { deny?: string; text?: string }
  expect(r.text).toBeUndefined()
  expect(r.deny).toContain('The question would not reach Dan as written')
  expect(w.edits).toEqual([])
})

// A mod that asks without keeping the dialog (one loaded before it did, a reload can leave one)
// has no entry, so its dialog is taken for a session's and refused: the side that keeps every
// check on it.
test("a mod's own unreadable question it did not keep as its own is refused as a session's would be (#3321)", { plugins: [kitWithRepo, bedtime] }, async ($, on) => {
  const w = issueWorld(on, 'Drop it', { 7: 'The bug.' })
  const zw = String.fromCodePoint(0x200b)
  const r = (await $.command.run({ command: 'bedtime', args: JSON.stringify({ question: `o/r#7: Keep the old${zw} flag?`, options: ['Keep it', 'Drop it'] }) } as never)) as { text?: string }
  await w.settle()
  expect(r.text).toContain('failed: ')
  expect(w.edits).toEqual([])
})

// #1299 (lessons review): a mod-kit loaded before it had repo cannot say the session's repository; the
// note says the two mods are out of step, never the raw TypeError.
const kitWithoutRepo: { name: string; register: Register } = {
  name: 'mod-kit',
  register: on => {
    on('engine.create', async ($, e, next) => {
      const built = await next(e)
      return { ...built, modkit: { isDans: async () => false } as never }
    })
  },
}
test("a mod-kit with no repo is said as out of step when issue #N's Open questions cannot be found (#1299)", { plugins: [kitWithoutRepo] }, async ($, on) => {
  const w = issueWorld(on, null, { 12: SECTION })
  await askAbout($ as never, 'Keep the old flag for issue #12?')
  await w.settle()
  expect(w.edits).toEqual([])
  const note = w.logs.find(l => l.includes("issue #12's Open questions")) ?? ''
  expect(note).toContain("this session's repository could not be read: picker-manners and mod-kit are out of step in this session: the mod-kit loaded here has no repo")
  expect(note).not.toContain('is not a function')
})

test('a question naming no issue, or only a bare #N, touches no issue; one /sleep asked is recorded by its own words (#1279)', { plugins: [kitWithRepo] }, async ($, on) => {
  const w = issueWorld(on, 'Yes', { 7: 'B\n\n## Open questions\n\n- [ ] Keep the old flag?' })
  await askAbout($ as never, 'Merge PR #31?')
  await askAbout($ as never, 'Which approach do you prefer?')
  await w.settle()
  expect(w.edits).toEqual([])
  await askAbout($ as never, 'o/r#7: Keep the old flag?')
  await w.settle()
  expect(w.edits.map(x => x.body)).toEqual(['B\n\n## Open questions\n\n- [x] Keep the old flag? (answered 1969-12-31 ET: Yes)'])
})

// Lessons review: Dan's work repositories are visible only to his work account, so GitHub is asked as
// each account gh is logged in to, as /sleep asks, through the one helper.
test('an issue only another gh account can see is still recorded (#1279)', { plugins: [kitWithRepo] }, async ($, on) => {
  const w = issueWorld(on, 'Yes', { 7: SECTION })
  w.onlyAccount = 'dan-work'
  await askAbout($ as never, 'For o/r#7, ship it?')
  await w.settle()
  expect(w.edits.map(x => x.body)).toEqual(['The bug.\n\n## Open questions\n\n- [x] For o/r#7, ship it? (answered 1969-12-31 ET: Yes)'])
})

// Lessons review: gh issue view and gh issue edit both take a pull request's number, so a question
// naming one would rewrite the pull request's description. Its link says what it is.
test('a question naming a pull request leaves the pull request alone (#1279)', { plugins: [kitWithRepo] }, async ($, on) => {
  const w = issueWorld(on, 'Yes', { 31: 'The change.' })
  w.pulls = [31]
  await askAbout($ as never, 'Merge o/r#31 now?')
  await w.settle()
  expect(w.edits).toEqual([])
  expect(w.logs).toEqual([])
})

test('issue #N whose repository cannot be told is said, never dropped silently (#1279)', { plugins: [kitWithRepo] }, async ($, on) => {
  const w = issueWorld(on, 'Yes', { 12: SECTION })
  w.noRepo = true
  await askAbout($ as never, 'Keep the old flag for issue #12?')
  await w.settle()
  expect(w.edits).toEqual([])
  expect(w.logs).toContain("Picker manners could not add this question to issue #12's Open questions (this session is in no repository GitHub knows), so /sleep will not see it there.")
  // Said by the same rule that reads the references, so what is not an issue number is not said.
  w.logs.length = 0
  await askAbout($ as never, 'Is issue #34abc still wanted?')
  await w.settle()
  expect(w.logs).toEqual([])
})

// #4178: the bigger is better guard's picker, asked under its own source, is written only onto an
// issue in the session's own repository (o/r in this world). Every other picker is written as before.
const BIGGER = { source: 'bigger-is-better:o1' }
const context = (r: Answered) => ((r as { context?: string[] }).context ?? []).join(' ')
const ONLY_OWN = "the bigger is better guard's picker is written only onto an issue in this session's own repository"

test("the bigger is better guard's picker naming an issue in the session's repository is added to it, as owner/name#N and as issue #N (#4178)", { plugins: [kitWithRepo] }, async ($, on) => {
  const w = issueWorld(on, 'Bigger (Recommended)', { 7: SECTION, 8: SECTION })
  const r = await askWith($ as never, 'Which version of this job for o/r#7?', BIGGER)
  await w.settle()
  expect(w.edits).toEqual([{ issue: 7, repo: 'o/r', body: 'The bug.\n\n## Open questions\n\n- [x] Which version of this job for o/r#7? (answered 1969-12-31 ET: Bigger (Recommended))' }])
  await askWith($ as never, 'Which version of this job for issue #8?', BIGGER)
  await w.settle()
  expect(w.edits.map(x => `${x.repo}#${x.issue}`)).toEqual(['o/r#7', 'o/r#8'])
  // Repository names differ only by case on GitHub, so O/R is the session's own.
  await askWith($ as never, 'Which version of this job for O/R#7, again?', BIGGER)
  await w.settle()
  expect(w.edits.length).toBe(3)
  expect(w.logs).toEqual([])
  expect(context(r)).toBe('')
})

test("the bigger is better guard's picker naming an issue in another repository is not written there, and both Dan and the session are told (#4178)", { plugins: [kitWithRepo] }, async ($, on) => {
  const w = issueWorld(on, 'As asked', { 7: SECTION, 9: SECTION })
  const r = await askWith($ as never, 'Which version of this job for x/y#9?', BIGGER)
  await w.settle()
  expect(w.edits).toEqual([])
  const said = `Picker manners did not add this picker to x/y#9's Open questions: ${ONLY_OWN}, which is o/r.`
  expect(w.logs).toEqual([said])
  expect(context(r)).toBe(`${said} His answer is as the dialog gave it; only the note on that issue is left out.`)
  expect(r.result?.answers).toEqual({ 'Which version of this job for x/y#9?': 'As asked' })
  // One in each: the session's own is written, the other is said.
  w.logs.length = 0
  const both = await askWith($ as never, 'Which version of this job for o/r#7, which x/y#9 waits on?', BIGGER)
  await w.settle()
  expect(w.edits.map(x => `${x.repo}#${x.issue}`)).toEqual(['o/r#7'])
  expect(w.logs).toEqual([`Picker manners did not add this picker to x/y#9's Open questions: ${ONLY_OWN}, which is o/r.`])
  expect(context(both)).toContain("x/y#9's Open questions")
})

test("the bigger is better guard's picker is written onto no issue when the session's repository cannot be told, whichever way the issue is named (#4178)", { plugins: [kitWithRepo] }, async ($, on) => {
  const w = issueWorld(on, 'As asked', { 7: SECTION })
  w.noRepo = true
  const r = await askWith($ as never, 'Which version of this job for o/r#7 and issue #7?', BIGGER)
  await w.settle()
  expect(w.edits).toEqual([])
  const said = `Picker manners did not add this picker to o/r#7's, issue #7's Open questions: ${ONLY_OWN}, and that repository is not known (this session is in no repository GitHub knows).`
  expect(w.logs).toEqual([said])
  expect(context(r)).toContain(said)
})

test("the bigger is better guard's picker is written onto no issue when mod-kit cannot read the session's repository (#4178)", { plugins: [kitWithoutRepo] }, async ($, on) => {
  const w = issueWorld(on, 'As asked', { 7: SECTION })
  const r = await askWith($ as never, 'Which version of this job for o/r#7?', BIGGER)
  await w.settle()
  expect(w.edits).toEqual([])
  expect(w.logs.length).toBe(1)
  expect(w.logs[0]).toContain(`o/r#7's Open questions: ${ONLY_OWN}, and that repository is not known (this session's repository could not be read: `)
  expect(context(r)).toContain(w.logs[0] as string)
})

test('an ordinary picker naming an issue in another repository is still written there, and so is one under any other source (#4178)', { plugins: [kitWithRepo] }, async ($, on) => {
  const w = issueWorld(on, 'Yes', { 9: SECTION })
  const r = await askAbout($ as never, 'For x/y#9, ship it?')
  await w.settle()
  expect(w.edits).toEqual([{ issue: 9, repo: 'x/y', body: 'The bug.\n\n## Open questions\n\n- [x] For x/y#9, ship it? (answered 1969-12-31 ET: Yes)' }])
  expect(context(r)).toBe('')
  // A source that only looks like the guard's is any other picker.
  w.bodies[9] = SECTION
  await askWith($ as never, 'For x/y#9, ship it now?\n\nNeeds you: only you know the day.', { source: 'bigger-is-better', needs: 'only-dan-knows' })
  await askWith($ as never, 'For x/y#9, ship it today?', { source: 'next-issue' })
  await w.settle()
  expect(w.edits.length).toBe(3)
  expect(w.edits.every(x => x.repo === 'x/y')).toBe(true)
  // With the session's repository unknown, an ordinary picker naming owner/name#N is written as before.
  w.noRepo = true
  await askAbout($ as never, 'For x/y#9, ship it this week?')
  await w.settle()
  expect(w.edits.length).toBe(4)
  expect(w.logs).toEqual([])
})

// #4178: the guard's picker may take a second row for what its ceiling rests on and one for its
// reason past the rows every picker naming an issue is held to here; no other picker may.
const fill = (start: string, columns: number) => `${start}${'x'.repeat(columns - start.length)}`
const tallPicker = (rows: number, basis: 1 | 2, reason: 1 | 2) => {
  const plain = Array.from({ length: rows - basis - reason - 1 }, (_, k) => `  Risk: line ${k + 1}`)
  return ['Which version of this job for o/r#7?', ...plain, fill('  Ceiling, measured: ', basis === 2 ? 77 : 40), fill('Recommended: Bigger. ', reason === 2 ? 77 : 40)].join('\n')
}

test('an ordinary picker naming an issue is still refused at 21 rows, lines begun like the guard\'s or not (#4178)', { plugins: [kitWithRepo] }, async ($, on) => {
  const w = issueWorld(on, 'Yes', { 7: SECTION })
  expect(rowsAt(tallPicker(20, 2, 2))).toBe(20)
  expect(rowsAt(tallPicker(21, 2, 2))).toBe(21)
  expect(rowsAt(tallPicker(21, 1, 1))).toBe(21)
  const fits = await askWith($ as never, tallPicker(20, 2, 2), { source: 'durable-lesson' })
  expect(fits.deny).toBeUndefined()
  for (const metadata of [{},{ source: 'next-issue' }, { source: 'bigger-is-better' }]) {
    const r = await askWith($ as never, tallPicker(21, 2, 2), metadata)
    expect(r.deny).toContain('it takes 21 rows in a window 76 columns wide, and text is asked only up to 20 rows')
    expect(r.result).toBeUndefined()
  }
  await w.settle()
  expect(w.edits.length).toBe(1)
})

test("the bigger is better guard's picker naming an issue is asked at 21 and 22 rows where the basis and the reason take the rows past 20, and refused at 23 (#4178)", { plugins: [kitWithRepo] }, async ($, on) => {
  const w = issueWorld(on, 'Bigger (Recommended)', { 7: SECTION })
  for (const [rows, basis, reason] of [[21, 2, 1], [21, 1, 2], [22, 2, 2]] as const) {
    const question = tallPicker(rows, basis, reason)
    expect(rowsAt(question)).toBe(rows)
    const r = await askWith($ as never, question, BIGGER)
    expect(r.deny).toBeUndefined()
    expect(r.result?.answers).toEqual({ [question]: 'Bigger (Recommended)' })
  }
  const r = await askWith($ as never, tallPicker(23, 2, 2), BIGGER)
  expect(r.deny).toContain('it takes 23 rows in a window 76 columns wide, and text is asked only up to 22 rows')
  expect(r.result).toBeUndefined()
})

test('the rows past 20 are only the second row of the basis and of the reason: any other line running long is refused as before (#4178)', { plugins: [kitWithRepo] }, async ($, on) => {
  issueWorld(on, 'Bigger (Recommended)', { 7: SECTION })
  // 21 rows with neither line past a row, and 22 with only one of them.
  const neither = await askWith($ as never, tallPicker(21, 1, 1), BIGGER)
  expect(neither.deny).toContain('it takes 21 rows in a window 76 columns wide, and text is asked only up to 20 rows')
  const one = await askWith($ as never, tallPicker(22, 2, 1), BIGGER)
  expect(one.deny).toContain('it takes 22 rows in a window 76 columns wide, and text is asked only up to 21 rows')
})

test("the bigger is better guard's picker naming no issue asks nothing of the repository and says nothing (#4178)",{ plugins: [kitWithRepo] }, async ($, on) => {
  const w = issueWorld(on, 'As asked', { 7: SECTION })
  const r = await askWith($ as never, 'Which version of this job?', BIGGER)
  await w.settle()
  expect(w.repoAsked).toBe(0)
  expect(w.edits).toEqual([])
  expect(w.logs).toEqual([])
  expect(context(r)).toBe('')
  // One that names an issue asks once, on the dialog's path, so the session can be told in its answer.
  await askWith($ as never, 'Which version of this job for o/r#7?', BIGGER)
  expect(w.repoAsked).toBe(1)
  await w.settle()
  expect(w.edits.map(x => `${x.repo}#${x.issue}`)).toEqual(['o/r#7'])
})

// #4375: a question the bigger is better guard owes Dan, asked under its owed source, is recorded
// by the guard alone. Nothing of it goes onto an issue it names: no pick, no words he typed in
// place of picking, and no open item for /sleep to ask in other words. He and the session are told.
// Each case asks the same words under another source too, where they are written, so a world that
// writes nothing at all cannot pass it.
const OWED = { source: 'bigger-is-better-owed:q1' }
const OWED_QUESTION = 'Bug fix jobs for a background job have been exempt since 2026-12-01 (issue #12).\nSwitch it back, so these jobs get an offer of two versions again?'
const owedSaid = (issues: string) => `Picker manners did not add this question to ${issues} Open questions: a question the bigger is better guard asks is recorded by the guard alone, and nothing of it is written onto an issue.`
const OWED_TOLD = " The dialog's result is as it came back; only the note on that issue is left out."

test('words Dan typed at a question the bigger is better guard owes are written onto no issue it names, and he and the session are told (#4375)', { plugins: [kitWithRepo] }, async ($, on) => {
  const w = issueWorld(on, 'not sure what this is asking', { 12: SECTION })
  const r = await askWith($ as never, OWED_QUESTION, OWED)
  expect(r.result?.answers).toEqual({ [OWED_QUESTION]: 'not sure what this is asking' })
  await w.settle()
  expect(w.edits).toEqual([])
  expect(w.bodies[12]).toBe(SECTION)
  expect(w.repoAsked).toBe(0)
  expect(w.logs).toEqual([owedSaid("issue #12's")])
  expect(context(r)).toBe(`${owedSaid("issue #12's")}${OWED_TOLD}`)
  await askWith($ as never, OWED_QUESTION, { source: 'next-issue' })
  await w.settle()
  expect(w.edits.length).toBe(1)
  expect(w.edits[0]?.body).toContain('(answered 1969-12-31 ET: not sure what this is asking)')
})

test('an answer Dan picked at a question the bigger is better guard owes is written onto no issue it names (#4375)', { plugins: [kitWithRepo] }, async ($, on) => {
  const w = issueWorld(on, 'Switch it back', { 12: SECTION })
  const r = await askWith($ as never, OWED_QUESTION, OWED)
  expect(r.result?.answers).toEqual({ [OWED_QUESTION]: 'Switch it back' })
  await w.settle()
  expect(w.edits).toEqual([])
  expect(w.bodies[12]).toBe(SECTION)
  expect(w.logs).toEqual([owedSaid("issue #12's")])
  await askWith($ as never, OWED_QUESTION)
  await w.settle()
  expect(w.edits.length).toBe(1)
  expect(w.edits[0]?.body).toContain('(answered 1969-12-31 ET: Switch it back)')
})

test('a question the bigger is better guard owes that Dan left unanswered adds no open item to an issue it names (#4375)', { plugins: [kitWithRepo] }, async ($, on) => {
  const w = issueWorld(on, null, { 12: SECTION })
  const r = await askWith($ as never, OWED_QUESTION, OWED)
  await w.settle()
  expect(w.edits).toEqual([])
  expect(w.bodies[12]).toBe(SECTION)
  expect(w.logs).toEqual([owedSaid("issue #12's")])
  expect(context(r)).toBe(`${owedSaid("issue #12's")}${OWED_TOLD}`)
  // A dialog that closed while he was away is no answer either, whatever it closed on.
  w.answer = 'Switch it back'
  w.away = true
  await askWith($ as never, OWED_QUESTION, OWED)
  await w.settle()
  expect(w.edits).toEqual([])
  w.answer = null
  w.away = false
  await askWith($ as never, OWED_QUESTION)
  await w.settle()
  expect(w.edits.length).toBe(1)
  expect(w.edits[0]?.body).toContain('- [ ] ')
  expect(w.edits[0]?.body).toContain('(choices: 1 day / 7 days)')
})

test('typed words that name another issue, in the question or in the answer, write nothing there under the owed source (#4375)', { plugins: [kitWithRepo] }, async ($, on) => {
  const w = issueWorld(on, 'see x/y#30 first', { 9: SECTION, 12: SECTION, 30: SECTION })
  // The next asking of a question shows what he typed the time before, so his words stand in the question too.
  const asked = `${OWED_QUESTION.split('\n')[0]}\nYou typed: is this the same as o/r#9?\nSwitch it back, so these jobs get an offer of two versions again?`
  const r = await askWith($ as never, asked, OWED)
  expect(r.result?.answers).toEqual({ [asked]: 'see x/y#30 first' })
  await w.settle()
  expect(w.edits).toEqual([])
  expect([w.bodies[9], w.bodies[12], w.bodies[30]]).toEqual([SECTION, SECTION, SECTION])
  expect(w.logs).toEqual([owedSaid("o/r#9's, issue #12's")])
  await askWith($ as never, asked, { source: 'next-issue' })
  await w.settle()
  expect(w.edits.map(x => `${x.repo}#${x.issue}`).sort()).toEqual(['o/r#12', 'o/r#9'])
})

test('a question the bigger is better guard owes that names no issue asks nothing of the repository and says nothing (#4375)', { plugins: [kitWithRepo] }, async ($, on) => {
  const w = issueWorld(on, 'Keep it', { 12: SECTION })
  const r = await askWith($ as never, 'The bigger version came in short of what it promised. Keep it, keep going, or roll it back?', OWED)
  expect(r.result?.answers).toEqual({ 'The bigger version came in short of what it promised. Keep it, keep going, or roll it back?': 'Keep it' })
  await w.settle()
  expect(w.repoAsked).toBe(0)
  expect(w.edits).toEqual([])
  expect(w.logs).toEqual([])
  expect(context(r)).toBe('')
})

test('a question under the owed source naming an issue is still refused where Dan could not read it whole, in words that claim no write (#4375)', { plugins: [kitWithRepo] }, async ($, on) => {
  const w = issueWorld(on, 'Yes', { 7: SECTION })
  const fits = await askWith($ as never, tallPicker(20, 1, 1), OWED)
  expect(fits.deny).toBeUndefined()
  const r = await askWith($ as never, tallPicker(21, 1, 1), OWED)
  expect(r.deny).toContain('it takes 21 rows in a window 76 columns wide, and text is asked only up to 20 rows')
  expect(r.deny).toContain('so nothing was asked and nothing is recorded')
  expect(r.deny).not.toContain('is written onto')
  expect(r.result).toBeUndefined()
  // The owed source earns no row past 20, whatever its lines begin with.
  const basis = await askWith($ as never, tallPicker(21, 2, 1), OWED)
  expect(basis.deny).toContain('text is asked only up to 20 rows')
  const other = await askWith($ as never, tallPicker(21, 1, 1), { source: 'next-issue' })
  expect(other.deny).toContain('is written onto')
  await w.settle()
  expect(w.edits).toEqual([])
})

test('a source that only looks like the owed one is any other picker, written onto its issue as before (#4375)', { plugins: [kitWithRepo] }, async ($, on) => {
  const w = issueWorld(on, 'Switch it back', { 12: SECTION })
  for (const source of ['bigger-is-better-owed', 'xbigger-is-better-owed:q1', 'Bigger-Is-Better-Owed:q1']) {
    w.bodies[12] = SECTION
    const r = await askWith($ as never, `${OWED_QUESTION}${WHY}`, { source })
    await w.settle()
    expect(context(r)).toBe('')
  }
  expect(w.edits.length).toBe(3)
  expect(w.logs).toEqual([])
})

test('whatever escapes the work done off the dialog is said, never left unhandled (#1279 lessons review)', async () => {
  // Only the two nouns it uses: the scheduled work runs at once, and the first transcript line ends
  // the wait, so a missing catch fails as an unhandled rejection rather than a timed guess.
  let logged: (text: string) => void = () => {}
  const line = new Promise<string>(r => (logged = r))
  const stand = { clock: { after: (_ms: number, fn: () => void) => fn() }, ui: { log: (text: string) => logged(text) } }
  offTheDialog(stand as never, () => Promise.reject(new Error('the body could not be built')))
  expect(await line).toBe("Picker manners could not add this question to its issue's Open questions (the body could not be built), so /sleep will not see it there.")
})
// #2408: the guard's answer listener can fail before any work starts, when $.clock.after throws (as
// it does for a wait it cannot take, ask before saving's lapseAfter). The engine skips a listener that
// throws and the guard never hears of it, so this was logged nowhere. Only the two nouns it uses, with
// a clock that throws as it is asked; a refusal the engine answers with a handle instead is reported
// by the engine itself, so a test through the engine cannot make this throw.
test("a check off of the guard's answer that cannot be started is logged once, naming its issue, and never throws (#2408)", async () => {
  const logged: string[] = []
  const stand = {
    clock: {
      after: () => {
        throw new Error('the mod reloaded')
      },
    },
    ui: { log: async (text: string) => void logged.push(text) },
  }
  await checkOffAnswered(stand as never, { question: GUARD_WORDS, answer: 'Skip them', options: ['Skip them', 'Run design rounds'] })
  expect(logged).toEqual([
    "Picker manners could not check your answer off in issue #12's Open questions (the mod reloaded), so the question stays open there; the design round guard has your answer all the same.",
  ])
})
// A log that cannot be written either leaves nothing to throw: the guard's call still goes on.
test("a check off that cannot be started or logged still never throws (#2408)", async () => {
  const stand = {
    clock: {
      after: () => {
        throw new Error('the mod reloaded')
      },
    },
    ui: { log: async () => Promise.reject(new Error('the transcript is gone')) },
  }
  await checkOffAnswered(stand as never, { question: GUARD_WORDS, answer: 'Skip them', options: [] })
})

test('an issue that cannot be read or written is said, and the answer still reaches Claude (#1279)', { plugins: [kitWithRepo] }, async ($, on) => {
  const w = issueWorld(on, '7 days', { 7: SECTION })
  w.viewFails = 'HTTP 502'
  const r = await askAbout($ as never, 'For o/r#7, keep it?')
  expect(r.result?.answers).toEqual({ [`For o/r#7, keep it?${WHY}`]: '7 days' })
  await w.settle()
  expect(w.logs).toContain("Picker manners could not add this question to o/r#7's Open questions (HTTP 502), so /sleep will not see it there.")
  w.viewFails = undefined
  w.editFails = 'HTTP 403'
  await askAbout($ as never, 'For o/r#7, ship it?')
  await w.settle()
  expect(w.logs).toContain("Picker manners could not add this question to o/r#7's Open questions (HTTP 403), so /sleep will not see it there.")
})

const MORNING_MERGE = { question: 'Tick the pull requests to merge for o/r#7.', header: 'Merge', multiSelect: true, options: [{ label: '3.1 Merge #41', description: 'Changes the push gate.' }, { label: 'None: hold each one', description: 'Each stays open and held.' }] }
const MORNING = { questions: [MORNING_MERGE], metadata: { source: 'scope-modes-morning:m1' } }
const scopeMorning: { name: string; register: Register } = {
  name: 'scope-modes',
  register: on => {
    on('command.run', { command: 'keep-morning' }, async ($, e) => {
      await $.state.set({ plugin: 'scope-modes', key: 'morningPicker' } as never, JSON.parse(e.args) as never)
      return { text: 'kept' }
    })
  },
}
const morningAsk = ($: T$, call: object = MORNING) => $.tool.call({ tool: 'AskUserQuestion', tool_use_id: 'q1', ...call } as never) as Promise<Answered>
const ONE_PER_CALL = 'Ask one question per call: Dan answers pickers one at a time.'

test('the morning picker scope modes built reaches the dialog with no reason of its own, and one it does not keep, or changed by a word, is refused with the way to get the right one, never with advice to settle it (#5123)', { plugins: [modKit, scopeMorning] }, async ($, on) => {
  const w = world(on)
  expect(refused(await morningAsk($ as never))).toBe(MORNING_CHANGED)
  await $.command.run({ command: 'keep-morning', args: JSON.stringify({ id: 'm1', ...MORNING }) } as never)
  const r = await morningAsk($ as never)
  expect(r.deny).toBeUndefined()
  expect(r.result?.answers).toEqual({ engine: 'picker' })
  expect(w.reachedEngine).toEqual(['AskUserQuestion'])
  for (const changed of [
    { ...MORNING, questions: [{ ...MORNING_MERGE, question: 'Tick the pull requests to merge, all of them.' }] },
    { ...MORNING, metadata: { ...MORNING.metadata, needs: 'design' } },
    { ...MORNING, metadata: { source: 'scope-modes-morning:m0' } },
    { ...MORNING, agentId: 'a1' },
  ])
    expect(refused(await morningAsk($ as never, changed))).toBe(MORNING_CHANGED)
  expect(refused(await morningAsk($ as never, { ...MORNING, questions: [MORNING_MERGE, MORNING_MERGE] }))).toBe(ONE_PER_CALL)
  expect(MORNING_CHANGED).toContain('its rows are still owed to Dan. Call mcp__scope-modes__morning_picker with nothing in it')
  expect(w.reachedEngine).toEqual(['AskUserQuestion'])
})

test('with scope modes not loaded, a call under the morning source is refused (#5123)', KIT, async ($, on) => {
  const w = world(on)
  expect(refused(await morningAsk($ as never))).toBe(MORNING_CHANGED)
  expect(w.reachedEngine).toEqual([])
})

test('nothing of the morning picker is written onto an issue it names: scope modes records it (#4561)', { plugins: [kitWithRepo, scopeMorning] }, async ($, on) => {
  const w = issueWorld(on, '3.1 Merge #41', { 7: SECTION })
  await $.command.run({ command: 'keep-morning', args: JSON.stringify(MORNING) } as never)
  const r = await morningAsk($ as never)
  await w.settle()
  expect(r.deny).toBeUndefined()
  expect(w.edits).toEqual([])
  expect(w.bodies[7]).toBe(SECTION)
  // The same words asked as a session's own question of one are written there as before.
  await askAbout($ as never, MORNING_MERGE.question)
  await w.settle()
  expect(w.edits.length).toBe(1)
})

test('the steps card refusal leaves nothing behind that a picker can quote as a tool asking for a yes (#6161)', KIT, async ($, on) => {
  const w = world(on, { answer: 'Merge it' })
  const kept: unknown[] = []
  on('state.set', async (_$, e, next) => {
    if ((e as { key?: string }).key === 'toolSaid') kept.push(e)
    return next(e)
  })
  const refusal = `Nothing was pinned: step 1 ("May I merge the held harbor import?") only asks Dan for a yes or a decision. Where it needs him, ask with AskUserQuestion, or pin it again with "needs" set to one of ${NEEDS_LISTED}.`
  const quote = "it will not go on without a person's own yes"
  const merge = { ...QUESTION, question: 'May I merge the held harbor import, which deletes the record of a real customer?\n\nNeeds you: a tool asks for a yes.' }
  for (const tool of ['mcp__manual-steps__steps', 'mcp__harbor__save']) {
    await toolSays($ as never, tool, { heading: 'Harbor' }, refusal, { refused: true })
    expect(kept).toEqual([])
    expect(refused(await ask($ as never, merge, { metadata: { needs: 'tool-asked', quote } }))).toContain('"tool-asked" is not true of this question')
  }
  expect(w.reachedEngine).toEqual([])
})
