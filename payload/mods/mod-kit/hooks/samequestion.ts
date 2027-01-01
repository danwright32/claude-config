import { stems } from './needsdan.ts'

export const wordsOf = (text: string): string[] =>
  text
    .toLowerCase()
    .replace(/['\u2018\u2019]/g, '')
    .split(/[^\p{L}\p{N}]+/u)
    .filter(word => word !== '')

const NAMED_MID_SENTENCE = /(?<=[\p{L}\p{N},;'")`] )["'`(]*\p{Lu}[\p{L}\p{N}]*/gu
const QUOTED_NAME = /`[^`\n]{1,60}`|"[^"\n]{1,60}"|\u201c[^\u201d\n]{1,60}\u201d/g
const PATH_OR_FILE = /[\p{L}\p{N}_-]+(?:[/.][\p{L}\p{N}_-]+)+/gu
const tellingApart = (text: string): Set<string> => {
  const numbers = wordsOf(text).filter(word => /\p{N}/u.test(word) || (word.length === 1 && word !== 'a' && word !== 'i'))
  const names = [NAMED_MID_SENTENCE, QUOTED_NAME, PATH_OR_FILE].flatMap(named => text.match(named) ?? [])
  return new Set([...numbers, ...wordsOf(names.join(' ')).filter(word => word.length > 1)])
}
export const namesAnother = (one: string, other: string): boolean => {
  const lacks = (from: string, to: string): boolean => {
    const there = new Set(wordsOf(to))
    return [...tellingApart(from)].some(word => !there.has(word))
  }
  return lacks(one, other) && lacks(other, one)
}

const SHARE_OF_SMALLER = 0.8
const SHARE_OF_BOTH = 0.5
export const sameChoice = (one: string, other: string): boolean => {
  const [a, b] = [stems(one), stems(other)]
  if (a.size === 0 || b.size === 0) return one.trim() !== '' && wordsOf(one).join(' ') === wordsOf(other).join(' ')
  const shared = [...a].filter(word => b.has(word)).length
  return shared / Math.min(a.size, b.size) >= SHARE_OF_SMALLER && shared / (a.size + b.size - shared) >= SHARE_OF_BOTH && !namesAnother(one, other)
}

const PLAIN_SHARED_MIN = 5
export const putPlainly = (plain: string, question: string, whole: string): boolean => {
  if (sameChoice(plain, question)) return true
  const [a, b] = [stems(plain), stems(whole)]
  const shared = [...a].filter(word => b.has(word)).length
  return shared >= PLAIN_SHARED_MIN && shared / a.size >= SHARE_OF_SMALLER && !namesAnother(plain, whole)
}
