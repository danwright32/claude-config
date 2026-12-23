type Literal = { text: string; from: number; to: number }

const QUOTES = new Set(['"', "'", '`'])
const ESCAPED: Record<string, string> = { n: '\n', t: '\t', r: '\r', '\n': '' }

const literalAt = (code: string, from: number): Literal | undefined => {
  const quote = code[from] as string
  const fence = quote !== '`' && code.startsWith(quote.repeat(3), from) ? quote.repeat(3) : quote
  const manyLines = fence.length === 3 || quote === '`'
  let text = ''
  for (let i = from + fence.length; i < code.length; i++) {
    const c = code[i] as string
    if (c === '\\' && i + 1 < code.length) {
      const next = code[++i] as string
      text += ESCAPED[next] ?? next
      continue
    }
    if (code.startsWith(fence, i)) return { text, from, to: i + fence.length }
    if (c === '\n' && !manyLines) return undefined
    text += c
  }
  return undefined
}

const literalsOf = (code: string): Literal[] => {
  const out: Literal[] = []
  for (let i = 0; i < code.length; i++) {
    if (!QUOTES.has(code[i] as string)) continue
    const literal = literalAt(code, i)
    if (!literal) continue
    out.push(literal)
    i = literal.to - 1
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
export const asTyped = (word: string): string => (PLAIN_WORD.test(word) ? word : /[$`]/.test(word) ? `"${word.replace(/(["\\])/g, '\\$1')}"` : `'${word.replace(/'/g, `'\\''`)}'`)

const COMMAND_ENDS = /&&|\|\||[;|&\n(){}]/
const SETTINGS = /^(?:\w+=\S*\s+)*/

export const codeLines = (code: string, startsCommand: RegExp): string[] => {
  const runs: string[][] = []
  let before: Literal | undefined
  for (const literal of literalsOf(code)) {
    const between = before && wordsBetween(code.slice(before.to, literal.from))
    if (between) runs[runs.length - 1]?.push(...between, literal.text)
    else runs.push([literal.text])
    before = literal
  }
  const texts = runs.flatMap(run => [...(run.length > 1 ? [run.map(asTyped).join(' ')] : []), ...run.filter(text => /\s/.test(text.trim()))])
  return texts.filter(text => text.split(COMMAND_ENDS).some(part => startsCommand.test(`${part.trim().replace(SETTINGS, '')} `)))
}
