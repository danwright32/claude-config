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

// ---- commands that print a secret ----
//
// The command is read by mod-kit's one shared reader ($.modkit.pipeline): each simple command as
// its words, quotes removed, sudo and env looked past, a shell's -c read as what it runs (L613).
// This judges what it hands back. The gh token check alone reads the command as written, because
// whether the token was captured into a variable is a property of how the command is spelled.

/** One simple command as mod-kit's reader gives it: its words, and the marks this guard reads. */
export type Read = { words: string[]; pipedFrom?: string[]; substitution?: true; behind?: string[]; env?: string[]; unread?: string; literal?: boolean[]; unexpanded?: boolean[]; language?: string; program?: { text: string; stdin?: true } | { unreadable: string }; heredocs?: unknown[] }

const CAPTURED_GH_TOKEN =/\b[A-Za-z_][A-Za-z0-9_]*=\$\(\s*gh\s+auth\s+token\b[^)]*\)/g
const READERS = new Set([
  'cat', 'head', 'tail', 'less', 'more', 'bat', 'nl', 'strings', 'xxd', 'od', 'tac',
  'grep', 'egrep', 'fgrep', 'rg', 'awk', 'sed', 'cut', 'sort', 'uniq', 'tr', 'jq', 'column', 'paste',
  'base64', 'base32', 'rev', 'diff', 'sdiff', 'comm', 'fold', 'fmt', 'pr', 'expand', 'unexpand', 'hexdump',
  'perl', 'ruby',
])

const PROGRAM_FIRST = new Set(['grep', 'egrep', 'fgrep', 'rg', 'awk', 'sed', 'jq'])
const PROGRAM_FLAGS = new Set(['-e', '--regexp', '-f', '--file', '--expression'])
const PROGRAM_IN_A_CLUSTER = new Set(['grep', 'egrep', 'fgrep', 'rg', 'awk', 'sed'])
const PROGRAM_BY_LONG_FLAG = /^--(?:regexp|file|expression)=/
const CLUSTER_WITH_PROGRAM = /^-[A-Za-z]*[ef]/
const STDIN_JOINED_TO_NAME = /^\d*<(?=[^<(&])/

type Word = { text: string; at: number }
const fileWords = (head: string, words: string[]): Word[] => {
  const args = words.slice(1).map((text, i) => ({ text: text.replace(STDIN_JOINED_TO_NAME, ''), at: i + 1 }))
  const end = args.findIndex(a => a.text === '--')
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
const mayNameEnvFile = (word: string, literal: boolean): boolean => {
  if (isEnvFile(word)) return true
  if (literal || !FILLED_BY_THE_SHELL.test(word) || EXAMPLE_NAME.test(word)) return false
  const reached = statesAfter(word, new Set([SEGMENT_START]))
  return reached.has(ENV_NAME) || reached.has(ENV_NAME_SUFFIXED)
}

// A grep that only counts, answers with its exit code or lists file names prints no line of the
// file it reads, so it may read an env file (#5329). What it does print is a count or the file's
// name, and a command handed that can print the file, so the reading holds only where the Bash
// call's own output is all that receives it, and only for a grep this can be sure of. Any other
// grep is refused as before:
//   - only grep, egrep and fgrep by their bare names or at /usr/bin, run as typed: never ripgrep
//     or a program of that name somewhere else, never behind another program, with a setting on
//     the command, or inside a substitution;
//   - a quiet flag before the pattern, and no option but those a POSIX grep, BSD grep and ugrep
//     all read as taking no value and printing nothing more. A bare grep in a Bash call is a
//     shell function over two of those programs, and an option only one knows may take the quiet
//     flag as its value or change what a quiet run prints;
//   - every word of it is one the shell hands on as a word that starts as typed: none starts
//     with an expansion, with braces the shell expands or with a pattern it fills in from file
//     names, and a variable inside one is the variable of a for loop the command writes, which
//     holds one word and never several;
//   - its output reaches no other command: no pipe out of it or out of a block around it, no
//     file and no other open stream, the null device and the error stream apart;
//   - the command defines no function or alias, runs no text as code, holds no command the reader
//     could not read, runs no builtin that sets a variable or an option of the shell, makes no
//     array, writes no arithmetic command or expansion, and names neither where the shell finds
//     a program nor the options grep starts with anywhere but where one is only read.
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

// Whether the shell hands grep this word as one word that starts as typed, so a word read as the
// pattern or a file cannot arrive as an option. A value keeps the text before it, so only a word
// that starts with an expansion, with braces the shell expands or with a pattern it fills in from
// file names, one of which can be named like an option, can turn into one; and only a value of
// several words can put a word of its own after the first. The variable of a for loop holds one
// word and zsh does not split it, so it is the one expansion read as safe inside a word.
const VARIABLE = /\$(?:\{([A-Za-z_]\w*)\}|([A-Za-z_]\w*))/g
const oneWordAsTyped = (word: string, at: number, c: Read, raw: string): boolean => {
  if (/^[{*?[]/.test(word) && !c.literal?.[at]) return false
  if (c.unexpanded?.[at] || !/[$`]/.test(word)) return true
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
const grepAsTyped = (read: Read[], raw: string): boolean =>
  !DEFINES_FUNCTION.test(raw) &&
  !NAMES_GREP_SETTING.test(raw) &&
  !ASSIGNS_UNSEEN.test(raw) &&
  !read.some(c => {
    const head = c.words[0] ?? ''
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
  if (!QUIET_GREP.has(first) || !quietOptions(args) || !args.every((w, i) => oneWordAsTyped(w, i + 1, c, raw))) return false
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
const withoutRedirects = (words: string[]): string[] => {
  const kept: string[] = []
  for (let i = 0; i < words.length; i++) {
    const word = words[i] ?? ''
    const operator = /^[<>]\(/.test(word) ? null : REDIRECT.exec(word)
    if (!operator) kept.push(word)
    else if (operator[0].length === word.length) i++
  }
  return kept
}
const stdinFile = (words: string[]): string | undefined => {
  for (const [i, word] of words.entries()) {
    if (/^0?<$/.test(word)) return words[i + 1]
    const joined = /^0?<([^<(&].*)$/.exec(word)
    if (joined) return joined[1]
  }
  return undefined
}

type Values = Map<string, string[]>
const ASSIGNMENT = /^([A-Za-z_]\w*)=([\s\S]*)$/
const SETS_A_VARIABLE = new Set(['export', 'typeset', 'declare', 'local', 'readonly'])
const valuesSet = (read: Read[]): Values => {
  const values: Values = new Map()
  const keep = (name: string, value: string) => values.set(name, [...(values.get(name) ?? []), value])
  const keepAssignments = (words: string[]) => {
    for (const word of words) {
      const assigned = ASSIGNMENT.exec(word)
      if (assigned) keep(assigned[1] ?? '', assigned[2] ?? '')
    }
  }
  for (const c of read) {
    keepAssignments(c.env ?? [])
    const words = pastPrefixes(c.words)
    if (words[0] === 'for' && words[2] === 'in') for (const value of words.slice(3)) keep(words[1] ?? '', value)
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
const readsOnlyItsStdin = (c: Read): boolean => {
  const words = pastPrefixes(c.words)
  const head = (words[0] ?? '').split('/').pop() ?? ''
  if (!READERS.has(head) || c.pipedFrom || c.heredocs?.length || words.some(word => /^\d*<<?</.test(word) || /^\d*<$/.test(word))) return false
  return stdinFile(words) === undefined && fileWords(head, withoutRedirects(words)).length === 0
}
const envFileFedToPrinter = (read: Read[], values: Values): string | undefined => {
  for (const c of read) {
    const words = pastPrefixes(c.words)
    const source = stdinFile(words)
    const file = source === undefined ? undefined : envFileNamedBy(source, false, values)
    const block = BLOCK_ENDS.has(words[0] ?? '')
    if (!file || (!block && !FILLS_FROM_STDIN.has(words[0] ?? ''))) continue
    if (block && read.some(readsOnlyItsStdin)) return file
    const fillers = block ? read.filter(o => FILLS_FROM_STDIN.has(headOf(o))) : [c]
    const filled = new Set(fillers.flatMap(o => [...pastPrefixes(o.words).slice(1).filter(word => VARIABLE_NAME.test(word)), ...FILLED_WITH_NO_NAME]))
    if (fillers.length && read.some(o => PRINTS_ITS_WORDS.has(headOf(o)) && pastPrefixes(o.words).slice(1).some(word => showsValueOf(word, filled)))) return file
  }
  return undefined
}

const SETS_A_VALUE = /^[A-Za-z_]\w*\+?=/
const OPENS_AN_ARRAY = /^[A-Za-z_]\w*\+?=\(/
const envFileAsTheCommand = (read: Read[], values: Values): string | undefined => {
  let insideAnArray = false
  for (const c of read) {
    const arrayWords: boolean = insideAnArray || [...(c.env ?? []), ...c.words].some(word => OPENS_AN_ARRAY.test(word))
    insideAnArray = arrayWords && !c.words.some(word => word.endsWith(')'))
    const words = pastPrefixes(c.words)
    const first = words[0]
    if (arrayWords || first === undefined || SETS_A_VALUE.test(first)) continue
    const file = envFileNamedBy(first, !!c.literal?.[c.words.length - words.length], values)
    if (file) return file
  }
  return undefined
}

const dumpsEveryVariable = (words: string[]): boolean => {
  const [head = '', ...rest] = withoutRedirects(words)
  const flags = rest.filter(word => /^[-+]/.test(word))
  if (rest.length > flags.length) return false
  if (head === 'set') return flags.length === 0
  if (head === 'export') return flags.every(f => f === '-p')
  return (head === 'declare' || head === 'typeset') && flags.every(f => /^-[^fF]*$/.test(f))
}
const CUT_TO_NAMES = /^(?:\/usr\/bin\/)?cut (?:-s )?(?:-d ?= -f ?1|-f ?1 -d ?=)(?: -s)?$/
const feedsOnlyACutToNames = (c: Read, read: Read[]): boolean => {
  const next = read[read.indexOf(c) + 1]
  return !!next?.pipedFrom && same(next.pipedFrom, c.words) && CUT_TO_NAMES.test(withoutRedirects(next.words).join(' '))
}

const JQ_TAKES_TWO = new Set(['--arg', '--argjson', '--slurpfile', '--rawfile'])
const JQ_TAKES_ONE = new Set(['--indent', '-L', '--library-path'])
const jqFilter = (args: string[]): string | undefined => {
  for (let i = 0; i < args.length; i++) {
    const arg = args[i] ?? ''
    if (JQ_TAKES_TWO.has(arg)) i += 2
    else if (JQ_TAKES_ONE.has(arg)) i += 1
    else if (arg === '--from-file' || /^-[A-Za-z]*f/.test(arg)) return undefined
    else if (!arg.startsWith('-')) return arg
  }
  return undefined
}
const ghJqFilter = (args: string[]): string | undefined => {
  const at = args.findIndex(a => a === '--jq' || a === '-q')
  return at >= 0 ? args[at + 1] : args.find(a => a.startsWith('--jq='))?.slice('--jq='.length)
}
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
const JQ_KEY = /^\s*(?:(?:\.\s*)?\[\s*"([^"\\]*)"\s*\]|\.\s*([A-Za-z_]\w*))/
const JQ_OBJECT_KEY = /^\s*:/
const JQ_NAMES_ONLY = /^\s*\|\s*keys(?:_unsorted)?(?![\w(])/
const JQ_LENGTH_OR_PRESENCE = /^\s*(?:\|\s*length(?![\w(])|[!=]=\s*null(?!\w))/
const printedByJq = (filter: string): string | undefined => {
  for (const found of withJqTextMasked(filter).matchAll(JQ_ENVIRONMENT)) {
    const after = filter.slice(found.index + found[0].length)
    if ((found[0] === 'env' && JQ_OBJECT_KEY.test(after)) || JQ_NAMES_ONLY.test(after)) continue
    const key = JQ_KEY.exec(after)
    const name = key?.[1] ?? key?.[2]
    if (key === null || name === undefined) return EVERY_VARIABLE
    if (SECRET_NAME.test(name) && !JQ_LENGTH_OR_PRESENCE.test(after.slice(key[0].length))) return name
  }
  return undefined
}

type CodeRules = {
  outputCall: RegExp
  output: RegExp
  environment: RegExp
  namedOrNamesOnly: { before?: RegExp; after?: RegExp; notAfter?: RegExp }[]
  walksEveryValue: RegExp
  readsAFile: RegExp
}
const PYTHON_ENVIRONMENT = String.raw`(?:\bos\.|(?<![.\w]))environb?\b`
const CODE: Record<string, CodeRules> = {
  python: {
    outputCall: /\b(?:print|pprint|pp|sys\.std(?:out|err)\.write)\s*\(/g,
    output: /\b(?:print|pprint|pp)\s*\(|\bsys\.std(?:out|err)\b/,
    environment: new RegExp(PYTHON_ENVIRONMENT, 'g'),
    namedOrNamesOnly: [
      { after: /^\s*\[\s*(['"])[^'"]*\1\s*\]/ },
      { after: /^\s*\.\s*(?:get|pop|setdefault)\(\s*['"]/ },
      { after: /^\s*\.\s*keys\s*\(/ },
      { before: /\bin\s+$/, notAfter: /^\s*\.\s*(?:items|values)\s*\(/ },
      { before: /\b(?:len|sorted|list|set|tuple|bool|iter)\(\s*$/, after: /^\s*\)/ },
    ],
    walksEveryValue: new RegExp(String.raw`${PYTHON_ENVIRONMENT}\s*\.\s*(?:items|values)\s*\(`),
    readsAFile: /\b(open|dotenv_values|Path|PurePath|PosixPath)\s*\(/g,
  },
  node: {
    outputCall: /\b(?:console\.\w+|process\.std(?:out|err)\.write)\s*\(/g,
    output: /\bconsole\.\w+\s*\(|\bprocess\.std(?:out|err)\b/,
    environment: /\bprocess\.env\b/g,
    namedOrNamesOnly: [
      { after: /^\s*\.\s*[A-Za-z_$][\w$]*/ },
      { after: /^\s*\[\s*(['"`])[^'"`]*\1\s*\]/ },
      { before: /\bin\s+$/ },
      { before: /\bObject\.(?:keys|hasOwn)\(\s*$/ },
    ],
    walksEveryValue: /\bObject\.(?:entries|values)\(\s*process\.env\b/,
    readsAFile: /\b(readFileSync|readFile|createReadStream)\s*\(/g,
  },
}
const closingQuote = (code: string, open: number): number => {
  for (let i = open + 1; i < code.length; i++) {
    if (code[i] === '\\') i++
    else if (code[i] === code[open]) return i
  }
  return code.length
}
const argumentsAt = (code: string, open: number): string => {
  let depth = 0
  for (let i = open; i < code.length; i++) {
    const ch = code[i]
    if (ch === '"' || ch === "'" || ch === '`') i = closingQuote(code, i)
    else if (ch === '(') depth++
    else if (ch === ')' && --depth === 0) return code.slice(open + 1, i)
  }
  return code.slice(open + 1)
}
const argumentsOfEach = (code: string, calls: RegExp): { call: string; text: string }[] =>
  [...code.matchAll(calls)].map(m => ({ call: m[1] ?? '', text: argumentsAt(code, m.index + m[0].length - 1) }))
const holdsWholeEnvironment = (text: string, rules: CodeRules): boolean =>
  [...text.matchAll(rules.environment)].some(found => {
    const before = text.slice(0, found.index)
    const after = text.slice(found.index + found[0].length)
    return !rules.namedOrNamesOnly.some(
      use => (!use.before || use.before.test(before)) && (!use.after || use.after.test(after)) && !use.notAfter?.test(after),
    )
  })
const CODE_FLAG = /^-(?:c|e|p|pe|-eval|-print)$/
const PRINTS_ITS_RESULT = /^(?:--print|-[a-z]*p[a-z]*)$/
const STRING = /(['"`])((?:\\.|(?!\1)[^\\])*)\1/g
const WRITE_MODE = /^[rwaxbt+U]*[wax+][rwaxbt+U]*$/
const PATH_MAKERS = new Set(['Path', 'PurePath', 'PosixPath'])
const READS_A_PATH = /\.\s*(?:read_text|read_bytes|open|readlines)\s*\(/
const envFileReadByCode = (code: string, rules: CodeRules): string | undefined => {
  for (const { call, text } of argumentsOfEach(code, rules.readsAFile)) {
    const literals = [...text.matchAll(STRING)].map(m => m[2] ?? '')
    const file = literals.find(isEnvFile) ?? (call === 'dotenv_values' && literals.length === 0 ? '.env' : undefined)
    if (!file || (call === 'open' && literals.some(l => WRITE_MODE.test(l))) || (PATH_MAKERS.has(call) && !READS_A_PATH.test(code))) continue
    return file
  }
  return undefined
}
const printedByCode = (c: Read, words: string[]): string | undefined => {
  const head = (words[0] ?? '').split('/').pop() ?? ''
  const language = c.language ?? (/^python[\d.]*$/.test(head) ? 'python' : head === 'node' ? 'node' : '')
  const rules = CODE[language]
  const flagAt = words.findIndex(word => CODE_FLAG.test(word))
  const read = c.program && 'text' in c.program ? c.program.text : undefined
  const code = read ?? (flagAt < 0 ? undefined : words[flagAt + 1])
  if (!rules || code === undefined) return undefined
  const resultIsPrinted = language === 'node' && words.some(word => word !== code && PRINTS_ITS_RESULT.test(word))
  const printedTexts = resultIsPrinted ? [code] : argumentsOfEach(code, rules.outputCall).map(a => a.text)
  const outputs = resultIsPrinted || rules.output.test(code)
  if (printedTexts.some(text => holdsWholeEnvironment(text, rules)) || (outputs && rules.walksEveryValue.test(code))) return EVERY_VARIABLE
  const file = outputs ? envFileReadByCode(code, rules) : undefined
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

// What a command would print, when that is a secret: a name, "the secrets in <file>", or every
// variable. Undefined when the command is fine.
export const blockedCommand = (cmds: readonly (string[] | Read)[], raw: string): string | undefined => {
  if (/\bgh\s+auth\s+token\b/.test(raw.replace(CAPTURED_GH_TOKEN, ''))) return 'the GitHub token'
  const read = asRead(cmds)
  const values = valuesSet(read)
  const fed = envFileFedToPrinter(read, values)
  if (fed) return `the secrets in ${fed}`
  const standing = envFileAsTheCommand(read, values)
  if (standing) return `the secrets in ${standing}`
  for (const c of read) {
    const words = pastPrefixes(c.words)
    const [first, ...args] = words
    if (c.behind?.[c.behind.length - 1] === 'env' && withoutRedirects(words).length === 0) return EVERY_VARIABLE
    if (first === undefined) continue
    const head = first.split('/').pop() ?? first
    const skipped = c.words.length - words.length
    if (READERS.has(head) && !printsNoLine(c, read, raw) && !printsNoFileLine(head, args)) {
      const file = fileWords(head, words)
        .map(word => envFileNamedBy(word.text, !!c.literal?.[word.at + skipped], values))
        .find(Boolean)
      if (file) return `the secrets in ${file}`
    }
    const copied = head === 'dd' && !args.some(a => a.startsWith('of=')) ? args.find(a => a.startsWith('if=')) : undefined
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
    if (dumpsEveryVariable(words) && !feedsOnlyACutToNames(c, read)) return EVERY_VARIABLE
    const filter = head === 'jq' ? jqFilter(args) : head === 'gh' ? ghJqFilter(args) : undefined
    const byJq = filter === undefined ? undefined : printedByJq(filter)
    if (byJq) return byJq
  }
  return undefined
}
