// The one reader of shell commands every mod uses (L613): each simple command a Bash call would
// run, as its words with quotes removed, judged in command position (L673). Lessons review findings
// on the guards built it up: a heredoc body is text, a here-string is not a heredoc, a heredoc that
// never ends is judged after all, the words that only run the next command are looked past, and
// only a | feeds one command what another prints (#724). Since #712 it also reads what each shell
// or interpreter runs as its program (program.ts) and judges inline code (code.ts), so a shell fed
// its script on standard input is read as the commands it runs, as a shell's -c always was.
import { codeVerdict, type CodeVerdict } from './code.ts'
import { SHELLS, STDIN_NAMES, catRead, execsOf, findRoots, kindOf, languageOf, readProgram, splitsWords, type AlsoRead, type Lang, type Program, type Reading, type Script, type Stdin } from './program.ts'

export { SHELLS }
// NAME+=value is a setting too: the shell adds the value to what the name holds and runs the
// command after it all the same, so read as the command's name it hid that command (#4873).
const ASSIGNMENT = /^[A-Za-z_][A-Za-z0-9_]*\+?=/
// The reserved words that lead a command inside a compound one, looked past so the command is in
// command position (lessons review of #724: `then git commit` was a command named then); and the
// words that open and close a group whose body shares one standard input, as a subshell's does. A
// case's clauses share it too, its `case ... in` opening the group and `esac` closing it (#730).
const LEADS = new Set(['if', 'then', 'else', 'elif', 'while', 'until', 'do', '!', '{'])
const OPENS = new Set(['if', 'while', 'until', 'for', 'select', '{'])
const CLOSES = new Set(['fi', 'done', '}', 'esac'])

// The words that only run the command after them (sudo cat .env is cat .env), each read by its own
// options, so a value is never taken for the command (#724: nice -n 10 gave a command named 10, and
// timeout, stdbuf and xargs hid the command from every guard). `values` take a value in the same
// word or the next (sudo -u dan, stdbuf -oL), `attached` only in the same word (xargs -i{}), `long`
// are the long options taking the next word unless written with =, `leading` the words before the
// command (timeout's duration), and `noRun` the options under which it runs nothing (command -v
// only prints where a command is). `whole` is for a runner whose options are whole words after one
// dash (arch's -x86_64): those listed take the next word, and every other takes none. A Map, so a
// command named constructor is no runner (L738).
type Runner = { values?: string; attached?: string; long?: string[]; leading?: number; noRun?: string; whole?: string[] }
const TIMEOUT: Runner = { values: 'ks', long: ['--kill-after', '--signal'], leading: 1 }
const RUNNERS = new Map<string, Runner>([
  ['sudo', { values: 'CDghpRrTtUu', long: ['--chdir', '--chroot', '--close-from', '--command-timeout', '--group', '--host', '--other-user', '--prompt', '--role', '--type', '--user'] }],
  ['doas', { values: 'Cu' }],
  ['env', { values: 'CPSu', long: ['--chdir', '--split-string', '--unset'] }],
  ['command', { noRun: 'vV' }],
  ['exec', { values: 'a' }],
  ['nohup', {}],
  ['time', { values: 'fo', long: ['--format', '--output'] }],
  ['nice', { values: 'n', long: ['--adjustment'] }],
  ['timeout', TIMEOUT],
  ['gtimeout', TIMEOUT],
  ['stdbuf', { values: 'eio', long: ['--error', '--input', '--output'] }],
  ['xargs', { values: 'aEdIJLnPRSs', attached: 'eil', long: ['--arg-file', '--delimiter', '--max-args', '--max-chars', '--max-procs', '--process-slot-var'] }],
  ['caffeinate', { values: 'tw' }],
  // #3021 (the lessons review of PR #3008: `setsid cp a "$like"` was read as writing nothing). flock
  // runs the command after its lock file, or with -c after the file a string its shell runs
  // (begins); given only a descriptor it runs none. ionice naming a process (-p, -P, -u) runs none.
  ['setsid', {}],
  ['flock', { values: 'wE', long: ['--wait', '--timeout', '--conflict-exit-code'], leading: 1 }],
  ['ionice', { values: 'cn', long: ['--class', '--classdata', '--pid', '--pgid', '--uid'], noRun: 'pPu' }],
  ['arch', { whole: ['-arch', '-d', '-e'] }],
  // rtk runs the command after it for a shorter output, and rtk-rewrite.sh writes it in front of
  // every gh and git command, so `rtk gh pr merge 7` is a merge to every guard (claude-config#1181:
  // the overnight judge read it as a command named rtk while the merge gates read the merge).
  ['rtk', {}],
])

// Where the command a runner at `at` runs begins, past its options and their values, its leading
// words and any assignments, with where those assignments start (#3093); undefined when it runs none,
// so it is the command itself.
const runs = (words: string[], at: number, r: Runner): { next: number; sets: number } | undefined => {
  let i = at + 1
  for (; i < words.length; i++) {
    const w = words[i] as string
    if (w === '--') {
      i++
      break
    }
    // env's lone - is its -i.
    if (w === '-') continue
    if (w.startsWith('--')) {
      if (!w.includes('=') && r.long?.includes(w)) i++
      continue
    }
    if (!w.startsWith('-')) break
    if (r.whole) {
      if (r.whole.includes(w)) i++
      continue
    }
    for (let j = 1; j < w.length; j++) {
      const letter = w[j] as string
      if (r.noRun?.includes(letter)) return undefined
      if (r.attached?.includes(letter)) break
      if (r.values?.includes(letter)) {
        if (j === w.length - 1) i++
        break
      }
    }
  }
  i += r.leading ?? 0
  const sets = i
  while (ASSIGNMENT.test(words[i] ?? '')) i++
  return i < words.length ? { next: i, sets } : undefined
}

// A heredoc's opening: exactly two <, so a here-string (<<<) is not taken for one, then <<- or <<,
// the blanks after it, and the start of its delimiter. A line can open several, read one after
// another. This reader goes line by line and does not know whether a << sits in arithmetic or in
// quotes, so it takes one as a heredoc only where the delimiter starts as a marker is written: a
// letter or _, bare or after a backslash, or a quote. `$((1<<2))` and a pattern such as `<<[ ]` in
// quoted text open none: read as heredocs, they would turn the lines after them into a body that
// never ends, and an apostrophe in a real heredoc's body further on would then open a quote that
// hides every command after it.
const OPENING = /(?<!<)<<(?!<)(-?)[ \t]*(?=\\?[A-Za-z_]|\$?['"])/g
// A << with nothing after it but blanks, and how a marker's word starts (OPENING's own rule), for an
// opener a backslash joins to the next line before the end of its marker (dropHeredocs, #3592).
const JOINED_OPENING = /(?<!<)<<(?!<)-?[ \t]*/g
const MARKER_STARTS = /^(?:\\?[A-Za-z_]|\$?['"])/
// What ends the delimiter word, as the shell reads a word.
const DELIMITER_END = new Set([' ', '\t', '\n', ';', '&', '|', '<', '>', '(', ')'])

// Whether the ' at `i`, opening a quote outside quotes, opens a `$'...'` string (#3491), in which a
// backslash escapes the character after it, a ' included. Measured 2026-11-23 on bash 3.2, zsh 5.9,
// macOS sh and ksh: `x=$'it\'s'` sets `it's` and the next line runs. Read as a plain single quoted
// string, where a backslash escapes nothing, it closed at the escaped quote and its last quote
// opened a string that ran to the end of the script, so every command after it was a word of that
// string and no guard judged any of them. The $ before the quote is one the shell reads there: an
// odd run of them, counting none a backslash escapes. dash has no such string: to it the $ is a
// character and the quote a plain one (measured: `echo $'a\' ; echo b ; echo 'c'` prints three lines
// in dash and is a syntax error to the others). A Bash call runs in bash or zsh (writes.ts,
// callShell), so this is read as they read it. After an even run (`$$'`) the two do not agree
// (shellsDiffer): the quote is read as a plain one here, and where that matters the command is unread.
const opensAnsi = (text: string, i: number): boolean => dollarsBefore(text, i) % 2 === 1
// How many $ the shell reads as its own stand right before the character at `i`: the run of $
// before it, less the first where a backslash escapes it.
const dollarsBefore = (text: string, i: number): number => {
  let dollars = 0
  while (text[i - 1 - dollars] === '$') dollars++
  let slashes = 0
  while (text[i - 1 - dollars - slashes] === '\\') slashes++
  return dollars - (slashes % 2)
}
// Where a `$'...'` string whose quote opens at `i` closes: the next ' no backslash escapes, -1 when
// none does.
const ansiEnd = (text: string, i: number): number => {
  for (let j = i + 1; j < text.length; j++) {
    if (text[j] === '\\') j++
    else if (text[j] === "'") return j
  }
  return -1
}
// Where the quote the ' at `i` opens closes, -1 when it never does: at the next ', or for a `$'...'`
// string at the next one no backslash escapes. The one reading of a single quote's end for the
// readers of a substitution's end, a test's end and a delimiter; the word reader and the line reader
// ask opensAnsi and close the string as they go.
const singleEnd = (text: string, i: number): number => (opensAnsi(text, i) ? ansiEnd(text, i) : text.indexOf("'", i + 1))

// The delimiter word starting at s[j], as the shell compares it with each body line: the whole
// word with its quotes taken out, and whether ANY part of it was quoted, by quotes or a backslash,
// whole (`'EOF'`, `"EOF"`, `\EOF`) or in part (`'E'OF`, `E"OF"`, `E\OF`, `$'EOF'`), which stops the
// shell expanding the body. A hyphen is part of the word (`END-OF`). `next` is the place right after
// the word. Undefined when there is no word or a quote in it never closes. The same reading as
// lib/shell-words.py's heredoc_opener, which the python gates use (#2060); this reader is TypeScript
// and cannot call it, so the two are held to the same markers by their tests (#2073).
const readDelimiter = (s: string, j: number): { end: string; quoted: boolean; next: number } | undefined => {
  const start = j
  const word: string[] = []
  let quoted = false
  while (j < s.length && !DELIMITER_END.has(s[j] as string)) {
    const c = s[j] as string
    if (c === '\\' && j + 1 < s.length) {
      word.push(s[j + 1] as string)
      quoted = true
      j += 2
    } else if (c === "'" || (c === '$' && s.startsWith("$'", j))) {
      const open = c === '$' ? j + 1 : j
      const k = singleEnd(s, open)
      if (k < 0) return undefined
      // In `$'...'` an escaped quote or backslash stands for that character (#3491).
      const inner = s.slice(open + 1, k)
      word.push(opensAnsi(s, open) ? inner.replace(/\\(['"\\])/g, '$1') : inner)
      quoted = true
      j = k + 1
    } else if (c === '"' || (c === '$' && s.startsWith('$"', j))) {
      j += c === '$' ? 2 : 1
      let k = j
      while (k < s.length && s[k] !== '"') k += s[k] === '\\' ? 2 : 1
      if (k >= s.length) return undefined
      word.push(s.slice(j, k).replace(/\\([\\"$`])/g, '$1'))
      quoted = true
      j = k + 1
    } else {
      word.push(c)
      j++
    }
  }
  return j === start ? undefined : { end: word.join(''), quoted, next: j }
}

// `quoted` when any of its delimiter was quoted or escaped, which stops the shell expanding $ and
// backticks in the body (#831). `torn` when it was opened on a line that ends inside a quote opened
// after it (#3491, readsLine): where its body starts cannot be read here. `inText`, on one that
// never ends, when its << stands where the shell opens no heredoc (standsInText, and quotedText
// where the line alone cannot say).
type Heredoc = { at: number; body: string; quoted: boolean; torn?: true; inText?: true }

// What dropHeredocs asks of one line, its quotes read on that line alone (a `$'...'` string with its
// escapes, #3491), from its first character, or from `from` where the line is known to start inside
// a quote that closes right before there (dropHeredocs, `sure`):
// `comment`, where its comment starts (#2407): the first # where a word would begin, outside quotes,
// or the line's length. A << after it opens no heredoc, as the shell reads it; a # misjudged as one
// only leaves a heredoc's lines to be read as commands, never drops any.
// `joins`, whether it ends in a backslash that joins the next line to it (#3022), as the shell reads
// it: its last character, itself after no backslash, outside single quotes and outside a comment.
// `quotes`, each quote on it (#3491): where it opens, where it closes (undefined for the one the
// line ends inside), and its kind.
// `was`, where its comment started by the rule before #3496 (commentAt), which took a # after any
// character JavaScript calls a space, or after an escaped blank, for one: at or before `comment`.
// A << between the two opens a heredoc now and opened none then, so its lines were read as
// commands, and dropHeredocs says which those are (`late`).
type LineQuote = { from: number; to?: number; kind: '"' | "'" | 'ansi' }
const readsLine = (line: string, from = 0): { comment: number; was: number; joins: boolean; quotes: LineQuote[] } => {
  const quotes: LineQuote[] = []
  let quote: LineQuote | undefined
  let was: number | undefined
  for (let i = from; i < line.length; i++) {
    const c = line[i] as string
    const last = i === line.length - 1
    if (quote) {
      if (c === (quote.kind === 'ansi' ? "'" : quote.kind)) {
        quote.to = i
        quote = undefined
      } else if (c === '\\' && quote.kind !== "'") {
        if (last) return { comment: line.length, was: was ?? line.length, joins: quote.kind === '"', quotes }
        i++
      }
    } else if (c === '\\') {
      if (last) return { comment: line.length, was: was ?? line.length, joins: true, quotes }
      i++
    } else if (c === '"' || c === "'") {
      quote = { from: i, kind: c === "'" && opensAnsi(line, i) ? 'ansi' : c }
      quotes.push(quote)
    } else if (c === '#') {
      if (commentAt(line, i)) return { comment: i, was: was ?? i, joins: false, quotes }
      if (was === undefined && /[\s;&|()]/.test(line[i - 1] ?? ' ')) was = i
    }
  }
  return { comment: line.length, was: was ?? line.length, joins: false, quotes }
}
// Whether the << at `at` on a line stands where the shell opens no heredoc (#3491), as far as the
// line alone says: inside single quotes or a `$'...'` string, inside double quotes with no command
// substitution opened between the quote and it (`git commit -m "$(cat <<'EOF'` does open one), or
// inside `(( ))`, where it shifts a number. This reader opens one there all the same, as it always
// has (dropHeredocs), so this only keeps one that then never ends from being called unreadable.
const standsInText = (line: string, quotes: readonly LineQuote[], at: number): boolean => {
  const before = line.slice(0, at)
  if (before.lastIndexOf('((') > before.lastIndexOf('))')) return true
  const q = quotes.find(s => s.from < at && (s.to === undefined || at < s.to))
  return q !== undefined && (q.kind !== '"' || !/\$\(|`/.test(line.slice(q.from, at)))
}
// Each heredoc a line opens, as dropHeredocs has always opened them: every << before the line's
// comment whose marker can be read, in order, with where the << stands on the line, the marker's
// word as written, and what readDelimiter reads of it.
type Opened = { at: number; tabs: boolean; word: string; end: string; quoted: boolean; next: number }
const opensOn = (line: string, facts: { comment: number }): Opened[] => {
  const found: Opened[] = []
  for (const m of line.matchAll(OPENING)) {
    const at = m.index ?? 0
    if (at >= facts.comment) break
    const d = readDelimiter(line, at + m[0].length)
    if (d) found.push({ at, tabs: m[1] === '-', word: line.slice(at + m[0].length, d.next), ...d })
  }
  return found
}
// A marker bash and zsh are known to read alike: a plain name, bare or whole in one pair of quotes.
const PLAIN_MARKER = /^(?:[A-Za-z_]\w*|'[A-Za-z_]\w*'|"[A-Za-z_]\w*")$/
// Whether a line that opens the heredocs `found`, the first of them where the scan of quoted text
// stopped, is one whose heredocs bash and zsh surely place as this reader does (dropHeredocs,
// `sure`). It joins no next line and ends inside no quote, so the first body starts on the next
// line; each marker is a plain one; and the scan follows the rest of the line to its end, stopping
// only at each further << this reader opens, so none of them stands in quoted text and no other <<
// opens a heredoc this reader does not. `wholes` is what the scan read whole on the line before
// the first of them.
// And each heredoc is the one input of a plain command that starts on this line, since zsh
// feeds a command every input it is given, one after another, where bash feeds it the last alone
// (measured 2026-11-24 on bash 3.2 and zsh 5.9: after `p1 | cat <<EOF`, `cat <<A <<B`,
// `cat <<EOF <f`, `cat <<<s <<EOF`, `p2 | { cat; } <<EOF`, `p2 | (p3; cat) <<EOF`,
// `p2 | while read l; do p3 "$l"; done <<EOF`, `p2 | cat $(p3; p4) <<EOF` and a function given
// the heredoc where it is made and called after a pipe, zsh fed more lines), and with no command
// at all zsh runs one of its own on the heredoc where bash runs none. So, outside what the scan
// read whole: no other < stands on the line from `from`, where the line's own reading starts;
// before each << stands a `;`, `&&`, `||` or `&`, or the start of a line that starts outside
// quotes (`carried` is whether it starts inside one) and after no line ending in a pipe (`piped`);
// and what stands between the last of those and the << (plainCommand) is a command's name and
// its words, with no pipe, no parenthesis, brace or bracket, so the << feeds no command that
// started before the separator, no group, loop or function a pipe may feed, and no command whose
// word held the separator. A line that starts outside quotes is read as it always was whatever
// this says of it: there it only decides whether the lines after it may still be read so.
const opensPlainly = (line: string, from: number, carried: boolean, piped: boolean, facts: { joins: boolean; quotes: readonly LineQuote[] }, found: readonly Opened[], wholes: Wholes): boolean => {
  if (facts.joins || facts.quotes.some(q => q.to === undefined) || !found.every(f => PLAIN_MARKER.test(f.word))) return false
  const quotes = [...wholes.quotes]
  const steps = [...wholes.steps]
  for (let k = 0; k < found.length; k++) {
    const next = (found[k] as Opened).next
    const rest = scanQuotes(`${line.slice(next)}\n`)
    const stop = next + rest.stop
    if (stop > line.length ? k < found.length - 1 : found[k + 1]?.at !== stop) return false
    for (const [a, b] of rest.quotes) quotes.push([a + next, b + next])
    for (const [a, b] of rest.steps) steps.push([a + next, b + next])
  }
  // Where the text of the command being read starts, the line's start or right after a separator:
  // undefined while none has been met on a line that starts inside a quote or after a pipe, and
  // after a pipe, a parenthesis, a brace, a bracket or a heredoc.
  let command: number | undefined = carried || piped ? undefined : 0
  // Whether a pipe stands before the `&&` or `||` being read, in the same list: what follows may
  // then run in one shell alone (`p2 | y=1 && cat <<EOF` ran cat in bash and not in zsh, which
  // gives a pipe into a variable's setting the status of what wrote into it), so it starts no
  // command known to run alike.
  let after = !carried && piped
  for (let i = from, k = 0; i < line.length; i++) {
    const c = line[i] as string
    const quote = quotes.find(([a, b]) => a <= i && i <= b)
    const step = steps.find(([a, b]) => a <= i && i <= b)
    if (quote) i = quote[1]
    else if (c === '<' && i !== found[k]?.at) return false
    else if (step) {
      // A substitution holding a separator is one the command reader may split a command at
      // (`cat ${y:-a;b} <<EOF` came out as two commands, the second fed the heredoc).
      if (/[;|&]/.test(line.slice(Math.max(step[0], 0), step[1] + 1))) return false
      i = step[1]
    } else if (c === '\\') i++
    else if (c === '<') {
      if (command === undefined || !plainCommand(line.slice(command, i))) return false
      command = undefined
      i = (found[k++] as Opened).next - 1
    } else if (c === ';') {
      command = i + 1
      after = false
    } else if (c === '|') {
      const second = line[i + 1]
      if (second === '|' || second === '&') i++
      command = second === '|' && !after ? i + 1 : undefined
      if (second !== '|') after = true
    } else if (c === '&' && line[i - 1] !== '>' && line[i + 1] !== '>') {
      const and = line[i + 1] === '&'
      if (and) i++
      command = and && after ? undefined : i + 1
      if (!and) after = false
    } else if ('(){}[]'.includes(c)) command = undefined
  }
  return true
}
// What the scan of quoted text (scanQuotes) read whole on one line, as places on that line: each
// quote, and each substitution it stepped over.
type Wholes = { quotes: [number, number][]; steps: [number, number][] }
// Whether the word the quote opening at `at` stands in is a variable's setting (`x='...'`,
// `x+=...`, `x[1]=...`), the word read back from the quote through whatever the scan read whole
// beside it. After a pipe into a setting alone zsh gives the status of what wrote into the pipe
// and bash gives success, so a command after `&&` ran in bash alone (measured 2026-11-24:
// `p2 | x='a` then `b' && cat <<EOF`): a line that starts inside such a quote is read alone.
const inSetting = (text: string, at: number, wholes: readonly [number, number][]): boolean => {
  let p = at
  for (;;) {
    while (p > 0 && (!/[\s;&|(){}<>'"`]/.test(text[p - 1] as string) || text[p - 2] === '\\')) p--
    const whole = wholes.find(([, to]) => to === p - 1)
    if (!whole) break
    p = whole[0]
  }
  return /^[A-Za-z_]\w*(?:\[[^\]]*\])?\+?=/.test(text.slice(p))
}
// Whether the text between a separator and a << is a plain command's: any settings of variables to
// plain values, then a name, which holds a letter and is no word of the shell's own grammar, then
// anything but a number right before the <<, which names another input than the command's own
// for the heredoc to feed. After `then`, `do`, `!` or `time` the << may feed no command, and after
// `done`, `fi` or `esac` one that began earlier; `exec` with no command turns the heredoc on the
// shell itself, for a later command to read.
const SHELL_WORD = new Set(['if', 'then', 'else', 'elif', 'fi', 'do', 'done', 'while', 'until', 'for', 'case', 'esac', 'in', 'select', 'function', 'time', 'coproc', 'repeat', 'foreach', 'end', 'always', 'nocorrect', 'exec'])
const plainCommand = (text: string): boolean => {
  const name = /^[ \t]*(?:[A-Za-z_]\w*=[\w./:~+,@%-]*[ \t]+)*([\w./~+-]+)(?=[ \t]|$)/.exec(text)?.[1]
  return name !== undefined && /[A-Za-z]/.test(name) && !SHELL_WORD.has(name) && !/(?:^|[ \t])\d+$/.test(text)
}

// A heredoc body is text, not commands, so it is dropped before anything else is read: left in, an
// apostrophe in it would open a quote that swallows the commands after it. Each body is kept with
// where its << stands in the text left, so a reader that judges what a heredoc feeds can have it
// (#698). <<- takes the leading tabs off its body, as the shell does. A heredoc that never ends is
// given as `unended` too, its body to the end of the text, since the shell still reads that body
// (and expands it, unless its delimiter was quoted) as well as its lines being read as commands here
// (#965). What the shell runs inside each body is read by readLine (#974), so the unended one says
// where its << stands too. `removed` is each run of lines taken out, as written, with the place in
// the text left where they stood, so the text of a command substitution a heredoc sits in can be put
// back whole (#2141: `"$(cat <<'EOF' ... EOF\n)"` was read as a cat of a heredoc with no body).
// A body starts after the whole line its << stands on, so where that line ends in a backslash that
// joins the next (readsLine, #3022) the next is more of the command: `cat <<EOF \` then `> out.txt`
// writes out.txt (measured on bash, zsh and dash), which read as the body's first line was no write.
// Where that line ends inside a quote opened after the << (`cat <<EOF; x="a` then `b"`), the shell
// starts the body after the line the quote closes on (measured 2026-11-23 on bash 3.2, zsh 5.9, macOS
// sh, dash and ksh). This reader goes line by line and takes the body from the next line, so the
// quote's end is dropped as body and the text left is read wrongly: such a heredoc is given as
// `torn` (#3491), and readLine marks the command it feeds unread. One whose << stands inside the
// quote (`git commit -m "$(cat <<'EOF'`) is not one: its body does start on the next line.
// `quotes` is whether `cmd` is a text read from its first character as a line of its own, whose
// quotes can be read across its lines (quotedText); not a substitution's text (readLine).
// `unsure` is where each << stands, in the text left, whose heredoc the reader is not sure it ends
// where the shells do (#3592), and readLine marks the command each feeds unread. The reading itself
// is the one it always was: a body ends at the first line that is its marker once the blanks beside
// it are taken off. Beside it each body line is read as bash and zsh read it, a line of an unquoted
// body that ends in an odd count of backslashes joined to the next before anything is compared, and
// only tabs let go of, before the marker, under <<-. A heredoc is unsure where the two readings end
// it at different lines (a marker joined to the line before, a marker with a space or a tab beside
// it, a marker split over two lines), where both end it at a line a backslash joined to the one
// before (bash and zsh compare the joined line whole where dash or ksh do not), where its marker
// stands right after a line that starts as the marker does and ends in backslashes (ksh keeps the
// first of those as text, so it joins where the others do not and the reverse), and where its
// opener is joined to the next line before the end of its marker word, so the marker is not the
// word on that line. Each is a row of hooks/lib/heredoc-closes.json, measured 2026-11-25 in bash
// 3.2, bash --posix, sh, dash, zsh, zsh emulating sh and ksh.
// `late` is where each << stands, in the text left, that opens a heredoc only since #3496: one
// after a # the older comment rule took for a comment (readsLine, `was`). Its lines are its body
// in bash and zsh, and were commands to this reader until then, so readLine reads them as commands
// as well: what the reader gave for such a text it still gives, with the heredoc beside it.
export const dropHeredocs = (cmd: string, quotes = true): { text: string; heredocs: Heredoc[]; unended?: Heredoc; removed: { at: number; lines: string[] }[]; unsure: number[]; late: number[] } => {
  const late: number[] = []
  const out: string[] = []
  const heredocs: Heredoc[] = []
  const removed: { at: number; lines: string[] }[] = []
  // `whole` is where its << stands in `cmd` itself, known while no line has been taken out; -1 after.
  // `alone` is whether its line, read alone, ends inside a quote opened after it (`sure`, below).
  // `carry`, `carrying`, `last`, `gone` and `unsure` follow the shells' reading of its body beside
  // this one's: what the lines before carried on to this line, whether the line before is joined to
  // it, that line as written, whether the shells have ended the heredoc, and whether the two
  // readings have parted.
  const open: { end: string; tabs: boolean; at: number; quoted: boolean; torn: boolean; alone: boolean; inText: boolean; whole: number; carry: string; carrying: boolean; last: string; gone: boolean; unsure: boolean }[] = []
  const unsure: number[] = []
  let body: string[] = []
  // The lines of the heredoc being read, as written, put back as commands if it never ends.
  let unended: string[] = []
  let offset = 0
  const remove = (line: string) => {
    const run = removed[removed.length - 1]
    if (run && run.at === offset) run.lines.push(line)
    else removed.push({ at: offset, lines: [line] })
  }
  // Whether the command line before this one joins it on.
  let joined = false
  // `sure` is whether every heredoc opened so far is one the scan of quoted text (scanQuotes) and
  // this reader place alike, `fresh` where in `cmd` the next scan starts (the line after the last
  // such heredoc's marker, where a shell is outside every quote), and `begins` where the next line
  // starts in `cmd`. See the line that opens a heredoc, below.
  let sure = quotes
  let fresh = 0
  let scan: (ReturnType<typeof scanQuotes> & { from: number }) | undefined
  let begins = 0
  // Whether the command line before this one ends in a pipe (or a `||`, read as one: the harmless
  // side), so the command this line starts with is fed by it (opensPlainly).
  let piped = false
  for (const line of cmd.split('\n')) {
    const starts = begins
    begins += line.length + 1
    const h = open[0]
    if (h && !joined) {
      remove(line)
      if (!h.gone) {
        const bare = (t: string) => (h.tabs ? t.replace(/^\t+/, '') : t)
        const whole = h.carry + line
        const ends = bare(whole) === h.end
        const start = bare(h.last).replace(/\\+$/, '')
        if (ends !== (line.trim() === h.end) || (ends && h.carrying)) h.unsure = true
        if (!h.quoted && bare(line) === h.end && h.last.endsWith('\\') && start !== '' && h.end.startsWith(start)) h.unsure = true
        const joins = !h.quoted && /(?<!\\)(?:\\\\)*\\$/.test(line)
        h.gone = ends
        h.carry = joins && !ends ? whole.slice(0, -1) : ''
        h.carrying = joins && !ends
        h.last = line
      }
      if (line.trim() === h.end) {
        // A shell ends a heredoc only at a line that is its marker and nothing more, a <<- one's
        // leading tabs aside, and reads on past this one (#3496).
        if ((h.tabs ? line.replace(/^\t+/, '') : line) !== h.end) sure = false
        // One not read alike from its << to its marker keeps the mark its line read alone gave it.
        heredocs.push({ at: h.at, body: body.join('\n'), quoted: h.quoted, ...(h.torn || (h.alone && !sure) ? { torn: true as const } : {}) })
        if (h.unsure) unsure.push(h.at)
        open.shift()
        body = []
        unended = []
        if (!open.length) fresh = begins
      } else {
        // A backslash ending a line of a body the shell expands may join the marker's line to it,
        // and the shell then reads on past that marker (#3496).
        if (!h.quoted && line.endsWith('\\')) sure = false
        body.push(h.tabs ? line.replace(/^\t+/, '') : line)
        unended.push(line)
      }
      continue
    }
    out.push(line)
    const alone = readsLine(line)
    let facts = alone
    let found = opensOn(line, facts)
    // A line read alone has its quotes the wrong way round when it starts inside a quote opened on
    // an earlier line: the quote's close is taken for an opening, so a << after it stands in quoted
    // text and the line seems to end inside a quote (the fourth fix round on pull request #3493: a
    // count over 202,875 recorded commands found 5 marked `torn` for nothing, each a program in
    // single quotes over several lines that closes on the line where the next command opens a
    // heredoc; bash 3.2 and zsh 5.9 ran three texts of those shapes alike on 2026-11-24). So such
    // a line is read from where that quote closes, but only where that reading is sure. The scan
    // of quoted text, started where a shell is outside every quote, stops at its first << outside
    // quotes, and that must be the first heredoc this line opens: then both place every heredoc
    // so far alike, and the line either starts inside a quote the scan read whole, which closes
    // before that <<, or starts outside every quote, where its reading is the one it always had.
    // And the line must be one that opensPlainly. Anywhere else (a line continuation, a
    // substitution or a comment the scan does not follow, a << this reader opens inside quoted
    // text, a line that joins the next or ends inside a quote, a heredoc that is not the one input
    // of a plain command starting on its line, a quote that stands in a variable's setting) the
    // line is read alone exactly as before, with whatever mark that gives it, and so is every line
    // after: `sure` never comes back. The mark a line read alone gives (`alone`) is taken off only
    // a heredoc that also ends at a line that is its marker and nothing more. Read from where the
    // quote closes, a line can gain what it lacked too: a heredoc that never ends is said, where
    // read alone its << stood in quoted text.
    if (sure && found.length) {
      if (scan?.from !== fresh) scan = { from: fresh, ...scanQuotes(cmd.slice(fresh)) }
      const at = starts - fresh
      const quote = scan.quotes.find(([from, to]) => from < at && at <= to)
      const from = quote ? quote[1] - at + 1 : 0
      const real = quote ? readsLine(line, from) : facts
      const realFound = quote ? opensOn(line, real) : found
      const onLine = (wholes: [number, number][]) => wholes.filter(([, to]) => to >= at).map(([a, b]): [number, number] => [a - at, b - at])
      const setting = quote !== undefined && inSetting(cmd.slice(fresh), quote[0], [...scan.quotes, ...scan.steps])
      sure = !setting && realFound[0]?.at === scan.stop - at && opensPlainly(line, from, quote !== undefined, piped, real, realFound, { quotes: onLine(scan.quotes), steps: onLine(scan.steps) })
      if (sure) {
        facts = real
        found = realFound
      }
    }
    for (const f of found) {
      if (f.at >= facts.was) late.push(offset + f.at)
      const torn = (read: { quotes: LineQuote[] }) => read.quotes.some(q => q.to === undefined && q.from > f.at)
      open.push({ end: f.end, tabs: f.tabs, at: offset + f.at, quoted: f.quoted, torn: torn(facts), alone: torn(alone), inText: standsInText(line, facts.quotes, f.at), whole: quotes && !removed.length ? offset + f.at : -1, carry: '', carrying: false, last: '', gone: false, unsure: false })
    }
    // An opener joined to the next line between its << and the end of its marker word: `cat <<E`,
    // a backslash, then `x` waits for the line Ex in every shell, and `cat <<`, a backslash, then
    // `E` for the line E, where this reader takes the word on the line, or opens no heredoc.
    if (facts.joins) {
      for (const m of line.matchAll(JOINED_OPENING)) {
        const at = m.index ?? 0
        if (at >= facts.comment) break
        const rest = line.slice(at + m[0].length)
        if (rest === '\\' || (MARKER_STARTS.test(rest) && ![...rest].some(c => DELIMITER_END.has(c)))) unsure.push(offset + at)
      }
    }
    offset += line.length + 1
    joined = facts.joins
    // A line holding a comment alone, or nothing, leaves a pipe before it open.
    const code = line.slice(0, facts.comment)
    if (code.trim()) piped = /\|[ \t]*$/.test(code)
  }
  const h = open[0]
  // The lines of one that never ends are put back, at the end where they stood, so none was removed.
  const run = removed[removed.length - 1]
  if (h && unended.length && run) {
    run.lines.splice(run.lines.length - unended.length)
    if (!run.lines.length) removed.pop()
  }
  // One that never ends stands in text too where the whole text's quotes say so (quotedText): a
  // quote opened on an earlier line, or a backtick or `$(` a backslash escapes, which the line alone
  // cannot say. Asked only of a << with every line before it still in place.
  const inText = h !== undefined && (h.inText || (h.whole >= 0 && inQuotedText(quotedText(cmd), h.whole)))
  if (h?.unsure) unsure.push(h.at)
  return { text: [...out, ...unended].join('\n'), heredocs, removed, unsure, late, ...(h ? { unended: { at: h.at, body: body.join('\n'), quoted: h.quoted, ...(inText ? { inText: true as const } : {}) } } : {}) }
}

// Whether the substitution from `from` to `to` in what dropHeredocs left holds a run of heredoc lines
// removed at `at`: one removed within it, a run at `to` being the last of it (the `)` closing it
// standing on the line after the heredoc's delimiter), or, for one never closed and so read to the
// end of the text, any run after it starts. The lines after the last line left are removed at a place
// past the end of the text, so without that last case a substitution never closed lost the body of
// a heredoc in it, and every command the body runs (lessons review of #2165).
const holds = (text: string, from: number, to: number, at: number): boolean => at > from && (at <= to || to >= text.length)

// The text from `from` to `to` in what dropHeredocs left, with the heredoc lines it holds put back.
const restored = (text: string, removed: readonly { at: number; lines: string[] }[], from: number, to: number): string => {
  let out = ''
  let at = from
  for (const r of removed) {
    if (!holds(text, from, to, r.at)) continue
    // A run past the end of the text stood after its last line, whose newline the text does not keep.
    out += text.slice(at, r.at) + (r.at > text.length ? '\n' : '') + r.lines.map(l => `${l}\n`).join('')
    at = r.at
  }
  return out + text.slice(at, to)
}

// Words, split on separators outside quotes. A quoted script spanning lines stays one word. Each
// command carries `from`, the place in the list of the command whose output a | feeds it (#724).
// Standard input is nothing at the top (a Bash call has none to give), the command before after a
// | or |&, and inside a subshell or an if, while, until, for or { } group whatever feeds the group,
// for every command in it, since each shares it; ;, &&, ||, & and a new line link no two commands,
// and a new line right after a | carries the pipe on. A group's closing word (`)`, `fi`, `done`,
// `}`, `esac`) is fed nothing, and what follows a | after it is fed the group's output as that word.
// Each word's place in the text is kept in `starts`, so a heredoc's << word can be matched to the
// body dropped from under it (#698).
//
// A case (#730): `case WORD in` is a command of its own that opens a group its clauses share; each
// clause's pattern, up to its `)`, is no command (a `|` in it separates alternatives, never pipes),
// the commands after it run until `;;`, `;&` or `;;&`, and `esac` closes the group. Read as a
// subshell's close, a pattern's `)` took away the feed of the loop around it.
//
// `bare`, where given, is filled with each word's expansions written outside quotes (#1834): by the
// word's place in the text, the place in the word, quotes removed, of each $ starting a variable
// ($NAME or ${NAME}) that no quote or backslash covers, whose value bash splits into words.
//
// `literal`, where given, is filled with the place in the text of each word the shell hands on as
// its characters, matching it against no file (#1951): one holding a pattern character (GLOB_CHAR)
// only inside quotes or after a backslash, with none bare and no expansion anywhere in it, so
// `'*push*'`, "app/*.css" and app/\*x are, while ''*x'', "app/"*x and '$P' are not.
//
// `unexpanded`, where given, is filled with the place in the text of each word holding a $ or a
// backtick only inside single quotes or after a backslash (#1953), or a $ the shell leaves as written
// wherever it stands (#2320, leftAsWritten), which the shell hands on as written: `'x$'`, 'costs $5',
// \$HOME, "a\$b", "^foo.*bar$" and foo$ are, while $P, "$P", '$P'$Q, x$'y' and "$(x)" are not.
//
// `subbed`, where given, is filled with each word's command substitutions (#2141): by the word's
// place in the text, where each starts in the text (`at`), where its text starts in the word and how
// long it is there (`pos`, `len`), and whether double quotes hold it, so the shell neither splits
// nor matches against files what it prints. A `$[...]` (#3070, sumEnd) is listed with them, and so
// is a `$((...))` holding a sum this reader works out (#3088).
//
// `worked`, where given, is filled with each word whose only expansions are `$[...]` or `$((...))`
// sums this reader works out (#3070, #3088, sumOf), by its place in the text: the word with each sum
// in its place.
// `unclosed` marks the command the text ends in when it ends inside a quote that never closes (#3491).
// `direct` (#3496): the command stands right after the | that feeds it, so the pipe is an input of
// its own, where `from` alone may be the pipe into the group or loop it stands in.
// `background` (#3770): a lone & ends the command, so the shell runs it in the background; a group a
// subshell's ) closes is marked on that ).
type Split = { words: string[]; starts: number[]; from?: number; unclosed?: true; direct?: true; background?: true }
// A place in the text where the word reader read on past something it cannot be sure of (#3496),
// with why: the command standing there is marked unread (readLine, `stops`), its words kept.
type Doubt = { at: number; why: string }
type InWord = { at: number; pos: number; len: number; quoted: boolean }
// The characters that make a word a pattern the shell may expand: a glob's, a brace's, and zsh's
// groups and extended glob characters, read wider than any one shell's so a word is never taken for
// one it hands on as written while some shell would match it against files.
const GLOB_CHAR = /[*?[\]{}()~^#]/
// Whether the $ at `i` is one the shell leaves as written (#2320): the command ends right after it,
// or what follows can start nothing it expands. That is a space, a tab, a new line, a slash, a dot,
// a comma or a percent sign anywhere; in double quotes the quote closing them (`"bar$"`); outside
// quotes a separator (; | &). Never a name's letter, a digit or a special parameter (@ * # ? ! $ - _),
// a brace, a bracket or a parenthesis, nor a quote outside double quotes (bash's $'..' and $".."),
// nor zsh's flags (= ~ ^ +), so a $ any shell expands is never read as text. The reading is narrow on
// purpose: a $ before anything not listed stays one the shell expands.
const leftAsWritten = (cmd: string, i: number, inDouble: boolean): boolean => {
  const next = cmd[i + 1]
  if (next === undefined || /[\s/.,%]/.test(next)) return true
  return inDouble ? next === '"' : /[;|&]/.test(next)
}
// Where the arithmetic opening at `i` ends, or undefined where this reader takes none there: the `]`
// closing a `$[` (#3070), or the last `)` of a `$((...))` that holds a sum sumOf works out (#3088).
// The two are taken by different rules, because the shells agree on one and not on the other.
// `$[...]` is the old arithmetic expansion of bash and zsh (measured 2026-11-16 on bash 3.2, zsh 5.9
// and macOS sh: `"x\\$[0-9]"` is handed on as `x\-9`), and text to dash and ksh, which hand the word
// on as typed and read a blank or a redirect inside one outside quotes as they do anywhere (measured:
// `dash -c 'echo $[1 > 2]'` writes a file named `2]`). So one is taken only where both readings give
// the same words: inside double quotes, or outside quotes holding nothing that ends a word. One
// holding a quote, a backslash or a new line, or never closed, is read as before. A bracket inside
// is matched, and a command substitution inside is part of it. It is taken whether or not its sum
// is one sumOf works out: the caller asks that, and a word holding one that is not has no `worked`.
// A `$((...))` is arithmetic in every shell (measured 2026-11-16 on bash 3.2, zsh 5.9, macOS sh, dash
// and ksh: `"a|\\$((0-9))"` is handed on as `a|\-9`), one word inside double quotes and outside them
// alike, so `inDouble` is not asked for it. One is taken only where the text up to the first `))`
// after it is on one line and is a sum sumOf works out; any other is read as before, as a
// substitution whose text says it is arithmetic.
const sumEnd = (text: string, i: number, inDouble: boolean): number | undefined => {
  if (text.startsWith('$((', i)) {
    const close = text.indexOf('))', i + 3)
    const inner = close < 0 ? '' : text.slice(i + 3, close)
    return close > 0 && !inner.includes('\n') && sumOf(inner) !== undefined ? close + 1 : undefined
  }
  if (text[i] !== '$' || text[i + 1] !== '[') return undefined
  let depth = 1
  for (let j = i + 2; j < text.length; j++) {
    const c = text[j] as string
    if (c === '\\' || c === '\n' || c === '"' || c === "'") return undefined
    const sub = c === '$' || c === '`' ? subEnd(text, j) : undefined
    if (sub !== undefined) j = sub
    else if (!inDouble && /[\s;&|<>()]/.test(c)) return undefined
    else if (c === '[') depth++
    else if (c === ']' && --depth === 0) return j
  }
  return undefined
}
// What bash and zsh both make of the text inside a `$[...]` (#3070), where this reader works it out:
// whole numbers joined by + - and *, a - before the first allowed, nothing else. A number written
// with a leading zero is octal to bash and ten based to zsh (measured: `$[010 + 1]` is 9 and 11), a
// name is a variable's value, a division may fail, and a count past 64 bits wraps, so each of those
// is not worked out, as nothing else is.
const SUM = /^\s*-?\s*(?:0|[1-9]\d*)(?:\s*[-+*]\s*(?:0|[1-9]\d*))*\s*$/
const SUM_LIMIT = 2n ** 63n
const sumOf = (inner: string): string | undefined => {
  if (!SUM.test(inner)) return undefined
  const within = (n: bigint) => n < SUM_LIMIT && n > -SUM_LIMIT
  let total = 0n
  // Each term with its sign: the products are worked first, as the shell works them.
  for (const m of inner.replace(/\s+/g, '').matchAll(/([-+]?)([\d*]+)/g)) {
    let product = 1n
    for (const n of (m[2] as string).split('*')) {
      product *= BigInt(n)
      if (!within(product)) return undefined
    }
    total += m[1] === '-' ? -product : product
    if (!within(total)) return undefined
  }
  return String(total)
}
// The text inside a sum sumEnd took, from its `$` at `i` to its end at `end`: between `$[` and `]`,
// or between `$((` and `))`.
const sumInner = (text: string, i: number, end: number): string => (text.startsWith('$((', i) ? text.slice(i + 3, end - 1) : text.slice(i + 2, end))
// The words that name a function where a command would begin (#2619): `name()`, or `function name`,
// after nothing but the reserved words that lead a command. They were read as the command, and a
// body starting on the same line as its words (`w(){ sed -i ...; }`, `w() { ...`, `w()( ... )`,
// `function w { ...`), so what the body ran was no command and a write in it was no write. They are
// a command of their own, and the body is read as the commands it holds, as one starting on the next
// line always was. `given` is how many of the words naming it are already read: with 1 the name's
// own word is still being read (`name(` seen), so `function` may stand before it; with 2 both are.
const FUNCTION_NAME = /^[A-Za-z_][A-Za-z0-9_:.-]*$/
const namesFunction = (words: readonly string[], given: 1 | 2): boolean => {
  const k = words.length
  const word = words[k - 1] === 'function'
  if (given === 2) return k >= 2 && words[k - 2] === 'function' && words.slice(0, k - 2).every(w => LEADS.has(w))
  return words.slice(0, word ? k - 1 : k).every(w => LEADS.has(w))
}
// Where the `]]` closing a test whose text starts at `from` stands (#3021), or -1: a `]]` standing
// as a word of its own, outside quotes and substitutions, before the line or the command ends (a
// new line, a `;`, a comment). A test that cannot be followed that far is not read as one.
const testEndFrom = (cmd: string, from: number): number => {
  for (let i = from; i < cmd.length; i++) {
    const c = cmd[i] as string
    if (c === '\n' || c === ';') return -1
    if (c === '\\') i++
    else if (c === "'") {
      i = singleEnd(cmd, i)
      if (i < 0) return -1
    } else if (c === '"') {
      for (i++; i < cmd.length && cmd[i] !== '"'; i++) {
        if (cmd[i] === '\\') i++
        else if (cmd[i] !== '<' && cmd[i] !== '>') i = subEnd(cmd, i) ?? i
      }
      if (i >= cmd.length) return -1
    } else if (c === '#' && /\s/.test(cmd[i - 1] as string)) return -1
    else if (subEnd(cmd, i) !== undefined) i = subEnd(cmd, i) as number
    else if (c === ']' && cmd[i + 1] === ']' && /\s/.test(cmd[i - 1] as string) && /^(?:[\s;&|)]|$)/.test(cmd.slice(i + 2, i + 3))) return i
  }
  return -1
}
const split =(cmd: string, bare?: Map<number, number[]>, literal?: Set<number>, unexpanded?: Set<number>, subbed?: Map<number, InWord[]>, worked?: Map<number, string>, compares?: Set<number>, braces?: number[], doubts?: Doubt[]): Split[] => {
  const cmds: Split[] = []
  // For `doubts` (#3496): the word a parenthesis opened inside a word began in, and where in the
  // word it stands, so the group can be read whole at the ) that closes it (a pattern's qualifier).
  let groupWord = -1
  let groupAt = 0
  let words: string[] = []
  let starts: number[] = []
  let word = ''
  let start = 0
  let inWord = false
  let wordBare: number[] = []
  let wordSubs: InWord[] = []
  // For `worked`: each `$[...]` and each `$((...))` sumEnd took in the word being read (#3070,
  // #3088), where it stands in the word and what it comes to, undefined where that is not worked
  // out (sumOf), as only a `$[...]` can be.
  let wordSums: { pos: number; len: number; text: string | undefined }[] = []
  // For `literal`: whether the word being read holds a pattern character quoted, one bare, and an
  // expansion (a $ or a backtick, quoted or not, or a substitution).
  let globQuoted = false
  let globBare = false
  let expands = false
  const quotedChar = (c: string) => {
    if (GLOB_CHAR.test(c)) globQuoted = true
    if (c === '$' || c === '`') expands = true
  }
  // For `unexpanded`: whether the word being read holds a $ or a backtick the shell hands on as
  // written (in single quotes, after a backslash, or a $ the shell leaves as written wherever it
  // stands, leftAsWritten, #2320), and one it expands (any other bare or double quoted one, or a
  // substitution).
  let dollarText = false
  let dollarLive = false
  const dollar = (c: string, live: boolean) => {
    if (c !== '$' && c !== '`') return
    if (live) dollarLive = true
    else dollarText = true
  }
  const bareChar = (c: string) => {
    if (GLOB_CHAR.test(c)) globBare = true
    if (c === '$' || c === '`') expands = true
    dollar(c, true)
  }
  let quote: '"' | "'" | undefined
  // Whether the single quote being read is a `$'...'` string (#3491, opensAnsi), where a backslash
  // escapes the character after it. Its word is given as it always was: the $ kept, as one the shell
  // expands, and the text between the quotes as typed, backslashes included, so a guard reads the
  // word as one whose text it does not know and a string holding no escaped quote reads as before.
  let ansi = false
  // Parentheses opened inside a word ($(, <(, $((), whose closing ones belong to the word too.
  let wordParens = 0
  // What feeds the command being read, and what feeds each subshell open around it.
  let from: number | undefined
  const subshells: (number | undefined)[] = []
  // Each case open around the text being read: in a clause's pattern, or its commands.
  const cases: ('pattern' | 'body')[] = []
  const inPattern = () => cases[cases.length - 1] === 'pattern'
  // Whether the command being read stands right after the | that feeds it (Split, `direct`).
  let direct = false
  const push = (w: string[], s: number[]) => {
    cmds.push(from === undefined ? { words: w, starts: s } : { words: w, starts: s, from, ...(direct ? { direct: true as const } : {}) })
    direct = false
  }
  const begin = (i: number) => {
    if (inWord) return
    inWord = true
    start = i
    wordBare = []
    wordSubs = []
    wordSums = []
    globQuoted = false
    globBare = false
    expands = false
    dollarText = false
    dollarLive = false
  }
  const endWord = () => {
    if (inWord) {
      words.push(word)
      starts.push(start)
      if (bare && wordBare.length) bare.set(start, wordBare)
      if (subbed && wordSubs.length) subbed.set(start, wordSubs)
      if (literal && globQuoted && !globBare && !expands) literal.add(start)
      if (unexpanded && dollarText && !dollarLive && !wordSums.length) unexpanded.add(start)
      // Worked only where every `$[...]` or `$((...))` in it is, and nothing else in it is expanded.
      if (worked && wordSums.length && !dollarLive && wordSums.every(s => s.text !== undefined)) {
        let text = word
        for (const s of [...wordSums].reverse()) text = text.slice(0, s.pos) + s.text + text.slice(s.pos + s.len)
        worked.set(start, text)
      }
    }
    word = ''
    inWord = false
  }
  // A `$[...]` from `i` to its `]` at `end` (#3070), or a `$((...))` to its last `)` (#3088), is part
  // of the word it sits in, kept as typed.
  // It is an expansion for `literal` and `unexpanded`, and its text is derived as a `$((...))`'s is.
  const sum = (i: number, end: number, quoted: boolean) => {
    begin(i)
    expands = true
    wordSubs.push({ at: i, pos: word.length, len: end + 1 - i, quoted })
    wordSums.push({ pos: word.length, len: end + 1 - i, text: sumOf(sumInner(cmd, i, end)) })
    word += cmd.slice(i, end + 1)
  }
  // After a list separator a command reads what its subshell reads.
  const listed = () => {
    from = subshells[subshells.length - 1]
    direct = false
  }
  const endCmd = (): boolean => {
    endWord()
    const ended = words.length > 0
    const first = words[0] as string
    if (ended && CLOSES.has(first)) {
      if (first === 'esac') cases.pop()
      // What feeds the group this word closes is an input of the redirects written after it too
      // (#3496: `echo a | { p2; } <<EOF` gives p2 the line a and then the body in zsh, and the
      // body alone in bash), so the closing word carries it as `direct`.
      const fedBy = subshells.pop()
      listed()
      cmds.push({ words, starts, ...(fedBy !== undefined ? { direct: true as const } : {}) })
    } else if (ended) {
      push(words, starts)
      // Each opener among the reserved words it starts with opens a group (`do if`, `then {`), so
      // every closer is matched by its own opener.
      for (const w of words) {
        if (OPENS.has(w)) subshells.push(from)
        if (!LEADS.has(w)) break
      }
    }
    words = []
    starts = []
    return ended
  }
  // `case WORD in`, past the words that lead a command, ends a case's header: a command of its own,
  // then the group its clauses share, read from its first pattern.
  const caseIn = (): boolean => {
    const k = words.length
    if (k < 3 || words[k - 1] !== 'in' || words[k - 3] !== 'case' || !words.slice(0, k - 3).every(w => LEADS.has(w))) return false
    endCmd()
    subshells.push(from)
    cases.push('pattern')
    return true
  }
  const closeCase = (at: number) => {
    cases.pop()
    subshells.pop()
    listed()
    cmds.push({ words: ['esac'], starts: [at] })
  }
  // Where the `]]` of the test being read stands (#3021), -1 outside one.
  let testEnd = -1
  for (let i = 0; i < cmd.length; i++) {
    const c = cmd[i] as string
    if (quote) {
      // A `${` in double quotes holding a single quote bash and zsh do not read alike (braceDiffers):
      // `braces`, where given, is filled with where each one stands.
      if (braces && quote === '"' && c === '$' && cmd[i + 1] === '{' && braceDiffers(cmd, i)) braces.push(i)
      const sub = quote === '"' && c !== '<' && c !== '>' ? subEnd(cmd, i) : undefined
      const summed = quote === '"' ? sumEnd(cmd, i, true) : undefined
      if (ansi && c === '\\' && i + 1 < cmd.length) {
        // The character a backslash escapes in `$'...'` closes nothing, a quote least of all.
        const escaped = cmd[++i] as string
        quotedChar(escaped)
        dollar(escaped, false)
        word += c + escaped
      } else if (c === quote) quote = undefined
      else if (c === '\\' && quote === '"' && cmd[i + 1] === '\n') {
        // A backslash before a new line joins the two lines (#3022): neither is in the word. In
        // single quotes both are kept, as the shell keeps them. Right after a $ the shells part
        // (#3496, JOINED_UNREAD).
        if (cmd[i - 1] === '$') doubts?.push({ at: i, why: JOINED_UNREAD })
        i++
      } else if (c === '\\' && quote === '"' && i + 1 < cmd.length) {
        quotedChar(cmd[i + 1] as string)
        dollar(cmd[i + 1] as string, false)
        word += cmd[++i]
      } else if (summed !== undefined) {
        sum(i, summed, true)
        i = summed
      } else if (sub !== undefined) {
        // In double quotes too, a quote inside a substitution belongs to it, never closing these.
        expands = true
        dollarLive = true
        wordSubs.push({ at: i, pos: word.length, len: sub + 1 - i, quoted: true })
        word += cmd.slice(i, sub + 1)
        i = sub
      } else {
        quotedChar(c)
        dollar(c, quote === '"' && !(c === '$' && leftAsWritten(cmd, i, true)))
        word += c
      }
      continue
    }
    // A # where a word would begin starts a comment to the end of the line (#2407), as the shell reads
    // it: left in, a script's comment lines were read as commands and an apostrophe in one opened a
    // quote. The newline is left to end the command. A # inside a word or quotes is text.
    if (c === '#' && !inWord) {
      const nl = cmd.indexOf('\n', i)
      i = (nl < 0 ? cmd.length : nl) - 1
      continue
    }
    // A clause's pattern is no command: its words are dropped at the ) that ends it, and an esac
    // where a pattern would start closes the case, the character after it read as usual. A quote or
    // a backslash in a pattern is read as anywhere else.
    if (inPattern() && c !== '"' && c !== "'" && c !== '\\') {
      const separator = /[\s;&|()]/.test(c)
      if (!(separator && inWord && word === 'esac' && words.length === 0)) {
        if (c === ')') {
          word = ''
          inWord = false
          words = []
          starts = []
          cases[cases.length - 1] = 'body'
        } else if (separator) endWord()
        else {
          begin(i)
          word += c
        }
        continue
      }
      const at = start
      word = ''
      inWord = false
      closeCase(at)
    }
    // A `[[` where a command would begin opens a test (#3021), one command to its `]]`: its && and
    // || and its parentheses are words of it, and a lone & or |, or one inside a word's own
    // parentheses (a pattern it matches), is a character. Split at them, `[[ -z "$r" || "$r" == x ]]`
    // gave a command named `$r`. Only where its `]]` is found on the same line (testEndFrom):
    // otherwise it is read as before, so a command after a test never closed is not joined into it.
    if (c === '[' && !inWord && i >= testEnd && cmd[i + 1] === '[' && /\s/.test(cmd[i + 2] ?? '') && words.every(w => LEADS.has(w))) testEnd = testEndFrom(cmd, i + 2)
    if (i < testEnd && (c === '&' || c === '|')) {
      if (wordParens === 0 && cmd[i + 1] === c) {
        endWord()
        words.push(c + c)
        starts.push(i++)
      } else {
        begin(i)
        word += c
      }
      continue
    }
    if (i < testEnd && wordParens === 0 && ((c === '(' && !inWord) || c === ')')) {
      endWord()
      words.push(c)
      starts.push(i)
      continue
    }
    const sub = subEnd(cmd, i)
    const summed = sumEnd(cmd, i, false)
    if (summed !== undefined) {
      sum(i, summed, false)
      i = summed
    } else if (sub !== undefined) {
      // A substitution is part of the word it sits in, its spaces, quotes and redirects included
      // (#974: `x=$(npm publish)` gave a command named `publish)`); what it runs is read apart, by
      // readLine. A process substitution is a word of its own.
      if (c === '<' || c === '>') endWord()
      begin(i)
      expands = true
      dollarLive = true
      wordSubs.push({ at: i, pos: word.length, len: sub + 1 - i, quoted: false })
      word += cmd.slice(i, sub + 1)
      i = sub
    } else if (c === '"' || c === "'") {
      quote = c
      ansi = c === "'" && opensAnsi(cmd, i)
      // `$"..."` (#3496): bash 3.2 hands on the text between the quotes and zsh 5.9 that text after
      // a $ (measured 2026-11-25: `p3 $"x"` runs p3 with x in bash and with $x in zsh). The word is
      // given as zsh hands it on, as it was, and the command says the shells part there.
      if (c === '"' && opensAnsi(cmd, i)) doubts?.push({ at: i, why: WORD_UNREAD })
      begin(i)
    } else if ((c === '<' || c === '>') && i < testEnd && wordParens === 0 && !/[<>|&]/.test(cmd[i + 1] ?? '') && !/[<>&]/.test(cmd[i - 1] ?? '') && !(inWord && /^\d+$/.test(word))) {
      // Inside a test a `<` or a `>` standing alone compares two strings (#3415): a word of its own,
      // as the shell reads `[[ a>b ]]`, and marked, so no reader takes it for a redirect. Measured
      // 2026-11-21 on bash 3.2, zsh 5.9 and ksh: `[[ a > b ]]` and `[[ a>b ]]` write no file. One
      // written with anything a redirect can carry (`>>`, `>|`, `2>`, `&>`, `<<`, `<>`) is read as
      // it was before: no shell takes it for a comparison, and each refuses the test.
      endWord()
      words.push(c)
      starts.push(i)
      compares?.add(i)
    } else if (c === '>' || (c === '&' && cmd[i + 1] === '>')) {
      // An output redirect is its own word however it is spaced (#654): 2>&1, &>, >>, >| each one
      // word, a file descriptor number written before it included, so its & joins no two commands.
      let op = ''
      let at = i
      if (c === '>' && inWord && /^\d+$/.test(word)) {
        op = word
        at = start
        word = ''
        inWord = false
      } else endWord()
      if (c === '&') op += cmd[i++]
      op += '>'
      if (cmd[i + 1] === '>' || cmd[i + 1] === '|') op += cmd[++i]
      if (!op.startsWith('&') && cmd[i + 1] === '&') {
        op += cmd[++i]
        while (/[0-9-]/.test(cmd[i + 1] ?? '')) op += cmd[++i]
      }
      words.push(op)
      starts.push(at)
    } else if (c === '\\' && cmd[i + 1] === '\n') {
      // A backslash before a new line joins the two lines (#3022), as the shell reads them: it is no
      // character of a word, ends no word and no command, and begins none. Read as a word of its
      // own, it gave the command before it a word holding a new line (`rm -rf x \` named two files).
      // Right after a $, or between two <, the shells part (#3496, JOINED_UNREAD).
      if (cmd[i - 1] === '$' || (cmd[i - 1] === '<' && cmd[i + 2] === '<')) doubts?.push({ at: i, why: JOINED_UNREAD })
      i++
    } else if (c === '\\' && i + 1 < cmd.length) {
      begin(i)
      quotedChar(cmd[i + 1] as string)
      dollar(cmd[i + 1] as string, false)
      word += cmd[++i]
    } else if (c === '(' && inWord && cmd[i + 1] === ')' && FUNCTION_NAME.test(word) && namesFunction(words, 1)) {
      // `name()` where a command would begin names a function (#2619): a command of its own, so the
      // body after it, `{ ...; }` or `( ... )` on the same line included, is read as its commands.
      word += '()'
      i++
      endCmd()
    } else if (c === '(' && inWord) {
      if (wordParens++ === 0) {
        groupWord = start
        groupAt = word.length
      }
      bareChar(c)
      word += c
    } else if (c === ')' && wordParens > 0) {
      wordParens--
      // A group that ends a word, opened in that same word, is a pattern's qualifiers to zsh where
      // it holds no | ( or ~ (#3496). Two of them run code for each file the pattern matches: `e`
      // with a string (`*(e:'p2':)`) and `+` with a command's name (`*(+p2)`). Measured 2026-11-25
      // on zsh 5.9: `p1 /usr/bin/tru*(e:'p2 q':)` runs p2 once for each of three files, then p1,
      // and bash 3.2 refuses the line. The reader gave p1 alone. What follows an e or a + is not
      // read here, so any such group holding either marks the command: a qualifier that only
      // sorts or counts (`*(om[1])`, `*(.N)`) holds neither and marks nothing. A group right after
      // a name and its = sets an array and is none.
      if (doubts && wordParens === 0 && inWord && groupWord === start && i >= testEnd && /^(?:[ \t\n;&|<>)]|$)/.test(cmd.slice(i + 1, i + 2))) {
        const group = word.slice(groupAt + 1)
        if (/[e+]/.test(group) && !/[|~]/.test(group) && !SETS_ARRAY.test(word.slice(0, groupAt))) doubts.push({ at: start, why: ZSH_UNREAD })
      }
      begin(i)
      bareChar(c)
      word += c
    } else if (c === '(' || c === ')') {
      // A subshell's parenthesis is a command of its own (#700), so what runs inside it is read in
      // command position and a reader that follows a cd can tell where the subshell ends.
      endCmd()
      if (c === '(') {
        push([c], [i])
        subshells.push(from)
      } else {
        subshells.pop()
        cmds.push({ words: [c], starts: [i] })
        listed()
      }
    } else if (c === '|') {
      endCmd()
      if (cmd[i + 1] === '|') {
        i++
        listed()
      } else {
        // |& pipes standard error too.
        if (cmd[i + 1] === '&') i++
        from = cmds.length ? cmds.length - 1 : undefined
        direct = from !== undefined
        // A ; right after a pipe, blanks and new lines between them or not (#3496): zsh 5.9 reads
        // on to the command after it and pipes into that (measured 2026-11-25: `p1 x |; p2`,
        // `p1 x | ; p2`, `p1 x |& ; p2` and the ; on the next line each feed p2 what p1 prints),
        // and bash 3.2 refuses the line and runs nothing. Read as a separator, the ; gave the
        // command after it as fed by nothing, so a shell there was read as running no script.
        let j = i + 1
        while (cmd[j] === ' ' || cmd[j] === '\t' || cmd[j] === '\n') j++
        if (cmd[j] === ';' && cmd[j + 1] !== ';') i = j
      }
    } else if (c === ';' || c === '&') {
      const ended = endCmd()
      // #3770: a lone & (never && or a case clause's ;& and ;;&; a redirect's & is read above)
      // puts the command it ends in the background.
      const last = cmds[cmds.length - 1]
      if (c === '&' && cmd[i + 1] !== '&' && !/[&;<]/.test(cmd[i - 1] ?? '') && last && (ended || last.words[0] === ')')) last.background = true
      listed()
      // ;; ;& and ;;& end a case clause: what follows is the next pattern.
      if (c === ';' && cases[cases.length - 1] === 'body' && (cmd[i + 1] === ';' || cmd[i + 1] === '&')) {
        i++
        if (cmd[i] === ';' && cmd[i + 1] === '&') i++
        cases[cases.length - 1] = 'pattern'
      }
    } else if (c === '\n') {
      endWord()
      if (!caseIn() && endCmd()) listed()
    } else if (c === ' ' || c === '\t') {
      endWord()
      // `function name` is a command of its own too, so the `{` after it opens the body (#2619).
      if (!caseIn() && namesFunction(words, 2)) endCmd()
    } else if (c === '<' && inWord && wordParens === 0 && !/^\d*<*$/.test(word)) {
      // An input redirect begins a word of its own however it is spaced (#730), as an output one
      // does (#654): cat<<EOF, python3 -<<EOF and cmd<file name the command, and the heredoc its
      // body. A descriptor number before it stays with it, and one inside a $( ) word stays there.
      endWord()
      begin(i)
      word += c
    } else {
      begin(i)
      // A bare $ the shell leaves as written is an expansion for `literal`, as a quoted one is, and
      // text for `unexpanded` (#2320).
      if (c === '$' && leftAsWritten(cmd, i, false)) {
        expands = true
        dollar(c, false)
      } else bareChar(c)
      if (c === '$' && /[A-Za-z_{]/.test(cmd[i + 1] ?? '')) wordBare.push(word.length)
      word += c
    }
  }
  if (inPattern() && inWord && word === 'esac' && words.length === 0) {
    const at = start
    word = ''
    inWord = false
    closeCase(at)
  }
  // A quote still open where the text ends never closes (#3491): everything from where it opened
  // is one word of the command being read, so that command says so. No shell runs such a text past
  // the quote (measured 2026-11-23 on bash 3.2, zsh 5.9, macOS sh, dash and ksh: each stops with a
  // syntax error), so a text that reads this way here is most often one this reader has misread.
  const unclosed = quote !== undefined
  endCmd()
  const last = cmds[cmds.length - 1]
  if (unclosed && last) last.unclosed = true
  return cmds
}

// env -S (or --split-string) gives env a command line it splits into words itself (#730): the
// string, and the place after it, or undefined when env has none.
const envSplit = (words: readonly string[], at: number): { value: string; next: number } | undefined => {
  for (let i = at + 1; i < words.length; i++) {
    const a = words[i] as string
    if (a === '--' || (!a.startsWith('-') && a !== '-')) return undefined
    if (a.startsWith('--split-string=')) return { value: a.slice('--split-string='.length), next: i + 1 }
    if (a === '--split-string') return { value: words[i + 1] ?? '', next: i + 2 }
    if (a.startsWith('--')) {
      if (a === '--chdir' || a === '--unset') i++
      continue
    }
    for (let j = 1; j < a.length; j++) {
      const letter = a[j] as string
      if (letter === 'S') return a.slice(j + 1) ? { value: a.slice(j + 1), next: i + 1 } : { value: words[i + 1] ?? '', next: i + 2 }
      if ('CPu'.includes(letter)) {
        if (j === a.length - 1) i++
        break
      }
    }
  }
  return undefined
}

// Where the command begins: past assignments, the reserved words that lead a command, and the
// words that only run the next command. A runner with no command after it (a bare env) is the
// command itself. env -S's string is split into the words it runs, which carry no place in the
// text; and a command xargs runs is marked, since xargs gives it operands from its own input. So is
// one rtk's proxy runs (#2983), with `unread` saying why one it split from a word cannot be read;
// `expands` says whether the word at a place in the text holds a $ or backtick the shell expands.
// A caller that knows no places (a find -exec's words) takes every $ and backtick as one the shell
// expands, so a word it cannot place is unread, never read as written (lessons review of 7677fc0).
// `env` is each assignment written in front of the command or given to a runner before it (`A=1 env
// B=2 bash s.sh`), as written and in order (#3093): the settings it is run with. `behind` is the
// name of each runner looked past, in order (#3093): what the command is run behind. A runner with
// no command after it is the command, and is behind nothing.
type Begun = { words: string[]; starts: number[]; xargs: boolean; proxied: boolean; unread?: string; env: string[]; behind: string[] }
const MAY_EXPAND = (word: string): boolean => /[$`]/.test(word)
const begins = (words: string[], starts: number[], expands: (word: string, start: number) => boolean = MAY_EXPAND): Begun => {
  let w = words
  let s = starts
  let xargs = false
  let proxied = false
  let unread: string | undefined
  const env: string[] = []
  const behind: string[] = []
  let i = 0
  for (;;) {
    const word = w[i] ?? ''
    if (ASSIGNMENT.test(word) || LEADS.has(word)) {
      if (ASSIGNMENT.test(word)) env.push(word)
      i++
      continue
    }
    const name = word.split('/').pop() ?? ''
    const runner = RUNNERS.get(name)
    if (!runner) break
    const string = name === 'env' ? envSplit(w, i) : undefined
    if (string) {
      const inner = split(string.value).flatMap(x => x.words)
      w = [...inner, ...w.slice(string.next)]
      s = [...inner.map(() => -1), ...s.slice(string.next)]
      behind.push(name)
      i = 0
      continue
    }
    const ran = runs(w, i, runner)
    if (ran === undefined) break
    const { next } = ran
    env.push(...w.slice(ran.sets, next))
    // flock's -c after its lock file is a string its shell runs (#3021), read as a shell's -c is.
    if (name === 'flock' && (w[next] === '-c' || w[next] === '--command')) {
      w = ['sh', '-c', ...w.slice(next + 1)]
      s = [-1, -1, ...s.slice(next + 1)]
      behind.push(name)
      i = 0
      continue
    }
    if (name === 'xargs') xargs = true
    const proxy = name === 'rtk' && w[next] === 'proxy' ? proxyRuns(w, next) : undefined
    if (proxy === null) break
    behind.push(name)
    if (proxy !== undefined) {
      proxied = true
      // The words rtk is given, the shell having taken the redirects away.
      const given: number[] = []
      for (let k = proxy; k < w.length; k++) {
        const r = redirectAt(w, k)
        if (r) k += r - 1
        else given.push(k)
      }
      const one = given.length === 1 ? (given[0] as number) : undefined
      if (one === undefined) {
        i = proxy
        continue
      }
      // One word: rtk splits it into the command itself, so its words carry no place in the text,
      // and what a word the shell expands holds is not known before it runs. The redirects stay.
      const text = w[one] as string
      if (expands(text, s[one] ?? -1)) unread = PROXY_UNREAD
      const inner = rtkSplit(text)
      const rest = w.map((_, k) => k).filter(k => k >= proxy && k !== one)
      w = [...inner, ...rest.map(k => w[k] as string)]
      s = [...inner.map(() => -1), ...rest.map(k => s[k] ?? -1)]
      i = 0
      continue
    }
    i = next
  }
  return { words: w.slice(i), starts: s.slice(i), xargs, proxied, ...(unread ? { unread } : {}), env, behind }
}

// Why what a command runs cannot be read from its words (#3021), or undefined. Until then the reader
// gave each of these as its words alone, so every guard judged the words and never what runs:
// eval runs its text as commands; an alias changes what a later word runs; ssh runs its command on
// another machine, where no reader here follows it; a trap whose text the shell expands runs text
// nobody can read before then (the text as written is still read, readLine); and a command named
// by a value (`"$@"`, `$cmd`, `$(command -v x)`, a process substitution) is whatever that value
// holds. A name spelled after the value (`"$HOME/bin/tool"`) names the program as any path does,
// unless the value stands bare where the shell splits it into words (`bare`, #1834), when it may
// be the command and its words. A word whose every $ is text (`unexpanded`, #1953), one that sets
// a variable, and a value inside arithmetic (`arithmetic`) name no command by a value. A caller
// that knows no places (a find -exec's words) takes every $ and backtick as one the shell expands.
// `builtin` is looked past: it runs the eval, alias or trap after it.
const EVAL_UNREAD = 'run as text by eval, so what it runs cannot be read'
const NAMED_UNREAD = 'named by a value the shell expands, so what it runs cannot be read'
const ALIAS_UNREAD = 'setting an alias, which changes what a later word runs, so that cannot be read'
const TRAP_UNREAD = 'setting a trap whose text the shell expands, so what it runs later cannot be read'
const SSH_UNREAD = 'run by ssh on another machine, so what it does cannot be read'
// #3491: where the reader cannot read a script to its end, the command it stops in says so. Before,
// such a script gave the commands read up to there and nothing more, which a guard could not tell
// from a script with nothing more in it.
const QUOTE_UNREAD = 'holding a quote that never closes, so what the shell runs from there on cannot be read'
const HEREDOC_UNREAD = 'fed a heredoc that never ends, so where its body stops cannot be read'
const TORN_UNREAD = 'fed a heredoc opened on a line that ends inside a quote, so where its body starts cannot be read'
// #3592: a heredoc the reader ends at one line and a shell at another, or at none (dropHeredocs,
// `unsure`). What is read after it may be its body to that shell, where a substitution runs in
// single quotes too, or commands the reader took for its body.
const ENDS_UNREAD = 'fed a heredoc the shells do not end where it is read to end, so where its body stops cannot be read'
// A quote bash and zsh do not read alike (shellsDiffer): the command it stands in, and every one
// read after it, since the reader took one shell's reading and the other shell runs the call too.
const SHELLS_UNREAD = 'read past a quote bash and zsh do not read alike, so what the shell runs from that quote on cannot be read'
// #3496: shapes the reader read on past with nothing said, each measured 2026-11-25 on bash 3.2.57
// and zsh 5.9 with programs that only print. The command each stands in keeps the words it had and
// says why they are not the whole of what the shell does there.
// A pattern whose qualifier zsh runs as code for each file it matches (split, `doubts`).
const ZSH_UNREAD = 'holding a pattern whose qualifier zsh may run as code, so what the shell runs there cannot be read'
// `$"..."`, which bash hands on as the text between the quotes and zsh as that text after a $.
const WORD_UNREAD = 'holding a word bash and zsh do not hand on alike, so what it names cannot be read'
// A backslash and a new line right after a $, or between two <. bash joins the lines first, so
// `$`, the join and `(p3 a)` is a substitution that runs p3, and `<`, the join and `<EOF` opens a
// heredoc; zsh hands the first on as text and refuses the second. Both read `$`, the join and a
// quote as a `$'...'` string, where the reader reads a plain quote.
const JOINED_UNREAD = 'holding a backslash and a new line inside what bash joins into one mark and zsh does not, so what the shell runs there cannot be read'
// More than one input on one command: a pipe and a heredoc, two heredocs, a heredoc beside a file
// or a here string. zsh feeds the command every one, one after another, and bash only the last
// (`echo a | p2 <<EOF` gives p2 the line a and then the body in zsh, and the body alone in bash).
// The reader gives the earlier one as replaced, which is bash's reading alone.
const INPUTS_UNREAD = 'given more than one input, which zsh feeds it one after another and bash only the last of, so what it reads cannot be read'
// A heredoc dropHeredocs opened that no word of any command opens as read: `cat '<'<<'EOF'`, whose
// quoted < the word reader joins to the << into the here string word `<<<EOF`, so the body was
// dropped from every command (for `bash -s '<'<<'EOF'` both shells run the body's commands).
const UNPLACED_UNREAD = 'beside a heredoc that no word of a command opens as read, so what is fed its body cannot be read'
// `source` or `.` reading its script from standard input (`source /dev/stdin <<'EOF'`): both shells
// run the body as commands of the shell itself. Where the body can be read it is read as those
// commands (emit); where it cannot, the command says so.
const SOURCE_UNREAD = 'run as text by source from its standard input, which cannot be read, so what it runs cannot be read'
/**
 * The reasons a command is `unread` because the reader stopped in it (#3491), not because of what
 * it is, and since #3496 because it stands at a shape the reader is not sure of. Its words are read
 * as they always were, so a reader of what a command does still reads them: the mark is added to
 * that reading and never stands in its place.
 */
export const READ_STOPPED: ReadonlySet<string> = new Set([QUOTE_UNREAD, HEREDOC_UNREAD, TORN_UNREAD, ENDS_UNREAD, SHELLS_UNREAD, ZSH_UNREAD, WORD_UNREAD, JOINED_UNREAD, INPUTS_UNREAD, UNPLACED_UNREAD, SOURCE_UNREAD])
// A name and its = with nothing after, where a ( opens an array's values and no pattern's group.
const SETS_ARRAY = /^[A-Za-z_][A-Za-z0-9_]*(?:\[[^\]]*\])?\+?=$/
const SETS_PART = /^[A-Za-z_][A-Za-z0-9_]*(?:\[[^\]]*\])?\+?=/
const PLAIN_NAME = /^[A-Za-z0-9._+@%,:-]+$/
type Places = { unexpanded?: boolean[]; bare?: number[][]; arithmetic?: boolean }
const pastBuiltin = (words: readonly string[]): number => (words[0] === 'builtin' ? 1 : 0)
const unreadOf = (words: readonly string[], p: Places): string | undefined => {
  const o = pastBuiltin(words)
  const head = words[o] ?? ''
  const name = head.split('/').pop() ?? ''
  const isText = (n: number) => p.unexpanded?.[n] === true
  if (name === 'eval' && words.length > o + 1) return EVAL_UNREAD
  if (name === 'alias' && words.slice(o + 1).some(w => !w.startsWith('-') && w.includes('='))) return ALIAS_UNREAD
  if (name === 'ssh') return SSH_UNREAD
  const text = trapText(words)
  if (text !== undefined && /[$`]/.test(words[text] as string) && !isText(text)) return TRAP_UNREAD
  if (/^[<>]\(/.test(head)) return NAMED_UNREAD
  if (p.arithmetic || !/[$`]/.test(head) || isText(o) || SETS_PART.test(head)) return undefined
  if (p.bare?.[o]?.length) return NAMED_UNREAD
  return head.includes('/') && PLAIN_NAME.test(name) ? undefined : NAMED_UNREAD
}
// Which word of a trap is the text it runs later (#3021), or undefined when it runs none: `trap`
// alone, -l and -p list; `-` resets and '' ignores; a number or a lone word is a signal to reset.
// The text follows a `--` (the lessons review of PR #3008: `trap -- body EXIT` was read as running
// `--`), and a signal follows the text.
const trapText = (words: readonly string[]): number | undefined => {
  const o = pastBuiltin(words)
  if (words[o] !== 'trap') return undefined
  const dashes = words[o + 1] === '--'
  const k = o + (dashes ? 2 : 1)
  const text = words[k]
  if (text === undefined || words.length < k + 2) return undefined
  if (text.trim() === '' || text === '-' || /^\d+$/.test(text) || (!dashes && /^-[lp]/.test(text))) return undefined
  return k
}

// rtk's proxy (#2983, measured on rtk 0.31.0, `rtk proxy --help`): -v (repeatable), -u and
// --skip-env take no value, and -h or --help prints its help and runs nothing. Where the command it
// runs begins, or null when it runs none. An option it does not know is read past, as one of its
// own is, so the words after it are judged as the command. rtk 0.31.0 itself takes such an option
// for the command and fails to start it (measured again on 2026-11-15: `rtk proxy --bogus echo hi`
// and `rtk proxy -x echo hi` both end "Failed to execute command"), so reading past one judges a
// command that never runs, the stricter reading, and holds if a later rtk learns the option.
const proxyRuns = (words: readonly string[], at: number): number | null => {
  let i = at + 1
  for (; i < words.length; i++) {
    const w = words[i] as string
    if (w === '--') {
      i++
      break
    }
    if (w === '--help') return null
    if (w.startsWith('--')) continue
    if (!w.startsWith('-') || w === '-') break
    if (w.includes('h')) return null
  }
  return i < words.length ? i : null
}
// How many words a redirect at `k` takes, its target included, or 0 when the word is none. Read on
// words with their quotes removed, as operandsOf reads them.
export const redirectAt = (words: readonly string[], k: number): number => {
  const a = words[k] as string
  const o = OUTPUT_WORD.exec(a)
  const n = a.startsWith('<(') ? null : INPUT_WORD.exec(a)
  if (!o && !n) return 0
  return (o ? o[1] : n?.[3]) ? 1 : 2
}
const PROXY_UNREAD = 'split by rtk proxy from one word the shell expands, so what it runs cannot be read'
/**
 * How rtk's proxy splits the one word it is given into a command, measured on rtk 0.31.0: on blanks
 * outside quotes, a single or double quote running to its match (or to the end when it has none), no
 * backslash escape anywhere, an empty word dropped, and no shell, so ; | and $ are characters.
 */
const rtkSplit = (text: string): string[] => {
  const out: string[] = []
  let word = ''
  let quote: string | undefined
  for (const c of text) {
    if (quote) {
      if (c === quote) quote = undefined
      else word += c
    } else if (c === "'" || c === '"') quote = c
    else if (/\s/.test(c)) {
      if (word) out.push(word)
      word = ''
    } else word += c
  }
  if (word) out.push(word)
  return out
}

const HEREDOC_WORD = /^(\d*)<<(?!<)/
const OUTPUT_WORD = /^(?:\d*|&)>>?\|?&?(.*)$/
const INPUT_WORD = /^(\d*)(<<<|<<-?|<)(.*)$/
const base = (p: string) => p.split('/').pop() ?? p
const CLOSERS = new Set([')', ...CLOSES])

type Fed = { word: number; body: string; quoted: boolean; fd?: number; replaced?: true }[]

// Whether a word is a redirect onto standard input: an input redirect on descriptor 0 however it is
// written (none, 0, 00), never a process substitution, which is an argument.
const onStdin = (w: string): boolean => {
  if (w.startsWith('<(')) return false
  const m = INPUT_WORD.exec(w)
  return !!m && Number(m[1] || '0') === 0
}
// An unquoted heredoc's body as the program it feeds receives it (#975): the shell takes the
// backslash off an escaped $, backtick or backslash and joins a line ended by a backslash, so a shell
// fed `\$(rm x)` runs it. Any other backslash stays. What a substitution there prints is not known, so
// its text stays as written; the substitution itself is read where the body is (readLine).
const expandedBody = (body: string): string => body.replace(/\\([$`\\]|\n)/g, (_m, c: string) => (c === '\n' ? '' : c))

// What a command's own redirects put on its standard input, the last one winning as in the shell:
// a heredoc's body (or, when the reader has none, a heredoc it cannot read), a here-string's text, a
// file. Another descriptor's (3<file) is not standard input.
const ownStdin = (words: readonly string[], fed: Fed): Stdin | undefined => {
  let s: Stdin | undefined
  for (let i = 0; i < words.length; i++) {
    const w = words[i] as string
    const m = INPUT_WORD.exec(w)
    if (!m || w.startsWith('<(')) continue
    const at = i
    const mine = onStdin(w)
    const op = m[2] as string
    const rest = m[3] as string
    if (op === '<<<') {
      const text = rest || (words[++i] ?? '')
      if (mine) s = { text }
    } else if (op.startsWith('<<')) {
      if (!rest) i++
      const h = fed.find(f => f.word === at)
      if (mine) s = h !== undefined ? { text: h.quoted ? h.body : expandedBody(h.body) } : { unreadable: 'fed by a heredoc' }
    } else {
      const file = rest || (words[++i] ?? '')
      if (mine && file && !file.startsWith('&')) s = { files: [file] }
    }
  }
  return s
}

// A command's words past its options and redirects: what cat reads.
const operandsOf = (args: readonly string[]): string[] => {
  const out: string[] = []
  for (let i = 0; i < args.length; i++) {
    const a = args[i] as string
    const r = redirectAt(args, i)
    if (r) {
      i += r - 1
      continue
    }
    if (a.startsWith('-') && a !== '-') continue
    out.push(a)
  }
  return out
}

// What a command puts on the standard input of the one a | feeds: cat of files feeds those files,
// and cat of a heredoc its body (#730: `cat script.scpt | osascript` was read as feeding nothing);
// echo and printf their words; a group's output, or anything else, what cannot be read.
const piped = (feeder: readonly string[], fed: Fed): Stdin => {
  if (CLOSERS.has(feeder[0] as string)) return { unreadable: 'fed by what a group of commands pipes into it' }
  const name = base(feeder[0] as string)
  const args = feeder.slice(1)
  if (name === 'cat') {
    const files = operandsOf(args)
    if (files.length) return { files }
    return ownStdin(feeder, fed) ?? { unreadable: 'fed by what cat pipes into it' }
  }
  if (args.some(a => HEREDOC_WORD.test(a))) return { unreadable: 'fed by a heredoc' }
  if (name === 'echo') return { text: echoText(args) }
  if (name === 'printf') {
    const text = printfText(operandsOf(args.filter(a => a !== '--')))
    return text === undefined ? { unreadable: 'fed by what printf pipes into it' } : { text }
  }
  return { unreadable: `fed by what ${name} pipes into it` }
}

// The escapes printf's format and its %b, and echo, turn into the characters they stand for
// (lessons review of #761: they were left as written, so `printf 'a\nb' | sh` was one command). An
// escape not listed stays as written.
const ESCAPES = new Map([['n', '\n'], ['t', '\t'], ['r', '\r'], ['\\', '\\'], ['a', '\x07'], ['b', '\b'], ['f', '\f'], ['v', '\v'], ['e', '\x1b']])
const unescape = (s: string) => s.replace(/\\(.)/gs, (m, c: string) => ESCAPES.get(c) ?? m)
// echo's words after its flags, joined with a space, its escapes applied unless -E says not: sh and
// zsh apply them whatever the flags, so the reading that sees every line is the one taken.
const echoText = (args: readonly string[]): string => {
  let i = 0
  let raw = false
  for (; i < args.length && /^-[neE]+$/.test(args[i] as string); i++) if ((args[i] as string).includes('E')) raw = true
  const text = args.slice(i).join(' ')
  return raw ? text : unescape(text)
}
// What printf prints: its format with its escapes applied, each %s a value as written, each %b a
// value with its escapes applied, %% a %, the format used again while values remain. Any other
// directive (%d, %-10s) is a reading this does not reproduce, so it is none (undefined).
const printfText = (args: readonly string[]): string | undefined => {
  const format = args[0] ?? ''
  if (/%(?![sb%])/.test(format)) return undefined
  const values = args.slice(1)
  const takes = /%[sb]/.test(format)
  let out = ''
  let next = 0
  do {
    for (let i = 0; i < format.length; i++) {
      const c = format[i] as string
      const d = format[i + 1]
      if (c === '%' && d !== undefined) {
        i++
        out += d === '%' ? '%' : d === 's' ? (values[next++] ?? '') : unescape(values[next++] ?? '')
      } else if (c === '\\' && d !== undefined) {
        i++
        out += ESCAPES.get(d) ?? `\\${d}`
      } else out += c
    }
  } while (takes && next < values.length)
  return out
}

/**
 * One simple command: its words, the words of the command whose output a | feeds into it, and the
 * body of each heredoc that feeds it (#698), `word` being the place of its << word in `words`. For
 * a shell or an interpreter, what it runs (#712): the language of its inline code, its program (its
 * text, `stdin` when that came on standard input, or why it cannot be read), the script file it
 * runs instead, and what the program can do. `xargs` marks a command xargs runs, giving it
 * operands from its own input that no word names; `found` the folders find starts from, on a
 * command its -exec runs, whose {} this reader writes as one of them and stands for everything
 * under it. `substitution` marks a command the shell runs inside a command substitution (#974), and
 * `asWritten` one whose program text the shell left as written (#1171, shellLeftAsWritten).
 * `splits`, on a command run by a shell that splits an unquoted expansion's value into words (#1834,
 * splitsWords: bash, sh, dash, ksh, never zsh), gives for each word the places in it, quotes removed,
 * of each $ outside quotes whose value that shell splits; absent where no word has one.
 * `literal` gives for each word whether the shell hands it on as its characters, matching it against
 * no file (#1951): every pattern character in it quoted or after a backslash, and no expansion in
 * it; absent where no word is one.
 * `unexpanded` gives for each word whether its every $ and backtick is in single quotes or after a
 * backslash (#1953), or is a $ the shell leaves as written (#2320, leftAsWritten: `"bar$"`, foo$), so
 * the shell hands it on with no expansion; absent where no word is one. Read for every shell, where
 * `splits` is for one that splits words.
 * `proxied` marks a command rtk's proxy runs (`rtk proxy gh ...`, #2983), read past the proxy as
 * every runner is, unfiltered by rtk.
 * `unread` says why what a command runs cannot be read from its words: given one word, rtk's proxy
 * splits it into the command itself, and a word the shell expands holds what nobody can read before
 * it runs (#2983); and eval, a command a value names, an alias, ssh and a trap whose text the shell
 * expands (#3021, unreadOf). Its words are never all of what runs, so every guard holds or refuses
 * one, never judging it by its words alone. It also marks the command this reader could not read
 * the text past (#3491): one holding a quote that never closes, given even where it only sets a
 * variable, its words as read with the rest of the text inside the last; one fed a heredoc that
 * never ends; one fed a heredoc opened on a line that ends inside a quote; and one read past a quote
 * bash and zsh do not read alike, with every command read after it (shellsDiffer, braceDiffers).
 * So a script that could not be read to its end always gives a command marked so, and one that gives no commands
 * has none to give. A command whose program is the variable of a loop over
 * words written out is not one (#3272, loopPrograms): it is given once for each word, that word in
 * the variable's place, as if typed with it. A shell in such a loop's body is given so as well
 * (#4329), each word of its own that holds the variable filled in: the script it runs or the text
 * it is handed, read as what that word runs.
 * `worked` gives, for each word whose only expansions are old arithmetic (`$[...]`) of whole numbers
 * joined by + - and * (#3070, sumOf), the word as bash and zsh hand it on (`"x\\$[0-9]"` is `x\-9`),
 * null for every other word; absent where no word is one. dash and ksh hand such a word on as typed
 * (to them `$[` is text), so it is one of two known texts and never a variable's value: a reader
 * that judges it judges both. A word holding any other expansion, or a sum not worked out, has none.
 * Since #3088 a sum in `$((...))` is worked out too, which every shell does (`"a|\\$((0-9))"` is
 * `a|\-9`): a word holding no `$[` is the one text, never handed on as typed.
 * `env` is the settings the command is run with (#3093), each `NAME=value` as written and in order:
 * those written in front of it or given to a runner before it (`TMPDIR=x bash s.sh`, `env TMPDIR=x
 * bash s.sh`), after those of the shell running it, for a command in a shell's script or in a
 * substitution that shell runs; absent where there are none. env's own options (-i, -u) are not in
 * it. A command that only sets variables (`F=x;`) gives none to the commands after it.
 * `behind` is what the command is run behind (#3093), by name and in order: each word this reader
 * looked past because it only runs the command after it (`env -C copy bash s.sh` is `['env']`,
 * `sudo nice make` is `['sudo', 'nice']`), the shell whose script it stands in (`bash -c 'make'` is
 * `['bash']`), and find for what its -exec runs, after what that shell or find is itself behind;
 * absent for a command typed as it runs. Each of those can change the folder or the environment
 * the command runs in with no setting written (`env -C`, `env -i`, `env -u`, sudo, a login shell),
 * and the options that do it are not given, so a reader that needs the plain run takes any as not it.
 * `arithmetic` marks a command standing inside `(( ))` in a shell that works it out as arithmetic
 * (#3415, worksTests: bash, zsh and ksh, never sh or dash): its words are a sum's, so it runs no
 * program, a `<` or `>` in it compares two numbers, and nothing in it names a file. The four
 * parentheses are marked too, since they open and close no subshell: a name the sum gives a value
 * keeps it after them. A substitution inside one still runs, and is given as every substitution is.
 * `compares` gives for each word whether it is a `<` or a `>` comparing two strings inside a `[[ ]]`
 * test of such a shell (#3415), never a redirect; absent where no word is one. A redirect after the
 * test's `]]` is a redirect, and is not marked.
 * `followed` gives, for each word that is one variable alone (`$W`, `"$W"`, `${W}`) which the call
 * itself sets once, in the plain settings it opens with, and which nothing else in the call can
 * change, the value typed there (#3398, fixedWords, where every condition is); null for every
 * other word; absent where no word is one. Given only to a reader that asks (ReadOptions.follow),
 * and only for a command of the call's own text. The word in `words` is still the variable as
 * written, so a reader that does not ask reads exactly what it read before.
 */
export type Command = {
  words: string[]
  arithmetic?: true
  compares?: boolean[]
  env?: string[]
  behind?: string[]
  pipedFrom?: string[]
  heredocs?: Fed
  xargs?: true
  found?: string[]
  proxied?: true
  unread?: string
  language?: Lang
  program?: Program
  script?: Script
  verdict?: CodeVerdict
  substitution?: true
  asWritten?: true
  splits?: number[][]
  literal?: boolean[]
  unexpanded?: boolean[]
  derived?: (Derived | null)[]
  worked?: (string | null)[]
  followed?: (string | null)[]
  background?: true
  second?: true
  redirectsAlone?: true
}

/**
 * What a word holding a command substitution becomes when the shell runs it (#2141), beside the
 * word as typed, which keeps the substitution's text and loses any heredoc inside it: `commands`,
 * what its substitutions run, as `pipeline` gives them, and either `text`, the word with each one
 * replaced by what it prints, worked out only where each is a plain cat of a heredoc or a here
 * string, or `unresolved`, why that cannot be known. The text is derived, never typed: a guard that
 * must tell what was written from what a command made reads `words`. An unresolved word is unknown,
 * never empty and never safe.
 */
export type Derived = { text: string; commands: Command[] } | { unresolved: string; commands: Command[] }

// What a word's substitutions make of it: each read where it stands in the line (`subs`, by `at`).
const wordDerived = (word: string, inWord: readonly InWord[], subs: readonly (Ranged & { line: Line })[]): Derived => {
  const commands: Command[] = []
  let why: string | undefined
  const parts: { pos: number; len: number; text: string }[] = []
  for (const w of inWord) {
    // A $(( )) or a $[ ] is arithmetic and lists only the substitutions inside it, so every one
    // within the word's span is its own.
    for (const s of subs) if (s.at >= w.at && s.at < w.at + w.len) commands.push(...flatten(s.line, true))
    if (why) continue
    const s = subs.find(x => x.at === w.at)
    // A $[ ] of whole numbers is worked out (#3070, sumOf), as bash and zsh work it, and a $(( ))
    // as every shell does (#3088).
    const summed = !s && (word.startsWith('$[', w.pos) || word.startsWith('$((', w.pos)) ? sumOf(sumInner(word, w.pos, w.pos + w.len - 1)) : undefined
    const made = summed !== undefined ? { text: summed } : !s ? { unresolved: 'it is arithmetic, which this reader does not work out' } : s.process ? { unresolved: 'a process substitution stands for a file only the shell knows' } : printed(s.line)
    if ('unresolved' in made) why = made.unresolved
    else if (!w.quoted && (!made.text || /\s/.test(made.text) || GLOB_CHAR.test(made.text))) why = 'outside double quotes the shell splits what it prints into words and may match them against files'
    else parts.push({ pos: w.pos, len: w.len, text: made.text })
  }
  if (why) return { unresolved: why, commands }
  let text = word
  for (const p of [...parts].reverse()) text = text.slice(0, p.pos) + p.text + text.slice(p.pos + p.len)
  return { text, commands }
}

// What a substitution's commands print, where that is known: one command, a cat given nothing but
// a heredoc or a here string; the shell takes the newlines off the end.
const printed = (line: Line): { text: string } | { unresolved: string } => {
  const ran = line.filter((c): c is Command => !('sub' in c))
  const c = ran[0]
  if (!c || ran.length > 1) return { unresolved: ran.length ? 'it runs more than one command' : 'it runs no command' }
  const made = catPrints(c)
  return 'text' in made ? { text: made.text.replace(/\n+$/, '') } : made
}

// What a cat given only heredocs and here strings prints: the last one on standard input, as the
// shell gives it. A heredoc whose body the shell expands, a here string holding an expansion, a file,
// an option, or anything else cat is given leaves it unknown.
const catPrints = (c: Command): { text: string } | { unresolved: string } => {
  const name = c.words[0] as string
  if (base(name) !== 'cat') return { unresolved: `it runs ${name}, whose output this reader does not know` }
  let text: string | undefined
  for (let i = 1; i < c.words.length; i++) {
    const w = c.words[i] as string
    const m = INPUT_WORD.exec(w)
    if (!m || w.startsWith('<(') || !onStdin(w) || m[2] === '<') return { unresolved: `cat is given ${w}, which is no heredoc or here string` }
    const rest = m[3] as string
    if (m[2] === '<<<') {
      const at = rest ? i : i + 1
      if (at >= c.words.length) return { unresolved: 'a here string with no text' }
      const made = hereString(c, at, rest ? w.length - rest.length : 0)
      if ('unresolved' in made) return made
      text = `${made.text}\n`
      i = at
    } else {
      const h = (c.heredocs ?? []).find(f => f.word === i)
      if (!rest) i++
      if (!h) return { unresolved: 'a heredoc whose body this reader does not have' }
      if (!h.quoted && /[$`]/.test(h.body.replace(/\\[\\$`]/g, ''))) return { unresolved: "the heredoc's body holds an expansion the shell works out" }
      text = `${h.quoted ? h.body : expandedBody(h.body)}\n`
    }
  }
  return text === undefined ? { unresolved: 'cat reads what feeds the substitution' } : { text }
}

// A here string's text, the word at `at` past its first `skip` characters: the word's own derived
// text where a substitution made it, the word itself where it holds no expansion.
const hereString = (c: Command, at: number, skip: number): { text: string } | { unresolved: string } => {
  const d = c.derived?.[at]
  if (d) return 'text' in d ? { text: d.text.slice(skip) } : { unresolved: d.unresolved }
  const w = (c.words[at] as string).slice(skip)
  if (c.unexpanded?.[at]) return { text: w }
  if (/[$`]/.test(w)) return { unresolved: 'the here string holds an expansion the shell works out' }
  if (w.startsWith('~') && !c.literal?.[at]) return { unresolved: 'the here string starts with a ~ the shell expands' }
  return { text: w }
}

/**
 * A command line as readLine reads it: each command, and in its place the commands of each
 * substitution the shell runs (`sub`), kept together so a reader that scopes what happens inside one
 * (the write reader: a cd inside one ends with it) can tell where it ends. `pipeline` flattens it.
 */
export type Line = (Command | { sub: Line })[]

// What feeds the commands of one read: the command a | feeds them from, what is on their standard
// input, and whether xargs runs them, each given to every command no | of its own feeds. `splits`
// says the shell running them splits an unquoted expansion's value into words (#1834): the one a
// Bash call runs in, at the top, and the shell itself for the script it is given. `proxied` and
// `unread` say rtk's proxy runs them, and why what it runs cannot be read (#2983). `arithmetic` says
// the one command it feeds stands inside `(( ))`, where a value names no command (#3021), and
// `summed` that it does, or is one of the four parentheses, in a shell that works `(( ))` out as
// arithmetic (#3415, worksTests): the command is marked `arithmetic`. `env` is
// the settings they are run with (#3093): those of the shell running them, then their own. `behind`
// is what they are run behind (#3093): what the shell running them is behind, that shell, then
// their own runners.
// `stops` is why the reader could not read the text past the command (#3491, readLine): its `unread`
// where nothing else already says why what it runs cannot be read.
// `within` says the text read is part of the line that feeds it, a substitution's or a heredoc's
// lines, so that line's own reading of its quotes already covers it (readLine, quotedText).
type Feed = { pipedFrom?: string[]; stdin?: Stdin; xargs?: boolean; found?: string[]; splits?: boolean; proxied?: boolean; unread?: string; stops?: string; arithmetic?: boolean; summed?: boolean; env?: string[]; behind?: string[]; within?: boolean; deep?: number; added?: Line; second?: boolean }
// The marks a feed gives each command it feeds.
const carried = (f: Feed) => ({
  ...(f.xargs ? { xargs: true as const } : {}),
  ...(f.found ? { found: f.found } : {}),
  ...(f.proxied ? { proxied: true as const } : {}),
  ...(f.unread ? { unread: f.unread } : {}),
  ...(f.env?.length ? { env: f.env } : {}),
  ...(f.behind?.length ? { behind: f.behind } : {}),
  ...(f.second ? { second: true as const } : {}),
})
// The marks the runners in front of a command give it, beside those of the feed it is read in.
const marksOf = (b: Begun, outer: Feed): Feed => {
  const unread = b.unread ?? outer.unread
  const env = [...(outer.env ?? []), ...b.env]
  const behind = [...(outer.behind ?? []), ...b.behind]
  return { ...(b.xargs || outer.xargs ? { xargs: true } : {}), ...(b.proxied || outer.proxied ? { proxied: true } : {}), ...(unread ? { unread } : {}), ...(env.length ? { env } : {}), ...(behind.length ? { behind } : {}), ...(outer.second ? { second: true } : {}) }
}
// Whether the shell reading a command works `(( ))` out as arithmetic and reads `[[ ]]` as a test of
// its own (#3415): the nearest shell it is behind, or the one the Bash call runs in, which is bash
// or zsh. Measured 2026-11-21 on this Mac: bash 3.2, zsh 5.9 and ksh write no file for `(( n > 3 ))`
// or `[[ a > b ]]`, and dash writes 3 and b, since to it `((` opens two subshells and `[[` is a
// program's name. macOS's sh is bash, but sh is dash on other machines, so what sh runs is read as
// what dash runs: a write that may not happen is held, never one that happens missed (L648).
const worksTests = (behind: readonly string[] | undefined): boolean => {
  const shell = [...(behind ?? [])].reverse().find(name => SHELLS.has(name))
  return shell !== 'sh' && shell !== 'dash'
}
// What the commands a program runs are behind (#3093): what the program is, then the program, by its name.
const behindIt = (feed: Feed, program: string | undefined): string[] => [...(feed.behind ?? []), (program ?? '').split('/').pop() ?? '']

// A command's output redirects that name a file, each with its target: `> f`, `>> f`, `>| f`,
// `&> f`, `2> f`, and a `>&` whose target is no descriptor. A descriptor copy (2>&1) names none.
const OWN_REDIRECT = /^(?:\d*>>?\|?|&>>?)$/
const ownRedirects = (words: readonly string[]): string[] => {
  const out: string[] = []
  for (let i = 1; i < words.length; i++) {
    const w = words[i] as string
    const target = words[i + 1]
    if (target === undefined) continue
    if (OWN_REDIRECT.test(w) || (/^\d*>&$/.test(w) && !/^(?:\d+|-)$/.test(target))) {
      out.push(w, target)
      i++
    }
  }
  return out
}

// One command, with what it runs. A shell whose script can be read is read as the commands it runs
// (a -c always was; since #712 a heredoc, a here-string, or what echo, printf or cat pipes in too),
// each reading what feeds the shell (#730: a heredoc or here-string feeding a -c), unless the shell
// reads its script there, when what they read is the rest of that script. What a find -exec runs
// is read after it, as a command of its own. The script is read as that shell splits words (#1834),
// and `splits` is where each word's expansions outside quotes are, when the shell running this one
// splits their values. `literal` is which words the shell hands on as written (#1951). `compares` is
// which words are a `<` or a `>` comparing two strings inside a `[[ ]]` test (#3415), given only for
// a shell that reads `[[ ]]` as a test of its own.
const emit = (words: string[], fed: Fed, feed: Feed, out: Line, opts: ReadOptions, splits?: number[][], literal?: boolean[], unexpanded?: boolean[], derived?: (Derived | null)[], worked?: (string | null)[], compares?: boolean[], followed?: (string | null)[]) => {
  const stdin = ownStdin(words, fed) ?? feed.stdin
  const kind = kindOf(words[0])
  const { program, script, splits: emulated, also } = kind ? readProgram(words, stdin) : ({} as Reading)
  const head = pastBuiltin(words)
  const sources = words[head] === 'source' || words[head] === '.'
  const fedBy = sources ? (words[head + 1] ?? '') : ''
  const fedFiles = STDIN_NAMES.has(fedBy) && stdin && 'files' in stdin ? stdin.files.filter(file => !STDIN_NAMES.has(file)) : []
  const fedSources: AlsoRead[] = fedFiles.map(file => ({ words: words.map((w, i) => (i === head + 1 ? file : w)), by: fedBy }))
  const readAlso = () => {
    for (const a of [...(also ?? []), ...(sources ? catRead(words, head + 1) : []), ...fedSources]) {
      const moved = a.words.length - words.length
      const after = a.after
      const fedNow = moved === 0 ? fed : after === undefined ? [] : fed.map(f => (f.word > after ? { ...f, word: f.word + moved } : f))
      addReading(a.words, fedNow, { ...feed, behind: [...(feed.behind ?? []), a.by] }, out, opts)
    }
  }
  if (kind === 'shell' && program && 'text' in program) {
    const inner: Feed = program.stdin ? { stdin: { unreadable: 'fed the rest of the script the shell reads' } } : { pipedFrom: feed.pipedFrom, stdin }
    // zsh told to emulate sh or ksh splits words as they do (#3621, `zsh --emulate sh -c '...'`).
    const splitting = splitsWords(words[0]) || emulated ? { splits: true } : {}
    // A shell whose own command the reader stops in (#3491): each command of its script is unread.
    const stopped = feed.stops && !feed.unread ? { unread: feed.stops } : {}
    out.push(...readLine(program.text, opts, { ...inner, ...carried(feed), ...stopped, ...splitting, behind: behindIt(feed, words[0]), ...(feed.added ? { added: feed.added } : {}) }))
    // The shell's own output redirects send everything its script prints to a file, which the
    // script's commands never name (#760: `bash -c 'make' > build.log` wrote a build.log no reader
    // saw). They are given as a command of their own, the shell and those redirects, so every
    // reader of redirects sees the file.
    const own = ownRedirects(words)
    if (own.length) out.push({ words: [words[0] as string, ...own], ...carried(feed), redirectsAlone: true })
    readAlso()
    return
  }
  // The language is said only where there is a program or script in it to read.
  const language = program || script ? languageOf(kind) : undefined
  const verdict = language && program && 'text' in program ? codeVerdict(language, program.text) : undefined
  // Why what it runs cannot be read (#3021, unreadOf), where nothing before it already said so.
  // `source` or `.` handed its own standard input as the script (#3496, SOURCE_UNREAD): the text
  // there, where it can be read, is run by the shell itself.
  // `builtin source` runs source itself, so it is read past builtin, as unreadOf reads it.
  const sourced = sources && STDIN_NAMES.has(words[head + 1] ?? '')
  const sourcedText = sourced && stdin && 'text' in stdin ? stdin.text : undefined
  const unread = feed.unread ?? unreadOf(words, { unexpanded, bare: splits, arithmetic: feed.arithmetic }) ?? feed.stops ?? (sourced && sourcedText === undefined ? SOURCE_UNREAD : undefined)
  out.push({
    words,
    ...(feed.summed ? { arithmetic: true as const } : {}),
    ...(compares && compares.some(Boolean) ? { compares } : {}),
    ...(feed.pipedFrom ? { pipedFrom: feed.pipedFrom } : {}),
    ...(fed.length ? { heredocs: fed } : {}),
    ...carried({ ...feed, unread }),
    ...(language ? { language } : {}),
    ...(program ? { program } : {}),
    ...(script ? { script } : {}),
    ...(verdict ? { verdict } : {}),
    ...(splits && splits.some(s => s.length) ? { splits } : {}),
    ...(literal && literal.some(Boolean) ? { literal } : {}),
    ...(unexpanded && unexpanded.some(Boolean) ? { unexpanded } : {}),
    ...(derived && derived.some(d => d !== null) ? { derived } : {}),
    ...(worked && worked.some(w => w !== null) ? { worked } : {}),
    ...(followed && followed.some(f => f !== null) ? { followed } : {}),
  })
  // What source runs from its standard input, after the source command itself, each command fed
  // the rest of that text as a shell's script's commands are.
  if (sourcedText !== undefined) out.push(...readLine(sourcedText, opts, { stdin: { unreadable: 'fed the rest of the script source reads' }, ...carried(feed), ...(feed.added ? { added: feed.added } : {}) }))
  // Its {} stands for each thing find finds, which this reader writes as the folder find starts
  // from, so the command carries those folders as `found`: what it changes at one of them is that
  // folder and everything under it (#760: `find src -exec rm {} \;` was read as removing src alone),
  // and a path it names itself is that path alone.
  const roots = findRoots(words)
  for (const inner of execsOf(words)) {
    const b = begins(inner, inner.map(() => -1))
    if (b.words.length) emit(b.words, [], { ...marksOf(b, { proxied: feed.proxied, unread: feed.unread, env: feed.env, behind: behindIt(feed, words[0]), second: feed.second }), found: roots, ...(feed.added ? { added: feed.added } : {}) }, out, opts)
  }
  readAlso()
  const past = lookPast(words, fed, feed)
  if (past?.stopped) (feed.added ?? out).push({ words: past.words, ...carried({ ...past.feed, second: true, unread: past.feed.unread ?? PAST_UNREAD }) })
  else if (past) addReading(past.words, past.fed, past.feed, out, opts)
}

const PAST_UNREAD = 'run behind more words that only run the next command than this reader looks past, so what it runs cannot be read'
const PAST_MAX = 16
const PRECOMMANDS: ReadonlySet<string> = new Set(['-', 'noglob', 'nocorrect', 'coproc'])
const NAMED_BY_EQUALS = /^=[A-Za-z_][A-Za-z0-9_.+-]*$/

const runsBehind = (words: readonly string[]): { by: string; words: string[] } | undefined => {
  const o = pastBuiltin(words)
  const [first = '', second, third] = words.slice(o)
  if (PRECOMMANDS.has(first)) return { by: first, words: words.slice(o + (first === 'coproc' && third === '{' ? 2 : 1)) }
  if (first === 'repeat') return { by: first, words: words.slice(o + 2) }
  if (first === 'jobs' && second === '-x') return { by: first, words: words.slice(o + (third === '--' ? 3 : 2)) }
  if (o === 0 && NAMED_BY_EQUALS.test(first)) return { by: first, words: [first.slice(1), ...words.slice(1)] }
  return undefined
}

const lookPast = (words: string[], fed: Fed, feed: Feed): { words: string[]; fed: Fed; feed: Feed; stopped?: true } | undefined => {
  let at = { words, fed, feed }
  for (let layers = 0; ; layers++) {
    const behind = runsBehind(at.words)
    if (!behind) return layers && kindOf(at.words[0]) !== undefined ? at : undefined
    if (layers === PAST_MAX) return { ...at, stopped: true }
    const b = begins(behind.words, behind.words.map(() => -1))
    if (!b.words.length) return undefined
    const dropped = at.words.length - b.words.length
    const kept = dropped >= 0 && b.words.every((w, n) => n === 0 || w === at.words[dropped + n])
    at = {
      words: b.words,
      fed: kept ? at.fed.filter(f => f.word >= dropped).map(f => ({ ...f, word: f.word - dropped })) : [],
      feed: { ...at.feed, ...marksOf(b, { ...at.feed, behind: [...(at.feed.behind ?? []), behind.by] }) },
    }
  }
}

const addReading = (words: string[], fed: Fed, feed: Feed, out: Line, opts: ReadOptions) => {
  const deep = (feed.deep ?? 0) + 1
  const to = feed.added ?? out
  if (deep > PAST_MAX) to.push({ words, ...carried({ ...feed, second: true, unread: feed.unread ?? PAST_UNREAD }) })
  else emit(words, fed, { ...feed, deep, second: true }, to, opts)
}

/**
 * Each simple command a Bash call would run, with what a pipe feeds it, the body of each heredoc
 * that feeds it, and what it runs, if anything, as `readLine` reads them, flattened: the commands of
 * each command substitution the shell runs (#974) come before the command they sit in, each marked
 * `substitution`. A heredoc inside a word ("$(cat <<'EOF' ... )") feeds the command inside the
 * substitution, never the one the word is in, and one that never ends has no body: its lines are
 * read as commands. `opts` asks for more than the commands that run (ReadOptions).
 */
export const pipeline = (cmd: string, opts: ReadOptions = {}): Command[] => flatten(readLine(cmd, opts))
const flatten = (line: Line, inside = false): Command[] => line.flatMap(c => ('sub' in c ? flatten(c.sub, true) : [placed(c, inside)]))

/**
 * Whether the text of the program a command runs is exactly what the shell left it, so a reader may
 * read it as the interpreter does: on standard input from a quoted heredoc that is not replaced and
 * feeds no other descriptor, or holding no $ or backtick, and never inside a command substitution,
 * whose text the shell may have changed as it read the line (#974). The one answer (#1171): the
 * files a program names (#830, codeTargets) and its code (#1165, codeOnly) are given by it, and every
 * mod reads it as `asWritten` on the commands `pipeline` gives. Before, the files were refused on any
 * $ or backtick, a quoted heredoc's included, and ask before saving worked it out itself (#940).
 */
export const shellLeftAsWritten = (c: Command): boolean => {
  const p = c.program
  if (!p || !('text' in p) || c.substitution) return false
  return (p.stdin === true && (c.heredocs ?? []).some(h => h.quoted && !h.replaced && h.fd === undefined)) || !/[$`]/.test(p.text)
}
/**
 * A command as a reader of a whole line takes it: marked `substitution` when a command substitution
 * runs it, and `asWritten` when the shell left its program's text as written.
 */
export const placed = (c: Command, inSubstitution: boolean): Command => {
  const at: Command = inSubstitution ? { ...c, substitution: true as const } : c
  return shellLeftAsWritten(at) ? { ...at, asWritten: true as const } : at
}

// A loop over programs written out (#3272): `for sh in /bin/bash /bin/zsh; do $sh -c '...'; done`.
// On 2026-11-19 that command, which ran eleven one line scripts in two shells, was held overnight
// as one that may run the merge helper: its program was a variable, so no reader could say what
// ran. Where the loop's words are written out, the variable names each of them in turn and nothing
// else, so a command whose program is the variable alone is read once for each word, as if typed
// with that name. The answer is, for each command of the line it holds for, the words of each
// reading: the command as typed with the loop's word in place of the variable, a shell's own words
// included.
//
// It holds only where nothing the reader cannot see could have given the variable another value
// between the loop setting it and the command running, so every answer below is no wherever it may:
// - the loop is `for NAME in WORD...` then `do`, each word plain characters as typed (no quote, no
//   expansion, no pattern, brace or tilde), none a word the shell or this reader treats as more than
//   a program (a reserved word, a runner, a builtin that runs text);
// - the command is in the loop's body, before the first `done` after it, and its program is `$NAME`
//   or `${NAME}` alone;
// - no other word of the line, quotes removed, hands a builtin the name (namesIt: an assignment,
//   `read NAME`, `printf -vNAME`, a second loop over it), the loop's own words included, since a
//   value that is the name reaches a builtin wherever the variable is written (`read $NAME`); and
//   no text of several words holds the name as a word of its own, since a builtin may keep such
//   text and run it as commands (handsName);
// - every value the shell fills in anywhere in the line is such a loop's variable inside its body,
//   standing apart from the characters around it, so no name is put together when the line runs
//   (`read $a$b`, `read ${p}h`, zsh's `$NAME:t` and `$NAME[8,9]`); and the line holds no heredoc
//   the shell fills in (below);
// - every word with such a value in it is typed as it reads here, bare or inside one pair of double
//   quotes, since quotes removed `$s"h"` reads as `$sh` while the shell runs what `$s` holds with
//   an h after it;
// - no word holds a pattern character or a brace the shell may act on (`read {sh,x}`, `read s?`,
//   `arr[sh=5]=x`), each of which makes a name or sets one with no value filled in: every such
//   character is quoted or after a backslash (PATTERN, quotedWhole);
// - the line runs no text as commands of this shell (eval, source, `.`, trap, alias, zsh's
//   emulate, each wherever its word stands in a command, unnamedBy) and works out
//   no arithmetic (let, `(( ))`, a whole number comparison, a variable declared with its kind, the
//   name with an assignment or a step written after or before it in any word, quoted or not, such
//   as `read 'arr[NAME=5]'`), each of which may set a variable no word names.
// What it cannot see: a function or alias the shell already had under a name the line uses, which
// no reading of a command's words can (L645); and a sum a builtin works out from another variable's
// value (`read 'arr[y]'`, zsh's `printf %d y`, where y holds text read from a file), which can give
// the variable a number and nothing else.
//
// A shell in such a loop's body (#4329): `for t in tests/a.sh tests/b.sh; do bash $t; done`. The
// script a shell runs, or the text it is handed, is what it runs as surely as its own name is, so a
// command whose program is a shell, typed or named by the loop as above, is read once for each word
// with every word of its own that holds a loop's variable filled in (`bash $t`, `bash dir/$s x`,
// `sh -c "$c"`). Every other program keeps its words as written. The readings are those bash and
// zsh both make. All of the above is asked of the line, with this beside it:
// - for a shell's words, a word of the list may also be typed inside one pair of quotes, holding
//   only letters, digits, spaces and `_ . / : = , @ % + -`, so nothing in it is filled in, matched
//   or run where the loop sets it (`for c in "make test" 'npm test'`). A loop with any word in
//   quotes still names no program, and its variable is read only inside double quotes, where bash
//   and zsh both hand the value on whole: written bare, bash cuts a value holding a space into
//   words and zsh does not, so one use written bare anywhere leaves the whole line as written;
// - a word that may be text a builtin keeps and runs later (mayRunLater: zsh's `zstyle -e :x y
//   '. ./env.sh'`) leaves every word of a shell as written, since such text may set the variable
//   with no word naming it;
// - a heredoc whose marker is quoted, read to its end without doubt, holds nothing the shell fills
//   in, so the line may hold one; one whose marker is bare still leaves the line as written;
// - a loop of the line whose variable is a name a shell may keep for itself (ownForm), as PATH
//   and zsh's path are, which decide where every program is found, leaves every word of a shell
//   as written;
// - a command made of more readings than MAX_READINGS keeps its words as written.
const LOOP_NAME = /^[A-Za-z_][A-Za-z0-9_]*$/
const LOOP_VALUE = /^[A-Za-z0-9_./][A-Za-z0-9_./-]*$/
const QUOTED_VALUE = /^[A-Za-z0-9_./][A-Za-z0-9_./ :=,@%+-]*$/
const RESERVED = new Set([...LEADS, ...OPENS, ...CLOSES, 'in', 'case', 'function', 'time', 'coproc'])
const RUNS_TEXT = new Set(['eval', 'source', '.', 'trap', 'alias', 'builtin'])
// zsh's emulate runs the text after its -c as commands of this shell, as eval does.
const RUNS_TEXT_TOO = new Set(['emulate'])
const runsText = (word: string): boolean => RUNS_TEXT.has(word) || RUNS_TEXT_TOO.has(word)
const TESTS = new Set(['test', '[', '[['])
const SUMS = new Set(['let', 'declare', 'typeset', 'integer', 'float', 'local', ...TESTS])
const SUM_TEST = /^-(?:eq|ne|lt|le|gt|ge)$/
const baseOf = (word: string | undefined): string => (word ?? '').split('/').pop() ?? ''
const plainValue = (v: string): boolean => LOOP_VALUE.test(v) && !RESERVED.has(v) && !runsText(baseOf(v)) && !SUMS.has(baseOf(v)) && !RUNNERS.has(baseOf(v))
// Each `$NAME` and `${NAME}` in a word, quotes removed, for the names given.
const usesOf = (names: readonly string[]): RegExp => new RegExp(`\\$(?:\\{(?:${names.join('|')})\\}|(?:${names.join('|')})(?![A-Za-z0-9_]))`, 'g')
// A word that hands a builtin the name, quotes removed: the name itself or a word starting with it
// (`read NAME`, `NAME=x`, `NAME+=x`, `NAME[0]=x`, zsh's `NAME?prompt`), a builtin's option with it
// attached (`printf -vNAME`, `read -aNAME`: one dash, letters, then the name), a value that is it
// (`declare -n ref=NAME`), or `{NAME}`, which gives it a descriptor's number. A name inside a longer
// one, after a dot or a slash, or ending a long option (`tests/run.sh` and `--squash` beside a
// variable named sh) is no variable's name to any builtin. Anywhere in a word, the name with an
// assignment or a step after it, or a step before it, is a sum that sets it wherever a builtin
// works one out (`arr[NAME=5]`, `x+(NAME += 1)`, `NAME++`, `--NAME`).
const namesIt = (name: string): RegExp =>
  new RegExp(
    `^${name}(?![A-Za-z0-9_])|^-[A-Za-z]+${name}$|=${name}(?![A-Za-z0-9_])|\\{${name}\\}` +
      `|(?<![A-Za-z0-9_$])${name}\\s*(?:(?:\\*\\*|<<|>>|[-+*/%&|^])?=|\\+\\+|--)|(?:\\+\\+|--)\\s*${name}(?![A-Za-z0-9_])`,
  )
const APART_BEFORE = /(?:^|[\s/.,=(:-])$/
const APART_AFTER = /^(?:$|[\s/.,)-])/
// A character the shell may match against files or open out into words (GLOB_CHAR without the
// tilde, which only ever gives a path), and the words that are the shell's own grammar.
const PATTERN = /[*?[\]{}()^#]/
const GRAMMAR = new Set(['[', '[[', ']', ']]', '{', '}', '(', ')', '((', '))'])
const NAMES_IFS = /(?<![A-Za-z0-9_])IFS(?![A-Za-z0-9_])/
// Whether a command runs text as commands of this shell or works out a sum (the bullet above), each
// of which may set a variable no word of the line names, by the word the command begins with.
// All the plain assignment's reading (fixedWords) asks of a command.
const setsUnnamed = (r: Split, b: Begun): boolean => {
  const head = baseOf(b.words[pastBuiltin(b.words)])
  return runsText(head) || (SUMS.has(head) && (!TESTS.has(head) || r.words.some(w => SUM_TEST.test(w))))
}
// Whether any of these words runs text or works out a sum, each asked wherever it stands and as
// typed: a shell lets a command begin after many of its own words and marks (zsh's `if { true }
// eval x`, `repeat 2 eval x`, `noglob eval x`), and no list of those places is kept here that
// could be missing one. A word with a slash in it is a path, which reaches no builtin (`ls
// /usr/local`). `builtin` runs only the builtin after it, which is asked for itself. A `.` that
// ends its words names a folder (`ls .`), since the builtin takes a file after it and fails with
// none.
const unnamedBy = (words: readonly string[]): boolean => {
  const compares = words.some(w => SUM_TEST.test(w))
  return words.some((w, n) => (w === '.' ? n < words.length - 1 : (runsText(w) && w !== 'builtin') || (SUMS.has(w) && (!TESTS.has(w) || compares))))
}
// What the loop's reading asks of a command: every word of it, as typed and as begun.
const anySetsUnnamed = (r: Split, b: Begun): boolean => unnamedBy(r.words) || unnamedBy(b.words)
// Text that may be more than one word once something runs it.
const SEVERAL_WORDS = /[\s;&|()`]/
const wholeName = (name: string): RegExp => new RegExp(`(?<![A-Za-z0-9_$])${name}(?![A-Za-z0-9_])`)
// A loop's name standing as a word of its own in text: as wholeName, but not after a dot, a slash
// or a dash, where a path or an option ends in it (`lib/run.sh`, `--squash` beside a loop over sh).
const apartName = (name: string): RegExp => new RegExp(`(?<![A-Za-z0-9_$./-])${name}(?![A-Za-z0-9_])`)
// Text that names a loop's variable to whatever is handed it: a word that does (namesIt), or text
// of several words, which a builtin may keep and run as commands (zsh's `zstyle -e :x y 'read
// NAME < f'`, bash's `mapfile -C 'printf -v NAME'`), holding the name apart or a piece that names
// it as a word would (`printf -vNAME`).
const handsName = (name: string, handed: string): boolean =>
  namesIt(name).test(handed) || (SEVERAL_WORDS.test(handed) && (apartName(name).test(handed) || piecesOf(handed).some(piece => namesIt(name).test(piece))))
// The pieces text of several words falls into once something runs it as commands: the quotes and
// backslashes a shell takes out are left off, and it is cut wherever a shell ends a word (zsh
// runs `{. ./env.sh}` and `source<&0 ./env.sh` as typed).
const TEXT_QUOTING = /['"\\]/g
const TEXT_BREAK = /[\s;&|()`{}<>]+/
const piecesOf = (word: string): string[] => word.replace(TEXT_QUOTING, '').split(TEXT_BREAK).filter(Boolean)
// Whether a word may be text a builtin keeps and runs later as commands of this shell, setting a
// variable it does not name (zsh's `zstyle -e :x y '. ./env.sh'`): text of several pieces with a
// piece that runs text or works out a sum, or text holding a `$` or a backtick the shell fills in
// only when the text is run, so no reading of it now says what it runs. Either is harmless as a
// word of a program read by its kind (a shell, an interpreter), which is no builtin of this shell.
const mayRunLater = (word: string, unfilled: boolean, program: string | undefined): boolean => {
  if (kindOf(program) !== undefined) return false
  const pieces = piecesOf(word)
  return unfilled || (pieces.length > 1 && unnamedBy(pieces))
}
// A loop over words written out: its variable, its words, and whether any of them is typed in quotes.
type Loop = { name: string; values: string[]; quoted: boolean }
// The name a `$NAME` or `${NAME}` reads.
const nameRead = (use: string): string => use.replace(/[${}]/g, '')
const loopPrograms = (text: string, read: readonly Split[], begun: readonly Begun[], literal: ReadonlySet<number>, unexpanded: ReadonlySet<number>, closed: boolean): Map<number, string[][]> => {
  const none = new Map<number, string[][]>()
  if (closed) return none
  // Each loop over words written out, by the command that opens it.
  const loops = new Map<number, Loop>()
  begun.forEach((b, k) => {
    const [lead, name, into, ...values] = b.words
    if (lead !== 'for' || name === undefined || into !== 'in' || !values.length || !LOOP_NAME.test(name) || read[k + 1]?.words[0] !== 'do') return
    const at = (n: number): number => b.starts[n + 3] ?? -1
    const bare = (v: string, n: number): boolean => at(n) >= 0 && text.startsWith(v, at(n)) && plainValue(v)
    const inQuotes = (v: string, n: number): boolean => at(n) >= 0 && QUOTED_VALUE.test(v) && (text.startsWith(`"${v}"`, at(n)) || text.startsWith(`'${v}'`, at(n)))
    if (values.every(bare)) loops.set(k, { name, values, quoted: false })
    else if (values.every((v, n) => bare(v, n) || inQuotes(v, n))) loops.set(k, { name, values, quoted: true })
  })
  if (!loops.size) return none
  const names = [...new Set([...loops.values()].map(l => l.name))]
  // The names written anywhere but as a loop's own variable or its value where the shell fills it in.
  const written = new Set<string>()
  // Each command a loop's variable may name the program of, or fill a word of: that loop where it
  // names no word in quotes, the names each later word holds, and each of those names' words.
  const found = new Map<number, { program?: Loop; filled: Map<number, string[]>; values: Map<string, string[]> }>()
  const scope = new Map<string, Loop>()
  // Whether a loop of the line sets a name a shell may keep for itself (ownForm), as PATH, which
  // decides where every program is found: no word of a shell is then filled in.
  let kept = false
  // Whether any word of the line may be text a builtin keeps and runs later (mayRunLater), which
  // may set a loop's variable with no word naming it: no word of a shell is then filled in.
  let later = false
  for (let k = 0; k < read.length; k++) {
    const r = read[k] as Split
    const b = begun[k] as Begun
    if (anySetsUnnamed(r, b)) return none
    if ((b.words[0] === 'for' || b.words[0] === 'select') && ownForm(b.words[1] ?? '')) kept = true
    if (b.words[0] === 'done') scope.clear()
    const inScope = [...scope.keys()]
    const uses = inScope.length ? usesOf(inScope) : undefined
    for (let n = 0; n < r.words.length; n++) {
      const word = r.words[n] as string
      const at = r.starts[n] ?? -1
      const filled = /[$`]/.test(word) && !unexpanded.has(at)
      // IFS decides where bash cuts the variable's value into words, so the program may be a part of it.
      if (NAMES_IFS.test(word)) return none
      // The word as typed: one pair of quotes around all of it, or (double quotes only) none at all.
      const inDouble = text.startsWith(`"${word}"`, at)
      const quotedWhole = inDouble || text.startsWith(`'${word}'`, at)
      // A pattern character or a brace the shell may act on makes a name no word here spells.
      if (PATTERN.test(word) && !GRAMMAR.has(word) && !literal.has(at) && !quotedWhole) return none
      if (mayRunLater(word, /[$`]/.test(word) && !filled, b.words[0])) later = true
      if (filled) {
        // Typed as it reads here, so the value named is the one the shell fills in.
        if (!inDouble && !text.startsWith(word, at)) return none
        // Every value the shell fills in is a loop's variable in its body, apart from what is beside it.
        if (!uses || /[$`]/.test(word.replace(uses, ''))) return none
        for (const m of word.matchAll(uses)) {
          const from = m.index ?? 0
          if (!APART_BEFORE.test(word.slice(0, from)) || !APART_AFTER.test(word.slice(from + m[0].length))) return none
          // A value typed in quotes may hold a space, where bash cuts a bare word and zsh does not.
          if (!inDouble && scope.get(nameRead(m[0]))?.quoted) return none
        }
      }
      // A loop's own variable, where its loop names it, is the one place a name may be written.
      if (loops.has(k) && at === b.starts[1]) continue
      const rest = filled && uses ? word.replace(uses, ' ') : word
      for (const name of names) if (handsName(name, rest)) written.add(name)
    }
    const loop = loops.get(k)
    if (loop) scope.set(loop.name, loop)
    else if (b.words[0] === 'for' || b.words[0] === 'select') scope.delete(b.words[1] ?? '')
    const stands = (n: number): boolean => (b.starts[n] ?? -1) >= 0 && !unexpanded.has(b.starts[n] as number)
    const named = /^\$(?:\{([A-Za-z_][A-Za-z0-9_]*)\}|([A-Za-z_][A-Za-z0-9_]*))$/.exec(b.words[0] ?? '')
    const naming = named && stands(0) ? scope.get((named[1] ?? named[2]) as string) : undefined
    const program = naming && !naming.quoted ? naming : undefined
    // The words after the program that hold a loop's variable: the scan above let each through
    // only as typed text and such variables, each apart from what is beside it.
    const filled = new Map<number, string[]>()
    if (uses)
      b.words.forEach((w, n) => {
        const held = n > 0 && stands(n) ? [...w.matchAll(uses)].map(m => nameRead(m[0])) : []
        if (held.length) filled.set(n, held)
      })
    if (program || filled.size) found.set(k, { ...(program ? { program } : {}), filled, values: new Map([...scope].map(([name, l]) => [name, l.values])) })
  }
  const out = new Map<number, string[][]>()
  for (const [k, f] of found) {
    const words = (begun[k] as Begun).words
    const program = f.program && !written.has(f.program.name) ? f.program : undefined
    const held = [...new Set([...f.filled.values()].flat())]
    const fill = !kept && !later && held.length > 0 && !held.some(name => written.has(name))
    const asWritten = (head: string): string[] => [head, ...words.slice(1)]
    const heads = program ? program.values : [words[0] as string]
    // How many readings filling the words in makes, counted before any is made: past the most a
    // word is given, the words stay as written, under each program the loop names.
    const free = held.filter(name => name !== program?.name)
    const each = free.reduce((count, name) => count * (f.values.get(name)?.length ?? 0), 1)
    const tooMany = fill && heads.filter(head => kindOf(head) === 'shell').length * each > MAX_READINGS
    // The command once for each word the program may be, and, where that is a shell, for each
    // set of words its own variables may hold together.
    const readings = heads.flatMap(head => {
      if (!fill || tooMany || kindOf(head) !== 'shell') return program ? [asWritten(head)] : []
      let sets: Map<string, string>[] = [new Map(program ? [[program.name, head]] : [])]
      for (const name of free) sets = sets.flatMap(s => (f.values.get(name) ?? []).map(v => new Map(s).set(name, v)))
      const uses = usesOf(held)
      return sets.map(s => words.map((w, n) => (n === 0 ? head : f.filled.has(n) ? w.replace(uses, use => s.get(nameRead(use)) ?? use) : w)))
    })
    if (readings.length) out.set(k, readings)
  }
  return out
}

// A variable the call itself sets, read as its value (#3398; Dan, 2026-11-22: "Follow the variable
// first"). Counted on both Macs that day, a watched git command whose folder the collision guard
// could not tell was nearly always one form, `W=<folder>; git -C "$W" checkout ...` (12 of 13 past
// commands on one, 11 of 12 on the other), and each was stopped while another session was open. The
// answer is, for each word of the line that is such a variable alone, by its place in the text, the
// value the line gives it. Given only to a reader that asks (ReadOptions.follow), and only for the
// call's own text: never for a substitution, a shell's script or a trap's text.
//
// It may only ever put the true value where a reader had none, so every answer is no wherever the
// line's own text does not make the value certain. It shares tests with the loop's reading above
// (namesIt, usesOf, PATTERN, plain values), but where that reading asks every word of the line
// whether it runs text, this asks only each command's first word (setsUnnamed). It holds only where:
// - the line holds no heredoc and no `(( ))`;
// - the variable is set in the run of plain settings the line opens with: statements that are only
//   `NAME=value`, each value plain characters as typed (LOOP_VALUE), bare or in one pair of quotes,
//   each statement ended by a `;` or a new line and by nothing else. So it is set before anything
//   runs, in this shell, whatever the commands after it do: never in a subshell, a function, a
//   loop, a branch or a group, never after an `&&` or `||` that may skip it, never before a `|` or a
//   `&` that runs it in a shell of its own, and never as a setting in front of a command, which
//   reaches the program and not the word;
// - it is set once there, and its name is one no shell keeps for itself (ownForm);
// - no other word of the line names it: by namesIt, each use of it taken out first, and, in a word
//   holding more than one word of text (a script handed to `sh -c`, a message), standing anywhere
//   as a whole name;
// - no command runs text as commands of this shell or works out a sum (setsUnnamed), none is
//   named by a value, none is one the reader marks unread, no function is defined, and nothing
//   names IFS;
// - no word anywhere holds an expansion that can set a variable as the shell fills it in: a sum
//   (`$((...))`, `$[...]`), a `${...}` with anything after the name, zsh's `$NAME[...]`, or a `$`
//   read no other way here;
// - every word the shell fills in or matches against files, with a value this reading does not
//   know, stands in a git command or is the value of a setting standing alone. A program can set
//   nothing in the shell that runs it, and a setting sets the name typed in it, whatever its value.
//   Any other command may be a builtin handed a name only the running shell knows (`read $x`,
//   `export $(cat env)`, `read s?`), so its words are typed out, or made of typed text and values
//   this reading knows: a variable fixed as above, or a loop's over words written out, inside its
//   body, each standing apart from the characters around it and typed as it reads here.
// The use is the variable alone, `$W` or `${W}`, bare or in one pair of double quotes, wherever it
// stands after that: a subshell, a pipe and a loop's body all start with the value the line set.
// What it cannot see is what the loop's reading cannot: a function or alias the shell already had
// under a name the line uses (L645), a builtin outside those lists that runs text it builds a name
// in, and a sum a builtin works out from another variable's value.
//
// A name a shell keeps for itself changes without any word naming it: cd writes PWD, RANDOM and
// SECONDS are worked out when read, zsh's status cannot be set. Measured 2026-11-22 on this Mac:
// each of the 166 names a fresh zsh 5.9 and bash 3.2.57 define is all capitals or all small letters
// (digits and underscores among them) and two characters or more, or is `_` or no name at all. So a
// name of that form is never followed, whether a shell keeps it today or not, and no list of such
// names is kept here that could be missing one. A one letter name, or one mixing capitals and
// small letters, is followed.
const ownForm = (name: string): boolean => (name.length > 1 ? name === name.toUpperCase() || name === name.toLowerCase() : name === '_')
const PLAIN_SETTING = /^([A-Za-z_][A-Za-z0-9_]*)=(.+)$/
const STATEMENT_END = /^[ \t]*[;\n][ \t\n]*$/
// Each `$` the shell fills in outside a substitution: a variable read whole, one of the shell's own
// values, or (nothing captured) a form this reading does not read.
const FILLED = /\$(?:\{([A-Za-z_][A-Za-z0-9_]*)\}|([A-Za-z_][A-Za-z0-9_]*)|([?$!#@*0-9-]))?|`/g
// The most readings a word made of loop values is given before it is taken for one not known.
const MAX_READINGS = 64
const fixedWords = (
  text: string,
  read: readonly Split[],
  begun: readonly Begun[],
  literal: ReadonlySet<number>,
  unexpanded: ReadonlySet<number>,
  subbed: ReadonlyMap<number, readonly InWord[]>,
  closed: boolean,
): Map<number, string> => {
  const none = new Map<number, string>()
  if (closed) return none
  // The plain settings the line opens with: each name, its value and where its word stands.
  const lead = new Map<string, { value: string; at: number }>()
  const twice = new Set<string>()
  let last: string[] = []
  let end = 0
  let k = 0
  for (; k < read.length; k++) {
    const r = read[k] as Split
    if (!r.words.length || (begun[k] as Begun).words.length) break
    const sets: { name: string; value: string; at: number }[] = []
    let cursor = -1
    for (let n = 0; n < r.words.length; n++) {
      const word = r.words[n] as string
      const at = r.starts[n] ?? -1
      const m = PLAIN_SETTING.exec(word)
      const [, name, value] = m ?? []
      // Typed as it reads here, or with the value alone inside one pair of quotes.
      const typed = name !== undefined && value !== undefined && at >= 0 && LOOP_VALUE.test(value) ? [word, `${name}="${value}"`, `${name}='${value}'`].find(t => text.startsWith(t, at)) : undefined
      if (name === undefined || value === undefined || typed === undefined || (n > 0 && !/^[ \t]+$/.test(text.slice(cursor, at)))) break
      sets.push({ name, value, at })
      cursor = at + typed.length
    }
    if (sets.length !== r.words.length) break
    const before = text.slice(k === 0 ? 0 : end, r.starts[0])
    if (!(k === 0 ? /^\s*$/ : STATEMENT_END).test(before)) break
    for (const s of sets) {
      if (lead.has(s.name) || twice.has(s.name)) twice.add(s.name)
      else lead.set(s.name, { value: s.value, at: s.at })
    }
    last = sets.map(s => s.name)
    end = cursor
  }
  // The last of them must end as a statement too: before a `|` or a `&` it ran in a shell of its
  // own, and after it nothing more of the line is read as the run.
  if (k > 0 && k < read.length && !STATEMENT_END.test(text.slice(end, (read[k] as Split).starts[0]))) for (const name of last) lead.delete(name)
  for (const name of [...lead.keys()]) if (twice.has(name) || ownForm(name)) lead.delete(name)
  if (!lead.size) return none

  // Each loop over words written out, by the command that opens it, as the loop's reading takes one.
  const loops = new Map<number, { name: string; values: string[] }>()
  begun.forEach((b, j) => {
    const [head, name, into, ...values] = b.words
    if (head !== 'for' || name === undefined || into !== 'in' || !values.length || !LOOP_NAME.test(name)) return
    const typed = values.every((v, n) => (b.starts[n + 3] ?? -1) >= 0 && text.startsWith(v, b.starts[n + 3]))
    if (typed && values.every(plainValue) && read[j + 1]?.words[0] === 'do') loops.set(j, { name, values })
  })
  const loopNames = new Set([...loops.values()].map(l => l.name))

  // One reading of the whole line with the names still taken as known: undefined where the line
  // rules every answer out, else the names it found written some other way. Read again without
  // those, until none is left to drop, since a word made of a name just dropped is no longer known.
  const pass = (sure: ReadonlySet<string>, looped: ReadonlySet<string>): { set: Set<string>; loop: Set<string> } | undefined => {
    const written = { set: new Set<string>(), loop: new Set<string>() }
    const names = [...new Set([...sure, ...looped])]
    const uses = names.length ? usesOf(names) : undefined
    const scope = new Map<string, string[]>()
    for (let j = 0; j < read.length; j++) {
      const r = read[j] as Split
      const b = begun[j] as Begun
      if (setsUnnamed(r, b) || b.unread !== undefined) return undefined
      if (r.words.some(w => w === 'function' || w.endsWith('()'))) return undefined
      // A command named by a value may be any builtin.
      if (b.words[0] !== undefined && /[$`]/.test(b.words[0]) && !unexpanded.has(b.starts[0] ?? -1)) return undefined
      if (b.words[0] === 'done') scope.clear()
      const isGit = baseOf(b.words[0]) === 'git'
      const alone = b.words.length === 0
      for (let n = 0; n < r.words.length; n++) {
        const word = r.words[n] as string
        const at = r.starts[n] ?? -1
        if (NAMES_IFS.test(word)) return undefined
        const filled = /[$`]/.test(word) && !unexpanded.has(at)
        const inDouble = text.startsWith(`"${word}"`, at)
        const asTyped = text.startsWith(word, at)
        // Whether every part of the word is typed out or a value this reading knows, and the word
        // as each such value makes it.
        let known = true
        let readings = [word]
        if (filled) {
          let rest = word
          for (const s of subbed.get(at) ?? []) {
            const sub = word.slice(s.pos, s.pos + s.len)
            // A sum sets what it names as the shell works it out, in this shell, wherever it stands.
            if (sub.startsWith('$((') || sub.startsWith('$[')) return undefined
            rest = rest.slice(0, s.pos) + ' '.repeat(s.len) + rest.slice(s.pos + s.len)
            known = false
          }
          if (!inDouble && !asTyped) known = false
          const found: { name: string; from: number; len: number }[] = []
          for (const m of rest.matchAll(FILLED)) {
            const from = m.index ?? 0
            const name = m[1] ?? m[2]
            if (name === undefined) {
              // One of the shell's own values is read and sets nothing; anything else is not read here.
              if (m[3] === undefined) return undefined
              known = false
              continue
            }
            // zsh reads what follows a bare name in brackets as a sum.
            if (m[2] !== undefined && rest[from + m[0].length] === '[') return undefined
            found.push({ name, from, len: m[0].length })
          }
          for (const u of found) {
            const values = sure.has(u.name) ? [(lead.get(u.name) as { value: string }).value] : looped.has(u.name) ? scope.get(u.name) : undefined
            if (!values || !APART_BEFORE.test(rest.slice(0, u.from)) || !APART_AFTER.test(rest.slice(u.from + u.len))) known = false
          }
          if (known) {
            // Each value in the place of its variable, from the last use back so no place moves.
            for (const u of [...found].reverse()) {
              const values = sure.has(u.name) ? [(lead.get(u.name) as { value: string }).value] : (scope.get(u.name) as string[])
              readings = readings.flatMap(w => values.map(v => w.slice(0, u.from) + v + w.slice(u.from + u.len)))
              if (readings.length > MAX_READINGS) break
            }
            if (readings.length > MAX_READINGS) known = false
          }
        } else if (PATTERN.test(word) && !GRAMMAR.has(word) && !literal.has(at) && !(inDouble || text.startsWith(`'${word}'`, at))) known = false
        // A word the shell fills in or matches, not known here: only where it can name no variable
        // to a builtin, in a git command's own words or as the value of a setting typed bare.
        if (!known && !(isGit && b.starts.includes(at)) && !(alone && asTyped && ASSIGNMENT.test(word))) return undefined
        // The names this word hands on, each use of a name taken out first.
        const typedOut = filled && uses ? word.replace(uses, ' ') : word
        for (const handed of known && filled ? [typedOut, ...readings] : [typedOut]) {
          for (const name of names) {
            if (!namesIt(name).test(handed) && !(SEVERAL_WORDS.test(handed) && wholeName(name).test(handed))) continue
            // Its own setting, and the place its own loop names it, are where a name may be written.
            if (sure.has(name) && at !== lead.get(name)?.at) written.set.add(name)
            if (looped.has(name) && !(loops.get(j)?.name === name && at === b.starts[1])) written.loop.add(name)
          }
        }
      }
      const loop = loops.get(j)
      if (loop) scope.set(loop.name, loop.values)
      else if (b.words[0] === 'for' || b.words[0] === 'select') scope.delete(b.words[1] ?? '')
    }
    return written
  }
  let sure = new Set(lead.keys())
  let looped = loopNames
  for (;;) {
    const written = pass(sure, looped)
    if (written === undefined) return none
    const keep = new Set([...sure].filter(name => !written.set.has(name)))
    const keepLoops = new Set([...looped].filter(name => !written.loop.has(name)))
    if (keep.size === sure.size && keepLoops.size === looped.size) break
    sure = keep
    looped = keepLoops
    if (!sure.size) return none
  }

  const out = new Map<number, string>()
  read.forEach(r => {
    r.words.forEach((word, n) => {
      const at = r.starts[n] ?? -1
      const name = /^\$(?:\{([A-Za-z_][A-Za-z0-9_]*)\}|([A-Za-z_][A-Za-z0-9_]*))$/.exec(word)
      const fixed = name ? (name[1] ?? name[2]) : undefined
      if (fixed === undefined || !sure.has(fixed) || at < 0 || unexpanded.has(at)) return
      if (text.startsWith(word, at) || text.startsWith(`"${word}"`, at)) out.set(at, (lead.get(fixed) as { value: string }).value)
    })
  })
  return out
}

/**
 * A command line read as its commands, each command substitution the shell runs in it given in its
 * place as the commands it runs (Line), read as a command line of its own, so one nested inside it
 * is read too (#974). The shell runs a substitution before the command it sits in: one in the
 * command's words (never inside single quotes, $'...' or a comment), and one in the body of a
 * heredoc feeding it whose delimiter is unquoted, a body that never ends included (#965). A
 * substitution reads what the line's own commands are fed from outside it. `outer` is what feeds
 * the commands of a shell's script, read as the commands it runs.
 */
export const readLine = (cmd: string, opts: ReadOptions = {}, outer: Feed = {}): Line => {
  const out: Line = []
  const added: Line = outer.added ?? []
  // What is asked of the text this line holds within it (a substitution, a shell's script, a trap's
  // text): everything asked of the line but `follow`, which is for the call's own text alone.
  const nested: ReadOptions = opts.follow ? { ...opts, follow: false } : opts
  const { text, heredocs, unended, removed, unsure, late } = dropHeredocs(cmd, !outer.within)
  const heredocAt = new Map(heredocs.map(h => [h.at, h]))
  // Each word's expansions outside quotes, by its place in the text (#1834).
  const bare = new Map<number, number[]>()
  // Each word the shell hands on as written, by its place in the text (#1951).
  const literal = new Set<number>()
  // Each word whose every $ and backtick the shell hands on as written, by its place (#1953).
  const unexpanded = new Set<number>()
  // Each word's command substitutions, by its place in the text (#2141).
  const subbed = new Map<number, InWord[]>()
  // Each word whose only expansions are sums this reader works out, by its place in the text: the
  // word with each sum in its place. That is the word every shell hands on where its sums are all
  // `$((...))` (#3088), and the one bash and zsh hand on where it holds a `$[...]` (#3070), which
  // dash and ksh hand on as typed.
  const worked = new Map<number, string>()
  // Each `<` and `>` that compares two strings inside a `[[ ]]` test (#3415), by its place in the text.
  const compares = new Set<number>()
  // Each `${` in double quotes holding a quote bash and zsh do not read alike (braceDiffers), by its place.
  const braces: number[] = []
  // Each place the word reader read on past a shape it is not sure of (#3496), with why.
  const doubts: Doubt[] = []
  const read = split(text, bare, literal, unexpanded, subbed, worked, compares, braces, doubts)
  const begun = read.map(r => begins(r.words, r.starts, (w, at) => /[$`]/.test(w) && !unexpanded.has(at)))
  // A substitution runs in the shell running the line, so it splits words as that shell does, and
  // is run with that shell's settings, behind what that shell is (#3093).
  const subFeed: Feed = { within: true, ...(outer.pipedFrom ? { pipedFrom: outer.pipedFrom } : {}), ...(outer.stdin ? { stdin: outer.stdin } : {}), ...(outer.splits ? { splits: true } : {}), ...(outer.env ? { env: outer.env } : {}), ...(outer.behind ? { behind: outer.behind } : {}), ...(outer.second ? { second: true } : {}) }
  // Each substitution, by the command it sits in: the last one starting at or before it.
  const ran = new Map<number, Line[]>()
  const place = (at: number, sub: Line) => {
    let k = 0
    read.forEach((r, j) => {
      if ((r.starts[0] ?? 0) <= at) k = j
    })
    ran.set(k, [...(ran.get(k) ?? []), sub])
  }
  // `doubt` is where the first quote bash and zsh do not read alike stands (shellsDiffer, and the
  // word reader's `braces`), or before all of the text where the line is itself read past one. From
  // there on the reader has one shell's reading of a text the other reads another way, so
  // everything read after it is unread (SHELLS_UNREAD), the commands of a substitution or a
  // heredoc's body that starts after it included. A substitution whose own text is read past one
  // (DOUBTED) may end elsewhere than read here, so the quote stands for the line too, at the
  // substitution, and the substitutions are read once more from there.
  const feedPast = (from: number | undefined, at: number, kept: Line): Feed => ({ ...subFeed, ...(from !== undefined && at > from ? { unread: SHELLS_UNREAD } : {}), added: kept })
  // Each substitution in the line's own text is read from its text with the heredoc lines dropped
  // from within it put back (#2141), so a heredoc it holds feeds the command there, and is read once:
  // by where it stands, for the words it sits in.
  const readSubs = (from: number | undefined) => {
    const kept: Line = []
    const subs = ranged(text, false).map(s => {
      const whole = restored(text, removed, s.from, s.to)
      return { ...s, line: readLine(s.tick ? unticked(whole) : whole, nested, feedPast(from, s.from, kept)) }
    })
    return { subs, kept }
  }
  // Quoted text is passed over (quotedText) in a text read from its first character as a line of
  // its own, up to the first heredoc closed in it. A substitution's text, and a heredoc's lines, are
  // searched as written, as the line holding them searches them: that line's scan stops at a
  // substitution holding a parenthesis or a <<, so it marks the command holding one either way.
  const written = shellsDiffer(text, outer.within ? -1 : Math.min(...heredocs.map(h => h.at)))
  const own = outer.unread === SHELLS_UNREAD ? -1 : written === undefined ? braces[0] : Math.min(written, braces[0] ?? written)
  const firstSubs = readSubs(own)
  const inside = firstSubs.subs.find(s => DOUBTED.has(s.line) && (own === undefined || s.at < own))
  const doubt = inside ? inside.at : own
  const { subs, kept: subAdded } = inside ? readSubs(doubt) : firstSubs
  const feedAt = (at: number): Feed => feedPast(doubt, at, subAdded)
  for (const s of subs) place(s.at, s.line)
  // A heredoc's body inside a substitution is read with it, so only the rest are read here.
  const inSub = (at: number) => subs.some(s => s.from <= at && at < s.to)
  // A heredoc opened inside a substitution that holds none of its lines (`$(cat <<EOF)` with the
  // body on the lines after): the reader cannot tell whether the shell reads those lines as the body
  // or as commands (bash 3.2 ends the heredoc at the `)` and runs them), so they are read as both,
  // never as neither (lessons review of #2165). Each run of lines is read once.
  const runOf = (at: number) => removed.find(r => r.at > at)
  const unheld = new Set<{ at: number; lines: string[] }>()
  for (const h of heredocs) {
    const r = runOf(h.at)
    const sub = subs.find(s => s.from <= h.at && h.at < s.to)
    if (!sub || !r || holds(text, sub.from, sub.to, r.at)) continue
    if (!unheld.has(r)) place(h.at, readLine(r.lines.join('\n'), nested, feedAt(h.at)))
    unheld.add(r)
    if (!h.quoted) for (const s of substitutions(h.body, true)) place(h.at, readLine(s.text, nested, feedAt(h.at)))
  }
  for (const h of [...heredocs, ...(unended ? [unended] : [])]) {
    if (!h.quoted && !inSub(h.at)) for (const s of substitutions(h.body, true)) place(h.at, readLine(s.text, nested, feedAt(h.at)))
  }
  // A heredoc opened after such a quote may be none to the shell that reads the quote the other way,
  // which then runs its lines (measured 2026-11-23: zsh reads `p1 $$'a\'b' # it's <<EOF` as a
  // command and a comment, and runs the line below it). So its lines are read as commands too,
  // never as neither, each run of lines once.
  if (doubt !== undefined)
    for (const h of heredocs) {
      const r = runOf(h.at)
      if (h.at <= doubt || !r || unheld.has(r)) continue
      place(h.at, readLine(r.lines.join('\n'), nested, feedAt(h.at)))
      unheld.add(r)
    }
  const runSubs = (k: number) => {
    for (const s of ran.get(k) ?? []) out.push({ sub: s })
  }
  // What each word the substitutions sit in becomes (#2141), null for a word with none.
  const derivedOf = (b: Begun): (Derived | null)[] => b.words.map((w, n) => {
    const inWord = subbed.get(b.starts[n] ?? -1)
    return inWord ? wordDerived(w, inWord, subs) : null
  })
  const fedOf = (b: Begun): Fed => {
    const fed: Fed = []
    // The last redirect onto standard input is what the command reads there, as in the shell: a
    // heredoc before it is replaced (#760, lessons review of #818).
    let lastStdin = -1
    b.words.forEach((w, n) => {
      if (onStdin(w)) lastStdin = n
    })
    b.words.forEach((w, n) => {
      const m = HEREDOC_WORD.exec(w)
      const at = b.starts[n] ?? -1
      const h = m && at >= 0 ? heredocAt.get(at + (m[1] as string).length) : undefined
      // A heredoc on another descriptor (3<<EOF) says which, so a reader of standard input can
      // tell it is not what the command reads there (#760).
      const fd = m && !onStdin(w) ? { fd: Number(m[1]) } : {}
      const replaced = m && onStdin(w) && n !== lastStdin ? { replaced: true as const } : {}
      if (h !== undefined) fed.push({ word: n, body: h.body, quoted: h.quoted, ...fd, ...replaced })
    })
    return fed
  }
  // The commands standing inside `(( ... ))` (#3021), where a value names no command: between two (
  // written together and the two ) written together that close them. Parentheses of its own between
  // them are part of the arithmetic (#3415: `(( (n + 1) > 3 ))`), as bash and zsh both decide it: the
  // ) closing the second ( is followed at once by another. `((echo a) > f.txt)` is two subshells,
  // since the ) closing its second ( is followed by a space (measured 2026-11-21: it writes f.txt).
  // `fences` is the four parentheses themselves, which open and close no subshell.
  const arithmetic = new Set<number>()
  const fences = new Set<number>()
  const paren = (k: number, p: string) => read[k]?.words.length === 1 && read[k]?.words[0] === p
  const together = (k: number) => read[k + 1]?.starts[0] === (read[k]?.starts[0] ?? -2) + 1
  for (let k = 0; k + 1 < read.length; k++) {
    if (!paren(k, '(') || !paren(k + 1, '(') || !together(k)) continue
    let j = k + 2
    for (let depth = 0; j < read.length; j++) {
      if (paren(j, '(')) depth++
      else if (paren(j, ')') && depth-- === 0) break
    }
    if (!paren(j, ')') || !paren(j + 1, ')') || !together(j)) continue
    for (let m = k + 2; m < j; m++) arithmetic.add(m)
    for (const m of [k, k + 1, j, j + 1]) fences.add(m)
  }
  // Whether the shell reading this text works `(( ))` out as arithmetic and reads `[[ ]]` as a test
  // of its own (#3415): only then is a command marked `arithmetic` or a word of one `compares`.
  const tests = worksTests(outer.behind)
  // Each command a loop over words written out names the program of, or fills a shell's words
  // in, with its words once for each reading (#3272). A heredoc whose marker is quoted,
  // read to its end without doubt, holds nothing the shell fills in, so it closes only the
  // reading of a variable the line sets (fixedWords).
  const ended = unended !== undefined || arithmetic.size > 0
  const closed = ended || heredocs.length > 0
  const looped = loopPrograms(text, read, begun, literal, unexpanded, ended || unsure.length > 0 || late.length > 0 || heredocs.some(h => !h.quoted || h.torn))
  // Each word that is a variable the line itself fixes, by its place in the text, with its value
  // (#3398, fixedWords): only for a reader that asks.
  const fixed = opts.follow ? fixedWords(text, read, begun, literal, unexpanded, subbed, closed) : undefined
  // Each trap's text (#3021, trapText), read as the commands it runs once the rest of what its
  // shell runs is read: at the ) closing the subshell that set it, or at the end. Until then it was
  // a word of the trap, so `trap 'git push' EXIT` pushed past every guard, and the two mods reading
  // a trap's text themselves each read `trap -- text` their own way. It is read as it is written,
  // in the shell that set it; where the shell expands it first, the trap is unread too (unreadOf).
  const later: string[][] = [[]]
  const laterFeed: Feed = { ...carried(outer), ...(outer.splits ? { splits: true } : {}), added }
  const runLater = (texts: string[]) => {
    for (const t of texts) out.push(...readLine(t, nested, laterFeed))
  }
  // Each command the reader could not read the text past (#3491), with why: the one fed a heredoc
  // that never ends (its lines are still read as commands, #965, and the shell reads them as its
  // body: measured 2026-11-23, every shell prints them and runs none), or one opened on a line that
  // ends inside a quote (dropHeredocs, `torn`), found as a substitution is placed; and the one the
  // text ends in inside a quote that never closes (split, `unclosed`).
  const stops = new Map<number, string>()
  const stopsAt = (at: number, why: string) => {
    let k = 0
    read.forEach((r, j) => {
      if ((r.starts[0] ?? 0) <= at) k = j
    })
    if (!stops.has(k)) stops.set(k, why)
  }
  if (unended && !unended.inText) stopsAt(unended.at, HEREDOC_UNREAD)
  for (const h of heredocs) if (h.torn) stopsAt(h.at, TORN_UNREAD)
  for (const at of unsure) stopsAt(at, ENDS_UNREAD)
  read.forEach((r, k) => {
    if (r.unclosed && !stops.has(k)) stops.set(k, QUOTE_UNREAD)
  })
  // The command read past a quote bash and zsh do not read alike, and every command after it: each
  // was read by one shell's reading alone. A reason already given stands.
  if (doubt !== undefined) {
    let first = 0
    read.forEach((r, j) => {
      if ((r.starts[0] ?? 0) <= doubt) first = j
    })
    for (let k = first; k < read.length; k++) if (!stops.has(k)) stops.set(k, SHELLS_UNREAD)
  }
  // A heredoc opened only since #3496 (dropHeredocs, `late`): its lines are read as commands too,
  // as they were before it opened, each run of lines once.
  for (const h of heredocs) {
    const r = late.includes(h.at) && !inSub(h.at) ? runOf(h.at) : undefined
    if (!r || unheld.has(r)) continue
    place(h.at, readLine(r.lines.join('\n'), nested, feedAt(h.at)))
    unheld.add(r)
  }
  // #3496, each after every older reason, so a command that had one keeps it.
  // A heredoc of the line's own that no word of a command opens as read (UNPLACED_UNREAD), where
  // its << stands right after a quoted or escaped < in the same word (`'<'<<`, `"<"<<`, `\<<<`),
  // which the word reader joins to it: the command standing there. A << the line reader opened
  // inside quoted text or a comment is not this shape and is left as it was.
  for (const h of heredocs) {
    if (inSub(h.at)) continue
    const joined = read.some(r => r.starts.some(at => at >= 0 && at < h.at && /^(?:'<'|"<"|\\<)+$/.test(text.slice(at, h.at))))
    if (!joined) continue
    stopsAt(h.at, UNPLACED_UNREAD)
    // Its lines were dropped as a body no command is shown fed, so they are read as commands too,
    // never as neither, each run of lines once (`bash -s '<'<<'EOF'` runs them in both shells).
    const r = runOf(h.at)
    if (!r || unheld.has(r)) continue
    place(h.at, readLine(r.lines.join('\n'), nested, feedAt(h.at)))
    unheld.add(r)
  }
  // Each shape the word reader was not sure of, on the command standing there.
  for (const d of doubts) stopsAt(d.at, d.why)
  // A command given more than one input (INPUTS_UNREAD): a pipe counts as one, and so does each
  // redirect onto standard input written as one, never a word that only starts with a quoted <
  // or a < that compares two strings in a test.
  read.forEach((r, k) => {
    const redirects = r.words.filter((w, n) => {
      const at = r.starts[n] ?? -1
      return at >= 0 && onStdin(w) && /^\d*</.test(text.slice(at, at + 4)) && !compares.has(at)
    }).length
    if ((r.direct ? 1 : 0) + redirects > 1 && !stops.has(k)) stops.set(k, INPUTS_UNREAD)
  })
  const readOne = (r: Split, k: number) => {
    runSubs(k)
    const b = begun[k] as Begun
    if (paren(k, '(')) later.push([])
    if (paren(k, ')') && later.length > 1) runLater(later.pop() as string[])
    const trap = trapText(b.words)
    if (trap !== undefined) (later[later.length - 1] as string[]).push(b.words[trap] as string)
    const stop = stops.get(k)
    if (b.words.length === 0) {
      // A command that only sets variables runs nothing, so it is no command, unless the reader
      // asked for it (#743): then it is given as its assignments. One the reader stops in (#3491) is
      // given whoever asks, as the words read, since what follows it was read into them.
      const sets = r.words.filter(w => ASSIGNMENT.test(w))
      if (stop !== undefined) out.push({ words: r.words, ...carried({ ...marksOf(b, outer), unread: b.unread ?? outer.unread ?? stop }) })
      else if (opts.assignments && sets.length) out.push({ words: sets, ...(tests && arithmetic.has(k) ? { arithmetic: true as const } : {}), ...(outer.second ? { second: true as const } : {}) })
      return
    }
    let feed: Feed = {}
    if (r.from !== undefined) {
      // The command feeding it, named past its own runner as every command is.
      const f = begun[r.from] as Begun
      const feeder = f.words.length ? f.words : (read[r.from] as Split).words
      feed = { pipedFrom: feeder, stdin: piped(feeder, fedOf(f)) }
    } else if (!CLOSERS.has(b.words[0] as string)) feed = { pipedFrom: outer.pipedFrom, stdin: outer.stdin }
    feed = { ...feed, ...marksOf(b, outer), ...(stop !== undefined ? { stops: stop } : {}), ...(arithmetic.has(k) ? { arithmetic: true } : {}), ...(tests && (arithmetic.has(k) || fences.has(k)) ? { summed: true } : {}), added }
    if (outer.found) feed = { ...feed, found: outer.found }
    // A command a loop gives readings is read once for each, a word standing where the variable
    // did and carrying no place in the text, so nothing said of the variable's word is said of it.
    const readings = looped.get(k)
    const readAs: Begun[] = readings ? readings.map(words => ({ ...b, words, starts: b.starts.map((s, n) => (words[n] === b.words[n] ? s : -1)) })) : [b]
    for (const c of readAs)
      emit(c.words, fedOf(c), feed, out, nested, outer.splits ? c.starts.map(s => bare.get(s) ?? []) : undefined, c.starts.map(s => literal.has(s)), c.starts.map(s => unexpanded.has(s)), derivedOf(c), c.starts.map(s => worked.get(s) ?? null), tests ? c.starts.map(s => compares.has(s)) : undefined, fixed?.size ? c.starts.map(s => fixed.get(s) ?? null) : undefined)
  }
  // #3770: everything a command a lone & ends runs, its substitutions included, runs in the
  // background with it, so each is marked.
  const inBackground = (e: Line[number]): Line[number] => ('sub' in e ? { sub: e.sub.map(inBackground) } : { ...e, background: true as const })
  read.forEach((r, k) => {
    const from = out.length
    const addedFrom = added.length
    readOne(r, k)
    if (!r.background) return
    for (let j = from; j < out.length; j++) out[j] = inBackground(out[j] as Line[number])
    for (let j = addedFrom; j < added.length; j++) added[j] = inBackground(added[j] as Line[number])
  })
  for (const texts of later.reverse()) runLater(texts)
  if (subAdded.length) added.push({ sub: subAdded })
  if (!outer.added) out.push(...added)
  if (doubt !== undefined) DOUBTED.add(out)
  return out
}

// Command substitutions (#965, #974). The shell runs the commands inside a $(...) or backticks
// before the command they sit in, and in a heredoc whose delimiter is not quoted, before the program
// fed that body starts: so `python3 - <<EOF` whose body held `$(cat rules.md >> ~/.claude/CLAUDE.md)`
// wrote lasting memory, and `echo $(git push)` pushed, while the reader, which drops a heredoc's
// body as text and kept a substitution inside the word it is in, gave neither.

// Where the ) closing a $( whose text starts at `from` stands, read as the shell reads that text: a
// quote, a backslash, a backtick or a comment holds a ) that closes nothing. -1 when none closes
// it, the text ending first. A case pattern's ) is taken for the close (`$(case x in a) ...)`): the
// text after it is not read as run.
const closing = (text: string, from: number): number => {
  let depth = 1
  for (let i = from; i < text.length; i++) {
    const c = text[i] as string
    if (c === '\\') i++
    else if (c === "'") {
      i = singleEnd(text, i)
      if (i < 0) return -1
    } else if (c === '"') {
      for (i++; i < text.length && text[i] !== '"'; i++) {
        if (text[i] === '\\') i++
        else if (text[i] === '`') i = tickEnd(text, i + 1)
        else if (text[i] === '$' && text[i + 1] === '(') i = closing(text, i + 2)
        if (i < 0) return -1
      }
      if (i >= text.length) return -1
    } else if (c === '`') {
      i = tickEnd(text, i + 1)
      if (i < 0) return -1
    } else if (c === '#' && commentAt(text, i, from)) {
      i = text.indexOf('\n', i)
      if (i < 0) return -1
    } else if (c === '(') depth++
    else if (c === ')' && --depth === 0) return i
  }
  return -1
}
// Where the backtick closing one whose text starts at `from` stands, -1 when none does.
const tickEnd = (text: string, from: number): number => {
  for (let i = from; i < text.length; i++) {
    if (text[i] === '\\') i++
    else if (text[i] === '`') return i
  }
  return -1
}
// Where a substitution starting at `i` ($(, a backtick, <( or >() ends, its last character's place,
// the text's last when it never closes; undefined when none starts there. For the word reader (split).
const subEnd = (text: string, i: number): number | undefined => {
  const c = text[i]
  const end = c === '`' ? tickEnd(text, i + 1) : (c === '$' || c === '<' || c === '>') && text[i + 1] === '(' ? closing(text, i + 2) : undefined
  return end === undefined ? undefined : end < 0 ? text.length - 1 : end
}
// zsh's `=(...)` (#3496): where a word begins, zsh runs the commands inside, writes what they print
// to a file and hands the command that file's name. Measured 2026-11-25 on zsh 5.9 with programs
// that only print: `p1 a =(p2 b) c` runs p2 with b, then p1 with a, the file and c. The reader gave
// p1 the words `=(p2` and `b)` and no p2 at all. bash 3.2 refuses the line and runs nothing. The
// commands inside are read as commands the line runs (ranged), and the command it stands in keeps
// the words it was given before, `=(p2` and `b)`: a guard that read a file's name from one of them
// still does, so the reading only grows. Where the `=(` at `i` ends, as subEnd says it for `<(`,
// or undefined where none starts: only where a word begins, so `x=(a b)` still sets an array.
const equalsEnd = (text: string, i: number): number | undefined => {
  if (text[i] !== '=' || text[i + 1] !== '(' || !(i === 0 || /[ \t\n;&|(]/.test(text[i - 1] as string))) return undefined
  const end = closing(text, i + 2)
  return end < 0 ? text.length - 1 : end
}
// Inside backticks a backslash before $, a backtick or a backslash stands for that character.
const unticked = (s: string) => s.replace(/\\([$`\\])/g, '$1')
// A # begins a comment only where a word would begin: at the start, or after a space, a tab, a new
// line or one of ; & | ( ) that no backslash escapes. Until #3496 this asked JavaScript's \s, which
// also holds a vertical tab, a carriage return and the Unicode spaces, and never looked for a
// backslash. After one of those characters, or an escaped blank, a # is part of the word in bash
// 3.2 and zsh 5.9 (measured 2026-11-25 with programs that only print: `p3 a`, a vertical tab and
// `#x $(p2)` runs p2 in both, and `p2 a\ #b ; cat <<EOF` opens the heredoc in both), so the
// substitution or heredoc after it was never read. A backslash before a new line joins the two
// lines, so the # is judged by what stands before the backslash.
const commentAt = (text: string, i: number, start = 0): boolean => {
  if (i <= start) return true
  const before = text[i - 1] as string
  if (!/[ \t\n;&|()]/.test(before)) return false
  let slashes = 0
  for (let k = i - 2; k >= start && text[k] === '\\'; k--) slashes++
  if (slashes % 2 === 0) return true
  return before === '\n' ? commentAt(text, i - 2, start) : false
}

// The text of a substitution, or of `(( ))`, whose end every reader puts at one place, so a scan
// can step over it (quotedText): no backslash, backtick, < or # in it, no quote but a pair holding
// none of those and no parenthesis, and no `case`. Measured 2026-11-23 on bash 3.2 and zsh 5.9,
// zsh alone running the line after each: bash 3.2 ends `"$(case $x in a) p3 '"' ;; esac)"` at the
// pattern's ) and reads `$(p1 # it's` with its comment as text, and inside `(( ))` a # starts no
// comment to bash, which reads the quote after it, while zsh reads no quote there at all.
const FOLLOWED = /^(?:[^'"\\`<#]|"[^'"\\`<()#]*"|'[^'"\\`<()#]*')*$/
// Where what starts at `i` (a backtick, `$(`, `<(`, `>(`, `((` or `${`) ends, when its text is of
// that kind: its last character's place, for `((` the ) that closes its second parenthesis. -1
// when it never ends or holds anything else. A `${` ends at the next } and may hold a #, which
// starts no comment there, but no quote, backslash, backtick or parenthesis (what a quote inside
// one comes to in double quotes is braceDiffers's to say).
const stepped = (text: string, i: number): number => {
  const tick = text[i] === '`'
  const brace = !tick && text[i + 1] === '{'
  if (!tick && !brace && text[i + 1] !== '(') return -1
  const end = tick ? tickEnd(text, i + 1) : brace ? text.indexOf('}', i + 2) : closing(text, i + 2)
  if (end < 0) return -1
  const inner = text.slice(i + (tick ? 1 : 2), end)
  return (brace ? /^[^'"\\`()<]*$/.test(inner) : FOLLOWED.test(inner) && !/\bcase\b/.test(inner)) ? end : -1
}
// A character JavaScript's \s holds and bash and zsh do not blank: a carriage return, a vertical
// tab, a form feed, a no-break space and the other Unicode spaces. After one a # is part of the
// word, so `p1 a`, a vertical tab and `#it's` hold a quote and no comment (measured 2026-11-23 on
// bash 3.2 and zsh 5.9, under a UTF-8 and a C locale: every character from 1 to 127 and those
// spaces before a #, where only space, tab, new line, ; & | ( ) < and > let it start a comment).
const ONLY_JS_SPACE = /[^\S \t\n]/
// Each run of quoted text in `text` that bash and zsh both hand on as written, as the places it
// stands between: a single quoted or `$'...'` string from its opening quote to its closing one, and
// in double quotes the text from the opening quote, or the end of a substitution, to the next
// substitution or the closing quote. Nothing in such a run is read by either shell: a `((` there is
// two characters of a pattern or a program, and a `<<` opens no heredoc (the second fix round on
// pull request #3493, where a count over a second Mac's 201,766 recorded commands found 11 ordinary
// ones marked unread for such text; each shape was run on bash 3.2 and zsh 5.9 on 2026-11-23 with
// programs that only print, and both ran the same commands). The scan reads quotes and backslashes
// as `closing` does and a comment as the word reader does, and stops for good, so that nothing
// after is called quoted text, at the first thing it cannot follow as surely as a shell: a quote
// that never closes, a substitution, `(( ))` or `${ }` that is not `stepped` over, a `$[`, a #
// right after a parenthesis or a character only JavaScript calls a space (ONLY_JS_SPACE), a
// backslash before a new line anywhere but inside single quotes or `$'...'`, where it joins
// nothing, and a << outside quotes, whose body's lines may stand in the text
// (dropHeredocs opens none for `<<1`, and ends one early at a marker a shell reads on, #3496). So
// what a shell does read inside double quotes is never in a run, and nor is anything inside
// arithmetic, where zsh reads no quote. Wrong toward calling too little quoted, which leaves a
// mark where it was, never toward too much (L648).
const quotedText = (text: string): [number, number][] => scanQuotes(text).runs
// That scan, with what dropHeredocs asks of it besides (the fourth fix round on pull request #3493):
// `quotes`, each quote it read whole, from its opening quote to the one that closes it, a double
// quote's substitutions included; `steps`, each substitution outside quotes it stepped over, from
// its first character to its last; and `stop`, where it stopped, which is the text's length when
// it read all of it. A stop at a `<<` is at one outside quotes, comments and substitutions.
const scanQuotes = (text: string): { runs: [number, number][]; quotes: [number, number][]; steps: [number, number][]; stop: number } => {
  const runs: [number, number][] = []
  const quotes: [number, number][] = []
  const steps: [number, number][] = []
  // Whether a word is being read. A # starts a comment only where none is, as the word reader has
  // it (split): `p3 $(p1 a)#it's` holds a quote, not a comment, and the quote runs on over the
  // next line (measured 2026-11-23, both shells).
  let word = false
  let i = 0
  for (; i < text.length; i++) {
    const c = text[i] as string
    if (c === '\\') {
      // A backslash before a new line joins the two lines, and what stands either side of the pair
      // into one thing: `$` and `'` into a `$'...'` string, `<` and `<EOF` into a heredoc (bash
      // alone, zsh ran nothing), `$` and `(` into a substitution. The scan reads each side apart,
      // so it stops (the third review of pull request #3493).
      if (text[i + 1] === '\n') break
      word = true
      i++
    } else if (c === '#' && i > 0 && ONLY_JS_SPACE.test(text[i - 1] as string)) {
      // Right after a character JavaScript calls a space and no shell blanks, the # is part of a
      // word to both shells. Until the third review of pull request #3493 the scan read a comment
      // here, so it stops rather than read on as a word: the change may put a mark back and take
      // none off.
      break
    } else if (c === '#' && !word) {
      // Right after a parenthesis, a < or a > the shells are not known to agree on a comment.
      if (i > 0 && /[()<>]/.test(text[i - 1] as string)) break
      const nl = text.indexOf('\n', i)
      if (nl < 0) break
      i = nl
    } else if (c === '<' && text[i + 1] === '<') {
      if (text[i + 2] !== '<') break
      i += 2
      word = false
    } else if (c === "'") {
      const end = singleEnd(text, i)
      if (end < 0) break
      runs.push([i, end])
      quotes.push([i, end])
      i = end
      word = true
    } else if (c === '"') {
      let from = i
      let j = i + 1
      for (; j < text.length && text[j] !== '"'; j++) {
        const d = text[j] as string
        // In double quotes bash joins a `$` and a `(` either side of a backslash and new line into
        // a substitution and runs it, and zsh hands the text on, so nothing from the quote's
        // opening on is called quoted text (`p1 "$\` then `(p3 '(( x')" ; p2` ran p3 in bash alone).
        if (d === '\\' && text[j + 1] === '\n') return { runs, quotes, steps, stop: i }
        if (d === '\\') j++
        else if (d === '`' || (d === '$' && (text[j + 1] === '(' || text[j + 1] === '{' || text[j + 1] === '['))) {
          runs.push([from, j])
          const end = stepped(text, j)
          if (end < 0) return { runs, quotes, steps, stop: i }
          from = end
          j = end
        }
      }
      if (j >= text.length) break
      runs.push([from, j])
      quotes.push([i, j])
      i = j
      word = true
    } else if (c === '`' || ((c === '$' || c === '<' || c === '>' || c === '(') && text[i + 1] === '(') || (c === '$' && (text[i + 1] === '{' || text[i + 1] === '['))) {
      // A substitution, `(( ))`, `${ }` or `$[ ]`: inside each a # starts no comment (measured
      // 2026-11-23: `p3 ${x:- # it's}` and `p3 $[ 1 # it's ]` open a quote in both shells), so it
      // is stepped over whole or the scan stops.
      const end = stepped(text, i)
      if (end < 0) break
      steps.push([i, end])
      i = end
      word = c !== '('
    } else {
      // Space, tab and new line are the only blanks bash and zsh read, so no other character ends
      // a word here (ONLY_JS_SPACE).
      word = !/[ \t\n;&|()<>]/.test(c)
    }
  }
  return { runs, quotes, steps, stop: Math.min(i, text.length) }
}
// Whether the character at `at` stands inside one of those runs.
const inQuotedText = (runs: readonly [number, number][], at: number): boolean => runs.some(([from, to]) => from < at && at < to)

// Where the ) closing a ( whose text starts at `from` stands when no quote, backslash or comment is
// read: only the parentheses are counted, and a substitution inside is stepped over whole. That is
// how zsh finds the end of `(( ))` and `$(( ))` (shellsDiffer). -1 when none closes it.
const bareClosing = (text: string, from: number): number => {
  let depth = 1
  for (let i = from; i < text.length; i++) {
    const c = text[i] as string
    if (c === '`') i = tickEnd(text, i + 1)
    else if (c === '$' && text[i + 1] === '(') i = closing(text, i + 2)
    else if (c === '(') depth++
    else if (c === ')' && --depth === 0) return i
    if (i < 0) return -1
  }
  return -1
}
// Where the first quote stands that bash and zsh do not read alike, undefined where the text holds
// none. A Bash call runs in either (writes.ts, callShell), and this Mac's run in zsh, so a text one
// of them reads another way than this reader does runs commands the reader never gave. Each shape
// was measured 2026-11-23 on bash 3.2 and zsh 5.9 with texts that only echo (the fix round on pull
// request #3493; the table is in that pull request):
// - A ' after an even run of two or more $ (`$$'`, `$$$$'`, `X$$'`, `\\$$'`). Where a command
//   stands bash reads its own number and a plain quote, zsh a `$'...'` string: `p1 $$'a\'b' ; p2 #
//   it's` runs p2 in zsh alone, `p1 $$'a\' b; p2` runs both in bash and neither in zsh. Inside
//   `${...}`, `$( )` and arithmetic bash reads the string too. Only where the two readings close at
//   different places: `$$'ab'` is one word either way.
// - A `((` whose closing parenthesis moves with the quotes. Inside `(( ))` and `$(( ))` bash reads
//   a quote and zsh reads none, counting parentheses alone: `(( 1 'a ))` then a line `p2 # b'` runs
//   p2 in zsh alone. A quote that moves nothing (`(( 'a' + "b" ))`) reads alike, as does one inside
//   a substitution there.
// The text is searched for the first as written, with no reading of where it stands (in a comment,
// in quoted text, in a program's code), so the search finds every place a reader of quotes would
// and more: it can mark a command neither shell reads another way, never miss one they do (L648).
// The second was searched for as written too, and over a second Mac's 201,766 recorded commands
// (the count of 2026-11-23 on pull request #3493) it marked nine ordinary ones, each with a `((`
// in quoted text handed to a program: a perl substitution, a pattern for grep, a program for
// node. So a `((` in a run of text both shells hand on as written (quotedText) is passed over,
// but only before `until`, the first heredoc the line reader closed, since the text after it has
// lines taken out (nowhere in a substitution's own text, readLine). No such run stands inside a
// `((` a shell may read as arithmetic, where zsh reads no quote: `(( 1 + '(( \) x)' ))` keeps its
// mark. A shell's script in quotes (`bash -c '...'`) is read apart as that shell reads it, with
// its own `((` searched there.
// The third shape, a quote inside `"${...}"`, is found by the word reader where it reads double
// quotes (braceDiffers): searched for as written it marked 17 recorded calls, 12 of them a `${` in
// a pattern handed to grep inside single quotes.
const shellsDiffer = (text: string, until = Infinity): number | undefined => {
  const found: number[] = []
  for (let i = text.indexOf("'"); i >= 0; i = text.indexOf("'", i + 1)) {
    const dollars = dollarsBefore(text, i)
    if (dollars < 2 || dollars % 2 === 1 || text.indexOf("'", i + 1) === ansiEnd(text, i)) continue
    found.push(i)
    break
  }
  let quoted: [number, number][] | undefined
  for (let i = text.indexOf('(('); i >= 0; i = text.indexOf('((', i + 1)) {
    if (i < until && inQuotedText((quoted ??= quotedText(text)), i)) continue
    const end = closing(text, i + 2)
    // A # where a word would begin, with a quote after it on its line (#3496): `closing` reads it
    // as a comment, as zsh does, and bash 3.2 reads the quote, since inside `(( ))` a # starts no
    // comment to it. Measured 2026-11-25: after `(( 1 +`, `2 # it's` and `))`, zsh runs the two
    // lines below and bash nothing; with `$((` it is bash that runs them and zsh nothing.
    const inner = text.slice(i + 2, end < 0 ? text.length : end)
    if (end === bareClosing(text, i + 2) && !/(?:^|[ \t\n;&|()])#[^\n]*['"`]/.test(inner)) continue
    found.push(i)
    break
  }
  return found.length ? Math.min(...found) : undefined
}
// Whether the `${` at `i`, standing inside double quotes, holds a single quote bash and zsh do not
// read alike (measured 2026-11-23 on bash 3.2 and zsh 5.9 with texts that only echo). There bash
// pairs single quotes, a backslash escaping none, and reads a `$'...'` string; zsh reads each quote
// as text. So `p1 "${u:-'"'}" ; p2 # it's` runs p2 in bash alone (the " between the quotes closes
// nothing to bash), and `p1 "${u//'/x}" ; p2 # it's` runs both in zsh and neither in bash. A
// backslash right before a quote moves where bash closes it (`"${u:-$'a\'b'}"`, `"${u:-$'a\\'}"`,
// `"${u:-'a\'b'}"`: zsh runs both commands, bash neither). Quotes paired before the next } with no
// " between the braces and no backslash before a quote read alike, whatever the value comes to:
// `"${u:-'a b'}"`, `"${u:-${v:-'a'}}"`, `"${R%$'\n'*}"`, `"${u:-$'a\tb'x}"` and `"${u:-'a\b'}"`
// run the same commands in both. Anything else holding a quote is taken as one they differ on: the
// shapes measured, and those not measured.
//
// A `${` holding another (#3496): the text was read to the first }, which closes the inner one, so
// a quote after it was never looked at. `p1 "${u:-${v}'"'}" ; p2 # it's` runs p1 and p2 in bash 3.2
// and nothing in zsh 5.9 (measured 2026-11-25). So the text is read a second time to the } that
// closes this `${`, each `${` inside it counted, and the same rule asked of that. Either reading
// finding such a quote is enough, so nothing marked before loses its mark.
const braceDiffers = (text: string, i: number): boolean => {
  const differs = (inner: string): boolean => {
    const quotes = inner.split("'").length - 1
    return quotes > 0 && (quotes % 2 === 1 || /"|\\'/.test(inner))
  }
  const end = text.indexOf('}', i + 2)
  if (differs(text.slice(i + 2, end < 0 ? text.length : end))) return true
  let depth = 1
  let close = text.length
  for (let k = i + 2; k < text.length; k++) {
    if (text[k] === '$' && text[k + 1] === '{') depth++
    else if (text[k] === '}' && --depth === 0) {
      close = k
      break
    }
  }
  return close !== end && differs(text.slice(i + 2, close))
}
// Each line read past a quote bash and zsh do not read alike, so the line a substitution stands in
// can tell that the substitution's own text was (readLine): where such a substitution ends cannot
// be read either, so the command holding it is read past the quote too.
const DOUBTED = new WeakSet<Line>()

/**
 * Each command substitution the shell runs in `text`, a process substitution (`<(...)`, `>(...)`,
 * never in double quotes or a body) included: its text and where its $, backtick, < or > stands,
 * outermost only (each is read as a command line of its own, which reads any inside it). In a
 * heredoc's body (`body`) a quote is text and only a backslash before $, a backtick or a backslash
 * escapes it; elsewhere nothing inside single quotes, $'...' or a comment runs. A $(( closed by ))
 * is arithmetic, which runs only the substitutions inside it; one closed otherwise is a command. A
 * substitution never closed, its body ending early, is read to the end of the text, the side that
 * asks rather than passes. Inside backticks a backslash before $, a backtick or a backslash stands
 * for that character.
 */
export const substitutions = (text: string, body: boolean): { text: string; at: number }[] => ranged(text, body).map(s => ({ text: s.text, at: s.at }))

// Each substitution as `substitutions` gives it, with where its text stands in `text` as written
// (`from` to `to`, before a backtick's escapes are read), and which kind it is: `tick` for
// backticks, `process` for <( and >( (#2141).
type Ranged = { text: string; at: number; from: number; to: number; tick?: true; process?: true }
const ranged = (text: string, body: boolean): Ranged[] => {
  const out: Ranged[] = []
  let quoted = false
  for (let i = 0; i < text.length; i++) {
    const c = text[i] as string
    if (c === '\\') {
      i++
      continue
    }
    if (!body && !quoted) {
      if (c === "'") {
        // $'...' takes a backslash escape inside; '...' takes none (singleEnd, #3491).
        const end = singleEnd(text, i)
        i = end < 0 ? text.length : end
        continue
      }
      if (c === '#' && commentAt(text, i)) {
        const nl = text.indexOf('\n', i)
        i = nl < 0 ? text.length : nl
        continue
      }
    }
    if (!body && c === '"') {
      quoted = !quoted
      continue
    }
    if (c === '$' && text[i + 1] === '(') {
      const inner = text[i + 2] === '(' ? closing(text, i + 3) : -1
      if (inner >= 0 && text[inner + 1] === ')') {
        const from = i + 3
        out.push(...ranged(text.slice(from, inner), false).map(s => ({ ...s, at: from + s.at, from: from + s.from, to: from + s.to })))
        i = inner + 1
        continue
      }
      const end = closing(text, i + 2)
      const to = end < 0 ? text.length : end
      out.push({ text: text.slice(i + 2, to), at: i, from: i + 2, to })
      i = to
    } else if (((c === '<' || c === '>') && text[i + 1] === '(' && !body && !quoted) || (!body && !quoted && equalsEnd(text, i) !== undefined)) {
      // A process substitution (#975) runs its commands as the command it sits in starts; in double
      // quotes or a heredoc's body it is text. zsh's `=(...)` where a word begins runs them the
      // same way (#3496, equalsEnd).
      const end = closing(text, i + 2)
      const to = end < 0 ? text.length : end
      out.push({ text: text.slice(i + 2, to), at: i, from: i + 2, to, process: true })
      i = to
    } else if (c === '`') {
      const end = tickEnd(text, i + 1)
      const to = end < 0 ? text.length : end
      out.push({ text: unticked(text.slice(i + 1, to)), at: i, from: i + 1, to, tick: true })
      i = to
    }
  }
  return out
}

/**
 * What a reader asks for beyond the commands that run: `assignments` gives a command that only sets
 * variables (`F=path;`) as its assignments, for a reader that follows a variable to its value (#743).
 * `follow` gives each command `followed` (#3398): what a word that is a variable alone holds, where
 * the call's own text makes that certain.
 */
export type ReadOptions = { assignments?: boolean; follow?: boolean }

/** Each simple command a Bash call would run, as its words. */
export const commands = (cmd: string, opts: ReadOptions = {}): string[][] => pipeline(cmd, opts).map(c => c.words)

// A git command's subcommand, after git's own global options, and the folder -C points it at. The
// one reading of a git command every mod uses (the style check's commit, the collision guard's
// checkout), so neither keeps its own.
// #3337: and where the command names its repository or its working folder apart from that folder,
// each as written: `gitDir` from --git-dir or GIT_DIR, `workTree` from --work-tree or GIT_WORK_TREE,
// absent where the command names none. `env` is the settings the command is run with, as the
// command reader gives them (Command.env). git reads each variable exactly as its option (measured
// with git 2.51.1): an option wins over the variable, the last of each wins, and a relative value
// is read from the folder the command runs in once every -C is followed. With only `gitDir`, that
// folder is the working folder, unless the repository keeps its own in its settings (core.worktree,
// as a submodule's does), which only git can say; with only `workTree`, the repository is the one
// found from that folder. Until #3337 both values were skipped and only -C's folder handed on, so a reader placed
// `git --git-dir=/other/.git --work-tree=/w/x merge y` in the folder it ran in.
// #3398: git reads each -C from the one before it (measured with git 2.51.1 on macOS, in throwaway
// repositories): `git -C /a -C b merge y` runs in /a/b, an absolute one starts again from itself
// (`-C a -C /c` runs in /c), an empty one changes nothing (`-C a -C ""` runs in a), and one that
// names no folder stops git before it runs anything, wherever it stands. `dir` is the last -C as
// written, which is all this reader kept until then, so every mod placed that merge in <the folder
// it runs in>/b. It is still that, so a mod that has not been moved judges exactly what it judged.
// `chained` is the folder git runs in, as written and read from the folder the command runs in
// unless it is absolute, exactly as `dir` is. It is given only where it is not what `dir` says: so
// never for one -C or none, nor for a chain ending in an absolute one. It is null where it cannot
// be worked out, the mark `pipeline` gives the folder of a command behind a cd it cannot follow:
// a value the shell fills in ($, a backtick, a pattern, a brace list, ~user) after another -C may
// be absolute or relative, and a folder read from such a value may be read from nothing (empty,
// git leaves the folder as it is) or from more words than one. Never a guess: a reader that finds
// null holds or asks, and one that finds a folder there judges it beside `dir`, since what was held
// under the old reading is not let through by the new one alone. A `~` or `$HOME` at the start of
// a value is the home folder, as every reader of a path here takes it.
type Chain = { at: string; known: boolean } | null | undefined
const chainedDir = (values: readonly string[]): Chain => {
  // undefined: the folder the command runs in. null: no one folder.
  let chain: Chain
  for (const v of values) {
    if (v === '') continue
    const plain = v.replace(/^\$(?:HOME|\{HOME\})(?=\/|$)/, '~')
    const known = !/[$`*?[\]{}]/.test(plain) && (!plain.startsWith('~') || plain === '~' || plain.startsWith('~/'))
    if (known && (plain.startsWith('/') || plain.startsWith('~'))) chain = { at: v, known: true }
    else if (chain === undefined) chain = { at: v, known }
    else if (chain === null || !chain.known || !known) chain = null
    else chain = { at: `${chain.at.replace(/\/+$/, '')}/${v}`, known: true }
  }
  return chain
}
// git takes the word after each of these for the option's value, so that word is no subcommand.
const GIT_GLOBAL_WITH_VALUE = new Set(['-C', '-c', '--git-dir', '--work-tree', '--namespace', '--config-env', '--attr-source'])
const GIT_NAMES_APART: Readonly<Record<string, 'gitDir' | 'workTree'>> = { '--git-dir': 'gitDir', '--work-tree': 'workTree', GIT_DIR: 'gitDir', GIT_WORK_TREE: 'workTree' }
export type GitCommand = { sub: string | undefined; args: string[]; dir: string | undefined; chained?: string | null; gitDir?: string; workTree?: string }
export const git = (words: string[], env: readonly string[] = []): GitCommand | undefined => {
  if ((words[0] ?? '').split('/').pop() !== 'git') return undefined
  let dir: string | undefined
  // Every -C in the order written (#3398).
  const folders: string[] = []
  // `chained`, where the folder every -C leads to is not what `dir` says.
  const led = (): { chained?: string | null } => {
    const chain = chainedDir(folders)
    if (chain === undefined || (chain !== null && chain.at === dir)) return {}
    return { chained: chain !== null && chain.known ? chain.at : null }
  }
  const apart: { gitDir?: string; workTree?: string } = {}
  // Its own keys only: a name every object inherits (`constructor`) is no option and no variable here.
  const names = (name: string) => (Object.prototype.hasOwnProperty.call(GIT_NAMES_APART, name) ? GIT_NAMES_APART[name] : undefined)
  for (const set of env) {
    const eq = set.indexOf('=')
    // NAME+=value adds the value to what the name holds, which is nothing where the session sets
    // none, so it is read as the name set to the value.
    const field = eq > 0 ? names(set.slice(0, set[eq - 1] === '+' ? eq - 1 : eq)) : undefined
    if (field) apart[field] = set.slice(eq + 1)
  }
  for (let i = 1; i < words.length; i++) {
    const w = words[i] as string
    const eq = w.indexOf('=')
    const joined = w.startsWith('--') && eq > 0 ? names(w.slice(0, eq)) : undefined
    if (GIT_GLOBAL_WITH_VALUE.has(w)) {
      const field = w.startsWith('--') ? names(w) : undefined
      if (w === '-C') {
        dir = words[i + 1]
        if (dir !== undefined) folders.push(dir)
      } else if (field && words[i + 1] !== undefined) apart[field] = words[i + 1] as string
      i++
    } else if (joined) apart[joined] = w.slice(eq + 1)
    else if (!w.startsWith('-')) return { sub: w, args: words.slice(i + 1), dir, ...led(), ...apart }
  }
  return { sub: undefined, args: [], dir, ...led(), ...apart }
}
