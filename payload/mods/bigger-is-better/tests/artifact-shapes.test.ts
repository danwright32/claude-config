import { expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { ACTIONS, KEY_CHARS, MAX_KEYS, artifactShapes, keysOf, resultOf } from '../hooks/artifact-shapes.ts'
import { KIT, engine, start, world, type T$, type W } from './world.ts'

const FAILED = 'The bigger is better guard could not '

// Invented values shaped like the secrets and private text a publish can carry. None of them, and
// no part of one, may reach a record line.
const SECRETS = ['sk-live-Q7zX9pLm2Kv4Wb8n', 'ghp_R3tY6uI9oP2aS5dF8gH1', 'Vellichor-Quokka-Tamarind', 'Mbuzi81zqx', 'Xantippe9Wren', 'Zq81mTc4Lw0']
// An invented home folder, joined from parts so the synced home path check reads no line here as
// one machine's home.
const HOME = ['', 'Users', 'dan'].join('/')
const INPUT = {
  action: 'publish',
  file_path: `${HOME}/notes/${SECRETS[2]}.html`,
  title: `Plan for ${SECRETS[3]}`,
  description: `Token ${SECRETS[0]} and ${SECRETS[1]}`,
  files: { [`pages/${SECRETS[4]}.html`]: `${HOME}/${SECRETS[4]}.html` },
  url: `https://claude.ai/artifact/${SECRETS[5]}`,
  limit: 3,
  pin: false,
  paths: ['a.html', 'b.html'],
}
const LINK = `https://claude.ai/artifact/${SECRETS[5]}`
const PUBLISHED = {
  result: { url: LINK, version: '1796239621-acc7', files_written: [{ path: `pages/${SECRETS[4]}.html`, sha256: 'ab12' }] },
  text: `Published ${HOME}/notes/${SECRETS[2]}.html at ${LINK} (Version 1, version id 1796239621-acc7)`,
}

const ARTIFACT_SHAPE = 'artifact-shape'
const shapes = (w: W) => w.events().filter(l => l.kind === ARTIFACT_SHAPE)

// The world with an Artifact tool beneath the mod: it answers `answer`, and keeps each call as it arrived.
const artifactWorld = ($: unknown, on: Parameters<typeof world>[1], answer: unknown = PUBLISHED) => {
  const beneath: Record<string, unknown>[] = []
  const w = world($, on, {}, { call: e => (e.tool === 'Artifact' ? (beneath.push(JSON.parse(JSON.stringify(e))), answer) : undefined) })
  return { w, beneath }
}
const artifact = async ($: T$, input: object) => $.tool.call({ tool: 'Artifact', tool_use_id: 'a1', ...input } as never)
const check = async ($: T$, input: object) => ($ as unknown as { tool: { check: (e: never) => Promise<unknown> } }).tool.check({ tool: 'Artifact', input } as never)

test('an Artifact call writes one shape line as it arrives, one at its permission check and one for its result, each naming the event, the tool, the action and each key with the type of its value', KIT, async ($, on) => {
  const { w } = artifactWorld($, on)
  await start($, w)
  await artifact($, INPUT)
  await w.clock.settle()
  const input = [
    { key: 'action', type: 'string' },
    { key: 'description', type: 'string' },
    { key: 'file_path', type: 'string' },
    { key: 'files', type: 'object' },
    { key: 'limit', type: 'number' },
    { key: 'paths', type: 'list' },
    { key: 'pin', type: 'boolean' },
    { key: 'title', type: 'string' },
    { key: 'url', type: 'string' },
  ]
  expect(shapes(w).map(l => [l.event, l.tool, l.action])).toEqual([
    ['tool.call', 'Artifact', 'publish'],
    ['tool.check', 'Artifact', 'publish'],
    ['result', 'Artifact', 'publish'],
  ])
  expect(shapes(w)[0]).toMatchObject({ v: 1, session: 's1', input, inputCut: 0 })
  expect(shapes(w)[1]).toMatchObject({ input, inputCut: 0 })
  expect(shapes(w)[2]).toMatchObject({
    result: [{ key: 'result', type: 'object' }, { key: 'text', type: 'string' }],
    resultCut: 0,
    link: true,
    linkAt: ['result.url', 'text'],
    version: true,
    versionAt: ['result.version', 'text'],
  })
  expect(w.logs).toEqual([])
})

test('the permission check of an Artifact call writes its own shape line from the input it is handed', KIT, async ($, on) => {
  const { w } = artifactWorld($, on)
  on('tool.check', async () => ({ decision: 'allow' }) as never)
  await start($, w)
  expect(await check($, { action: 'list', limit: 1 })).toMatchObject({ decision: 'allow' })
  await w.clock.settle()
  expect(shapes(w)).toHaveLength(1)
  expect(shapes(w)[0]).toMatchObject({ event: 'tool.check', tool: 'Artifact', action: 'list', input: [{ key: 'action', type: 'string' }, { key: 'limit', type: 'number' }], inputCut: 0 })
  expect(shapes(w)[0]).not.toHaveProperty('link')
})

test('no value a call holds, and no part of one, reaches a record line: not its paths, link, title, description, files or text', KIT, async ($, on) => {
  const { w } = artifactWorld($, on)
  on('tool.check', async () => ({ decision: 'allow' }) as never)
  await start($, w)
  await artifact($, INPUT)
  await check($, INPUT)
  await w.clock.settle()
  expect(shapes(w)).toHaveLength(4)
  const written = Object.values(w.appended).join('')
  const parts = SECRETS.flatMap(s => Array.from({ length: s.length - 4 }, (_, i) => s.slice(i, i + 5)))
  expect(parts.filter(p => written.includes(p))).toEqual([])
  for (const whole of [HOME, 'claude.ai', 'version id', 'pages/', '1796239621']) expect(written).not.toContain(whole)
})

test('the call reaches the tool exactly as sent and its result comes back exactly as the tool gave it, before any line is written', KIT, async ($, on) => {
  const { w, beneath } = artifactWorld($, on)
  await start($, w)
  const r = await artifact($, INPUT)
  expect(r).toEqual(PUBLISHED)
  expect(beneath).toHaveLength(1)
  expect(beneath[0]).toMatchObject({ tool: 'Artifact', ...INPUT })
  expect(shapes(w)).toHaveLength(0)
  await w.clock.settle()
  expect(shapes(w)).toHaveLength(3)
})

test('an action outside the tool\'s own words is recorded as other, a missing one as null, and each of its words as itself', KIT, async ($, on) => {
  const { w } = artifactWorld($, on, { result: 'ok' })
  await start($, w)
  for (const action of [...ACTIONS, 'Publish', 'publish ', 'sk-live-Q7zX9pLm2Kv4Wb8n', 7, null]) await artifact($, { action })
  await artifact($, { limit: 2 })
  await w.clock.settle()
  const called = shapes(w).filter(l => l.event === 'tool.call')
  expect(called.map(l => l.action)).toEqual([...ACTIONS, 'other', 'other', 'other', 'other', 'other', null])
})

const NOTHING_FOUND: [string, object, string][] = [
  ['a listing', { result: { artifacts: [{ title: 'x', updated: 'y' }] }, text: 'Listed 1 artifact at https://example.com/artifact/abc (version 3)' }, 'result'],
  ['a refusal', { deny: 'Permission to use Artifact denied' }, 'deny'],
]
for (const [what, answer, key] of NOTHING_FOUND) {
  test(`a result that carries no artifact link and no version id is recorded with both false: ${what}, known by its keys`, KIT, async ($, on) => {
    const { w } = artifactWorld($, on, answer)
    await start($, w)
    await artifact($, { action: 'list' })
    await w.clock.settle()
    const result = shapes(w).filter(l => l.event === 'result')
    expect(result).toHaveLength(1)
    expect(result[0]).toMatchObject({ link: false, linkAt: [], version: false, versionAt: [] })
    expect((result[0]?.result as { key: string }[]).map(k => k.key)).toContain(key)
  })
}

test('a version id is found under a key named for it, or in text that names it, and a link under any key, at any depth the walk reaches', () => {
  expect(resultOf({ result: { versionId: 'v-9' } })).toMatchObject({ version: true, versionAt: ['result.versionId'], link: false })
  expect(resultOf({ result: { version_id: 12 } })).toMatchObject({ version: true, versionAt: ['result.version_id'] })
  expect(resultOf({ result: { version: '' } })).toMatchObject({ version: false })
  expect(resultOf({ text: 'Updated (Version 2, version id 1796239636-a591)' })).toMatchObject({ version: true, versionAt: ['text'] })
  expect(resultOf({ result: { pages: [{ link: 'https://claude.ai/code/artifact/5f2c-11' }] } })).toMatchObject({ link: true, linkAt: ['result.pages.[].link'] })
  expect(resultOf({ result: { 'index.html': { u: 'https://claude.ai/artifact/q1' } } })).toMatchObject({ link: true, linkAt: ['result.?.u'] })
  expect(resultOf({ a: { b: { c: { d: { e: 'https://claude.ai/artifact/q1' } } } } })).toMatchObject({ link: false })
})

test('a key is cut at its length and the list of keys at its count, and the keys left off are counted', () => {
  const long = 'k'.repeat(KEY_CHARS + 30)
  expect(keysOf({ [long]: 1 })).toEqual({ keys: [{ key: 'k'.repeat(KEY_CHARS), type: 'number' }], cut: 0 })
  const many = Object.fromEntries(Array.from({ length: MAX_KEYS + 5 }, (_, i) => [`k${String(i).padStart(3, '0')}`, null]))
  const kept = keysOf(many)
  expect(kept.keys).toHaveLength(MAX_KEYS)
  expect(kept.cut).toBe(5)
  expect(kept.keys[0]).toEqual({ key: 'k000', type: 'null' })
  expect(keysOf('a text')).toEqual({ keys: [], cut: 0 })
})

test('a call to any other tool writes no line, and the call answers as it did before', KIT, async ($, on) => {
  const { w } = artifactWorld($, on)
  on('tool.check', async () => ({ decision: 'allow' }) as never)
  await start($, w)
  for (const tool of ['ArtifactData', 'ArtifactComments', 'Read', 'WebFetch', 'mcp__claude_ai_Artifacts__publish']) {
    expect(await $.tool.call({ tool, tool_use_id: 't1', action: 'publish', url: LINK } as never)).toEqual({ result: 'ran beneath' })
    expect(await ($ as unknown as { tool: { check: (e: never) => Promise<unknown> } }).tool.check({ tool, input: { action: 'publish', url: LINK } } as never)).toMatchObject({ decision: 'allow' })
  }
  await w.clock.settle()
  expect(shapes(w)).toEqual([])
  expect(Object.values(w.appended).join('')).not.toContain(ARTIFACT_SHAPE)
  expect(w.logs).toEqual([])
})

test('R13: a shape line that cannot be written is the guard\'s own failure, said and kept, and the call is unchanged', KIT, async ($, on) => {
  const { w, beneath } = artifactWorld($, on)
  await start($, w)
  w.ctl.appendFails = ['events.jsonl']
  expect(await artifact($, INPUT)).toEqual(PUBLISHED)
  await w.clock.settle()
  expect(beneath).toHaveLength(1)
  expect(w.logs).toHaveLength(3)
  for (const said of w.logs) expect(said).toContain(`${FAILED}write its ${ARTIFACT_SHAPE} line (the record could not be written: No space left on device)`)
  expect(w.errors().map(l => l.doing)).toEqual([1, 2, 3].map(() => `write its ${ARTIFACT_SHAPE} line`))
})

// ---- A hook cut by Claude Code ----

// No test can make the engine cut a hook, and nothing a call carries can make one throw (a call is
// copied as plain data on its way in), so each test below takes a catch as the feature registers it
// and asks it directly, as Claude Code asks it at a cut.
type Catch = ($: unknown, e: unknown, next: unknown) => unknown
const catchOf = (event: string): Catch => {
  let caught: Catch | undefined
  const record = (name: string, matcher: unknown) => ({
    catch: (c: Catch) => void (name === event && (matcher as { tool?: string } | undefined)?.tool === 'Artifact' && (caught = c)),
  })
  artifactShapes(record as never, () => {})
  if (caught === undefined) throw new Error(`the feature registered no catch on its ${event} hook for Artifact`)
  return caught
}
const cutNext = (called: boolean, settled?: unknown) => {
  const next = Object.assign(async () => ((next.times += 1), settled), { called, times: 0, error: { kind: 'timeout', message: `the hook was cut holding ${SECRETS[0]}` } })
  return next
}
const said = async (w: ReturnType<typeof engine>) => {
  for (let i = 0; i < 2000 && w.logs.length === 0; i++) await Promise.resolve()
}
const CALL = { tool: 'Artifact', tool_use_id: 'a1', ...INPUT }

test('R13: a call whose hook was cut before it passed the call on is answered nothing, so it goes on, and the cut is said and kept', async () => {
  const w = engine()
  const next = cutNext(false)
  expect(await catchOf('tool.call')(w.$, CALL, next)).toBeUndefined()
  expect(next.times).toBe(0)
  await said(w)
  expect(w.errors().map(l => [l.doing, l.error])).toEqual([['finish its hooks on an Artifact call at tool.call', 'it ran out of time']])
  expect(w.logs).toHaveLength(1)
  expect(w.logs[0]).toContain(`${FAILED}finish its hooks on an Artifact call at tool.call (it ran out of time), so that call's shape lines may be missing from events.jsonl, and the call went on unchanged`)
  expect(JSON.stringify(w.files)).not.toContain(SECRETS[0] as string)
})

test('R13: a call whose hook was cut after the call ran answers exactly what the call settled to, and the cut is said and kept', async () => {
  const w = engine()
  const next = cutNext(true, PUBLISHED)
  expect(await catchOf('tool.call')(w.$, CALL, next)).toEqual(PUBLISHED)
  expect(next.times).toBe(1)
  await said(w)
  expect(w.errors().map(l => l.doing)).toEqual(['finish its hooks on an Artifact call at tool.call'])
})

test('R13: a permission check whose hook was cut is answered nothing, so the verdict beneath stands, and the cut is said and kept', async () => {
  const w = engine()
  const next = cutNext(false)
  expect(await catchOf('tool.check')(w.$, { tool: 'Artifact', input: INPUT }, next)).toBeUndefined()
  await said(w)
  expect(w.errors().map(l => [l.doing, l.error])).toEqual([['finish its hooks on an Artifact call at tool.check', 'it ran out of time']])
})

test('a catch whose own saying fails still answers nothing, and never refuses the call', async () => {
  const w = engine()
  w.ctl.appendFails = ['errors.jsonl']
  ;(w.$.ui as { log: unknown }).log = async () => {
    throw new Error('the line could not be shown')
  }
  expect(await catchOf('tool.call')(w.$, CALL, cutNext(false))).toBeUndefined()
  expect(await catchOf('tool.check')(w.$, { tool: 'Artifact', input: INPUT }, cutNext(false))).toBeUndefined()
  expect(await catchOf('tool.call')({}, CALL, cutNext(false))).toBeUndefined()
})

test('the feature hooks only Artifact calls, at the permission check and at the call', () => {
  const seen: [string, unknown][] = []
  const record = (name: string, matcher: unknown) => (seen.push([name, matcher]), { catch: () => undefined })
  artifactShapes(record as never, () => {})
  expect(seen).toEqual([
    ['tool.check', { tool: 'Artifact' }],
    ['tool.call', { tool: 'Artifact' }],
  ])
})

// A second read of a cut call's result repeats the work behind it and can settle differently (#4044).
test('an Artifact call Claude Code stopped with its hooks worker is refused from one read of what it settled to', async () => {
  const words = "The user doesn't want to take this action right now. STOP what you are doing and wait for the user to tell you how to proceed."
  const stopped = Object.assign(async () => ((stopped.times += 1), { result: words, text: words, isError: true }), { called: true, times: 0, error: { kind: 'throw', message: 'no answer to a heartbeat within 5000ms: the hooks worker is wedged' } })
  const r = await catchOf('tool.call')(engine().$, CALL, stopped)
  expect({ reads: stopped.times, refused: String((r as { deny?: string }).deny).includes('Claude Code replaced its hooks worker') }).toEqual({ reads: 1, refused: true })
})
