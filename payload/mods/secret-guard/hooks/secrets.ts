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
export const commandRefusal = (what: string): string => `Blocked: this would print ${what}. ${SAFE_WAY}`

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
export type Read = { words: string[]; pipedFrom?: string[]; substitution?: true; behind?: string[]; env?: string[]; unread?: string; literal?: boolean[]; unexpanded?: boolean[] }

const CAPTURED_GH_TOKEN =/\b[A-Za-z_][A-Za-z0-9_]*=\$\(\s*gh\s+auth\s+token\b[^)]*\)/g
// Everything that prints a file's lines, the text tools included (lessons review: grep . .env).
const READERS = new Set([
  'cat', 'head', 'tail', 'less', 'more', 'bat', 'nl', 'strings', 'xxd', 'od', 'tac',
  'grep', 'egrep', 'fgrep', 'rg', 'awk', 'sed', 'cut', 'sort', 'uniq', 'tr', 'jq', 'column', 'paste',
])

// A filter tool's first plain argument is its program or pattern, not a file, unless the program
// came with a flag (grep -e, awk -f, jq --arg is not one): a jq filter starting .env. was refused
// live on 2026-10-03.
const PROGRAM_FIRST = new Set(['grep', 'egrep', 'fgrep', 'rg', 'awk', 'sed', 'jq'])
const PROGRAM_FLAGS = new Set(['-e', '--regexp', '-f', '--file', '--expression'])
const fileArgs = (head: string, args: string[]): string[] => {
  const plain = args.filter(a => !a.startsWith('-'))
  return PROGRAM_FIRST.has(head) && !args.some(a => PROGRAM_FLAGS.has(a)) ? plain.slice(1) : plain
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
// Words the shell reads past to the command they stand before, which the reader can leave at the
// head of a command's words.
const BEFORE_COMMAND = new Set(['builtin', 'command', 'noglob', 'nocorrect', '-'])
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
  const read = cmds.map(c => (Array.isArray(c) ? { words: c } : c))
  for (const c of read) {
    const [first, ...args] = c.words
    if (first === undefined) continue
    const head = first.split('/').pop() ?? first
    if (READERS.has(head) && !printsNoLine(c, read, raw)) {
      const file = fileArgs(head, args).find(isEnvFile)
      if (file) return `the secrets in ${file}`
    }
    if (head === 'echo' || head === 'printf') {
      const v = args.map(secretVarIn).find(Boolean)
      if (v) return v
    }
    if (head === 'printenv') {
      const names = args.filter(a => !a.startsWith('-'))
      if (names.length === 0) return 'every environment variable'
      const v = names.find(n => SECRET_NAME.test(n))
      if (v) return v
    }
    if (head === 'env' && args.every(a => a.startsWith('-'))) return 'every environment variable'
  }
  return undefined
}
