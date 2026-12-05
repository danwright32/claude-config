import { describe, expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { ageOf, BAND_MAX, bandLines, bandOf, changesOf, keyOf, namesIn, onBand, readingOf, slashOf } from '../hooks/handoff.ts'
import type { Part, Reading } from '../hooks/handoff.ts'

const MIN = 60_000
const HOUR = 60 * MIN

describe('namesIn', () => {
  test('finds every issue or PR number and every milestone, once each, in the order written', () => {
    expect(namesIn('Continue milestone 18. Read #613 to #621, the latest comment on #615, PR #634 and #615 again.')).toEqual([
      { kind: 'milestone', number: 18 },
      { kind: 'number', number: 613 },
      { kind: 'number', number: 621 },
      { kind: 'number', number: 615 },
      { kind: 'number', number: 634 },
    ])
  })
  test('a hex colour or an anchor is not an issue number', () => {
    expect(namesIn('Use #e5a50a for amber; see README#mods and #12.')).toEqual([{ kind: 'number', number: 12 }])
  })
  test('nothing named, nothing to check', () => {
    expect(namesIn('Pick up where we left off.')).toEqual([])
  })
})

describe('ageOf', () => {
  test('reads as minutes, hours or days ago', () => {
    expect(ageOf(30_000)).toBe('just now')
    expect(ageOf(12 * MIN)).toBe('12m ago')
    expect(ageOf(3 * HOUR + 40 * MIN)).toBe('3h ago')
    expect(ageOf(50 * HOUR)).toBe('2d ago')
  })
  test('a time in the future (a clock moved back) is just now, never a minus sign', () => {
    expect(ageOf(-5 * MIN)).toBe('just now')
  })
})

describe('readingOf', () => {
  test("reads gh's issues API for an issue, a PR, a merged PR and a milestone", () => {
    expect(readingOf({ kind: 'number', number: 615 }, { state: 'open', updated_at: '2026-10-04T10:00:00Z' })).toEqual({ kind: 'issue', number: 615, state: 'open', updatedAt: '2026-10-04T10:00:00Z' })
    expect(readingOf({ kind: 'number', number: 634 }, { state: 'closed', updated_at: 'u', pull_request: { merged_at: '2026-10-04T11:00:00Z' } })).toEqual({ kind: 'pr', number: 634, state: 'merged', updatedAt: 'u' })
    expect(readingOf({ kind: 'number', number: 634 }, { state: 'closed', updated_at: 'u', pull_request: { merged_at: null } })).toEqual({ kind: 'pr', number: 634, state: 'closed', updatedAt: 'u' })
    expect(readingOf({ kind: 'milestone', number: 18 }, { state: 'open', updated_at: 'u' })).toEqual({ kind: 'milestone', number: 18, state: 'open', updatedAt: 'u' })
  })
  test('an answer without a state is not a reading: it says what it lacked', () => {
    expect(readingOf({ kind: 'number', number: 1 }, { message: 'Not Found' })).toEqual({ kind: 'number', number: 1, error: 'gh answered without a state' })
  })
})

const issue = (number: number, state: 'open' | 'closed' | 'merged', updatedAt: string, kind: 'issue' | 'pr' = 'issue'): Reading => ({ kind, number, state, updatedAt })

describe('changesOf', () => {
  test('one line per thing that closed, merged or changed since, in the order the handoff names them', () => {
    const then = [issue(615, 'open', 'a'), issue(634, 'open', 'a', 'pr'), issue(612, 'open', 'a'), issue(600, 'open', 'a')]
    const now = [issue(615, 'closed', 'b'), issue(634, 'merged', 'b', 'pr'), issue(612, 'open', 'b'), issue(600, 'open', 'a')]
    expect(changesOf(then, now)).toEqual(['changed since: #615 closed', 'changed since: PR #634 merged', 'changed since: #612 updated'])
  })
  test('a milestone is named as one', () => {
    const then: Reading[] = [{ kind: 'milestone', number: 18, state: 'open', updatedAt: 'a' }]
    const now: Reading[] = [{ kind: 'milestone', number: 18, state: 'closed', updatedAt: 'b' }]
    expect(changesOf(then, now)).toEqual(['changed since: milestone 18 closed'])
  })
  test('a thing that could not be read now is said so, never left out as unchanged (L61)', () => {
    expect(changesOf([issue(615, 'open', 'a')], [{ kind: 'number', number: 615, error: 'gh: HTTP 502' }])).toEqual(['#615 could not be checked: gh: HTTP 502'])
  })
  test('a thing with no reading from when it was saved is judged by its state now', () => {
    const then: Reading[] = [{ kind: 'number', number: 615, error: 'offline' }, { kind: 'number', number: 616, error: 'offline' }]
    expect(changesOf(then, [issue(615, 'closed', 'b'), issue(616, 'open', 'b')])).toEqual(['changed since: #615 closed'])
  })
  test('nothing changed, no lines', () => {
    expect(changesOf([issue(615, 'open', 'a')], [issue(615, 'open', 'a')])).toEqual([])
  })
})

describe('keyOf', () => {
  test('one folder name per repository root, safe as a file name', () => {
    expect(keyOf(`${'/Users'}/x/Apps/claude-config`)).toBe('Users_x_Apps_claude-config')
    expect(keyOf(`${'/Users'}/x/My Docs/Dan’s app`)).toBe('Users_x_My_Docs_Dan_s_app')
  })
})

describe('bandLines', () => {
  test('the amber lead, drawn whole, and its title on one line, each change grey and indented under it, then Use, Hide and Dismiss under its own number', () => {
    expect(bandLines({ n: 2, age: '3h ago', title: 'Continue milestone 18 design rounds', changes: ['changed since: #615 closed'] })).toEqual([
      [{ text: 'Handoff saved 3h ago: ', color: 'warning', bold: true, whole: true }, { text: 'Continue milestone 18 design rounds' }],
      [{ text: 'changed since: #615 closed', dim: true, indent: 3 }],
      [{ button: 'use:2', label: 'Use' }, { text: '  ' }, { button: 'hide:2', label: 'Hide' }, { text: '  ' }, { button: 'dismiss:2', label: 'Dismiss' }],
    ])
  })
})

// What Dan reads as rows: one for each handoff drawn (its lead line) and one for the line counting the rest.
const rowsOf = (lines: Part[][]) => lines.filter(l => l.some(p => 'text' in p && (p.text.startsWith('Handoff saved ') || p.text.startsWith('+')))).length
const some = (count: number) => Array.from({ length: count }, (_, i) => ({ n: i + 1, age: `${i + 1}h ago`, title: `Line of work ${i + 1}`, changes: [] }))

describe('bandOf', () => {
  for (const [count, drawn, more, rows] of [[0, 0, 0, 0], [1, 1, 0, 1], [3, 3, 0, 3], [4, 3, 1, 4], [12, 3, 9, 4]] as const) {
    test(`${count} offered draws ${drawn}, counts ${more} more, in ${rows} rows`, () => {
      const cut = onBand(some(count))
      expect([cut.shown.map(o => o.n), cut.more]).toEqual([some(drawn).map(o => o.n), more])
      const lines = bandOf(cut.shown, cut.more)
      expect(rowsOf(lines)).toBe(rows)
      expect(rowsOf(lines)).toBeLessThanOrEqual(BAND_MAX + 1)
      const last = lines[lines.length - 1]
      if (more) expect(last).toEqual([{ text: `+${more} more: type /handoff list to see all`, dim: true }])
      else if (last) expect(last[0]).toEqual({ button: `use:${drawn}`, label: 'Use' })
    })
  }
  test('each handoff keeps its own number on its buttons, whichever are drawn', () => {
    const lines = bandOf(onBand(some(5).slice(1)).shown, 1)
    expect(lines.flatMap(l => l.flatMap(p => ('button' in p ? [p.button] : [])))).toEqual(['use:2', 'hide:2', 'dismiss:2', 'use:3', 'hide:3', 'dismiss:3', 'use:4', 'hide:4', 'dismiss:4'])
  })
})

describe('slashOf', () => {
  test('a prompt starting with a slash is that command and the rest, newlines kept', () => {
    expect(slashOf('/orchestrate Continue milestone 30.\nRead #615.')).toEqual({ command: 'orchestrate', args: 'Continue milestone 30.\nRead #615.' })
    expect(slashOf('  /compact  ')).toEqual({ command: 'compact', args: '' })
  })
  test('a prompt starting with words is none', () => {
    expect(slashOf('Continue /orchestrate later')).toBeNull()
  })
})
