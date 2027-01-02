import { expect } from 'claude-code/testing'
import { test } from './hang-ceiling.ts'
import { shellMarks, type ShellMark } from '../hooks/shellquotes.ts'

const LETTER: Record<ShellMark, string> = { bare: '.', opens: '<', closes: '>', single: 's', double: 'd', escapes: '\\', escaped: 'x' }
const said = (line: string): string => {
  const { marks, closed } = shellMarks(line)
  return `${marks.map(mark => LETTER[mark]).join('')}${closed ? '' : ' left open'}`
}

test('inside single quotes every character is text, a double quote and a backslash included', () => {
  expect(said(`a 'b "c' d`)).toBe('..<ssss>..')
  expect(said(`'a\\'b`)).toBe('<ss>.')
  expect(said(`'a\\\nb'`)).toBe('<ssss>')
})

test('inside double quotes a single quote is text and the quote closes at the next double quote', () => {
  expect(said(`"a 'b" c`)).toBe('<dddd>..')
  expect(said(`x="it's" y='say "hi"'`)).toBe('..<dddd>...<ssssssss>')
})

test('outside single quotes a backslash escapes the next character, whatever it is', () => {
  expect(said(`a\\'b \\"c`)).toBe('.\\x..\\x.')
  expect(said(`"a\\"b\\c"`)).toBe('<d\\xd\\x>')
  expect(said(`a\\\nb "c\\\nd"`)).toBe('.\\x..<d\\xd>')
  expect(said('a\\\\"b"')).toBe('.\\x<d>')
})

test('a backslash that ends the line escapes nothing', () => {
  expect(said('"a\\')).toBe('<dd left open')
  expect(said(`'a' b\\`)).toBe('<s>...')
})

test('a quote that never closes is said so, and every character still gets a mark', () => {
  expect(said(`a 'b`)).toBe('..<s left open')
  expect(said(`a "b 'c'`)).toBe('..<ddddd left open')
  expect(said(`'a' "b"`)).toBe('<s>.<d>')
  expect(shellMarks(`x 'y' "z\\"" \\q`).marks).toHaveLength(14)
})

test("a $ in front of a quote changes nothing: $'a\\'b' is read as plain single quotes, so its last quote opens one", () => {
  expect(said(`$'a\\'b'`)).toBe('.<ss>.< left open')
  expect(said(`$"a"`)).toBe('.<d>')
})
