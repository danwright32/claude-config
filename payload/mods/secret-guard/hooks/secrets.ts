import { pythonText } from './mod-kit/quoted.ts'

// The secret guard's rules, kept apart from the hooks so each is tested on its own (claude-config#607).

// A name that says its value is a secret: one of these words as a whole underscore separated part
// of it, so GITHUB_TOKEN and OPENAI_API_KEY count while KEYBOARD_LAYOUT and TOKENIZER_DIR do not.
const SECRET_NAME = /(?:^|_)(?:TOKEN|TOKENS|KEY|KEYS|APIKEY|SECRET|SECRETS|PASSWORD|PASSWD)(?:_|$)/i

// Shapes of secrets this Mac may never have seen: GitHub, Anthropic, Slack, Supabase, JWT.
// Each needs its full length, so a masked value like gho_**** (L691) is not one.
const SHAPES: readonly RegExp[] = [
  /\b(?:ghp|gho|ghu|ghs|ghr)_[A-Za-z0-9]{36,}\b/g,
  /\bgithub_pat_[A-Za-z0-9_]{60,}\b/g,
  /\bsk-ant-[A-Za-z0-9_-]{32,}/g,
  /\bxox[abprs]-[A-Za-z0-9-]{10,}/g,
  /\bsbp_[A-Za-z0-9]{40,}\b/g,
  /\beyJ[A-Za-z0-9_-]{10,}\.eyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}/g,
]

const REDACTED = '[REDACTED]'
const MIN_VALUE = 8

// Wording settled with Dan, 2026-10-03 (docs/mods-design.md).
export const SAFE_WAY = 'Check it without printing: test -n, its length, or gh auth status.'
export const NAMES_ONLY = 'List the names only: typeset + in zsh, or compgen -e in bash.'
const EVERY_VARIABLE = 'every environment variable'
export const safeWayFor = (what: string): string => (what === EVERY_VARIABLE ? NAMES_ONLY : SAFE_WAY)
const refusal = (what: string, safeWay: string): string => `Blocked: this would print ${what}. ${safeWay}`
export const commandRefusal = (what: string): string => refusal(what, safeWayFor(what))
export const refusalShownOnScreen = (what: string): string => refusal(what, SAFE_WAY)

export const isEnvFile = (path: string): boolean => {
  const base = path.split('/').pop() ?? ''
  if (!/^\.env(\..+)?$/.test(base)) return false
  return !/\.(example|sample|template|dist)$/.test(base)
}

const hasShape = (text: string): boolean => SHAPES.some(re => new RegExp(re.source).test(text))

// A value worth guarding: long enough not to match ordinary text, and not a path or a sentence.
const guardable = (v: string): boolean => v.length >= MIN_VALUE && !v.startsWith('/') && !/\s/.test(v)

const unquote = (v: string): string => {
  const t = v.trim()
  if (t.length >= 2 && (t[0] === '"' || t[0] === "'") && t[t.length - 1] === t[0]) return t.slice(1, -1)
  return t
}

// Values from a .env file: those under a secret's name, and any value shaped like a token. Ordinary
// config (a port, a site URL) is left out, or every file that mentions it would be refused.
export const secretsFromEnvText = (text: string): string[] => {
  const out: string[] = []
  for (const line of text.split('\n')) {
    const m = /^\s*(?:export\s+)?([A-Za-z_][A-Za-z0-9_]*)\s*=\s*(.*)$/.exec(line)
    if (!m) continue
    const name = m[1] ?? ''
    const value = unquote(m[2] ?? '')
    if (!guardable(value)) continue
    if (SECRET_NAME.test(name) || hasShape(value)) out.push(value)
  }
  return out
}

// Values from `env` output: only those under a secret's name.
export const secretsFromEnvList = (text: string): string[] => {
  const out: string[] = []
  for (const line of text.split('\n')) {
    const i = line.indexOf('=')
    if (i <= 0) continue
    const name = line.slice(0, i)
    const value = line.slice(i + 1)
    if (/^[A-Za-z_][A-Za-z0-9_]*$/.test(name) && SECRET_NAME.test(name) && guardable(value)) out.push(value)
  }
  return out
}

const escapeRe = (s: string): string => s.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')

// Every spelling a value can reach output in: as written, and percent encoded with either case of
// hex (L741). A shape match cannot see an encoded value, so these are matched as text.
const spellings = (v: string): string[] => {
  const enc = encodeURIComponent(v)
  return [...new Set([v, enc, enc.replace(/%[0-9A-F]{2}/g, s => s.toLowerCase())])]
}

const safeDecode = (s: string): string => {
  try {
    return decodeURIComponent(s.replace(/\+/g, ' '))
  } catch {
    return s
  }
}

export const scrub = (text: string, values: readonly string[]): { text: string; count: number } => {
  let out = text
  let count = 0
  const known = [...values].filter(guardable).sort((a, b) => b.length - a.length)
  for (const v of known) {
    for (const s of spellings(v)) {
      const re = new RegExp(escapeRe(s), 'g')
      out = out.replace(re, () => {
        count++
        return REDACTED
      })
    }
  }
  for (const re of SHAPES) {
    out = out.replace(new RegExp(re.source, 'g'), () => {
      count++
      return REDACTED
    })
  }
  // A token percent encoded inside a URL or a query: decode each run of URL characters that holds
  // an escape, and redact the run whole when what it decodes to carries a token's shape. One pass
  // over maximal runs, so the cost is linear in the text: a pattern that could start anywhere and
  // look ahead for a % rescanned every long run once per position (lessons review, L353).
  out = out.replace(/[A-Za-z0-9._~+%\-]+/g, run => {
    if (!/%[0-9A-Fa-f]{2}/.test(run) || !hasShape(safeDecode(run))) return run
    count++
    return REDACTED
  })
  return { text: out, count }
}

export const findKnownSecret = (text: string, values: readonly string[]): boolean => {
  const known = values.filter(guardable)
  if (known.some(v => spellings(v).some(s => text.includes(s)))) return true
  return hasShape(text) || hasShape(safeDecode(text))
}

/** One simple command as mod-kit's reader gives it: its words, and the marks this guard reads. */
export type Read = { words: string[]; pipedFrom?: string[]; substitution?: true; behind?: string[]; env?: string[]; unread?: string; literal?: boolean[]; unexpanded?: boolean[]; language?: string; program?: { text: string; stdin?: true } | { unreadable: string }; heredocs?: unknown[] }

const CAPTURED_GH_TOKEN =/\b[A-Za-z_][A-Za-z0-9_]*=\$\(\s*gh\s+auth\s+token\b[^)]*\)/g
const READERS_SINCE_5412 = new Set([
  'base64', 'base32', 'rev', 'diff', 'sdiff', 'comm', 'fold', 'fmt', 'pr', 'expand', 'unexpand', 'hexdump',
  'perl', 'ruby',
])
const READERS = new Set([
  'cat', 'head', 'tail', 'less', 'more', 'bat', 'nl', 'strings', 'xxd', 'od', 'tac',
  'grep', 'egrep', 'fgrep', 'rg', 'awk', 'sed', 'cut', 'sort', 'uniq', 'tr', 'jq', 'column', 'paste',
  ...READERS_SINCE_5412,
])

const PROGRAM_FIRST = new Set(['grep', 'egrep', 'fgrep', 'rg', 'awk', 'sed', 'jq'])
const PROGRAM_FLAGS = new Set(['-e', '--regexp', '-f', '--file', '--expression'])
const PROGRAM_IN_A_CLUSTER = new Set(['grep', 'egrep', 'fgrep', 'rg', 'awk', 'sed'])
const PROGRAM_BY_LONG_FLAG = /^--(?:regexp|file|expression)=/
const CLUSTER_WITH_PROGRAM = /^-[A-Za-z]*[ef]/
const CLUSTER_ENDING_IN_PROGRAM = /^-[A-Za-z]*[ef]$/
const STDIN_JOINED_TO_NAME = /^\d*<(?=[^<(&])/
const OUTPUT_TO_THE_NEXT_WORD = /^(?:\d*>>?\|?|&>>?|>&)$/
const BASE64_WRITES_THE_NEXT_WORD = /^(?:-o|--output)$/

type Word = { text: string; at: number; flagValue?: true }
const programFollows = (head: string, flag: Word | undefined): boolean =>
  !!flag && !flag.flagValue && PROGRAM_IN_A_CLUSTER.has(head) && (PROGRAM_FLAGS.has(flag.text) || CLUSTER_ENDING_IN_PROGRAM.test(flag.text))
const fileWords = (head: string, words: string[]): Word[] => {
  const args: Word[] = []
  let end = -1
  for (const [i, typed] of words.slice(1).entries()) {
    const text = typed.replace(STDIN_JOINED_TO_NAME, '')
    const flagValue = end < 0 && programFollows(head, args[i - 1])
    if (end < 0 && !flagValue && text === '--') end = i
    args.push({ text, at: i + 1, ...(flagValue ? { flagValue: true as const } : {}) })
  }
  const before = end < 0 ? args : args.slice(0, end)
  const flags = before.filter(a => a.text.startsWith('-')).map(a => a.text)
  const operands = [...before.filter(a => !a.text.startsWith('-')), ...(end < 0 ? [] : args.slice(end + 1))]
  const programByFlag =
    args.some(a => PROGRAM_FLAGS.has(a.text)) ||
    flags.some(f => PROGRAM_BY_LONG_FLAG.test(f) || (PROGRAM_IN_A_CLUSTER.has(head) && CLUSTER_WITH_PROGRAM.test(f)))
  return PROGRAM_FIRST.has(head) && !programByFlag ? operands.slice(1) : operands
}

const SEGMENT_START = 0
const ENV_NAME = 4
const ENV_NAME_DOT = 5
const ENV_NAME_SUFFIXED = 6
const OTHER_NAME = 7
const afterChar = (state: number, ch: string): number => {
  if (ch === '/') return SEGMENT_START
  if (state < ENV_NAME) return ch === '.env'[state] ? state + 1 : OTHER_NAME
  if (state === ENV_NAME) return ch === '.' ? ENV_NAME_DOT : OTHER_NAME
  return state === OTHER_NAME ? OTHER_NAME : ENV_NAME_SUFFIXED
}
const afterAnyOne = (state: number): number[] => {
  if (state === SEGMENT_START || state === OTHER_NAME) return [OTHER_NAME]
  return state <= ENV_NAME ? [state + 1, OTHER_NAME] : [ENV_NAME_SUFFIXED]
}
const afterAnyRun = (states: Set<number>): Set<number> => {
  const reached = new Set([...states].map(state => (state === SEGMENT_START ? OTHER_NAME : state)))
  for (const state of reached) for (const next of afterAnyOne(state)) reached.add(next)
  return reached
}
const braceParts = (pattern: string, open: number): { parts: string[]; close: number } | undefined => {
  const parts: string[] = []
  let depth = 0
  let from = open + 1
  for (let i = open; i < pattern.length; i++) {
    const ch = pattern[i]
    if (ch === '\\') i++
    else if (ch === '{') depth++
    else if (ch === ',' && depth === 1) {
      parts.push(pattern.slice(from, i))
      from = i + 1
    } else if (ch === '}' && --depth === 0) return { parts: [...parts, pattern.slice(from, i)], close: i }
  }
  return undefined
}
const statesAfter = (pattern: string, from: Set<number>): Set<number> => {
  let states = from
  for (let i = 0; i < pattern.length; i++) {
    const ch = pattern[i] ?? ''
    const braces = ch === '{' ? braceParts(pattern, i) : undefined
    const classEnd = ch === '[' ? pattern.indexOf(']', i + 2) : -1
    if (ch === '*') states = afterAnyRun(states)
    else if (ch === '?') states = new Set([...states].flatMap(afterAnyOne))
    else if (classEnd > 0) {
      states = new Set([...states].flatMap(afterAnyOne))
      i = classEnd
    } else if (braces && braces.parts.length > 1) {
      const before = states
      states = new Set(braces.parts.flatMap(part => [...statesAfter(part, before)]))
      i = braces.close
    } else if (braces && braces.parts[0]?.includes('..')) {
      states = afterAnyRun(states)
      i = braces.close
    } else {
      const literal = ch === '\\' && i + 1 < pattern.length ? (pattern[++i] ?? ch) : ch
      states = new Set([...states].map(state => afterChar(state, literal)))
    }
  }
  return states
}
const FILLED_BY_THE_SHELL = /[*?[{]/
const EXAMPLE_NAME = /\.(example|sample|template|dist)$/
const PATTERN_MAX = 512
const mayNameEnvFile = (word: string, literal: boolean): boolean => {
  if (isEnvFile(word)) return true
  if (literal || word.length > PATTERN_MAX || !FILLED_BY_THE_SHELL.test(word) || EXAMPLE_NAME.test(word)) return false
  const reached = statesAfter(word, new Set([SEGMENT_START]))
  return reached.has(ENV_NAME) || reached.has(ENV_NAME_SUFFIXED)
}

const QUIET_GREP = new Set(['grep', 'egrep', 'fgrep', '/usr/bin/grep', '/usr/bin/egrep', '/usr/bin/fgrep'])
const QUIET_LONG = new Set(['--count', '--quiet', '--silent', '--files-with-matches', '--files-without-match'])
const QUIET_LETTERS = 'cqlL'
const PLAIN_LETTERS = 'EFHhinsvwx'
const quietOptions = (args: string[]): boolean => {
  let quiet = false
  let operands = 0
  for (const arg of args) {
    if (arg === '--') break
    if (!arg.startsWith('-')) operands++
    else if (QUIET_LONG.has(arg)) quiet ||= operands === 0
    else if (!/^-[A-Za-z]+$/.test(arg)) return false
    else
      for (const letter of arg.slice(1)) {
        if (QUIET_LETTERS.includes(letter)) quiet ||= operands === 0
        else if (!PLAIN_LETTERS.includes(letter)) return false
      }
  }
  return quiet
}

// Whether a command's own words send what it prints somewhere a command can read it back: a file,
// a process substitution or an open stream other than the call's output and its error stream.
const sendsOutputAway = (words: string[]): boolean =>
  words.some((w, i) => {
    if (w.startsWith('>(')) return true
    if (!/^(?:\d*|&)>/.test(w) || /^2>>?$/.test(w) || /^\d*>&[12]$/.test(w)) return false
    return words[i + 1] !== '/dev/null'
  })

const VARIABLE = /\$(?:\{([A-Za-z_]\w*)\}|([A-Za-z_]\w*))/g
const WHOLE_VARIABLE = /^\$(?:\{([A-Za-z_]\w*)\}|([A-Za-z_]\w*))$/
const PLAIN_FILE_WORD = /^[\w.\/][\w.\/+-]*$/
const setOnlyToPlainWords = (name: string, read: Read[], raw: string): boolean => {
  const set = valuesSet(read.filter(c => !c.substitution).map(c => ({ words: c.words }))).get(name) ?? []
  const elsewhere = raw.replace(VARIABLE, ' ').replace(new RegExp(`(?<![\\w$-])(?:for\\s+${name}\\s+in\\s|${name}=)`, 'g'), ' ')
  return set.length > 0 && set.every(value => PLAIN_FILE_WORD.test(value)) && !new RegExp(`(?<![\\w.\\/-])${name}(?![\\w.\\/-])`).test(elsewhere)
}
const oneWordAsTyped = (word: string, at: number, c: Read, raw: string, plainlySet: (name: string) => boolean): boolean => {
  if (/^[{*?[]/.test(word) && !c.literal?.[at]) return false
  if (c.unexpanded?.[at] || !/[$`]/.test(word)) return true
  const whole = WHOLE_VARIABLE.exec(word)
  if (whole) return plainlySet(whole[1] ?? whole[2] ?? '')
  if (word.startsWith('$') || /[$`]/.test(word.replace(VARIABLE, ''))) return false
  return [...word.matchAll(VARIABLE)].every(m => new RegExp(`(?<![\\w$-])for\\s+${m[1] ?? m[2]}\\s+in\\s`).test(raw))
}

// The words that end a block of commands, which the reader gives as commands of their own: a pipe
// or a redirect on one carries the output of every command inside the block.
const BLOCK_ENDS = new Set(['}', ')', 'done', 'fi', 'esac', 'end'])
const BEFORE_COMMAND = new Set(['builtin', 'command', 'noglob', 'nocorrect', 'coproc', '-'])
const programOf = (words: string[]): string => words.find(w => !BEFORE_COMMAND.has(w) && !/^-./.test(w)) ?? ''
// Commands that give a name another meaning or run text the reader cannot see through, then the
// builtins that set a variable, an array or an option of the shell: one can be handed a name the
// shell works out as it runs, so the search path can be set with its name written nowhere, and an
// option can make the shell split a value into words.
const REDEFINES = new Set([
  'alias', 'eval', 'source', '.', 'autoload', 'hash', 'trap', 'emulate', 'zmodload',
  'setopt', 'unsetopt', 'set', 'export', 'typeset', 'declare', 'local', 'readonly', 'integer', 'float', 'private',
  'read', 'vared', 'getopts', 'let', 'mapfile', 'readarray', 'zparseopts', 'zformat', 'zstyle', 'zregexparse',
])
// print and printf store what they print in a variable when handed -v, alone or in a cluster.
const STORES = new Set(['print', 'printf'])
// Every way to write a function holds an empty pair of brackets or the function word.
const DEFINES_FUNCTION = /\(\s*\)|(?<![\w.-])function(?![\w.-])/
// The search path, a folder of functions, a setting grep reads or the table of functions or of
// aliases, named anywhere but where its value is only read (`$PATH`, `${PATH}`): a value reaches a
// name through an assignment, a loop or a command handed the name. Inside a longer name or a
// file's path it is no such name.
const NAMES_GREP_SETTING = /(?<![\w./-]|\$\{?)(?:PATH|path|fpath|FPATH|GREP_[A-Z_]+|functions|aliases)(?![\w./-])/
// A value given inside an expansion, or by an arithmetic command or expansion, where the name can
// be worked out, and an array, whose words stand as words of their own wherever it is read.
const ASSIGNS_UNSEEN = /\$\{[^}]*=|=\(|\(\(|\$\[/
const PLAIN_PROGRAM = /^[\w.\/+-]+$/
const same = (a: string[], b: string[]) => a.length === b.length && a.every((w, i) => w === b[i])

// Whether every grep in the command is the one the shell starts with, printing to the call's own
// output wherever no word of its own says otherwise.
const grepAsTyped = (read: Turned[], raw: string): boolean =>
  !DEFINES_FUNCTION.test(raw) &&
  !NAMES_GREP_SETTING.test(raw) &&
  !ASSIGNS_UNSEEN.test(raw) &&
  !read.some(c => {
    const head = c.words[c.writtenFirst ? c.words.length - c.writtenFirst : 0] ?? ''
    const program = programOf(c.words)
    if (c.unread || REDEFINES.has(program) || (STORES.has(program) && c.words.some(w => /^-\w*v/.test(w)))) return true
    if (BLOCK_ENDS.has(c.pipedFrom?.[0] ?? '')) return true
    return (BLOCK_ENDS.has(head) || /^(?:\d*|&)>/.test(head)) && sendsOutputAway(c.words)
  })

// Whether another command is fed what this one prints. The reader marks the command a pipe feeds
// with the feeder's words as typed, and gives that command straight after the feeder's own, a
// substitution's commands apart. So the pipe is found three ways: the next command is fed by
// words that are not what feeds this one, a command is fed by this one's words, or a command is
// fed by a program the shell works out, which the reader gives under the name it worked out.
const pipedOn = (c: Read, read: Read[]): boolean => {
  const next = read.slice(read.indexOf(c) + 1).find(o => !o.substitution)
  if (next?.pipedFrom && !same(next.pipedFrom, c.pipedFrom ?? [])) return true
  return read.some(o => o.pipedFrom && (same(o.pipedFrom, c.words) || !PLAIN_PROGRAM.test(o.pipedFrom[0] ?? '')))
}

const printsNoLine = (c: Read, read: Read[], raw: string): boolean => {
  const [first = '', ...args] = c.words
  const answered = new Map<string, boolean>()
  const namesAnEnvFile = args.some(isEnvFile)
  const plainlySet = (name: string): boolean => {
    if (!answered.has(name)) answered.set(name, !namesAnEnvFile && setOnlyToPlainWords(name, read, raw))
    return answered.get(name) === true
  }
  if (!QUIET_GREP.has(first) || !quietOptions(args) || !args.every((w, i) => oneWordAsTyped(w, i + 1, c, raw, plainlySet))) return false
  if (c.substitution || c.behind?.length || c.env?.length || sendsOutputAway(c.words)) return false
  return !pipedOn(c, read) && grepAsTyped(read, raw)
}

const asRead = (cmds: readonly (string[] | Read)[]): Read[] => cmds.map(c => (Array.isArray(c) ? { words: c } : c))

const pastPrefixes = (words: string[]): string[] => {
  let at = 0
  while (BEFORE_COMMAND.has(words[at] ?? '')) {
    const blockOpens = words[at] === 'coproc' ? words.slice(at + 1, at + 3).indexOf('{') : -1
    at += blockOpens + 2
  }
  return at ? words.slice(at) : words
}

const REDIRECT = /^(?:\d*|&)(?:>&|<&|<>|<<<|<<-?|>>?\|?|<)/
const redirectWords = (words: string[], at: number): number => {
  const word = words[at] ?? ''
  const operator = /^[<>]\(/.test(word) ? null : REDIRECT.exec(word)
  return !operator ? 0 : operator[0].length === word.length ? 2 : 1
}
const withoutRedirects = (words: string[]): string[] => {
  const kept: string[] = []
  for (let i = 0; i < words.length; i++) {
    const taken = redirectWords(words, i)
    if (!taken) kept.push(words[i] ?? '')
    else i += taken - 1
  }
  return kept
}
type Turned = Read & { writtenFirst?: number }
const redirectsLast = (c: Read): Turned => {
  let lead = 0
  for (let taken = redirectWords(c.words, 0); taken && lead < c.words.length; taken = redirectWords(c.words, lead)) lead += taken
  if (!lead || lead >= c.words.length) return c
  const turned = <T>(list: T[]): T[] => [...list.slice(lead), ...list.slice(0, lead)]
  return { ...c, words: turned(c.words), writtenFirst: lead, ...(c.literal ? { literal: turned(c.literal) } : {}), ...(c.unexpanded ? { unexpanded: turned(c.unexpanded) } : {}) }
}
const SHOWN_ON_SCREEN = /^\/dev\/(?:stdout|stderr|tty|fd\/[12])$/
const stdinFile = (words: string[]): string | undefined => {
  for (const [i, word] of words.entries()) {
    if (/^0?<$/.test(word)) return words[i + 1]
    const joined = /^0?<([^<(&].*)$/.exec(word)
    if (joined) return joined[1]
  }
  return undefined
}

export type Values = ReadonlyMap<string, string[]>
const ASSIGNMENT = /^([A-Za-z_]\w*)=([\s\S]*)$/
const SETS_A_VARIABLE = new Set(['export', 'typeset', 'declare', 'local', 'readonly'])
const SHORT_LOOP = new Set(['for', 'foreach'])
const shortLoopOver = (read: Read[], at: number): string | undefined => {
  const [opener = '', name, ...more] = read[at - 2]?.words ?? []
  return SHORT_LOOP.has(opener) && more.length === 0 && same(read[at - 1]?.words ?? [], ['(']) ? name : undefined
}
const valuesSet = (read: Read[], known: Values = new Map()): Values => {
  const values = new Map(known)
  const keep = (name: string, value: string) => values.set(name, [...(values.get(name) ?? []), value])
  const keepAssignments = (words: string[]) => {
    for (const word of words) {
      const assigned = ASSIGNMENT.exec(word)
      if (assigned) keep(assigned[1] ?? '', assigned[2] ?? '')
    }
  }
  for (const [at, c] of read.entries()) {
    keepAssignments(c.env ?? [])
    const words = pastPrefixes(c.words)
    const listOf = shortLoopOver(read, at)
    if (listOf !== undefined) for (const value of c.words) keep(listOf, value)
    else if (words[0] === 'for' && words[2] === 'in') for (const value of words.slice(3)) keep(words[1] ?? '', value)
    else if (SETS_A_VARIABLE.has(words[0] ?? '') || words.every(word => ASSIGNMENT.test(word))) keepAssignments(words)
  }
  return values
}
const FILLED_IN_MAX = 32
const FILLED_IN_DEPTH = 3
const filledIn = (word: string, values: Values, depth = 0): string[] => {
  const spelled = [word]
  if (depth >= FILLED_IN_DEPTH) return spelled
  for (const reference of word.matchAll(VARIABLE))
    for (const value of values.get(reference[1] ?? reference[2] ?? '') ?? [])
      if (spelled.length < FILLED_IN_MAX) spelled.push(...filledIn(word.replace(reference[0], () => value), values, depth + 1))
  return spelled
}
const envFileNamedBy = (word: string, literal: boolean, values: Values): string | undefined =>
  filledIn(word, values).find(spelled => mayNameEnvFile(spelled, literal))
const matchesNoFile = (c: Read, at: number): boolean => !!c.literal?.[at] || (!!c.unexpanded?.[at] && /[$`]/.test(c.words[at] ?? ''))

const IN_PLACE = /^-[acnpslwWtTuUX0-9]*i/
const ONLY_SAYS_WHETHER = /^(?:-[qrs]+|--brief|--recursive|--report-identical-files)$/
const printsNoFileLine = (head: string, args: string[]): boolean => {
  if (head === 'perl' || head === 'ruby') return args.some(a => IN_PLACE.test(a))
  if (head !== 'diff') return false
  const flags = args.filter(a => a.startsWith('-'))
  return flags.every(f => ONLY_SAYS_WHETHER.test(f)) && flags.some(f => f === '--brief' || /^-[a-z]*q/.test(f))
}

const FILLS_FROM_STDIN = new Set(['read', 'mapfile', 'readarray'])
const FILLED_WITH_NO_NAME = ['REPLY', 'reply', 'MAPFILE']
const PRINTS_ITS_WORDS = new Set(['echo', 'printf', 'print'])
const VARIABLE_NAME = /^[A-Za-z_]\w*$/
const REFERENCE = /\$(?:\{([#!]?)([A-Za-z_]\w*)([^}]*)\}|([A-Za-z_]\w*))/g
const NAME_BEFORE_EQUALS = '%%=*'
const showsValueOf = (word: string, names: Set<string>): boolean =>
  [...word.matchAll(REFERENCE)].some(m => names.has(m[2] ?? m[4] ?? '') && m[1] !== '#' && m[3] !== NAME_BEFORE_EQUALS)
const headOf = (c: Read): string => pastPrefixes(c.words)[0] ?? ''
const SETS_A_VALUE = /^[A-Za-z_]\w*\+?=/
const onlySetsValues = (words: string[]): boolean => words.length > 0 && words.every(word => SETS_A_VALUE.test(word))
const MAY_NAME_A_FILE = /[A-Za-z.\/~*?$]/
const JQ_GIVEN_NO_INPUT = /^(?:--null-input|-[A-Za-z]*n[A-Za-z]*)$/
const JQ_READS_INPUT_ITSELF = /\binputs?\b/
const jqLeavesItsInput = (words: string[]): boolean =>
  words.some(word => JQ_GIVEN_NO_INPUT.test(word)) && !JQ_READS_INPUT_ITSELF.test(jqFilter(words.slice(1)) ?? 'input')
type ValueOptions = { short: string; long: string[]; program?: string[]; two?: string[]; restOfWord?: string }
const GREP_VALUES: ValueOptions = {
  short: 'efmABCdD',
  long: ['regexp', 'file', 'max-count', 'after-context', 'before-context', 'context', 'include', 'exclude', 'exclude-dir', 'exclude-from', 'label', 'devices', 'directories', 'binary-files'],
  program: ['e', 'f', 'regexp', 'file'],
}
const TAB_VALUES: ValueOptions = { short: 't', long: ['tabs'] }
const SCRIPT_VALUES: ValueOptions = { short: 'eEIrC', long: [], program: ['e', 'E'], restOfWord: 'MmFxi' }
const VALUE_OPTIONS: Record<string, ValueOptions> = {
  grep: GREP_VALUES,
  egrep: GREP_VALUES,
  fgrep: GREP_VALUES,
  rg: {
    short: 'efmABCgtTjMErd',
    long: [
      'regexp', 'file', 'max-count', 'after-context', 'before-context', 'context', 'glob', 'iglob', 'type', 'type-not', 'type-add', 'type-clear',
      'threads', 'max-columns', 'encoding', 'replace', 'max-depth', 'sort', 'sortr', 'color', 'colors', 'engine', 'pre', 'pre-glob', 'max-filesize',
      'ignore-file', 'path-separator', 'context-separator', 'field-match-separator', 'field-context-separator', 'dfa-size-limit', 'regex-size-limit',
    ],
    program: ['e', 'f', 'regexp', 'file'],
  },
  sed: { short: 'efl', long: ['expression', 'file', 'line-length'], program: ['e', 'f', 'expression', 'file'] },
  awk: { short: 'Fvfeil', long: ['field-separator', 'assign', 'file', 'source', 'include', 'load'], program: ['f', 'e', 'file', 'source'] },
  jq: { short: 'fL', long: ['from-file', 'indent', 'library-path', 'arg', 'argjson', 'slurpfile', 'rawfile'], program: ['f', 'from-file'], two: ['arg', 'argjson', 'slurpfile', 'rawfile'] },
  head: { short: 'nc', long: ['lines', 'bytes'] },
  tail: { short: 'nc', long: ['lines', 'bytes'] },
  cut: { short: 'dfbc', long: ['delimiter', 'fields', 'bytes', 'characters', 'output-delimiter'] },
  sort: { short: 'tkST', long: ['field-separator', 'key', 'buffer-size', 'temporary-directory', 'parallel', 'batch-size', 'compress-program'] },
  uniq: { short: 'fsw', long: ['skip-fields', 'skip-chars', 'check-chars'] },
  column: { short: 'sco', long: ['separator', 'output-separator', 'output-width'] },
  paste: { short: 'd', long: ['delimiters'] },
  nl: {
    short: 'bdfhilnsvw',
    long: ['body-numbering', 'section-delimiter', 'footer-numbering', 'header-numbering', 'line-increment', 'join-blank-lines', 'number-format', 'number-separator', 'starting-line-number', 'number-width'],
  },
  od: { short: 'AjNt', long: ['address-radix', 'skip-bytes', 'read-bytes', 'format', 'endian'] },
  fold: { short: 'w', long: ['width'] },
  fmt: { short: 'wpg', long: ['width', 'prefix', 'goal'] },
  expand: TAB_VALUES,
  unexpand: TAB_VALUES,
  base64: { short: 'wb', long: ['wrap', 'break'] },
  base32: { short: 'w', long: ['wrap'] },
  perl: SCRIPT_VALUES,
  ruby: SCRIPT_VALUES,
}
const RUNS_A_SCRIPT = new Set(['perl', 'ruby'])
const READS_EVERY_LINE = /^-[A-Za-z0-9]*[np]/
const SCRIPT_READS_ITS_INPUT = /STDIN|<>|ARGF|\$<|\bgets\b|\breadlines?\b/i
const NAMES_ITS_STDIN = /^(?:-|\/dev\/stdin|\/dev\/fd\/0|\/proc\/self\/fd\/0)$/
const AWK_SETS_A_VARIABLE = /^[A-Za-z_]\w*=/
type Operands = { operands: string[]; programs: string[]; options: string[] }
const valueLetterOf = (cluster: string, takes: ValueOptions): string | undefined => {
  for (const letter of cluster) {
    if (takes.restOfWord?.includes(letter)) return undefined
    if (takes.short.includes(letter)) return letter
  }
  return undefined
}
const operandsOf = (head: string, words: string[]): Operands => {
  const takes = VALUE_OPTIONS[head]
  const operands: string[] = []
  const programs: string[] = []
  const options: string[] = []
  for (let at = 1; at < words.length; at++) {
    const word = words[at] ?? ''
    if (word === '--') {
      operands.push(...words.slice(at + 1))
      break
    }
    if (word === '-' || !word.startsWith('-')) {
      operands.push(word)
      continue
    }
    options.push(word)
    const long = /^--([^=]+)(=?)/.exec(word)
    const name = !takes ? undefined : long ? long[1] : valueLetterOf(word.slice(1), takes)
    if (!takes || name === undefined || (long && !takes.long.includes(name))) continue
    const joined = long ? long[2] === '=' : word.indexOf(name) < word.length - 1
    const values = joined ? [word.slice(word.indexOf(name) + name.length + (long ? 1 : 0))] : words.slice(at + 1, at + 1 + (takes.two?.includes(name) ? 2 : 1))
    if (takes.program?.includes(name)) programs.push(values[0] ?? '')
    if (!joined) at += values.length
  }
  return { operands, programs, options }
}
const readsWhatItIsFed = (head: string, words: string[]): boolean => {
  const { operands: all, programs, options } = operandsOf(head, words)
  const operands = PROGRAM_FIRST.has(head) && programs.length === 0 ? all.slice(1) : all
  if (operands.some(word => NAMES_ITS_STDIN.test(word))) return true
  if (operands.some(word => MAY_NAME_A_FILE.test(word) && !(head === 'awk' && AWK_SETS_A_VARIABLE.test(word)))) return false
  return !RUNS_A_SCRIPT.has(head) || programs.length === 0 || options.some(option => READS_EVERY_LINE.test(option)) || programs.some(program => SCRIPT_READS_ITS_INPUT.test(program))
}
const ddKeeps = (word: string): boolean => word.startsWith('of=') && !SHOWN_ON_SCREEN.test(word.slice('of='.length))
const ddShowsItsStdin = (head: string, words: string[]): boolean => head === 'dd' && !words.some(word => word.startsWith('if=') || ddKeeps(word))
const readsOnlyItsStdin = (c: Read): boolean => {
  const words = pastPrefixes(c.words)
  const head = (words[0] ?? '').split('/').pop() ?? ''
  if (onlySetsValues(words) || c.pipedFrom || c.heredocs?.length || words.some(word => /^\d*<<?</.test(word) || /^\d*<$/.test(word)) || stdinFile(words) !== undefined) return false
  if (ddShowsItsStdin(head, words)) return true
  if (!READERS.has(head) || (head === 'jq' && jqLeavesItsInput(words))) return false
  return head === 'tr' || readsWhatItIsFed(head, withoutRedirects(words))
}
const sentToAFile = (words: string[]): boolean => sendsOutputAway(words) && !words.some(word => SHOWN_ON_SCREEN.test(word))
const STDOUT_SENT = /^(?:1|&)?>/
const STDOUT_SENT_TO_THE_NEXT_WORD = /^(?:1|&)?>>?$/
const sentNowhere = (words: string[]): boolean => {
  const targets = words.flatMap((word, at) => (!STDOUT_SENT.test(word) ? [] : [STDOUT_SENT_TO_THE_NEXT_WORD.test(word) ? (words[at + 1] ?? '') : word.replace(/^(?:1|&)?>>?/, '')]))
  return targets.length > 0 && targets.every(target => target === '/dev/null')
}
const keptOffTheScreen = (words: string[]): boolean => sentToAFile(words) || sentNowhere(words)
const storesWhatItPrints = (c: Read): boolean => {
  const [head = '', ...args] = pastPrefixes(c.words)
  const firstWord = args.findIndex(a => !a.startsWith('-') || a === '--')
  const options = firstWord < 0 ? args : args.slice(0, firstWord)
  return STORES.has(head) && options.some(option => /^-\w*v/.test(option))
}
const MAY_OPEN_A_BLOCK = /(?<![^\s;&|()])(?:\{|\(|while|until|if|for|select|case|repeat|foreach)(?![^\s;&|()])/
const typedBeforeEveryBlock = (raw: string, read: Read[]): ((c: Read) => boolean) => {
  const opens = MAY_OPEN_A_BLOCK.exec(raw)?.index ?? -1
  const beforeTheFirst = opens < 0 ? '' : raw.slice(0, opens)
  const sinceTheFirst = opens < 0 ? raw : raw.slice(opens)
  const nameOf = (c: Read): string => headOf(c).split('/').pop() ?? ''
  const settled = new Map<string, boolean>()
  return c => {
    const name = nameOf(c)
    const known = settled.get(name)
    if (known !== undefined) return known
    const before =
      opens >= 0 && name !== '' && !sinceTheFirst.includes(name) && read.filter(o => nameOf(o) === name).length <= beforeTheFirst.split(name).length - 1
    settled.set(name, before)
    return before
  }
}
const OUTPUT_OF_ITS_OWN = /^(?:(?!2>)\d*>|&>)/
const sendsItsOwnOutput = (o: Read): boolean => !!o.pipedFrom || o.words.some(word => OUTPUT_OF_ITS_OWN.test(word))
const envFileFedToPrinter = (read: Read[], values: Values, raw: string): string | undefined => {
  const beforeEveryBlock = typedBeforeEveryBlock(raw, read)
  const showsItsStdin = (o: Read): boolean => readsOnlyItsStdin(o) && !keptOffTheScreen(o.words) && !printsNoLine(o, read, raw) && !beforeEveryBlock(o)
  for (const [at, c] of read.entries()) {
    const words = pastPrefixes(c.words)
    const source = stdinFile(words)
    const file = source === undefined ? undefined : envFileNamedBy(source, false, values)
    const block = BLOCK_ENDS.has(words[0] ?? '')
    if (!file) continue
    if (!block && ddShowsItsStdin((words[0] ?? '').split('/').pop() ?? '', words) && !keptOffTheScreen(words)) return file
    if (!block && !FILLS_FROM_STDIN.has(words[0] ?? '')) continue
    if (block && sentToAFile(words) && !read.slice(0, at).some(o => sendsItsOwnOutput(o) && !beforeEveryBlock(o))) continue
    if (block && read.slice(0, at).some(showsItsStdin)) return file
    const fillers = block ? read.filter(o => FILLS_FROM_STDIN.has(headOf(o))) : [c]
    const filled = new Set(fillers.flatMap(o => [...pastPrefixes(o.words).slice(1).filter(word => VARIABLE_NAME.test(word)), ...FILLED_WITH_NO_NAME]))
    const shows = (o: Read): boolean =>
      PRINTS_ITS_WORDS.has(headOf(o)) && !sentToAFile(o.words) && !storesWhatItPrints(o) && pastPrefixes(o.words).slice(1).some(word => showsValueOf(word, filled))
    if (fillers.length && read.some(shows)) return file
  }
  return undefined
}

const OPENS_AN_ARRAY = /^[A-Za-z_]\w*\+?=\(/
const envFileAsTheCommand = (read: Read[], values: Values): string | undefined => {
  let insideAnArray = false
  for (const [at, c] of read.entries()) {
    const arrayWords: boolean = insideAnArray || [...(c.env ?? []), ...c.words].some(word => OPENS_AN_ARRAY.test(word))
    insideAnArray = arrayWords && !c.words.some(word => word.endsWith(')'))
    const words = pastPrefixes(c.words)
    const first = words[0]
    if (arrayWords || first === undefined || SETS_A_VALUE.test(first) || shortLoopOver(read, at) !== undefined) continue
    const file = envFileNamedBy(first, matchesNoFile(c, c.words.length - words.length), values)
    if (file) return file
  }
  return undefined
}

const ENV_AS_TYPED = /(?<![\w.$-])env(?![\w.-])/g
const ASKED_ONLY_WHAT_IT_IS = /^\s+--(?:version|help)(?![\w-])/
const ENDS_WHAT_ENV_IS_GIVEN = /[;|&\n()'"`]/
const ENV_FLAG_ALONE = /^(?:-[i0v]*|--ignore-environment|--null|--debug|--[a-z-]+=.*)$/
const SETS_A_VALUE_FOR_IT = /^[A-Za-z_]\w*=/
const REDIRECTS = /^\d*[<>]/
const envRunsACommand = (after: string): boolean => {
  const end = after.search(ENDS_WHAT_ENV_IS_GIVEN)
  const given = (end < 0 ? after : after.slice(0, end)).split(/\s+/).filter(Boolean)
  let optionsEnded = false
  for (let at = 0; at < given.length; at++) {
    const word = given[at] ?? ''
    if (/[$\\]/.test(word)) return false
    if (REDIRECTS.test(word)) {
      if (/[<>]$/.test(word)) at++
    } else if (!optionsEnded && word === '--') optionsEnded = true
    else if (!optionsEnded && word.startsWith('-')) {
      if (!ENV_FLAG_ALONE.test(word)) at++
    } else if (!SETS_A_VALUE_FOR_IT.test(word)) return true
  }
  return false
}
const isBareEnv = (c: Read): boolean => c.behind?.[c.behind.length - 1] === 'env' && withoutRedirects(pastPrefixes(c.words)).length === 0
const everyEnvOnlySaysWhatItIs = (raw: string, bareEnvs: number): boolean => {
  const typed = [...raw.matchAll(ENV_AS_TYPED)].map(found => raw.slice(found.index + found[0].length))
  const asked = typed.filter(after => ASKED_ONLY_WHAT_IT_IS.test(after)).length
  return asked > 0 && bareEnvs <= asked && typed.every(after => ASKED_ONLY_WHAT_IT_IS.test(after) || envRunsACommand(after))
}
const dumpsEveryVariable = (words: string[]): boolean => {
  const [head = '', ...rest] = withoutRedirects(words)
  const flags = rest.filter(word => /^[-+]/.test(word))
  if (rest.length > flags.length) return false
  if (head === 'set') return flags.length === 0
  if (head === 'export') return flags.every(f => f === '-p')
  return (head === 'declare' || head === 'typeset') && flags.every(f => /^-[^fF]*$/.test(f))
}

const jqFilter = (args: string[]): string | undefined => {
  const { operands, programs } = operandsOf('jq', ['jq', ...args])
  return programs.length ? undefined : operands.find(word => word !== '-')
}
const ghJqFilter = (args: string[]): string | undefined => {
  const at = args.findIndex(a => a === '--jq' || a === '-q')
  return at >= 0 ? args[at + 1] : args.find(a => a.startsWith('--jq='))?.slice('--jq='.length)
}
const blankedAtTheSameLength = (text: string, mark: ' ' | '_'): string => text.replace(/[\s\S]/g, mark)
const withJqTextMasked = (filter: string): string => {
  let masked = ''
  let inText = false
  const openInside: number[] = []
  for (let i = 0; i < filter.length; i++) {
    const ch = filter[i] ?? ''
    const last = openInside.length - 1
    if (inText && ch === '\\' && filter[i + 1] === '(') {
      openInside.push(0)
      inText = false
      masked += '\\('
      i++
    } else if (inText && ch === '\\') {
      masked += '__'
      i++
    } else if (!inText && ch === '#') {
      const lineEnd = filter.indexOf('\n', i)
      const to = lineEnd < 0 ? filter.length : lineEnd
      masked += blankedAtTheSameLength(filter.slice(i, to), ' ')
      i = to - 1
    } else if (ch === '"') {
      inText = !inText
      masked += ch
    } else if (inText) masked += '_'
    else {
      if (last >= 0 && ch === '(') openInside[last] = (openInside[last] ?? 0) + 1
      else if (last >= 0 && ch === ')' && openInside[last] === 0) {
        openInside.pop()
        inText = true
      } else if (last >= 0 && ch === ')') openInside[last] = (openInside[last] ?? 0) - 1
      masked += ch
    }
  }
  return masked
}
const JQ_ENVIRONMENT = /(?<![.\w$])env(?![\w(])|\$ENV(?!\w)/g
const JQ_KEY = /^(\s*(?:\.\s*)?\[\s*")([^"\\]*)"\s*\]|^(\s*\.\s*)([A-Za-z_]\w*)/
const JQ_OBJECT_KEY = /^\s*:/
const JQ_PIPE = /^\s*\|(?!=)/
const JQ_LENGTH_OR_PRESENCE = /^\s*(?:\|\s*length(?![\w(])|[!=]=\s*null(?!\w))/
const JQ_PRESENCE = /^\s*[!=]=\s*null\s*$/
const JQ_FIXED_DEFAULT = /^\s*\/\/\s*(?:"_*"|null|true|false|empty|-?\d+(?:\.\d+)?)\s*$/
const JQ_KEY_ENDS = /^\s*[,}]/
const JQ_WORD_ENDS_A_STAGE = /^(?:then|elif|else|end)(?!\w)/
const JQ_SAYS_NO_VALUE = /(?<![\w$.@])(?:keys_unsorted|keys|length|has|not|and|or|true|false|null)(?!\w)/g
const JQ_ONLY_FIXED_TEXT = /^[\s\d"_()\[\],+\-=!<>]*$/
const jqStage = (text: string): string => {
  let depth = 0
  for (let i = 0; i < text.length; i++) {
    const ch = text[i] ?? ''
    if ('([{'.includes(ch)) depth++
    else if (')]}'.includes(ch)) {
      if (depth === 0) return text.slice(0, i)
      depth--
    } else if (depth > 0) continue
    else if (ch === '|' || ch === ';') return text.slice(0, i)
    else if (!/\w/.test(text[i - 1] ?? '') && JQ_WORD_ENDS_A_STAGE.test(text.slice(i, i + 5))) return text.slice(0, i)
  }
  return text
}
const innermostBracketIn = (text: string): ((index: number) => string) => {
  const open: string[] = []
  let at = 0
  return index => {
    for (; at < index; at++) {
      const ch = text[at] ?? ' '
      if ('([{'.includes(ch)) open.push(ch)
      else if (')]}'.includes(ch)) open.pop()
    }
    return open[open.length - 1] ?? ''
  }
}
const lastBefore = (text: string, index: number): string => {
  let at = index - 1
  while (at >= 0 && /\s/.test(text[at] ?? '')) at--
  return text[at] ?? ''
}
const printedByJq = (filter: string): string | undefined => {
  const masked = withJqTextMasked(filter)
  const innermost = innermostBracketIn(masked)
  for (const found of masked.matchAll(JQ_ENVIRONMENT)) {
    const end = found.index + found[0].length
    const after = masked.slice(end)
    const fieldByItsName = innermost(found.index) === '{' && /^[{,]$/.test(lastBefore(masked, found.index)) && JQ_KEY_ENDS.test(after)
    if (found[0] === 'env' && (fieldByItsName || JQ_OBJECT_KEY.test(after))) continue
    const pipe = JQ_PIPE.exec(after)
    const from = end + (pipe?.[0].length ?? 0)
    const stage = pipe ? jqStage(masked.slice(from)) : undefined
    if (stage !== undefined && JQ_ONLY_FIXED_TEXT.test(stage.replace(JQ_SAYS_NO_VALUE, ''))) continue
    const key = JQ_KEY.exec(masked.slice(from))
    if (key === null) return EVERY_VARIABLE
    const nameAt = from + (key[1] ?? key[3] ?? '').length
    const name = filter.slice(nameAt, nameAt + (key[2] ?? key[4] ?? '').length)
    const restOfStage = stage?.slice(key[0].length) ?? ''
    if (restOfStage.trim() !== '' && !JQ_PRESENCE.test(restOfStage) && !JQ_FIXED_DEFAULT.test(restOfStage)) return EVERY_VARIABLE
    if (SECRET_NAME.test(name) && !JQ_LENGTH_OR_PRESENCE.test(masked.slice(from + key[0].length))) return name
  }
  return undefined
}

type Span = { from: number; to: number }
type CodeRead = { masked: string; texts: Span[] }
const withItsCodeKept = (text: string): string => {
  const closes = new Map<number, number>()
  const open: number[] = []
  const unclosed = new Int32Array(text.length + 1)
  for (let i = 0; i < text.length; i++) {
    const ch = text[i]
    unclosed[i + 1] = (unclosed[i] ?? 0) + (ch === '(' ? 1 : ch === ')' ? -1 : 0)
    if (ch === '{') open.push(i)
    else if (ch === '}' && open.length) closes.set(open.pop() ?? 0, i)
  }
  const kept: string[] = []
  for (let at = 0; at < text.length; ) {
    const close = closes.get(at) ?? -1
    const isCode = close - at > 1 && unclosed[at] === unclosed[close + 1]
    kept.push(isCode ? text.slice(at, close + 1) : '_')
    at = isCode ? close + 1 : at + 1
  }
  return kept.join('')
}
const pythonRead = (code: string): CodeRead => {
  const texts: Span[] = []
  let masked = ''
  let at = 0
  for (const span of pythonText(code)) {
    const body = code.slice(span.from, span.to)
    const hidden = span.kind === 'formatted' ? withItsCodeKept(body) : blankedAtTheSameLength(body, span.kind === 'comment' ? ' ' : '_')
    masked += code.slice(at, span.from) + hidden
    if (span.kind !== 'comment') texts.push({ from: span.from, to: span.to })
    at = span.to
  }
  return { masked: masked + code.slice(at), texts }
}

const NODE_TOKEN = /\/\/[^\n]*|\/\*[\s\S]*?(?:\*\/|$)|(['"])(?:\\[\s\S]|(?!\1)[^\\\n])*(?:\1|\\?$|(?=\n))|`(?:\\[\s\S]|[^\\`])*(?:`|\\?$)|[^'"`/]+|\//y
const NODE_REGEX = /\/(?![*/])(?:\\.|\[(?:\\.|[^\]\\\n]){0,80}\]|[^/\\\n\[]){1,240}\/[A-Za-z]*/y
const REGEX_MAY_FOLLOW = /(?:^|[(,=:\[!&|?{};+\-*%<>~^/]|(?<![\w$.])(?:return|typeof|case|in|of|delete|void|throw|new|else|do|await|yield))$/
const LAST_READ = 10
const nodeRead = (code: string): CodeRead => {
  const texts: Span[] = []
  let masked = ''
  let last = ''
  for (let at = 0; at < code.length; ) {
    NODE_TOKEN.lastIndex = at
    const token = NODE_TOKEN.exec(code)?.[0] ?? code[at] ?? ''
    const opener = token[0] ?? ''
    NODE_REGEX.lastIndex = at
    const regex = token === '/' && REGEX_MAY_FOLLOW.test(last) ? NODE_REGEX.exec(code)?.[0] : undefined
    if (regex !== undefined) {
      const close = regex.lastIndexOf('/')
      masked += `/${blankedAtTheSameLength(regex.slice(1, close), '_')}${regex.slice(close)}`
      last = '_'
      at += regex.length
      continue
    }
    if (token.startsWith('//') || token.startsWith('/*')) masked += token.replace(/[^\n]/g, ' ')
    else if (opener === "'" || opener === '"' || opener === '`') {
      const closed = token.length > 1 && token.endsWith(opener)
      const inner = token.slice(1, closed ? -1 : undefined)
      masked += opener + (opener === '`' ? withItsCodeKept(inner) : blankedAtTheSameLength(inner, '_')) + (closed ? opener : '')
      texts.push({ from: at + 1, to: at + 1 + inner.length })
      last = '_'
    } else {
      masked += token
      if (token.trim() !== '') last = token.trimEnd().slice(-LAST_READ)
    }
    at += token.length
  }
  return { masked, texts }
}

type CodeRules = {
  read: (code: string) => CodeRead
  outputCall: RegExp
  handedOutput: RegExp
  aChildsOwnStream: RegExp
  saysHowToPrint: RegExp
  environment: RegExp
  givenToAChild: RegExp
  runsAChild: RegExp
  named: RegExp[]
  getter?: { call: RegExp; named: RegExp }
  checkedAfter: RegExp
  checkedBefore: RegExp
  asACondition?: { before: RegExp; after: RegExp }
  namesOnly: { before?: RegExp; after?: RegExp; notAfter?: RegExp }[]
  onlyCounts: RegExp
  countInAText: RegExp
  walksEveryValue: RegExp
  readsAFile: RegExp
}
const PYTHON_ENVIRONMENT = String.raw`(?:\bos\.|(?<![.\w]))environb?\b`
const PYTHON_ENVIRONMENT_OR_ITS_COPY = String.raw`${PYTHON_ENVIRONMENT}(?:\s*\.\s*copy\s*\(\s*\))?`
const PYTHON_WALKED = [
  PYTHON_ENVIRONMENT_OR_ITS_COPY,
  String.raw`\b\w+\s*\(\s*(?:\*\*\s*)?${PYTHON_ENVIRONMENT_OR_ITS_COPY}\s*(?:,[^()]*)?\)`,
  String.raw`\{\s*\*\*\s*${PYTHON_ENVIRONMENT_OR_ITS_COPY}\s*(?:,[^{}]*)?\}`,
].join('|')
const NODE_COPY_OPENS = String.raw`(?:\{\s*\.\.\.\s*|[\w$.]+\(\s*(?:\{\s*\}\s*,\s*)?)`
const NODE_NAMES_ONE = String.raw`\s*\??\.\s*[A-Za-z_$]|\s*(?:\?\.\s*)?\[`
const CODE: Record<string, CodeRules> = {
  python: {
    read: pythonRead,
    outputCall: /\b(?:print|pprint|pp|sys\.std(?:out|err)(?:\.buffer)?\.(?:write|writelines))\s*\(/g,
    handedOutput: /\bsys\.std(?:out|err)(?:\.buffer)?\b(?!\s*\.)/g,
    aChildsOwnStream: /\bstd(?:out|err)\s*=\s*$/,
    saysHowToPrint: /\b(?:end|sep|flush|file)\s*=\s*(?:True|False|None|sys\.std(?:out|err)\b)?|\b[A-Za-z]{1,2}(?=['"])/g,
    environment: new RegExp(PYTHON_ENVIRONMENT, 'g'),
    givenToAChild: /\benv\s*=\s*(?:dict\s*\(\s*|\{\s*\*\*\s*)?$/,
    runsAChild: /\b(?:run|Popen|call|check_call|check_output)\s*$/,
    named: [/^(\s*\[\s*['"])([^'"]*)(['"]\s*\])/, /^(\s*\.\s*(?:get|pop|setdefault)\s*\(\s*['"])([^'"]*)(['"])/],
    getter: { call: /(?:\bos\s*\.\s*)?\bgetenvb?(?=\s*\()/g, named: /^(\s*\(\s*['"])([^'"]*)(['"])/ },
    checkedAfter: /^\s*(?:is\b|[!=]=|(?:not\s+)?in\b)/,
    checkedBefore: /\bnot\s+$/,
    asACondition: { before: /\bif\s+$/, after: /^\s*else\b/ },
    namesOnly: [
      { after: /^\s*\.\s*keys\s*\(/ },
      { before: /\bin\s+$/, notAfter: /^\s*\.\s*(?:items|values)\s*\(/ },
      { before: /\b(?:len|sorted|list|set|tuple|bool|iter)\(\s*$/, after: /^\s*\)/ },
    ],
    onlyCounts: /^\s*(?:%\s*)?len\u0001\s*$/,
    countInAText: /\{\s*len\([^(){}]*\)\s*\}/g,
    walksEveryValue: new RegExp(String.raw`(?:${PYTHON_WALKED})\s*\.\s*(?:items|values)\s*\(`),
    readsAFile: /\b(open|dotenv_values|Path|PurePath|PosixPath)\s*\(/g,
  },
  node: {
    read: nodeRead,
    outputCall: /\b(?:console\.\w+|process\.std(?:out|err)\.write)\s*\(/g,
    handedOutput: /\bprocess\.std(?:out|err)\b(?!\s*\.)/g,
    aChildsOwnStream: /\bstd(?:io|out|err)\s*:\s*(?:\[[^\]]*)?$/,
    saysHowToPrint: /(?!)/g,
    environment: /\bprocess\.env\b/g,
    givenToAChild: /\benv\s*:\s*(?:\{\s*\.\.\.\s*|Object\.assign\s*\(\s*\{\s*\}\s*,\s*)?$/,
    runsAChild: /\b(?:spawn|spawnSync|exec|execSync|execFile|execFileSync|fork)\s*$/,
    named: [/^(\s*\??\.\s*)([A-Za-z_$][\w$]*)()/, /^(\s*(?:\?\.\s*)?\[\s*['"`])([^'"`]*)(['"`]\s*\])/],
    checkedAfter: /^\s*(?:(?:\?\s*)?\.\s*length\b(?!\s*\()|[!=]==?|\?(?![?.]))/,
    checkedBefore: /(?:!|\btypeof\s)\s*$/,
    namesOnly: [{ before: /\bin\s+$/ }, { before: /\bObject\.(?:keys|hasOwn)\(\s*$/ }],
    onlyCounts: /^\s*[\w$]+(?:\s*\??\.\s*[\w$]+|[\u0001\u0002])*\s*\??\.\s*length\s*$/,
    countInAText: /\{\s*[\w$]+(?:\s*\??\.\s*[\w$]+)*\s*\??\.\s*length\s*\}/g,
    walksEveryValue: new RegExp(String.raw`\bObject\.(?:entries|values)\(\s*(?:process\.env\b|${NODE_COPY_OPENS}{1,4}process\.env\b(?!${NODE_NAMES_ONE}))`),
    readsAFile: /\b(readFileSync|readFile|createReadStream)\s*\(/g,
  },
}

type Brackets = { around: Int32Array; closeOf: (open: number) => number }
const roundBracketsOf = (masked: string): Brackets => {
  const around = new Int32Array(masked.length + 1)
  const closes = new Map<number, number>()
  const open: number[] = []
  for (let i = 0; i <= masked.length; i++) {
    around[i] = open[open.length - 1] ?? -1
    if (masked[i] === '(') open.push(i)
    else if (masked[i] === ')' && open.length) closes.set(open.pop() ?? 0, i)
  }
  return { around, closeOf: at => closes.get(at) ?? masked.length }
}
const insideAny = (opens: Iterable<number>, closeOf: (open: number) => number, length: number): Int32Array => {
  const depth = new Int32Array(length + 2)
  for (const open of opens) {
    depth[open + 1] = (depth[open + 1] ?? 0) + 1
    depth[closeOf(open)] = (depth[closeOf(open)] ?? 0) - 1
  }
  for (let i = 1; i < depth.length; i++) depth[i] = (depth[i] ?? 0) + (depth[i - 1] ?? 0)
  return depth
}

const CODE_FLAG = /^-(?:c|e|p|pe|-eval|-print)$/
const PRINTS_ITS_RESULT = /^(?:--print|-[a-z]*p[a-z]*)$/
const CANNOT_READ = /^[bt]*[wax][bt]*$/
const PATH_MAKERS = new Set(['Path', 'PurePath', 'PosixPath'])
const READS_A_PATH = /\.\s*(?:read_text|read_bytes|open|readlines)\s*\(/
const ARGUMENTS_READ = 400
const textsBetween = (code: string, texts: Span[], from: number, to: number): string[] => {
  let low = 0
  let high = texts.length
  while (low < high) {
    const middle = (low + high) >> 1
    if ((texts[middle]?.from ?? 0) < from) low = middle + 1
    else high = middle
  }
  const found: string[] = []
  for (let i = low; i < texts.length && (texts[i]?.to ?? to + 1) <= to; i++) found.push(code.slice(texts[i]?.from, texts[i]?.to))
  return found
}
const AFTER_A_READ = 24
const ITS_NAMES_ONLY = /^\s*\.\s*keys\s*\(/
const envFileReadByCode = (code: string, { masked, texts }: CodeRead, closeOf: (open: number) => number, rules: CodeRules): string | undefined => {
  for (const found of masked.matchAll(rules.readsAFile)) {
    const call = found[1] ?? ''
    const open = found.index + found[0].length - 1
    const literals = textsBetween(code, texts, open + 1, Math.min(closeOf(open), open + 1 + ARGUMENTS_READ))
    const file = literals.find(isEnvFile) ?? (call === 'dotenv_values' && literals.length === 0 ? '.env' : undefined)
    if (!file || (call === 'open' && literals.some(l => CANNOT_READ.test(l))) || (PATH_MAKERS.has(call) && !READS_A_PATH.test(masked))) continue
    if (ITS_NAMES_ONLY.test(masked.slice(closeOf(open) + 1, closeOf(open) + 1 + AFTER_A_READ))) continue
    return file
  }
  return undefined
}

const BEFORE_READ = 80
const AFTER_READ = 400
const PLAIN_NAME = /^[A-Za-z_]\w*$/
const INNERMOST_BRACKETS = /\([^()\[\]]*\)|\[[^()\[\]]*\]/g
const BRACKETS_READ = 12
const FIXED_TEXT = /(['"`])_*\1/g
const NAMES_SOMETHING = /[A-Za-z_$]/
const HOLDS_A_NAME_OR_A_BRACKET = /[A-Za-z_$\u0001\u0002()\[\]]/
const withBracketsEmptied = (text: string): string => {
  let flat = text
  for (let depth = 0; depth < BRACKETS_READ && /[(\[]/.test(flat); depth++) flat = flat.replace(INNERMOST_BRACKETS, found => (found.startsWith('(') ? '\u0001' : '\u0002'))
  return flat
}
type Use = { at: number; end: number; named: RegExp[]; wholeEnvironment: boolean }
const printedByCode = (c: Read, words: string[]): string | undefined => {
  const head = (words[0] ?? '').split('/').pop() ?? ''
  const language = c.language ?? (/^python[\d.]*$/.test(head) ? 'python' : head === 'node' ? 'node' : '')
  const rules = CODE[language]
  const flagAt = words.findIndex(word => CODE_FLAG.test(word))
  const read = c.program && 'text' in c.program ? c.program.text : undefined
  const code = read ?? (flagAt < 0 ? undefined : words[flagAt + 1])
  if (!rules || code === undefined) return undefined
  const codeRead = rules.read(code)
  const { masked } = codeRead
  const { around, closeOf } = roundBracketsOf(masked)
  const before = (at: number): string => masked.slice(Math.max(0, at - BEFORE_READ), at)
  const resultIsPrinted = language === 'node' && words.some(word => word !== code && PRINTS_ITS_RESULT.test(word))
  const printers = new Set([...masked.matchAll(rules.outputCall)].map(call => call.index + call[0].length - 1))
  for (const stream of masked.matchAll(rules.handedOutput)) {
    const handedTo = around[stream.index] ?? -1
    if (handedTo >= 0 && !rules.aChildsOwnStream.test(before(stream.index))) printers.add(handedTo)
  }
  const printedDepth = insideAny(printers, closeOf, masked.length)
  const handedToAChild = (at: number): boolean => {
    const given = rules.givenToAChild.exec(before(at))
    const holds = around[at] ?? -1
    const call = given?.[0].includes('(') && holds >= 0 ? (around[holds] ?? -1) : holds
    return !!given && call >= 0 && rules.runsAChild.test(before(call))
  }
  const uses: Use[] = [
    ...[...masked.matchAll(rules.environment)].map(found => ({ at: found.index, end: found.index + found[0].length, named: rules.named, wholeEnvironment: true })),
    ...[...masked.matchAll(rules.getter?.call ?? /(?!)/g)].map(found => ({ at: found.index, end: found.index + found[0].length, named: rules.getter ? [rules.getter.named] : [], wholeEnvironment: false })),
  ]
  for (const use of uses) {
    const after = masked.slice(use.end, use.end + AFTER_READ)
    const innermost = around[use.at] ?? -1
    const named = use.named.map(pattern => pattern.exec(after)).find(Boolean)
    if (named) {
      const nameAt = use.end + (named[1] ?? '').length
      const name = code.slice(nameAt, nameAt + (named[2] ?? '').length)
      const call = (named[1] ?? '').lastIndexOf('(')
      const readEnds = call < 0 ? use.end + named[0].length : closeOf(use.end + call) + 1
      const rest = masked.slice(readEnds, readEnds + AFTER_A_READ)
      const direct = printers.has(innermost) || (resultIsPrinted && innermost < 0)
      const onlyChecked =
        rules.checkedAfter.test(rest) ||
        rules.checkedBefore.test(before(use.at)) ||
        (!!rules.asACondition && rules.asACondition.before.test(before(use.at)) && rules.asACondition.after.test(rest))
      if (direct && !onlyChecked && PLAIN_NAME.test(name) && SECRET_NAME.test(name)) return name
      continue
    }
    if (!use.wholeEnvironment || (!resultIsPrinted && (printedDepth[use.at] ?? 0) <= 0) || handedToAChild(use.at)) continue
    if (rules.namesOnly.some(only => (!only.before || only.before.test(before(use.at))) && (!only.after || only.after.test(after)) && !only.notAfter?.test(after))) continue
    return EVERY_VARIABLE
  }
  const showsMoreThanFixedText = (open: number): boolean => {
    const shown = masked
      .slice(open + 1, closeOf(open))
      .replace(rules.countInAText, count => blankedAtTheSameLength(count, '_'))
      .replace(rules.saysHowToPrint, '')
      .replace(FIXED_TEXT, '')
    return NAMES_SOMETHING.test(shown) && !withBracketsEmptied(shown).split(',').every(part => rules.onlyCounts.test(part) || !HOLDS_A_NAME_OR_A_BRACKET.test(part))
  }
  const lastStatement = (): string =>
    withBracketsEmptied(masked.replace(FIXED_TEXT, ''))
      .split(';')
      .filter(piece => piece.trim() !== '')
      .pop() ?? ''
  const outputs = (resultIsPrinted && !rules.onlyCounts.test(lastStatement())) || [...printers].some(showsMoreThanFixedText)
  if (outputs && rules.walksEveryValue.test(masked)) return EVERY_VARIABLE
  const file = outputs ? envFileReadByCode(code, codeRead, closeOf, rules) : undefined
  return file === undefined ? undefined : `the secrets in ${file}`
}

const RUNS_TEXT_FLAG = /^-[A-Za-z]*c$/
export const textsRun = (cmds: readonly (string[] | Read)[]): string[] =>
  asRead(cmds).flatMap(c => {
    const [head, ...args] = pastPrefixes(c.words)
    if (head === 'eval') return args.length ? [args.join(' ')] : []
    const flagAt = head === 'emulate' ? args.findIndex(a => RUNS_TEXT_FLAG.test(a)) : -1
    const text = flagAt < 0 ? undefined : args[flagAt + 1]
    return text === undefined ? [] : [text]
  })

const secretVarIn = (word: string): string | undefined => {
  for (const m of word.matchAll(/\$\{?([A-Za-z_][A-Za-z0-9_]*)\}?/g)) {
    const name = m[1] ?? ''
    // ${#NAME} is the length, which is the safe form.
    if (m[0].startsWith('${#')) continue
    if (SECRET_NAME.test(name)) return name
  }
  return undefined
}

export const valuesSetBy = (cmds: readonly (string[] | Read)[], known?: Values): Values => valuesSet(asRead(cmds), known)

export const blockedCommand = (cmds: readonly (string[] | Read)[], raw: string, setOutside?: Values): string | undefined => {
  if (/\bgh\s+auth\s+token\b/.test(raw.replace(CAPTURED_GH_TOKEN, ''))) return 'the GitHub token'
  const read: Turned[] = asRead(cmds).map(redirectsLast)
  const values = valuesSet(read, setOutside)
  const fed = envFileFedToPrinter(read, values, raw)
  if (fed) return `the secrets in ${fed}`
  const standing = envFileAsTheCommand(read, values)
  if (standing) return `the secrets in ${standing}`
  let bareEnvsOnlySayWhatTheyAre: boolean | undefined
  for (const c of read) {
    const words = pastPrefixes(c.words)
    const [first, ...args] = words
    const onlyRedirects = withoutRedirects(words).length === 0
    if (isBareEnv(c)) {
      bareEnvsOnlySayWhatTheyAre ??= everyEnvOnlySaysWhatItIs(raw, read.filter(isBareEnv).length)
      if (!bareEnvsOnlySayWhatTheyAre) return EVERY_VARIABLE
    }
    const fedToNoCommand = onlyRedirects ? stdinFile(words) : undefined
    const shown = fedToNoCommand === undefined ? undefined : envFileNamedBy(fedToNoCommand, false, values)
    if (shown) return `the secrets in ${shown}`
    if (first === undefined || onlySetsValues(words)) continue
    const head = first.split('/').pop() ?? first
    const skipped = c.words.length - words.length
    if (READERS.has(head) && !printsNoLine(c, read, raw) && !printsNoFileLine(head, args)) {
      const file = fileWords(head, words)
        .filter(word => !((READERS_SINCE_5412.has(head) || word.at >= words.length - (c.writtenFirst ?? 0)) && OUTPUT_TO_THE_NEXT_WORD.test(words[word.at - 1] ?? '')))
        .filter(word => !(head === 'base64' && BASE64_WRITES_THE_NEXT_WORD.test(words[word.at - 1] ?? '')))
        .map(word => (word.flagValue ? (isEnvFile(word.text) ? word.text : undefined) : envFileNamedBy(word.text, head === 'tr' || matchesNoFile(c, word.at + skipped), values)))
        .find(Boolean)
      if (file) return `the secrets in ${file}`
    }
    const copied = head === 'dd' && !args.some(ddKeeps) ? args.find(a => a.startsWith('if=')) : undefined
    const input = copied === undefined ? undefined : envFileNamedBy(copied.slice('if='.length), false, values)
    if (input) return `the secrets in ${input}`
    const byCode = printedByCode(c, words)
    if (byCode) return byCode
    if (head === 'echo' || head === 'printf') {
      const v = args.map(secretVarIn).find(Boolean)
      if (v) return v
    }
    if (head === 'printenv') {
      const names = args.filter(a => !a.startsWith('-'))
      if (withoutRedirects(names).length === 0) return EVERY_VARIABLE
      const v = names.find(n => SECRET_NAME.test(n))
      if (v) return v
    }
    if (head === 'env' && withoutRedirects(args).every(a => a.startsWith('-'))) return EVERY_VARIABLE
    if (dumpsEveryVariable(words)) return EVERY_VARIABLE
    const filter = head === 'jq' ? jqFilter(args) : head === 'gh' ? ghJqFilter(args) : undefined
    const byJq = filter === undefined ? undefined : printedByJq(filter)
    if (byJq) return byJq
  }
  return undefined
}
