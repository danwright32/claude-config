import { expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { KINDS_OF_WORK, WHAT_IT_IS_FOR } from '../hooks/offer-format-1.ts'
import { OWED_SOURCE } from '../hooks/owed.ts'
import { pairingStands, pairingsPath } from '../hooks/pairings-file.ts'
import { PAIRINGS_FILE, PAIRINGS_FORMAT, readPairings } from '../hooks/pairings-format-1.ts'
import { ASKS, ASK_FORMAT, PAIRINGS_IN_REPO, PAIRING_SCHEMA, askKey, askedIn, pairingInput } from '../hooks/pairings.ts'
import { PAIRING_TOOL } from '../hooks/review.ts'
import { APP, KIT, OLD_RELEASE, T0, answered, ask, handed, onBranch, said, start, treeWorld, type R, type T$, type TW } from './world.ts'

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

test('R12: a job of a pairing that is not in the file is refused, with no pass, no line and no record', KIT, async ($, on) => {
  const w = await app($, on, ENTRY)
  const r = await tool($, { ...FEATURE, path: FILE })
  expect(r.deny).toBe('new feature, customer screen jobs are not exempt: pairings.json holds no entry for the pairing. Make the offer with mcp__bigger-is-better__offer and ask Dan.')
  expect(w.logs).toEqual([])
  expect(w.decisions()).toEqual([])
  expect(passesKept(w)).toEqual([])
  expect(lines(w, 'pairing-refused')).toHaveLength(1)
  expect(lines(w, 'pairing-refused')[0]).toMatchObject({ why: 'not-exempt', ...FEATURE })
  await edit(w, $)
  expect(lines(w, 'would-have-held')).toHaveLength(1)
})

test('R12: with the file as it ships, no pairing is exempt', KIT, async ($, on) => {
  const w = await app($, on)
  for (const kindOfWork of KINDS_OF_WORK) expect((await tool($, { kindOfWork, whatItIsFor: 'config and tooling', path: FILE })).deny).toContain('jobs are not exempt')
  expect(passesKept(w)).toEqual([])
})

test('R12: a pairing switched back stops passing: once its entry is out of the file, the next change is one that would have held', KIT, async ($, on) => {
  const w = await app($, on, ENTRY)
  await tool($, { ...UPKEEP, path: FILE })
  await edit(w, $)
  expect(lines(w, 'would-have-held')).toEqual([])
  w.tctl.pairings = fileOf({ ...FEATURE, decided: '2026-12-02', issue: 4301 })
  await w.call($, 'Write', { file_path: `${APP}/src/other.ts`, content: 'a\n' })
  expect(lines(w, 'would-have-held')).toHaveLength(1)
  expect(lines(w, 'would-have-held')[0]).toMatchObject({ subject: `${APP}@12-faster-report`, why: 'pass-ended' })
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

const EXEMPT_OPTIONS = [
  { label: 'Exempt it', description: 'Jobs of this pairing are built as asked, with no picker, once the change is installed on a Mac.' },
  { label: 'Keep offering', description: 'Nothing changes: these jobs still get an offer of two versions.' },
]

test('R12: asking to exempt a pairing keeps one question in the guard’s own words, with his picks for it, and changes nothing'.replace('’', "'"), KIT, async ($, on) => {
  const w = await app($, on, ENTRY)
  pick(w, 'o1', FEATURE, 'asked')
  pick(w, 'o2', FEATURE, 'asked')
  pick(w, 'o3', FEATURE, 'bigger')
  pick(w, 'o4', UPKEEP, 'asked')
  const r = await tool($, { ...FEATURE, asking: 'exempt' })
  expect(r.deny).toBeUndefined()
  expect(r.result).toContain('Kept as a question for Dan: whether new feature, customer screen jobs stop getting an offer of two versions. The list changes only by a pull request after his answer. Ask him now with AskUserQuestion and exactly this input: ')
  expect(handed(r)).toEqual({
    questions: [
      {
        question: [
          'Stop offering two versions for new feature, customer screen jobs?',
          'Your picks for it so far: 3 (asked for 2, bigger 1, no bigger version confirmed 0). The review waits for 5 before it lists a pairing.',
          'Exempt, a job of this pairing is built as asked with no picker, and you are shown a line each time. Every review lists the pairing, with how many jobs it let through, and offers to ask you again.',
        ].join('\n'),
        header: 'Pairing',
        options: EXEMPT_OPTIONS,
        multiSelect: false,
      },
    ],
    metadata: { source: `${OWED_SOURCE}:t1` },
  })
  expect(w.kept('owed:')).toHaveLength(1)
  expect(w.kept('owed:')[0]).toMatchObject({ id: 't1', kind: 'worded', subject: 'pairing:new feature/customer screen', main: APP, lasting: true })
  expect(w.decisions().filter(l => l.kind === 'owed')).toHaveLength(1)
  expect(w.decisions().filter(l => l.kind === 'owed')[0]).toMatchObject({ owed: 't1', owedKind: 'worded' })
  expect(w.store[askKey('exempt', FEATURE)]).toEqual({ v: ASK_FORMAT, question: 't1' })
  expect(lines(w, 'pairing-asked')[0]).toMatchObject({ asking: 'exempt', ...FEATURE, owed: 't1', picks: 3, jobs: 0 })
  expect(passesKept(w)).toEqual([])
  expect(w.logs).toEqual([])
  expect((await tool($, { ...FEATURE, path: FILE }, {}, 't2')).deny).toContain('jobs are not exempt')
})

test('a pairing with no pick yet is asked about in those words', KIT, async ($, on) => {
  const w = await app($, on)
  const r = await tool($, { ...FEATURE, asking: 'exempt' })
  expect(String(handed(r).questions[0]?.question).split('\n')[1]).toBe('No pick of yours is recorded for this pairing yet.')
  expect(lines(w, 'pairing-asked')[0]).toMatchObject({ picks: 0 })
})

test('asked twice, the question already waiting is handed back and no second one is kept', KIT, async ($, on) => {
  const w = await app($, on)
  const first = await tool($, { ...FEATURE, asking: 'exempt' })
  const second = await tool($, { ...FEATURE, asking: 'exempt' }, {}, 't2')
  expect(second.result).toContain('Dan already has this question waiting, and nothing new was kept.')
  expect(handed(second)).toEqual(handed(first))
  expect(w.kept('owed:')).toHaveLength(1)
  expect(w.decisions().filter(l => l.kind === 'owed')).toHaveLength(1)
  const other = await tool($, { ...UPKEEP, asking: 'exempt' }, {}, 't3')
  expect(handed(other).metadata.source).toBe(`${OWED_SOURCE}:t3`)
  expect(w.kept('owed:')).toHaveLength(2)
})

test('R12: his answer is recorded as his and tells the session to open the pull request, and nothing is exempt until the file holds the entry', KIT, async ($, on) => {
  const w = await app($, on)
  const r = await tool($, { ...FEATURE, asking: 'exempt' })
  const told = await chose($, w, handed(r), 'Exempt it')
  const heard = said(told)
  expect(heard).toContain(
    'Dan chose Exempt it: open a pull request in claude-config that adds an entry shaped {"kindOfWork":"new feature","whatItIsFor":"customer screen","decided":"YYYY-MM-DD","issue":0} to the "pairings" list in payload/mods/bigger-is-better/pairings.json, with "decided" set to the day he answered (US Eastern time) and "issue" to the number of the issue that records this answer.',
  )
  expect(heard).toContain('The pairing is exempt on a Mac once that change is installed there, and not before')
  const answer = w.decisions().filter(l => l.kind === 'owed-answered')
  expect(answer).toHaveLength(1)
  expect(answer[0]).toMatchObject({ owed: 't1', owedKind: 'worded', chose: 'exempt', label: 'Exempt it' })
  expect((await tool($, { ...FEATURE, path: FILE }, {}, 't2')).deny).toContain('jobs are not exempt')
  expect(passesKept(w)).toEqual([])
  w.tctl.pairings = fileOf({ ...FEATURE, decided: '2026-12-02', issue: 4301 })
  expect((await tool($, { ...FEATURE, path: FILE }, {}, 't3')).deny).toBeUndefined()
})

test('once he has answered, asking again keeps a new question', KIT, async ($, on) => {
  const w = await app($, on)
  const r = await tool($, { ...FEATURE, asking: 'exempt' })
  await chose($, w, handed(r), 'Keep offering')
  const again = await tool($, { ...FEATURE, asking: 'exempt' }, {}, 't2')
  expect(handed(again).metadata.source).toBe(`${OWED_SOURCE}:t2`)
  expect(w.store[askKey('exempt', FEATURE)]).toEqual({ v: ASK_FORMAT, question: 't2' })
})

test('R12: an exempt pairing is asked about with the day he decided, its issue and the jobs it let through, and stays exempt until the file changes', KIT, async ($, on) => {
  const w = await app($, on, ENTRY)
  await tool($, { ...UPKEEP, path: FILE }, {}, 't0')
  w.logs.length = 0
  const r = await tool($, { ...UPKEEP, asking: 'switch back' })
  expect(r.result).toContain('Kept as a question for Dan: whether upkeep, config and tooling jobs get an offer of two versions again.')
  expect(handed(r).questions[0]).toEqual({
    question: [
      'upkeep, config and tooling jobs have been exempt since 2026-12-01 (issue #4300): built as asked, with no picker.',
      '1 job went through under the exemption.',
      'Switch it back, so these jobs get an offer of two versions again?',
    ].join('\n'),
    header: 'Pairing',
    options: [
      { label: 'Switch it back', description: 'These jobs get an offer of two versions again, once the change is installed on a Mac.' },
      { label: 'Keep it exempt', description: 'Nothing changes: these jobs are still built as asked, with no picker.' },
    ],
    multiSelect: false,
  })
  const told = await chose($, w, handed(r), 'Switch it back')
  expect(said(told)).toContain(
    'Dan chose Switch it back: open a pull request in claude-config that takes the entry for upkeep, config and tooling out of the "pairings" list in payload/mods/bigger-is-better/pairings.json.',
  )
  await edit(w, $)
  expect(lines(w, 'would-have-held')).toEqual([])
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
  expect(handed(second)).toEqual(handed(first))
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
  expect(handed(r).metadata.source).toBe(`${OWED_SOURCE}:t1`)
  expect(lines(w, 'pairing-ask-unread')).toHaveLength(1)
  expect(w.store[key]).toEqual({ v: ASK_FORMAT, question: 't1' })
  w.store[askKey('exempt', UPKEEP)] = { v: ASK_FORMAT, question: 'gone' }
  expect(handed(await tool($, { ...UPKEEP, asking: 'exempt' }, {}, 't2')).metadata.source).toBe(`${OWED_SOURCE}:t2`)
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
