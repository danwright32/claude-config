import { expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { asked, askedPicker, dialogText } from '../hooks/asked.ts'
import { askFault } from '../hooks/mod-kit/shown.ts'
import { KINDS_OF_WORK, ROWS_ABOVE_QUESTION, WHAT_IT_IS_FOR, pickerRows } from '../hooks/offer.ts'
import { OWED_SOURCE, callFor, readOwed } from '../hooks/owed.ts'
import { pairingStands, pairingsPath } from '../hooks/pairings-file.ts'
import { PAIRINGS_FILE, PAIRINGS_FORMAT, readPairings } from '../hooks/pairings-format-1.ts'
import { ASKS, ASK_FORMAT, PAIRINGS_IN_REPO, PAIRING_SCHEMA, askKey, askedIn, exemptParts, pairingInput, switchBackParts } from '../hooks/pairings.ts'
import { PAIRING_TOOL, tally } from '../hooks/review.ts'
import settledQuestions from './bigger-is-better-questions.fixture.ts'
import { APP, KIT, KIT_SCOPE_LIVE, OLD_RELEASE, T0, answered, ask, onBranch, said, start, treeWorld, type R, type T$, type TW } from './world.ts'

// Invented pairings and an invented app checked out at /w/app. The issue numbers and days are made up.

const CLAIM = 'mcp__bigger-is-better__claim'
const FAILED = 'The bigger is better guard could not '
const FILE = `${APP}/src/report.ts`
const MIN = 60 * 1000
const UPKEEP = { kindOfWork: 'upkeep', whatItIsFor: 'config and tooling' } as const
const FEATURE = { kindOfWork: 'new feature', whatItIsFor: 'customer screen' } as const
const ENTRY = { ...UPKEEP, decided: '2026-12-01', issue: 4300 }
const fileOf = (...entries: unknown[]) => JSON.stringify({ v: 1, pairings: entries })
const unread = (text: string): string => {
  const read = readPairings(text)
  return 'unread' in read ? read.unread : 'it read'
}

const tool = async ($: T$, input: object, extra: object = {}, id = 't1') => (await $.tool.call({ tool: PAIRING_TOOL, tool_use_id: id, ...input, ...extra } as never)) as R
/** A world with the invented app checked out on a branch naming issue 12, the given pairings exempt, and a session started. */
const app = async ($: T$, on: Parameters<typeof treeWorld>[1], ...entries: object[]) => {
  const w = treeWorld($, on)
  w.trees[APP] = onBranch('12-faster-report', [12])
  if (entries.length) w.tctl.pairings = fileOf(...entries)
  await start($, w)
  return w
}
const passesKept = (w: TW) => w.kept('pass:')
const lines = (w: TW, kind: string) => w.events().filter(l => l.kind === kind)
const edit = (w: TW, $: T$) => w.call($, 'Edit', { file_path: FILE, old_string: 'a', new_string: 'b' })
const chose = async ($: T$, w: TW, call: object, label: string) => {
  w.ctl.answer = label
  const r = await ask($, call)
  expect(r.deny).toBeUndefined()
  return r
}
/** A pick as the offer feature records one, written straight into the decisions file. */
const pick = (w: TW, offer: string, pair: object, picked: string) => {
  const file = `${w.dir}/decisions.jsonl`
  w.appended[file] = (w.appended[file] ?? '') + JSON.stringify({ v: 1, kind: 'picked', at: new Date(T0 - MIN).toISOString(), session: 's0', headless: false, offer, ...pair, picked, recommended: 'bigger', label: 'a label', question: 'a question' }) + '\n'
}

// ---- The file ----

test('the pairings file names its format, and reads as its entries: none, or each with the day Dan decided and the issue', () => {
  expect(PAIRINGS_FILE).toBe('pairings.json')
  expect(PAIRINGS_FORMAT).toBe(1)
  expect(readPairings('{"v":1,"pairings":[]}')).toEqual({ pairings: [] })
  expect(readPairings(fileOf(ENTRY, { ...FEATURE, decided: '2026-12-02', issue: 4301 }))).toEqual({ pairings: [ENTRY, { ...FEATURE, decided: '2026-12-02', issue: 4301 }] })
  expect(pairingsPath('/w/home/.claude/mods/bigger-is-better/')).toBe('/w/home/.claude/mods/bigger-is-better/pairings.json')
})

test('R12: an entry with no date does not read, and the whole file with it', () => {
  expect(unread(fileOf(ENTRY, { ...FEATURE, issue: 4301 }))).toBe('entry 2 has no "decided", the day Dan decided it')
})

test('R12: an entry with no issue does not read, and the whole file with it', () => {
  expect(unread(fileOf({ ...UPKEEP, decided: '2026-12-01' }, { ...FEATURE, decided: '2026-12-02', issue: 4301 }))).toBe('entry 1 has no "issue", the number of the issue that records his decision')
})

for (const [name, text, words] of [
  ['a day that does not exist', fileOf({ ...ENTRY, decided: '2026-02-30' }), 'entry 1 has a "decided" that is no day written YYYY-MM-DD (2026-02-30)'],
  ['a day written another way', fileOf({ ...ENTRY, decided: 'December 1' }), 'entry 1 has a "decided" that is no day written YYYY-MM-DD (December 1)'],
  ['an issue that is no number', fileOf({ ...ENTRY, issue: '#4300' }), 'entry 1 has an "issue" that is no issue number (#4300)'],
  ['an issue of zero', fileOf({ ...ENTRY, issue: 0 }), 'entry 1 has an "issue" that is no issue number (0)'],
  ['a kind of work outside the list', fileOf({ ...ENTRY, kindOfWork: 'refactor' }), 'entry 1 has a "kindOfWork" outside the list (refactor)'],
  ['a label outside the list', fileOf({ ...ENTRY, whatItIsFor: 'screen' }), 'entry 1 has a "whatItIsFor" outside the list (screen)'],
  ['a field the format does not know', fileOf({ ...ENTRY, note: 'for now' }), 'entry 1 has a field this format does not know (note)'],
  ['a pairing named twice', fileOf(ENTRY, { ...ENTRY, issue: 4302 }), 'entry 2 names a pairing an earlier entry already names (upkeep, config and tooling)'],
  ['an entry that is no object', fileOf('upkeep'), 'entry 1 is not an object'],
  ['no list', '{"v":1}', 'it holds no "pairings" list'],
  ['a field beside the list', '{"v":1,"pairings":[],"exempt":true}', 'the file has a field this format does not know (exempt)'],
  ['no format', '{"pairings":[]}', 'it names no format it was written under'],
  ['a later format', '{"v":2,"pairings":[]}', 'it was written under format 2, and this version of the guard reads only format 1'],
  ['a list in place of the object', '[]', 'it is not a JSON object'],
  ['text that is not JSON', '{"v":1,"pairings":[', 'it is not JSON'],
  ['nothing in it', '', 'it is not JSON'],
] as const)
  test(`a pairings file with ${name} does not read, and says which entry`, () => {
    expect(unread(text)).toBe(words)
  })

test('the faults of a pairings file are cut at five, and a value from the file at sixty characters', () => {
  const bad = { kindOfWork: 'x', whatItIsFor: 'y' }
  expect(unread(fileOf(bad, bad))).toBe(
    'entry 1 has a "kindOfWork" outside the list (x); entry 1 has a "whatItIsFor" outside the list (y); entry 1 has no "decided", the day Dan decided it; entry 1 has no "issue", the number of the issue that records his decision; entry 2 has a "kindOfWork" outside the list (x); and 3 more',
  )
  const long = unread(fileOf({ ...ENTRY, kindOfWork: 'k'.repeat(200) }))
  expect(long).toBe(`entry 1 has a "kindOfWork" outside the list (${'k'.repeat(57)}...)`)
})

// ---- The tool ----

test('the pairing tool is named for the mod, and takes the two labels with a path to build under or a question to ask', () => {
  expect(PAIRING_TOOL).toBe('mcp__bigger-is-better__pairing')
  expect(Object.keys(PAIRING_SCHEMA.properties)).toEqual(['kindOfWork', 'whatItIsFor', 'path', 'asking'])
  expect(PAIRING_SCHEMA.required).toEqual(['kindOfWork', 'whatItIsFor'])
  expect(PAIRING_SCHEMA.properties.kindOfWork.enum).toEqual([...KINDS_OF_WORK])
  expect(PAIRING_SCHEMA.properties.whatItIsFor.enum).toEqual([...WHAT_IT_IS_FOR])
  expect([...ASKS]).toEqual(['exempt', 'switch back'])
  expect(PAIRINGS_IN_REPO).toBe('payload/mods/bigger-is-better/pairings.json')
  expect(pairingInput({ ...UPKEEP, path: FILE })).toEqual({ ...UPKEEP, path: FILE })
  expect(pairingInput({ ...UPKEEP, asking: 'switch back' })).toEqual({ ...UPKEEP, asking: 'switch back' })
})

test('a job of an exempt pairing gets its pass, a line Dan reads with the day he decided and its issue, and a line in the record', KIT, async ($, on) => {
  const w = await app($, on, ENTRY)
  const r = await tool($, { ...UPKEEP, path: FILE })
  expect(r.deny).toBeUndefined()
  expect(r.result).toBe(
    'Recorded for 12-faster-report in app, and Dan was shown a line. upkeep, config and tooling jobs are exempt (he decided on 2026-12-01, issue #4300), so build this one as asked with no picker. The pass stops passing once the pairing is taken out of pairings.json.',
  )
  expect(w.logs).toEqual(['No bigger version offered: upkeep, config and tooling jobs are exempt (you decided on 2026-12-01, issue #4300). For 12-faster-report in app.'])
  expect(w.decisions().filter(l => l.kind === 'paired')).toHaveLength(1)
  expect(w.decisions().filter(l => l.kind === 'paired')[0]).toMatchObject({ ...UPKEEP, decided: '2026-12-01', issue: 4300, subject: `${APP}@12-faster-report`, lasting: true })
  expect(passesKept(w)).toHaveLength(1)
  expect(passesKept(w)[0]).toMatchObject({ v: 1, kind: 'pairing', from: 'tool', ...UPKEEP, subject: `${APP}@12-faster-report` })
  expect(w.pairingReads.every(p => p.endsWith('/pairings.json'))).toBe(true)
  await edit(w, $)
  expect(lines(w, 'would-have-held')).toEqual([])
})

test('a job of an exempt pairing whose path is not on disk is refused, with no pass, no line and no record', KIT, async ($, on) => {
  const w = await app($, on, ENTRY)
  const unmade = `${APP}/.claude/worktrees/4300-tidy`
  w.tctl.gone = [unmade]
  const r = await tool($, { ...UPKEEP, path: unmade })
  expect(r.deny).toBe(
    `${unmade} is not on disk yet, so the guard cannot tell which checkout and branch this job is built in. Nothing was recorded. Make the worktree, then send the exempt pairing again with its folder as the path.`,
  )
  expect(w.logs).toEqual([])
  expect(w.decisions()).toEqual([])
  expect(passesKept(w)).toEqual([])
  expect(lines(w, 'pairing-refused').map(l => l.why)).toEqual(['path-not-there'])
})

test('R12: a job of a pairing that is not in the file is refused, with no pass, no line and no record', KIT, async ($, on) => {
  const w = await app($, on, ENTRY)
  const r = await tool($, { ...FEATURE, path: FILE })
  expect(r.deny).toBe('new feature, customer screen jobs are not exempt: pairings.json holds no entry for the pairing. Make the offer with mcp__bigger-is-better__offer and ask Dan.')
  expect(w.logs).toEqual([])
  expect(w.decisions()).toEqual([])
  expect(passesKept(w)).toEqual([])
  expect(lines(w, 'pairing-refused')).toHaveLength(1)
  expect(lines(w, 'pairing-refused')[0]).toMatchObject({ why: 'not-exempt', ...FEATURE })
  expect((await edit(w, $)).deny).toContain('which has no pass')
  expect(lines(w, 'held')).toHaveLength(1)
  expect(lines(w, 'would-have-held')).toEqual([])
})

test('R12: with the file as it ships, no pairing is exempt', KIT, async ($, on) => {
  const w = await app($, on)
  for (const kindOfWork of KINDS_OF_WORK) expect((await tool($, { kindOfWork, whatItIsFor: 'config and tooling', path: FILE })).deny).toContain('jobs are not exempt')
  expect(passesKept(w)).toEqual([])
})

test('R12: a pairing switched back stops passing: once its entry is out of the file, the next change is refused as one whose pass has ended', KIT, async ($, on) => {
  const w = await app($, on, ENTRY)
  await tool($, { ...UPKEEP, path: FILE })
  expect(await edit(w, $)).toEqual({ result: 'ran beneath' })
  expect(lines(w, 'held')).toEqual([])
  w.tctl.pairings = fileOf({ ...FEATURE, decided: '2026-12-02', issue: 4301 })
  const r = await w.call($, 'Write', { file_path: `${APP}/src/other.ts`, content: 'a\n' })
  expect(r.deny).toContain('whose pass has ended (its pull request merged, or its pairing is no longer exempt)')
  expect(lines(w, 'held')).toHaveLength(1)
  expect(lines(w, 'held')[0]).toMatchObject({ subject: `${APP}@12-faster-report`, why: 'pass-ended' })
  expect(lines(w, 'would-have-held')).toEqual([])
  w.tctl.pairings = fileOf(ENTRY)
  expect((await tool($, { ...UPKEEP, path: FILE })).deny).toBeUndefined()
})

test('a pass of another kind is never checked against the pairings file', KIT, async ($, on) => {
  const w = await app($, on, ENTRY)
  await answered($, w, 'o1')
  expect((await $.tool.call({ tool: CLAIM, tool_use_id: 'c1', offer: 'o1', path: FILE } as never) as R).deny).toBeUndefined()
  w.tctl.pairingsFails = 'EACCES: permission denied'
  await edit(w, $)
  expect(w.pairingReads).toEqual([])
  expect(lines(w, 'would-have-held')).toEqual([])
  expect(lines(w, 'unjudged')).toEqual([])
})

test('whether a pass stands by the file: any other kind always and with no read of it, a pairing pass only with its two labels in the file', async () => {
  const reads: string[] = []
  const $ = { plugin: { root: '/mods/bigger-is-better' }, fs: { read: async (path: string) => (reads.push(path), fileOf(ENTRY)) } }
  const stands = (pass: { kind: string; kindOfWork?: string; whatItIsFor?: string }) => pairingStands($ as never, pass)
  expect(await stands({ kind: 'claimed' })).toBe(true)
  expect(await stands({ kind: 'exempt', ...FEATURE })).toBe(true)
  expect(reads).toEqual([])
  expect(await stands({ kind: 'pairing', ...UPKEEP })).toBe(true)
  expect(await stands({ kind: 'pairing', ...FEATURE })).toBe(false)
  expect(await stands({ kind: 'pairing', kindOfWork: 'upkeep', whatItIsFor: 'customer screen' })).toBe(false)
  expect(reads).toEqual(['/mods/bigger-is-better/pairings.json', '/mods/bigger-is-better/pairings.json', '/mods/bigger-is-better/pairings.json'])
  expect(await stands({ kind: 'pairing' })).toBe(false)
  expect(reads).toHaveLength(3)
})

for (const [name, breakIt, words] of [
  ['cannot be read', (w: TW) => void (w.tctl.pairingsFails = 'EACCES: permission denied'), 'the file could not be read: permission denied'],
  ['holds an entry with no date', (w: TW) => void (w.tctl.pairings = fileOf({ ...UPKEEP, issue: 4300 })), 'pairings.json does not read as the list of exempt pairings: entry 1 has no "decided", the day Dan decided it'],
  ['holds an entry with no issue', (w: TW) => void (w.tctl.pairings = fileOf({ ...UPKEEP, decided: '2026-12-01' })), 'entry 1 has no "issue"'],
] as const) {
  test(`R13: a pairings file that ${name} exempts nothing, and the guard says so`, KIT, async ($, on) => {
    const w = await app($, on, ENTRY)
    breakIt(w)
    const r = await tool($, { ...UPKEEP, path: FILE })
    expect(r.deny).toContain(`${FAILED}read its list of exempt pairings (`)
    expect(r.deny).toContain(words)
    expect(r.deny).toContain('so no pairing is exempt until the list reads, and nothing was recorded')
    expect(r.deny).toContain('Make the offer with mcp__bigger-is-better__offer for this job, and tell Dan.')
    expect(w.logs).toHaveLength(1)
    expect(w.logs[0]).toContain(`${FAILED}read its list of exempt pairings`)
    expect(w.errors()).toHaveLength(1)
    expect(passesKept(w)).toEqual([])
    expect(w.decisions()).toEqual([])
  })

  test(`R13: under a pairing pass, a pairings file that ${name} is the guard's own failure at the next change, said every time, never a silent pass`, KIT, async ($, on) => {
    const w = await app($, on, ENTRY)
    await tool($, { ...UPKEEP, path: FILE })
    w.logs.length = 0
    breakIt(w)
    for (const n of [1, 2]) {
      expect(await edit(w, $)).toEqual({ result: 'ran beneath' })
      expect(lines(w, 'unjudged')).toHaveLength(n)
      expect(w.logs.filter(l => l.startsWith(`${FAILED}judge an Edit call it watched`))).toHaveLength(n)
    }
    expect(String(lines(w, 'unjudged')[0]?.error)).toContain(words)
  })
}

test('an exempt pairing never replaces a pass from Dan’s answer'.replace('’', "'"), KIT, async ($, on) => {
  const w = await app($, on, ENTRY)
  await answered($, w, 'o1')
  await $.tool.call({ tool: CLAIM, tool_use_id: 'c1', offer: 'o1', path: FILE } as never)
  const before = JSON.stringify(passesKept(w))
  w.logs.length = 0
  const r = await tool($, { ...UPKEEP, path: FILE })
  expect(r.deny).toBe("12-faster-report in app is already being built under Dan's pick (offer o1), and an exempt pairing never replaces his answer. Carry on under that pass.")
  expect(JSON.stringify(passesKept(w))).toBe(before)
  expect(w.logs).toEqual([])
  expect(w.decisions().filter(l => l.kind === 'paired')).toEqual([])
})

for (const [name, input, extra, words] of [
  ['a subagent', { ...UPKEEP, path: FILE }, { agentId: 'a1' }, 'Only the main session builds under an exempt pairing or has Dan asked about one.'],
  ['a subagent asking', { ...UPKEEP, asking: 'switch back' }, { agentId: 'a1' }, 'Only the main session builds under an exempt pairing or has Dan asked about one.'],
  ['both a path and a question', { ...UPKEEP, path: FILE, asking: 'switch back' }, {}, 'give "path" to build a job of the pairing, or "asking" to have Dan asked about it, and never both'],
  ['neither a path nor a question', { ...UPKEEP }, {}, 'give "path" to build a job of the pairing, or "asking" to have Dan asked about it, and never both'],
  ['a kind of work outside its list', { ...UPKEEP, kindOfWork: 'refactor', path: FILE }, {}, '"kindOfWork" must be one of'],
  ['a label outside its list', { ...UPKEEP, whatItIsFor: 'screen', path: FILE }, {}, '"whatItIsFor" must be one of'],
  ['a question outside the two', { ...UPKEEP, asking: 'remove' }, {}, '"asking" must be one of: exempt, switch back'],
  ['a path that is not absolute', { ...UPKEEP, path: 'src/report.ts' }, {}, '"path" must be the absolute path'],
  ['a field the tool has no place for', { ...UPKEEP, path: FILE, decided: '2026-12-01' }, {}, 'has no place for "decided"'],
  ['a path in no checkout', { ...UPKEEP, path: '/tmp/notes.txt' }, {}, 'is in no git checkout'],
] as const)
  test(`a pairing call with ${name} is refused, with no line, no record, no pass and no question`, KIT, async ($, on) => {
    const w = await app($, on, ENTRY)
    const r = await tool($, input, extra)
    expect(r.deny).toContain(words)
    expect(w.logs).toEqual([])
    expect(w.decisions()).toEqual([])
    expect(passesKept(w)).toEqual([])
    expect(w.kept('owed:')).toEqual([])
    expect(lines(w, 'pairing-refused')).toHaveLength(1)
  })

// ---- The question ----

const RECOMMEND = 'mcp__bigger-is-better__recommend'
const NEEDS = 'It is not asked yet: it needs your recommendation first.'
type Call = { questions: Record<string, unknown>[]; metadata: { source: string } }
/** The call for a question the guard owes, read out of what it said. */
const callIn = (text: string): Call => {
  const line = text
    .replace('exactly this input: ', 'exactly this input:\n')
    .split('\n')
    .find(l => l.startsWith('{') && l.includes(`"${OWED_SOURCE}:`))
  if (line === undefined) throw new Error(`no call for a question in: ${text}`)
  return JSON.parse(line)
}
const questionIn = (text: string): string => /"question": "([^"]+)"/.exec(text)?.[1] ?? ''
/** The session's recommendation on the question `text` names, and the call the guard then hands over. */
const recommended = async ($: T$, text: string, chose: string, why: string, reply?: string): Promise<Call> => {
  const question = questionIn(text)
  if (question === '') throw new Error(`no question to recommend on in: ${text}`)
  const r = (await $.tool.call({ tool: RECOMMEND, tool_use_id: `rec-${question}`, question, why, ...(reply !== undefined ? { reply } : {}), recommend: chose } as never)) as R
  expect(r.deny).toBeUndefined()
  return callIn(said(r))
}
const textOf = (call: Call) => String(call.questions[0]?.question)
const labelsOf = (call: Call) => (call.questions[0]?.options as { label: string }[]).map(o => o.label)
/** A call for question `id` that the guard never handed over. */
const unhanded = (id: string) => ({ questions: [{ question: 'Stop asking?', header: 'Pairing', options: [{ label: 'Stop asking, build as asked', description: '' }, { label: 'Keep asking each time', description: '' }], multiSelect: false }], metadata: { source: `${OWED_SOURCE}:${id}` } })
/** Everything the guard wrote to a record file. */
const files = (w: TW) => JSON.stringify([w.decisions(), w.events(), w.errors()])

test('R1, R2, R3, R4, R12: asking to stop the picker for a pairing keeps one question built from parts, with his picks so far and the day they are counted to, asked only once the session recommends, and changes nothing', KIT, async ($, on) => {
  const w = await app($, on, ENTRY)
  pick(w, 'o1', FEATURE, 'asked')
  pick(w, 'o2', FEATURE, 'asked')
  pick(w, 'o3', FEATURE, 'bigger')
  pick(w, 'o4', UPKEEP, 'asked')
  const r = await tool($, { ...FEATURE, asking: 'exempt' })
  expect(r.deny).toBeUndefined()
  expect(r.result).toContain(`Kept as a question for Dan: whether new feature, customer screen jobs stop getting an offer of two versions. The list changes only by a pull request after his answer. ${NEEDS}`)
  // R4: with no recommendation the dialog does not open.
  const dialogs = w.asked.length
  expect((await ask($, unhanded('t1'))).deny).toContain(NEEDS)
  expect(w.asked).toHaveLength(dialogs)
  // R1, R2, R3: it opens with what it is about, the day stands in its first fact, it asks one question, and each answer's label says what it does.
  const call = await recommended($, said(r), 'keep-offering', 'Three picks are too few to tell.')
  expect(call).toEqual({
    questions: [
      {
        question: [
          'New feature jobs on customer screen: stop asking you to pick a version for them?',
          '',
          'Your picks for these jobs up to 2026-12-02: as asked twice, bigger once.',
          '',
          'Recommended: Keep asking each time. Three picks are too few to tell.',
        ].join('\n'),
        header: 'Pairing',
        options: [
          { label: 'Keep asking each time (Recommended)', description: '' },
          { label: 'Stop asking, build as asked', description: '' },
        ],
        multiSelect: false,
      },
    ],
    metadata: { source: `${OWED_SOURCE}:t1` },
  })
  expect(textOf(call).split('?')).toHaveLength(2)
  expect(w.kept('owed:')).toHaveLength(1)
  expect(w.kept('owed:')[0]).toMatchObject({ v: 4, id: 't1', kind: 'worded', subject: 'pairing:new feature/customer screen', main: APP, lasting: true, called: 'whether new feature, customer screen jobs stop getting an offer of two versions' })
  expect(w.decisions().filter(l => l.kind === 'owed')).toHaveLength(1)
  expect(w.decisions().filter(l => l.kind === 'owed')[0]).toMatchObject({ owed: 't1', owedKind: 'worded' })
  expect(w.store[askKey('exempt', FEATURE)]).toEqual({ v: ASK_FORMAT, question: 't1' })
  expect(lines(w, 'pairing-asked')[0]).toMatchObject({ asking: 'exempt', ...FEATURE, owed: 't1', picks: 3, jobs: 0 })
  expect(passesKept(w)).toEqual([])
  expect(w.logs).toEqual([])
  expect((await tool($, { ...FEATURE, path: FILE }, {}, 't2')).deny).toContain('jobs are not exempt')
})

test('R1: a first question about a pairing, asked before Dan has picked or decided anything for it, still opens with what it is about and says no pick is recorded up to the day', KIT, async ($, on) => {
  const w = await app($, on)
  const r = await tool($, { ...FEATURE, asking: 'exempt' })
  expect(String(r.result).split('The question as it stands:\n')[1]?.split('\n')).toEqual(['New feature jobs on customer screen: stop asking you to pick a version for them?', '', 'You have picked no version for these jobs up to 2026-12-02.'])
  expect(lines(w, 'pairing-asked')[0]).toMatchObject({ picks: 0 })
})

test('asked twice, the question already waiting is handed back and no second one is kept', KIT, async ($, on) => {
  const w = await app($, on)
  const first = await tool($, { ...FEATURE, asking: 'exempt' })
  const second = await tool($, { ...FEATURE, asking: 'exempt' }, {}, 't2')
  expect(second.result).toContain(`Dan already has this question waiting, and nothing new was kept. ${NEEDS}`)
  expect(questionIn(said(second))).toBe('t1')
  const call = await recommended($, said(first), 'exempt', 'He never picks bigger for these.')
  expect(callIn(said(await tool($, { ...FEATURE, asking: 'exempt' }, {}, 't4')))).toEqual(call)
  expect(w.kept('owed:')).toHaveLength(1)
  expect(w.decisions().filter(l => l.kind === 'owed')).toHaveLength(1)
  const other = await tool($, { ...UPKEEP, asking: 'exempt' }, {}, 't3')
  expect(questionIn(said(other))).toBe('t3')
  expect(w.kept('owed:')).toHaveLength(2)
})

test('R12: his answer is recorded as his and tells the session to open the pull request, and nothing is exempt until the file holds the entry', KIT, async ($, on) => {
  const w = await app($, on)
  const r = await tool($, { ...FEATURE, asking: 'exempt' })
  const told = await chose($, w, await recommended($, said(r), 'exempt', 'He never picks bigger for these.'), 'Stop asking, build as asked (Recommended)')
  const heard = said(told)
  expect(heard).toContain(
    'open a pull request in claude-config that adds an entry shaped {"kindOfWork":"new feature","whatItIsFor":"customer screen","decided":"YYYY-MM-DD","issue":0} to the "pairings" list in payload/mods/bigger-is-better/pairings.json, with "decided" set to the day he answered (US Eastern time) and "issue" to the number of the issue that records this answer.',
  )
  expect(heard).toContain('The pairing is exempt on a Mac once that change is installed there, and not before')
  const answer = w.decisions().filter(l => l.kind === 'owed-answered')
  expect(answer).toHaveLength(1)
  expect(answer[0]).toMatchObject({ owed: 't1', owedKind: 'worded', chose: 'exempt', recommended: 'exempt' })
  expect((await tool($, { ...FEATURE, path: FILE }, {}, 't2')).deny).toContain('jobs are not exempt')
  expect(passesKept(w)).toEqual([])
  w.tctl.pairings = fileOf({ ...FEATURE, decided: '2026-12-02', issue: 4301 })
  expect((await tool($, { ...FEATURE, path: FILE }, {}, 't3')).deny).toBeUndefined()
})

test('R14: a pairing question of either kind left a day shows in the weekly review as unanswered for over a day, and no longer once he answers it', KIT, async ($, on) => {
  const w = await app($, on, ENTRY)
  const HOUR = 60 * MIN
  const owedAt = (now: number) => {
    const read = (kept: Record<string, unknown>[]) => ({ state: 'read' as const, texts: [`${kept.map(l => JSON.stringify(l)).join('\n')}\n`] })
    return tally({ decisions: read(w.decisions()), events: read(w.events()), errors: read(w.errors()) }, { pairings: [] }, { now }).owed
  }
  const exempt = await tool($, { ...FEATURE, asking: 'exempt' })
  const back = await tool($, { ...UPKEEP, asking: 'switch back' }, {}, 't2')
  expect(owedAt(T0 + HOUR)).toEqual({ unanswered: 2, overdue: 0, notDue: 0 })
  expect(owedAt(T0 + 25 * HOUR)).toEqual({ unanswered: 2, overdue: 2, notDue: 0 })
  await chose($, w, await recommended($, said(exempt), 'keep-offering', 'Too few picks to tell.'), 'Keep asking each time (Recommended)')
  expect(owedAt(T0 + 25 * HOUR)).toEqual({ unanswered: 1, overdue: 1, notDue: 0 })
  await chose($, w, await recommended($, said(back), 'keep-exempt', 'No job needed redoing.'), 'Keep building as asked (Recommended)')
  expect(owedAt(T0 + 25 * HOUR)).toEqual({ unanswered: 0, overdue: 0, notDue: 0 })
})

test('once he has answered, asking again keeps a new question', KIT, async ($, on) => {
  const w = await app($, on)
  const r = await tool($, { ...FEATURE, asking: 'exempt' })
  await chose($, w, await recommended($, said(r), 'exempt', 'He never picks bigger for these.'), 'Keep asking each time')
  const again = await tool($, { ...FEATURE, asking: 'exempt' }, {}, 't2')
  expect(questionIn(said(again))).toBe('t2')
  expect(w.store[askKey('exempt', FEATURE)]).toEqual({ v: ASK_FORMAT, question: 't2' })
})

test('R12: a pairing Dan stopped the picker for is asked about with the day he decided and the jobs built as asked since, names no issue, and stays as it is until the file changes', KIT, async ($, on) => {
  const w = await app($, on, ENTRY)
  await tool($, { ...UPKEEP, path: FILE }, {}, 't0')
  w.logs.length = 0
  const r = await tool($, { ...UPKEEP, asking: 'switch back' })
  expect(r.result).toContain(`Kept as a question for Dan: whether upkeep, config and tooling jobs get an offer of two versions again. The list changes only by a pull request after his answer. ${NEEDS}`)
  const call = await recommended($, said(r), 'keep-exempt', 'The one job needed no redoing.')
  expect(call.questions[0]).toEqual({
    question: [
      'Upkeep jobs on config and tooling: ask you to pick a version for them again?',
      '',
      'Since you stopped it on 2026-12-01, 1 of these jobs was built as asked.',
      '',
      'Recommended: Keep building as asked. The one job needed no redoing.',
    ].join('\n'),
    header: 'Pairing',
    options: [
      { label: 'Keep building as asked (Recommended)', description: '' },
      { label: 'Ask again each time', description: '' },
    ],
    multiSelect: false,
  })
  expect(textOf(call)).not.toContain('4300')
  const told = await chose($, w, call, 'Ask again each time')
  expect(said(told)).toContain(
    'Dan chose Ask again each time: open a pull request in claude-config that takes the entry for upkeep, config and tooling out of the "pairings" list in payload/mods/bigger-is-better/pairings.json.',
  )
  await edit(w, $)
  expect(lines(w, 'would-have-held')).toEqual([])
})

test('R6, R7, R11: at the question about a pairing whose entry names an issue, typed words naming another are no choice, open the next asking with a reply, reach no record file, no note and no issue, and an answer to a replaced wording is not recorded', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await app($, on, ENTRY)
  const r = await tool($, { ...UPKEEP, asking: 'switch back' })
  const call = await recommended($, said(r), 'keep-exempt', 'None needed redoing.')
  const TYPED = 'is this the pairing from issue #77'
  const REPLY = 'No, #77 was about copy changes.'
  w.ctl.answer = TYPED
  const typed = await ask($, call)
  expect(typed.deny).toBeUndefined()
  expect((w.store['owed:t1'] as { answer?: unknown }).answer).toBeUndefined()
  expect(w.decisions().filter(l => l.kind === 'owed-answered')).toEqual([])
  // The call he typed at is spent: asked again as it was, nothing opens until the session replies and recommends.
  const dialogs = w.asked.length
  expect((await ask($, call)).deny).toContain('Dan typed in place of choosing, so it needs your reply and your recommendation')
  expect(w.asked).toHaveLength(dialogs)
  const next = await recommended($, said(typed), 'switch-back', 'He asked, so he may want the picker back.', REPLY)
  expect(textOf(next).split('\n').slice(0, 2)).toEqual([`You typed on 2026-12-02: "${TYPED}"`, `Reply: ${REPLY}`])
  expect(labelsOf(next)).toEqual(['Ask again each time (Recommended)', 'Keep building as asked'])
  // Asleep, the question is noted for the morning by what a record keeps of it.
  w.tctl.asleep = true
  const stop = (await ($ as unknown as { classic: { Stop: (e: never) => Promise<unknown> } }).classic.Stop({ hook_event_name: 'Stop', stop_hook_active: false } as never)) as { block?: string }
  await w.clock.settle()
  expect(stop.block).toBeUndefined()
  w.tctl.asleep = false
  expect(w.tctl.notes).toHaveLength(1)
  expect(String(w.tctl.notes[0]?.text)).toContain('Upkeep jobs on config and tooling: ask you to pick a version for them again?')
  // R11: the wording he was shown is the only one an answer is recorded against.
  w.ctl.whileOpen = () => {
    const q = w.store['owed:t1'] as { parts: { wording: number; recommend: object } }
    w.store['owed:t1'] = { ...q, parts: { ...q.parts, wording: q.parts.wording + 1, recommend: { ...q.parts.recommend, chose: 'keep-exempt', why: 'On reflection it is fine.' } } }
    w.ctl.whileOpen = undefined
  }
  const stale = await chose($, w, next, 'Ask again each time (Recommended)')
  expect(said(stale)).toContain('the question was worded again while this dialog was open')
  expect((w.store['owed:t1'] as { answer?: unknown }).answer).toBeUndefined()
  await chose($, w, callIn(said(stale)), 'Keep building as asked (Recommended)')
  expect(w.decisions().filter(l => l.kind === 'owed-answered')).toMatchObject([{ owed: 't1', chose: 'keep-exempt', recommended: 'keep-exempt', typed: 1 }])
  const records = `${files(w)}${JSON.stringify(w.tctl.notes)}`
  for (const words of [TYPED, '#77', REPLY, 'He asked, so he may want the picker back.', 'None needed redoing.']) expect(records).not.toContain(words)
  // The control: the record files do hold the question, so they were read.
  expect(records).toContain('Upkeep jobs on config and tooling')
  // Nothing is written to the issue the entry names: the guard runs no gh at all for the question.
  expect(w.counts.gh).toEqual([])
  // His words stand in the store alone.
  expect(JSON.stringify(w.store['owed:t1'])).toContain(TYPED)
})

/** A question built from parts put back as the older format stored it, under the same id and place. */
const asOlder = (fresh: unknown, about: string, question: string, options: readonly (readonly [string, string])[]) => {
  const { v: _v, called: _called, parts: _parts, ...rest } = fresh as Record<string, unknown>
  return { ...rest, v: 2, worded: { about, lines: ['What was said of the pairing, as it was worded then.', question], header: 'Pairing', options: options.map(([chose, label]) => ({ chose, label, description: 'What it did, as it was worded then.', tells: 'what the session was told then.' })) } }
}
const olderCallOf = (id: string, kept: unknown) => {
  const read = readOwed(id, kept)
  if ('unread' in read) throw new Error(`the question did not read: ${read.unread}`)
  return JSON.parse(callFor(read.owed))
}

test('R9: a question about a pairing waiting in the older format, of either kind, is rewritten in place under the same id, when the tool finds it waiting and before the dialog opens, and one whose pairing no longer stands as it asks is left as it was stored', KIT, async ($, on) => {
  const w = await app($, on, ENTRY)
  await tool($, { ...FEATURE, asking: 'exempt' })
  const fresh = w.store['owed:t1']
  const older = asOlder(fresh, 'whether new feature, customer screen jobs stop getting an offer of two versions', 'Stop offering two versions for new feature, customer screen jobs?', [['exempt', 'Exempt it'], ['keep-offering', 'Keep offering']])
  // The tool finds it waiting.
  w.store['owed:t1'] = older
  const second = await tool($, { ...FEATURE, asking: 'exempt' }, {}, 't2')
  expect(second.result).toContain(`Dan already has this question waiting, and nothing new was kept. ${NEEDS}`)
  expect(questionIn(said(second))).toBe('t1')
  expect(w.store['owed:t1']).toEqual(fresh)
  expect(Object.keys(w.store).filter(k => k.startsWith('owed:'))).toEqual(['owed:t1'])
  expect(lines(w, 'owed-converted')).toMatchObject([{ owed: 't1', from: 2, to: 4 }])
  // Before the dialog opens: the older words are never asked.
  w.store['owed:t1'] = older
  w.ctl.answer = 'Exempt it'
  const dialogs = w.asked.length
  const r = await ask($, olderCallOf('t1', older))
  expect(r.deny).toContain(`Nothing was asked and nothing is recorded. ${NEEDS}`)
  expect(w.asked).toHaveLength(dialogs)
  expect(w.store['owed:t1']).toEqual(fresh)
  await chose($, w, await recommended($, said(r), 'keep-offering', 'No pick is recorded yet.'), 'Keep asking each time (Recommended)')
  expect(w.decisions().filter(l => l.kind === 'owed-answered')).toMatchObject([{ owed: 't1', chose: 'keep-offering' }])
  // The other kind.
  await tool($, { ...UPKEEP, asking: 'switch back' }, {}, 't3')
  const back = w.store['owed:t3']
  const olderBack = asOlder(back, 'whether upkeep, config and tooling jobs get an offer of two versions again', 'Switch it back, so these jobs get an offer of two versions again?', [['switch-back', 'Switch it back'], ['keep-exempt', 'Keep it exempt']])
  w.store['owed:t3'] = olderBack
  expect((await ask($, olderCallOf('t3', olderBack))).deny).toContain(NEEDS)
  expect(w.store['owed:t3']).toEqual(back)
  expect(lines(w, 'owed-converted')).toHaveLength(3)
  // The file no longer holds the pairing, so the older question is asked as it was stored.
  w.store['owed:t3'] = olderBack
  w.tctl.pairings = fileOf()
  w.ctl.answer = 'Keep it exempt'
  expect((await ask($, olderCallOf('t3', olderBack))).deny).toBeUndefined()
  expect(w.store['owed:t3']).toMatchObject({ v: 2, answer: { chose: 'keep-exempt' } })
  expect(lines(w, 'owed-converted')).toHaveLength(3)
  expect(w.logs).toEqual([])
})

test('R8: the question about every pairing, at its longest and asked again after he typed, passes the limit of the dialog with every row in a window 24 rows tall, and its answers are the settled ones', () => {
  const AT = '2026-12-03T15:00:00.000Z'
  const long = (n: number) => 'he picked the version he asked for nearly every time and '.repeat(8).slice(0, n).trim()
  const again = { typed: [{ at: AT, day: '2026-12-04', words: long(300), reply: { at: AT, text: long(60) } }] }
  for (const kindOfWork of KINDS_OF_WORK)
    for (const whatItIsFor of WHAT_IT_IS_FOR) {
      const p = { kindOfWork, whatItIsFor }
      const stop = exemptParts(p, { asked: 1234, bigger: 567, noneBigger: 89 }, '2026-12-04')
      const back = switchBackParts({ ...p, decided: '2026-11-20', issue: 4300 }, 12345)
      for (const [parts, chose] of [[stop, 'exempt'], [back, 'keep-exempt']] as const) {
        const made = asked({ ...parts, ...again, recommend: { chose, why: long(40), at: AT, session: 's1' } })
        if ('fault' in made) throw new Error(`${kindOfWork}, ${whatItIsFor}: ${made.fault}`)
        const picker = askedPicker(made.asked)
        expect(askFault({ questions: [picker] })).toBeUndefined()
        expect(pickerRows(picker).hidden).toBeLessThanOrEqual(ROWS_ABOVE_QUESTION)
        expect(dialogText(made.asked)).not.toMatch(/exempt|pairing|\bpass\b|release|record|dispatch/i)
      }
    }
  const first = exemptParts(UPKEEP, { asked: 8, bigger: 1, noneBigger: 0 }, '2026-12-04')
  expect(first.facts).toEqual(settledQuestions.questions.exempt.facts.map(f => f.join('\n')))
  expect(first.answers.map(a => a.label)).toEqual(settledQuestions.questions.exempt.answers)
  const since = switchBackParts({ ...UPKEEP, decided: '2026-11-20', issue: 4300 }, 14)
  expect(since.facts).toEqual(settledQuestions.questions.switchBack.facts.map(f => f.join('\n')))
  expect(since.answers.map(a => a.label).sort()).toEqual([...settledQuestions.questions.switchBack.answers].sort())
  // The count of his picks is said in words a person reads.
  expect(exemptParts(UPKEEP, { asked: 0, bigger: 2, noneBigger: 3 }, '2026-12-04').facts).toEqual(['Your picks for these jobs up to 2026-12-04: as asked never, bigger twice, no bigger version 3 times.'])
  expect(switchBackParts({ ...UPKEEP, decided: '2026-11-20', issue: 4300 }, 0).facts).toEqual(['Since you stopped it on 2026-11-20, none of these jobs was built as asked.'])
})

test('the two pairing questions of the settled design are what the guard draws for their samples, to the character', () => {
  const AT = '2026-12-03T15:00:00.000Z'
  const stop = settledQuestions.questions.exempt
  const again = settledQuestions.questions.switchBack
  const cases = [
    [exemptParts(UPKEEP, { asked: 8, bigger: 1, noneBigger: 0 }, '2026-12-04'), 'exempt', stop],
    [switchBackParts({ ...UPKEEP, decided: '2026-11-20', issue: 4300 }, 14), 'keep-exempt', again],
  ] as const
  for (const [parts, chose, sample] of cases) {
    const made = asked({ ...parts, recommend: { chose, why: sample.reason, at: AT, session: 's1' } })
    if ('fault' in made) throw new Error(made.fault)
    expect(dialogText(made.asked)).toBe(sample.question)
    expect(sample.question.split('\n\n')).toEqual([sample.sentence, ...sample.facts.map(f => f.join('\n')), `Recommended: ${sample.recommended}. ${sample.reason}`])
    const picker = askedPicker(made.asked)
    expect(picker.header).toBe(sample.header)
    expect(picker.options.map(o => o.label)).toEqual([`${sample.recommended} (Recommended)`, ...sample.answers.filter(l => l !== sample.recommended)])
  }
})

test('asking to exempt a pairing that is exempt, or to switch back one that is not, is refused with no question kept', KIT, async ($, on) => {
  const w = await app($, on, ENTRY)
  expect((await tool($, { ...UPKEEP, asking: 'exempt' })).deny).toBe(
    'upkeep, config and tooling jobs are already exempt (Dan decided on 2026-12-01, issue #4300). To have him asked whether to switch it back, send "asking": "switch back".',
  )
  expect((await tool($, { ...FEATURE, asking: 'switch back' })).deny).toBe('new feature, customer screen jobs are not exempt, so there is nothing to switch back: pairings.json holds no entry for the pairing.')
  expect(w.kept('owed:')).toEqual([])
  expect(lines(w, 'pairing-refused').map(l => l.why)).toEqual(['already-exempt', 'not-exempt'])
})

test('writes are versioned: of two asks at once one question stands, and the one that lost is taken back', KIT, async ($, on) => {
  const w = await app($, on)
  const first = await tool($, { ...FEATURE, asking: 'exempt' })
  const key = askKey('exempt', FEATURE)
  const pointer = w.store[key]
  delete w.store[key]
  w.tctl.race = { key, value: pointer }
  const second = await tool($, { ...FEATURE, asking: 'exempt' }, {}, 't2')
  expect(second.result).toContain('Dan already has this question waiting, and nothing new was kept.')
  expect(questionIn(said(first))).toBe('t1')
  expect(questionIn(said(second))).toBe('t1')
  expect(w.kept('owed:').map(o => o.id)).toEqual(['t1'])
  expect(lines(w, 'owed-withdrawn')).toHaveLength(1)
  expect(lines(w, 'owed-withdrawn')[0]).toMatchObject({ owed: 't2' })
  expect(w.store[key]).toEqual({ v: ASK_FORMAT, question: 't1' })
})

test('a pointer that names no question still waiting, or does not read as one, never stands in the way of asking', KIT, async ($, on) => {
  const w = await app($, on)
  const key = askKey('exempt', FEATURE)
  expect(askedIn({ v: ASK_FORMAT, question: 't9' })).toBe('t9')
  for (const kept of [{ v: 2, question: 't9' }, { question: 't9' }, { v: 1 }, { v: 1, question: '' }, 't9', null, ['t9']]) expect(askedIn(kept)).toBe(undefined)
  w.store[key] = { v: 7, question: 'gone' }
  const r = await tool($, { ...FEATURE, asking: 'exempt' })
  expect(questionIn(said(r))).toBe('t1')
  expect(lines(w, 'pairing-ask-unread')).toHaveLength(1)
  expect(w.store[key]).toEqual({ v: ASK_FORMAT, question: 't1' })
  w.store[askKey('exempt', UPKEEP)] = { v: ASK_FORMAT, question: 'gone' }
  expect(questionIn(said(await tool($, { ...UPKEEP, asking: 'exempt' }, {}, 't2')))).toBe('t2')
  expect(lines(w, 'pairing-ask-unread')).toHaveLength(1)
})

for (const [name, breakIt, words] of [
  ['the store cannot be written', (w: TW) => void (w.tctl.writesLeft = 0), 'the store could not be written'],
  ['the store cannot be read', (w: TW) => void (w.tctl.readsLeft = 0), 'the store could not be read'],
  ['the record of his picks cannot be read', (w: TW) => void (w.ctl.recordsUnread = true), 'decisions.jsonl could not be read: Permission denied'],
  ['the pointer to the question cannot be written', (w: TW) => void (w.tctl.writeFailsAt = 2), 'the store could not be written'],
] as const)
  test(`R13: when ${name}, an ask says so and Dan is told, and no question is left behind`, KIT, async ($, on) => {
    const w = await app($, on)
    breakIt(w)
    const r = await tool($, { ...FEATURE, asking: 'exempt' })
    expect(r.deny).toContain(`${FAILED}keep its question about this pairing (`)
    expect(r.deny).toContain(words)
    expect(r.deny).toContain('so Dan was not asked, and no pairing changed')
    expect(r.deny).toMatch(/\. Send it again, and if it fails again tell Dan\.$/)
    expect(w.logs).toHaveLength(1)
    expect(w.errors()).toHaveLength(1)
    expect(w.kept('owed:')).toEqual([])
    expect(w.store[askKey('exempt', FEATURE)]).toBe(undefined)
  })

test('R13: a question the store will not remove once its pointer was not kept is said to still stand: the ask is still refused for the write that failed, and of two asks at once the question that won is still handed back', KIT, async ($, on) => {
  const STANDS = (id: string) =>
    `${FAILED}take back question ${id}, kept with no pointer to it (the store could not remove the entry), so that question still stands, and Dan may be asked it a second time; the error is kept in ~/.claude-bigger-is-better/errors.jsonl.`
  const w = await app($, on)
  w.tctl.writeFailsAt = 2
  w.tctl.deleteFails = true
  const r = await tool($, { ...FEATURE, asking: 'exempt' })
  expect(r.deny).toContain(`${FAILED}keep its question about this pairing (the store could not be written)`)
  expect(w.logs).toHaveLength(2)
  expect(w.logs[0]).toBe(STANDS('t1'))
  expect(w.kept('owed:').map(o => o.id)).toEqual(['t1'])
  // Two asks at once.
  w.tctl.deleteFails = undefined
  const first = await tool($, { ...UPKEEP, asking: 'exempt' }, {}, 't2')
  expect(questionIn(said(first))).toBe('t2')
  const key = askKey('exempt', UPKEEP)
  const pointer = w.store[key]
  delete w.store[key]
  w.tctl.race = { key, value: pointer }
  w.tctl.deleteFails = true
  const second = await tool($, { ...UPKEEP, asking: 'exempt' }, {}, 't3')
  expect(second.result).toContain('Dan already has this question waiting, and nothing new was kept.')
  expect(questionIn(said(second))).toBe('t2')
  expect(w.logs.at(-1)).toBe(STANDS('t3'))
})

test('on a Claude Code new enough, a job of an exempt pairing whose pass the store will not keep is still refused with the advice to send it again', KIT, async ($, on) => {
  const w = await app($, on, ENTRY)
  w.tctl.writesLeft = 0
  const r = await tool($, { ...UPKEEP, path: FILE })
  expect(r.deny).toBe(`${FAILED}keep the pass for this exempt pairing (the store could not be written), so nothing was recorded; the error is kept in ~/.claude-bigger-is-better/errors.jsonl. Send it again, and if it fails again tell Dan.`)
  expect(passesKept(w)).toEqual([])
})

// ---- A Claude Code older than the store's versions ----

const TOO_OLD =
  'The bigger is better guard cannot judge changes in this session: this Claude Code is 2.1.328, too old for it, and the guard needs 2.1.333 or newer. No claim, cover or exemption is kept, and nothing is held. This is said once a session; the error is kept in ~/.claude-bigger-is-better/errors.jsonl.'
const TOLD_BEFORE = 'The bigger is better guard recorded nothing: this Claude Code is too old for it, as its earlier line in this session says.'

// The release is read once a load of the mod, so each world is put on the old release before the
// guard first reads the store through its versioned read.

for (const [what, input] of [
  ['job of an exempt pairing', { ...UPKEEP, path: FILE }],
  ['ask about a pairing', { ...FEATURE, asking: 'exempt' }],
] as const)
  test(`R28: on a Claude Code too old for the guard, a first ${what} is refused in the one line Dan is shown, with no advice to send it again, and the one after it in a few words`, KIT, async ($, on) => {
    const w = await app($, on, ENTRY)
    w.logs.length = 0
    w.ctl.release = OLD_RELEASE
    expect((await tool($, input)).deny).toBe(TOO_OLD)
    const after = await tool($, input)
    expect(after.deny).toBe(TOLD_BEFORE)
    expect(after.result).toBeUndefined()
    expect(w.logs).toEqual([TOO_OLD])
    expect(w.errors()).toHaveLength(1)
    expect(lines(w, 'too-old')).toHaveLength(1)
    expect(passesKept(w)).toEqual([])
    expect(w.kept('owed:')).toEqual([])
    expect(w.store[askKey('exempt', FEATURE)]).toBe(undefined)
  })
