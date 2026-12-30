import { pythonText, quotedEnd } from './mod-kit/quoted.ts'

type Literal = { text: string; from: number; to: number }

const ESCAPED: Record<string, string> = { n: '\n', t: '\t', r: '\r', '\n': '' }
const unescaped = (text: string): string => text.replace(/\\([\s\S])/g, (_, c: string) => ESCAPED[c] ?? c)

const TRIPLE = /^(['"])\1\1$/
const pythonLiterals = (code: string): Literal[] =>
  pythonText(code).flatMap(({ kind, from, to }) => {
    if (kind === 'comment') return []
    const before = code.slice(Math.max(0, from - 3), from)
    const fence = TRIPLE.test(before) ? before : (code[from - 1] as string)
    return code.startsWith(fence, to) ? [{ text: unescaped(code.slice(from, to)), from: from - fence.length, to: to + fence.length }] : []
  })

const TEMPLATE = /`(?:[^`\\]|\\[\s\S])*`/y
const endOfLiteral = (code: string, i: number): number => {
  if (code[i] !== '`') return quotedEnd(code, i, 'code')
  TEMPLATE.lastIndex = i
  return TEMPLATE.test(code) ? TEMPLATE.lastIndex - 1 : -1
}
const otherLiterals = (code: string): Literal[] => {
  const out: Literal[] = []
  for (let i = 0; i < code.length; i++) {
    const end = endOfLiteral(code, i)
    if (end < 0) continue
    out.push({ text: unescaped(code.slice(i + 1, end)), from: i, to: end + 1 })
    i = end
  }
  return out
}

const STRING_PREFIX = /(?<![\w$])[rbfu]{1,2}$/i
const NEXT_IN_LIST = /^\s*,((?:\s*\*?[\w.$]+(?:\[[^\]]*\])?(?:\([^()]*\))?\s*,)*)\s*[[(]?\s*$/
const UNKNOWN_WORD = '$VALUE'

const wordsBetween = (gap: string): string[] | undefined => {
  const values = NEXT_IN_LIST.exec(gap.replace(STRING_PREFIX, ''))?.[1]
  return values?.split(',').slice(0, -1).map(() => UNKNOWN_WORD)
}

const PLAIN_WORD = /^[\w@%+=:,./~-]+$/
export const asTyped = (word: string): string => (PLAIN_WORD.test(word) ? word : /[$`]/.test(word) ? `"${word.replace(/["\\`]|\$(?=\()/g, '\\$&')}"` : `'${word.replace(/'/g, `'\\''`)}'`)

const COMMAND_ENDS = /&&|\|\||[;|&\n(){}]/
const SETTINGS = /^(?:\w+=\S*\s+)*/

const JOINED_ON = /^\s*(?:\+|%|\.\s*(?:concat|format|join)\b)/
const MORE_ITEMS = /^\s*(?:,\s*[^\s\])},]|[\])]\s*(?:\+|\.\s*concat\b))/
const NAMES_GIT = /(?:^|[\s;&|(/])git\s/

export const codeLines = (code: string, startsCommand: RegExp, takesText: (program: string) => boolean, python: boolean): string[] => {
  const runs: { words: string[]; more: boolean }[] = []
  let before: Literal | undefined
  const ends = (after: string) => {
    const run = runs[runs.length - 1]
    if (run) run.more = JOINED_ON.test(after) || (run.words.length > 1 && MORE_ITEMS.test(after))
  }
  for (const literal of python ? pythonLiterals(code) : otherLiterals(code)) {
    const gap = before && code.slice(before.to, literal.from)
    const between = gap === undefined ? undefined : wordsBetween(gap)
    if (between) runs[runs.length - 1]?.words.push(...between, literal.text)
    else {
      if (gap !== undefined) ends(gap)
      runs.push({ words: [literal.text], more: false })
    }
    before = literal
  }
  if (before) ends(code.slice(before.to))
  const starts = (part: string): boolean => startsCommand.test(`${part.trim().replace(SETTINGS, '')} `)
  const holdsCommand = (text: string): boolean => /\s/.test(text.trim()) && text.split(COMMAND_ENDS).some(starts)
  const linesOf = (run: readonly string[]): string[] => {
    const joined = run.map(asTyped).join(' ')
    const whole = run.length > 1 && starts(joined) ? [joined] : []
    return whole.length && takesText(run[0] as string) ? whole : [...whole, ...run.filter(holdsCommand)]
  }
  return runs.flatMap(({ words, more }) => {
    const lines = linesOf(words)
    if (!more) return lines
    const longer = linesOf(words.length > 1 ? [...words, UNKNOWN_WORD] : [`${words[0]} ${UNKNOWN_WORD}`])
    return [...lines, ...longer.filter(line => NAMES_GIT.test(line) && !lines.includes(line))]
  })
}
