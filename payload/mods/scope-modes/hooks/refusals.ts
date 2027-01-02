import type { ModKitWrites } from '../.claude-plugin/types/mod-kit/index.d.ts'
import { startFailKind } from './driver.ts'
import type { Cmd } from './nobuild.ts'
import { commandField, isCommandTool } from './commandtools.ts'
import { GIT_LOCAL_READS } from './overnight.ts'

// What the morning report needs from a call auto mode's check refused while asleep (#3158). On the
// night of 16 Nov 2026 the check was unavailable for hours and the report listed 340 refusals one by
// one, every one later done, so the few that needed Dan would have been buried. The report folds the
// refusals the check gave no verdict on into one counted line and lists on its own each one it cannot
// show was done: one that did more than read, and that no later identical call ran. So each refusal
// note says whether the check gave a verdict, which call it was (its toolUseId, matched to a later
// identical call by callKey), what it was, and whether it only read. Every judgement here leans one
// way: what is not certainly a read is not one, so a refusal that needs Dan stays listed.

const canonical = (v: unknown): unknown =>
  Array.isArray(v) ? v.map(canonical) : v && typeof v === 'object' ? Object.fromEntries(Object.keys(v).sort().map(k => [k, canonical((v as Record<string, unknown>)[k])])) : v

// The rtk rewrite hook writes rtk in front of a command it shortens the output of, so the input a
// refusal carries and the one a later call carries may differ only by it. rtk proxy is left as
// written: it is a different spelling a person or Claude chose.
const RTK = /^\s*rtk\s+(?!proxy\b)/

/** Which call this is, for matching a refusal to a later identical call: the tool and its input. */
export const callKey = (tool: string, args: Record<string, unknown>): string => {
  const field = commandField(tool)
  const typed = field === undefined ? undefined : args[field]
  const a = field !== undefined && typeof typed === 'string' ? { ...args, [field]: typed.replace(RTK, '') } : args
  return JSON.stringify([tool, canonical(a)])
}

// Tools that only read, by their name alone.
const READ_TOOLS: ReadonlySet<string> = new Set(['Read', 'Grep', 'Glob', 'LS', 'NotebookRead', 'WebFetch', 'WebSearch', 'ToolSearch'])
// Programs that only read and print, given no redirect (mod-kit's writes reader finds one), each with
// a judge of its arguments where some option makes it write or run something.
const always = () => true
const noneOf = (bad: readonly string[]) => (args: readonly string[]) => !args.some(a => bad.some(b => a === b || a.startsWith(`${b}=`)))
const READ_PROGRAMS: ReadonlyMap<string, (args: readonly string[]) => boolean> = new Map([
  ...['cat', 'head', 'tail', 'ls', 'wc', 'pwd', 'stat', 'which', 'echo', 'printf', 'basename', 'dirname', 'realpath', 'readlink', 'du', 'df', 'diff', 'cmp', 'comm', 'cut', 'tr', 'nl', 'grep', 'egrep', 'fgrep', 'test', '[', 'true', 'false', 'cd', 'jq', 'shasum', 'md5', 'column'].map(p => [p, always] as const),
  // file -C, alone or in a cluster of short options, compiles a magic file, and so does --compile,
  // which file takes any start of (--comp). rg runs a program with --pre and with --hostname-bin.
  // The write reader raises these forms too, but only where a word spells a path (readsOnly).
  ['file', (args: readonly string[]) => !args.some(a => /^-[A-Za-z0-9]*C/.test(a) || (a.length >= 3 && '--compile'.startsWith(a)))],
  ['rg', (args: readonly string[]) => !args.some(a => a.startsWith('--pre') || a.startsWith('--hostname-bin'))],
  ['find', noneOf(['-exec', '-execdir', '-ok', '-okdir', '-delete', '-fprint', '-fprint0', '-fprintf', '-fls'])],
  ['sort', (args: readonly string[]) => !args.some(a => a.startsWith('--output') || /^-[A-Za-z]*o/.test(a))],
  // #3192: widened only from rows a real night's report listed on their own, each in the form seen.
  ['gh', (args: readonly string[]) => ghPrViewJson(args)],
])

// A pull request view printing JSON (#3192, the night of 18 Nov 2026): `gh pr view [number] --json
// fields`, with nothing beside it but --repo or -R. Every other option is no read here, --web
// (which opens a browser) and those no night has shown alike, and so is every other subcommand.
const GH_VALUE_OPTIONS: ReadonlySet<string> = new Set(['--json', '--repo', '-R'])
const ghPrViewJson = (args: readonly string[]): boolean => {
  if (args[0] !== 'pr' || args[1] !== 'view') return false
  let json = false
  let positional = 0
  for (let i = 2; i < args.length; i++) {
    const a = args[i] as string
    const name = a.split('=')[0] as string
    if (GH_VALUE_OPTIONS.has(name) && a.startsWith('--') && a.includes('=')) json ||= name === '--json'
    else if (GH_VALUE_OPTIONS.has(a) && i + 1 < args.length) {
      json ||= a === '--json'
      i++
    } else if (a.startsWith('-')) return false
    else if (++positional > 1) return false
  }
  return json
}

// A git config that only gets one value (#3192, the night of 22 Nov 2026): `git config --get key
// [value-pattern]`, --get its only option. Setting, unsetting, adding, editing and every option no
// night has shown are no read.
const gitConfigGets = (args: readonly string[]): boolean => {
  const options = args.filter(a => a.startsWith('-'))
  const words = args.length - options.length
  return options.length === 1 && options[0] === '--get' && words >= 1 && words <= 2
}
// What may stand before a git subcommand that reads: a folder to run in, or an option that only quiets git.
const GIT_QUIET: ReadonlySet<string> = new Set(['--no-pager', '-P', '--no-optional-locks'])
const GIT_READS: ReadonlySet<string> = new Set([...GIT_LOCAL_READS, 'status'])
const base = (w: string | undefined) => (w ?? '').split('/').pop() ?? ''

const gitReads = (c: Cmd): boolean => {
  const g = c.git
  if (!g?.sub || !(GIT_READS.has(g.sub) || (g.sub === 'config' && gitConfigGets(g.args))) || base(c.words[0]) !== 'git') return false
  // git takes any unambiguous start of a long option, so --outp and --out are --output too.
  if (g.args.some(a => {
    const name = a.split('=')[0] as string
    return name.length >= 3 && '--output'.startsWith(name)
  })) return false
  const before = c.words.slice(1, c.words.length - g.args.length - 1)
  for (let i = 0; i < before.length; i++) {
    if (before[i] === '-C' && i + 1 < before.length) i++
    else if (!GIT_QUIET.has(before[i] as string)) return false
  }
  return true
}

/**
 * What mod-kit's write reader calls a run of a program on none of its lists (its NOT_KNOWN, given in
 * the kit's types under `runs`). Written here because a mod's hooks cannot load mod-kit's; the
 * suite holds the two together.
 */
export const READER_DOES_NOT_KNOW = 'a program the write reader does not know'

export const commandReads = (c: Cmd): boolean => {
  if (c.unread || c.verdict || c.script || c.xargs || c.language || c.program || c.heredocs?.length || c.derived?.some(d => d !== null)) return false
  if ((c.behind ?? []).some(b => b !== 'rtk')) return false
  if (c.git) return gitReads(c)
  const judge = READ_PROGRAMS.get(base(c.words[0]))
  return judge !== undefined && judge(c.words.slice(1))
}

/**
 * Whether a call only reads: a tool that reads by its name, or a command tool's call whose every command is a
 * known read and in which mod-kit's writes reader finds no write, change or run. One kind of run
 * decides nothing: a program the reader does not know, under its plain label, when this file's own
 * list holds it. Every other run, write or change makes the call no read, and so does anything else.
 */
export const readsOnly = (tool: string, commands: readonly Cmd[], writes: ModKitWrites): boolean => {
  if (READ_TOOLS.has(tool)) return true
  if (!isCommandTool(tool) || !commands.length) return false
  const w = writes
  // The write reader marks two kinds of run `unknown` (#3323), each handed a word that spells a
  // path. A program on none of its lists, under its plain label, decides nothing here when this
  // file's own list of programs that only read (READ_PROGRAMS) holds it. Neither list holds all of
  // the other: this one has basename, dirname, pwd, nl, md5 and others the reader does not list,
  // and the reader's has cksum, ps, lsof, mdls and others this one lacks. So the filter drops only
  // a run of a program this list holds, which the list then judges below; a program only the
  // reader lists is no read here either, because every command is judged against this list alone
  // (commandReads). Every other one stays and makes the call no read: a
  // program on neither list, and a form of a program the reader lists that writes a file or runs a
  // program (`file -C`, `rg --hostname-bin`), whose `what` names the form. So a form the reader
  // learns later is no read here with no change to this file.
  const runs = (w.runs ?? []).filter(r => !(r.unknown && r.what === READER_DOES_NOT_KNOW && READ_PROGRAMS.has(base(r.script))))
  if (w.files.length || w.changes.length || w.unnamed.length || w.byGit?.length || runs.length || w.stdout?.length || w.unread?.length) return false
  return commands.every(commandReads)
}

const WHAT_MAX = 160
const short = (s: string) => {
  const line = s.split('\n').map(l => l.trim()).find(Boolean) ?? ''
  return line.length > WHAT_MAX ? `${line.slice(0, WHAT_MAX - 3)}...` : line
}
/** What a call was, in a few words: its command, the file it writes, or its description. */
export const whatOf = (args: Record<string, unknown>): string => {
  for (const k of ['command', 'file_path', 'notebook_path', 'description', 'url', 'pattern', 'query']) {
    const v = args[k]
    if (typeof v === 'string' && v.trim()) return short(v)
  }
  return ''
}

export type RefusalNote = { tool: string; text: string; reason: string; noVerdict?: true; toolUseId: string; what: string; read?: true }

/**
 * The fields of a `failed` note for a refusal by auto mode's check. `noVerdict` only when its reason
 * says the check gave none (driver.ts startFailKind, the one reader of those words); `read` only when
 * readsOnly said so.
 */
export const refusalNote = (tool: string, args: Record<string, unknown>, toolUseId: string, reason: string, read: boolean): RefusalNote => ({
  tool,
  text: `the auto mode classifier refused ${tool}: ${reason}`,
  reason,
  ...(startFailKind(reason) === 'no-verdict' ? { noVerdict: true as const } : {}),
  toolUseId,
  what: whatOf(args),
  ...(read ? { read: true as const } : {}),
})
