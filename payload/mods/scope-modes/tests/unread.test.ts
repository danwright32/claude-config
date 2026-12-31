import { expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { asksNumbered } from '../hooks/answered.ts'
import { recordsAnswer, unreadMorningPicker } from '../hooks/unread.ts'

const zw = String.fromCodePoint(0x200b)
const none = () => false
const asked = (n: string) => ['3.1', '3.2'].includes(n)
const question = (text: string, labels: string[] = ['Keep it', 'Drop it']) => ({ question: text, header: 'Morning', multiSelect: false, options: labels.map(label => ({ label, description: 'What it does.' })) })

test("an offered number with words that are not that question's own records nothing", () => {
  const asksKeep = (n: string, words: string) => n === '3.1' && asksNumbered(words, { q: { text: 'Keep the old export flag?', repo: 'o/r', issue: 7, cwd: null }, repo: 'o/r' })
  expect(recordsAnswer([question('3.1 Keep the old export flag?')], asksKeep)).toBe(true)
  expect(recordsAnswer([question('3.1 Move the import step before the export?')], asksKeep)).toBe(false)
  expect(recordsAnswer([question('3.2 Keep the old export flag?')], asksKeep)).toBe(false)
  expect(unreadMorningPicker({ questions: [question(`3.1 Move the import${zw} step?`)] }, asksKeep)).toBeUndefined()
})

test("a picker's answer is recorded only when it names a number this session offered and asks that question in its own words", () => {
  expect(recordsAnswer([question('3.1 Keep the old export flag?')], asked)).toBe(true)
  // A second question of the call counts as the first does.
  expect(recordsAnswer([question('Anything else?'), question('3.2 Drop the table?')], asked)).toBe(true)
  // A number nobody offered, a number mid sentence, and a picker of no number record nothing.
  expect(recordsAnswer([question('3.9 Keep the old export flag?')], asked)).toBe(false)
  expect(recordsAnswer([question('About 3.1: keep the old export flag?')], asked)).toBe(false)
  expect(recordsAnswer([question('File these?', ['1.1 Rename the flag', 'None'])], asked)).toBe(false)
  expect(recordsAnswer([question('Keep the old export flag?')], asked)).toBe(false)
  // With nothing offered this session, and with no list of questions, nothing is recorded.
  expect(recordsAnswer([question('3.1 Keep the old export flag?')], none)).toBe(false)
  expect(recordsAnswer(undefined, asked)).toBe(false)
  expect(recordsAnswer('3.1 not a list', asked)).toBe(false)
})

test('a recorded picker he could not read as written is refused, in words that say what is at fault and how to ask', () => {
  const refused = unreadMorningPicker({ questions: [question(`3.1 Keep the old${zw} export flag?`)] }, asked)
  expect(refused).toContain('The question would not reach Dan as written: character 17 of it is U+200B, a zero width space')
  expect(refused).toContain('nothing was asked and nothing is recorded')
  expect(refused).toContain('in more than one picker')
  // Every field the dialog gets is judged: an answer, a field beside the questions, a second question.
  expect(unreadMorningPicker({ questions: [question('3.1 Keep it?', [`Rename${zw} the flag`])] }, asked)).toContain('Field "options" of the question would not reach Dan as written')
  expect(unreadMorningPicker({ title: `Morning${zw}`, questions: [question('3.1 Keep the old export flag?')] }, asked)).toContain('Field "title" would not reach Dan as written')
  expect(unreadMorningPicker({ questions: [question('3.1 Keep the old export flag?'), question(`And${zw} this?`)] }, asked)).toContain('Question 2 would not reach Dan as written')
  // Too long for the dialog to show whole, and markup a surface hides.
  expect(unreadMorningPicker({ questions: [question(`3.1 ${'word '.repeat(400)}`)] }, asked)).toContain('UTF-16 code units')
  expect(unreadMorningPicker({ questions: [question('3.1 Keep <flag> as it is?')] }, asked)).toContain('it holds "<flag>"')
})

test('a picker he can read, and one whose answer is not recorded here, are let through', () => {
  expect(unreadMorningPicker({ questions: [question('3.1 Keep the old export flag?')] }, asked)).toBeUndefined()
  // Not this mod's to judge: nothing is recorded from it.
  expect(unreadMorningPicker({ questions: [question(`Keep the old${zw} export flag?`)] }, asked)).toBeUndefined()
  expect(unreadMorningPicker({ questions: [question(`3.1 Keep the old${zw} export flag?`)] }, none)).toBeUndefined()
  expect(unreadMorningPicker({}, asked)).toBeUndefined()
})
