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

export const codeLines = (code: string, startsCommand: RegExp, takesText: (program: string) => boolean, python: boolean): string[] => {
  const runs: string[][] = []
  let before: Literal | undefined
  for (const literal of python ? pythonLiterals(code) : otherLiterals(code)) {
    const between = before && wordsBetween(code.slice(before.to, literal.from))
    if (between) runs[runs.length - 1]?.push(...between, literal.text)
    else runs.push([literal.text])
    before = literal
  }
  const starts = (part: string): boolean => startsCommand.test(`${part.trim().replace(SETTINGS, '')} `)
  const holdsCommand = (text: string): boolean => /\s/.test(text.trim()) && text.split(COMMAND_ENDS).some(starts)
  return runs.flatMap(run => {
    const joined = run.map(asTyped).join(' ')
    const whole = run.length > 1 && starts(joined) ? [joined] : []
    return whole.length && takesText(run[0] as string) ? whole : [...whole, ...run.filter(holdsCommand)]
  })
}
