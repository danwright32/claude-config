import { describe, expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { callClosed, callOpened, confirmationNote, confirmations, DECLINED, declinedLine, declineFor, resetConfirmations, tell } from '../hooks/confirmations.ts'

const SQL = 'mcp__claude_ai_Supabase__execute_sql'
const MIGRATION = 'mcp__claude_ai_Supabase__apply_migration'
const REST =
  'Do not send it again tonight, and do not do the same thing another way: no other tool, command, script or agent. Write a note for the morning report saying what it would do, in words, with no data values. Then go on with other work.'

describe("which open call a connected service's confirmation is for (#5968)", () => {
  test('only a connector call with an id is kept as open, and closing it forgets it', () => {
    const c = confirmations()
    expect(callOpened(c, 'c1', SQL)).toBe(true)
    expect(callOpened(c, 'c2', 'Bash')).toBe(false)
    expect(callOpened(c, '', SQL)).toBe(false)
    expect(declineFor(c, 'claude.ai Supabase').calls).toEqual(['c1'])
    expect(callClosed(c, 'c1')).toEqual([])
    expect(declineFor(c, 'claude.ai Supabase').calls).toEqual([])
  })
  test('the service the event names is matched to the server in the tool name, however each spells it', () => {
    for (const [service, tool] of [
      ['claude.ai Supabase', SQL],
      ['supabase', 'mcp__supabase__execute_sql'],
      ['plugin:supabase:supabase', 'mcp__plugin_supabase_supabase__execute_sql'],
      ['standin', 'mcp__standin__execute_sql'],
    ] as const) {
      const c = confirmations()
      callOpened(c, 'c1', tool)
      expect({ service, found: declineFor(c, service) }).toEqual({ service, found: { service, tools: ['execute_sql'], calls: ['c1'] } })
    }
  })
  test('a call open to another service is never named, and with no call open to the service every open connector call is told, since one of them asked', () => {
    const c = confirmations()
    callOpened(c, 'c1', 'mcp__claude_ai_Slack__slack_search_channels')
    callOpened(c, 'c2', 'mcp__claude_ai_Supabase_Staging__execute_sql')
    expect(declineFor(c, 'claude.ai Supabase')).toEqual({ service: 'claude.ai Supabase', tools: [], calls: ['c1', 'c2'] })
    expect(declineFor(confirmations(), 'claude.ai Supabase')).toEqual({ service: 'claude.ai Supabase', tools: [], calls: [] })
  })
  test('with two calls open to the service both are named, in the order they opened, and neither is chosen', () => {
    const c = confirmations()
    callOpened(c, 'c1', SQL)
    callOpened(c, 'c2', MIGRATION)
    callOpened(c, 'c3', 'mcp__claude_ai_Slack__slack_search_channels')
    expect(declineFor(c, 'claude.ai Supabase')).toEqual({ service: 'claude.ai Supabase', tools: ['execute_sql', 'apply_migration'], calls: ['c1', 'c2'] })
  })
  test('a name that is no text, or is blank, names no service and no tool', () => {
    const c = confirmations()
    callOpened(c, 'c1', SQL)
    for (const name of [undefined, null, 7, '', '   ']) expect({ name, found: declineFor(c, name) }).toEqual({ name, found: { service: 'a connected service', tools: [], calls: ['c1'] } })
  })
  test('a long or many lined service name is said on one line, cut short', () => {
    expect(declineFor(confirmations(), `claude.ai\n  Supabase ${'x'.repeat(200)}`).service).toBe(`claude.ai Supabase ${'x'.repeat(61)}`)
  })
})

describe('what the session that made the call reads (#5968)', () => {
  test('with one call open: the service and the tool, that it did not run, not to send it again tonight or do it another way, and to go on', () => {
    expect(declinedLine('claude.ai Supabase', ['execute_sql'], null)).toBe(`Dan is asleep, so sleep mode declined claude.ai Supabase's own confirmation for execute_sql. It did not run. ${REST}`)
  })
  test('with two calls open: both are named, and it says it is not known which', () => {
    expect(declinedLine('claude.ai Supabase', ['execute_sql', 'apply_migration'], null)).toBe(
      `Dan is asleep, so sleep mode declined a confirmation claude.ai Supabase asked for on its own while 2 calls to it were open: execute_sql and apply_migration. It is not known which of them it was for. That one did not run, and this call's own result says whether it is the one. ${REST}`,
    )
  })
  test('with no call open: the service alone, and no tool is guessed', () => {
    expect(declinedLine('claude.ai Supabase', [], null)).toBe(
      `Dan is asleep, so sleep mode declined a confirmation claude.ai Supabase asked for on its own. No open call to claude.ai Supabase was found, so which call it was for is not known. That call did not run. ${REST}`,
    )
  })
  test('a note that could not be written is said, and the rest stands', () => {
    expect(declinedLine('claude.ai Supabase', ['execute_sql'], 'sh: notes: Permission denied')).toBe(
      `Dan is asleep, so sleep mode declined claude.ai Supabase's own confirmation for execute_sql. It did not run. ${REST} It could not be noted for the morning report (sh: notes: Permission denied), so say in your final message that it is waiting.`,
    )
  })
  test('a line told to a call is handed over once, when that call closes, and to no other call', () => {
    const c = confirmations()
    callOpened(c, 'c1', SQL)
    callOpened(c, 'c2', MIGRATION)
    tell(c, ['c1'], 'line one')
    tell(c, ['c1', 'c2', 'gone'], 'line two')
    expect(callClosed(c, 'c2')).toEqual(['line two'])
    expect(callClosed(c, 'c1')).toEqual(['line one', 'line two'])
    expect(callClosed(c, 'c1')).toEqual([])
    expect(callClosed(c, 'gone')).toEqual([])
  })
  test("a session's start forgets every open call and every line not yet handed over", () => {
    const c = confirmations()
    callOpened(c, 'c1', SQL)
    tell(c, ['c1'], 'line one')
    resetConfirmations(c)
    expect(declineFor(c, 'claude.ai Supabase').calls).toEqual([])
    expect(callClosed(c, 'c1')).toEqual([])
  })
  test('the answer given to the service says nothing of what it asked', () => {
    expect(DECLINED).toBe('Declined: Dan is asleep (sleep mode), so no confirmation a connected service asks for is answered tonight.')
  })
})

describe('what is noted for the morning report (#5968)', () => {
  test('the service, the tools, the session and its folder, and nothing else', () => {
    expect(confirmationNote({ service: 'claude.ai Supabase', tools: ['execute_sql'] }, { at: 5, by: 's1', cwd: '/repo' })).toEqual({ kind: 'confirmation', at: 5, by: 's1', cwd: '/repo', service: 'claude.ai Supabase', tools: ['execute_sql'] })
  })
})
