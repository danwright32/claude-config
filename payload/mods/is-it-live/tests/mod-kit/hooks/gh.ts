import { pipeline, redirectAt, type Command } from './commands.ts'
import { SHELLS } from './program.ts'
import { ghRepo, linkRepo } from './repo.ts'

// The one reading of a gh command's arguments (#834, moved here from scope-modes in #961): every
// overnight gh decision, the merge judge and no build's reading of gh api go through it, so a
// spelling read one way here cannot be read another way there. gh parses its flags as pflag does,
// so this does too: `--flag=value` and `--flag value`, a short flag's value attached (`-XDELETE`,
// `-Rowner/x`, `-fkey=val`) or apart, and short flags that take no value clustered (`-sd`). Whether
// a short flag takes a value depends on the command (`-m` is a milestone to `gh pr create` and a
// merge to `gh pr merge`), so the value flags are known per subcommand and action. Every repository
// it names is read by repo.ts's ghRepo, the one reading of a repository as gh spells one.

export type GhArgs = {
  /** The subcommand (`pr`, `issue`, `api`) and its action (`merge`, `comment`); empty when absent. */
  sub: string
  act: string
  /** Each flag as gh reads it, long or short, with its value, or true for one that takes none. */
  flags: { name: string; value: string | true }[]
  /** Every word that is not a flag or a flag's value, after the subcommand and action. */
  positionals: string[]
  /**
   * The repository the command names itself, as owner/name in lower case: for `gh pr` and `gh
   * issue`, a github.com link standing where the pull request or issue is named; else -R or
   * --repo, else a github.com link among its positionals, else (for `gh repo`) an owner/name
   * positional.
   * Undefined when it names none, so gh takes GH_REPO or the checkout's; null when it names one
   * that cannot be read.
   */
  named?: string | null
  /** A flag before the subcommand that is not one of gh's known global flags: nothing it does can be said. */
  unreadable: boolean
  /** For `gh api`, what it sends and where. */
  api?: GhApi
}

/**
 * A `gh api` call's method and endpoint as gh reads them: GET unless -X says otherwise or a field
 * or input is sent, which makes it a POST. `fields` are the values its -f and -F fields send
 * (`force=true`); `input` whether --input sends a body this reader cannot see. `repo` the
 * repository its endpoint names (`repos/<owner>/<name>/...`), as owner/name in lower case:
 * undefined for an endpoint outside repos/ or gh's own placeholders for the current repository
 * ({owner}/{repo}), so the checkout decides; null for one that cannot be read. `query` the GraphQL
 * document its query field sends, null when it cannot be read: none given, a body from --input, or
 * `-F query=@file`, which gh reads from that file.
 */
export type GhApi = { method: string; endpoint: string | undefined; fields: string[]; input: boolean; repo?: string | null; query: string | null }

// gh's global flags that take no value, allowed before the subcommand.
const GLOBAL_BOOLEANS = new Set(['--help', '-h', '--version'])

// The short flags that take a value, by subcommand and action; `*` is any action.
const SHORT_VALUES: Record<string, Record<string, string>> = {
  api: { '*': 'XfFHpqt' },
  pr: { merge: 'RbFtA', review: 'RbF', comment: 'RbF', create: 'RbFtlmapBHrTq', edit: 'RbFtmapBr', close: 'Rc', '*': 'RbFtlmapBHLqsSAT' },
  issue: { comment: 'RbF', create: 'RbFtlmapT', edit: 'RbFtmap', close: 'Rcr', '*': 'RbFtlmapLqsSAT' },
  '*': { '*': 'RbFtlmapBHLqsSAT' },
}
const LONG_VALUES = new Set([
  '--repo', '--body', '--body-file', '--title', '--label', '--milestone', '--assignee', '--project', '--base', '--head', '--reviewer', '--template',
  '--add-label', '--remove-label', '--add-assignee', '--remove-assignee', '--add-project', '--remove-project', '--add-reviewer', '--remove-reviewer',
  '--method', '--field', '--raw-field', '--header', '--input', '--jq', '--preview', '--cache', '--hostname', '--json', '--limit', '--state', '--search',
  '--author', '--subject', '--author-email', '--match-head-commit', '--reason', '--branch', '--ref', '--workflow', '--notes', '--notes-file',
  '--target', '--description', '--color', '--name', '--event', '--user', '--status', '--commit',
])
const shortValuesFor = (sub: string, act: string): string => {
  const s = SHORT_VALUES[sub] ?? SHORT_VALUES['*'] as Record<string, string>
  return s[act] ?? s['*'] ?? (SHORT_VALUES['*'] as Record<string, string>)['*'] as string
}

const QUOTED_OUTPUT = /^(?:\d*|&)>>?\|?(?:[^>|&]|&[^\d-])/
const TWO_DIGIT_DESCRIPTOR = /^\d{2,}[<>]/
const certainRedirectAt = (words: readonly string[], k: number): number => {
  const taken = redirectAt(words, k)
  const word = words[k] as string
  if (!taken || QUOTED_OUTPUT.test(word) || TWO_DIGIT_DESCRIPTOR.test(word)) return 0
  if (taken === 1) return 1
  const target = words[k + 1]
  return target === undefined || target.startsWith('-') || redirectAt(words, k + 1) ? 0 : taken
}

/** A gh command's words, `gh` first (by name or path), read as gh reads them; undefined when the words are no gh command. */
export const ghArgs = (words: readonly string[]): GhArgs | undefined => {
  if ((words[0] ?? '').split('/').pop() !== 'gh') return undefined
  const flags: GhArgs['flags'] = []
  const plain: string[] = []
  // Global flags may come before the subcommand (`gh -R other/x pr close 5`): the known ones are
  // read with their values, so a value is never taken for the subcommand; any other flag there
  // makes the call unreadable, so the repository it reaches cannot be said (L75).
  const rest = words.slice(1) as string[]
  let unreadable = false
  let lead = 0
  for (; lead < rest.length; lead++) {
    const w = rest[lead] as string
    const taken = certainRedirectAt(rest, lead)
    if (taken) {
      lead += taken - 1
      continue
    }
    if (!w.startsWith('-')) break
    // Each read here, once, as the global flag it is, never again by the subcommand's own table.
    if (w === '-R' || w === '--repo') flags.push({ name: w, value: (rest[++lead] as string | undefined) ?? true })
    else if (w.startsWith('--repo=')) flags.push({ name: '--repo', value: w.slice('--repo='.length) })
    else if (/^-R./.test(w)) flags.push({ name: '-R', value: w.slice(2) })
    else if (GLOBAL_BOOLEANS.has(w)) flags.push({ name: w, value: true })
    else unreadable = true
  }
  // The subcommand and action are then the first two words that are not flags.
  const subAt = rest.findIndex((w, n) => n >= lead && !w.startsWith('-'))
  const sub = subAt < 0 ? '' : (rest[subAt] as string)
  // The repository flag is one gh takes between the subcommand and the action (`gh pr -R o/r merge
  // 5`), so it is passed over there with its value, which is then never taken for the action. The
  // loop below reads it as the flag it is.
  let past = subAt + 1
  for (; subAt >= 0 && past < rest.length; past++) {
    const w = rest[past] as string
    const taken = certainRedirectAt(rest, past)
    if (taken) past += taken - 1
    else if (w === '-R' || w === '--repo') past++
    else if (!w.startsWith('--repo=') && !/^-R./.test(w)) break
  }
  const actAt = sub === 'api' || subAt < 0 ? -1 : rest.findIndex((w, n) => n >= past && !w.startsWith('-'))
  const act = actAt < 0 ? '' : (rest[actAt] as string)
  // gh takes the action straight after the subcommand. Any other flag between them could pass its
  // own value off as the action (`gh pr --body view close`), so the call cannot be read (#834 review).
  if (actAt > past) unreadable = true
  const shortValues = shortValuesFor(sub, act)
  // The global flags before the subcommand are read above, so this reading starts past them.
  let k = lead
  // A flag that takes a value takes the next word whatever it starts with, as gh does
  // (`--body "- fixed X"`, `--body-file -`).
  const takeNext = (): string => rest[++k] as string
  let ended = false
  for (; k < rest.length; k++) {
    if (k === subAt || k === actAt) continue
    const w = rest[k] as string
    const taken = certainRedirectAt(rest, k)
    if (taken) {
      k += taken - 1
      continue
    }
    if (ended) {
      plain.push(w)
      continue
    }
    if (w === '--') {
      ended = true
      continue
    }
    if (w.startsWith('--')) {
      const eq = w.indexOf('=')
      const name = eq < 0 ? w : w.slice(0, eq)
      if (eq >= 0) flags.push({ name, value: w.slice(eq + 1) })
      else if (LONG_VALUES.has(name) && k + 1 < rest.length) flags.push({ name, value: takeNext() })
      else flags.push({ name, value: true })
      continue
    }
    if (w.startsWith('-') && w.length > 1) {
      // A cluster: each letter a flag, until one that takes a value, which takes the rest of the
      // word, or the next word when it is the last letter.
      for (let j = 1; j < w.length; j++) {
        const letter = w[j] as string
        const name = `-${letter}`
        if (shortValues.includes(letter)) {
          const attached = w.slice(j + 1)
          if (attached) flags.push({ name, value: attached })
          else if (k + 1 < rest.length) flags.push({ name, value: takeNext() })
          else flags.push({ name, value: true })
          break
        }
        flags.push({ name, value: true })
      }
      continue
    }
    plain.push(w)
  }
  const out: GhArgs = { sub, act, flags, positionals: plain, unreadable }
  const named = unreadable ? null : namedRepo(sub, flags, plain)
  if (named !== undefined) out.named = named
  if (sub === 'api') out.api = apiOf(out)
  return out
}

const namedRepo = (sub: string, flags: GhArgs['flags'], positionals: string[]): string | null | undefined => {
  // gh acts on the pull request or the issue a link names whatever -R says (measured on gh 2.88.1
  // for `gh pr` and `gh issue`), so where the word gh takes for one is a link, the link's
  // repository is the one named, and the flag's would be another repository's (#4873).
  if (sub === 'pr' || sub === 'issue') {
    const linked = linkRepo(positionals[0])
    if (linked !== null) return ghRepo(linked)
  }
  const r = flags.filter(f => f.name === '-R' || f.name === '--repo').pop()
  if (r) return typeof r.value === 'string' ? ghRepo(r.value) : null
  for (const p of positionals) {
    const linked = linkRepo(p)
    if (linked !== null) return ghRepo(linked)
  }
  if (sub === 'repo') {
    const p = positionals[0]
    if (p !== undefined) return ghRepo(p)
  }
  return undefined
}

/** The value of a flag gh read, by any of its names (the last one given wins, as in gh); undefined when absent. */
export const flagOf = (a: GhArgs, ...names: string[]): string | true | undefined => a.flags.filter(f => names.includes(f.name)).pop()?.value

/** Whether any of these flags was given. */
export const hasFlag = (a: GhArgs, ...names: string[]): boolean => a.flags.some(f => names.includes(f.name))

// The merge helper (payload/hooks/lib/merge-when-ready.sh) merges by `gh pr merge` inside a script
// no reader sees, handing it every word after its own name. It is found here alone (#1251: scope
// modes and is it live each found it by its file's name themselves), in one command as the pipeline
// reader gives it, its wrappers (rtk, env, sudo, nohup, timeout, xargs, find -exec) already taken off
// and a shell's -c read as the commands it runs. Only a command that RUNS it counts (Dan,
// 2026-10-16, narrowing the overnight merge ban): its file as the program, or as the script a shell,
// `source` or `.` runs. One that reads or names the file (cat, grep, an editor, an argument to
// another script) runs nothing. One that may run it but cannot be read for certain (a program or a
// shell's script that is a variable, a substitution, a pattern or xargs' input, a shell fed what it
// cannot read, eval of a variable, inline code that runs a process and names the helper) counts as
// running it, its reading `unreadable` with a repository that cannot be told (null).
//
// A merge the command's own words do not run is read here too (#3036), since a mod asking `gh` of
// those words is told they are no gh command. eval's text is a line of its own: the helper it runs
// (as before) or the `gh pr merge` it runs, read as gh reads it. Behind ssh the merge is another
// machine's, in a repository nobody here can name, and in an alias being set it runs later, with
// words nobody has typed yet (`alias g=gh` is finished by `g pr merge 12`), so each of those is a
// merge that cannot be read. `builtin` runs the eval, alias, source or `.` after it.
const MERGE_HELPER =/(?:^|\/)merge-when-ready\.sh$/i
const MERGE_HELPER_NAMED = /merge-when-ready/i
// A word whose value the shell decides: a substitution anywhere, or a variable in its last part
// (`$VENV/bin/python` is a python whatever $VENV is); for a file a shell runs, a pattern or xargs'
// placeholder too (a program named `[` is the test command, never a pattern).
const substituted = (w: string): boolean => /`|\$\(/.test(w)
const unknownProgram = (w: string): boolean => substituted(w) || (w.split('/').pop() ?? '').includes('$')
const unknownFile = (w: string): boolean => substituted(w) || /[$*?[{]/.test(w.split('/').pop() ?? '')
const RUNNERS = new Set([...SHELLS, 'fish'])
const SOURCES = new Set(['source', '.'])
type HelperCommand = Pick<Command, 'words' | 'script' | 'program' | 'xargs' | 'verdict'>

/** A merge that may run but cannot be read for certain: `gh pr merge` in a repository that cannot be told. */
const unsure = (): GhArgs => ({ ...(ghArgs(['gh', 'pr', 'merge']) as GhArgs), named: null, unreadable: true })
const expands = (w: string): boolean => /[$`]/.test(w)

// Words read as the `gh pr merge` they run: as gh reads them, or one that cannot be read where gh's
// own flags cannot be, or where the shell fills in the subcommand or the action. With `begun`, for
// an alias, words that only start one count as well (`gh`, `gh -R o/r`, `gh pr`): what is typed
// after the alias later finishes them.
const ghMerge = (words: readonly string[], begun = false): GhArgs | undefined => {
  const g = ghArgs(words)
  if (!g) return undefined
  if (g.unreadable || expands(g.sub) || expands(g.act)) return unsure()
  if (g.sub === 'pr' && g.act === 'merge') return begun ? unsure() : g
  return begun && (g.sub === '' || (g.sub === 'pr' && g.act === '')) ? unsure() : undefined
}

// The merge a line of text runs once a shell reads it (eval's text, the line ssh hands another
// machine, an alias's text): the helper's or gh's own. More than one is no one answer about which
// repository is reached, so it cannot be read.
const mergeIn = (text: string, begun = false): GhArgs | undefined => {
  const found: GhArgs[] = []
  for (const inner of pipeline(text)) {
    const m = mergeHelperArgs(inner) ?? ghMerge(inner.words, begun)
    if (m) found.push(m)
  }
  return found.length > 1 ? unsure() : found[0]
}

// ssh's options (OpenSSH's ssh(1)): those taking a value, attached or as the next word, and those
// taking none. It reads them before the host and again after it, and the words left are the line
// the other machine's shell runs, joined by spaces. Null where an option is none it knows, so where
// that line starts cannot be told; undefined when it runs no command there.
const SSH_VALUES = 'BbcDEeFIiJLlmOoPpQRSWw'
const SSH_FLAGS = '1246AaCfGgKkMNnqsTtVvXxYy'
const sshLine = (words: readonly string[]): string | null | undefined => {
  let i = 1
  let ended = false
  // Past its options: false at one it does not know. `--` ends them, after the host as well.
  const options = (): boolean => {
    for (; i < words.length; i++) {
      const w = words[i] as string
      if (w === '--') {
        i++
        ended = true
        return true
      }
      if (!w.startsWith('-') || w === '-') return true
      for (let j = 1; j < w.length; j++) {
        const letter = w[j] as string
        if (SSH_VALUES.includes(letter)) {
          if (j === w.length - 1) i++
          break
        }
        if (!SSH_FLAGS.includes(letter)) return false
      }
    }
    return true
  }
  if (!options()) return null
  i++
  if (!ended && !options()) return null
  return i < words.length ? words.slice(i).join(' ') : undefined
}

/**
 * The `gh pr merge` a command runs through the merge helper, read as gh reads it; undefined when it
 * runs no helper. Since #3036 also the `gh pr merge` in eval's text, and one behind ssh or in an
 * alias being set, which cannot be read.
 */
export const mergeHelperArgs = (c: HelperCommand): GhArgs | undefined => {
  // `builtin` runs the builtin after it: eval, alias, source and `.` are each one.
  const words = c.words[0] === 'builtin' ? c.words.slice(1) : c.words
  const program = words[0]
  if (program === undefined) return undefined
  const ran = (at: number) => ghArgs(['gh', 'pr', 'merge', ...words.slice(at + 1)]) as GhArgs
  // xargs adds words from its input after those written, which may name another repository.
  const ranAt = (at: number) => (c.xargs ? unsure() : ran(at))
  if (MERGE_HELPER.test(program)) return ranAt(0)
  if (unknownProgram(program)) return unsure()
  const name = program.split('/').pop() as string
  // What eval runs, read as a line of its own.
  if (name === 'eval') return mergeIn(words.slice(1).join(' '))
  if (name === 'ssh') {
    // xargs adds words from its input after those written, which may be the line it runs.
    if (c.xargs) return unsure()
    const line = sshLine(words)
    // Where the line starts cannot be told: each word may start it.
    const lines = line === null ? words.slice(1).map((_, k) => words.slice(k + 1).join(' ')) : line === undefined ? [] : [line]
    return lines.some(l => mergeIn(l)) ? unsure() : undefined
  }
  if (name === 'alias') {
    // Each alias it sets, `name=text`: its text is what a later word runs.
    const texts = words.slice(1).filter(w => !/^[-+]/.test(w) && w.includes('=')).map(w => w.slice(w.indexOf('=') + 1))
    return texts.some(t => mergeIn(t, true)) ? unsure() : undefined
  }
  if (RUNNERS.has(name) || SOURCES.has(name)) {
    // The file it runs: the reader's script, else (for source, ., and a shell it does not know) its
    // first operand.
    const operand = words.slice(1).find(w => !w.startsWith('-'))
    const files = c.script?.files ?? (operand !== undefined ? [operand] : [])
    const helper = files.find(f => MERGE_HELPER.test(f))
    if (helper !== undefined) {
      // Fed on standard input, the words after it are not what it is handed.
      const at = c.script?.stdin ? -1 : words.indexOf(helper)
      return at < 0 ? unsure() : ranAt(at)
    }
    if (files.some(unknownFile)) return unsure()
    if (c.program && 'unreadable' in c.program) return unsure()
    if (c.xargs && !files.length) return unsure()
    return undefined
  }
  // Inline code that runs a process (or cannot be read) and names the helper.
  if (c.verdict && c.verdict.does !== 'write files' && c.program && 'text' in c.program && MERGE_HELPER_NAMED.test(c.program.text)) return unsure()
  return undefined
}

const FIELD_FLAGS = ['-f', '-F', '--field', '--raw-field']
const API = 'https://api.github.com/'
const PLACEHOLDER = /^(?:\{owner\}|:owner|\{repo\}|:repo)$/

// The repository an endpoint names as gh reaches it: an endpoint starting https:// is an address
// as it stands, any other has one leading slash trimmed and goes after api.github.com. So
// `repos/o/r`, `/repos/o/r` and `https://api.github.com/repos/o/r` reach o/r; any other spelling
// that comes to repos/ once its slashes and host are taken off (`//repos/o/r`) is one gh does not
// send there, so it cannot be read (null), never none.
const endpointRepo = (endpoint: string | undefined): string | null | undefined => {
  const e = endpoint ?? ''
  const path = e.startsWith(API) ? e.slice(API.length) : e.startsWith('https://') ? null : e.replace(/^\//, '')
  if (path !== null && path.startsWith('repos/')) {
    const m = /^repos\/([^/?#]+)\/([^/?#]+)/.exec(path)
    if (!m) return null
    const [owner, name] = [m[1] as string, m[2] as string]
    // gh fills both placeholders from the checkout's repository, which decides; one beside a real
    // name is a repository that cannot be told from here.
    if (PLACEHOLDER.test(owner) && PLACEHOLDER.test(name)) return undefined
    if (PLACEHOLDER.test(owner) || PLACEHOLDER.test(name)) return null
    return ghRepo(`${owner}/${name}`)
  }
  const loose = e.replace(/^\/+/, '').replace(/^https:\/\/api\.github\.com\//, '').replace(/^\/+/, '')
  return loose.startsWith('repos/') ? null : undefined
}

// The GraphQL document a call sends, read from its `query=` field in any spelling gh reads.
const queryOf = (a: GhArgs): string | null => {
  if (hasFlag(a, '--input')) return null
  const q = a.flags.filter(f => FIELD_FLAGS.includes(f.name) && typeof f.value === 'string' && f.value.startsWith('query=')).pop()
  if (!q) return null
  const query = (q.value as string).slice('query='.length)
  // -F and --field read a value starting with @ from that file; -f takes it as written.
  return (q.name === '-F' || q.name === '--field') && query.startsWith('@') ? null : query
}

const apiOf = (a: GhArgs): GhApi => {
  const fields = a.flags.filter(f => FIELD_FLAGS.includes(f.name)).map(f => (typeof f.value === 'string' ? f.value : ''))
  const input = hasFlag(a, '--input')
  const m = flagOf(a, '-X', '--method')
  const method = typeof m === 'string' ? m.toUpperCase() : fields.length || input ? 'POST' : 'GET'
  const endpoint = a.positionals[0]
  const out: GhApi = { method, endpoint, fields, input, query: queryOf(a) }
  const repo = endpointRepo(endpoint)
  if (repo !== undefined) out.repo = repo
  return out
}
