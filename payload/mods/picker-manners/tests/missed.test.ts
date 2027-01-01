import { expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { askAgainNote, NOTHING_MISSED, afterMissed, asksForPicker, isWanted, lastAsked, missedFrom, type Missed, type MissedEvent } from '../hooks/missed.ts'

const after = (...events: MissedEvent[]): Missed => events.reduce(afterMissed, NOTHING_MISSED)
const SAVE = 'Save the new version of the Harbor intake job to the live account now, after its real test?'
const SAVE_REWORDED = 'The real test of the Harbor intake job passed. Save its new version to the live account now?'
const MONITORS = 'Create two monitors for the Lantern import, on the usual alert rule?'

test('messages that say a picker is missing, ask for one or ask for none are told from the ones about something else (#6126, #6161)', async () => {
  for (const text of [
    'no picker?',
    'No picker??',
    'why no picker?',
    'hmm, still no picker?',
    "before we start, why didn't you give me manual step cards or pickers?",
    '[Image #9] why was the picker refused? are you fixing that?',
    '[Image #10] why was the picker not shown here?',
    'Ok so give me the pickers?',
    'Are you going to give me the picker?',
    "actually don't do it yet. ask me again in a picker",
    'Ask me with a picker before removing anything.',
    'where is the picker?',
    "where's my picker",
    'where did the picker go?',
    "I didn't see a picker",
    'I never got a picker for that',
    'there was no picker',
    'the picker never showed up',
    'the picker is missing',
    'can I have the picker?',
    'picker please',
    'you never showed me a picker',
    'you never asked me with a picker',
    'never ask me without a picker',
    "don't ask me anything without giving me a picker",
    "don't do anything until you give me a picker",
    'You asked that without a picker',
    'you put it in plain text instead of a picker',
    "why don't you show me pickers anymore?",
    'why do you keep skipping the picker?',
    'you turned off the picker',
    "don't skip the picker",
    'stop asking me without a picker',
    'you forgot the picker',
    'you asked, but no picker',
    'sessions ask without a picker and I miss it',
    'you just skip the picker',
    'you ask in text and skip the picker',
    'no picker for that last one',
    'you should have used a picker',
    'did you turn off pickers?',
    'stop hiding the picker',
    'no picker, why?',
    'no picker again',
    'I should not have to ask for a picker',
    "don't use plain text, use a picker",
    "don't use plain text use a picker",
    "don't ask me anything outside a picker",
    'never ask me anything except in a picker',
    'no picker at all',
    'no picker popped up',
    'no picker on that one',
    'again no picker',
    'no picker, again',
    'No picker. Why?',
    'no picker today?',
    'The session stopped and put the question in text instead of a picker',
    'tell me why you asked without a picker',
    "don't make me ask for a picker",
    'no picker',
    'No pickers',
    'No picker.',
    'No picker!',
    'ok no picker.',
    'no picker for this',
    'no picker for the merge question',
    'no picker for the last one',
    'no picker for the merge question. Build the rest.',
    'no picker just now',
    'No picker, you just typed it out',
    'no picker. I never saw the question',
    'No picker. Ask me again.',
    'No picker. Tell me where it went.',
    'No picker. Do you see one?',
    'there was no picker tonight',
    'no picker tonight either',
    'just do it and skip the picker',
    'Claude stopped and put it in plain text instead of a picker',
    'Claude stopped, then put it in plain text instead of a picker',
    'Build it and ask me in plain text instead of a picker',
    'skip the picker for the small ones. But where is the picker for the merge?',
    'There was no picker, please ask me again',
    'No picker. I never saw the question. Use plain words.',
    'No picker, you just typed it out. Do better.',
    'How could you forget the picker?',
    'Why would you skip the picker?',
    'I never told you to skip the picker',
    'no picker you just ask in text',
    'No picker today, you just typed it out',
    'You ask in plain text, never use a picker.',
    'It did this again: skip the picker, build it, move on',
    'You... skip the picker.',
    'I was expecting a picker',
    'I expected a picker here',
    'what happened to the picker?',
    'What happened to the pickers today?',
    "What's happened to the picker?",
    "I'm expecting a picker",
    "I'd expected a picker",
    "I've been expecting a picker",
    'Wait\u2026 where is the picker?',
    'Why did you do that\u2026 picker please',
    'skip the picker?!',
    'No picker. Just ask me in a picker.',
    'No picker. Just do it properly next time.',
    'No picker, again. Just ask.',
    'No picker. Do you see one? Just ask.',
    'there was no picker, just ask me',
    'No picker thanks to you',
    'drop me a picker please',
    'can you stop giving me pickers',
    'Forget it, just ask me with a picker',
    'no need for a picker',
    'never showing me a picker',
    'No picker needed?',
    'no pickers tonight',
    'From now on, no pickers.',
    'no pickers, thanks. Build it.',
    'don\'t show me a picker for this',
    'I said no picker, just decide',
    'why not just skip the picker?',
    'ask me in plain text instead of a picker',
    "You shouldn't use a picker for this",
    "I don't need to see a picker for this",
    "No picker. We're still in sleep mode. Just ask",
    'no picker, just ask',
    'No picker! Just go ahead.',
    'ok no picker, just decide',
    'No pickers... just build it.',
    "don't show me a picker",
    'Do not give me pickers here',
    "please just don't use a picker here",
    "don't ask me with a picker again",
    'never ask me with a picker',
    'skip the picker',
    'Yes, skip the picker. Build it.',
    'never mind the picker',
    'why no picker? never mind, no picker needed',
    'no picker necessary',
    'ok no more pickers please',
    'no picker thanks',
    'no picker from now on',
    'I do not want a picker',
    "I don't need any more pickers today",
  ])
    expect([text, asksForPicker(text)]).toEqual([text, true])
  for (const text of [
    '',
    'yes',
    'why are you showing me a picker for this?',
    "there's an issue to update what the picker looks like and says, right? to make it clearer?",
    'where is the picker code?',
    'the picker manners mod is missing a test',
    'how many pickers per day did we count?',
    'I answered the picker',
    'drop a picker here',
    'stop showing me pickers',
    'stop using pickers',
    'just ask',
    'why not merge it?',
    'why do you keep giving me pickers?',
    'you keep giving me pickers for small things',
  ])
    expect([text, asksForPicker(text)]).toEqual([text, false])
})

test('the question refused last is wanted once he asks for the picker, reworded or not, and no other is (#6126)', async () => {
  const asked = after({ kind: 'refused', questions: [MONITORS] }, { kind: 'refused', questions: [SAVE] }, { kind: 'typed', text: 'no picker?' })
  expect(isWanted(asked, SAVE)).toBe(true)
  expect(isWanted(asked, SAVE_REWORDED)).toBe(true)
  expect(isWanted(asked, MONITORS)).toBe(false)
  expect(isWanted(after({ kind: 'refused', questions: [SAVE] }), SAVE)).toBe(false)
  expect(isWanted(after({ kind: 'refused', questions: [SAVE] }, { kind: 'typed', text: 'no picker?' }, { kind: 'refused', questions: [MONITORS] }), MONITORS)).toBe(false)
  expect(isWanted(after({ kind: 'typed', text: 'no picker?' }, { kind: 'refused', questions: [SAVE] }), SAVE)).toBe(false)
})

test('one that names another thing or another number in the same words is another question (#6126)', async () => {
  const asked = after({ kind: 'refused', questions: ['Add week 1 of the four weekly checks to your list, with its reminder at 9 AM?'] }, { kind: 'typed', text: 'why no picker?' })
  expect(isWanted(asked, 'Add week 1 of the four weekly checks to your list, with a reminder at 9 AM?')).toBe(true)
  expect(isWanted(asked, 'Add week 3 of the four weekly checks to your list, with its reminder at 9 AM?')).toBe(false)
  expect(isWanted(after({ kind: 'refused', questions: ['Delete the Harbor branch?'] }, { kind: 'typed', text: 'no picker?' }), 'Delete the Quarry branch?')).toBe(false)
  const branch = (name: string) => `Delete the branch ${name} now that its change is merged and its checks are green?`
  for (const [one, other] of [['fix/harbor-import', 'fix/quarry-import'], ['harbor.csv', 'quarry.csv'], ['`harbor`', '`quarry`'], ['"harbor import"', '"quarry import"']] as const) {
    const wanted = after({ kind: 'refused', questions: [branch(one)] }, { kind: 'typed', text: 'no picker?' })
    expect([one, isWanted(wanted, branch(one)), isWanted(wanted, branch(other))]).toEqual([one, true, false])
  }
  expect(isWanted(after({ kind: 'refused', questions: ['ok?'] }, { kind: 'typed', text: 'no picker?' }), 'Is it on?')).toBe(false)
})

test('it is spent once he answers it, and one he answered is never wanted again (#6126)', async () => {
  const asked = after({ kind: 'refused', questions: [SAVE] }, { kind: 'typed', text: 'no picker?' })
  const answered = afterMissed(asked, { kind: 'answered', question: SAVE_REWORDED })
  expect(isWanted(answered, SAVE)).toBe(false)
  expect(isWanted(afterMissed(answered, { kind: 'typed', text: 'no picker?' }), SAVE)).toBe(false)
  expect(isWanted(afterMissed(asked, { kind: 'answered', question: MONITORS }), SAVE)).toBe(true)
})

test('one message lets one question through, whether it was refused or put to him in plain words (#6126)', async () => {
  const PLAIN = 'Want me to list the files in the Harbor reports folder once, using the uploads connection?'
  const PICKER = 'For the import plan, can I list the files in the Harbor reports folder once, using the uploads connection? It reads names only.'
  const both = after({ kind: 'refused', questions: [SAVE] }, { kind: 'said', reply: `It works.\n\n${PLAIN}` }, { kind: 'typed', text: 'where is the picker?' })
  expect([isWanted(both, SAVE), isWanted(both, PICKER), isWanted(both, MONITORS)]).toEqual([true, true, false])
  const answered = afterMissed(both, { kind: 'answered', question: PICKER })
  expect([isWanted(answered, SAVE), isWanted(answered, PICKER)]).toEqual([false, false])
})

test('no later message takes a request back, one that wants no picker included (#6126)', async () => {
  const asked = after({ kind: 'refused', questions: [SAVE] }, { kind: 'typed', text: 'no picker?' })
  for (const text of ['no picker, just ask', 'stop showing me pickers', 'the header is wrong too', 'you never showed me a picker', 'you keep giving me pickers for small things', 'no picker'])
    expect([text, isWanted(afterMissed(asked, { kind: 'typed', text }), SAVE)]).toEqual([text, true])
  expect(isWanted(after({ kind: 'refused', questions: [SAVE] }, { kind: 'typed', text: 'see <pasted_content id="a">no picker?</pasted_content id="a">' }), SAVE)).toBe(false)
})

test('the last thing a reply asks is read from its end, and a reply that asks nothing keeps the one before (#6126)', async () => {
  expect(lastAsked('Done.\n\nShould I merge it now?')).toBe('Should I merge it now?')
  expect(lastAsked('Is it on? It is. Want me to turn it off?\n')).toBe('Want me to turn it off?')
  expect(lastAsked('```\nis this code?\n```\nAll done.')).toBeUndefined()
  expect(lastAsked('> is this a quote?\nAll done.')).toBeUndefined()
  expect(lastAsked(`Why did it fail? ${'It ran out of room. '.repeat(60)}`)).toBeUndefined()
  const kept = after({ kind: 'said', reply: 'Want me to list the files in the Harbor reports folder once?' }, { kind: 'said', reply: 'It is Friday.' })
  expect(kept.plain).toBe('Want me to list the files in the Harbor reports folder once?')
})

test('a record that is not one this mod wrote is read as nothing missed (#6126)', async () => {
  for (const kept of [undefined, null, 7, 'x', [], { refused: 'x', plain: 3, wanted: 1 }]) expect(missedFrom(kept)).toEqual(NOTHING_MISSED)
  const real = after({ kind: 'refused', questions: [SAVE] }, { kind: 'said', reply: 'Shall I merge it?' }, { kind: 'typed', text: 'no picker?' })
  expect(missedFrom(JSON.parse(JSON.stringify(real)))).toEqual(real)
})

test('a record kept before refusals said what they were for gets a line that holds for any of them, and a kind this mod never wrote is read as none (#6182)', async () => {
  for (const kept of [{ refused: [SAVE] }, { refused: [SAVE], because: 'toString' }]) {
    const before = missedFrom(kept)
    expect(before).toEqual({ refused: [SAVE] })
    const line = askAgainNote(before, afterMissed(before, { kind: 'typed', text: 'no picker?' })) ?? ''
    for (const part of ['Put right anything its refusal named besides its reason', 'is not checked this once', 'every other check still holds']) expect(line).toContain(part)
  }
})

test('what each refusal was for is kept with the question, and a later one replaces it (#6182)', async () => {
  const unread = after({ kind: 'refused', questions: [SAVE], because: 'unread' }, { kind: 'typed', text: 'no picker?' })
  expect(missedFrom(JSON.parse(JSON.stringify(unread)))).toEqual(unread)
  expect(unread.wanted?.because).toBe('unread')
  expect(afterMissed(unread, { kind: 'refused', questions: [MONITORS], because: 'reason' })).toEqual({ refused: [MONITORS], because: 'reason', wanted: { refused: [SAVE], because: 'unread' } })
})

const STALE = 'The harbor database is stale. Should I go ahead with that plan today?'
const DROP = 'Drop the quarry tables without a backup. Should I go ahead with that plan today?'
const LONG_STALE = `The harbor database is stale. Its copy is a week old. ${'The registry reads it every hour. '.repeat(50)}Should I go ahead with that plan today?`
const wants = (question: string, because: 'reason' | 'several' | 'prefilled' | 'unread') => after({ kind: 'refused', questions: [question], because }, { kind: 'typed', text: 'no picker?' })

test('one closing sentence in common never makes two questions the same, whatever the first was refused for (#6182)', async () => {
  for (const because of ['reason', 'several', 'prefilled', 'unread'] as const)
    for (const [refused, other] of [[STALE, DROP], [DROP, STALE], [LONG_STALE, DROP]] as const) {
      expect([because, other, isWanted(wants(refused, because), other)]).toEqual([because, other, false])
      expect(afterMissed(wants(refused, because), { kind: 'answered', question: other }).refused).toEqual([refused.trim()])
    }
})

test('a question cut down from one he could not read is the same only where every sentence of it comes from that one (#6182)', async () => {
  const unread = wants(LONG_STALE, 'unread')
  for (const cut of [STALE, 'Should I go ahead with that plan today?', 'Its copy is a week old.\nShould I go ahead with that plan today?']) expect([cut, isWanted(unread, cut)]).toEqual([cut, true])
  for (const other of [`${STALE} Its tables go too.`, 'The harbor database is not stale. Should I go ahead with that plan today?', 'Should I go ahead with that plan today, and drop its copy?', 'The harbor database is stale.', 'Its copy is a week old.'])
    expect([other, isWanted(unread, other)]).toEqual([other, false])
  expect(isWanted(wants(LONG_STALE, 'reason'), STALE)).toBe(false)
})

test('a question set in bold, quotes or brackets still asks when it is cut down (#6182)', async () => {
  for (const [open, close] of [['**', '**'], ['"', '"'], ['\u201c', '\u201d'], ['(', ')'], ['_', '_'], ['`', '`']] as const) {
    const asks = `${open}Should the registry keep that log for 7 days?${close}`
    const unread = wants(`${open}The harbor log is long.${close} ${'The registry reads it every hour. '.repeat(50)}${asks}`, 'unread')
    for (const cut of [asks, 'Should the registry keep that log for 7 days?', `The harbor log is long. ${asks}`]) expect([cut, isWanted(unread, cut)]).toEqual([cut, true])
  }
})

test('the line never says to keep a sentence he could not read by itself (#6182)', async () => {
  const noteOf = (question: string, because: 'several' | 'prefilled' | 'unread') => {
    const before = after({ kind: 'refused', questions: [question], because })
    return askAgainNote(before, afterMissed(before, { kind: 'typed', text: 'no picker?' })) ?? ''
  }
  for (const alone of [`For o/r#12, should the registry keep ${'every one of the old records '.repeat(60)}for 7 days?`, 'It is for o/r#12. Should the registry keep [the harbor log](https://a.example/log) for 7 days?'])
    for (const because of ['unread', 'several', 'prefilled'] as const) {
      const line = noteOf(alone, because)
      expect(line).toContain('give it a true reason')
      expect(line).not.toMatch(/word for word|is not checked/)
    }
  const marked = noteOf('It is for o/r#12. Read [the harbor log](https://a.example/log). Should the registry keep that log for 7 days?', 'unread')
  expect(marked).toContain('word for word: "Should the registry keep that log for 7 days?"')
  expect(marked).toContain('leave out')
  expect(noteOf(`It is for o/r#12. ${LONG_STALE}`, 'several')).toContain('word for word: "Should I go ahead with that plan today?"')
  expect(noteOf(STALE, 'several')).not.toContain('word for word')
})
