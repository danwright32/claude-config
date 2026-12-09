import type { ModKitChange, ModKitWrite, ModKitWrites } from '../types/index.d.ts'
import { git, pipeline, placed, READ_STOPPED, readLine, type Command, type Line, type ReadOptions } from './commands.ts'
import { codeOnly, codeTargets, codeVerdict } from './code.ts'
import { kindOf, readProgram, splitsWords } from './program.ts'
import { isDevice } from './inputs.ts'

// The one reader of which files a Bash call changes (#705, L613), over the simple commands the
// shared reader gives. Ask before saving kept its own copy and missed inline scripts, rsync,
// install, ln, dd, a patch, every file but the last of a sed -i, and a relative path after a cd;
// the collision guard's copy (#654) already followed a cd and a copy into a folder, and its path,
// sed and perl readings are carried over here as they were reviewed there. No build's copy (#616)
// listed the copying commands, dd and inline scripts; curl and wget's output files, gawk's and
// ruby's in place editing were missing from all three (#702), and a file curl or wget saves under
// the address's own name from every reader (#726). The collision guard and no build moved onto it
// in #712, bringing what each read that it did not: a file removed (rm, rmdir, unlink, a mv's
// source, find -delete), stamped (touch), emptied (truncate, shred), made (mkdir) or changed in
// mode (chmod, chown, chgrp), reported apart from the files content goes into as `changes`.
// Since #3279 it reads an editor run on files (ed, ex, vi's family, emacs), sponge, a program given
// its output file by an option or as an operand (sort -o, uniq, xxd, base64 -o, openssl -out), a
// converter rewriting in place (dos2unix, yq -i, sd, plutil) and gzip and its kin (EDITORS,
// NAMED_WRITERS, PACKERS below, which also say what is still unread).
//
// Inline code is judged by the reader's per language judge (code.ts), which each command already
// carries, and a shell fed its script is read as the commands it runs, so this keeps no list of
// write idioms of its own. It keeps one list of runners (RUNNERS, #4332): each way a command starts
// code it cannot read, read as a run whose writes are not known. A command substitution the shell runs, on the command line,
// in an unquoted heredoc's body or in a shell's own script, and a process substitution, is read as
// the command line it is (#965, #974, #975, commandWrites). A script run from a file (python3
// build.py, bash x.sh, ./tool, make-settled.py) writes what no word names, which is not guessed at
// (#654); since #1586 each argument it is handed is given apart, in `runs`, for a guard judging what
// a script's arguments name (the design round guard, whose refusal says so in its rules.ts
// scriptUnread; ask before saving, the collision guard and the overnight LESSONS.md check, #1592).
// Since #1682 a module python runs with -m and a tool npx runs are given there the same way, and
// since #4332 a file run with . or source, an awk or sed program file, what deno runs (its inline
// code too), a tool bunx or pnpm runs and a test runner typed as its own program. Each of them is a
// run even handed no word (`./gen.sh`, `. ./gen.sh`, `deno fmt`), with `args` empty: what it starts
// writes what it likes either way (#4332); prettier or eslint run as a tool is one only when handed
// a word or an edit flag (TOOL_EDITS). Still unread: a file a run writes that no
// argument names (a path in its own text), what is under a folder it is handed (`npx codemod app/`,
// given as the folder alone), npx's -c command line, and a tool run through yarn dlx, npm exec, uv
// run or uvx, read as a program the reader does not know.

const WRITE_REDIRECT = /^(\d*>>?|\d*>\||&>>?)$/
// The redirects among them that send standard output, with `>& file` and `1>& file` (#1976).
const STDOUT_REDIRECT = /^(1?>>?|1?>\||&>>?|1?>&)$/
const UNNAMEABLE = /[$`*?[\]{}]/
// The pattern characters alone, for a word whose every $ and backtick the shell leaves as written
// (#2402, Command.unexpanded: in single quotes, after a backslash, or a $ before nothing it
// expands), which names the file it spells, as a word holding neither does.
const PATTERN = /[*?[\]{}]/
// A path part shaped like a web framework's route parameter (#1010): Next.js's [id], [...slug] and
// [[...slug]], SvelteKit's [id=matcher], and a pages router file such as [id].tsx. It names that
// folder or file: quoted the shell takes it as written, and unquoted bash leaves a pattern matching
// nothing as written (measured 2026-10-09; zsh refuses the command, so nothing is written). It
// differs only where a folder named by one of its letters holds the same file, which a route tree
// does not. A range, a negation or a bracket beside other letters is a pattern, and stays unnamed.
const ROUTE_PART = /^\[(?:\[\.\.\.[A-Za-z0-9_=]+\]|(?:\.\.\.)?[A-Za-z0-9_=]+)\](?:\.[A-Za-z0-9.+_]+)?$/
const patternIn = (p: string, text?: boolean) => (text ? PATTERN : UNNAMEABLE).test(p.split('/').map(part => (ROUTE_PART.test(part) ? part.replace(/[[\]]/g, '') : part)).join('/'))
const HOME_VAR = /^\$(?:HOME|\{HOME\})(?=\/|$)/

// A process substitution given as an operand (`tee >(cmd)`) is a pipe the shell names under /dev/fd,
// never a file; what it runs is read apart (#975).
const isPipe = (word: string) => /^[<>]\(/.test(word)

// A variable the command set before a write is read as its value, as the shell reads it, so the
// write names its file (#743: `F=<memory folder>/MEMORY.md; printf ... >> "$F"` was given as $F,
// with no path, and ask before saving let it through). The word is still given as written. Only a
// value the reader can be sure of: one holding a command's output or anything else it cannot name;
// one a loop other than a for over plain words (below), read, mapfile, getopts or printf -v sets,
// appended to or unset; one given a second,
// different value (the reader cannot tell a ; from an && or ||, so which stands is unknown); and
// every value once an eval or a sourced file may have changed it, is left as written. A value set
// inside a subshell ends with it. An unquoted value is split into words where the shell running the
// command splits it (#1834: bash, sh, dash and ksh do, zsh does not), and a quoted one is kept whole.
// A for loop over plain words (#1953) gives its variable each of them: a word naming it is read once
// for each, as that many words, a word holding a space read whole and as each piece (eachOf). A loop
// over anything else (a pattern, an expansion, a ~ or a #), or a variable also set some other way, is
// left as written, unless the shell hands that word on as written, every pattern character in it
// quoted (#2527: `for t in "*push*" gate`); such a value reaching a script where the shell matches
// it against no file is marked quoted, as the word spelled out there is (#1951). A word whose every $
// the shell leaves as written, in single quotes, after a backslash or before nothing it expands
// (Command.unexpanded), is never read as a value, and names the file it spells (#2402).
const SETS = /^([A-Za-z_][A-Za-z0-9_]*)=([\s\S]*)$/
const APPENDS = /^([A-Za-z_][A-Za-z0-9_]*)\+=/
const NAME = /^[A-Za-z_][A-Za-z0-9_]*$/
const VARIABLE = /\$(?:\{([A-Za-z_][A-Za-z0-9_]*)\}|([A-Za-z_][A-Za-z0-9_]*))/g
const DECLARES = new Set(['export', 'declare', 'typeset', 'local', 'readonly'])
const READS = new Set(['read', 'mapfile', 'readarray', 'getopts', 'unset'])
const LOOPS = new Set(['for', 'select'])
const RUNS_TEXT = new Set(['eval', 'source', '.'])
// #2171: a write to a variable alone (`> "$T"`) whose value the reader cannot read is given with
// every value any plain assignment anywhere in the command gives it, as written (`$(mktemp)`): a loop
// or a function may run a later one first, so none is dropped. None is given where it was not set
// before the write (its value is the environment's), or where it may be set any other way anywhere
// in the command: read and the like, a loop, printf -v, an append, a declare with options, a
// `${T:=x}` or `${T=x}`, or any text eval, source, trap or alias runs, which may set it.
const RUNS_TEXT_LATER = new Set(['trap', 'alias'])
const SETS_IF_UNSET = /\$\{([A-Za-z_][A-Za-z0-9_]*):?=/g
// Inside `(( ))` (#3415): a name given a whole number written out (`F=3`, never `F=010`, which is 8),
// and each name a sum gives a value, by `=` alone or after an operator (`+=`, `<<=`), or by `++` or
// `--` on either side of it. `==`, `!=`, `<=` and `>=` give none. The words are joined by a space, so
// an operator the command reader split in two (`>>` and `=`) is still read.
const ARITHMETIC_NUMBER = /^[A-Za-z_][A-Za-z0-9_]*=(?:0|[1-9][0-9]*)$/
const ARITHMETIC_SETS = /([A-Za-z_][A-Za-z0-9_]*)\s*(?:\[[^\]]*\]\s*)?(?:(?:[-+*/%&|^]|<<|>>)?\s*=(?!=)|\+\+|--)|(?:\+\+|--)\s*([A-Za-z_][A-Za-z0-9_]*)/g
const ALONE = /^\$(?:\{([A-Za-z_][A-Za-z0-9_]*)\}|([A-Za-z_][A-Za-z0-9_]*))$/
type Vars = Map<string, string | null>
// A loop word the reader follows: nothing the shell expands or matches against files. One holding a
// space (an issue's title, quoted) is followed too, read whole and as each piece a shell splitting
// the variable's value would make (eachOf). A word the shell hands on as written (Command.literal,
// every pattern character quoted and nothing expanded) is followed too (#2527): see handsOnAsText.
const PLAIN_WORD = /^[^*?[\]{}()~^#$`\\]+$/
// What may make the text around a loop's value a pattern or an expansion (#2527): a pattern
// character, read as widely as Command.literal reads one, a $ or a backtick.
const NOT_TEXT = /[*?[\]{}()~^#$`\\]/
// The most words a loop, or several loops in one word, may give a word before it is left as written.
const MAX_EACH = 1024

/**
 * A word as an absolute path, or undefined when it cannot be named: built from a variable other
 * than HOME or a pattern (a route parameter part is no pattern, ROUTE_PART), a ~user, or relative to
 * a folder that is not known. `text` says every $ and backtick in the word is one the shell leaves as
 * written (Command.unexpanded, #2402): the word then names the file it spells, $HOME included.
 */
export const absolutePath = (word: string, dir: string | undefined, home: string, text?: boolean): string | undefined => {
  if (!word) return undefined
  let p = word
  const hv = text ? null : HOME_VAR.exec(p)
  if (hv) {
    if (!home) return undefined
    p = home + p.slice(hv[0].length)
  }
  if (patternIn(p, text)) return undefined
  if (p === '~' || p.startsWith('~/')) {
    if (!home) return undefined
    p = home + p.slice(1)
  } else if (p.startsWith('~')) return undefined
  if (!p.startsWith('/')) {
    if (!dir) return undefined
    p = `${dir}/${p}`
  }
  const parts: string[] = []
  for (const seg of p.split('/')) {
    if (seg === '' || seg === '.') continue
    if (seg === '..') parts.pop()
    else parts.push(seg)
  }
  return `/${parts.join('/')}`
}

/**
 * The folder a word whose name is a pattern lands in, as an absolute path (#1123): its folder part,
 * or the folder the command is in for a bare name, named as a path is (a cd before it followed).
 * Undefined where it cannot be named, and where the name may reach below that folder: a variable or
 * a command's output in the name (its value may hold a slash), a ~ (another user's home), or a
 * whole `**` (every folder below, with globstar). A slash inside a brace or bracket leaves a pattern
 * in the folder part, which names no one folder. A word holding a $ the shell leaves as written
 * names no folder either (#2402): Command.literal reads every $ as an expansion (#1951, #2320), so
 * such a pattern could never be marked quoted, and a quoted regex ("^foo.*bar$") would be read as
 * one the shell matches against files.
 */
export const patternFolder = (word: string, dir: string | undefined, home: string): string | undefined => {
  const cut = word.lastIndexOf('/')
  const name = word.slice(cut + 1)
  if (!PATTERN.test(name) || /[$`]/.test(name) || name === '**' || (cut < 0 && name.startsWith('~'))) return undefined
  return cut < 0 ? dir : absolutePath(word.slice(0, cut) || '/', dir, home)
}

/**
 * The folder a word is written in by its own text when its name holds an expansion (#4044): its
 * folder part, or the folder the command is in for a bare name, named as a path is. Every slash the
 * word spells is in that folder part, so the name leaves the folder only by what an expansion holds
 * (a `..`), which cannot be read: this is where the word puts the file, never a promise it lands
 * there, and so not patternFolder's. Undefined where the folder part cannot be named, and for a bare
 * name that starts with the expansion or a ~, which may be a whole path of its own ($OUT.log).
 */
export const expandedNameFolder = (word: string, dir: string | undefined, home: string): string | undefined => {
  const cut = word.lastIndexOf('/')
  const name = word.slice(cut + 1)
  if (!/[$`]/.test(name) || (cut < 0 && /^[$`~]/.test(name))) return undefined
  return cut < 0 ? dir : absolutePath(word.slice(0, cut) || '/', dir, home)
}

const baseOf = (p: string) => p.split('/').filter(Boolean).pop() ?? p

// The operands of a command after its options, taking a value from the next word for the options
// named in `valued` (an option written --name=value carries its own). After -- everything is an
// operand.
const operands = (args: string[], valued: ReadonlySet<string>): { ops: string[]; opts: Map<string, string | true> } => {
  const ops: string[] = []
  const opts = new Map<string, string | true>()
  for (let i = 0; i < args.length; i++) {
    const a = args[i] as string
    if (a === '--') {
      ops.push(...args.slice(i + 1))
      break
    }
    if (a.startsWith('-') && a !== '-') {
      const eq = a.indexOf('=')
      if (a.startsWith('--') && eq > 0) opts.set(a.slice(0, eq), a.slice(eq + 1))
      else if (valued.has(a)) opts.set(a, args[++i] ?? '')
      else opts.set(a, true)
    } else ops.push(a)
  }
  return { ops, opts }
}

// sed's files when it edits them in place: -i, -i<suffix>, --in-place[=suffix], with BSD's -i ''
// or -i .bak taking the next word as the suffix. The script is the first operand unless -e or -f
// gave it.
type InPlace = { inPlace: boolean; files: string[] }
const sedInPlace = (args: string[]): InPlace => {
  let inPlace = false
  let scripted = false
  const ops: string[] = []
  for (let i = 0; i < args.length; i++) {
    const a = args[i] as string
    if (a === '-e' || a === '-f' || a === '--expression' || a === '--file') {
      scripted = true
      i++
    } else if (a.startsWith('--expression=') || a.startsWith('--file=')) scripted = true
    else if (a === '-i') {
      inPlace = true
      const next = args[i + 1]
      if (next !== undefined && (next === '' || next.startsWith('.'))) i++
    } else if (a === '--in-place' || a.startsWith('--in-place=') || /^-[a-zA-Z]*i/.test(a)) inPlace = true
    else if (a.startsWith('-') && a !== '-') continue
    else ops.push(a)
  }
  return { inPlace, files: !inPlace ? [] : scripted ? ops : ops.slice(1) }
}

// perl's (and ruby's) files when -i edits them in place. In a cluster such as -pi.bak or -pie, what
// follows the i is its suffix; a script letter (perl's e or E, ruby's e) takes the rest of the
// cluster, or the next word, as the script; a value letter takes the rest of the cluster as its value.
// A digits letter takes only the digits after it (perl's -0777 or -0x1F, -l015), so the letters
// after those are options again: -0pi and -lpi edit in place.
const PERL = { script: 'eE', valued: 'IMmxCdD', digits: '0l' }
const RUBY = { script: 'e', valued: 'IrCEFxWTK', digits: '0' }
const inPlaceCluster = (args: string[], letters: { script: string; valued: string; digits: string }): InPlace => {
  let inPlace = false
  let scripted = false
  const ops: string[] = []
  for (let i = 0; i < args.length; i++) {
    const a = args[i] as string
    if (a === '--') {
      ops.push(...args.slice(i + 1))
      break
    }
    if (!a.startsWith('-') || a === '-') {
      ops.push(a)
      continue
    }
    const cluster = a.slice(1)
    for (let j = 0; j < cluster.length; j++) {
      const l = cluster[j] as string
      if (l === 'i') {
        inPlace = true
        break
      }
      if (letters.script.includes(l)) {
        scripted = true
        if (j === cluster.length - 1) i++
        break
      }
      // The rest of the cluster is this letter's value (-Ilib, -MPOSIX), never more letters, so
      // the i in -Ilib is not -i.
      if (letters.valued.includes(l)) break
      if (letters.digits.includes(l)) {
        const value = /^(?:x[0-9a-fA-F]*|[0-7]*)/.exec(cluster.slice(j + 1))?.[0] ?? ''
        j += value.length
      }
    }
  }
  return { inPlace, files: !inPlace ? [] : scripted ? ops : ops.slice(1) }
}

// awk's files when gawk edits them in place (-i inplace, -iinplace, --include=inplace, the
// extension named with its .awk too): every operand after the program, which is the first operand
// unless -f, -e or --source gave it, and never a var=value operand, which is an assignment (no
// build's own reading, #714, carried over in #712).
const INPLACE = /^inplace(?:\.awk)?$/
const awkInPlace = (args: string[]): InPlace => {
  let inPlace = false
  let scripted = false
  const ops: string[] = []
  for (let i = 0; i < args.length; i++) {
    const a = args[i] as string
    const attached = /^(?:-i|--include=)(.+)$/.exec(a)
    if (attached) {
      if (INPLACE.test(attached[1] as string)) inPlace = true
    } else if (a === '-i' || a === '--include') {
      if (INPLACE.test(args[i + 1] ?? '')) inPlace = true
      i++
    } else if (['-f', '-e', '-E', '--file', '--source', '--exec'].includes(a)) {
      scripted = true
      i++
    } else if (['-v', '-F', '-l', '--assign', '--field-separator', '--load'].includes(a)) i++
    else if (a.startsWith('-') && a !== '-') continue
    else ops.push(a)
  }
  const files = (scripted ? ops : ops.slice(1)).filter(o => !/^[A-Za-z_][A-Za-z0-9_]*=/.test(o))
  return { inPlace, files: inPlace ? files : [] }
}

// #3279: the programs below write a file their words name and were read as writing nothing, since
// this reader knows a writer by its name. On 2026-11-19 ed, ex and vim given a script, and a pipe
// into sponge, each rewrote a look changing file past the design round guard with nothing asked; the
// same held for every program here, each run on this Mac first where it is installed and seen to
// change the file. What is still unread, on purpose: split and csplit (they write pieces named after
// a prefix, never the name given), mkfifo (a pipe, no content), an archive unpacked (tar -x, unzip,
// cpio: its files are named inside the archive), a formatter or builder run by its own name or
// through pnpm, yarn or bunx (prettier --write, eslint --fix, sass, see TOOL_MODES for npx), inline
// code in a language code.ts does not judge (php -r, lua -e, swift -e) and a program opening a
// window (open -a, code). A program on no list here still writes unread: the lists are the reader.
// A command's name is looked up as a list's own entry, never one every object carries (toString):
// `own` is the one way a list keyed by a command's name is read, and gives undefined for a name not
// on it. Read by bracket, VALUED gave `constructor a b` the reading of a copy, and gave the reader
// a function for a set of options, so any option after such a name threw and nothing else on the
// line was read (#3323).
const own = <T>(list: Readonly<Record<string, T>>, name: string): T | undefined => (Object.prototype.hasOwnProperty.call(list, name) ? list[name] : undefined)

// An editor run on files: ed, ex, vi and their kin write in place the files they are opened on when
// a script tells them to (`ed -s f <<EOF`, `ex -sc '%s/a/b/|x' f`, `vim -es -c ... -c wq f`), and
// read only mode stops none of it (view's `w!` writes). `text` are the options whose value is script
// text, `reads` those naming a script file, `writes` those naming a file the editor writes, `valued`
// its others that take a value, so no value is taken for a file; `plus` says a `+command` word is
// script too. vi's -s names a file of keystrokes, except in ex mode (ex, or -e or -E), where it
// only silences. A word its options do not account for is a file it is opened on.
type Editor = { text: ReadonlySet<string>; reads: ReadonlySet<string>; writes: ReadonlySet<string>; valued: ReadonlySet<string>; plus?: true; clusters?: true }
const ED: Editor = { text: new Set(), reads: new Set(), writes: new Set(), valued: new Set(['-p', '--prompt']), clusters: true }
const VI: Editor = {
  text: new Set(['-c', '--cmd']),
  reads: new Set(['-S']),
  writes: new Set(['-w', '-W', '--startuptime', '--log']),
  valued: new Set(['-t', '-T', '-q', '-i', '-u', '-U', '-P', '--servername', '--remote-send', '--remote-expr', '--listen']),
  plus: true,
  clusters: true,
}
const EMACS: Editor = {
  text: new Set(['--eval', '--execute', '-eval', '-f', '--funcall']),
  reads: new Set(['-l', '--load', '--script']),
  writes: new Set(),
  valued: new Set(['-L', '--directory', '-u', '--user', '-t', '--terminal', '--chdir', '--init-directory', '--insert']),
}
const EDITORS: Readonly<Record<string, Editor>> = { ed: ED, red: ED, ex: VI, vi: VI, vim: VI, nvim: VI, view: VI, rvim: VI, rview: VI, gvim: VI, gview: VI, mvim: VI, vimdiff: VI, emacs: EMACS }
const editorRun = (name: string, args: readonly string[], g: Editor): { files: string[]; written: string[]; scripts: string[]; text: string[] } => {
  const files: string[] = []
  const written: string[] = []
  const scripts: string[] = []
  const text: string[] = []
  const exMode = name === 'ex' || args.some(a => /^-[A-Za-z]*[eE]/.test(a))
  for (let i = 0; i < args.length; i++) {
    const a = args[i] as string
    if (a === '--') {
      files.push(...args.slice(i + 1))
      break
    }
    if (g.plus && a.startsWith('+')) {
      // `+` alone and `+12` only place the cursor.
      if (!/^\+\d*$/.test(a)) text.push(a.slice(1))
      continue
    }
    if (!a.startsWith('-') || a === '-') {
      if (a !== '-') files.push(a)
      continue
    }
    const eq = a.startsWith('--') ? a.indexOf('=') : -1
    const value = () => (eq > 0 ? a.slice(eq + 1) : (args[++i] ?? ''))
    const take = (key: string) => {
      if (g.text.has(key)) text.push(value())
      else if (g.reads.has(key) || (key === '-s' && g.plus && !exMode)) scripts.push(value())
      else if (g.writes.has(key)) written.push(value())
      else if (g.valued.has(key)) value()
    }
    // ed's and vi's single letters run together (`ex -sc '%s/a/b/|x'`), each one that takes a value
    // taking the next word in turn; emacs's options are whole words (-batch).
    if (g.clusters && /^-[A-Za-z]{2,}$/.test(a)) for (const letter of a.slice(1)) take(`-${letter}`)
    else take(eq > 0 ? a.slice(0, eq) : a)
  }
  return { files, written, scripts, text }
}

// The operands and options of a command whose single letter options run together (`sort -uo out`,
// `gzip -dk`): each letter of a cluster is an option, and one that takes a value takes the rest of
// the cluster, or the next word when the cluster ends with it. Long options are read as `operands`
// reads them. `valued` names both kinds as written (`-o`, `--output`).
const clustered = (args: readonly string[], valued: ReadonlySet<string>): { ops: string[]; opts: Map<string, string | true> } => {
  const ops: string[] = []
  const opts = new Map<string, string | true>()
  for (let i = 0; i < args.length; i++) {
    const a = args[i] as string
    if (a === '--') {
      ops.push(...args.slice(i + 1))
      break
    }
    if (!a.startsWith('-') || a === '-') {
      ops.push(a)
      continue
    }
    if (a.startsWith('--')) {
      const eq = a.indexOf('=')
      if (eq > 0) opts.set(a.slice(0, eq), a.slice(eq + 1))
      else if (valued.has(a)) opts.set(a, args[++i] ?? '')
      else opts.set(a, true)
      continue
    }
    for (let j = 1; j < a.length; j++) {
      const o = `-${a[j] as string}`
      if (!valued.has(o)) {
        opts.set(o, true)
        continue
      }
      opts.set(o, j < a.length - 1 ? a.slice(j + 1) : (args[++i] ?? ''))
      break
    }
  }
  return { ops, opts }
}

// A program that writes the file an option or an operand names. `out`: the options whose value is
// the file it writes (sort -o); `ops`: which operands it writes, every one, the second alone (uniq
// and xxd take input then output, link the new name second), or those from that place on (sd's come
// after its two patterns, yq's after its expression); `when`: only given one of these options (yq
// -i); `unless`: never given one of these (sd -p prints); `edits`: it rewrites them in place;
// `words`: its options are whole words, never clusters (openssl -out, xxd -ps). `valued` are its
// other options that take a value, so none is taken for an operand.
type Named = { out?: readonly string[]; ops?: 'all' | 'second' | number; when?: readonly string[]; unless?: readonly string[]; edits?: true; words?: true; valued?: readonly string[] }
// dos2unix and its three kin: -c and --convmode take a value, and so does --display-enc where the
// program has it (its manual: -D, --display-enc ENCODING, on Windows). -e is the flag --add-eol, so
// the word after it is a file: listed here as taking a value, `dos2unix -e <file>` was read as
// writing nothing (#3323). There is no -C and no --codepage (7.5.7's manual and help; it refuses
// both and writes nothing), so neither is listed. -D is left unlisted on purpose: its value is then
// read as one more file written, which asks about a file too many and hides none. All four programs
// measured on macOS, 2026-11-21.
const TO_DOS: Named = { ops: 'all', edits: true, valued: ['-c', '--convmode', '--display-enc'] }
const NAMED_WRITERS: Readonly<Record<string, Named>> = {
  sponge: { ops: 'all' },
  sort: { out: ['-o', '--output'], valued: ['-k', '-t', '-S', '-T', '--key', '--field-separator', '--buffer-size', '--temporary-directory', '--parallel', '--batch-size', '--compress-program', '--random-source', '--files0-from', '--sort'] },
  shuf: { out: ['-o', '--output'], valued: ['-n', '-i', '--head-count', '--input-range', '--random-source'] },
  iconv: { out: ['-o', '--output'], valued: ['-f', '-t', '--from-code', '--to-code'] },
  base64: { out: ['-o', '--output'], valued: ['-b', '-i', '-w', '--break', '--input', '--wrap'] },
  openssl: { out: ['-out'], words: true },
  uniq: { ops: 'second', valued: ['-f', '-s', '-w', '--skip-fields', '--skip-chars', '--check-chars'] },
  xxd: { ops: 'second', words: true, valued: ['-c', '-cols', '-g', '-groupsize', '-l', '-len', '-n', '-name', '-o', '-offset', '-s', '-seek', '-R'] },
  link: { ops: 'second' },
  dos2unix: TO_DOS,
  unix2dos: TO_DOS,
  mac2unix: TO_DOS,
  unix2mac: TO_DOS,
  sd: { ops: 2, edits: true, unless: ['-p', '--preview'], valued: ['-f', '--flags', '-n', '--max-replacements'] },
  yq: { ops: 1, edits: true, when: ['-i', '--inplace', '--in-place'], valued: ['-I', '--indent', '-o', '--output-format', '-p', '--input-format', '--arg', '--argjson', '--from-file', '--front-matter', '--expression'] },
}
// What one of them writes, as [file, whether it is rewritten in place], and whether it writes its
// operands at all, for one xargs hands them to.
const namedWrites = (args: string[], n: Named): { files: [string, boolean][]; takes: boolean } => {
  const valued = new Set([...(n.out ?? []), ...(n.valued ?? [])])
  const { ops, opts } = n.words ? operands(args, valued) : clustered(args, valued)
  const given = (names: readonly string[] | undefined) => (names ?? []).some(o => opts.has(o))
  if ((n.when && !given(n.when)) || given(n.unless)) return { files: [], takes: false }
  const files: [string, boolean][] = []
  for (const o of n.out ?? []) {
    const v = opts.get(o)
    if (typeof v === 'string' && v !== '' && v !== '-') files.push([v, false])
  }
  const mine = n.ops === 'all' ? ops : n.ops === 'second' ? ops.slice(1, 2) : typeof n.ops === 'number' ? ops.slice(n.ops) : []
  for (const f of mine) files.push([f, n.edits === true])
  return { files, takes: n.ops === 'all' || typeof n.ops === 'number' }
}

// plutil changes a file only for one of these verbs, and then in place unless -o names another (`-`
// is standard output). -convert and -create take a format and then every file; each other verb
// takes a key path and values, and its file is the last word. -extract in the raw form prints the
// value and changes nothing, where its other forms put the value in place of the whole file
// (measured on macOS, 2026-11-19; the only two past commands this reading first caught were raw).
// `takes` says it changes the files it is given as operands, for one xargs hands them to (#3323):
// every changing verb does, -convert with -e by putting a new file beside each, and none does once
// -o names the file written (measured through xargs on macOS 26.6.2, 2026-11-21).
const PLUTIL_CHANGES = ['-convert', '-create', '-replace', '-insert', '-remove', '-extract']
const plutilWrites = (args: string[]): { files: [string, boolean][]; takes: boolean } => {
  const verb = args.find(a => PLUTIL_CHANGES.includes(a))
  if (!verb || (verb === '-extract' && args[args.indexOf(verb) + 2] === 'raw')) return { files: [], takes: false }
  const { ops, opts } = operands(args, new Set(['-convert', '-create', '-o', '-e']))
  const out = opts.get('-o')
  if (typeof out === 'string') return { files: out === '-' || out === '' ? [] : [[out, false]], takes: false }
  if (verb === '-convert' || verb === '-create') return { files: ops.map((f): [string, boolean] => [f, true]), takes: true }
  const last = args[args.length - 1]
  return { files: last === undefined || last.startsWith('-') ? [] : [[last, true]], takes: true }
}

// gzip and its kin put a packed or an unpacked twin beside each file and take the file away, unless
// told to keep it (-k; zstd keeps unless given --rm) or to print, test or list, which change no
// file. Unpacking writes the name without its ending, which no word spells; a name with no known
// ending is given as it is. zstd's -o names its one output.
type Packer = { ending: string; unpacks?: true; keeps?: true }
const PACKERS: Readonly<Record<string, Packer>> = {
  gzip: { ending: '.gz' },
  gunzip: { ending: '.gz', unpacks: true },
  bzip2: { ending: '.bz2' },
  bunzip2: { ending: '.bz2', unpacks: true },
  xz: { ending: '.xz' },
  unxz: { ending: '.xz', unpacks: true },
  lzma: { ending: '.lzma' },
  unlzma: { ending: '.lzma', unpacks: true },
  zstd: { ending: '.zst', keeps: true },
  unzstd: { ending: '.zst', unpacks: true, keeps: true },
  compress: { ending: '.Z' },
  uncompress: { ending: '.Z', unpacks: true },
}
const PACKED_ENDING = /\.(?:gz|bz2|xz|lzma|zst|Z|z)$/
const packerRun = (args: string[], p: Packer): { writes: string[]; removes: string[]; changes: boolean } => {
  const { ops, opts } = clustered(args, new Set(['-S', '--suffix', '-o', '-T', '--threads', '-M', '--memlimit', '-D', '--files-from', '--files0-from']))
  const has = (...names: string[]) => names.some(n => opts.has(n))
  if (has('-c', '--stdout', '--to-stdout', '-t', '--test', '-l', '--list', '-h', '--help', '-V', '--version', '-L', '--license')) return { writes: [], removes: [], changes: false }
  const unpacks = p.unpacks === true || has('-d', '--decompress', '--uncompress')
  const keeps = has('-k', '--keep') || (p.keeps === true && !has('--rm'))
  const out = opts.get('-o')
  const writes = typeof out === 'string' && out !== '' ? [out] : ops.map(f => (unpacks ? f.replace(PACKED_ENDING, '') : `${f}${p.ending}`))
  return { writes, removes: keeps ? [] : ops, changes: true }
}

// What curl and wget save (#726): the files their options name, and a file saved under the
// address's own name, which a download into lasting memory by its remote name used to slip past.
// Each is read option by option in the order given: a short option alone (-o out), in a cluster
// (-sSLO, -sSo out) or with its value attached (-oout, -qO-), a long one with its value next or
// after = (--output out, --output=out); every other word is an address.
// `into` is the folder an unnamed download lands in, where the words name one.
type Download = { files: string[]; unnamed: { what: string; inputs: string[]; into?: string }[] }
type Grammar = { short: string; long: ReadonlySet<string> }
const options = (args: string[], g: Grammar, opt: (name: string, value: string | undefined) => void, address: (a: string) => void) => {
  for (let i = 0; i < args.length; i++) {
    const a = args[i] as string
    if (a === '--') {
      args.slice(i + 1).forEach(address)
      return
    }
    if (a.startsWith('--')) {
      const eq = a.indexOf('=')
      const name = eq > 0 ? a.slice(0, eq) : a
      opt(name, eq > 0 ? a.slice(eq + 1) : g.long.has(name) ? (args[++i] ?? '') : undefined)
    } else if (a.startsWith('-') && a !== '-') {
      for (let j = 1; j < a.length; j++) {
        const l = a[j] as string
        if (!g.short.includes(l)) {
          opt(l, undefined)
          continue
        }
        opt(l, j < a.length - 1 ? a.slice(j + 1) : (args[++i] ?? ''))
        break
      }
    } else address(a)
  }
}

// An address's path and query, its scheme, host and fragment taken off.
const addressParts = (url: string): { path: string; query: string } => {
  const whole = url.split('#')[0] as string
  const q = whole.indexOf('?')
  const rest = (q < 0 ? whole : whole.slice(0, q)).replace(/^[A-Za-z][A-Za-z0-9+.-]*:\/\//, '')
  const slash = rest.indexOf('/')
  return { path: slash < 0 ? '' : rest.slice(slash), query: q < 0 ? '' : whole.slice(q) }
}
const lastPart = (path: string) => path.slice(path.lastIndexOf('/') + 1)
const under = (dir: string | undefined, file: string) => (dir && !/^[/~$]/.test(file) ? `${dir.replace(/\/+$/, '')}/${file}` : file)

// curl's options that take a value (curl 8.7.1's --help all), so a value is never taken for an
// address. Each -o or -O is for the next address in turn; one left over goes to standard output
// unless --remote-name-all. A remote name is the address's last part, query and fragment off (as
// curl 8.7 saves it, measured 2026-10-04); an address with none saves nothing.
const CURL: Grammar = {
  short: 'EKCbcdDFPHhmoUQreXYytzTuAwx',
  long: new Set(['--cert', '--config', '--continue-at', '--cookie', '--cookie-jar', '--data', '--dump-header', '--form', '--ftp-port', '--header', '--help', '--max-time', '--output', '--proxy-user', '--quote', '--range', '--referer', '--request', '--speed-limit', '--speed-time', '--telnet-option', '--time-cond', '--upload-file', '--user', '--user-agent', '--write-out', '--proxy', '--preproxy', '--abstract-unix-socket', '--alt-svc', '--aws-sigv4', '--cacert', '--capath', '--cert-type', '--ciphers', '--connect-timeout', '--connect-to', '--create-file-mode', '--crlfile', '--curves', '--data-ascii', '--data-binary', '--data-raw', '--data-urlencode', '--delegation', '--dns-interface', '--dns-ipv4-addr', '--dns-ipv6-addr', '--dns-servers', '--doh-url', '--egd-file', '--engine', '--etag-compare', '--etag-save', '--expect100-timeout', '--form-string', '--ftp-account', '--ftp-alternative-to-user', '--ftp-method', '--ftp-ssl-ccc-mode', '--happy-eyeballs-timeout-ms', '--haproxy-clientip', '--hostpubmd5', '--hostpubsha256', '--hsts', '--interface', '--ipfs-gateway', '--json', '--keepalive-time', '--key', '--key-type', '--krb', '--libcurl', '--limit-rate', '--local-port', '--login-options', '--mail-auth', '--mail-from', '--mail-rcpt', '--max-filesize', '--max-redirs', '--netrc-file', '--noproxy', '--oauth2-bearer', '--output-dir', '--parallel-max', '--pass', '--pinnedpubkey', '--proto', '--proto-default', '--proto-redir', '--proxy-cacert', '--proxy-capath', '--proxy-cert', '--proxy-cert-type', '--proxy-ciphers', '--proxy-crlfile', '--proxy-header', '--proxy-key', '--proxy-key-type', '--proxy-pass', '--proxy-pinnedpubkey', '--proxy-service-name', '--proxy-tls13-ciphers', '--proxy-tlsauthtype', '--proxy-tlspassword', '--proxy-tlsuser', '--pubkey', '--random-file', '--rate', '--request-target', '--resolve', '--retry', '--retry-delay', '--retry-max-time', '--sasl-authzid', '--service-name', '--socks4', '--socks4a', '--socks5', '--socks5-gssapi-service', '--socks5-hostname', '--stderr', '--tftp-blksize', '--tls-max', '--tls13-ciphers', '--tlsauthtype', '--tlspassword', '--tlsuser', '--trace', '--trace-ascii', '--trace-config', '--unix-socket', '--url', '--url-query', '--variable']),
}
// The files curl writes beside its output, each named by its value ('-' is standard output).
const CURL_FILES = new Set(['c', '--cookie-jar', 'D', '--dump-header', '--trace', '--trace-ascii', '--etag-save', '--stderr', '--libcurl'])
const curlDownload = (args: string[]): Download => {
  const outputs: (string | null)[] = []
  const urls: string[] = []
  const files: string[] = []
  let all = false
  let serverNames = false
  let dir: string | undefined
  options(
    args,
    CURL,
    (name, value) => {
      if (name === 'O' || name === '--remote-name') outputs.push(null)
      else if (name === 'o' || name === '--output') outputs.push(value ?? '')
      else if (name === '--remote-name-all') all = true
      else if (name === 'J' || name === '--remote-header-name') serverNames = true
      else if (name === '--output-dir') dir = value
      else if (name === '--url' && value) urls.push(value)
      else if (CURL_FILES.has(name) && value && value !== '-') files.push(value)
    },
    a => urls.push(a),
  )
  let remote = false
  urls.forEach((url, n) => {
    const out = n < outputs.length ? outputs[n] : all ? null : undefined
    if (out === undefined) return
    if (out !== null) {
      if (out && out !== '-') files.push(under(dir, out))
      return
    }
    remote = true
    const name = lastPart(addressParts(url).path)
    if (name) files.push(under(dir, name))
  })
  return { files, unnamed: serverNames && remote ? [{ what: 'a curl download the server names', inputs: [], ...(dir ? { into: dir } : {}) }] : [] }
}

// wget's options that take a value (GNU wget 1.21's --help). A plain wget saves each address under
// its last part with its query (GNU wget keeps it), index.html for a folder, into the current
// folder or -P's. -O puts everything in its one file. Recursive and mirrored downloads, names the
// server gives and addresses read from a file are writes the words do not name. --spider only
// checks each address and saves nothing (no build's own reading, carried over in #712).
const WGET: Grammar = {
  short: 'oaiBetOTwQPlARDIXU',
  long: new Set(['--output-file', '--append-output', '--execute', '--config', '--input-file', '--base', '--bind-address', '--bind-dns-address', '--dns-servers', '--tries', '--output-document', '--backups', '--timeout', '--dns-timeout', '--connect-timeout', '--read-timeout', '--wait', '--waitretry', '--quota', '--limit-rate', '--prefer-family', '--user', '--password', '--local-encoding', '--remote-encoding', '--directory-prefix', '--cut-dirs', '--default-page', '--http-user', '--http-password', '--header', '--compression', '--max-redirect', '--proxy-user', '--proxy-password', '--referer', '--save-cookies', '--load-cookies', '--post-data', '--post-file', '--method', '--body-data', '--body-file', '--user-agent', '--secure-protocol', '--certificate', '--certificate-type', '--private-key', '--private-key-type', '--ca-certificate', '--ca-directory', '--crl-file', '--pinnedpubkey', '--random-file', '--egd-file', '--ciphers', '--hsts-file', '--warc-file', '--warc-header', '--warc-max-size', '--warc-tempdir', '--ftp-user', '--ftp-password', '--level', '--accept', '--reject', '--accept-regex', '--reject-regex', '--regex-type', '--domains', '--exclude-domains', '--follow-tags', '--ignore-tags', '--include-directories', '--exclude-directories', '--restrict-file-names', '--progress', '--report-speed', '--use-askpass']),
}
const WGET_FILES = new Set(['o', '--output-file', 'a', '--append-output', '--save-cookies'])
const WGET_MANY = new Set(['r', '--recursive', 'm', '--mirror', 'p', '--page-requisites', 'x', '--force-directories'])
const wgetDownload = (args: string[]): Download => {
  const urls: string[] = []
  const files: string[] = []
  const lists: string[] = []
  let document: string | undefined
  let prefix: string | undefined
  let many = false
  let serverNames = false
  let spider = false
  // wget's -nd, -nH, -np, -nc and -nv are two letters each, never a cluster.
  options(
    args.filter(a => !/^-n[A-Za-z]+$/.test(a)),
    WGET,
    (name, value) => {
      if (name === 'O' || name === '--output-document') document = value
      else if (name === 'P' || name === '--directory-prefix') prefix = value
      else if (name === 'i' || name === '--input-file') lists.push(value ?? '')
      else if (name === '--content-disposition') serverNames = true
      else if (name === '--spider') spider = true
      else if (WGET_MANY.has(name)) many = true
      else if (WGET_FILES.has(name) && value && value !== '-') files.push(value)
    },
    a => urls.push(a),
  )
  const unnamed: Download['unnamed'] = []
  const into = prefix ? { into: prefix } : {}
  if (spider) return { files, unnamed }
  if (lists.length) unnamed.push({ what: 'a wget download of the addresses in a file', inputs: lists.filter(l => l && l !== '-'), ...into })
  if (document !== undefined) {
    if (document && document !== '-') files.push(document)
  } else if (many) unnamed.push({ what: 'a wget download of many files', inputs: [], ...into })
  else {
    for (const url of urls) {
      const { path, query } = addressParts(url)
      files.push(under(prefix, `${lastPart(path) || 'index.html'}${query}`))
    }
    if (serverNames && urls.length) unnamed.push({ what: 'a wget download the server names', inputs: [], ...into })
  }
  return { files, unnamed }
}

// The options that take a value, per command whose destination is its last operand, so a value is
// never taken for the destination (install -m 644, rsync --exclude .git, ditto --arch arm64).
const VALUED: Record<string, ReadonlySet<string>> = {
  cp: new Set(['-t', '-S', '--target-directory', '--suffix']),
  mv: new Set(['-t', '-S', '--target-directory', '--suffix']),
  ln: new Set(['-t', '-S', '--target-directory', '--suffix']),
  install: new Set(['-t', '-m', '-o', '-g', '-S', '-B', '-f', '-M', '--target-directory', '--mode', '--owner', '--group', '--suffix']),
  ditto: new Set(['--arch', '--bom']),
  rsync: new Set(['-e', '-f', '-T', '-B', '--rsh', '--exclude', '--include', '--filter', '--files-from', '--exclude-from', '--include-from', '--chmod', '--log-file', '--rsync-path', '--port', '--temp-dir', '--backup-dir', '--suffix', '--compare-dest', '--link-dest', '--copy-dest', '--block-size', '--bwlimit', '--timeout', '--max-size', '--min-size', '--partial-dir']),
}

// The text of each here-string on standard input (`<<< text`, `<<<text`, `0<<< text`), as the words
// give it, with a written `\n` read as a line end so a dollar quoted script reads line by line. One
// on another descriptor is not what the program reads as its input. splitInputs below drops the
// same words from a command's operands.
const hereStrings = (words: string[]): string[] => {
  const out: string[] = []
  for (let i = 0; i < words.length; i++) {
    const m = /^(\d*)<<<([\s\S]*)$/.exec(words[i] as string)
    if (!m) continue
    const text = m[2] !== '' ? m[2] : words[++i]
    if (text !== undefined && (m[1] === '' || m[1] === '0')) out.push(text.replace(/\\n/g, '\n'))
  }
  return out
}

// A destination on another machine (host:path, user@host:path) is no file here.
const isRemote = (w: string) => /^[^/]*:/.test(w) && !w.startsWith('/')

// Input words: `<` and the file after it, `<file`, a heredoc's `<<EOF` (or `<<` and its delimiter
// as the next word, #698), a here-string's `<<<` and its text, each with any descriptor number
// before it. Taken out of a command's words, so its operands are what is left. `comparing` is the
// place of each `<` that compares two strings inside a `[[ ]]` test (#3415): a word of the test,
// with the word after it, and no input.
const splitInputs = (words: string[], comparing?: ReadonlySet<number>): { rest: string[]; files: string[] } => {
  const rest: string[] = []
  const files: string[] = []
  for (let i = 0; i < words.length; i++) {
    const w = words[i] as string
    if (comparing?.has(i)) rest.push(w)
    else if (/^\d*<<<$/.test(w)) i++
    else if (/^\d*<<</.test(w)) continue
    else if (/^\d*<</.test(w)) {
      if (/^\d*<<-?$/.test(w)) i++
    } else if (/^\d*<$/.test(w)) {
      if (words[i + 1] !== undefined) files.push(words[++i] as string)
    } else if (/^\d*</.test(w) && !w.startsWith('<(')) files.push(w.replace(/^\d*</, ''))
    else rest.push(w)
  }
  return { rest, files }
}

// #3323: a program on none of the reader's lists, handed a word that spells a path, is read as
// writing that file (Dan, 2026-11-21, picker answer "Turn it round, with the list (Recommended)").
// Before, such a program was read as writing nothing, so the next writer nobody had listed was
// exempt from every guard (L96). The programs below are the exemption: the ones that only read, each
// signed off by Dan by name, thirteen with that answer, nineteen with "Add them now" the same day,
// and `[[` on 2026-12-06 (#3602). NOTHING IS ADDED HERE WITHOUT HIS SIGN OFF: no name, no pattern,
// no rule that reads some other program as harmless. docs/mods-design.md ("The programs that only
// read") holds the same list with his words, and tests/test-read-only-programs.sh fails when the
// two differ or a name has no reason.
//
// `why` is why it only reads, checked against this Mac's own manual page or help text on
// 2026-11-21: what it sends anywhere goes to standard output, and a redirect is read as the write
// it is. `writes` is each form of it that does write a file or run a program, which is read as any
// program not listed here is: `when` finds the form in its words, `form` and `does` say it.
// `rg --pre` and `file -C` are the two Dan was told of. The other three were found in that check and
// are read the stricter way, which narrows what he approved and never widens it.
type ReadOnly = { why: string; writes?: readonly { form: string; does: string; when: (args: readonly string[]) => boolean }[] }
const hasOption = (...names: string[]) => (args: readonly string[]) => args.some(a => names.some(n => a === n || a.startsWith(`${n}=`)))
export const READ_ONLY: Readonly<Record<string, ReadOnly>> = {
  grep: { why: 'prints the lines that match; no option of it writes a file' },
  cat: { why: 'prints the files it is given' },
  wc: { why: 'prints counts of lines, words and bytes' },
  cmp: { why: 'compares two files and prints where they differ' },
  rg: {
    why: 'prints matches; its replace option changes only what is printed',
    // The whole name, alone or joined to its value with =, is every spelling: ripgrep 14.1.1 refuses
    // a shortened long option ("unrecognized flag --pr", measured 2026-11-22) and runs nothing.
    writes: [
      { form: '--pre', does: 'runs a program on each file', when: hasOption('--pre') },
      { form: '--hostname-bin', does: 'runs a program', when: hasOption('--hostname-bin') },
    ],
  },
  diff: { why: 'prints the difference between files; it has no output file option' },
  tail: { why: 'prints the end of a file' },
  ls: { why: 'lists names and details' },
  head: { why: 'prints the start of a file' },
  cksum: { why: 'prints a checksum' },
  '[': { why: "the shell's test: answers a question about a file with its exit code" },
  // Signed off by Dan on 2026-12-06 (#3602), picker answer "Add [[ to the read only list and free
  // disk full; leave the other two held". A redirect after its closing `]]` and a command it runs
  // to get one of its words are each still read as what they are.
  '[[': { why: "the shell's own test written with two brackets: answers with its exit code" },
  stat: { why: "prints a file's details" },
  echo: { why: 'prints its words and opens no file at all' },
  cut: { why: 'prints chosen columns or characters' },
  df: { why: 'prints free disk space' },
  du: { why: 'prints sizes' },
  shasum: { why: 'prints a checksum; its check mode also only reads' },
  jq: { why: 'prints what it selects from JSON; it has no in place option and runs no program' },
  pgrep: { why: 'lists processes; its pid file option reads that file' },
  file: {
    why: 'prints what kind of file something is',
    // -C in any cluster of short options: one written after a letter that takes a value (-mC) is
    // read as the flag too, the side that holds. And --compile in any start of it: file takes each
    // start that names no other option (file 5.41, measured 2026-11-22: --co and every longer one
    // compile). --c, which it refuses as ambiguous, is read as the form too. These are the words
    // scope modes' own judge of file uses (refusals.ts), and each suite holds the same starts.
    writes: [{ form: '-C', does: 'compiles a magic file', when: args => args.some(a => /^-[A-Za-z0-9]*C/.test(a) || (a.length >= 3 && '--compile'.startsWith(a))) }],
  },
  strings: { why: 'prints the text inside a file' },
  tr: { why: 'translates standard input to standard output' },
  comm: { why: 'prints the lines two files share or do not' },
  paste: { why: 'prints the lines of the files it is given side by side' },
  test: { why: 'the same program as [: answers with its exit code' },
  lsof: {
    why: 'prints which files are open',
    // This Mac's lsof 4.91 is built without the device cache, and its manual still documents -D,
    // which builds or updates a cache file wherever it is built in. -D in any cluster of short
    // options: lsof answers `-nD b` and `-nDb` as it answers `-D b` ("unsupported option: -D",
    // measured 2026-11-22). A D inside a value written against its option's letter (-cDock) is read
    // as the form too, the side that holds. +D, which only searches a folder, is not.
    writes: [{ form: '-D', does: 'builds or updates its device cache file', when: args => args.some(a => /^-[A-Za-z0-9]*D/.test(a)) }],
  },
  mdls: {
    why: "prints a file's Spotlight attributes",
    // Not in its manual page; its own usage text lists it: "-plist -p : output attributes in XML
    // format to file". mdls takes any start of plist, after one dash or two, and the file joined to
    // it with = (macOS 26.6.2, measured 2026-11-22: -pl, --p and -plist=out each wrote the file).
    writes: [{ form: '-plist', does: 'writes the file it names', when: args => args.some(a => /^--?(p|pl|pli|plis|plist)(=.*)?$/.test(a)) }],
  },
  which: { why: 'prints where a command is' },
  readlink: { why: 'prints what a link points to' },
  mdfind: { why: 'prints the files Spotlight finds' },
  pdfinfo: { why: "prints a PDF's details; it has no output file option" },
  ps: { why: 'lists processes' },
}
/** What a run of a program on none of the reader's lists is called (#3323). */
export const NOT_KNOWN = 'a program the write reader does not know'
// The few of them a refusal names, each checked to be on the list where the reader loads.
const READ_EXAMPLES = ['cat', 'grep', 'head', 'tail', 'wc', 'diff'].filter(n => Object.prototype.hasOwnProperty.call(READ_ONLY, n)).join(', ')
// The names the reader reads by a rule that is not one of its tables, where a name reaching the end
// of its dispatch would be taken for a program it does not know: printf (its -v sets a variable, and
// it prints), npx (the tool it runs is read as a run; its -c command line is not read, #1682), and
// the words that run text (eval, source, a trap, an alias), read by `pipeline`. These are the names
// the count Dan decided on took as known (87 names read out of this file on 2026-11-21);
// tests/test-read-only-programs.sh fails when a name this file compares against is read as unknown.
const READ_BY_RULE: ReadonlySet<string> = new Set(['printf', 'npx', ...RUNS_TEXT, ...RUNS_TEXT_LATER])

// The one list of runners (#4332): every program, shell word and wrapper this reader knows that
// starts code whose writes it cannot see, each read as a run whose writes are not known, as `./gen.sh`
// is: handed every word after it that may name a file (`runs`), and a command whose changes the reader
// cannot all give. A runner's code is never read here, so no entry may say what it writes; a program
// that only reads belongs on READ_ONLY, which only Dan adds to. A versioned interpreter (python3.12,
// node20) is the runner its name starts with (runnerOf).
//   a script file          an interpreter or shell given a file to run (`python3 gen.py`)
//   a sourced script file  the shell itself running a file (`. ./gen.sh`, `source gen.sh`)
//   a module               python's -m, whatever the module (Dan, #4332: "Every module")
//   a program file         awk's or sed's -f, a program in a file this reader cannot read
//   a tool                 a tool run through npx, bunx or pnpm, or by deno, its own code unread
//   inline code            code given on the command line that no judge in code.ts reads (deno eval)
//   a test runner          the test files it finds under what it is handed, keyed by the name its run
//                          is given (`script`: vitest, pytest, bun test), and typed as its own program
//                          (`pytest tests/`) or run by pnpm by that name. Its run is handed every word,
//                          as a module's is (Dan, #4332: "Include them now"), and carries `tests`, the
//                          words it changes by its own flags (#2823), read from `flags` here
//   text                   text the shell runs now or later, read as commands where it can be
//   the command after it   a wrapper: commands.ts reads the command it runs as that command. builtin
//                          is the one it leaves in place: it looks past builtin only to a word that
//                          runs text (eval, source, a trap, an alias), and this file leaves builtin
//                          off the front of a command's words, so the shell word after it is read
// tests/test-runners-listed.sh fails when a runner named in program.ts, commands.ts or the tables
// above is missing here, and when an example, handed a file or nothing, is read as only reading. A program no
// list here names is read as one the reader does not know (#3323), which also hands on its words.
type Starts = 'a script file' | 'a sourced script file' | 'a module' | 'a program file' | 'a tool' | 'inline code' | 'a test runner' | 'text' | 'the command after it'
// A test runner's flags (#2823), from each runner's own documentation, in every spelling its parser
// takes (jest's and vitest's read --update-snapshot as --updateSnapshot): `edits`, a flag that makes it
// rewrite what it is handed (vitest -u); `outputs`, an option whose value is a file it writes;
// `within`, an output option whose value holds its file after a prefix (pytest's --cov-report=xml:c.xml),
// and gives none where the prefix is missing (--cov-report=html).
type Flags = { edits: ReadonlySet<string>; outputs: ReadonlySet<string>; within?: ReadonlyMap<string, RegExp> }
// `more` holds further examples, each read by the same checks as `example`: a tool whose own flags say
// when it edits (TOOL_EDITS) is a run handed nothing only with an edit flag, so each is shown here.
type Runner = { starts: readonly Starts[]; example: string; more?: readonly string[]; why: string; flags?: Flags }
const shellRunner = (name: string): Runner => ({ starts: ['a script file'], example: `${name} gen.sh`, why: `${name} runs the script file it is given; its -c text is read as the commands it runs` })
const wrapper = (example: string, why: string): Runner => ({ starts: ['the command after it'], example, why })
const testRun = (example: string, why: string, edits: readonly string[], outputs: readonly string[], within: Readonly<Record<string, RegExp>> = {}): Runner => ({ starts: ['a test runner'], example, why, flags: { edits: new Set(edits), outputs: new Set([...outputs, ...Object.keys(within)]), within: new Map(Object.entries(within)) } })
export const RUNNERS: Readonly<Record<string, Runner>> = {
  sh: shellRunner('sh'),
  bash: shellRunner('bash'),
  zsh: shellRunner('zsh'),
  dash: shellRunner('dash'),
  ksh: shellRunner('ksh'),
  source: { starts: ['a sourced script file'], example: 'source gen.sh', why: 'the shell itself runs every command of the file it is given' },
  '.': { starts: ['a sourced script file'], example: '. ./gen.sh', why: 'the shell itself runs every command of the file it is given, as source does' },
  python: { starts: ['a script file', 'a module'], example: 'python3 -m pytest', why: 'python runs a script file, or with -m any module, whose code is not read here' },
  node: { starts: ['a script file'], example: 'node gen.js', why: 'node runs a script file; with --test it is the test runner node --test' },
  nodejs: { starts: ['a script file'], example: 'nodejs gen.js', why: 'the name some systems give node, run the same way' },
  bun: { starts: ['a script file'], example: 'bun gen.ts', why: 'bun runs a script file; with test it is the test runner bun test' },
  vitest: testRun('npx vitest run', 'vitest runs each test file it finds under what it is handed; with -u it rewrites their snapshots', ['-u', '--update'], ['--outputFile', '--output-file', '--coverage.reportsDirectory']),
  jest: testRun('npx jest', 'jest runs each test file it finds under what it is handed; with -u it rewrites their snapshots, with --init writes its config', ['-u', '--updateSnapshot', '--update-snapshot', '--init'], ['--outputFile', '--output-file', '--coverageDirectory', '--coverage-directory', '--cacheDirectory', '--cache-directory']),
  // pytest-cov's --cov-report=<kind>:<file> names its file after the kind, and -o cache_dir=<folder>
  // moves pytest's own cache there.
  pytest: testRun('python3 -m pytest', 'pytest runs each test file it finds under what it is handed; a snapshot plugin\'s flag rewrites them', ['--snapshot-update', '--force-regen', '--regen-all', '--inline-snapshot'], ['--basetemp', '--junitxml', '--junit-xml', '--log-file', '--resultlog', '--result-log', '--report-log', '--html', '--json-report-file'], { '--cov-report': /^[\w-]+:(.+)$/, '-o': /^cache_dir=(.+)$/, '--override-ini': /^cache_dir=(.+)$/ }),
  unittest: testRun('python3 -m unittest', 'unittest runs the tests in each file or module it is handed', [], []),
  'bun test': testRun('bun test', 'bun\'s test runner runs each test file it finds under what it is handed; with -u it rewrites their snapshots', ['-u', '--update-snapshots'], ['--coverage-dir', '--reporter-outfile']),
  // --test-update-snapshots writes a separate <test>.snapshot file, never a test it is handed.
  'node --test': testRun('node --test', 'node\'s test runner runs each test file it is handed, or finds under a folder', [], ['--test-reporter-destination']),
  // Its --coverage=<folder> writes a folder of its own, never a test it is handed.
  'deno test': testRun('deno test', 'deno\'s test runner runs each test file it finds under what it is handed; with -u or --update after -- it rewrites their snapshots', ['-u', '--update'], ['--junit-path']),
  deno: { starts: ['a script file', 'a tool', 'inline code'], example: 'deno run gen.ts', why: 'deno runs a script file (run, serve, or the file alone), its eval code, which no judge here reads, and its other commands (fmt, task) run code or change files as they see fit' },
  bunx: { starts: ['a tool'], example: 'bunx tsx gen.ts', more: ['bunx eslint --fix'], why:'bunx runs a package\'s tool, as npx does, whose code is not read here' },
  pnpm: { starts: ['a tool'], example: 'pnpm exec tsx gen.ts', more: ['pnpm exec eslint --fix', 'pnpm dlx prettier --write'], why:'pnpm runs a package\'s tool with exec or dlx, or a test runner by its name (pnpm vitest); its other commands are read as a program the reader does not know' },
  ruby: { starts: ['a script file'], example: 'ruby gen.rb', why: 'ruby runs the script file it is given' },
  perl: { starts: ['a script file'], example: 'perl gen.pl', why: 'perl runs the script file it is given' },
  osascript: { starts: ['a script file'], example: 'osascript gen.scpt', why: 'osascript runs the AppleScript or JavaScript file it is given' },
  awk: { starts: ['a program file'], example: 'awk -f gen.awk', why: 'an awk program can write any file (print > file) and run a program (system); with -f it is in a file' },
  gawk: { starts: ['a program file'], example: 'gawk -f gen.awk', why: 'GNU awk, whose program file can write and run as awk can' },
  mawk: { starts: ['a program file'], example: 'mawk -f gen.awk', why: 'another awk, whose program file can write and run as awk can' },
  nawk: { starts: ['a program file'], example: 'nawk -f gen.awk', why: 'another awk, whose program file can write and run as awk can' },
  sed: { starts: ['a program file'], example: 'sed -f fix.sed', why: 'a sed program can write a file (its w command); with -f it is in a file' },
  gsed: { starts: ['a program file'], example: 'gsed -f fix.sed', why: 'GNU sed, whose program file can also run a command (its e command)' },
  npx: { starts: ['a tool'], example: 'npx tsx gen.ts', more: ['npx eslint --fix', 'npx eslint --init', 'npx prettier --write', 'npx prettier -w'], why:'npx runs a package\'s tool, whose code is not read here' },
  // Quoted: the Slack drafts gate reads a bare eval in code as code that runs, and would refuse every
  // script that imports this file.
  'eval': { starts: ['text'], example: 'eval "$STEP"', why: 'runs its words as a command line, read as one where they can be and marked unread where not' },
  trap: { starts: ['text'], example: 'trap "$STEP" EXIT', why: 'runs its text when the shell gets the signal, read as commands where it can be' },
  alias: { starts: ['text'], example: 'alias gen=./gen.sh', why: 'gives a name text the shell runs in its place later, which cannot be read here' },
  builtin: wrapper('builtin source gen.sh', 'runs the shell word after it, which is read as itself'),
  sudo: wrapper('sudo ./gen.sh', 'runs the command after it as another user'),
  doas: wrapper('doas ./gen.sh', 'runs the command after it as another user'),
  env: wrapper('env ./gen.sh', 'runs the command after it with the settings it is given'),
  command: wrapper('command ./gen.sh', 'runs the command after it, past any function of that name; with -v or -V it only prints'),
  exec: wrapper('exec ./gen.sh', 'runs the command after it in place of the shell'),
  nohup: wrapper('nohup ./gen.sh', 'runs the command after it, kept going after the terminal closes'),
  time: wrapper('time ./gen.sh', 'runs the command after it and prints how long it took'),
  nice: wrapper('nice -n 5 ./gen.sh', 'runs the command after it at another priority'),
  timeout: wrapper('timeout 60 ./gen.sh', 'runs the command after it, stopped after the time it is given'),
  gtimeout: wrapper('gtimeout 60 ./gen.sh', 'GNU timeout, under the name Homebrew gives it'),
  stdbuf: wrapper('stdbuf -oL ./gen.sh', 'runs the command after it with its output buffered another way'),
  xargs: wrapper('xargs ./gen.sh', 'runs the command after it, handed the words of its input'),
  caffeinate: wrapper('caffeinate -i ./gen.sh', 'runs the command after it, keeping the Mac awake'),
  setsid: wrapper('setsid ./gen.sh', 'runs the command after it in a session of its own'),
  flock: wrapper('flock gen.lock ./gen.sh', 'runs the command after it holding the lock file it names'),
  ionice: wrapper('ionice -c3 ./gen.sh', 'runs the command after it at another disk priority'),
  arch: wrapper('arch -arm64 ./gen.sh', 'runs the command after it as the architecture it names'),
  rtk: wrapper('rtk ./gen.sh', 'runs the command after it, its output made shorter'),
}
/** The runner a command's program is, a versioned interpreter's by the name it starts with. */
const runnerOf = (word: string | undefined): Runner | undefined => {
  const name = baseOf(word ?? '')
  return own(RUNNERS, name) ?? own(RUNNERS, name.replace(/\d+(?:\.\d+)*$/, ''))
}
/** Whether a command's program is a runner that starts code this way. */
const startsAs = (word: string | undefined, how: Starts) => runnerOf(word)?.starts.includes(how) === true
/** Whether a word names a test runner that is a program of its own (pytest, vitest), never `bun test`. */
const isTestRunner = (word: string) => !word.includes(' ') && own(RUNNERS, toolName(word))?.starts.includes('a test runner') === true

// The script file `.` or `source` runs, past a `--`: the first word that is no option. bash 5.3's -p
// takes a folder to look in as the next word. Standard input is read by commands.ts as the commands
// it holds (SOURCE_UNREAD), so a device is no file here.
const sourcedScript = (rest: readonly string[]): number | undefined => {
  for (let i = 0; i < rest.length; i++) {
    const a = rest[i] as string
    if (a === '--') return rest[i + 1] === undefined || isDevice(rest[i + 1] as string) ? undefined : i + 1
    if (a === '-p') i++
    else if (!a.startsWith('-')) return isDevice(a) ? undefined : i
  }
  return undefined
}

// What deno runs (#4332), by its first word that is no option: inline code with eval, which no judge
// in code.ts reads, so it is a tool `deno eval` handed the words after the code (Deno.args); a script
// file with run or serve (the next word that is no option), or named alone; anything else (test,
// fmt, task, bench, x) a tool of deno's, handed the words after it. An option of deno's taking its
// value as the next word (-c deno.json) may be taken for the script, which hands on the script too:
// the side that claims more. deno with no word but its options (--version) runs nothing.
const denoRunOf = (args: readonly string[]): { file: number } | { tool: string; args: number } | undefined => {
  const word = (from: number) => {
    for (let i = from; i < args.length; i++) if (!(args[i] as string).startsWith('-')) return i
    return undefined
  }
  const sub = word(1)
  if (sub === undefined) return undefined
  if (args[sub] === 'eval') {
    const code = word(sub + 1)
    return { tool: 'deno eval', args: code === undefined ? args.length : code + 1 }
  }
  const s = args[sub] as string
  if (s === 'run' || s === 'serve') {
    const file = word(sub + 1)
    return file === undefined ? { tool: `deno ${s}`, args: sub + 1 } : { file }
  }
  if (SCRIPT_NAME.test(s) || s.includes('/')) return { file: sub }
  return { tool: `deno ${s}`, args: sub + 1 }
}

// The word naming an awk or sed program file, the last when there are several (`-f a.awk`,
// `-fa.awk`, `--file=a.awk`): the files it reads follow it. -1 where none spells it.
const namingAt = (args: readonly string[], file: string): number => {
  for (let i = args.length - 1; i > 0; i--) {
    const a = args[i] as string
    if (a === file || (a.startsWith('-') && a.endsWith(file))) return i
  }
  return -1
}
// An awk operand that sets a variable (`n=1`) rather than naming a file it reads.
const AWK_ASSIGNS = /^[A-Za-z_][A-Za-z0-9_]*=/

// #3323 (Dan, 2026-11-21, picker answer "Yes, in the same change (Recommended)"): unpacking an
// archive is a write into the folder it unpacks into, and a member named on the command line is a
// write of that file. Read for tar (bsdtar and gtar too) extracting, unzip unpacking and cpio -i;
// any other form of the three (tar -t or -c, unzip -l, -t, -p, -c, -z, -v or -Z, cpio -o or -p, cpio
// -it) is no unpack, and is read as any program not on the list above is. `folder` is the folder
// named (tar -C, unzip -d), undefined where none is, so it unpacks where it runs; `archive` the file
// read, undefined on standard input; `members` the names it is told to unpack.
// What is not read: a member renamed on its way out (tar --strip-components, -s, --transform) is
// named where the archive holds it; tar -O and unzip's modes that only print are caught for unzip
// and not for tar, which reads as a write that is none (the side that holds).
type Unpack = { program: string; folders: string[]; archive?: string; members: string[] }
// tar's short options that take a value: in old style (`tar xzfC a.tgz dir`) each takes the next
// word in turn; after a dash the rest of the cluster is the value, or the next word.
const TAR_VALUED = 'bCfIsTX'
const TAR_LONG_VALUED = new Set(['--strip-components', '--exclude', '--include', '--files-from', '--exclude-from', '--newer', '--newer-mtime', '--newer-than', '--options', '--format', '--use-compress-program', '--transform', '--uid', '--gid', '--uname', '--gname', '--owner', '--group', '--blocking-factor'])
const tarUnpack = (program: string, args: readonly string[]): Unpack | undefined => {
  let mode = ''
  const folders: string[] = []
  let archive: string | undefined
  const members: string[] = []
  const short = (letter: string, value: string | undefined) => {
    if (letter === 'C' && value !== undefined) folders.push(value)
    if (letter === 'f') archive = value
  }
  let i = 0
  const first = args[0]
  if (first !== undefined && /^[A-Za-z]+$/.test(first)) {
    i = 1
    for (const letter of first) {
      if ('xtcru'.includes(letter)) mode += letter
      if (TAR_VALUED.includes(letter)) short(letter, args[i++])
    }
  }
  for (; i < args.length; i++) {
    const a = args[i] as string
    if (a === '--') {
      members.push(...args.slice(i + 1))
      break
    }
    if (a.startsWith('--')) {
      const eq = a.indexOf('=')
      const name = eq > 0 ? a.slice(0, eq) : a
      const value = () => (eq > 0 ? a.slice(eq + 1) : args[++i])
      if (name === '--extract' || name === '--get') mode += 'x'
      else if (name === '--list') mode += 't'
      else if (name === '--create' || name === '--append' || name === '--update') mode += 'c'
      else if (name === '--directory' || name === '--cd') short('C', value())
      else if (name === '--file') short('f', value())
      else if (TAR_LONG_VALUED.has(name) && eq < 0) i++
    } else if (a.startsWith('-') && a !== '-') {
      for (let k = 1; k < a.length; k++) {
        const letter = a[k] as string
        if ('xtcru'.includes(letter)) mode += letter
        if (TAR_VALUED.includes(letter)) {
          short(letter, a.length > k + 1 ? a.slice(k + 1) : args[++i])
          break
        }
      }
    } else members.push(a)
  }
  if (!mode.includes('x') || /[tcru]/.test(mode)) return undefined
  return { program, folders, ...(archive !== undefined && archive !== '-' ? { archive } : {}), members }
}
const unzipUnpack = (args: readonly string[]): Unpack | undefined => {
  const folders: string[] = []
  const ops: string[] = []
  let excluding = false
  for (let i = 0; i < args.length; i++) {
    const a = args[i] as string
    if (a === '-d') {
      const d = args[++i]
      if (d !== undefined) folders.push(d)
      excluding = false
    } else if (a === '-x') excluding = true
    else if (a === '-P' || a === '-O' || a === '-I') i++
    // -d with its folder attached (`-dapp`).
    else if (a.startsWith('-d')) folders.push(a.slice(2))
    else if (a.startsWith('-') && a !== '-') {
      // A mode that unpacks nothing: list, test, print to standard output, the comment, zipinfo.
      if (/[ltpczvZ]/.test(a.slice(1))) return undefined
    } else if (!excluding) ops.push(a)
  }
  if (!ops.length) return undefined
  return { program: 'unzip', folders: folders.slice(-1), archive: ops[0] as string, members: ops.slice(1) }
}
const CPIO_VALUED = 'IFEHCRDOM'
const cpioUnpack = (args: readonly string[]): Unpack | undefined => {
  let mode = ''
  let archive: string | undefined
  const folders: string[] = []
  const members: string[] = []
  const short = (letter: string, value: string | undefined) => {
    if (letter === 'I' || letter === 'F') archive = value
    if (letter === 'D' && value !== undefined) folders.push(value)
  }
  for (let i = 0; i < args.length; i++) {
    const a = args[i] as string
    if (a.startsWith('--')) {
      const eq = a.indexOf('=')
      const name = eq > 0 ? a.slice(0, eq) : a
      const value = () => (eq > 0 ? a.slice(eq + 1) : args[++i])
      if (name === '--extract') mode += 'i'
      else if (name === '--list') mode += 't'
      else if (name === '--create') mode += 'o'
      else if (name === '--pass-through') mode += 'p'
      else if (name === '--file') short('F', value())
      else if (name === '--directory') short('D', value())
      else if (['--format', '--owner', '--pattern-file', '--block-size', '--io-size', '--rsh-command'].includes(name) && eq < 0) i++
    } else if (a.startsWith('-') && a !== '-') {
      for (let k = 1; k < a.length; k++) {
        const letter = a[k] as string
        if ('itop'.includes(letter)) mode += letter
        if (CPIO_VALUED.includes(letter)) {
          short(letter, a.length > k + 1 ? a.slice(k + 1) : args[++i])
          break
        }
      }
    } else members.push(a)
  }
  if (!mode.includes('i') || /[top]/.test(mode)) return undefined
  return { program: 'cpio', folders, ...(archive !== undefined && archive !== '-' ? { archive } : {}), members }
}
const unpackOf = (name: string, args: readonly string[]): Unpack | undefined =>
  name === 'tar' || name === 'bsdtar' || name === 'gtar' ? tarUnpack('tar', args) : name === 'unzip' ? unzipUnpack(args) : name === 'cpio' ? cpioUnpack(args) : undefined

// The commands that change files by their operands, so one xargs gives its operands to changes
// files no word names (#730). An editor that edits in place only with its flag is told apart where
// it is read.
const OPERAND_WRITERS = new Set(['tee', 'cp', 'mv', 'ln', 'install', 'ditto', 'rsync', 'rm', 'unlink', 'rmdir', 'touch', 'mkdir', 'truncate', 'shred', 'chmod', 'chown', 'chgrp', 'patch'])
// Each changer's options that take the next word as a value, so a value is never taken for a file.
const CHANGERS: Record<string, { does: ModKitChange['does']; valued: ReadonlySet<string> }> = {
  rm: { does: 'remove', valued: new Set() },
  unlink: { does: 'remove', valued: new Set() },
  rmdir: { does: 'remove', valued: new Set() },
  touch: { does: 'touch', valued: new Set(['-t', '-r', '-d', '-A', '--reference', '--date']) },
  mkdir: { does: 'folder', valued: new Set(['-m', '--mode']) },
  truncate: { does: 'truncate', valued: new Set(['-s', '-r', '--size', '--reference']) },
  shred: { does: 'truncate', valued: new Set(['-n', '-s', '--iterations', '--size', '--random-source']) },
  chmod: { does: 'mode', valued: new Set() },
  chown: { does: 'mode', valued: new Set() },
  chgrp: { does: 'mode', valued: new Set() },
}
const FIND_FILE_ACTIONS = new Set(['-fprint', '-fprint0', '-fprintf', '-fls'])
// The tests and options of find that only narrow which entries an action reaches, or change nothing
// about which (#2924's sighting, 2026-11-13): each taking a value, and each taking none.
const FIND_NARROWS_VALUED = new Set(['-type', '-xtype', '-maxdepth', '-mindepth', '-mtime', '-mmin', '-atime', '-amin', '-ctime', '-cmin', '-newer', '-size', '-user', '-group', '-uid', '-gid', '-perm', '-links', '-inum'])
const FIND_NARROWS = new Set(['-a', '-and', '-empty', '-depth', '-xdev', '-mount', '-print', '-print0'])
/**
 * The -name and -iname patterns a find -delete is limited to: the entries it takes away are those
 * whose name matches every one. Read from the expression before that -delete; undefined where it
 * holds no such pattern, or anything that may widen it (-o, !, -not, a bracket, -path, -regex,
 * another action) or a pattern a variable or a command's output fills in.
 */
const findNames = (expr: readonly string[]): string[] | undefined => {
  const names: string[] = []
  for (let i = 0; i < expr.length; i++) {
    const a = expr[i] as string
    if (a === '-name' || a === '-iname') {
      const p = expr[++i]
      if (p === undefined || /[$`]/.test(p)) return undefined
      names.push(p)
    } else if (FIND_NARROWS_VALUED.has(a)) i++
    else if (!FIND_NARROWS.has(a)) return undefined
  }
  return names.length ? names : undefined
}

// A command run as a script file by its own name (#1586): one whose name ends in a script language's
// extension (make-settled.py, /Users/<name>/bin/gen.sh), or one named by a path from the folder it is in
// (./tools/fix). A system program named by its whole path (/usr/bin/grep) is neither.
const SCRIPT_NAME = /\.(?:py|sh|bash|zsh|js|mjs|cjs|ts|mts|cts|rb|pl)$/
const runsDirectly = (w: string | undefined) => w !== undefined && (SCRIPT_NAME.test(w) || /^\.\.?\//.test(w))
// An address (https://x.dev/page.html) is no file here.
const isAddress = (w: string) => /^[A-Za-z][A-Za-z0-9+.-]*:\/\//.test(w)
// The options of a known tool, run through npx or as a python module, that take the next word as a
// value it only reads (#1726), so that word is no file the run writes. Measured over this Mac's
// 103,099 distinct Bash commands on 2026-10-25: tsc -p 60 times, http.server --bind 17, prettier
// --stdin-filepath 4, vitest --config 3, pytest -n 3 and -p 2, ruff --config 1. Where the tool's own
// help could be read here (python3.14's http.server and unittest, pytest 8), its other options of
// that kind are added from it; for tsc, vitest, prettier, eslint and ruff, which are not installed on
// this Mac, only the measured option and its other spelling. An option whose value the tool writes
// (tsc --outDir, eslint -o, pytest --basetemp) is never listed, so its value is still handed on. A
// script file's own options are not known, and on this Mac they carry the files it writes (--out,
// --out-html, --out-tsv, --log, --results-dir), so none is skipped for a script. node --test's run
// starts at node's own options (testRunner), so those that take a module to load, a name or a number
// are listed, from `node --help` (v26).
const TOOL_READS: ReadonlyMap<string, ReadonlySet<string>> = new Map(Object.entries({
  'node --test': new Set(['--import', '-r', '--require', '--loader', '--experimental-loader', '--env-file', '--test-reporter', '--test-name-pattern', '--test-skip-pattern', '--test-concurrency', '--test-timeout']),
  tsc: new Set(['-p', '--project']),
  vitest: new Set(['-c', '--config', '-r', '--root']),
  'deno test': new Set(['-c', '--config', '--import-map', '--filter', '--reporter']),
  prettier: new Set(['--stdin-filepath']),
  eslint: new Set(['-c', '--config']),
  ruff: new Set(['--config']),
  'http.server': new Set(['-b', '--bind', '-d', '--directory', '-p', '--protocol', '--tls-cert', '--tls-key', '--tls-password-file']),
  unittest: new Set(['-k', '-s', '--start-directory', '-p', '--pattern', '-t', '--top-level-directory', '--durations']),
  pytest: new Set(['-n', '-p', '-k', '-m', '-c', '--config-file', '--rootdir', '--deselect', '--ignore', '--maxfail', '--confcutdir']),
}))
// A known tool that changes the files it is handed only when a flag tells it to (#1827), read from
// each tool's own documentation. prettier rewrites them in place only with --write (-w, alone or in a
// cluster of short flags); otherwise it prints them, or with --check (-c) or --list-different (-l)
// names the ones that differ. eslint changes them only with --fix (--fix-dry-run fixes in memory and
// prints), or writes a config with --init. Without such a flag a run hands on only the value of an
// option it writes a file through (`outputs`): eslint's report (-o) and either tool's cache. In the
// #1815 replay of 104,832 distinct Bash commands, prettier ran 102 times (61 --write, 34 --check) and
// eslint 28, none with --fix. ruff is not listed: `fix = true` in its config makes `ruff check` fix
// with no flag, so its flags alone cannot say it writes nothing; nor is black, run once.
//
// A test runner (#2823, RUNNERS) is handed the tests to run, and rewrites them only when told to
// update their snapshots; each writes a report through an option of its own (vitest's per reporter
// --outputFile.junit is --outputFile's). Since #4332 its run is handed every word, as every runner's
// is, since a test's own code can write any file; what its flags alone say it changes is kept
// beside that, in `tests`, for a guard that keeps #2823's exemption (the area check; Dan, #4332:
// "Keep #2823's exemption"). What a run with no such flag still writes, named here because `tests`
// does not give it: a snapshot that does not exist yet (into a __snapshots__ file, or an empty
// toMatchInlineSnapshot() filled in inside the test file whose call an edit put there), a file the
// test's own code writes, and an update a config sets (vitest's `update`, inline-snapshot's default
// flags). Before #2823, `npx vitest run <tests>` was held for every file under a test folder it named,
// while `pytest <tests>`, `pnpm vitest` and `bunx vitest` were never read as writing at all; the 14
// day sweep is in the pull request closing #2823.
const TOOL_EDITS: ReadonlyMap<string, Flags> = new Map(Object.entries({
  prettier: { edits: new Set(['--write', '-w']), outputs: new Set(['--cache-location']) },
  eslint: { edits: new Set(['--fix', '--init']), outputs: new Set(['-o', '--output-file', '--cache-location', '--cache-file']) },
}))
// Whether an option is one a tool writes a file through, vitest's per reporter form included.
const isOutput = (outputs: ReadonlySet<string>, name: string) => outputs.has(name) || (name.includes('.') && outputs.has(name.slice(0, name.indexOf('.'))))
// A tool's name as npx is given it, without the version it asks for (prettier@3, @scope/pkg@1).
const toolName = (name: string) => name.replace(/(?<=.)@[^/@]*$/, '')
// Whether a word may become a flag the reader cannot see: past its command substitutions, which give
// the files a tool works on (#1815), it holds a variable the reader could not read ($MODE, "$@", a
// loop's $f), a backquoted command, or a space. A value the command set is already split into words
// where the shell splits it (#1834); a space left is a quoted value, or one under a shell the reader
// does not know, and is still read as one that may hold a flag.
const withoutSubstitutions = (w: string) => {
  let out = ''
  for (let i = 0; i < w.length; i++) {
    if (w[i] !== '$' || w[i + 1] !== '(') {
      out += w[i]
      continue
    }
    let depth = 0
    for (i++; i < w.length; i++) {
      if (w[i] === '(') depth++
      else if (w[i] === ')' && --depth === 0) break
    }
  }
  return out
}
const mayHoldFlag = (w: string) => /[$`\s]/.test(withoutSubstitutions(w))
// The words a known tool's run hands on: none but its output options' values when it is in a mode
// that changes no file it is handed (#1827), otherwise every word but the values it only reads.
const toolArgs = (name: string, args: readonly string[]): string[] => {
  const tool = toolName(name)
  const modes = TOOL_EDITS.get(tool)
  return modes ? byFlags(modes, args, TOOL_READS.get(tool)) : scriptArgs(args, TOOL_READS.get(tool))
}
// Whether a tool's words hold an edit flag, written alone, with a value (--write=true), or in a
// cluster of short flags (-uw), or a word that may become one.
const mayEdit = (modes: Flags, args: readonly string[]): boolean => {
  const short = [...modes.edits].filter(e => /^-[A-Za-z]$/.test(e)).map(e => e.slice(1))
  const edits = (a: string) => modes.edits.has(a.split('=')[0] as string) || (/^-[A-Za-z]{2,}$/.test(a) && short.some(l => a.includes(l)))
  return args.some(a => edits(a) || mayHoldFlag(a))
}
// The words a tool changes by its flags alone: its output options' values, or with an edit flag, or a
// word that may become one, every word but the values it only reads (`reads`).
const byFlags = (modes: Flags, args: readonly string[], reads: ReadonlySet<string> | undefined): string[] => {
  if (mayEdit(modes, args)) return scriptArgs(args, reads)
  const out: string[] = []
  // The file an output option's value names: the value, or for one whose file sits within it, what
  // follows its prefix, and none without one.
  const fileOf = (name: string, value: string) => {
    const within = modes.within?.get(name)
    return within ? within.exec(value)?.[1] : value
  }
  for (let i = 0; i < args.length; i++) {
    const a = args[i] as string
    const eq = a.indexOf('=')
    // Written with =, the value is the file; only an option written alone takes the next word.
    const at = eq > 0 && isOutput(modes.outputs, a.slice(0, eq)) ? [a.slice(0, eq), a.slice(eq + 1)] : eq <= 0 && isOutput(modes.outputs, a) && args[i + 1] !== undefined ? [a, args[++i] as string] : undefined
    const file = at && fileOf(at[0] as string, at[1] as string)
    if (file) out.push(file)
  }
  return scriptArgs(out)
}
// Each word a script is handed that may name a file (#1586): an option is none, and one written
// --name=value gives its value (a name may hold a dot: vitest's --outputFile.junit=r.xml); - is
// standard input; an address or another machine's path is none. `reads` is a known tool's options
// whose value is the next word and is only read (#1726).
const scriptArgs = (args: readonly string[], reads: ReadonlySet<string> = new Set()): string[] => {
  const out: string[] = []
  for (let i = 0; i < args.length; i++) {
    const a = args[i] as string
    if (reads.has(a)) {
      i++
      continue
    }
    const value = /^--?[A-Za-z][\w.-]*=(.*)$/.exec(a)?.[1]
    const w = value ?? a
    if (!w || w === '-' || (value === undefined && a.startsWith('-')) || isAddress(w) || isRemote(w)) continue
    out.push(w)
  }
  return out
}

// The tool npx runs and where its own arguments start (#1682), past npx's options (npm 10's npm exec):
// --package, --workspace and their short forms take a value. A command line given by -c or --call is
// a shell's text, which is not read here, so it names no tool; nor does an npx naming none.
const NPX_VALUED = new Set(['-p', '--package', '-w', '--workspace'])
const npxTool = (args: readonly string[]): { name: string; args: number } | undefined => {
  for (let i = 1; i < args.length; i++) {
    const a = args[i] as string
    if (a === '-c' || a === '--call' || a.startsWith('--call=')) return undefined
    if (a === '--') return args[i + 1] === undefined ? undefined : { name: args[i + 1] as string, args: i + 2 }
    if (NPX_VALUED.has(a)) i++
    else if (!a.startsWith('-')) return { name: a, args: i + 1 }
  }
  return undefined
}

// The tool a runner of tools runs, and where its own arguments start (#1682, #4332): npx's, and
// bunx's, past the same options; pnpm's with exec or dlx, or a test runner pnpm runs by its name
// (`pnpm vitest`), where pnpm running anything else (a script, install) is left as it was read; and
// a test runner typed as its own program (`pytest tests/`). `name` is the program's own name.
const toolRunOf = (name: string, args: readonly string[]): { name: string; args: number } | undefined => {
  if (name === 'npx' || name === 'bunx') return npxTool(args)
  if (name === 'pnpm') {
    const sub = args[1]
    if (sub === 'exec' || sub === 'dlx') {
      const tool = npxTool(args.slice(1))
      return tool && { name: tool.name, args: tool.args + 1 }
    }
    return sub !== undefined && isTestRunner(sub) ? { name: sub, args: 2 } : undefined
  }
  return isTestRunner(name) ? { name, args: 1 } : undefined
}

// The test runner bun or node carries (#2823), read as a tool run, as one npx runs is: `bun test` is
// bun's runner, never a script file named test (`bun ./test` runs that file), and node given --test
// before any script file runs each operand as a test file, none of them another's arguments. bun's
// runner's arguments start after `test`; node's at its first word, so an output option among node's
// own (--test-reporter-destination) is read. `script` is the script file the reader named, if any.
const testRunner = (name: string, args: readonly string[], script: string | undefined): { name: string; args: number } | undefined => {
  if (name === 'bun') return script === 'test' ? { name: 'bun test', args: args.indexOf('test', 1) + 1 } : undefined
  const end = script === undefined ? args.length : args.indexOf(script, 1)
  return args.slice(1, end < 0 ? args.length : end).includes('--test') ? { name: 'node --test', args: 1 } : undefined
}

/**
 * The files a Bash call changes, read from the reader's commands (`pipeline`, with the assignments it
 * otherwise drops: `commandWrites`): the files it puts content into, each as written and as an
 * absolute path where its words name one (home spelled out, a cd before it followed, a variable the
 * command set read as its value), with a copy's sources and an in place edit marked; the other
 * changes it makes to files (removed, stamped, emptied, made, a mode changed), a removal or mode
 * change of a whole folder marked as its tree; and the writes whose files its words do not name (a
 * patch, a program that writes or runs a process or cannot be read, a script on standard input, a
 * command xargs gives its files), each with the files to read to find out, such as the patch.
 */
export const writes = (cmds: readonly Command[], cwd: string | undefined, home: string): ModKitWrites => settleMoves(readWrites(cmds, cwd, home).writes)

// #3626: how many times the reader has held one write or change against another, counted where it
// does so, for its tests to hold its cost to a number of steps rather than a time (L290). One mv
// of 8,000 sources took 4 s here on 2026-11-25 (median of 5, load 17 on 12 cores), each source held
// against every other in `changed` and in settleMoves, where ask before saving gives its looks 3 s.
let compared = 0
export const comparisonsSoFar = (): number => compared
// The first entry kept at each path, and of those with no path, at each word (readWrites).
type Firsts<T> = { path: Map<string, T>; word: Map<string, T> }
const placesFor = <T>(): Firsts<T> => ({ path: new Map(), word: new Map() })
const firstAt = <T>(at: Firsts<T>, path: string | undefined, word: string, entry: T) => {
  const by = path ? at.path : at.word
  const key = path ? path : word
  if (!by.has(key)) by.set(key, entry)
}

// The writes, and the folder each command runs in, by its place in `cmds` (#2000): where a cd before
// it leaves the shell, followed as a relative path is, undefined where that cannot be followed.
const readWrites = (cmds: readonly Command[], cwd: string | undefined, home: string): { writes: ModKitWrites; folders: (string | undefined)[] } => {
  const folders: (string | undefined)[] = []
  const files: ModKitWrite[] = []
  const changes: ModKitChange[] = []
  const unnamed: ModKitWrites['unnamed'] = []
  // What git itself changes (#1123), kept apart from files and changes, which the guards judge.
  const byGit: NonNullable<ModKitWrites['byGit']> = []
  // The script files a command runs, with what each is handed (#1586), kept apart as byGit is.
  const runs: NonNullable<ModKitWrites['runs']> = []
  // Where standard output is sent by a redirect (#1976), kept apart as byGit is.
  const stdout: NonNullable<ModKitWrites['stdout']> = []
  const byGitAdd = (word: string, at: string | undefined, does: 'write' | 'remove', tree: boolean, from: string | undefined) => {
    // A pathspec read from the top of the checkout (`:/docs`) or with magic (`:(glob)x`) is no path
    // here; a pattern git matches itself, across folders, names no one folder (#1123).
    const path = word.startsWith(':') || patternIn(word, textOnly(word)) ? undefined : pathOf(word, at)
    // One file put back from two places is given once for each, so a reader judging what each puts
    // back sees both (#1158).
    if (!word || byGit.some(x => sameGitChange(x, { word, does, from, ...(path ? { path } : {}) }))) return
    byGit.push({ word: asWritten.get(word) ?? word, ...(path ? { path } : {}), does, ...(tree && path ? { tree: true as const } : {}), ...(from === undefined ? {} : { from }) })
  }
  const seen = new Set<string>()
  // #3478: the command being read, kept against each write and change it makes (madeBy), and whether
  // any command here changes files in a way this reader gives no write or change for (settleMoves).
  let now: object = {}
  let unsure = false
  let dir: string | undefined = cwd
  let vars: Vars = new Map()
  // #2171: every value each variable is given anywhere in the command, null once anything else may
  // set it; whether text the reader does not read may set any; and, for each write to a variable
  // alone, that variable, or null where it was not set at some write.
  const setBy = new Map<string, string[] | null>()
  let textSets = false
  const alone = new Map<ModKitWrite, string | null>()
  const aloneIn = (word: string): string | null | undefined => {
    const m = ALONE.exec(word)
    if (!m) return undefined
    const name = (m[1] ?? m[2]) as string
    return vars.has(name) ? name : null
  }
  // Each variable a for loop over plain words sets, with its words (#1953); a name here is in no
  // vars entry.
  let each = new Map<string, string[]>()
  // Each word of the command being read that a variable's value replaced, as it was written. Matched
  // by string, so a literal word equal to a variable's value in the same command is given as the
  // variable: the side that makes a reader ask rather than pass, the path the same either way. A
  // redirect's target, the commonest write, is read by its own place instead (#752).
  const asWritten = new Map<string, string>()
  // The words of the command being read whose every $ and backtick the shell leaves as written
  // (#1953, #2320: Command.unexpanded), by their text, and every other word: one spelled both ways is
  // read as expanded. Such a word holds no value, so it names the file it spells (#2402).
  const textWords = new Set<string>()
  const liveWords = new Set<string>()
  const textOnly = (w: string) => textWords.has(w) && !liveWords.has(w)
  // `at` is always given: undefined is a folder that cannot be named, never the command's own.
  const pathOf = (w: string, at: string | undefined) => absolutePath(w, at, home, textOnly(w))
  // For a command a find -exec runs, the folders find starts from: a change at one of them is one
  // its {} stood for, which reaches everything under it (#760); a path it names itself does not.
  let foundRoots: readonly string[] = []
  // #3626: the first write, and the first change of each kind, at each path, or with no path of
  // each word, kept as each is given, so one given again is found in one step rather than by
  // holding it against every one before it. Neither list is ever reordered or shortened, and no
  // entry's path, word or kind is ever changed, so the first kept is the one a search would find.
  const fileAt = placesFor<ModKitWrite>()
  const changeAt = new Map<ModKitChange['does'], Firsts<ModKitChange>>()
  // `shown`, where the caller knows it, is the word as the command spells it (#752).
  const add = (word: string, path: string | undefined, extra?: { sources?: string[]; edits?: true; mayBeFolder?: true; tree?: true; shared?: true }, shown?: string) => {
    // Where a find -exec's {} stood, the write reaches every file under that folder (#760), as does
    // a copy of what a folder holds (#2372).
    const tree = foundRoots.includes(word) || !!extra?.tree
    if (!word || isPipe(word) || isDevice(path ?? word)) return
    const key = path ?? `word:${word}`
    // A path written twice is kept once, a tree on either keeping the tree, as a change does.
    if (seen.has(key)) {
      // The first write of that path, or with no path the first of that word, as a search of every
      // write before it finds it, in one step (#3626).
      compared++
      const had = path ? fileAt.path.get(path) : fileAt.word.get(shown ?? asWritten.get(word) ?? word)
      // Who wrote it a second time is kept (#3478); a write that cannot be found again is one no
      // move can be checked against.
      if (had) madeBy(had, now)
      else unsure = true
      if (had && tree) had.tree = true
      // Said by either write of the path, it stays said (#3505): the second of two sources of one
      // name lands here, on the write the first one made.
      if (had && extra?.shared) had.shared = true
      if (had && alone.has(had) && aloneIn(had.word) === null) alone.set(had, null)
      // A word with no path is given once, so one written again from another folder names no one
      // folder (#4044).
      if (had && !path && had.inFolder !== undefined && had.inFolder !== expandedNameFolder(word, dir, home)) delete had.inFolder
      return
    }
    seen.add(key)
    const sources = extra?.sources
    const folder = path ? undefined : patternFolder(word, dir, home)
    const inFolder = path || folder ? undefined : expandedNameFolder(word, dir, home)
    const entry: ModKitWrite = {
      word: shown ?? asWritten.get(word) ?? word,
      ...(path ? { path } : {}),
      ...(folder ? { folder } : {}),
      ...(inFolder ? { inFolder } : {}),
      ...(sources && sources.length ? { sources } : {}),
      ...(extra?.edits ? { edits: true as const } : {}),
      ...(extra?.mayBeFolder ? { mayBeFolder: true as const } : {}),
      ...(tree ? { tree: true as const } : {}),
      ...(extra?.shared ? { shared: true as const } : {}),
    }
    files.push(entry)
    firstAt(fileAt, entry.path, entry.word, entry)
    madeBy(entry, now)
    const set = path ? undefined : aloneIn(entry.word)
    if (set !== undefined) alone.set(entry, set)
  }
  const named = (w: string, edits?: true, shown?: string) => add(w, pathOf(w, dir), edits ? { edits } : undefined, shown)
  // A redirect target standard output goes into (#1976), named as `files` names it; a device or a
  // process substitution is no file, and one named twice is given once.
  const toStdout = (w: string, shown: string | undefined) => {
    const path = pathOf(w, dir)
    if (!w || isPipe(w) || isDevice(path ?? w)) return
    const word = shown ?? asWritten.get(w) ?? w
    if (stdout.some(x => (path ? x.path === path : !x.path && x.word === word))) return
    const folder = path ? undefined : patternFolder(w, dir, home)
    stdout.push({ word, ...(path ? { path } : {}), ...(folder ? { folder } : {}) })
  }
  // `names`: the -name patterns a find -delete is limited to (findNames), kept only on a tree.
  // `to`: where a mv puts the source it takes away (#3478), given by mv alone.
  const changed = (word: string, does: ModKitChange['does'], tree?: boolean, names?: string[], to?: ModKitChange['to']) => {
    tree = tree || foundRoots.includes(word)
    const path = pathOf(word, dir)
    if (!word || isPipe(word) || isDevice(path ?? word)) return
    const written = asWritten.get(word) ?? word
    // A path changed the same way twice is kept once, a tree on either keeping the tree. It stays
    // limited to names only where both were limited to the same ones, and says where it goes only
    // where both were moves to the same place.
    let at = changeAt.get(does)
    if (!at) changeAt.set(does, (at = placesFor<ModKitChange>()))
    compared++
    const had = path ? at.path.get(path) : at.word.get(written)
    if (had) {
      madeBy(had, now)
      if (tree) had.tree = true
      if (had.names && (!names || names.join('\n') !== had.names.join('\n'))) delete had.names
      if (!sameTo(had.to, to)) delete had.to
      return
    }
    const folder = path ? undefined : patternFolder(word, dir, home)
    const entry: ModKitChange = { word: written, ...(path ? { path } : {}), ...(folder ? { folder } : {}), does, ...(tree ? { tree: true as const } : {}), ...(tree && names ? { names } : {}), ...(to ? { to } : {}) }
    changes.push(entry)
    firstAt(at, entry.path, entry.word, entry)
    madeBy(entry, now)
  }
  const abs = (p: string) => pathOf(p, dir)
  const absAll = (ps: string[]) => ps.map(abs).filter((p): p is string => !!p)
  const expand = (w: string) => w.replace(VARIABLE, (m, braced?: string, bare?: string) => vars.get((braced ?? bare) as string) ?? m)
  // A word as the shell hands it on (#1834): each variable read as its value, the value of one whose
  // $ stood outside quotes (`unquoted`, the places Command.splits gives) split on spaces, tabs and new
  // lines as bash splits it. The text around a split joins its first and last parts; a space at
  // either end of the value ends the word there; a word left with nothing in it is no word. A value
  // the reader cannot read is left as written, unsplit.
  const fields = (w: string, unquoted: readonly number[] | undefined): string[] => {
    if (!unquoted?.length) return [expand(w)]
    const out: string[] = []
    let word = ''
    let begun = false
    let last = 0
    const text = (t: string) => {
      word += t
      if (t) begun = true
    }
    for (const m of w.matchAll(VARIABLE)) {
      const at = m.index ?? 0
      text(w.slice(last, at))
      last = at + m[0].length
      const value = vars.get((m[1] ?? m[2]) as string)
      if (value === undefined || value === null || !unquoted.includes(at)) {
        text(value ?? m[0])
        continue
      }
      value.split(/[ \t\n]+/).forEach((part, k) => {
        if (k > 0) {
          if (begun) out.push(word)
          word = ''
          begun = false
        }
        text(part)
      })
    }
    text(w.slice(last))
    if (begun) out.push(word)
    return out
  }
  const unknown = (name: string) => {
    each.delete(name)
    vars.set(name, null)
    setBy.set(name, null)
  }
  // A word read once for each word of every loop variable in it (#1953), or as it is past MAX_EACH.
  // A value holding a space is read whole, as a quoted use hands it on, and as each piece a shell
  // splitting it would make, with and without the text around it: more readings than the shell
  // makes, never fewer. Such a variable named twice in one word leaves the word as written.
  const eachOf = (w: string): string[] => {
    let out = [w]
    for (const m of w.matchAll(VARIABLE)) {
      const values = each.get((m[1] ?? m[2]) as string)
      if (!values) continue
      const at = new RegExp(`${m[0].replace(/[$}{]/g, '\\$&')}${m[1] === undefined ? '(?![A-Za-z0-9_])' : ''}`, 'g')
      const next: string[] = []
      for (const o of out)
        for (const v of values) {
          next.push(o.replace(at, () => v))
          if (!/\s/.test(v)) continue
          const found = [...o.matchAll(at)]
          if (found.length !== 1) return [w]
          const head = o.slice(0, found[0]?.index ?? 0)
          const tail = o.slice((found[0]?.index ?? 0) + m[0].length)
          for (const piece of v.split(/\s+/).filter(Boolean)) next.push(head + piece + tail, piece, head + piece, piece + tail)
        }
      if (next.length > MAX_EACH) return [w]
      out = [...new Set(next)]
    }
    return out
  }
  const assign = (word: string) => {
    const m = SETS.exec(word)
    if (!m) return
    const name = m[1] as string
    // A loop's variable given a value as well: which stands is unknown.
    if (each.has(name)) return unknown(name)
    // Home is spelled out where a value starts with it, as the shell expands ~ in an assignment.
    let value = expand(m[2] as string)
    if (home) value = value.replace(HOME_VAR, home).replace(/^~(?=\/|$)/, home)
    const known = /[$`()]/.test(value) ? null : value
    vars.set(name, vars.has(name) && vars.get(name) !== known ? null : known)
    const given = setBy.get(name)
    if (given !== null) setBy.set(name, [...new Set([...(given ?? []), m[2] as string])])
  }
  // The folder outside each subshell still open: the reader gives its parentheses as commands of
  // their own (#700), and a cd inside one ends with it. A closing one with no opening leaves the
  // folder as it is. The variables outside it are kept the same way.
  const outside: (string | undefined)[] = []
  const varsOutside: Vars[] = []
  const eachOutside: Map<string, string[]>[] = []
  for (const c of cmds) {
    folders.push(dir)
    now = c
    const written = c.words
    for (const w of written) for (const m of w.matchAll(SETS_IF_UNSET)) setBy.set(m[1] as string, null)
    // What stands inside `(( ))` is a sum the shell works out (#3415, Command.arithmetic): it runs
    // no program, its `<` and `>` compare two numbers, and no word of it names a file, so it is no
    // write, no input and no run. Read as a command, `(( n > 3 ))` was a write of a file named 3.
    // A name it gives a value is one whose value the reader no longer knows, but for a whole number
    // written out (`((F=3))`), which is the value the shell gives it.
    if (c.arithmetic) {
      if (written.length === 1 && ARITHMETIC_NUMBER.test(written[0] as string)) assign(written[0] as string)
      else for (const m of written.join(' ').matchAll(ARITHMETIC_SETS)) unknown((m[1] ?? m[2]) as string)
      continue
    }
    if (written.length === 1 && written[0] === '(') {
      outside.push(dir)
      varsOutside.push(new Map(vars))
      eachOutside.push(new Map(each))
      continue
    }
    if (written[0] === ')') {
      if (outside.length) dir = outside.pop()
      if (varsOutside.length) vars = varsOutside.pop() as Vars
      if (eachOutside.length) each = eachOutside.pop() as Map<string, string[]>
    }
    if (written.length && written.every(w => SETS.test(w))) {
      written.forEach(assign)
      continue
    }
    asWritten.clear()
    foundRoots = c.found ?? []
    // Each word as the shell hands it on, variables read as their values, and the word of the
    // command each came from: under a shell that splits an unquoted value (#1834), one word may
    // become several or none. A redirect's target is kept whole, since bash refuses a split one
    // ("ambiguous redirect") and writes nothing.
    const raw: string[] = []
    const from: number[] = []
    // The words the shell hands on as written, every pattern character in them quoted (#1951), and
    // every other word, by its text: one spelled both ways in the command is read as matched.
    const quotedWords = new Set<string>()
    const otherWords = new Set<string>()
    // Which words the shell leaves every $ of as written (textOnly), for this command alone.
    textWords.clear()
    liveWords.clear()
    // The words of this command whose only expansions are sums the reader works out (#3070,
    // Command.worked), by their text, each with what bash and zsh make of it. One spelled the same
    // where it is not such a word (`'$[1]'`, or `"$N$[1]"` beside `"\$N$[1]"`) is none.
    const sums = new Map<string, string>()
    written.forEach((w, n) => {
      const sum = c.worked?.[n]
      if (sum != null) sums.set(w, sum)
    })
    written.forEach((w, n) => {
      if (c.worked?.[n] == null) sums.delete(w)
    })
    // #2527: whether a word hands each loop value in it on as its characters, so a value holding a
    // pattern character (a quoted loop word, the only kind PLAIN_WORD lets through) is matched
    // against no file: every variable in it a for loop's, none outside quotes where the shell splits
    // and matches a value (`unquoted`, Command.splits: bash and sh, never zsh, #1834), and nothing
    // else in the word a pattern or an expansion.
    const handsOnAsText = (w: string, unquoted: readonly number[] | undefined): boolean => {
      if (unquoted?.length) return false
      let named = false
      for (const m of w.matchAll(VARIABLE)) {
        if (!each.has((m[1] ?? m[2]) as string)) return false
        named = true
      }
      return named && !NOT_TEXT.test(w.replace(VARIABLE, ''))
    }
    written.forEach((w, n) => {
      const prior = written[n - 1] ?? ''
      const target = !c.compares?.[n - 1] && (WRITE_REDIRECT.test(prior) || /^\d*>&$/.test(prior))
      const asText = c.unexpanded?.[n] === true
      const loopText = !asText && handsOnAsText(w, c.splits?.[n])
      for (const read of asText ? [w] : target ? [expand(w)] : fields(w, c.splits?.[n]))
        for (const [k, part] of (asText ? [read] : eachOf(read)).entries()) {
          // A redirect's target a loop gives several words is a write of each: its operator again.
          if (target && k > 0) {
            raw.push(prior)
            from.push(n - 1)
          }
          raw.push(part)
          from.push(n)
          if (part !== w) asWritten.set(part, w)
          ;((c.literal?.[n] === true && part === w) || (loopText && part !== w) ? quotedWords : otherWords).add(part)
          ;(asText ? textWords : liveWords).add(part)
        }
    })
    const quotedOnly = (w: string) => quotedWords.has(w) && !otherWords.has(w)
    // Output redirects first, and taken out of the words, with descriptor copies (2>&1). A `>&`
    // with nothing attached takes the next word: a number or - is a descriptor copied, anything
    // else a file both outputs go to (the collision guard's reading, #654, kept in #712).
    // A `<` or a `>` comparing two strings inside a `[[ ]]` test (#3415, Command.compares) is a word
    // of the test like `==`, by its place in `words`: no redirect here, and no input below.
    const words: string[] = []
    const comparing = new Set<number>()
    for (let i = 0; i < raw.length; i++) {
      const w = raw[i] as string
      if (c.compares?.[from[i] as number]) {
        comparing.add(words.length)
        words.push(w)
      } else if (WRITE_REDIRECT.test(w)) {
        const target = raw[++i]
        if (target !== undefined) named(target, undefined, written[from[i] as number])
        if (target !== undefined && STDOUT_REDIRECT.test(w)) toStdout(target, written[from[i] as number])
      } else if (/^\d*>&$/.test(w)) {
        const target = raw[++i]
        if (target !== undefined && !/^(?:\d+|-)$/.test(target)) {
          named(target, undefined, written[from[i] as number])
          if (STDOUT_REDIRECT.test(w)) toStdout(target, written[from[i] as number])
        }
      } else if (/^\d*>&[0-9-]*$/.test(w)) continue
      else words.push(w)
    }
    if (raw[0] === ')') continue
    // builtin runs the shell word after it (#4332, on RUNNERS), so the command is read as that word.
    // `comparing` counts places in `words`, so each moves down with the words when builtin is left off.
    const led = words[0] === 'builtin' ? 1 : 0
    const { rest: args, files: inputs } = splitInputs(words.slice(led), led ? new Set([...comparing].map(i => i - led)) : comparing)
    const name = baseOf(args[0] ?? '')
    const kind = kindOf(args[0])
    const rest = args.slice(1)
    if (DECLARES.has(name)) {
      // export F=path, declare -x F=path. Any option beyond export, read only and global (an array,
      // a name reference, a case change) gives a value the reader cannot read.
      const plain = rest.every(a => !a.startsWith('-') || /^-[xrg]+$/.test(a))
      for (const a of rest) {
        const m = SETS.exec(a)
        if (m && plain) assign(a)
        else if (m) unknown(m[1] as string)
      }
      continue
    }
    const appended = APPENDS.exec(args[0] ?? '')
    if (appended) {
      unknown(appended[1] as string)
      continue
    }
    if (READS.has(name)) {
      for (const a of rest) if (NAME.test(a)) unknown(a)
      continue
    }
    if (LOOPS.has(name)) {
      const v = rest[0]
      const words = rest.slice(2)
      // `for v in a b c` over plain words, the variable set no other way (#1953): each word, joined
      // to those of another such loop over it. Anything else leaves it unknown.
      if (v !== undefined && name === 'for' && NAME.test(v) && rest[1] === 'in' && words.length && words.every(x => PLAIN_WORD.test(x) || quotedOnly(x)) && !vars.has(v)) {
        const all = [...new Set([...(each.get(v) ?? []), ...words])]
        if (all.length <= MAX_EACH) each.set(v, all)
        else unknown(v)
      } else if (v !== undefined) unknown(v)
      continue
    }
    // Text run by eval or source may set any variable, a loop's included (lessons review of #1968).
    if (RUNS_TEXT.has(name)) for (const k of [...vars.keys(), ...each.keys()]) unknown(k)
    if (RUNS_TEXT.has(name) || RUNS_TEXT_LATER.has(name)) textSets = true
    const v = name === 'printf' ? rest.indexOf('-v') : -1
    if (v >= 0 && rest[v + 1] !== undefined) unknown(rest[v + 1] as string)
    // Whether this command changes files given as operands, for one xargs runs.
    let writer = OPERAND_WRITERS.has(name)
    if (name === 'cd' || name === 'pushd') {
      const target = rest.find(a => !a.startsWith('-') || a === '-')
      dir = target === undefined ? home || undefined : target === '-' ? undefined : pathOf(target, dir)
      continue
    }
    // popd goes back to the folder pushd kept, which this does not keep (#2000).
    if (name === 'popd') {
      dir = undefined
      continue
    }
    // What each list keyed by a command's name holds for this one: nothing for a name not on it.
    const editor = own(EDITORS, name)
    const namedWriter = own(NAMED_WRITERS, name)
    const packer = own(PACKERS, name)
    const copier = own(VALUED, name)
    const changer = own(CHANGERS, name)
    const unpack = unpackOf(name, rest)
    // Whether the command is one no list here reads (#3323), judged once every list has been asked.
    let onNoList = false
    if (name === 'tee') for (const f of operands(rest, new Set()).ops) named(f)
    else if (kind === 'sed') {
      const e = sedInPlace(rest)
      writer = e.inPlace
      for (const f of e.files) named(f, true)
    } else if ((kind === 'perl' || kind === 'ruby') && inPlaceCluster(rest, kind === 'perl' ? PERL : RUBY).inPlace) {
      writer = true
      for (const f of inPlaceCluster(rest, kind === 'perl' ? PERL : RUBY).files) named(f, true)
    } else if (kind === 'awk') {
      const e = awkInPlace(rest)
      writer = e.inPlace
      for (const f of e.files) named(f, true)
    } else if (name === 'dd') {
      for (const a of rest) if (a.startsWith('of=')) named(a.slice(3))
    } else if (editor) {
      // #3279: each file an editor is opened on is edited in place. A script it is given, in its own
      // options, on standard input or from a file, may write any other file, so it is a write the
      // words do not name: its text as `program` where the command holds all of it, for a guard to
      // read the names in, placed in the folder it runs in; the script files it reads otherwise.
      const e = editorRun(name, rest, editor)
      writer = true
      for (const f of e.files) named(f, true)
      for (const f of e.written) named(f)
      // A here-string is the script as much as a heredoc is, and is in the command's own words. It
      // was read as no script, so `ed -s <<< 'e app/globals.css'` named nothing (the review of #3324).
      const fed = [...(c.heredocs ?? []).filter(h => (h.fd ?? 0) === 0).map(h => h.body), ...hereStrings(words)]
      const piped = c.pipedFrom !== undefined
      if (e.text.length || e.scripts.length || fed.length || piped || inputs.length) {
        const whole = !e.scripts.length && !piped && !inputs.length
        unnamed.push({ what: `a script ${name} runs`, words: written, inputs: absAll([...e.scripts, ...inputs]), ...(whole ? { program: [...e.text, ...fed].join('\n'), ...(dir ? { folder: dir } : {}) } : {}) })
      }
    } else if (namedWriter) {
      const n = namedWrites(rest, namedWriter)
      writer = n.takes
      for (const [f, edits] of n.files) named(f, edits || undefined)
    } else if (name === 'plutil') {
      const n = plutilWrites(rest)
      writer = n.takes
      for (const [f, edits] of n.files) named(f, edits || undefined)
    } else if (packer) {
      const p = packerRun(rest, packer)
      writer = p.changes
      for (const f of p.writes) named(f)
      for (const f of p.removes) changed(f, 'remove')
    } else if (name === 'curl' || name === 'wget') {
      const got = name === 'curl' ? curlDownload(rest) : wgetDownload(rest)
      for (const f of got.files) named(f)
      for (const u of got.unnamed) {
        const into = u.into === undefined ? undefined : abs(u.into)
        unnamed.push({ what: u.what, words: written, inputs: absAll(u.inputs), ...(into ? { into } : {}) })
      }
    } else if (copier) {
      const { ops, opts } = operands(rest, copier)
      const intoOpt = opts.get('-t') ?? opts.get('--target-directory')
      let into: string | undefined
      let sources = ops
      let copied = true
      // A source whose last part is a dot (lib/., or . itself) names what that folder holds (#2396).
      const dotted = (s: string) => /(^|\/)\.\/*$/.test(s)
      if (typeof intoOpt === 'string') into = intoOpt
      else {
        const dest = ops[ops.length - 1]
        sources = ops.slice(0, -1)
        if (dest === undefined || sources.length === 0 || isRemote(dest)) copied = false
        // rsync copies a folder's contents for a source ending in / or /., so only the folder is known.
        else if ((sources.length > 1 || dest.endsWith('/')) && !(name === 'rsync' && sources.some(s => s.endsWith('/') || dotted(s)))) into = dest
        // One source onto one name lands inside it when that is an existing folder, which only the
        // disk can say (the collision guard's reading, #654), so the write says so.
        else add(dest, abs(dest), { sources: absAll(sources), mayBeFolder: true })
      }
      // For each source, whether another source of the same command may land on the name it lands
      // on in the folder they go into. Two cannot where one folder holds both, or both are named
      // outright by names that differ by more than letter case and the Unicode form of an accent:
      // a disk that ignores case, macOS's own, keeps a.md and A.md as one file, so names alike but
      // for those are taken as one name on every disk, the side that claims less (lessons review
      // of 9dd4eb16c0). A pattern in another folder may match the name, and a word no path names
      // may hold it.
      const sharesName = (among: readonly string[]): boolean[] => {
        const placeOf = (s: string): { folder: string; name?: string } | undefined => {
          const p = abs(s)
          if (p) return { folder: p.slice(0, p.lastIndexOf('/')) || '/', name: baseOf(p) }
          const folder = patternFolder(s, dir, home)
          return folder ? { folder } : undefined
        }
        const places = among.map(placeOf)
        // A name as a disk that ignores letter case and the Unicode form of an accent compares it:
        // decomposed, then in small letters and in capitals, either of which two names may share
        // (#3505). Small letters alone, as this was until then, keep a sharp s apart from SS, a
        // long s from s, a final sigma from a capital one and the ff ligature from FF, each of
        // which this Mac's APFS disk keeps as one file (measured 2026-11-23). It is the rule ask
        // before saving compares a moved name with the names a folder holds by (its foldedName),
        // and it can take two names the disk keeps apart as one (a dotless i and I), the side
        // that claims less.
        const folded = (n: string): string[] => {
          const form = n.normalize('NFD')
          return [form.toLowerCase().normalize('NFD'), form.toUpperCase().normalize('NFD')]
        }
        // One pass over the sources, never each against each: a command can name thousands, and
        // this runs inside the time a guard has to judge the call. A source no path places may
        // share with any other. Otherwise the folders that hold a pattern, and for each form of a
        // name the folders that hold one alike, say whether another folder holds a match.
        if (places.length < 2) return places.map(() => false)
        if (places.some(p => p === undefined)) return places.map(() => true)
        const known = places as { folder: string; name?: string }[]
        const patternIn = new Set<string>()
        const nameIn = new Map<string, Set<string>>()
        for (const p of known) {
          if (p.name === undefined) patternIn.add(p.folder)
          else
            for (const f of folded(p.name)) {
              const at = nameIn.get(f) ?? new Set<string>()
              at.add(p.folder)
              nameIn.set(f, at)
            }
        }
        const folders = new Set(known.map(p => p.folder))
        const elsewhere = (holding: ReadonlySet<string> | undefined, folder: string): boolean => holding !== undefined && (holding.size > 1 || (holding.size === 1 && !holding.has(folder)))
        return known.map(p => (p.name === undefined ? elsewhere(folders, p.folder) : elsewhere(patternIn, p.folder) || folded(p.name).some(f => elsewhere(nameIn.get(f), p.folder))))
      }
      if (copied && into !== undefined) {
        const intoPath = abs(into)
        // The word keeps the folder as written, so one reached through a variable still says so (#752).
        const folder = (asWritten.get(into) ?? into).replace(/\/+$/, '')
        // #3505: a write another source of this command may also land on says so. One of the two
        // replaces the other there (measured on macOS, 2026-11-23: of `mv mem/a.md full/A.md
        // archive/` and of two sources named a.md, the source named last is the one kept, and cp
        // does the same), which the write alone, naming its one source, did not say: ask before
        // saving read it as where the first source "can be moved back" from.
        const shares = sharesName(sources)
        sources.forEach((s, i) => add(`${into.replace(/\/+$/, '')}/${baseOf(s)}`, intoPath ? `${intoPath}/${baseOf(s)}` : undefined, { sources: absAll([s]), ...(shares[i] ? { shared: true as const } : {}) }, `${folder}/${baseOf(s)}`))
      }
      // macOS cp (BSD) copies what a source ending in a slash holds into the destination, and makes
      // the destination as that copy where it does not exist, so either way the write reaches every
      // file under the destination: a tree, as a find -exec's folder is (#2372). GNU cp takes the
      // slash as nothing; which cp runs is not in the words, so the folder under its own name, read
      // above, is kept beside the tree. BSD cp has no -t, so a copy given one is GNU's, read above.
      // A source whose last part is a dot (lib/., or . itself) copies what that folder holds on macOS
      // and GNU cp alike, -t or not, so it is a tree too (#2396). ditto merges what a source folder
      // holds into the destination whatever the slash, and the words cannot say which source is a
      // folder, so every source makes it a tree beside the reading above, which a file source gets
      // (#2396); ditto -c makes the destination one archive file instead. -c is read only in a cluster
      // of ditto's own letters, since its old -rsrc holds a c and copies (all measured on macOS).
      // rsync copies what a source ending in a slash or slash dot holds into the destination, there or
      // not, so that is a tree too, beside the folder named above (rsync 3.4.1 on macOS, #2396).
      const archive = name === 'ditto' && [...opts.keys()].some(k => /^-[vVXczjxkh]*c[vVXczjxkh]*$/.test(k))
      if ((name === 'cp' || name === 'rsync' || (name === 'ditto' && !archive)) && copied) {
        const dest = (into ?? ops[ops.length - 1]) as string
        const contents = name === 'ditto' ? sources : sources.filter(s => dotted(s) || (typeof intoOpt !== 'string' && s.endsWith('/')))
        const word = dest.replace(/\/+$/, '') || '/'
        if (contents.length) add(word, abs(dest), { sources: absAll(contents), tree: true }, (asWritten.get(dest) ?? dest).replace(/\/+$/, '') || '/')
      }
      // mv takes each source away whole: a folder with everything under it, as rm -r does (the
      // collision guard's reading, lessons review of #691). Each removal says where this mv puts it
      // (#3478): the write above carries only the sources a path names, so a pattern or a variable
      // moved into a folder read as taken away with nowhere to go, which is a deletion. The folder
      // is given as the writes above spell it, and one name as its own write does.
      // It is said only for a mv that can leave each source there: never onto a device, which holds
      // no file (macOS mv refuses, "Operation not permitted", and keeps the source; measured
      // 2026-11-22), and never where two sources may land on one name, the second replacing the
      // first (sharesName above, which the writes of such sources say too, as `shared`). What
      // the rest of the command does to the place is judged once it is all read (settleMoves).
      if (name === 'mv' && copied) {
        const dest = (into ?? ops[ops.length - 1]) as string
        const destPath = abs(dest)
        const apart = !sharesName(sources).some(Boolean)
        // mv -n (--no-clobber) replaces nothing: a source whose name is taken there stays where it was.
        // Of -n, -f and -i the last one given wins (`mv -n -f` replaces), so it is said only where
        // neither of the other two is given at all, the side that never calls a replaced file kept.
        const flags = [...opts.keys()]
        const keeps = flags.some(k => k === '--no-clobber' || /^-[A-Za-z]*n/.test(k)) && !flags.some(k => k === '--force' || k === '--interactive' || /^-[A-Za-z]*[fi]/.test(k)) ? { keeps: true as const } : {}
        const to: ModKitChange['to'] =
          isDevice(destPath ?? dest) || !apart
            ? undefined
            : into !== undefined
              ? { word: (asWritten.get(dest) ?? dest).replace(/\/+$/, '') || '/', ...(destPath ? { path: destPath } : {}), into: true, ...keeps }
              : { word: asWritten.get(dest) ?? dest, ...(destPath ? { path: destPath } : {}), ...keeps }
        for (const s of sources) changed(s, 'remove', true, undefined, to)
      }
    } else if (changer) {
      const ch = changer
      const { ops, opts } = operands(rest, ch.valued)
      const flags = [...opts.keys()]
      // rm -r, -R or --recursive in any cluster, and chmod, chown or chgrp -R, reach a whole tree.
      const recursive = (name === 'rm' && flags.some(k => k === '--recursive' || /^-[A-Za-z]*[rR]/.test(k))) || (ch.does === 'mode' && flags.some(k => k === '--recursive' || /^-[A-Za-z]*R/.test(k)))
      // chmod, chown and chgrp take the mode or owner first, unless --reference names a file for it
      // or chmod's mode was written as a flag (chmod -x run.sh).
      const modeGiven = flags.some(k => k === '--reference') || (name === 'chmod' && flags.some(k => /^-[rwxXst]+$/.test(k)))
      const targets = ch.does === 'mode' && !modeGiven ? ops.slice(1) : ops
      for (const f of targets) changed(f, ch.does, recursive)
      if (name === 'shred' && flags.some(k => k === '-u' || k === '--remove' || /^-[A-Za-z]*u/.test(k))) for (const f of targets) changed(f, 'remove')
    } else if (name === 'find') {
      // find -delete removes what it finds under each folder it starts from, and -fprint and its
      // kin write a file (no build's reading, #714, carried over in #712). What -exec runs comes
      // after it as a command of its own.
      const firstExpr = rest.findIndex(a => a.startsWith('-') || a === '(' || a === '!')
      const roots = firstExpr < 0 ? rest : rest.slice(0, firstExpr)
      for (let i = 0; i < rest.length; i++) {
        const a = rest[i] as string
        if (a === '-delete') {
          const names = findNames(rest.slice(firstExpr < 0 ? rest.length : firstExpr, i))
          for (const r of roots.length ? roots : ['.']) changed(r, 'remove', true, names)
        }
        else if (FIND_FILE_ACTIONS.has(a) && rest[i + 1] !== undefined) named(rest[++i] as string)
        else if (['-exec', '-execdir', '-ok', '-okdir'].includes(a)) {
          const end = rest.findIndex((w, j) => j > i && (w === ';' || w === '+'))
          i = end < 0 ? rest.length : end
        }
      }
    } else if (name === 'patch') {
      const { ops, opts } = operands(rest, new Set(['-i', '-p', '-d', '-o', '-r', '-B', '-D', '-F', '-V', '-z', '--input', '--directory', '--output']))
      // patch [file to patch [patch file]]: the first operand is written, as named.
      if (ops[0] !== undefined) named(ops[0])
      const patches = [opts.get('-i'), opts.get('--input'), ops[1], ...inputs].filter((p): p is string => typeof p === 'string' && p !== '')
      unnamed.push({ what: 'a patch', words: written, inputs: absAll(patches) })
    } else if (unpack) {
      // #3323: the folder unpacked into, each one named read from the one before it as tar reads
      // them, and from the folder the command runs in. One that cannot be worked out (a variable's
      // value, a cd that cannot be followed) is given as none, so each guard takes its cautious
      // reading, as for a download into a folder it cannot follow. It is `folder` too, so a guard
      // that places a write its words do not name by the folder it lands in (the area check) judges
      // the checkout unpacked into, never the session's own.
      let into: string | undefined = dir
      let intoWord = ''
      for (const f of unpack.folders) {
        into = into === undefined && !f.startsWith('/') && !f.startsWith('~') ? undefined : pathOf(f, into)
        intoWord = f.startsWith('/') || f.startsWith('~') || !intoWord ? f : `${intoWord.replace(/\/+$/, '')}/${f}`
      }
      // The archive is no file to read to find out: it is not text, so no guard is handed it.
      unnamed.push({ what: `an archive ${unpack.program} unpacks`, words: written, inputs: [], ...(into ? { into, folder: into } : {}) })
      // A member named on the command line is a write of that file where it lands: under the
      // folder named, as written where that folder cannot be worked out, so it still says so.
      for (const m of unpack.members) {
        const member = m.replace(/^\/+/, '')
        if (!member) continue
        if (!intoWord) named(member)
        else {
          const word = `${intoWord.replace(/\/+$/, '')}/${member}`
          add(word, into === undefined ? undefined : pathOf(`${into}/${member}`, into), undefined, `${(asWritten.get(intoWord) ?? intoWord).replace(/\/+$/, '')}/${member}`)
        }
      }
    } else {
      const g = git(args, c.env)
      onNoList = g === undefined
      // git changes files this reader names only for four of its subcommands (byGit): clean, reset,
      // stash and the rest take files away with no write or change given for them (#3478).
      if (g !== undefined) unsure = true
      // #3337: the folder git reads a relative path from. Told where its working folder is
      // (--work-tree, GIT_WORK_TREE), git reads one from the folder the command runs in when that is
      // inside the working folder, and from the top of the working folder when it is not (measured
      // with git 2.51.1); told only its repository, the folder it runs in is the working folder,
      // unless that repository keeps its own in its settings (core.worktree), which this reader
      // cannot see and a guard asks git for (`rev-parse --show-toplevel`).
      // Where the working folder cannot be known, the path stays in the folder the command runs in,
      // where it was placed before #3337: a working folder named by a value this reader cannot
      // follow, and either variable set by an earlier command on the line without standing on the
      // git command itself, which git reads only if it was exported. That path is a guess, kept
      // because the collision guard and winding down skip an entry with no path, so giving none
      // would have them judge fewer calls than before. A guard that must not act on the guess
      // holds for itself, from `git`'s reading of the command and the command's own text, as the
      // design round guard does.
      const gitFolder = (): string | undefined => {
        const at = g?.dir === undefined ? dir : pathOf(g.dir, dir)
        if (g === undefined || at === undefined) return at
        if ((g.gitDir === undefined && setBy.has('GIT_DIR')) || (g.workTree === undefined && setBy.has('GIT_WORK_TREE'))) return at
        if (g.workTree === undefined) return at
        const top = pathOf(g.workTree, at)
        if (top === undefined) return at
        return at === top || at.startsWith(top === '/' ? top : `${top}/`) ? at : top
      }
      if (g && (g.sub === 'apply' || g.sub === 'am')) {
        // Checked or summarised, a patch writes nothing.
        if (!g.args.some(a => ['--check', '--stat', '--numstat', '--summary'].includes(a))) {
          const at = g.dir === undefined ? dir : pathOf(g.dir, dir)
          const patches = [...operands(g.args, new Set(['-p', '-C', '--directory', '--exclude', '--include'])).ops, ...inputs]
          unnamed.push({ what: 'a patch', words: written, inputs: patches.map(p => pathOf(p, at)).filter((p): p is string => !!p) })
        }
      } else if (g?.sub) for (const [word, does, tree, from] of gitOwn(g.sub, g.args)) byGitAdd(word, gitFolder(), does, tree, from)
    }
    // A script file it runs (#1586): an interpreter's script operand (never one on standard input), or
    // a script run by its own name. Every word after it is the script's own argument, each given as a
    // file it may write. Since #4332, so is each other file a runner on RUNNERS runs: one the shell
    // itself runs with . or source, an awk or sed program file (its words after it the files it reads,
    // an awk assignment `n=1` among them no file), and one deno runs.
    // The script's word as the command reads it, variables read as their values.
    const deno = kind === 'deno' ? denoRunOf(args) : undefined
    const sourcedAt = startsAs(name, 'a sourced script file') ? sourcedScript(rest) : undefined
    const programFile = c.script && !c.script.stdin && c.program && 'unreadable' in c.program && startsAs(args[0], 'a program file') ? expand(c.script.files[c.script.files.length - 1] ?? '') : undefined
    const scriptFile =
      sourcedAt !== undefined ? rest[sourcedAt]
      : programFile !== undefined ? programFile
      : deno && 'file' in deno ? args[deno.file]
      : c.script && !c.script.stdin && !c.program ? expand(c.script.files[0] ?? '')
      : kind === undefined && runsDirectly(args[0]) ? args[0]
      : undefined
    // The word naming it, and what it is called.
    const scriptWord = sourcedAt !== undefined ? sourcedAt + 1
      : programFile !== undefined ? namingAt(args, programFile)
      : deno && 'file' in deno ? deno.file
      : kind === undefined ? 0
      : scriptFile === undefined ? -1 : args.indexOf(scriptFile, 1)
    const scriptWhat = sourcedAt !== undefined ? `a script file run with ${name}`
      : programFile !== undefined ? `${/^[aeiou]/.test(name) ? 'an' : 'a'} ${name} program file`
      : kind === undefined ? 'a script file run directly' : `a ${name} script file`
    // Each word a run is handed, as a path where its words name one. A pattern whose every pattern
    // character is quoted is marked `quoted` (#1951): the shell matched it against no file, so the
    // run is handed its characters as written. A loop's value handed on so (#2527) is given by those
    // characters, as the word spelled out is, since a guard names the one file it reads by them.
    // A word whose only expansions are sums the reader works out (#3070, `sums`) is handed on as one
    // of two known texts, the sum worked out (bash, zsh) or the word as typed (dash, ksh): both are
    // given, each as text, so a guard judges every file either spells and neither as a variable's
    // value. Only here, where each word is judged alone: a write the command itself makes is read by
    // the word's place among the others, so there it stays a word the shell fills in. A word holding
    // no `$[`, whose sums are all `$((...))` (#3088), is given only worked out: every shell works
    // that out, and none hands it on as typed.
    // A word that is a folder find starts from, in a command its -exec runs, is marked `found`
    // (#4014): {} stood there, so the run is handed each thing find finds at or under that folder,
    // one at a time, and a guard noting the files a run was handed must not take the folder for one.
    // The word alone is compared, as written and as the shell fills it in, so the value of an option
    // ({} after --file=) is marked, a word built around {} (`{}.bak`) is the path it spells, and a
    // word the command spells exactly as that folder is marked as if {} stood there.
    type Handed = NonNullable<ModKitWrites['runs']>[number]['args'][number]
    const stoodForFound = (w: string) => foundRoots.includes(w) || foundRoots.includes(asWritten.get(w) ?? w)
    const asText = (w: string): Handed => {
      const p = absolutePath(w, dir, home, true)
      const folder = p ? undefined : patternFolder(w, dir, home)
      return { word: w, ...(p ? { path: p } : {}), ...(folder ? { folder } : {}), unexpanded: true as const }
    }
    const handedOf = (words: readonly string[]): Handed[] =>
      words.flatMap((w): Handed[] => {
        const sum = sums.get(w)
        if (sum !== undefined) return w.includes('$[') ? [asText(w), asText(sum)] : [asText(sum)]
        const p = abs(w)
        const folder = p ? undefined : patternFolder(w, dir, home)
        return [{
          word: folder && quotedOnly(w) ? w : (asWritten.get(w) ?? w),
          ...(p ? { path: p } : {}),
          ...(folder ? { folder } : {}),
          ...(folder && quotedOnly(w) ? { quoted: true as const } : {}),
          ...(textOnly(w) ? { unexpanded: true as const } : {}),
          ...(stoodForFound(w) ? { found: true as const } : {}),
        }]
      })
    // The settings a run is given in front of it (#3093, Command.env), so a guard judging a script by
    // what it is handed sees what it reads from its environment too.
    const ranWith = c.env ? { env: c.env } : {}
    // bun's or node's test runner (#2823) runs no script file, so its words are read as a tool's below.
    const runner = kind === 'node' ? testRunner(name, args, scriptFile) : undefined
    if (scriptFile && !runner) {
      const words = scriptWord < 0 ? [] : scriptArgs(args.slice(scriptWord + 1)).filter(w => kind !== 'awk' || !AWK_ASSIGNS.test(w))
      const path = abs(scriptFile)
      runs.push({ what: scriptWhat, script: asWritten.get(scriptFile) ?? scriptFile, ...(path ? { path } : {}), args: handedOf(words), ...ranWith })
    }
    // A module python runs with -m, or a tool npx runs (#1682): what either writes cannot be read
    // before it runs, as a script file's cannot, so each is a run, the module or tool its `script`,
    // with no file of its own. So is bun's or node's test runner (#2823), and a tool of deno's
    // (#4332). A module is handed every word but an option's value it only reads (#1726), whatever
    // the module: no module is taken to change only what a flag tells it to (Dan, #4332: "Every
    // module"). So is a test runner on RUNNERS (Dan, #4332: "Include them now", "Add them"), typed as
    // its own program or run by npx, bunx, pnpm or deno too, whose run also carries `tests`, what its
    // flags alone say it changes (#2823). Each of these, and a script file, is a run even handed no
    // word (Dan, #4332: "Fix it in #4332"): what it starts writes what it likes either way. The one
    // exception is a tool whose own flags say it changes nothing it is handed (TOOL_EDITS, #1827):
    // prettier or eslint with no edit flag only prints, so it is no run, as before. With one
    // (`npx eslint --fix`) it rewrites the files it finds by itself, so it is a run handed none.
    const pyModule = startsAs(args[0], 'a module') ? readProgram(args, undefined).module : undefined
    const tool = runner ?? pyModule ?? (deno ? ('tool' in deno ? { name: deno.tool, args: deno.args } : undefined) : kind === undefined ? toolRunOf(name, args) : undefined)
    if (tool) {
      const named = toolName(tool.name)
      const flags = own(RUNNERS, named)?.flags
      const words = args.slice(tool.args)
      const every = scriptArgs(words, TOOL_READS.get(named))
      const byItsFlags = flags ? byFlags(flags, words, TOOL_READS.get(named)) : undefined
      // `args` holds every word `tests` holds: a file an output option names inside a word
      // (--cov-report=xml:cov.xml, -o cache_dir=out) is no word of `every`, and only the area check
      // judges `tests`, so each is handed on in `args` too, after the words as typed.
      const handed = handedOf(pyModule || flags ? [...every, ...(byItsFlags ?? []).filter(w => !every.includes(w))] : toolArgs(tool.name, words))
      const tests = byItsFlags ? { tests: handedOf(byItsFlags) } : {}
      const what = pyModule ? `a ${name} module run with -m`
        : runner || (!deno && name === named) ? `the test runner ${tool.name}`
        : named === 'deno eval' ? 'inline code deno runs'
        : deno ? 'a tool deno runs'
        : `a tool run through ${name}`
      const modes = TOOL_EDITS.get(named)
      if (handed.length || !modes || mayEdit(modes, words)) runs.push({ what, script: tool.name, tool: true, args: handed, ...tests, ...ranWith })
    }
    // #3478: a script file, a module, a tool, a test runner and a command xargs hands its words to
    // change files this reader gives no write or change for, whatever each is handed.
    if (scriptFile || tool || c.xargs) unsure = true
    // The second fix round of #3478. A link made here gives a place, or a file, a second name that
    // no comparing of paths shows. And an
    // rsync told to remove what it sent takes its sources away with no removal given for them.
    if (name === 'ln' || name === 'link' || (name === 'rsync' && rest.some(a => a === '--remove-source-files' || a === '--remove-sent-files'))) unsure = true
    // #3323: a program on none of the lists above, read by no rule of its own, is read as writing
    // each file it is handed, as a tool is: what it does with one cannot be read before it runs. It
    // is a run marked `unknown`, so each guard that judges a run's arguments judges these, and says
    // which program it did not know. Only a word that spells a path is handed on: one the reader
    // cannot place (a variable the command never sets, a pattern, a command's output), a file on
    // standard input and one handed over by xargs are not, since none was counted before Dan decided
    // (the count is in docs/mods-design.md). A program on the list of those that only read
    // (READ_ONLY) writes nothing, but in a form of it that writes a file or runs a program.
    // A command pipeline marks `unread` is already given as one, which every guard holds. One it
    // marks only because the reader stopped in it (#3491, READ_STOPPED) is still read by its words
    // here, as it was before it was marked: the count for #3491 found six recorded calls where the
    // mark alone would have taken this run away from the guards that judge it.
    if (onNoList && kind === undefined && !scriptFile && !tool && name && (!c.unread || READ_STOPPED.has(c.unread)) && !READ_BY_RULE.has(name)) {
      const reader = own(READ_ONLY, name)
      const writing = reader?.writes?.find(w => w.when(rest))
      if (!reader || writing) {
        const handed = handedOf(scriptArgs(rest)).filter(a => a.path !== undefined)
        const program = asWritten.get(args[0] as string) ?? (args[0] as string)
        // What a guard says of it after its own words (L111), kept here so every guard says the same:
        // why it was read as a writer, and what a person can do about it.
        const said = writing
          ? { why: `${name} with ${writing.form} ${writing.does}`, remedy: `Without ${writing.form}, ${name} only reads.` }
          : { why: `${program} is a program the mods do not know, so what it does with a file it is handed cannot be read before it runs`, remedy: `To only read a file, use a program the mods know only reads (${READ_EXAMPLES} and the others listed under "The programs that only read" in claude-config's docs/mods-design.md). If ${program} only reads too, ask Dan to add it to that list: only he may.` }
        if (handed.length) runs.push({ what: writing ? `${name} with ${writing.form}, which ${writing.does}` : NOT_KNOWN, script: program, tool: true, unknown: true, ...said, args: handed, ...ranWith })
      }
    }
    // A program the reader read (code.ts judged it): one that writes, runs a process or cannot be
    // read is a write the words do not name, and so is one that cannot be read at all (a script
    // piped in from curl). A shell reaches here only when its script could not be read, since the
    // reader gives one it could read as the commands it runs. A script file named as an operand is
    // not guessed at (#654); one fed on standard input names the file to read.
    const p = c.program
    const onStdin = `a ${name} script on standard input`
    if (c.script && !c.script.stdin) {
      // A script file named as an operand, or a program file (awk -f), is not guessed at.
    } else if (p && 'unreadable' in p) unnamed.push({ what: onStdin, words: written, inputs: [] })
    else if (c.verdict) {
      // Read as python reads it only where the shell cannot have changed it (#1165, #1171).
      const asWritten = c.asWritten === true
      // The files it writes, where its text names every one and each resolves from here (#830).
      const named = asWritten && c.verdict.does === 'write files' && c.language && p && 'text' in p ? codeTargets(c.language, p.text) : undefined
      const targets = named?.map(abs)
      const known = targets?.every((t): t is string => t !== undefined) ? { targets } : {}
      // Its text and the folder it runs in (#1151), so a guard reads the names in the program it runs,
      // never another command's heredoc data, and places a bare one where the program is, never in
      // the session's folder. The folder is left out where a cd before it cannot be followed.
      const read = p && 'text' in p ? { program: p.text } : {}
      // And, where its files are not all named, its code: what it holds only as data blanked (#1165),
      // so a guard reads the names it can open, never those a block it puts in a file quotes. Only
      // for a program the shell cannot have changed, as ask before saving reads one (#940).
      const code = !('targets' in known) && asWritten && c.language && p && 'text' in p ? codeOnly(c.language, p.text) : undefined
      // A program the judge reads as unreadable only for a module or file it loads by a computed name
      // (#2920), with no write, process or code built at run time in its own text: a guard asking only
      // what the text itself writes reads it as a static import, whose module no reader follows.
      // Only for a program the shell cannot have changed, as `code` is.
      const onlyLoads = c.verdict.does === 'unreadable' && asWritten && c.language && p && 'text' in p && codeVerdict(c.language, p.text, { besideLoads: true }) === undefined
      unnamed.push({ what: p && 'text' in p && p.stdin ? onStdin : `an inline ${name} script`, words: written, inputs: [], ...known, ...read, ...(code === undefined ? {} : { code }), ...(dir ? { folder: dir } : {}), ...(onlyLoads ? { onlyLoads: true as const } : {}) })
    }
    else if (c.script?.stdin) unnamed.push({ what: onStdin, words: written, inputs: absAll(c.script.files), script: true })
    // A command given its operands by xargs changes files no word names (#730).
    if (c.xargs && writer) unnamed.push({ what: `${name} given its files by xargs`, words: written, inputs: [] })
  }
  // A device a command reads (/dev/stdin, /dev/fd/0) is never an input (#1765): a guard reading one
  // waits for ever, so the call never runs. Taken out here, where every input is gathered, rather than
  // at each place one is named; the write stays, as one whose input cannot be known before it runs.
  const readable = unnamed.map(u => (u.inputs.some(isDevice) ? { ...u, inputs: u.inputs.filter(p => !isDevice(p)) } : u))
  for (const [f, name] of alone) {
    const given = name === null || textSets ? null : setBy.get(name)
    if (given?.length) f.values = given
  }
  const read: ModKitWrites = { files, changes, unnamed: readable, ...(byGit.length ? { byGit } : {}), ...(runs.length ? { runs } : {}), ...(stdout.length ? { stdout } : {}) }
  if (unsure) UNSURE.add(read)
  return { writes: read, folders }
}

// The options of git mv, rm, checkout and restore that take the next word as their value.
const GIT_VALUED = new Set(['-s', '--source', '--conflict', '--pathspec-from-file', '-b', '-B', '--orphan'])

/**
 * The files git itself changes for one of its subcommands (#1123), each as [word, what it does, the
 * whole of it, where a checkout or restore puts it back from (#1158)]: git mv's destination written (and, onto one name that may be a folder, the source's
 * own name inside it) and each source removed; git rm's paths removed (with -r, all under each),
 * from the index alone too with --cached, since that also leaves the file changed in git status; a
 * checkout of a path and a restore of the working tree writing what they name, all under each. A
 * dry run, a branch switch or creation, a checkout of one name (git may take it for a branch) and a
 * restore of the index alone name nothing.
 */
const gitOwn = (sub: string, args: readonly string[]): [string, 'write' | 'remove', boolean, string?][] => {
  const { ops, opts } = operands([...args], GIT_VALUED)
  const flags = [...opts.keys()]
  // An option by any of its names, a short one also inside a cluster (-rf).
  const has = (...names: string[]) => names.some(n => flags.includes(n) || (/^-[A-Za-z]$/.test(n) && flags.some(k => /^-[A-Za-z]{2,}$/.test(k) && k.includes(n.slice(1)))))
  if (sub === 'mv') {
    if (has('-n', '--dry-run') || ops.length < 2) return []
    const dest = ops[ops.length - 1] as string
    const sources = ops.slice(0, -1)
    const into = sources.length > 1 || dest.endsWith('/')
    // Onto one name that may be an existing folder, the name alone is given, never all under it,
    // which may hold another session's files; the source's own name inside it is given whole, as a
    // copy's is (#1123 lessons review, the reading #1108 settled for cp and mv).
    const dests: [string, 'write', boolean][] = into
      ? sources.map(s => [`${dest.replace(/\/+$/, '')}/${baseOf(s)}`, 'write', true])
      : [[dest, 'write', false], [`${dest}/${baseOf(sources[0] as string)}`, 'write', true]]
    return [...dests, ...sources.map((s): [string, 'remove', boolean] => [s, 'remove', true])]
  }
  if (sub === 'rm') {
    if (has('-n', '--dry-run')) return []
    const tree = has('-r')
    return ops.map((p): [string, 'remove', boolean] => [p, 'remove', tree])
  }
  // Where a checkout or restore puts each file back from (#1158), spelled as `git cat-file blob
  // <from>:<path>` reads it: one side of a conflict (':2' ours, ':3' theirs), else the ref named, else
  // the index (''), or HEAD for a restore of the index and the working tree together.
  const side = has('--ours') ? ':2' : has('--theirs') ? ':3' : undefined
  if (sub === 'checkout') {
    if (has('-b', '-B', '--orphan')) return []
    const dd = args.indexOf('--')
    const paths = dd >= 0 ? args.slice(dd + 1) : ops.slice(1)
    const from = side ?? (dd >= 0 ? operands(args.slice(0, dd), GIT_VALUED).ops[0] : ops[0]) ?? ''
    return paths.map((p): [string, 'write', boolean, string] => [p, 'write', true, from])
  }
  if (sub === 'restore') {
    const staged = has('-S', '--staged')
    if (staged && !has('-W', '--worktree')) return []
    const named = opts.get('--source') ?? opts.get('-s')
    const from = side ?? (typeof named === 'string' ? named : staged ? 'HEAD' : '')
    return ops.map((p): [string, 'write', boolean, string] => [p, 'write', true, from])
  }
  return []
}

// Whether two of git's changes are one: the same file, the same change, put back from the same place.
const sameGitChange = (a: { word: string; path?: string; does: string; from?: string }, b: { word: string; path?: string; does: string; from?: string }) =>
  a.does === b.does && a.from === b.from && (b.path ? a.path === b.path : !a.path && a.word === b.word)

// The words that change the folder a relative path is read against.
const MOVES = new Set(['cd', 'pushd', 'popd'])

// Whether two removals of one thing go to the same place (#3478): both moved by a mv to one
// destination, read the same way. One with nowhere to go (rm, find -delete, a packer) beside a move
// is no match, so a thing a command also removes outright is never said to have gone somewhere.
const sameTo = (a: ModKitChange['to'], b: ModKitChange['to']): boolean => (a === undefined || b === undefined ? a === b : a.word === b.word && a.path === b.path && a.into === b.into && a.keeps === b.keeps)

// #3478, the fix round. Where a mv puts a file is a claim about the disk once the whole command has
// run, and ask before saving words it as "can be moved back". At first the mark was dropped only
// when the same spelling of the same thing was removed again, so `mv notes/*.md archive/ && rm -rf
// archive` and `mv ~/notes/*.md gone/; rm $HOME/notes/*.md` both said the notes had been moved, and
// each deletes them. So the mark is settled once every line and substitution is read (settleMoves):
// it stays only where nothing else in the command can take the file from where the mv put it.
//
// Which commands made each write and change, kept beside them and never handed on: what a mv does
// to its own sources and its own destination is the move, and anything a second command does there
// is not.
const MADE_BY = new WeakMap<object, Set<object>>()
const madeBy = (entry: object, command: object) => {
  const by = MADE_BY.get(entry)
  if (by) by.add(command)
  else MADE_BY.set(entry, new Set([command]))
}
// What was read holding a command that changes files in a way no write or change is given for: git
// (every git command, the four subcommands in byGit included), a script file, a module, a tool, a
// command fed by xargs, a command that makes a link (ln, link), an rsync told to remove what it
// sent (--remove-source-files, --remove-sent-files), and a second write that cannot be found again.
const UNSURE = new WeakSet<ModKitWrites>()
// Whether one of two places is the other, is under it or holds it. A pattern stands for the folder
// it is matched in, since no name in that folder can be shown not to match it.
const isUnder = (a: string, b: string): boolean => a !== b && a.startsWith(b.endsWith('/') ? b : `${b}/`)
const onOneBranch = (a: string, b: string): boolean => a === b || isUnder(a, b) || isUnder(b, a)
const placeOfChange = (x: { path?: string; folder?: string }): string | undefined => x.path ?? x.folder
// Where a removal's mv may put it: the one path a source named outright has there, the whole folder
// for a pattern or a variable, and undefined for a folder no path names. None for a removal with no
// mark.
const landsOf = (m: ModKitChange): (string | undefined)[] => {
  if (m.to === undefined) return []
  const name = m.path === undefined ? undefined : baseOf(m.path)
  return m.to.path === undefined ? [undefined] : name === undefined ? [m.to.path] : m.to.into ? [`${m.to.path}/${name}`] : [m.to.path, `${m.to.path}/${name}`]
}
// macOS keeps /tmp, /var and /etc as links into /private, so each is one place under two names
// whatever is on the disk. Said the /private way. On a system where they are folders of their own
// this takes two places for one, which only ever takes a mark off.
const knownPlace = (path: string): string => path.replace(/^\/(tmp|var|etc)(?=\/|$)/, '/private/$1')
// Whether a write or change is where it may be on one branch with one of `places`: anywhere, for
// one with no place or a place that is not known.
const reachesFrom = (x: { path?: string; folder?: string }, places: readonly (string | undefined)[], where: (p: string | undefined) => string | undefined): boolean => {
  const at = where(placeOfChange(x))
  return at === undefined || places.some(p => p === undefined || onOneBranch(at, p))
}
// Every place a path is under, as isUnder reads it: the text before each slash in it, with and
// without that slash, but never the path itself. isUnder(a, b) holds exactly where b is one of
// these for a (#3626), which is what lets settleMoves look a branch up instead of comparing.
const holders = (a: string): string[] => {
  const out = new Set<string>()
  for (let i = a.indexOf('/'); i >= 0; i = a.indexOf('/', i + 1)) {
    out.add(a.slice(0, i))
    if (i + 1 < a.length) out.add(a.slice(0, i + 1))
  }
  return [...out]
}
/**
 * The writes or changes of a command filed by where they are (#3626), to say in a few steps what
 * settleMoves once found by holding every move against every entry: whether any entry made by a
 * command other than the move's own (none of its makers, or one the move was not made by) is
 * anywhere at all where a place is not known, has no place, or is on one branch with a place: at
 * it, holding it, or under it. Entries made by the same commands are filed once together, since
 * only who made them is asked of them, so a mv's thousands of sources are one entry to step over.
 */
const branchIndex = <T extends object>(entries: readonly T[], placeOf: (x: T) => string | undefined) => {
  // Each bucket keeps one entry's makers for each set of makers among its entries, undefined for
  // none, keyed by that set.
  type Bucket = Map<string, ReadonlySet<object> | undefined>
  const ids = new Map<object, number>()
  const id = (c: object) => {
    let n = ids.get(c)
    if (n === undefined) ids.set(c, (n = ids.size))
    return n
  }
  const all: Bucket = new Map()
  const placeless: Bucket = new Map()
  const at = new Map<string, Bucket>()
  const under = new Map<string, Bucket>()
  const file = (bucket: Bucket, key: string, by: ReadonlySet<object> | undefined) => {
    if (!bucket.has(key)) bucket.set(key, by)
  }
  const fileAt = (buckets: Map<string, Bucket>, place: string, key: string, by: ReadonlySet<object> | undefined) => {
    let bucket = buckets.get(place)
    if (!bucket) buckets.set(place, (bucket = new Map()))
    file(bucket, key, by)
  }
  for (const x of entries) {
    const by = MADE_BY.get(x)
    const key = by ? [...by].map(id).sort((a, b) => a - b).join(',') : 'none'
    const place = placeOf(x)
    file(all, key, by)
    if (place === undefined) file(placeless, key, by)
    else {
      fileAt(at, place, key, by)
      for (const h of holders(place)) fileAt(under, h, key, by)
    }
  }
  // Whether a bucket holds an entry made by another command than any of `own`.
  const another = (bucket: Bucket | undefined, own: ReadonlySet<object>): boolean => {
    if (!bucket) return false
    for (const by of bucket.values()) {
      compared++
      if (!by || [...by].some(c => !own.has(c))) return true
    }
    return false
  }
  return {
    reaches: (places: readonly (string | undefined)[], own: ReadonlySet<object>): boolean =>
      another(placeless, own) || places.some(p => (p === undefined ? another(all, own) : another(at.get(p), own) || another(under.get(p), own) || holders(p).some(h => another(at.get(h), own)))),
  }
}

/**
 * Takes `to` off every removal whose file the command, read whole, may not leave where its mv put
 * it (#3478). It stays only where all of this holds, and anything the reader cannot be sure of
 * takes it off, since a reader of `to` then says what was said before there was one:
 * - every command is one whose changes are all given as writes and changes: none is unread (eval, a
 *   command a value names, an alias, a trap), none writes what its words do not name (an inline
 *   program, a patch, an archive, what xargs feeds it), none is a run (a script, a tool, a program
 *   the reader does not know handed a file), none is git, none makes a link (ln, link), which gives
 *   a place a second name no path shows, and none is an rsync told to remove what it sent, which
 *   takes its sources away with no removal given for them;
 * - no other command removes or empties what may be the source under another spelling, or anything
 *   that may be where it lands, what holds that or what is under it. Places are compared as paths,
 *   so home spelled any way, a dot, a doubled slash and a cd are one place; a change with no place
 *   (a variable, a command's output, a loop's value) may be anywhere;
 * - no other command writes where it lands, since a write there replaces what was moved.
 * Where it lands is the one path a source named outright has there, and the whole folder for a
 * pattern or a variable, whose names cannot be told; a folder no path names is no place to compare
 * with, so any removal or write by another command takes the mark off. The order of the commands is
 * not read: one that runs before the mv counts as one after it does, the side that claims less.
 * A program the reader does not know that is handed no file is read as changing none, as it is
 * everywhere in this reader (#3323).
 *
 * This is a reading of the words, and it cannot be finished: one place has more names than paths
 * can show (a link, a path that climbs out of a linked folder with `..`, another case of a name
 * on a disk that ignores case). Until the third fix round the mark was settled a second time
 * against the disk (settleOnDisk), which followed links and still missed the other two. That is
 * gone: a reader that words anything by `to` must itself show the command holds nothing that could
 * take a file away, as ask before saving does (its rules.ts `moveAlone`), and may take this
 * settling only as the first of its reasons to say less.
 */
const settleMoves = (w: ModKitWrites): ModKitWrites => {
  const moved = w.changes.filter(c => c.to !== undefined)
  if (!moved.length) return w
  const blind = UNSURE.has(w) || w.unnamed.length > 0 || !!w.unread?.length || !!w.runs?.length || !!w.byGit?.length
  if (blind) {
    for (const m of moved) delete m.to
    return w
  }
  const where = (p: string | undefined): string | undefined => (p === undefined ? undefined : knownPlace(p))
  // #3626: every removal and every write is filed once by where it is, so each move asks only about
  // the places on its own branch, never every removal and write in turn, which made one mv of
  // thousands of sources take seconds.
  const removals = branchIndex(w.changes.filter(x => x.does === 'remove' || x.does === 'truncate'), x => where(placeOfChange(x)))
  const written = branchIndex(w.files, f => where(placeOfChange(f)))
  for (const m of moved) {
    const source = where(placeOfChange(m))
    const lands = landsOf(m).map(where)
    const own = MADE_BY.get(m)
    // Every change the reader gives was made by a command (madeBy), so a removal with none is never
    // met; read as it always was, each other entry held against it in turn.
    const byAnyone = (x: object) => (MADE_BY.get(x)?.size ?? 1) > 0
    const taken = own ? removals.reaches([source, ...lands], own) : w.changes.some(x => (compared++, x !== m && (x.does === 'remove' || x.does === 'truncate') && byAnyone(x) && reachesFrom(x, [source, ...lands], where)))
    const writtenOver = own ? written.reaches(lands, own) : w.files.some(f => (compared++, byAnyone(f) && reachesFrom(f, lands, where)))
    if (taken || writtenOver) delete m.to
  }
  return w
}

// Each change in `from` that `into` lacks is added to it: a path once, keeping what either says of it
// (a tree, an in place edit, a copy's sources and that it may land in a folder), so a substitution
// that edits or copies onto a file the line also writes is not reported as a plain write (lessons
// review of #972). A write its words do not name is kept once, since a heredoc never ended is read
// both as a body and as commands.
const merge = (into: ModKitWrites, from: ModKitWrites) => {
  // #3478: what one of the two cannot be sure of, the whole cannot; and a write or change both make
  // was made by the commands of both.
  if (UNSURE.has(from)) UNSURE.add(into)
  const alsoMadeBy = (had: object, other: object) => {
    for (const c of MADE_BY.get(other) ?? []) madeBy(had, c)
  }
  for (const f of from.files) {
    const had = into.files.find(x => (f.path ? x.path === f.path : !x.path && x.word === f.word))
    if (!had) {
      into.files.push(f)
      continue
    }
    alsoMadeBy(had, f)
    if (f.tree) had.tree = true
    if (f.edits) had.edits = true
    if (f.mayBeFolder) had.mayBeFolder = true
    if (f.shared) had.shared = true
    if (f.sources?.length) had.sources = [...new Set([...(had.sources ?? []), ...f.sources])]
    // #2171: values hold only where both writes of the word have them; the line's assignments never
    // reach a substitution's write.
    if (had.values && f.values) had.values = [...new Set([...had.values, ...f.values])]
    else delete had.values
  }
  for (const c of from.changes) {
    const had = into.changes.find(x => x.does === c.does && (c.path ? x.path === c.path : !x.path && x.word === c.word))
    if (!had) {
      into.changes.push(c)
      continue
    }
    alsoMadeBy(had, c)
    if (c.tree) had.tree = true
    // Where a mv puts it holds only where both say the same place (#3478), as within one line.
    if (!sameTo(had.to, c.to)) delete had.to
  }
  for (const u of from.unnamed) if (!into.unnamed.some(x => JSON.stringify(x) === JSON.stringify(u))) into.unnamed.push(u)
  for (const b of from.byGit ?? []) {
    const list = (into.byGit ??= [])
    if (!list.some(x => sameGitChange(x, b))) list.push(b)
  }
  for (const r of from.runs ?? []) {
    const list = (into.runs ??= [])
    if (!list.some(x => JSON.stringify(x) === JSON.stringify(r))) list.push(r)
  }
  for (const o of from.stdout ?? []) {
    const list = (into.stdout ??= [])
    if (!list.some(x => (o.path ? x.path === o.path : !x.path && x.word === o.word))) list.push(o)
  }
  addUnread(into, from.unread ?? [])
}
// Each command whose effect cannot be read (#3021), once for the same words, reason and folder.
const addUnread = (into: ModKitWrites, unread: readonly NonNullable<ModKitWrites['unread']>[number][]) => {
  for (const u of unread) {
    const list = (into.unread ??= [])
    if (!list.some(x => x.why === u.why && x.folder === u.folder && x.words.length === u.words.length && x.words.every((w, i) => w === u.words[i]))) list.push(u)
  }
}

// A command line's changes with those of every substitution the shell runs in it (#965), each given
// by the command reader in its place as the commands it runs (readLine, #974): in the line's text
// outside the heredoc bodies, in each body whose delimiter is unquoted (one never ended included,
// whose lines are read as commands too), and in a shell's own script, which the reader reads as the
// commands that shell runs. A substitution's commands are read as a command line of their own, the
// same way, so one inside it is read too, and a cd or a variable set inside it ends with it. Where
// the line changes folder, a relative path a substitution names is left as written (it may run
// before the cd or after); a variable the line sets is not followed into a substitution, so a path
// through one is left as written too.
// Each command is placed as `pipeline` places it (substitution, asWritten), so a program a
// substitution runs is one the shell may have changed here too (#1171: the write reader never
// marked one, so its `code` was given for it).
// A command the reader marks `unread` (#3021: eval, a command a value names, an alias, ssh, a trap
// whose text the shell expands, a word rtk's proxy splits) is given in `unread` with why, beside
// whatever its words still name: what it changes cannot be read, which is never the same as nothing.
// Each carries the folder it runs in, as an inline program does (#1151), so a guard can place the
// names in its words; left out where a cd before it cannot be followed.
const lineWrites = (line: Line, cwd: string | undefined, home: string, inSubstitution = false): ModKitWrites => {
  const cmds = line.filter((c): c is Command => !('sub' in c)).map(c => placed(c, inSubstitution))
  const { writes: out, folders } = readWrites(cmds, cwd, home)
  addUnread(
    out,
    cmds.flatMap((c, k) => {
      const folder = folders[k]
      return c.unread ? [{ words: c.words, why: c.unread, ...(folder ? { folder } : {}) }] : []
    }),
  )
  const at = cmds.some(c => MOVES.has(baseOf(c.words[0] ?? ''))) ? undefined : cwd
  for (const c of line) if ('sub' in c) merge(out, lineWrites(c.sub, at, home, true))
  return out
}

// Each command of a line, in the order `pipeline` flattens it, with the folder it runs in: a
// substitution's commands placed as lineWrites places them (in the line's folder, unknown where the
// line changes folder, since it may run before the cd or after).
const lineFolders = (line: Line, cwd: string | undefined, home: string, inSubstitution = false): { c: Command; folder: string | undefined }[] => {
  const cmds = line.filter((c): c is Command => !('sub' in c)).map(c => placed(c, inSubstitution))
  const { folders } = readWrites(cmds, cwd, home)
  const at = cmds.some(c => MOVES.has(baseOf(c.words[0] ?? ''))) ? undefined : cwd
  let n = 0
  return line.flatMap(c => {
    if ('sub' in c) return lineFolders(c.sub, at, home, true)
    const k = n++
    return [{ c: cmds[k] as Command, folder: folders[k] }]
  })
}

/**
 * The commands `pipeline` gives a Bash call, each with `folder`, the absolute folder it runs in
 * (#2000): `cwd`, or where a cd or pushd before it leaves the shell, followed by the write reader's
 * own reading of one (a relative or home folder, a variable the command set, a subshell's cd ending
 * with it); null where that cannot be followed (a variable the command did not set, cd -, a popd).
 * A reader asking about the folder a command acts on (is it live's question to GitHub about a merge)
 * asks this, so a `cd <other checkout> && ...` is never asked about in the session's folder (L237).
 * The folders are read with the assignments a reader otherwise drops, which `pipeline` gives only
 * when asked, so its commands are matched to these in order and handed on exactly as it gives them.
 * `opts` asks `pipeline` for more than the commands that run (#3093): with `assignments`, a command
 * that only sets a value (`T=x;`) is given too, as its assignments, with the folder it stands in.
 */
export const pipelineIn = (command: string, cwd: string, home: string, opts: ReadOptions = {}): (Command & { folder: string | null })[] => {
  const read =lineFolders(readLine(command, { assignments: true }), cwd, home)
  const same = (a: Command, b: Command) => a.words.length === b.words.length && a.words.every((w, i) => w === b.words[i])
  let at = 0
  return pipeline(command, opts).map(c => {
    while (at < read.length && !same(read[at]?.c as Command, c)) at++
    const found = read[at++]
    return { ...c, folder: found?.folder ?? null }
  })
}

/**
 * The shell Claude Code runs a Bash call in (#1834), from its environment: CLAUDE_CODE_SHELL where it
 * names a bash or zsh, which Claude Code takes over everything else (its own message on one that does
 * not: "is not a valid bash/zsh path, falling back to detection"), otherwise SHELL where it names one.
 * Otherwise Claude Code looks for one itself, which is not repeated here: undefined, read as a shell
 * that does not split words, as this reader always read every line before.
 */
export const callShell = (env: { CLAUDE_CODE_SHELL?: string | null; SHELL?: string | null }): string | undefined =>
  [env.CLAUDE_CODE_SHELL, env.SHELL].find((s): s is string => typeof s === 'string' && /^(?:bash|zsh)$/.test(s.split('/').pop() ?? ''))
/**
 * What a Bash call changes, read from its text: `$.modkit.writes`, and what its tests read. `shell`
 * is the shell the call runs in (callShell), which decides whether an unquoted value is split into
 * words (#1834: bash splits it, zsh does not).
 */
export const commandWrites = (command: string, cwd: string, home: string, shell?: string): ModKitWrites =>
  settleMoves(lineWrites(readLine(command, { assignments: true }, splitsWords(shell) ? { splits: true } : {}), cwd, home))
