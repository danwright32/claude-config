import { expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import type { ModKitWrites } from '../.claude-plugin/types/mod-kit/index.d.ts'
import {
  DEADLINE_MS,
  BUDGET_MS,
  BARS,
  DEFAULT_BAR,
  barFor,
  type Bar,
  FOLDER_MAX,
  GROWTH_MIN,
  ISSUE_LIMIT,
  parseLineCounts,
  sizeCandidates,
  toCached,
  TOP_N,
  editedPath,
  fileKind,
  goalIssues,
  issuesNaming,
  issuesRead,
  judge,
  labelFacts,
  parseNumstat,
  rank,
  rankingKey,
  replay,
  type CachedIssue,
  type ReplayInput,
  ANSWER_MS,
  ANSWERS,
  ASK_SOURCE,
  DECIDE_TOOL,
  SWEEP_MS,
  answerStands,
  decideProblem,
  holdCard,
  holdRefusal,
  handBack,
  questionKey,
  reasonProblem,
  restructureQuestion,
  sleepNotes,
  sweepKeys,
  type Held,
  couldHold,
  repoIssues,
  heldUnder,
  shellKey,
  shellTargets,
  handedTo,
  HANDED_BUILT,
  SPOOL_KEY_COMMANDS,
  scriptProgram,
  scriptReach,
  argsMove,
  placedCost,
  FOLDER_JUDGE_MAX,
  SCRIPT_RUN_FROM,
  runsInTurn,
  type ShellTarget,
} from '../hooks/rules.ts'
import { commandWrites, pipelineIn } from './mod-kit/hooks/writes.ts'

// The area check (#1506, facts #1508, hold #1509): the facts about a file at the moment a session
// first edits it, computed purely here so each rule is tested on its own. These facts decide a verdict
// (would_hold or quiet); a would_hold verdict is a held edit, refused until the session decides.

const issue = (n: number, refs: string[], labels: Partial<CachedIssue> = {}): CachedIssue => ({ n, refs, structural: ['tech-debt'], priority: 'p2', ...labels })

test('the whole read is held under 75% of the 10 second budget (L743)', () => {
  expect(BUDGET_MS).toBe(10_000)
  expect(DEADLINE_MS).toBeLessThan(BUDGET_MS * 0.75)
})

test('only the edit tools name a judged file: Edit, Write, MultiEdit by file_path, NotebookEdit by notebook_path', () => {
  expect(editedPath('Edit', { file_path: '/r/a.ts' })).toBe('/r/a.ts')
  expect(editedPath('Write', { file_path: '/r/a.ts', content: 'x' })).toBe('/r/a.ts')
  expect(editedPath('MultiEdit', { file_path: '/r/a.ts', edits: [] })).toBe('/r/a.ts')
  expect(editedPath('NotebookEdit', { notebook_path: '/r/n.ipynb' })).toBe('/r/n.ipynb')
  // editedPath names only the edit tools' file; a shell write is read by shellTargets instead (#2142).
  expect(editedPath('Bash', { command: 'echo x > /r/a.ts' })).toBe(null)
  expect(editedPath('Read', { file_path: '/r/a.ts' })).toBe(null)
  expect(editedPath('Edit', {})).toBe(null)
  expect(editedPath('Edit', { file_path: 'relative.ts' })).toBe(null)
})

test('source and test files are judged (decision 3), each told apart by the shared test rule', () => {
  for (const p of ['src/lib/slack.ts', 'app/page.tsx', 'hooks/x.sh', 'Sources/App/Model.swift', 'tools/a.py', 'app/globals.css']) expect(fileKind(p)).toBe('source')
  for (const p of ['src/lib/slack.test.ts', 'tests/test-x.sh', 'AppTests/ModelTests.swift', '__tests__/a.tsx']) expect(fileKind(p)).toBe('test')
})

test('docs, config, lockfiles, migrations and generated files are not judged (decision 3)', () => {
  for (const p of [
    'README.md', 'docs/x.md', 'package.json', 'tsconfig.json', '.github/workflows/ci.yml', 'Cargo.lock', 'yarn.lock',
    'tailwind.config.ts', 'next.config.mjs', 'vite.config.js', 'eslint.config.js', '.eslintrc.js', 'jest.config.cjs',
    'supabase/migrations/20260101_x.sql', 'db/migrations/0001_init.ts', 'prisma/migrations/x/migration.ts',
    'types/index.d.ts', 'src/gen/api.generated.ts', 'src/__generated__/schema.ts', 'dist/app.js', 'build/x.js', 'node_modules/a/b.js', 'public/vendor.min.js',
    'notes.txt', 'data.csv', 'image.png',
  ]) expect(fileKind(p)).toBe(null)
})

test('labels: structural only by a whole known spelling (L1023), and the priority label read as p0 to p4', () => {
  expect(labelFacts(['tech-debt', 'priority-p1', 'mods'])).toEqual({ structural: ['tech-debt'], priority: 'p1' })
  expect(labelFacts(['Refactor', 'test-refactor'])).toEqual({ structural: ['refactor', 'test-refactor'], priority: null })
  expect(labelFacts(['tech-debt-ish', 'refactoring-ideas', 'priority-p9'])).toEqual({ structural: [], priority: null })
})

test('an issue names the file by its full path, a line range after it stripped by the extractor', () => {
  const tracked = ['src/lib/slack.ts', 'src/app/page.tsx']
  expect(issuesNaming('src/lib/slack.ts', [issue(4, ['src/lib/slack.ts'])], tracked)).toEqual([{ n: 4, how: 'path', structural: ['tech-debt'], priority: 'p2' }])
})

test('a partial suffix names the file on path segment boundaries only when it is unique among tracked files', () => {
  const tracked = ['src/lib/foo.ts', 'src/otherlib/foo.ts', 'src/lib/foo.tsx', 'web/app/x.ts', 'api/app/x.ts']
  expect(issuesNaming('src/lib/foo.ts', [issue(1, ['lib/foo.ts'])], tracked).map(m => m.how)).toEqual(['suffix'])
  // otherlib/foo.ts is its own file; lib/foo.tsx another; neither names lib/foo.ts. (lib/foo.tsx sits
  // in the same folder, so it still counts there, by the folder fallback and said so.)
  expect(issuesNaming('src/lib/foo.ts', [issue(2, ['otherlib/foo.ts']), issue(3, ['lib/foo.tsx'])], tracked).map(m => `${m.n}:${m.how}`)).toEqual(['3:folder'])
  // app/x.ts could be either checkout's, so it names neither.
  expect(issuesNaming('web/app/x.ts', [issue(5, ['app/x.ts'])], tracked)).toEqual([])
})

test('a bare basename names the file only when no other tracked file shares it (slack.ts twice names neither)', () => {
  const tracked = ['src/lib/slack.ts', 'scripts/slack.ts', 'src/lib/stripe.ts']
  expect(issuesNaming('src/lib/stripe.ts', [issue(6, ['stripe.ts'])], tracked).map(m => m.how)).toEqual(['basename'])
  expect(issuesNaming('src/lib/slack.ts', [issue(7, ['slack.ts'])], tracked)).toEqual([])
})

test('a file not yet on the default branch is still named by its full path', () => {
  expect(issuesNaming('src/new/thing.ts', [issue(8, ['src/new/thing.ts'])], ['src/a.ts']).map(m => m.how)).toEqual(['path'])
})

test(`issues naming files in the same folder count when that folder has at most ${FOLDER_MAX} matches (decision 4)`, () => {
  const tracked = ['src/pay/a.ts', 'src/pay/b.ts', 'src/pay/c.ts', 'src/other/d.ts']
  const few = [issue(10, ['src/pay/b.ts']), issue(11, ['src/pay/c.ts']), issue(12, ['src/other/d.ts'])]
  expect(issuesNaming('src/pay/a.ts', few, tracked)).toEqual([
    { n: 10, how: 'folder', structural: ['tech-debt'], priority: 'p2' },
    { n: 11, how: 'folder', structural: ['tech-debt'], priority: 'p2' },
  ])
  const many = [1, 2, 3, 4, 5, 6].map(n => issue(20 + n, ['src/pay/b.ts']))
  expect(issuesNaming('src/pay/a.ts', many, tracked)).toEqual([])
  // The file's own issue still counts when its folder is busy, and is counted in that folder's matches.
  const own = [issue(30, ['src/pay/a.ts']), ...[1, 2, 3, 4, 5].map(n => issue(30 + n, ['src/pay/b.ts']))]
  expect(issuesNaming('src/pay/a.ts', own, tracked).map(m => `${m.n}:${m.how}`)).toEqual(['30:path'])
})

test('unlabelled issues are matched too, and kept apart by their empty structural list', () => {
  const m = issuesNaming('src/a.ts', [issue(40, ['src/a.ts'], { structural: [], priority: null })], ['src/a.ts'])
  expect(m).toEqual([{ n: 40, how: 'path', structural: [], priority: null }])
})

test("the session's goal names its issues as #N", () => {
  expect(goalIssues('Ship #1508 and close #1509 (see danwright32/claude-config#1510)')).toEqual([1508, 1509, 1510])
  expect(goalIssues('make it faster')).toEqual([])
})

test('the issue list is UNREAD when it cannot be parsed and TRUNCATED when it fills the limit, each its own outcome', () => {
  expect(issuesRead('not json')).toEqual({ state: 'unread', why: 'gh answered with something that is not an issue list' })
  expect(issuesRead('{"a":1}')).toEqual({ state: 'unread', why: 'gh answered with something that is not an issue list' })
  const rows = [{ number: 1, title: 't', body: 'b', labels: [{ name: 'tech-debt' }] }]
  expect(issuesRead(JSON.stringify(rows))).toEqual({ state: 'read', rows: [{ number: 1, title: 't', body: 'b', labels: ['tech-debt'] }] })
  const full = Array.from({ length: ISSUE_LIMIT }, (_, i) => ({ number: i + 1, title: '', body: '', labels: [] }))
  expect(issuesRead(JSON.stringify(full)).state).toBe('truncated')
})

// git log --numstat -M --format=%x1e%s, newest commit first.
const LOG = [
  '\x1efix: stop the crash in slack (#9)',
  '30\t5\tsrc/lib/{old => new}/slack.ts',
  '4\t0\tREADME.md',
  '\x1eAdd the stripe client',
  '100\t0\tsrc/lib/stripe.ts',
  '-\t-\tpublic/logo.png',
  '\x1eGrow slack before the move',
  '50\t10\tsrc/lib/old/slack.ts',
  '\x1eRename the whole file',
  '7\t2\tlegacy.ts => src/lib/stripe.ts',
  '\x1eFixes a bug in legacy',
  '9\t1\tlegacy.ts',
].join('\n')

test('growth is net lines per file with renames followed to the current name, binary rows skipped', () => {
  const g = parseNumstat(LOG)
  expect(g['src/lib/new/slack.ts']).toEqual({ net: 65, fixes: 1 })
  expect(g['src/lib/stripe.ts']).toEqual({ net: 113, fixes: 1 })
  expect(g['src/lib/old/slack.ts']).toBe(undefined)
  expect(g['legacy.ts']).toBe(undefined)
  expect(g['public/logo.png']).toBe(undefined)
  expect(g['README.md']).toEqual({ net: 4, fixes: 1 })
})

test('a fix is counted by its title alone, as a word (L801)', () => {
  const g = parseNumstat(['\x1eprefix the fixture names', '1\t0\ta.ts', '\x1eFixed the totals', '1\t0\ta.ts'].join('\n'))
  expect(g['a.ts']).toEqual({ net: 2, fixes: 1 })
})

test(`the growth bar: large files that grew past the minimum, the ${TOP_N} fastest growing (decision 6)`, () => {
  const growth: Record<string, { net: number; fixes: number }> = {}
  const sizes: Record<string, number> = {}
  for (let i = 0; i < 14; i++) {
    growth[`f${i}.ts`] = { net: 400 + i * 10, fixes: 0 }
    sizes[`f${i}.ts`] = 2000
  }
  growth['small.ts'] = { net: 5000, fixes: 0 }
  sizes['small.ts'] = 900
  growth['slow.ts'] = { net: 100, fixes: 0 }
  sizes['slow.ts'] = 9000
  const r = rank(growth, sizes)
  expect(r.top).toEqual(['f13.ts', 'f12.ts', 'f11.ts', 'f10.ts', 'f9.ts', 'f8.ts', 'f7.ts', 'f6.ts', 'f5.ts', 'f4.ts'])
  expect(r.facts['f13.ts']).toEqual({ net: 530, size: 2000, fixes: 0, rank: 1 })
  expect(r.facts['f0.ts']?.rank).toBe(14)
  expect(r.facts['small.ts']?.rank).toBe(null)
})

test('a quiet repo with tiny growth holds nothing by the bar (decision 6)', () => {
  expect(rank({ 'a.ts': { net: 12, fixes: 0 } }, { 'a.ts': 5000 }).top).toEqual([])
})

test('the ranking is keyed on the repository, origin head sha, the day and the rule version (L573)', () => {
  expect(rankingKey('o/r', 'abc', Date.UTC(2026, 9, 22, 23, 0))).toBe('o/r abc 2026-10-22 v2')
  expect(rankingKey('o/r', 'abc', Date.UTC(2026, 9, 23, 1, 0))).not.toBe(rankingKey('o/r', 'abc', Date.UTC(2026, 9, 22, 23, 0)))
})

test('judged: a structural issue naming the file would hold it; the issue the session works on is left out (decision 5)', () => {
  const m = [{ n: 4, how: 'path' as const, structural: ['tech-debt'], priority: 'p2' }]
  expect(judge({ matches: m, own: [], crosses: false })).toEqual({ decision: 'would_hold', why: ['issues'], shown: [4], excluded: [] })
  expect(judge({ matches: m, own: [4], crosses: false })).toEqual({ decision: 'quiet', why: [], shown: [], excluded: [4] })
})

test('judged: an unlabelled issue alone is quiet, the growth bar alone would hold', () => {
  const m = [{ n: 40, how: 'path' as const, structural: [], priority: null }]
  expect(judge({ matches: m, own: [], crosses: false })).toEqual({ decision: 'quiet', why: [], shown: [], excluded: [] })
  expect(judge({ matches: [], own: [], crosses: true })).toEqual({ decision: 'would_hold', why: ['growth'], shown: [], excluded: [] })
})

// The bar (#1509), set from the week's log on both Macs, 2026-10-23 to 11-02: the numbers and where
// each threshold lands are in docs/mods-design.md under the area check.
test('the bar is dated, and a repository without a bar of its own takes the default one', () => {
  expect(DEFAULT_BAR).toEqual({ set: '2026-11-02', sizeMin: 1500, growthMin: 300, topN: 10, folderMax: 2, holdPriorities: ['p0', 'p1', 'p2'] })
  expect(barFor('someone/anything')).toBe(DEFAULT_BAR)
  expect(BARS).toEqual({})
})

test('a bar of its own is found by repository name whatever the owner or case, and ranks by its own numbers', () => {
  const own: Bar = { ...DEFAULT_BAR, set: '2026-11-03', sizeMin: 100, growthMin: 10, topN: 1 }
  expect(barFor('Owner/Quiet', { quiet: own })).toBe(own)
  expect(barFor('other/quiet', { quiet: own })).toBe(own)
  const growth = { 'a.ts': { net: 50, fixes: 0 }, 'b.ts': { net: 40, fixes: 0 } }
  expect(rank(growth, { 'a.ts': 200, 'b.ts': 200 }, own).top).toEqual(['a.ts'])
  expect(rank(growth, { 'a.ts': 200, 'b.ts': 200 }).top).toEqual([])
  expect(sizeCandidates(growth, own)).toEqual(['a.ts', 'b.ts'])
  expect(sizeCandidates(growth)).toEqual([])
})

test('judged: only a p0 to p2 structural issue holds; a p3 or p4 one alone is quiet; one with no priority counts as p2', () => {
  const at = (n: number, priority: string | null) => ({ n, how: 'path' as const, structural: ['tech-debt'], priority })
  expect(judge({ matches: [at(1, 'p3'), at(2, 'p4')], own: [], crosses: false })).toEqual({ decision: 'quiet', why: [], shown: [], excluded: [] })
  expect(judge({ matches: [at(1, 'p3'), at(2, 'p1')], own: [], crosses: false })).toEqual({ decision: 'would_hold', why: ['issues'], shown: [2], excluded: [] })
  expect(judge({ matches: [at(3, null)], own: [], crosses: false })).toEqual({ decision: 'would_hold', why: ['issues'], shown: [3], excluded: [] })
  expect(judge({ matches: [at(1, 'p3')], own: [], crosses: true })).toEqual({ decision: 'would_hold', why: ['growth'], shown: [], excluded: [] })
  const lenient: Bar = { ...DEFAULT_BAR, holdPriorities: ['p0', 'p1', 'p2', 'p3'] }
  expect(judge({ matches: [at(1, 'p3')], own: [], crosses: false, bar: lenient }).shown).toEqual([1])
})

test('the folder fallback counts only when the folder has at most 2 issues naming its files', () => {
  expect(FOLDER_MAX).toBe(2)
  const tracked = ['src/pay/a.ts', 'src/pay/b.ts', 'src/pay/c.ts', 'src/pay/d.ts']
  const three = [issue(10, ['src/pay/b.ts']), issue(11, ['src/pay/c.ts']), issue(12, ['src/pay/d.ts'])]
  expect(issuesNaming('src/pay/a.ts', three, tracked)).toEqual([])
  expect(issuesNaming('src/pay/a.ts', three, tracked, 5).map(m => m.n)).toEqual([10, 11, 12])
})

test('the replay counts holds per session, a commit standing in for a session and its own issues left out', () => {
  const input: ReplayInput = {
    issues: [issue(1, ['src/a.ts']), issue(2, ['src/b.ts'], { structural: [] })],
    tracked: ['src/a.ts', 'src/b.ts', 'lib/c.ts'],
    days: { '2026-10-01': { growth: { 'lib/c.ts': { net: 900, fixes: 2 } }, sizes: { 'lib/c.ts': 4000 } } },
    sessions: [
      { id: 's1', day: '2026-10-01', own: [], files: ['src/a.ts', 'lib/c.ts', 'README.md'] },
      { id: 's2', day: '2026-10-01', own: [1], files: ['src/a.ts', 'src/b.ts'] },
      { id: 's3', day: '2026-10-01', own: [], files: ['docs/x.md'] },
    ],
  }
  const r = replay(input)
  expect(r.sessions).toEqual([
    { id: 's1', judged: 2, held: 2, holds: [{ path: 'src/a.ts', why: ['issues'] }, { path: 'lib/c.ts', why: ['growth'] }] },
    { id: 's2', judged: 2, held: 0, holds: [] },
    { id: 's3', judged: 0, held: 0, holds: [] },
  ])
  expect(r.summary).toEqual({ sessions: 3, judgedSessions: 2, withHold: 1, holds: 2, byIssues: 1, byGrowth: 1, fourOrMore: 0, histogram: { '0': 2, '2': 1 } })
})

test("a file's size is read from git grep -c, by its path at the default head, a colon in the path kept", () => {
  expect(parseLineCounts('origin/main:src/a.ts:1800\norigin/main:odd:name.ts:12\nnoise\n', 'origin/main')).toEqual({ 'src/a.ts': 1800, 'odd:name.ts': 12 })
})

test('only files that grew enough are sized', () => {
  expect(sizeCandidates({ 'a.ts': { net: GROWTH_MIN, fixes: 0 }, 'b.ts': { net: GROWTH_MIN - 1, fixes: 0 } })).toEqual(['a.ts'])
})

test('the cache keeps each issue with its labels read and the paths the shared reader found, none when it found none', () => {
  expect(toCached([{ number: 3, title: '', body: '', labels: ['refactor', 'priority-p0'] }, { number: 4, title: '', body: '', labels: [] }], { '3': ['a.ts'] })).toEqual([
    { n: 3, structural: ['refactor'], priority: 'p0', refs: ['a.ts'] },
    { n: 4, structural: [], priority: null, refs: [] },
  ])
})

// ---- The hold (#1509): what a held edit shows, and what a decision must carry ----

const HELD: Held = {
  id: 'toolu_1', tool: 'Edit', repo: 'dan/app', main: '/w/app', rel: 'src/lib/slack.ts', agent: null, at: 0,
  why: ['issues'],
  shown: [{ n: 41, how: 'path', structural: ['tech-debt'], priority: 'p2' }, { n: 57, how: 'suffix', structural: ['refactor'], priority: null }],
  issues: { state: 'read' },
  growth: { net: 820, size: 2400, fixes: 3, rank: 2, crosses: true },
}
const GROWTH_ONLY: Held = { ...HELD, why: ['growth'], shown: [] }

test('a proceed reason must start with a word, so a bracket, a quote or a dash standing alone never reads as a reason (L675)', () => {
  for (const r of ['<why this change does not add to the problem>', '"', '-- adds nothing', '...', '  ', '(see above)', '123 lines only'])
    expect(reasonProblem(r)).toBeDefined()
})

test('a proceed reason that is a placeholder or too short to say anything is refused, by name', () => {
  for (const r of ['n/a', 'none', 'TBD', 'ok', 'fine', 'because', 'no reason', 'small change']) expect(reasonProblem(r)).toBeDefined()
  expect(reasonProblem(undefined)).toContain('reason')
  expect(reasonProblem(42)).toContain('reason')
  expect(reasonProblem('Only renames one local variable inside formatDate')).toBeUndefined()
})

test('a decision is one of three, and proceed is refused without a real reason', () => {
  expect(decideProblem({ decision: 'skip' }, HELD)).toContain('proceed')
  expect(decideProblem({ decision: 'proceed', reason: 'ok' }, HELD)).toBeDefined()
  expect(decideProblem({ decision: 'proceed', reason: 'Only renames one local variable inside formatDate' }, HELD)).toBeUndefined()
  expect(decideProblem({ decision: 'restructure' }, HELD)).toBeUndefined()
})

test('fold names an issue the hold showed, never another, and a file held for growth alone has none to fold', () => {
  expect(decideProblem({ decision: 'fold', issue: 41 }, HELD)).toBeUndefined()
  expect(decideProblem({ decision: 'fold', issue: 57 }, HELD)).toBeUndefined()
  expect(decideProblem({ decision: 'fold', issue: 99 }, HELD)).toContain('#41')
  expect(decideProblem({ decision: 'fold' }, HELD)).toContain('#41')
  expect(decideProblem({ decision: 'fold', issue: '41' }, HELD)).toContain('#41')
  expect(decideProblem({ decision: 'fold', issue: 41 }, GROWTH_ONLY)).toContain('growth')
})

test('the card names the file, each issue with its priority, a missing label read as p2, and growth as rough', () => {
  const c = holdCard(HELD)
  expect(c.reason).toContain('src/lib/slack.ts')
  expect(c.reason).toContain('#41 (p2, tech-debt)')
  expect(c.reason).toContain('#57 (p2, refactor)')
  expect(c.note).toMatch(/^Rough: grew 820 lines net in 90 days/)
  expect(holdCard(GROWTH_ONLY).reason).toContain('fastest growing')
})

test('the card says when the issues could not be read, with why, and that growth alone decided (decision 12)', () => {
  const c = holdCard({ ...GROWTH_ONLY, issues: { state: 'unread', why: 'not read within 7 seconds' } })
  expect(c.reason).toContain('not read within 7 seconds')
  expect(c.reason).toContain('growth')
})

test("the refusal names the call to decide under and every way out; a subagent's restructure goes to the main session", () => {
  const main = holdRefusal(HELD)
  expect(main).toContain(DECIDE_TOOL)
  expect(main).toContain('"call": "toolu_1"')
  for (const w of ['proceed', 'fold', 'restructure', '#41', '#57']) expect(main).toContain(w)
  const agent = holdRefusal({ ...HELD, agent: 'ag1' })
  expect(agent).toContain('main session')
  expect(holdRefusal(GROWTH_ONLY)).not.toContain('"fold"')
})

test("the restructure question is Dan's three answers, Fold in only where an issue was shown", () => {
  const q = restructureQuestion(HELD)
  expect(q.question).toContain('src/lib/slack.ts')
  expect(q.options.map(o => o.label)).toEqual([...ANSWERS])
  expect(restructureQuestion(GROWTH_ONLY).options.map(o => o.label)).toEqual(['Restructure first', 'Proceed anyway'])
  expect(ASK_SOURCE).toBe('area-check')
})

test("asleep, one note per issue shown, with the repo, the issue and the question, as bedtime reads them", () => {
  const notes = sleepNotes(HELD)
  expect(notes.length).toBe(2)
  expect(notes[0]).toMatchObject({ kind: 'question', repo: 'dan/app', issue: 41 })
  expect(notes[1]).toMatchObject({ kind: 'question', repo: 'dan/app', issue: 57 })
  expect(String(notes[0]?.text)).toContain('src/lib/slack.ts')
  expect(notes[0]?.options).toEqual([...ANSWERS])
  // Held for growth alone there is no issue to post into: one note for the morning report.
  const g = sleepNotes(GROWTH_ONLY)
  expect(g.length).toBe(1)
  expect(g[0]?.issue).toBeUndefined()
})

test("Dan's answer stands for a week and for the same issues, so he is not asked again; new issues ask again", () => {
  const q = { state: 'answered' as const, answer: 'Proceed anyway', at: 1_000, issues: [57, 41] }
  expect(answerStands(q, [41, 57], 1_000 + ANSWER_MS - 1)).toBe(true)
  expect(answerStands(q, [41, 57], 1_000 + ANSWER_MS)).toBe(false)
  expect(answerStands(q, [41, 57, 60], 2_000)).toBe(false)
  expect(answerStands({ state: 'pending', at: 1_000, issues: [41], session: 's', call: 'c', agent: null }, [41], 2_000)).toBe(false)
  expect(answerStands(undefined, [41], 2_000)).toBe(false)
})

test('a question is kept under a fixed length key, so a held command naming a long word can still be decided (#2246)', async () => {
  // The SHA-256 of "dan/app\nsrc/a.ts", measured with shasum rather than with the code under test.
  expect(await questionKey('dan/app', 'src/a.ts')).toBe('question:4a58b19b28d1b3e1b5d8ac84dac32deaf18e46cfa1e6d7b5772f0531fd6c788d')
  expect(await questionKey('dan/app', 'src/a.ts')).not.toBe(await questionKey('dan/app', 'src/b.ts'))
  expect(await questionKey('dan/app', 'src/a.ts')).not.toBe(await questionKey('dan/other', 'src/a.ts'))
  // A word of a thousand characters gives a key of the same 73, well under the store's 256.
  expect((await questionKey('dan/app', 'x'.repeat(1000))).length).toBe(73)
})

test('the sweep drops issue lists unread for a week and answers past their week, and keeps a pending question', () => {
  const now = 100 * SWEEP_MS
  const keys = sweepKeys([
    ['issues:dan/old', { at: now - SWEEP_MS }],
    ['issues:dan/new', { at: now - SWEEP_MS + 1 }],
    ['issues:dan/bad', 'not a record'],
    ['question:dan/app\na.ts', { state: 'answered', at: now - ANSWER_MS, issues: [] }],
    ['question:dan/app\nb.ts', { state: 'pending', at: 0, issues: [] }],
    ['other', { at: 0 }],
  ], now)
  expect(keys.sort()).toEqual(['issues:dan/bad', 'issues:dan/old', 'question:dan/app\na.ts'])
})

// #2142: a file written by a shell command, read through mod-kit's one reader ($.modkit.writes).
// Each fixture is that reader's own answer, measured on 2026-11-03 with cwd /w/app (L48).
const NONE = { files: [], changes: [], unnamed: [] }

test('a shell write is judged by every file it names: a redirect, an in place edit, an emptying, a git write, a script argument, an inline target', () => {
  // `sed -i '' 's/a/b/' src/lib/slack.ts` and `: > src/big.ts`
  expect(shellTargets({ ...NONE, files: [{ word: 'src/lib/slack.ts', path: '/w/app/src/lib/slack.ts', edits: true }] })).toEqual([{ word: 'src/lib/slack.ts', path: '/w/app/src/lib/slack.ts' }])
  // `truncate -s 0 src/big.ts`
  expect(shellTargets({ ...NONE, changes: [{ word: 'src/big.ts', path: '/w/app/src/big.ts', does: 'truncate' }] })).toEqual([{ word: 'src/big.ts', path: '/w/app/src/big.ts' }])
  // `git checkout -- src/big.ts`: git marks every pathspec as reaching a whole folder, as it may.
  expect(shellTargets({ ...NONE, byGit: [{ word: 'src/big.ts', path: '/w/app/src/big.ts', does: 'write', tree: true, from: '' }] })).toEqual([{ word: 'src/big.ts', path: '/w/app/src/big.ts', tree: true }])
  // `python3 gen.py src/big.ts`
  expect(shellTargets({ ...NONE, runs: [{ what: 'a python3 script', script: 'gen.py', path: '/w/app/gen.py', args: [{ word: 'src/big.ts', path: '/w/app/src/big.ts' }] }] })).toEqual([{ word: 'src/big.ts', path: '/w/app/src/big.ts', runs: [{ what: 'a python3 script', path: '/w/app/gen.py' }] }])
  // `python3 -c "open('src/lib/slack.ts','w').write('x')"`
  expect(shellTargets({ ...NONE, unnamed: [{ what: 'an inline python3 script', words: ['python3', '-c', '...'], inputs: [], targets: ['/w/app/src/lib/slack.ts'], folder: '/w/app' }] })).toEqual([{ word: '/w/app/src/lib/slack.ts', path: '/w/app/src/lib/slack.ts' }])
})

// #2426 lessons review: one path reached more than once keeps every script it was handed to, and a
// route into it that is no script ends the exemption, so the folder is judged as any write would be.
const SCAN_RUN = { what: 'a bash script file', script: 'scan.sh', path: '/w/app/scan.sh', args: [{ word: 'src/', path: '/w/app/src' }] }
const REWRITE_RUN = { what: 'a python3 script file', script: 'rewrite.py', path: '/w/app/rewrite.py', args: [{ word: 'src/', path: '/w/app/src' }] }

test('a path handed to two scripts keeps both, in either order, and the same script twice once (#2426 lessons review)', () => {
  const scan = { what: 'a bash script file', path: '/w/app/scan.sh' }
  const rewrite = { what: 'a python3 script file', path: '/w/app/rewrite.py' }
  // `bash scan.sh src/ && python3 rewrite.py src/`, and the other order.
  expect(shellTargets({ ...NONE, runs: [SCAN_RUN, REWRITE_RUN] })).toEqual([{ word: 'src/', path: '/w/app/src', runs: [scan, rewrite] }])
  expect(shellTargets({ ...NONE, runs: [REWRITE_RUN, SCAN_RUN] })).toEqual([{ word: 'src/', path: '/w/app/src', runs: [rewrite, scan] }])
  // `bash scan.sh src/ && bash scan.sh ./src`
  expect(shellTargets({ ...NONE, runs: [SCAN_RUN, { ...SCAN_RUN, args: [{ word: './src', path: '/w/app/src' }] }] })).toEqual([{ word: 'src/', path: '/w/app/src', runs: [scan] }])
})

test('a path written twice keeps the reach of the write reaching its whole folder, whichever comes first (#2426 lessons review)', () => {
  // `echo x > src && find src -exec sed -i '' 's/a/b/' {} +`, as two writes of one path.
  expect(shellTargets({ ...NONE, files: [{ word: 'src', path: '/w/app/src' }, { word: 'src', path: '/w/app/src', tree: true }] })).toEqual([{ word: 'src', path: '/w/app/src', tree: true }])
  expect(shellTargets({ ...NONE, files: [{ word: 'src', path: '/w/app/src', tree: true }, { word: 'src', path: '/w/app/src' }] })).toEqual([{ word: 'src', path: '/w/app/src', tree: true }])
})

test('a removal, a stamp, a new folder or a mode change adds no lines, so it is not judged; nor is a command that writes nothing', () => {
  for (const does of ['remove', 'touch', 'folder', 'mode'] as const) expect(shellTargets({ ...NONE, changes: [{ word: 'src/big.ts', path: '/w/app/src/big.ts', does }] })).toEqual([])
  expect(shellTargets({ ...NONE, byGit: [{ word: 'src/big.ts', path: '/w/app/src/big.ts', does: 'remove' }] })).toEqual([])
  // `npm test`, `git commit -F /tmp/msg.txt`
  expect(shellTargets(NONE)).toEqual([])
})

test('a shell write whose file cannot be named is unread, with why; a name that can only be no source file is left out', () => {
  // `echo hi > "$OUT/big.ts"`
  const [built] = shellTargets({ ...NONE, files: [{ word: '$OUT/big.ts' }] })
  expect(built).toMatchObject({ word: '$OUT/big.ts' })
  expect((built as { unread: string }).unread).toContain('$OUT/big.ts')
  // `perl -pi -e 's/a/b/' src/*.ts`
  expect(shellTargets({ ...NONE, files: [{ word: 'src/*.ts', folder: '/w/app/src', edits: true }] })[0]).toHaveProperty('unread')
  // `git apply /tmp/p.patch`, and a node script handed its file name it builds itself
  expect((shellTargets({ ...NONE, unnamed: [{ what: 'a patch', words: ['git', 'apply', '/tmp/p.patch'], inputs: ['/tmp/p.patch'] }] })[0] as { unread: string }).unread).toContain('a patch')
  expect(shellTargets({ ...NONE, unnamed: [{ what: 'an inline node script', words: ['node', '-e', '...', 'src/big.ts'], inputs: [], folder: '/w/app' }] })[0]).toHaveProperty('unread')
  // A git pathspec matched across folders, and a script handed a pattern.
  expect(shellTargets({ ...NONE, byGit: [{ word: ':/big.ts', does: 'write' }] })[0]).toHaveProperty('unread')
  expect(shellTargets({ ...NONE, runs: [{ what: 'a python3 script', script: 'gen.py', args: [{ word: 'src/*.ts', folder: '/w/app/src' }] }] })[0]).toHaveProperty('unread')
  // `echo hi > "$OUT/log.txt"`: whatever $OUT is, a .txt file is never judged.
  expect(shellTargets({ ...NONE, files: [{ word: '$OUT/log.txt' }] })).toEqual([])
  expect(shellTargets({ ...NONE, files: [{ word: 'notes/*.md', folder: '/w/app/notes' }] })).toEqual([])
})

// #2254: `bash ~/.claude/hooks/lib/issue-spool.sh note . "<finding>" "<who>"`, as mod-kit's reader
// answers it with cwd /w/app and home /Users/<name> (measured 2026-11-04): the finding, holding $PWD and
// *.ts, has no path, so it was judged a file built as the command runs.
const FINDING = { word: 'reads $PWD and every *.ts file it holds, so why?' }
const noteRun = (what: string, path: string, verb = 'note') => ({
  what,
  script: '~/.claude/hooks/lib/issue-spool.sh',
  path,
  args: [{ word: verb, path: `/w/app/${verb}` }, { word: '.', path: '/w/app' }, FINDING, { word: 'builder 2254', path: '/w/app/builder 2254' }],
})
const SPOOL = `${'/Users'}/dan/.claude/hooks/lib/issue-spool.sh`

test("a findings note to the installed spool helper writes no file of the repository, so its words are not judged (#2254)", () => {
  expect(shellTargets({ ...NONE, runs: [noteRun('a bash script file', SPOOL)] }, `${'/Users'}/dan`)).toEqual([])
  // `~/.claude/hooks/lib/issue-spool.sh note ...`, run directly.
  expect(shellTargets({ ...NONE, runs: [noteRun('a script file run directly', SPOOL)] }, `${'/Users'}/dan`)).toEqual([])
  // Anything else in the same command is still judged: `<note> && sed -i '' 's/a/b/' src/lib/slack.ts`.
  expect(shellTargets({ ...NONE, files: [{ word: 'src/lib/slack.ts', path: '/w/app/src/lib/slack.ts', edits: true }], runs: [noteRun('a bash script file', SPOOL)] }, `${'/Users'}/dan`)).toEqual([{ word: 'src/lib/slack.ts', path: '/w/app/src/lib/slack.ts' }])
})

test('only the installed helper, only its note, and only with a home known: every other run is judged as before (#2254)', () => {
  const unread = (t: ShellTarget[]) => t.filter(x => 'unread' in x).map(x => x.word)
  // No home given: nothing is exempt.
  expect(unread(shellTargets({ ...NONE, runs: [noteRun('a bash script file', SPOOL)] }))).toEqual([FINDING.word])
  // A copy of the helper inside a checkout, which may be any script.
  expect(unread(shellTargets({ ...NONE, runs: [noteRun('a bash script file', '/w/app/payload/hooks/lib/issue-spool.sh')] }, `${'/Users'}/dan`))).toEqual([FINDING.word])
  // Another subcommand of the installed helper.
  expect(unread(shellTargets({ ...NONE, runs: [noteRun('a bash script file', SPOOL, 'append')] }, `${'/Users'}/dan`))).toEqual([FINDING.word])
  // The helper handed to another interpreter.
  expect(unread(shellTargets({ ...NONE, runs: [noteRun('a python3 script', SPOOL)] }, `${'/Users'}/dan`))).toEqual([FINDING.word])
})

// #2636: `bash ~/.claude/hooks/lib/issue-spool.sh clear <project> <transcript> <stamp>`, the end of turn
// review's clear line, as mod-kit's reader answers it with cwd /w/app (measured 2026-11-10).
const clearRun = (path: string, verb = 'clear', what = 'a bash script file') => ({
  what,
  script: '~/.claude/hooks/lib/issue-spool.sh',
  path,
  args: [{ word: verb, path: `/w/app/${verb}` }, { word: '/w/app', path: '/w/app' }, { word: '/w/app/s1.jsonl', path: '/w/app/s1.jsonl' }],
})

test("the project folder the installed spool helper reads a key from is no write, and only that argument (#2636)", () => {
  const words = (t: ShellTarget[]) => t.map(x => x.word)
  for (const verb of SPOOL_KEY_COMMANDS.filter(v => v !== 'note')) {
    expect(words(shellTargets({ ...NONE, runs: [clearRun(SPOOL, verb)] }, `${'/Users'}/dan`))).toEqual(['clear', '/w/app/s1.jsonl'].map(w => (w === 'clear' ? verb : w)))
  }
  expect(words(shellTargets({ ...NONE, runs: [clearRun(SPOOL, 'clear', 'a script file run directly')] }, `${'/Users'}/dan`))).toEqual(['clear', '/w/app/s1.jsonl'])
  // A subcommand handed a folder it may change, a copy in a checkout, another interpreter, no home: judged as before.
  expect(words(shellTargets({ ...NONE, runs: [clearRun(SPOOL, 'sweep-stamps')] }, `${'/Users'}/dan`))).toEqual(['sweep-stamps', '/w/app', '/w/app/s1.jsonl'])
  expect(words(shellTargets({ ...NONE, runs: [clearRun('/w/app/payload/hooks/lib/issue-spool.sh')] }, `${'/Users'}/dan`))).toEqual(['clear', '/w/app', '/w/app/s1.jsonl'])
  expect(words(shellTargets({ ...NONE, runs: [clearRun(SPOOL, 'clear', 'a python3 script file')] }, `${'/Users'}/dan`))).toEqual(['clear', '/w/app', '/w/app/s1.jsonl'])
  expect(words(shellTargets({ ...NONE, runs: [clearRun(SPOOL)] }))).toEqual(['clear', '/w/app', '/w/app/s1.jsonl'])
})

// #2255: `python3 probe.py 'src/*.ts'`, as mod-kit's reader answers it with cwd /w/app (measured
// 2026-11-05): a pattern whose every pattern character is quoted, which the shell matched against no file.
const QUOTED = { word: 'src/*.ts', folder: '/w/app/src', quoted: true as const }
const probe = (args: object[], tool?: true) => ({ ...NONE, runs: [{ what: 'a python3 script file', script: 'probe.py', path: '/w/app/probe.py', ...(tool ? { tool } : {}), args }] }) as Parameters<typeof shellTargets>[0]

test('a quoted pattern handed to a script file is judged as the one file its characters name (#2255)', () => {
  expect(shellTargets(probe([QUOTED]))).toEqual([{ word: 'src/*.ts', path: '/w/app/src/*.ts' }])
  // Prose holding a wildcard and a question mark, matched in the folder the command runs in.
  expect(shellTargets(probe([{ word: 'every *.ts file, why?', folder: '/w/app', quoted: true }]))).toEqual([{ word: 'every *.ts file, why?', path: '/w/app/every *.ts file, why?' }])
  // Anything else the command writes is judged beside it: `python3 probe.py 'src/*.ts' > src/big.ts`.
  expect(shellTargets({ ...probe([QUOTED]), files: [{ word: 'src/big.ts', path: '/w/app/src/big.ts' }] })).toEqual([{ word: 'src/big.ts', path: '/w/app/src/big.ts' }, { word: 'src/*.ts', path: '/w/app/src/*.ts' }])
  // `for t in "*push*"; do python3 probe.py "$t"; done`, as mod-kit gives a loop's quoted term since #2527.
  expect(shellTargets(probe([{ word: '*push*', folder: '/w/app', quoted: true }]))).toEqual([{ word: '*push*', path: '/w/app/*push*' }])
})

test('a pattern the shell or a tool may expand, a group, and one reaching across folders stay unread (#2255)', () => {
  const unread = (t: ShellTarget[]) => t.filter(x => 'unread' in x).map(x => x.word)
  // Unquoted: the shell matches it against the folder's files.
  expect(unread(shellTargets(probe([{ word: 'src/*.ts', folder: '/w/app/src' }])))).toEqual(['src/*.ts'])
  // Handed to a tool, which expands its own operands (#1815).
  expect(unread(shellTargets(probe([QUOTED], true)))).toEqual(['src/*.ts'])
  // A group, and a pattern in a folder part, whose one name the folder does not give.
  expect(unread(shellTargets(probe([{ word: '{a,b}.ts', folder: '/w/app', quoted: true }])))).toEqual(['{a,b}.ts'])
  expect(unread(shellTargets(probe([{ word: 'src/*/big.ts', folder: '/w/app/src', quoted: true }])))).toEqual(['src/*/big.ts'])
  // A value filled in as the command runs: `python3 probe.py "$OUT/*.ts"`.
  expect(unread(shellTargets(probe([{ word: '$OUT/*.ts' }])))).toEqual(['$OUT/*.ts'])
})

test('a repository could hold a file only when something there would: a fast growing file, or a structural issue at a held priority naming a file', () => {
  const issue = (n: number, priority: string | null, structural = ['tech-debt'], refs = ['src/a.ts']) => ({ n, structural, priority, refs })
  expect(couldHold({ issues: [], own: [], top: [] })).toBe(false)
  expect(couldHold({ issues: [], own: [], top: ['src/big.ts'] })).toBe(true)
  expect(couldHold({ issues: [issue(1, 'p1')], own: [], top: [] })).toBe(true)
  expect(couldHold({ issues: [issue(1, null)], own: [], top: [] })).toBe(true)
  // A p3 issue, an unlabelled one, the session's own, and one naming no file can hold nothing.
  expect(couldHold({ issues: [issue(1, 'p3'), issue(2, 'p1', []), issue(3, 'p1'), issue(4, 'p0', ['refactor'], [])], own: [3], top: [] })).toBe(false)
})

test("an unchanged resend is one key, and another command another, so a decided command is not held again", async () => {
  expect(await shellKey('python3 gen.py')).toBe(await shellKey('python3 gen.py'))
  expect(await shellKey('python3 gen.py')).not.toBe(await shellKey('python3 gen.py x'))
  expect((await shellKey('python3 gen.py')).startsWith('shell:')).toBe(true)
})

// The key the area check first used, a 32 bit FNV-1a hash of the command (#2142 lessons review).
const fnv32 = (s: string) => {
  let h = 0x811c9dc5
  for (let i = 0; i < s.length; i++) h = Math.imul(h ^ s.charCodeAt(i), 0x01000193) >>> 0
  return h
}
// Two commands of one shape found to share that hash, by a search over the number in the name.
const TWIN_A = 'echo hi > "$OUT/a132789.ts"'
const TWIN_B = 'echo hi > "$OUT/a729192.ts"'

test('two different commands never share a key, even two a 32 bit hash of the command could not tell apart', async () => {
  expect(fnv32(TWIN_A)).toBe(fnv32(TWIN_B))
  expect(await shellKey(TWIN_A)).not.toBe(await shellKey(TWIN_B))
  // Keyed on the whole command: a full SHA-256 of its text, 64 hex digits.
  expect(await shellKey(TWIN_A)).toMatch(/^shell:[0-9a-f]{64}$/)
})

test('a tree write is judged by every tracked file under its folder that the area check could hold, and by nothing outside it', () => {
  const tracked = ['src/big.ts', 'src/lib/slack.ts', 'src/lib/util.ts', 'src/pay/stripe.ts', 'src/lib/notes.md', 'docs/x.md', 'lib/other.ts']
  const issues = [
    { n: 41, structural: ['tech-debt'], priority: 'p2', refs: ['lib/slack.ts'] },
    // An issue that is no structural one holds nothing, so it names no file here.
    { n: 7, structural: [], priority: 'p1', refs: ['src/pay/stripe.ts'] },
  ]
  // The file the issue names, the source file in its folder (the folder match), the fast growing file.
  expect(heldUnder('src', { tracked, top: ['src/big.ts'], issues })).toEqual(['src/big.ts', 'src/lib/slack.ts', 'src/lib/util.ts'])
  expect(heldUnder('src/lib', { tracked, top: ['src/big.ts'], issues })).toEqual(['src/lib/slack.ts', 'src/lib/util.ts'])
  // The whole checkout, and a folder whose name only begins like another's.
  expect(heldUnder('', { tracked, top: [], issues })).toEqual(['src/lib/slack.ts', 'src/lib/util.ts'])
  expect(heldUnder('src/li', { tracked, top: [], issues })).toEqual([])
  // A folder nothing could hold under, and a file (no tracked file sits below a file).
  expect(heldUnder('src/pay', { tracked, top: ['src/big.ts'], issues })).toEqual([])
  expect(heldUnder('src/lib/slack.ts', { tracked, top: [], issues })).toEqual([])
})

const SHELL: Held = { ...HELD, tool: 'Bash' }
const UNREAD: Held = { ...GROWTH_ONLY, tool: 'Bash', rel: '$OUT/big.ts', why: [], growth: { unread: 'not judged' }, unread: { why: 'its file is built from $OUT, which cannot be read', key: 'shell:1' } }

test("a held Bash command is named as a command that writes the file, and is sent again as a command", () => {
  const r = holdRefusal(SHELL)
  expect(r).toContain('Bash command')
  expect(r).toContain('src/lib/slack.ts')
  expect(r).toContain('Then send the Bash command again, unchanged.')
  expect(r).not.toContain('Before editing it')
})

// #3856: a brief may keep a hold on a command for the main session, and the decide tool takes a
// decision only from the agent the call was held for, so the agent is told what to hand over.
// #4339: the hold is the agent's own by default, so it is told so before the exception.
const HAND_BACK = ' This hold is not a refusal, and it is yours to decide unless your brief keeps holds on commands for the main session. If it does, neither decide this one nor send the command another way: stop and hand back to the main session the command as you sent it, the id of this call (toolu_1) and the reason above. The main session can read what the command runs, then run it itself and decide the hold on its own call, or tell you that this one is yours to decide.'

test("a subagent's held command ends with what to hand back to the main session when it may not decide, naming the call's id (#3856)", () => {
  for (const h of [SHELL, UNREAD, LISTED]) {
    const mine = holdRefusal(h)
    const agents = holdRefusal({ ...h, agent: 'ag1' })
    expect(mine).not.toContain('hand back')
    expect(agents.endsWith(`Then send the Bash command again, unchanged.${HAND_BACK}`)).toBe(true)
    expect(handBack({ ...h, agent: 'ag1' })).toBe(HAND_BACK)
    expect(handBack(h)).toBe('')
  }
})

test("a subagent's held edit, which is its own to decide, says nothing of handing back (#3856)", () => {
  expect(handBack({ ...HELD, agent: 'ag1' })).toBe('')
  expect(holdRefusal({ ...HELD, agent: 'ag1' })).not.toContain('hand back')
  expect(holdRefusal({ ...HELD, agent: 'ag1' }).endsWith('Then send the Edit again, unchanged.')).toBe(true)
})

test('a command whose file cannot be read is held saying so, and with no issue listed can only proceed: there is no file to fold into or restructure', () => {
  const card = holdCard(UNREAD)
  expect(card.reason).toContain('cannot be read')
  expect(card.reason).toContain('$OUT')
  expect(card.safeWay).toContain('Edit or Write')
  const r = holdRefusal(UNREAD)
  expect(r).toContain('"decision": "proceed"')
  expect(r).not.toContain('"decision": "restructure"')
  expect(r).not.toContain('"decision": "fold"')
  expect(r).toContain('Edit or Write')
  expect(decideProblem({ decision: 'restructure' }, UNREAD)).toContain('Edit or Write')
  expect(decideProblem({ decision: 'fold', issue: 41 }, UNREAD)).toContain('cannot be read')
  expect(decideProblem({ decision: 'proceed', reason: 'This command only regenerates the build log, which no issue names.' }, UNREAD)).toBeUndefined()
})

// #2706: a command whose files cannot be named lists the repository's open structural issues that
// name files, and may be decided as a fold into one of them; any other issue is refused.
const LISTED: Held = { ...UNREAD, shown: [{ n: 41, how: 'repo', structural: ['tech-debt'], priority: 'p2' }, { n: 57, how: 'repo', structural: ['refactor'], priority: 'p3' }] }

test('a command whose file cannot be read may fold into an open structural issue the hold listed, and into no other (#2706)', () => {
  expect(decideProblem({ decision: 'fold', issue: 41 }, LISTED)).toBeUndefined()
  expect(decideProblem({ decision: 'fold', issue: 57 }, LISTED)).toBeUndefined()
  expect(decideProblem({ decision: 'fold', issue: 42 }, LISTED)).toContain('#41, #57')
  expect(decideProblem({ decision: 'fold', issue: '41' }, LISTED)).toContain('as a number')
  // Still no file to restructure, and nothing listed means nothing to fold into.
  expect(decideProblem({ decision: 'restructure' }, LISTED)).toContain('Edit or Write')
  expect(decideProblem({ decision: 'fold', issue: 41 }, UNREAD)).toContain('cannot be read')
  const r = holdRefusal(LISTED)
  expect(r).toContain('"decision": "fold", "issue": <one of #41, #57>')
  expect(r).toContain('"decision": "proceed"')
  expect(r).not.toContain('"decision": "restructure"')
  expect(r).toContain('Edit or Write')
  expect(r).toContain('Then send the Bash command again, unchanged.')
})

// The two messages a person reads name the fold the hold offers Claude (#2706 wording, Dan's
// choice 2026-11-11), in the hold's words; with nothing listed each says what it always did.
test('refusing restructure for a command whose file cannot be read names the fold into a listed issue (#2706)', () => {
  const r = decideProblem({ decision: 'restructure' }, LISTED)
  expect(r).toContain('no file to restructure')
  expect(r).toContain('fold the structural fix for one of #41, #57 into this work')
  expect(r).toContain('Edit or Write')
  expect(r).not.toContain('no file to fold')
  const none = decideProblem({ decision: 'restructure' }, UNREAD)
  expect(none).toBe('This command writes a file whose name cannot be read, so there is no file to fold a fix into or restructure: proceed with a reason, or make the change with Edit or Write, which the area check can judge.')
})

test('the card for a command whose file cannot be read names the fold into a listed issue (#2706)', () => {
  const card = holdCard(LISTED)
  expect(card.reason).toBe(holdCard(UNREAD).reason)
  expect(card.safeWay).toBe('Claude proceeds with a reason, folds the structural fix for one of #41, #57 into this work, or makes the change with Edit or Write, which the area check can judge.')
  expect(holdCard(UNREAD).safeWay).toBe('Claude proceeds with a reason, or makes the change with Edit or Write, which the area check can judge.')
})

// #3550: a word the command only hands to a script. Every sentence about it says it was handed on and
// that whether anything is written there cannot be read, never that the command writes it, and names
// the way through that fits: one file by its full path. A hold kept from before the change,
// with no such mark, reads as it did.
const HANDED: Held = { ...UNREAD, rel: '$PWD/hooks', unread: { why: 'a bash script file is handed $PWD/hooks, built as the command runs', key: 'shell:2', handed: { to: 'A bash script file is', why: HANDED_BUILT } } }

test('a hold on a word only handed to a script says so in the refusal, the card and the refused decision, and one without the mark reads as before (#3550)', () => {
  const lead = 'A bash script file is handed $PWD/hooks, and whether anything is written there cannot be read (the word is built as the command runs), and dan/app has files the area check would hold.'
  expect(holdCard(HANDED)).toEqual({ reason: lead, safeWay: 'Claude proceeds with a reason, or hands it one file by its full path, which the area check can judge.' })
  expect(holdRefusal(HANDED)).toBe(`The area check held this Bash command. ${lead} Decide: call ${DECIDE_TOOL} with {"call": "${HANDED.id}", "decision": "proceed", "reason": "<why this change does not add to the problem>"} when it does not, or hand it one file by its full path, which the area check can judge. Then send the Bash command again, unchanged.`)
  expect(decideProblem({ decision: 'restructure' }, HANDED)).toBe('Whether a file is written cannot be read, so there is no file to fold a fix into or restructure: proceed with a reason, or hand the script one file by its full path, which the area check can judge.')
  const listed: Held = { ...HANDED, shown: LISTED.shown }
  expect(holdCard(listed).safeWay).toBe('Claude proceeds with a reason, folds the structural fix for one of #41, #57 into this work, or hands it one file by its full path, which the area check can judge.')
  expect(decideProblem({ decision: 'restructure' }, listed)).toBe('Whether a file is written cannot be read, so there is no file to restructure: proceed with a reason, fold the structural fix for one of #41, #57 into this work, or hand the script one file by its full path, which the area check can judge.')
  // What may be decided is what it was: proceed with a reason, a fold into a listed issue, nothing else.
  for (const h of [HANDED, listed]) {
    const same: Held = { ...h, unread: { why: h.unread?.why ?? '', key: 'shell:2' } }
    for (const input of [{ decision: 'proceed', reason: 'This command only reads the hooks folder it is handed.' }, { decision: 'proceed' }, { decision: 'fold', issue: 41 }, { decision: 'fold', issue: 9 }, { decision: 'restructure' }]) {
      expect([input, decideProblem(input, h) === undefined]).toEqual([input, decideProblem(input, same) === undefined])
    }
  }
  expect(holdRefusal({ ...HANDED, unread: { why: HANDED.unread?.why ?? '', key: 'shell:2' } })).toContain('The area check held this Bash command, which writes $PWD/hooks. This command writes a file whose name cannot be read before it runs (a bash script file is handed $PWD/hooks, built as the command runs)')
})

test("the hold's sentence opens with the one script as mod-kit names its kind, or with however many scripts there are (#3550)", () => {
  expect(handedTo([{ what: 'a bash script file', path: '/w/app/a.sh' }])).toBe('A bash script file is')
  expect(handedTo([{ what: 'a bash script file', path: '/w/app/a.sh' }, { what: 'a bash script file', path: '/w/app/b.sh' }])).toBe('2 scripts are')
  expect(handedTo([{ what: 'a bash script file', path: '/w/app/a.sh' }, { what: 'a python3 script file', path: '/w/app/b.py' }, { what: 'a script file run directly', path: '/w/app/c' }])).toBe('3 scripts are')
})

// The words that replace the misleading ones are never longer than they were (#3550): for every way a
// handed word is held, the shortest words a command can hold (`.`, `$X`), and every kind of script
// mod-kit names, the longest it names included. Each pair is the hold as it is now and the same hold
// without the mark, carrying the reason the hook gave it before, as origin/main worded it.
test('the hold on a handed word is never longer than the hold it replaces, for the shortest words and every kind of script (#3550)', () => {
  const under = '26 files under it could be held, more than the 25 the area check judges one by one (among them a.ts, b.ts, c.ts)'
  const stat = "EACCES: permission denied, stat '/w/app/x'"
  const longer: string[] = []
  for (const kind of ['a bash script file', 'a python3 script file', 'a node script file', 'a script file run directly', 2, 12]) {
    for (const word of ['.', 'x', '$X', '$PWD/payload/hooks', '/w/app']) {
      // A word handed to several scripts was said, before, to be handed to the first of them.
      const first = typeof kind === 'number' ? 'a bash script file' : kind
      const to = handedTo(typeof kind === 'number' ? Array.from({ length: kind }, (_, i) => ({ what: first, path: `/w/app/s${i}.sh` })) : [{ what: kind, path: '/w/app/s.sh' }])
      const pairs: [string, string][] = [
        [`${first} is handed ${word}, built as the command runs`, HANDED_BUILT],
        [`${word} reaches every file under it, and ${under}`, under],
        [`${word} reaches every file under it, and the files under it cannot be listed (git timed out)`, 'the files under it cannot be listed (git timed out)'],
        [`${word} may be a folder whose files it writes, and what it is cannot be read (${stat})`, `it may be a folder that cannot be read (${stat})`],
      ]
      for (const shown of [[], LISTED.shown]) {
        for (const [was, now] of pairs) {
          const before: Held = { ...UNREAD, rel: word, shown, unread: { why: was, key: 'shell:3' } }
          const after: Held = { ...before, unread: { why: was, key: 'shell:3', handed: { to, why: now } } }
          const grew = (a: string, b: string) => a.length > b.length
          if (grew(holdRefusal(after), holdRefusal(before)) || grew(holdCard(after).reason, holdCard(before).reason) || grew(holdCard(after).safeWay, holdCard(before).safeWay) || grew(decideProblem({ decision: 'restructure' }, after) ?? '', decideProblem({ decision: 'restructure' }, before) ?? '')) longer.push(`${to} | ${word} | ${now.slice(0, 30)} | listed=${shown.length}`)
        }
      }
    }
  }
  expect(longer).toEqual([])
})

test('the issues a command whose files cannot be named may fold into are the open structural ones naming a file, the session\'s own included (#2706)', () => {
  const issues: CachedIssue[] = [
    { n: 57, structural: ['refactor'], priority: 'p4', refs: ['src/a.ts'] },
    { n: 41, structural: ['tech-debt'], priority: 'p2', refs: ['src/lib/slack.ts'] },
    { n: 42, structural: [], priority: 'p2', refs: ['src/stripe.ts'] },
    { n: 60, structural: ['tech-debt'], priority: 'p1', refs: [] },
  ]
  expect(repoIssues(issues)).toEqual([
    { n: 41, how: 'repo', structural: ['tech-debt'], priority: 'p2' },
    { n: 57, how: 'repo', structural: ['refactor'], priority: 'p4' },
  ])
})

// #2407: a folder handed to a script is judged only when the script's own text can write there.
test('a script is fed to the interpreter its run names, or its #! line names, without that line, under a delimiter its text does not hold', () => {
  expect(scriptProgram({ what: 'a bash script file', path: '/w/app/s.sh' }, '#!/bin/sh\ngrep x "$1"\n')).toEqual({ command: "bash <<'AREA_CHECK_SCRIPT'\ngrep x \"$1\"\n\nAREA_CHECK_SCRIPT", name: 'bash', delimiter: 'AREA_CHECK_SCRIPT' })
  expect(scriptProgram({ what: 'a script file run directly', path: '/w/app/s.py' }, '#!/usr/bin/env -S python3 -u\nprint(1)\n')).toMatchObject({ name: 'python3' })
  expect(scriptProgram({ what: 'a script file run directly', path: '/w/app/s.sh' }, '#!/bin/zsh\nls\n')).toMatchObject({ name: 'zsh' })
  expect(scriptProgram({ what: 'a bash script file', path: '/w/app/s.sh' }, 'echo AREA_CHECK_SCRIPT\n')).toMatchObject({ delimiter: 'AREA_CHECK_SCRIPT_1' })
  // A run with nothing naming its interpreter, a module or tool, and a name that is no plain word, are unread.
  expect(scriptProgram({ what: 'a script file run directly', path: '/w/app/s.sh' }, 'ls\n')).toHaveProperty('unread')
  expect(scriptProgram({ what: 'a python3 module run with -m', tool: true }, '')).toHaveProperty('unread')
  expect(scriptProgram({ what: 'a script file run directly', path: '/w/app/s' }, '#!\nls\n')).toHaveProperty('unread')
})

// Why a script's text leaves what it writes unread, or null, as the hook asks it: the text fed to
// bash as scriptProgram feeds it and read by mod-kit's own reader (#3022: the area check kept its own
// reading of eval, an alias, a command a value names, arithmetic and a trap's text until then).
const SELF = '/w/app/tools/s.sh'
const turnOf = (text: string) => {
  const prog = scriptProgram({ what: 'a bash script file', path: SELF }, text) as { command: string; delimiter: string }
  return runsInTurn(pipelineIn(prog.command, SCRIPT_RUN_FROM, '/h'), prog.delimiter, text, SELF)
}
const unreadIn = (text: string): string | null => {
  const r = turnOf(text)
  return 'unread' in r ? r.unread : null
}
const unreadOf = (commands: Parameters<typeof runsInTurn>[0]): string | null => {
  const r = runsInTurn(commands, 'D')
  return 'unread' in r ? r.unread : null
}

test('a program mod-kit did not read, a script run in turn, or one sourced, leaves what the script writes unread', () => {
  expect(unreadOf([{ words: ['grep', 'x', '$1'] }])).toBeNull()
  expect(unreadOf([{ words: ['python3', '<<D'], program: { text: 'print(1)', stdin: true } }])).toBeNull()
  expect(unreadOf([{ words: ['frob', '<<D'] }])).toContain('frob is no interpreter')
  expect(unreadOf([{ words: ['python3', 'fix.py'], script: { files: ['fix.py'] } }])).toContain('fix.py')
  expect(unreadOf([{ words: ['./tools/fix'] }])).toContain('./tools/fix')
  expect(unreadOf([{ words: ['source', 'lib.sh'] }])).toContain('lib.sh')
  expect(unreadIn('grep x "$1"\n')).toBeNull()
  expect(unreadIn('./tools/fix "$1"\n')).toContain('./tools/fix')
  expect(unreadIn('"$HOME/bin/fix" "$1"\n')).toContain('$HOME/bin/fix')
  expect(unreadIn('python3 fix.py "$1"\n')).toContain('fix.py')
})

// #3022: a library sourced through the variable holding the script's own folder is named, for the
// hook to read as part of the script; any other sourced file leaves the script unread, as before.
test("a file sourced beside the script through its own folder's variable is named to be read; any other is unread (#3022)", () => {
  const own = 'HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"\n'
  expect(turnOf(`${own}source "$HERE/lib/note.sh"\n. "\${HERE}/../shared/x.sh"\n`)).toEqual({ sourced: ['/w/app/tools/lib/note.sh', '/w/app/shared/x.sh'] })
  expect(turnOf('grep x "$1"\n')).toEqual({ sourced: [] })
  for (const text of [
    'source lib.sh\n',
    'source /w/app/tools/lib.sh\n',
    `${own}source "$HERE/lib/note.sh" "$1"\n`,
    `${own}source "$HERE/$1.sh"\n`,
    `${own}source "$HERE"/lib/*.sh\n`,
    `${own}HERE="$1"\nsource "$HERE/lib/note.sh"\n`,
    'LIB="$1"\nsource "$LIB/lib.sh"\n',
    `${own}source "$(cat "$HERE/name")"\n`,
  ])
    expect([text, unreadIn(text) !== null]).toEqual([text, true])
})

// #2619: text the reader gives no write for (measured 2026-11-10), each now marked by mod-kit's reader.
test('text run through eval or an alias, and a command named by a value, leave what the script writes unread (#2619)', () => {
  expect(unreadIn('eval "$FIX"\n')).toContain('eval')
  expect(unreadIn('builtin eval "$FIX"\n')).toContain('eval')
  expect(unreadIn('builtin source lib.sh\n')).toContain('lib.sh')
  expect(unreadIn('builtin echo "$x"\n')).toBeNull()
  expect(unreadIn("alias fix='sed -i'\n")).toContain('alias')
  // `bash -c "$FIX"` comes back as the command `$FIX`; a substitution or backticks name one the same way.
  expect(unreadIn('bash -c "$FIX"\n')).toContain('$FIX')
  expect(unreadIn('"$TOOL" --write "$1"\n')).toContain('$TOOL')
  expect(unreadIn('$(command -v fixer) "$1"\n')).toContain('$(command -v fixer)')
  expect(unreadIn('`command -v fixer` "$1"\n')).toContain('`command -v fixer`')
  expect(unreadIn('"$@"\n')).toContain('$@')
})

test('a value in an argument, an assignment or arithmetic names no command, and listing aliases runs no text (#2619)', () => {
  expect(unreadIn('grep -n "$PATTERN" "$1"/*.ts\n')).toBeNull()
  expect(unreadIn('alias\nalias -p\n')).toBeNull()
  // An array's element and an append set a variable.
  expect(unreadIn('seen[$f]=1\nlist+=("$f")\n')).toBeNull()
  expect(unreadIn('(( $# < 1 )) && exit 2\n')).toBeNull()
  expect(unreadIn('(( $a == 0 || $b < 2 )) && exit 0\n')).toBeNull()
  // One subshell, or two that do not close together, is no arithmetic: the value names a command.
  expect(unreadIn('( ( $TOOL x ) )\n')).toContain('$TOOL')
  expect(unreadIn('(( n++ )); ( $TOOL x )\n')).toContain('$TOOL')
  expect(unreadIn('(($TOOL x); (echo))\n')).toContain('$TOOL')
  expect(unreadIn('(( n++ )); $TOOL x\n')).toContain('$TOOL')
})

// #2619: a trap's text reached the reader as a word, so a write in it was no write. mod-kit's reader
// gives it as the commands it runs since #3021, and its write reader the writes in them.
test("a trap's text is read as what it runs: none for a trap that lists, resets or ignores (#2619)", () => {
  const writes = (text: string) => {
    const prog = scriptProgram({ what: 'a bash script file', path: SELF }, text) as { command: string }
    return commandWrites(prog.command, SCRIPT_RUN_FROM, '/h').files.map(f => f.word)
  }
  expect(writes(`trap 'echo x > "$1/big.ts"' EXIT\ngrep trap x\n`)).toEqual(['$1/big.ts'])
  expect(writes(`trap -- 'sed -i "" s/a/b/ "$1/f.ts"' EXIT INT\n`)).toEqual(['$1/f.ts'])
  expect(unreadIn(`trap 'echo x > "$1/big.ts"' EXIT\n`)).toBeNull()
  for (const text of ['trap\n', 'trap -p\n', 'trap -l\n', 'trap - EXIT\n', "trap '' HUP\n", 'trap -- - INT\n']) expect([text, writes(text), unreadIn(text)]).toEqual([text, [], null])
  // A trap whose text the shell expands as it is set runs text nobody reads, and one running eval is unread too.
  expect(unreadIn('trap "rm -f $1/big.ts" EXIT\n')).toContain('trap')
  expect(unreadIn(`trap 'eval "$FIX"' EXIT\n`)).toContain('eval')
})

// #3323: mod-kit's reader gives a program it does not know as a run marked unknown wherever it is
// handed a word that spells a path. That rule covers a command as typed. A script's own text is read
// as it was before it: nearly every script holds such a program (`exit 1`, `sleep 2`), so counting
// one as a script it runs in turn, or as a write of what it is handed, would have every script
// reach the whole folder, and every script handed a folder be held again (#2407, #2565).
test("a program the write reader does not know, in a script's own text, is no script it runs and no write of its own (#3323)", () => {
  const F = '/w/app/src'
  const unknown = (script: string, word: string) => ({ what: 'a program the write reader does not know', script, tool: true as const, unknown: true as const, why: `${script} is not known`, remedy: 'Use cat.', args: [{ word, path: `${SCRIPT_RUN_FROM}/${word}` }] })
  const read = commandWrites('exit 1\nsleep 2\nmystery "$1"\necho done', '/s', '/h')
  expect(read.runs?.map(r => [r.script, r.unknown])).toEqual([['exit', true], ['sleep', true]])
  expect(scriptReach({ ...NONE, runs: [unknown('exit', '1'), unknown('sleep', '2')] }, F)).toEqual({ placed: [] })
  // Its own writes are still placed, and a script or a tool it runs in turn still reaches the folder.
  expect(scriptReach({ ...NONE, files: [{ word: '$1/gen.ts' }], runs: [unknown('exit', '1')] }, F)).toEqual({ placed: [{ word: '$1/gen.ts', path: '/w/app/src/gen.ts', handed: true }] })
  expect(scriptReach({ ...NONE, runs: [unknown('exit', '1'), { what: 'a tool run through npx', script: 'prettier', tool: true, args: [{ word: '$1' }] }] }, F)).toEqual({ reaches: 'it runs a tool run through npx (prettier), whose writes are not read' })
})

// #2823 kept in a script's own text (Dan, #4332: "Keep #2823's exemption"): a test runner there is
// judged by what its own flags say it changes, as typed, so a script running one with no update flag
// does not reach the folder it is handed; with one, it does. A run handed no word changes nothing a
// word names, and a script or file it runs or sources in turn is read by runsInTurn, as before.
test("a script's own text running a test runner reaches its folder only when a flag says it changes what it is handed (#4332)", () => {
  const F = '/w/app/src'
  const reach = (text: string) => scriptReach(commandWrites(text, SCRIPT_RUN_FROM, '/h'), F)
  for (const text of ['cd "$1" && npx vitest run\n', 'python3 -m pytest tests/\n', 'cd "$1" && bun test src\n', 'cd "$1" && node --test src/a.test.js\n', 'cd "$1" && pytest\n', 'cd "$1" && deno test tests/\n', 'cd "$1" && pnpm vitest run\n'])
    expect({ text, reach: reach(text) }).toEqual({ text, reach: { placed: [] } })
  expect(reach('npx vitest run -u "$1"\n')).toEqual({ reaches: 'it runs a tool run through npx (vitest), whose writes are not read' })
  // A word that may hold a flag the reader cannot see may be the update flag (#2823).
  expect(reach('bun test "$1"\n')).toEqual({ reaches: 'it runs the test runner bun test (bun test), whose writes are not read' })
  expect(reach('npx jest --update-snapshot "$1"\n')).toEqual({ reaches: 'it runs a tool run through npx (jest), whose writes are not read' })
  expect(reach('npx prettier --write "$1"\n')).toEqual({ reaches: 'it runs a tool run through npx (prettier), whose writes are not read' })
  expect(reach('. ./lib.sh\n')).toEqual({ placed: [] })
})

// Inline code is a word of the script's own text (Dan, #4332: "1.1 Fix in #4332"), so the shell writes
// what the script is handed into the code itself: it reaches the folder with no word after it too.
test("a script's own text running inline code reaches its folder, even handed no word (#4332)", () => {
  const F = '/w/app/src'
  const reach = (text: string) => scriptReach(commandWrites(text, SCRIPT_RUN_FROM, '/h'), F)
  const REACHES = { reaches: 'it runs inline code deno runs (deno eval), whose writes are not read' }
  expect(reach(`deno eval "Deno.writeTextFileSync('$1/big.ts', '')"\n`)).toEqual(REACHES)
  expect(reach("deno eval 'console.log(1)'\n")).toEqual(REACHES)
  expect(reach(`deno eval 'console.log(1)' "$1"\n`)).toEqual(REACHES)
  // A tool handed no word holds none of the script's text, so it still names nothing to judge.
  expect(reach('deno fmt\n')).toEqual({ placed: [] })
})

// #3323: in a command as typed the area check leaves such a run out too (Dan, 2026-11-21, "Leave the
// area check out for now (Recommended)": gh is handed an option's value that names a folder too
// often, so it gets its own reading first, #3412). Each command below gives the targets it gave over the
// reader as it stood on main before #3323 (measured at commit 3cf551888f), which marked no such run.
test('a path handed to a program the write reader does not know is no target, and what else the command writes is judged as before (#3323)', () => {
  const read = (c: string) => commandWrites(c, '/w/app', '/h')
  const SCAN = { what: 'a bash script file', path: '/w/app/scan.sh' }
  const cases: [string, unknown[]][] = [
    ['prettier --write src/big.ts && mystery src/big.ts', []],
    ['gh pr view 5 --json state', []],
    ['claude plugin test payload/mods/area-check', []],
    ['swiftc -o x y.swift', []],
    ['rg --pre ./tool x src/big.ts', []],
    // A path a script is also handed is that script's, alone, whichever comes first.
    ['bash scan.sh src/ && mystery src/', [{ word: 'src/', path: '/w/app/src', runs: [SCAN] }]],
    ['mystery src/ && bash scan.sh src/', [{ word: 'src/', path: '/w/app/src', runs: [SCAN] }]],
    // One the command also writes itself is that write.
    ['prettier --check src/big.ts > src/big.ts', [{ word: 'src/big.ts', path: '/w/app/src/big.ts' }]],
  ]
  for (const [c, want] of cases) {
    // The reader does mark a run, so an empty answer is the area check leaving it out.
    expect([c, read(c).runs?.some(r => r.unknown)]).toEqual([c, true])
    expect([c, shellTargets(read(c), '/h')]).toEqual([c, want])
  }
})

// #2565: where a script's writes land, read with the folder it is handed. A write whose place is
// known is judged there; one whose place cannot be told reaches the whole folder, as #2321 judged it.
test('a script handed a folder places each write it can, and reaches the whole folder with any it cannot (#2565)', () => {
  const F = '/w/app/src'
  const reach = (files: ModKitWrites['files'], more: Partial<ModKitWrites> = {}) => scriptReach({ ...NONE, files, ...more }, F)
  expect(reach([])).toEqual({ placed: [] })
  // A built name that can only be no source file is no write the area check judges.
  expect(reach([{ word: '$tmp/scan.log' }])).toEqual({ placed: [] })
  // A file it names by a full path lands there, whatever it is.
  expect(reach([{ word: '/tmp/scan.log', path: '/tmp/scan.log' }])).toEqual({ placed: [{ word: '/tmp/scan.log', path: '/tmp/scan.log' }] })
  expect(reach([{ word: '/tmp/x/*.ts', folder: '/tmp/x', edits: true }])).toEqual({ placed: [{ word: '/tmp/x/*.ts', path: '/tmp/x', tree: true }] })
  // A name under what it is handed lands under the folder, each such word judged as if it were the folder.
  expect(reach([{ word: '$1/gen.ts' }])).toEqual({ placed: [{ word: '$1/gen.ts', path: '/w/app/src/gen.ts', handed: true }] })
  expect(reach([{ word: '${2}/lib/slack.ts', sources: ['/w/app/a.ts'], mayBeFolder: true }])).toEqual({ placed: [{ word: '${2}/lib/slack.ts', path: '/w/app/src/lib/slack.ts', handed: true }] })
  expect(reach([{ word: '$1/../lib/x.ts' }])).toEqual({ placed: [{ word: '$1/../lib/x.ts', path: '/w/app/lib/x.ts', handed: true }] })
  // A pattern below it reaches the folder the pattern is matched in, and everything under it.
  expect(reach([{ word: '$1/gen/*.ts', edits: true }])).toEqual({ placed: [{ word: '$1/gen/*.ts', path: '/w/app/src/gen', tree: true, handed: true }] })
  // Whatever cannot be placed reaches the whole folder, with why.
  const whole = (files: ModKitWrites['files'], more: Partial<ModKitWrites> = {}) => {
    const r = reach(files, more)
    // A placed answer names only where it placed, never the word, so it cannot pass for a reach.
    return 'reaches' in r ? r.reaches : `placed at ${r.placed.map(p => p.path).join(', ')}`
  }
  // #3022: a write into a temporary file or folder the script made itself lands in no file of the
  // checkout, so it is placed nowhere and judged nowhere; with no script text given, or the variable
  // also holding anything else, it reaches the whole folder as before.
  const made = 'tmp="$(mktemp -d)"\nout="$(mktemp)"\n'
  expect(scriptReach({ ...NONE, files: [{ word: '$tmp/scan.ts' }, { word: '$out' }, { word: '${tmp}/a/*.ts', edits: true }] }, F, undefined, made)).toEqual({ placed: [] })
  expect(whole([{ word: '$tmp/scan.ts' }])).toContain('$tmp/scan.ts')
  for (const [word, script] of [
    ['$tmp/scan.ts', `${made}tmp="$1"\n`],
    ['$tmp/$name.ts', made],
    ['$tmp/../scan.ts', made],
    ['$out/scan.ts', made],
    ['$tmp/scan.ts', 'tmp="$(mktemp -d "$1/x.XXXXXX")"\n'],
  ] as const) {
    const r = scriptReach({ ...NONE, files: [{ word }] }, F, undefined, script)
    expect([word, script, 'reaches' in r]).toEqual([word, script, true])
  }
  expect(whole([{ word: '$1/*.ts', edits: true }])).toContain('$1/*.ts')
  expect(whole([{ word: '$1' }])).toContain('$1')
  expect(whole([{ word: '$1/' }])).toContain('$1/')
  expect(whole([{ word: '$d/out.ts' }])).toContain('$d/out.ts')
  expect(whole([{ word: '${1:-src}/a.ts' }])).toContain('${1:-src}/a.ts')
  expect(whole([{ word: '$1/$name.ts' }])).toContain('$1/$name.ts')
  expect(whole([{ word: '$0/x.ts' }])).toContain('$0/x.ts')
  expect(whole([{ word: '$1/{a,b}.ts' }])).toContain('$1/{a,b}.ts')
  // A climb after a pattern leaves the folder the pattern is matched in (lessons review): no place.
  expect(whole([{ word: '$1/gen/*/../../big.ts' }])).toContain('$1/gen/*/../../big.ts')
  expect(whole([{ word: 'out.ts', path: `${SCRIPT_RUN_FROM}/out.ts` }])).toContain('wherever it is run from')
  expect(whole([{ word: '../../out.ts', path: `${SCRIPT_RUN_FROM.replace(/\/in\/in$/, '')}/out.ts` }])).toContain('wherever it is run from')
  expect(whole([], { runs: [{ what: 'a python3 script file', script: 'fix.py', args: [{ word: '$1' }] }] })).toContain('fix.py')
  expect(whole([{ word: '/tmp/a.ts', path: '/tmp/a.ts' }, { word: '$d/out.ts' }])).toContain('$d/out.ts')
})

test('what a script is handed means something else in a function, or after set gives new values, so a name built from it cannot be placed (#2565)', () => {
  expect(argsMove([{ words: ['echo', 'x'] }, { words: ['set', '-euo', 'pipefail'] }, { words: ['set', '+o', 'xtrace'] }, { words: ['shift', '2'] }], 'set -euo pipefail\nshift 2\n')).toBeNull()
  expect(argsMove([{ words: ['set', '--', '$OTHER'] }], 'set -- "$OTHER"\n')).toContain('set')
  expect(argsMove([{ words: ['set', '-e', 'a', 'b'] }], 'set -e a b\n')).toContain('set')
  expect(argsMove([{ words: ['set', '-'] }], 'set -\n')).toContain('set')
  expect(argsMove([], 'w() {\n  echo x\n}\n')).toContain('function')
  expect(argsMove([], 'function w {\n  echo x\n}\n')).toContain('function')
  expect(argsMove([], 'w ()\n{\n  echo x\n}\n')).toContain('function')
  // What it is handed may be a name relative to where it started (`src/`), so a move of folder lands
  // a name built on it somewhere else (lessons review).
  expect(argsMove([{ words: ['cd', 'lib'] }], 'cd lib\n')).toContain('cd')
  expect(argsMove([{ words: ['pushd', '/tmp'] }], 'pushd /tmp\n')).toContain('pushd')
  expect(argsMove([{ words: ['popd'] }], 'popd\n')).toContain('popd')
  // Run through builtin or command, it is the same move (lessons review).
  expect(argsMove([{ words: ['builtin', 'cd', 'lib'] }], 'builtin cd lib\n')).toContain('cd')
  expect(argsMove([{ words: ['command', 'pushd', 'lib'] }], 'command pushd lib\n')).toContain('pushd')
  expect(argsMove([{ words: ['builtin', 'set', '--', 'x'] }], 'builtin set -- x\n')).toContain('set')
})

// The hook judges at most FOLDER_JUDGE_MAX files for a folder (#2373). A placed file is one judging;
// a placed path that may be a folder (a pattern's folder, or a name with no extension) may be that
// many on its own, so the placed writes of a folder's scripts cost no more than the folder did.
test('placed writes cost one judging per file and the whole bound per folder they may be (#2565)', () => {
  expect(placedCost([{ word: '$1/a.ts', path: '/w/a.ts' }, { word: '$1/b.ts', path: '/w/b.ts' }])).toBe(2)
  expect(placedCost([{ word: '$1/gen/*.ts', path: '/w/gen', tree: true }])).toBe(FOLDER_JUDGE_MAX)
  expect(placedCost([{ word: '$1/gen', path: '/w/gen' }])).toBe(FOLDER_JUDGE_MAX)
  expect(placedCost([{ word: '$1/gen/*.ts', path: '/w/gen', tree: true }, { word: '$1/a.ts', path: '/w/a.ts' }])).toBeGreaterThan(FOLDER_JUDGE_MAX)
})

test('a path a command writes itself is that write, though a script is handed it too, in either order (#2407)', () => {
  const run = { what: 'a bash script file', script: 's.sh', path: '/w/app/s.sh', args: [{ word: 'src', path: '/w/app/src' }] }
  expect(shellTargets({ ...NONE, files: [{ word: 'src', path: '/w/app/src' }], runs: [run] })).toEqual([{ word: 'src', path: '/w/app/src' }])
  expect(shellTargets({ ...NONE, runs: [run], unnamed: [{ what: 'an inline python3 script', words: [], inputs: [], targets: ['/w/app/src'] }] })).toEqual([{ word: 'src', path: '/w/app/src' }])
})
