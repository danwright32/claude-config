import { describe, expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { ACK_LEAD, acknowledge, ackOff, ackOffSaid, ackOn, ackOnSaid, MODE_DEF, modeDoes, type Mode } from '../hooks/modes.ts'
import { FINISHED, NEW_WORK, newWork } from '../hooks/winddown.ts'
import { PAGE_TOOL, PRIVATE_PAGE } from '../hooks/mod-kit/deliver.ts'

const MODES = Object.keys(MODE_DEF) as Mode[]

// #1055: Dan switched to winding down and had to ask what it does; the answer had three
// differences from what he assumed. Each switch now opens Claude's reply with what the mode does,
// from the one definition the mode's own note is built from (L41).
describe('the acknowledgement of a mode switch (#1055)', () => {
  // #1086, Dan 2026-10-12: sleep and wake get the same acknowledgement as the other modes.
  test('every mode scope-modes switches has a definition: the scope modes, both places, sleep, waking, and one session waking alone', () => {
    expect([...MODES].sort()).toEqual(['NO BUILD', 'WINDING DOWN', 'away', 'home', 'sleep', 'wake', 'wake-here'])
  })

  // #4613: Dan never reads the night's report, so no mode tells him of one.
  test('no mode says anything is kept for a report Dan opens', () => {
    for (const mode of MODES) expect(`${MODE_DEF[mode].will} ${MODE_DEF[mode].willNot}`).not.toMatch(/report/i)
  })

  // #4437: one session out of the night is no end of sleep mode, so its acknowledgement never says
  // sleep mode is off, and says how the night still ends.
  test('one session waking alone opens with that session being out, never with sleep mode being off', () => {
    expect(ackOn('wake-here')).toBe(`${ACK_LEAD} "This session is out of sleep mode. ${modeDoes('wake-here')}"`)
    expect(ackOn('wake-here')).not.toContain('Sleep mode is off')
    expect(modeDoes('wake-here')).toContain('while every other session on this Mac sleeps on')
    expect(modeDoes('wake-here')).toContain('Sleep mode itself still ends at noon ET, and /wake or "I\'m up" ends it sooner for every session.')
  })

  test("names the mode, then says what it will and will not do, in its definition's own words", () => {
    for (const mode of MODES) {
      const d = MODE_DEF[mode]
      const said = ackOn(mode)
      expect(said.startsWith(`${ACK_LEAD} "${d.on ?? `${d.name} is on.`} `)).toBe(true)
      expect(said).toContain(`I will ${d.will}.`)
      expect(said).toContain(`I will not ${d.willNot}${d.refuses ? `: I refuse to ${d.refuses}` : ''}.`)
      expect(said).toContain(modeDoes(mode))
      // Two or three sentences after the name, never a paragraph.
      expect(modeDoes(mode).split(/(?<=\.)\s+/).length).toBeLessThanOrEqual(3)
    }
  })

  test('says which mode it replaced when another was on, and nothing when the same one is turned on again', () => {
    expect(ackOn('WINDING DOWN', { replaced: 'NO BUILD' })).toContain('Winding down is on. It replaces no build. I will')
    expect(ackOn('NO BUILD', { replaced: 'WINDING DOWN' })).toContain('No build is on. It replaces winding down. I will')
    expect(ackOn('WINDING DOWN', { replaced: 'WINDING DOWN' })).not.toContain('replaces')
    expect(ackOn('WINDING DOWN', { replaced: null })).not.toContain('replaces')
  })

  test('a place opens with what was switched, then what it does', () => {
    const first = 'Away is on in this session and 2 others.'
    expect(ackOn('away', { first })).toBe(`${ACK_LEAD} "${first} ${modeDoes('away')}"`)
  })

  test('several switches at once are one acknowledgement saying each, so the reply opens one way', () => {
    const both = acknowledge([ackOnSaid('NO BUILD'), ackOffSaid('WINDING DOWN')])
    expect(both.split('Open your reply').length - 1).toBe(1)
    expect(both).toContain(ackOnSaid('NO BUILD'))
    expect(both).toContain(ackOffSaid('WINDING DOWN'))
    expect(acknowledge([ackOnSaid('away')])).toBe(ackOn('away'))
    expect(acknowledge([])).toBe('')
    // Where another line already opens the reply, the acknowledgement follows it rather than opening.
    const after = acknowledge([ackOnSaid('NO BUILD')], { after: 'the line saying what waking did' })
    expect(after).not.toContain('Open your reply')
    expect(after).toBe(`Right after the line saying what waking did, add one short acknowledgement of the switch, in these words: "${ackOnSaid('NO BUILD')}"`)
  })

  test('sleep says it holds every result until you wake, never that it delivers as away does (#1284)', () => {
    expect(modeDoes('sleep')).toContain('hold every result for when you wake')
    expect(modeDoes('sleep')).toContain('hand you anything before you wake')
    expect(modeDoes('sleep')).not.toMatch(/quiet as when you are away/)
  })
  // #1935: at home a result whose app Dan said Not now to bringing forward goes where away sends
  // every result, in the one wording mod-kit keeps; the tool's name is only for Claude's note.
  test('home and away name the same private page, home only once bringing an app forward is declined (#1935)', () => {
    expect(modeDoes('away')).toContain(`deliver results as ${PRIVATE_PAGE}`)
    expect(modeDoes('home')).toContain(`or as ${PRIVATE_PAGE} when bringing that app forward is declined`)
    expect(modeDoes('home')).toContain('images and PDFs in Preview')
    for (const mode of ['home', 'away'] as const) expect(modeDoes(mode)).not.toContain(PAGE_TOOL)
  })
  test('sleep says how it ends, and waking opens with sleep mode being off (#1086)', () => {
    expect(ackOn('sleep')).toContain('Sleep mode is on. I will ')
    expect(ackOn('sleep')).toContain('It ends by itself at noon ET, and /wake or "I\'m up" ends it sooner.')
    expect(ackOn('wake')).toBe(`${ACK_LEAD} "Sleep mode is off. ${modeDoes('wake')}"`)
    // Where waking's own line opens the reply, the acknowledgement follows it.
    expect(acknowledge([ackOnSaid('wake')], { after: 'the line saying what waking did' })).toBe(
      `Right after the line saying what waking did, add one short acknowledgement of the switch, in these words: "Sleep mode is off. ${modeDoes('wake')}"`,
    )
  })

  test('turning a scope mode off says what it no longer stops', () => {
    expect(ackOff('WINDING DOWN')).toContain('Winding down is off.')
    expect(ackOff('WINDING DOWN')).toContain(MODE_DEF['WINDING DOWN'].willNot)
    expect(ackOff('NO BUILD')).toContain(MODE_DEF['NO BUILD'].willNot)
  })

  test("sleep mode says it changes no database beyond the night's lists, as it says of merges and deploys (#6116)", () => {
    expect(MODE_DEF.sleep.willNot).toContain("or merge, deploy or change a database beyond what the night's lists allow")
  })

  test('winding down says what its own guard refuses, in the words the refusal uses, and what finishing means', () => {
    const d = MODE_DEF['WINDING DOWN']
    // It starts nothing new, and says which starts its guard refuses outright.
    expect(d.willNot).toBe('start anything new')
    for (const words of Object.values(NEW_WORK)) expect(d.refuses).toContain(words)
    expect(d.will).toContain(FINISHED)
    const call = (tool: string, input: Record<string, unknown>) => newWork({ tool, input, commands: [], issues: [616] })?.what
    expect(call('Skill', { skill: 'next-issue' })).toBe(NEW_WORK.nextIssue)
    expect(call('EnterWorktree', {})).toBe(NEW_WORK.branch)
    expect(call('Agent', { prompt: 'Build #700' })).toBe(NEW_WORK.agent.replace('another issue', 'issue #700'))
  })
})
