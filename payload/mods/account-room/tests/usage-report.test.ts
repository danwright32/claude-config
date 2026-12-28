import { expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { usageReportOf } from '../bin/usage-report.ts'

// Claude Code's /usage report as `claude -p "/usage" --output-format stream-json --verbose` prints
// it: one JSON event a line, the assistant event carrying usage_report.rate_limits.limits[]. The
// shape is the one measured on 2026-11-30; every value here is invented.

type Row = { kind: string; group: string; percent: unknown; resets_at: unknown; severity: string; is_active: boolean; scope: unknown }
const row = (kind: string, percent: unknown, resetsAt: unknown, scope: unknown = null): Row => ({
  kind,
  group: kind === 'session' ? 'session' : 'weekly',
  percent,
  resets_at: resetsAt,
  severity: 'normal',
  is_active: false,
  scope,
})
const fable = (name = 'Fable') => ({ model: { display_name: name }, surface: null })
const ROWS = [row('session', 42, '2026-12-01T03:00:00.000000+00:00'), row('weekly_all', 17, '2026-12-04T15:00:00.000000+00:00'), row('weekly_scoped', 30, '2026-12-04T15:00:00.000000+00:00', fable())]

const stream = (limits: unknown[] | undefined, extra: object = {}) =>
  [
    JSON.stringify({ type: 'system', subtype: 'init', session_id: 's1' }),
    JSON.stringify({
      type: 'assistant',
      message: { id: 'm1', type: 'message', role: 'assistant', model: 'none', content: [], stop_reason: null, usage: { input_tokens: 0, output_tokens: 0 } },
      local_command_source: 'usage',
      session_id: 's1',
      ...(limits === undefined ? {} : { usage_report: { session: { total_cost_usd: 0 }, rate_limits: { limits, extra_usage: { is_enabled: false, used_credits: 0, currency: 'USD' } } } }),
      ...extra,
    }),
    JSON.stringify({ type: 'result', subtype: 'success', num_turns: 0 }),
  ].join('\n')

test('each row of the report is mapped by its whole kind: session to the 5 hour, weekly_all to the week, Fable to fable', () => {
  expect(usageReportOf(stream(ROWS))).toEqual({
    ok: true,
    value: {
      limits: {
        five: { used: 42, resetsAt: Date.parse('2026-12-01T03:00:00Z') },
        week: { used: 17, resetsAt: Date.parse('2026-12-04T15:00:00Z') },
        fable: { used: 30, resetsAt: Date.parse('2026-12-04T15:00:00Z') },
      },
      problems: [],
    },
  })
})

test('a row of a kind the board does not know is a recorded problem and fills no window, never a guess', () => {
  const r = usageReportOf(stream([...ROWS.slice(0, 1), row('weekly', 55, '2026-12-04T15:00:00Z'), row('session_extra', 5, null)]))
  expect(r.ok).toBe(true)
  if (!r.ok) return
  expect(r.value.limits).toEqual({ five: { used: 42, resetsAt: Date.parse('2026-12-01T03:00:00Z') } })
  expect(r.value.problems).toEqual(['the report has a limit of kind "weekly", which the board does not know, so it is not shown', 'the report has a limit of kind "session_extra", which the board does not know, so it is not shown'])
})

test('a weekly limit scoped to a model other than Fable is a recorded problem, and one with no model named is too', () => {
  const r = usageReportOf(stream([row('weekly_scoped', 10, null, fable('Fable 2')), row('weekly_scoped', 11, null, null)]))
  expect(r.ok).toBe(true)
  if (!r.ok) return
  expect(r.value.limits).toEqual({})
  expect(r.value.problems).toEqual(['the report has a weekly limit for the model "Fable 2", which the board does not show', 'the report has a weekly limit for a model it does not name, so it is not shown'])
})

test('a percent or reset time that cannot be read, or a window given twice, is a recorded problem and fills nothing', () => {
  const r = usageReportOf(stream([row('session', '42', null), row('weekly_all', 17, 'next Thursday'), row('weekly_scoped', 30, null, fable()), row('weekly_scoped', 31, null, fable())]))
  expect(r.ok).toBe(true)
  if (!r.ok) return
  expect(r.value.limits).toEqual({})
  expect(r.value.problems).toEqual([
    'the session limit has a percent that is not a number from 0 to 100',
    'the weekly_all limit has a reset time that is not a time',
    'the report gives the fable window twice, so neither figure is used',
  ])
})

test('a reset time the report leaves out is no reset time, not a reset now', () => {
  const r = usageReportOf(stream([row('session', 0, null)]))
  expect(r).toEqual({ ok: true, value: { limits: { five: { used: 0, resetsAt: null } }, problems: [] } })
})

test('output with no usage report, or with two, is a failure saying so, never an empty report', () => {
  expect(usageReportOf(stream(undefined))).toEqual({ ok: false, why: 'the output holds no usage report' })
  expect(usageReportOf('')).toEqual({ ok: false, why: 'the output holds no usage report' })
  expect(usageReportOf(`${stream(ROWS)}\n${stream(ROWS)}`)).toEqual({ ok: false, why: 'the output holds 2 usage reports, so which one is current cannot be told' })
  expect(usageReportOf(stream(undefined, { usage_report: { rate_limits: { limits: 'none' } } }))).toEqual({ ok: false, why: 'the usage report has no list of limits' })
})

test('a line that is not JSON is skipped, and the report on another line is still read', () => {
  const r = usageReportOf(`not json at all\n${stream(ROWS)}`)
  expect(r.ok).toBe(true)
})
