import type { ModKitGh, ModKitWrites } from '../.claude-plugin/types/mod-kit/index.d.ts'
import { EDITORS, hasFlag, type Cmd } from './nobuild.ts'
import { GIT_PUSHES, gitEnvNamed, gitEnvSpelled, gitGlobals, gitPlace, type GitRead } from './gitplace.ts'
import { connectorBan, expandCommands, ghBan, sendBan, serviceBan, withoutRedirects } from './nightbans.ts'
import { KEPT_AND_ASKED } from './nightheld.ts'
import { awakeDirOf, sleepDir } from './sleep.ts'
import type { Spare } from './branchmerged.ts'
import { runsCommand } from './commandtools.ts'

export type Look = {
  /** The one GitHub repository a folder's remotes name, as owner/name in lower case. */
  repoOf: (dir: string) => Promise<string | null>
  /** Whether a folder is in a primary checkout (true) or a linked worktree (false). */
  isPrimary: (dir: string) => Promise<boolean | null>
  branchMerged: (at: BranchPlace, branch: string) => Promise<boolean | null>
  spareBranch: (dir: string, branch: string, gone: readonly string[]) => Promise<Spare | null>
}

export type BranchPlace = { dir: string | null; repo?: string | null; remote: boolean; to?: string; replaces?: true }

export type OvernightCall = {
  tool: string
  input: Record<string, unknown>
  raw: string
  commands: Cmd[]
  writes: ModKitWrites
  cwd: string
  home: string
  ghRepo?: string | null
  ghHost?: string
  /** mod-kit's reader of a command line, for text the call hands a command as a word (#1132). */
  read: (text: string) => Promise<Cmd[]>
  adminMerge?: (gh: ModKitGh, repo: string) => Promise<string | undefined>
}

/** Never approved overnight, whatever else: a question for Dan and the plan approval (H8). */
export const NEVER_ASKED: ReadonlySet<string> = new Set(['AskUserQuestion', 'ExitPlanMode'])

const base = (p: string) => (p.replace(/\/+$/, '').split('/').pop() ?? '').toLowerCase()
const name = (w: string | undefined) => (w ?? '').split('/').pop() ?? ''
const isLessons = (p: string | undefined) => p !== undefined && base(p) === 'lessons.md'
const SHELLS = new Set(['sh', 'bash', 'zsh', 'dash', 'ksh'])

/** Reads one remote's address as its GitHub owner/name, or null: mod-kit's one reader, $.modkit.repo (#951). */
export type GithubOf = (remote: string) => Promise<string | null>

/**
 * `git remote -v`'s answer as the one GitHub repository it names, lower case; null for none or more
 * than one (a fork's upstream is where gh may send a call). Each address is read by `github`, never
 * here: a remote is read as git reads it, where owner/name alone is a local path (#951).
 */
export const repoFromRemotes = async (text: string, github: GithubOf): Promise<string | null> => {
  const found = new Set<string>()
  for (const line of text.split('\n')) {
    // `name<TAB>address (fetch)`: the address whole, spaces in a local path included.
    const url = (line.split('\t')[1] ?? '').replace(/ \((?:fetch|push)\)\s*$/, '').trim()
    if (!url) continue
    const r = await github(url)
    found.add(r === null ? `not github: ${url}` : r.toLowerCase())
  }
  return found.size === 1 ? ([...found][0] as string).startsWith('not github') ? null : ([...found][0] as string) : null
}

/** `git rev-parse --path-format=absolute --git-dir --git-common-dir`'s answer: a primary checkout's two are the same. */
export const primaryFrom = (stdout: string): boolean | null => {
  const [dir, common] = stdout.trim().split('\n').map(l => l.trim())
  if (!dir || !common) return null
  return dir === common
}

// A folder a cd names, resolved against the one before it; null when the shell would decide it
// (a variable, a glob, `cd -`), so whatever needs it is refused.
export const resolveDir = (word: string | undefined, dir: string | null, home: string): string | null => {
  if (word === undefined) return home
  if (word === '-' || /[$`*?[\]{}]/.test(word)) return null
  let p = word === '~' ? home : word.startsWith('~/') ? `${home}${word.slice(1)}` : word
  if (!p.startsWith('/')) {
    if (dir === null) return null
    p = `${dir}/${p}`
  }
  const out: string[] = []
  for (const s of p.split('/')) {
    if (!s || s === '.') continue
    if (s === '..') out.pop()
    else out.push(s)
  }
  return `/${out.join('/')}`
}

// ---- the temp folder (#1124) ----

// A repository under the temp folder is a throwaway one a test or a check built, nobody's checkout:
// on 2026-10-13 sleep mode refused suites that build them, and an agent reworded its commands to
// get past it, which is the route around a rule that refuses on a word. So git there is judged by
// where its writes land: a branch switch, a branch delete or a force push to another temp path
// goes ahead. The temp folder is
// /tmp and macOS's per user one under /var/folders, as a path the line spells or a folder mktemp
// makes there. A symlink under it, or GIT_DIR in the session's own environment, is not followed:
// the wake check reads what really happened.
const TEMP = /^\/(?:private\/)?(?:tmp|var\/folders\/[^/]+\/[^/]+\/T)(?:\/|$)/
// Where a mktemp folder or $TMPDIR stands in a word: a folder of its own under a name at the root
// that nothing has, so that climbing out of it (`$T/../..`) leaves the temp folder, as it does on
// the disk, and anything that asks the disk about it finds nothing there. Only a folder below the
// mark is in the temp folder; the mark itself stands for the unknown folder above them all.
const MARK = '/.overnight-temp-folder'
const MARKED = /^\/\.overnight-temp-folder\/[^/]+/
export const inTemp = (p: string | null): boolean => p !== null && (TEMP.test(p) || MARKED.test(p))
// TMPDIR as the line spells it, for mktemp's template or a folder: trusted only while the line
// itself does not set it, since then it may be anywhere.
const TMPDIR_WORD = /^(?:\$TMPDIR|\$\{TMPDIR\}|\$\{TMPDIR:-\/tmp\/?\})(?:\/|$)/
const unquote = (w: string) => w.replace(/^(['"])(.*)\1$/, '$2')
// Whether a mktemp's arguments make its file or folder in the temp folder, as mktemp places it
// (measured on this Mac, 2026-10-13): with no template, or with -t, in TMPDIR; a template naming a
// folder, in that folder; a template naming none, in the folder it runs in (`mktemp -d x.XXXXXX`
// made ./x.MuRXQ2), unless -p or --tmpdir gives its folder. Each folder must be spelled in the temp
// folder, every flag one mktemp takes; anything else is not known to be there (lessons review of
// b0538c5: a bare template was read as in TMPDIR).
const MKTEMP_FLAGS = new Set(['-d', '-u', '-q', '--directory', '--dry-run', '--quiet'])
const mktempInTemp = (args: string, tmpdirTrusted: boolean): boolean => {
  const words = args.trim().split(/\s+/).filter(Boolean).map(unquote)
  // Anything the shell would expand, but TMPDIR as above, can put the template anywhere.
  const expands = (w: string) => /[$`()\\]/.test(tmpdirTrusted ? w.replace(TMPDIR_WORD, '') : w)
  const there = (w: string) => !expands(w) && !w.split('/').includes('..') && (TEMP.test(w) || (tmpdirTrusted && TMPDIR_WORD.test(w)))
  // The folder a bare template goes in: given by -p or --tmpdir, TMPDIR by -t, else none known.
  let base: 'given' | 'tmpdir' | undefined
  const templates: string[] = []
  for (let i = 0; i < words.length; i++) {
    const w = words[i] as string
    if (expands(w)) return false
    if (MKTEMP_FLAGS.has(w) || /^-[duq]+$/.test(w) || w.startsWith('--suffix=')) continue
    if (w === '-t') {
      base = base ?? 'tmpdir'
      i++
      continue
    }
    if (w === '--tmpdir') {
      base = base ?? 'tmpdir'
      continue
    }
    if (w === '-p' || w.startsWith('--tmpdir=')) {
      if (!there(w === '-p' ? (words[++i] ?? '') : w.slice('--tmpdir='.length))) return false
      base = 'given'
      continue
    }
    if (w.startsWith('-')) return false
    templates.push(w)
  }
  const tmpdirOk = (b: typeof base) => b === 'given' || (b === 'tmpdir' && tmpdirTrusted)
  if (!templates.length) return tmpdirOk(base ?? 'tmpdir')
  return templates.every(w => (w.includes('/') ? there(w) : tmpdirOk(base)))
}
const MKTEMP = /\$\(\s*mktemp\b([^)]*)\)/g
export const tempWords = (raw: string): ((word: string) => string) => {
  // TMPDIR named anywhere but to expand it (an assignment, read, for, printf -v, declare, unset)
  // may change it, as for any variable below (lessons review of b0538c5).
  const tmpdirTrusted = !/(?<![\w$])(?<!\$\{)TMPDIR(?!\w)/.test(raw)
  const vars = new Set<string>()
  for (const m of raw.matchAll(/(?<![\w$])([A-Za-z_]\w*)=(?=["']?\$\(\s*mktemp\b)/g)) vars.add(m[1] as string)
  const fromMktemp = (at: number, name: string): boolean => {
    const rest = raw.slice(at + name.length + 1).replace(/^["']/, '')
    const m = /^\$\(\s*mktemp\b([^)]*)\)/.exec(rest)
    return m !== null && mktempInTemp(m[1] as string, tmpdirTrusted)
  }
  for (const name of [...vars]) {
    // Every place the line names it other than to expand it must be one of those assignments.
    for (const m of raw.matchAll(new RegExp(`(?<![\\w$])(?<!\\$\\{)${name}(?!\\w)`, 'g'))) {
      const at = m.index ?? 0
      if (raw[at + name.length] !== '=' || !fromMktemp(at, name)) {
        vars.delete(name)
        break
      }
    }
  }
  return (word: string) => {
    let w = word.replace(MKTEMP, (all, args: string) => (mktempInTemp(args, tmpdirTrusted) ? `${MARK}/mktemp` : all))
    if (tmpdirTrusted) w = w.replace(TMPDIR_WORD, m => (m.endsWith('/') ? `${MARK}/TMPDIR/` : `${MARK}/TMPDIR`))
    return w.replace(/\$\{([A-Za-z_]\w*)\}|\$([A-Za-z_]\w*)(?!\w)/g, (all, a?: string, b?: string) => (vars.has((a ?? b) as string) ? `${MARK}/${a ?? b}` : all))
  }
}
const plainGlobals = (words: readonly string[], g: NonNullable<Cmd['git']>): boolean => {
  const globals = gitGlobals(words, g)
  return globals.length === 0 || (globals.length === 2 && globals[0] === '-C')
}
// git told to use another repository's git folder or work tree (a global option such as the git
// folder's, a config one, a second -C that git would add to the first, or GIT_DIR in the line) may
// run somewhere other than the folder it names with -C or a cd, so that folder being a temp one
// says nothing. Read from the words before the subcommand mod-kit's reading found, never from a
// list of git's options here: anything there but one -C and its folder counts.
// `envNamed` is whether the call names one of those variables at all (gitEnvNamed, #3398): given a
// value, or handed to a command that sets or exports it with no `=` (`read GIT_DIR; export GIT_DIR`),
// which reaches git the same and was read until then as naming nothing.
// `raw` is the call's text, asked beside it (gitEnvSpelled) as it has been since #1124: gitEnvNamed
// reads a commit message or an echo quoting `GIT_DIR=` as naming nothing (the review of #3532), and
// an allowance that text took away before #3398 is not given back by that reading.
const gitElsewhere = (words: readonly string[], g: NonNullable<Cmd['git']>, envNamed: boolean, raw: string): boolean => !plainGlobals(words, g) || envNamed || gitEnvSpelled(raw)
// The repositories a push writes to, as git names them: the repository after its flags, and
// --repo. Each a temp path, as written or relative to the folder git runs in: a remote's name or a
// URL may be GitHub, and a push naming none goes to the branch's remote.
const PUSH_VALUED = new Set(['-o', '--push-option', '--receive-pack', '--exec', '--repo'])
const pushesToTemp = (args: readonly string[], where: string | null, home: string, expand: (w: string) => string): boolean => {
  const dests: string[] = []
  let positional = false
  for (let i = 0; i < args.length; i++) {
    const a = args[i] as string
    if (a.startsWith('--repo=')) dests.push(a.slice('--repo='.length))
    else if (PUSH_VALUED.has(a)) {
      if (a === '--repo') dests.push(args[i + 1] ?? '')
      i++
    } else if (!a.startsWith('-') && !positional) {
      positional = true
      dests.push(a)
    }
  }
  if (!dests.length) return false
  return dests.every(d => {
    const p = d.replace(/^file:\/\//, '')
    if (!(expand(p).startsWith('/') || p.startsWith('.'))) return false
    return inTemp(resolveIn(p, where, home, expand))
  })
}
// A folder a word names, resolved against the folder before it, with the temp folder's words read
// as tempWords reads them. A climb (`..`) out of a mktemp folder or $TMPDIR, or from a folder
// reached through one, cannot be followed: the marks stand for folders whose parents nobody knows,
// so `$TMPDIR/../Users/<name>/repo` would otherwise read as inside the mark (lessons review of 214d3ce).
const resolveIn = (word: string, dir: string | null, home: string, expand: (w: string) => string): string | null => {
  const w = expand(word)
  const marked = w !== word || (dir !== null && (dir === MARK || dir.startsWith(`${MARK}/`)))
  if (marked && w.split('/').includes('..')) return null
  return resolveDir(w, dir, home)
}

export const GIT_LOCAL_READS: ReadonlySet<string> = new Set(['show', 'cat-file', 'log', 'diff', 'rev-parse', 'rev-list', 'ls-files', 'ls-tree', 'merge-base', 'show-ref', 'for-each-ref', 'blame', 'describe', 'shortlog'])

// ---- git ----

const shortFlags = (args: readonly string[]) => args.filter(a => /^-[A-Za-z]+$/.test(a)).join('')
// git takes any unambiguous prefix of a long option (`--forc` is --force), so a long flag counts as
// one of these when it could be read as it: the whole name, or a prefix of four characters or more.
const spells = (arg: string, options: readonly string[]): boolean => {
  if (!arg.startsWith('--')) return false
  const name = arg.split('=')[0] as string
  return options.some(o => o === name || (name.length >= 4 && o.startsWith(name)))
}
const FORCES = ['--force', '--force-with-lease', '--force-if-includes', '--mirror']
const DELETES = ['--delete', '--prune']
type Deletes = { branches: string[] }
const branchName = (ref: string) => ref.replace(/^\+?:?/, '').replace(/^refs\/heads\//, '')
const branchesAmong = (refs: readonly string[]): Deletes | undefined => {
  const branches = refs.map(branchName).filter(ref => !ref.startsWith('refs/tags/'))
  return refs.length && !branches.length ? undefined : { branches }
}
const SEND_PACK_STDIN = 'run git send-pack with refs it reads from its standard input, which this reader does not see'
const pushRefusal = (args: readonly string[], fed: boolean, sub = 'push'): string | Deletes | undefined => {
  const short = shortFlags(args)
  if (args.some(a => spells(a, FORCES)) || short.includes('f')) return 'force push'
  if (sub === 'send-pack' && args.some(a => spells(a, ['--stdin']))) return SEND_PACK_STDIN
  const refs = positionalsOf(args).slice(1)
  if (refs.some(a => a.split(':').some(side => side.startsWith('+')))) return 'force push'
  const named = (written: readonly string[]): Deletes | undefined => (fed ? { branches: [] } : branchesAmong(written))
  if (args.some(a => spells(a, DELETES)) || short.includes('d') || (sub === 'http-push' && short.includes('D'))) return named(refs)
  const gone = args.filter(a => a.startsWith(':'))
  return gone.length ? named(gone) : undefined
}
const positionalsOf = (args: readonly string[]): string[] => args.filter((a, i) => !a.startsWith('-') && !PUSH_VALUED.has(args[i - 1] ?? ''))
const UNSPELLED_BRANCH = /[$`*?[\](){}]/
const REVIEW_THROWAWAY = /^review\/.*-throwaway$/
const localDeletes = (sub: string, args: readonly string[]): string[] | undefined => {
  if (sub === 'branch') {
    const short = shortFlags(args)
    const deletes = args.some(a => spells(a, ['--delete'])) || /d/i.test(short)
    return !deletes || short.includes('r') || args.includes('--remotes') ? undefined : args.filter(a => !a.startsWith('-'))
  }
  if (sub !== 'update-ref' || !args.includes('-d')) return undefined
  const heads = args.filter(a => a.startsWith('refs/heads/')).map(branchName)
  return heads.length ? heads : undefined
}
const branchReplaced = (args: readonly string[]): string | undefined => {
  const short = shortFlags(args)
  const moves = /[mc]/i.test(short) || args.some(a => spells(a, ['--move', '--copy']))
  const forced = /[MCf]/.test(short) || args.some(a => spells(a, ['--force']))
  return moves && forced ? args.filter(a => !a.startsWith('-')).pop() : undefined
}
const REACHES_NO_BRANCH = /^refs\/(?!heads\/)[\w.-]+\//
const FETCH_VALUED = new Set(['--depth', '--deepen', '--shallow-since', '--shallow-exclude', '--negotiation-tip', '-j', '--jobs', '--recurse-submodules-default', '--submodule-prefix', '--upload-pack', '-o', '--server-option', '--filter', '-s', '--strategy', '-X', '--strategy-option', '--refmap'])
const fetchReaches = (args: readonly string[]): boolean => {
  if (args.some(a => spells(a, ['--stdin']))) return true
  const prunes = args.some(a => spells(a, ['--prune'])) || shortFlags(args).includes('p')
  const maps: string[] = []
  const operands: string[] = []
  for (let i = 0; i < args.length; i++) {
    const a = args[i] as string
    if (a.startsWith('--refmap=')) maps.push(a.slice('--refmap='.length))
    else if (FETCH_VALUED.has(a)) {
      if (a === '--refmap') maps.push(args[i + 1] ?? '')
      i++
    } else if (!a.startsWith('-')) operands.push(a)
  }
  return [...maps, ...operands.slice(1)].some(spec => {
    const at = spec.indexOf(':')
    const to = at < 0 ? '' : spec.slice(at + 1).replace(/^\+/, '')
    return to !== '' && !REACHES_NO_BRANCH.test(to) && (to.includes('*') || (prunes && UNSPELLED_BRANCH.test(to)))
  })
}
const REROUTES = /^remote\.(?:.+\.)?(?:fetch|mirror)=/i
const REROUTE_KEY = /^remote\.(?:.+\.)?(?:fetch|mirror)$/i
const UNSPELLED_VALUE = /[$`]/
const CONFIG_ENV = '--config-env'
const reroutingKey = (key: string): boolean => REROUTE_KEY.test(key) || UNSPELLED_VALUE.test(key)
const reroutedBy = (c: Cmd): boolean => {
  const globals = c.git ? gitGlobals(c.words, c.git) : []
  return globals.some((w, i) => {
    if (globals[i - 1] === '-c') return REROUTES.test(w) || reroutingKey(w.includes('=') ? w.slice(0, w.indexOf('=')) : w)
    const named = w.startsWith(`${CONFIG_ENV}=`) ? w.slice(CONFIG_ENV.length + 1) : globals[i - 1] === CONFIG_ENV ? w : undefined
    return named !== undefined && reroutingKey(named.includes('=') ? named.slice(0, named.lastIndexOf('=')) : named)
  })
}
const CONFIG_VARIABLE = /(?<![\w$])(GIT_CONFIG\w*)=("[^"]*"|'[^']*'|[^\s;&|)]*)/g
const CONFIG_CHANGES_NOTHING = /^GIT_CONFIG_(?:NOSYSTEM|COUNT|VALUE_\d+)$/
const variablesReroute = (raw: string): boolean =>
  [...raw.matchAll(CONFIG_VARIABLE)].some(m => {
    const name = m[1] as string
    const value = (m[2] as string).replace(/^(['"])(.*)\1$/s, '$2')
    if (CONFIG_CHANGES_NOTHING.test(name)) return false
    if (/^GIT_CONFIG_KEY_\d+$/.test(name)) return reroutingKey(value)
    return value !== '' && value !== '/dev/null'
  })
const REMOTE_MOVES_NOTHING: ReadonlySet<string> = new Set(['show', 'get-url', 'set-url', 'set-head', 'set-branches'])
const remoteMovesNothing = (args: readonly string[]): boolean => {
  const verb = args.find(a => !a.startsWith('-'))
  return verb === undefined || REMOTE_MOVES_NOTHING.has(verb)
}
const FETCHES: ReadonlySet<string> = new Set(['fetch', 'pull', 'remote'])
const FED_MAY_LOSE: ReadonlySet<string> = new Set(['', 'branch', 'update-ref', 'receive-pack', ...GIT_PUSHES, ...FETCHES])
const fedRefusal = (sub: string): string =>
  sub === '' ? 'run git with a subcommand xargs or find hands it, which may delete or overwrite a branch' : `run git ${sub} with words xargs or find hands it, which may delete or overwrite a branch`
const BRANCH_LIST_FILTERS = ['--contains', '--no-contains', '--merged', '--no-merged', '--points-at']
const BRANCH_CHANGES = ['--delete', '--move', '--copy', '--force']
const filtersOnly = (args: readonly string[]): boolean =>
  args.some(a => spells(a, BRANCH_LIST_FILTERS)) && !/[dDmMcCf]/.test(shortFlags(args)) && !args.some(a => spells(a, BRANCH_CHANGES))
const listsOrRemotes = (args: readonly string[]): boolean => args.includes('--list') || args.includes('--remotes') || /[lr]/.test(shortFlags(args)) || filtersOnly(args)
const REMOTE_READS: ReadonlySet<string> = new Set(['show', 'get-url'])
const fedReads = (sub: string, args: readonly string[]): boolean =>
  sub === 'branch' ? listsOrRemotes(args) : sub === 'remote' && REMOTE_READS.has(args.find(a => !a.startsWith('-')) ?? '')
const handedWords = (c: Cmd): boolean => c.xargs === true || c.found !== undefined
const SPELLED_REF_KIND = /^refs\/[\w.-]+\//
const unspelledRef = (args: readonly string[]): boolean => {
  const ref = args.find((a, i) => !a.startsWith('-') && args[i - 1] !== '-m')
  return ref !== undefined && UNSPELLED_BRANCH.test(ref) && !SPELLED_REF_KIND.test(ref)
}
const namesElsewhere = (sub: string, args: readonly string[], fed: boolean): boolean => {
  if (sub !== 'update-ref') return fed && localDeletes(sub, args) !== undefined
  return args.some(a => spells(a, ['--stdin'])) || (args.includes('-d') && (fed || args.includes('HEAD') || unspelledRef(args)))
}
const WORKTREE_BESIDE_SPARE: ReadonlySet<string> = new Set(['list', 'remove', 'prune'])
const BRANCH_LISTS: ReadonlySet<string> = new Set(['-a', '--all', '-r', '--remotes', '-v', '-vv', '--verbose', '-l', '--list', '--no-color'])
const besideSpare = (sub: string, args: readonly string[]): boolean => {
  if (GIT_LOCAL_READS.has(sub) || sub === 'status') return true
  if (sub === 'worktree') return WORKTREE_BESIDE_SPARE.has(args.find(a => !a.startsWith('-')) ?? '')
  if (sub === 'update-ref') return localDeletes(sub, args) !== undefined && args.every(a => a === '-d' || a.startsWith('refs/heads/'))
  if (sub !== 'branch') return false
  if (localDeletes(sub, args) !== undefined) return true
  const flags = args.filter(a => a.startsWith('-'))
  return flags.every(f => BRANCH_LISTS.has(f)) && (flags.length === args.length || flags.includes('-l') || flags.includes('--list'))
}
const PROGRAMS_BESIDE_SPARE: ReadonlySet<string> = new Set(['(', ')', 'cd', 'echo', 'printf', 'true', ':', 'grep', 'head', 'tail', 'wc', 'sort'])
const SORT_WRITES = /^(?:-[a-zA-Z]*o|--o)/
const typedAsItRuns = (c: Cmd): boolean => (c.behind ?? []).every(b => b === 'rtk') && !c.proxied && c.unread === undefined && !c.program
const mayShareSpare = (c: Cmd): boolean => {
  if (!typedAsItRuns(c)) return false
  if (c.git) return besideSpare(c.git.sub ?? '', withoutRedirects(c.git.args))
  const [program = '', ...rest] = c.words
  return PROGRAMS_BESIDE_SPARE.has(program) && !(program === 'sort' && rest.some(w => SORT_WRITES.test(w)))
}
const UNNAMED_DELETE = 'delete branches the command does not name, and whether their work is merged could not be told'
const deleteRefusal = async (branches: readonly string[], at: BranchPlace, look: Look, gone: readonly string[] | null = null, verb = 'delete'): Promise<string | undefined> => {
  if (!branches.length) return UNNAMED_DELETE
  for (const branch of branches) {
    const spelled = !UNSPELLED_BRANCH.test(branch)
    const dir = gone !== null && spelled && !at.remote && REVIEW_THROWAWAY.test(branch) ? at.dir : null
    const spare = dir === null ? null : await look.spareBranch(dir, branch, [...new Set([...(gone ?? []), ...branches])])
    if (spare === 'spare') continue
    const merged = spelled ? await look.branchMerged(at, branch) : null
    if (merged) continue
    if (spare === 'checked out') return `${verb} the branch ${branch}, which a worktree still has checked out`
    if (spare === 'only copy') return `${verb} the branch ${branch}, whose last commit is on no other branch that stays`
    if (merged === null) return `${verb} the branch ${branch}, and whether its work is merged could not be told`
    return `${verb} the branch ${branch}, whose work is not merged`
  }
  return undefined
}
// A checkout that moves the whole tree: anything but putting named files back after `--`.
const checkoutMoves = (args: readonly string[]): boolean => {
  const dd = args.indexOf('--')
  if (dd < 0) return true
  const paths = args.slice(dd + 1)
  return paths.length === 0 || paths.some(p => p === '.' || p === ':/' || p.endsWith('/'))
}
const GIT_PUTS_BACK = new Set(['checkout', 'restore', 'rm', 'mv', 'apply', 'am'])

type TempReading = { temp: (w: string) => string; elsewhere: boolean; worktrees: boolean; envNamed: boolean; rerouted: boolean }

const gitRefusal = async (g: GitRead, dir: string | null, home: string, look: Look, t: TempReading, gone: readonly string[] | null, fed: boolean): Promise<string | undefined> => {
  const sub = g.sub ?? ''
  const args = withoutRedirects(g.args)
  if (GIT_PUTS_BACK.has(sub) && args.some(isLessons)) return 'write to LESSONS.md'
  if (sub === 'send-email' && !args.includes('--dry-run')) return 'send a message with git send-email'
  // Where the command acts, from mod-kit's one reading of it (gitplace.ts, #3398).
  const place = gitPlace(g, dir, (w, from) => resolveIn(w, from, home, t.temp), t.envNamed)
  // The folder the last -C alone names, and whether it is a throwaway repository under the temp
  // folder. It is where git runs whenever `elsewhere` is false (one -C or none, nothing named
  // apart), which is the only time the temp folder's allowances below are given.
  const where = place.asRead
  const throwaway = !t.elsewhere && inTemp(where)
  // A branch deleted there is one of its own only in a repository of its own: a linked worktree
  // of a real repository under the temp folder shares that repository's branches (lessons review
  // of 214d3ce). A folder mktemp makes in this line is new, so it is one unless the line adds a
  // worktree; a folder the line spells is asked of the disk, and one it cannot answer for refuses.
  // $TMPDIR is no new folder and its mark names nothing the disk can be asked about, so a branch
  // delete under it refuses (lessons review of ad5d3a5).
  const ownBranches = async () => {
    if (!throwaway || t.worktrees || where === null) return false
    if (where === `${MARK}/TMPDIR` || where.startsWith(`${MARK}/TMPDIR/`)) return false
    if (where.startsWith(`${MARK}/`)) return true
    return (await look.isPrimary(where)) === true
  }
  if (GIT_PUSHES.has(sub)) {
    if (!t.elsewhere && pushesToTemp(args, where, home, t.temp)) return undefined
    const why = pushRefusal(args, fed, sub)
    if (!why) return fed ? fedRefusal(sub) : undefined
    const to = positionalsOf(args)[0]
    return typeof why === 'string' ? why : deleteRefusal(why.branches, { dir: place.apart ? null : place.runs, remote: true, ...(to !== undefined ? { to } : {}) }, look)
  }
  const here: BranchPlace = { dir: place.apart ? null : place.runs, remote: false }
  const deleted = namesElsewhere(sub, args, fed) ? [] : localDeletes(sub, args)
  if (deleted) return (await ownBranches()) ? undefined : deleteRefusal(deleted, here, look, gone)
  const replaced = sub === 'branch' && !fed ? branchReplaced(args) : undefined
  if (replaced !== undefined) return (await ownBranches()) ? undefined : deleteRefusal([replaced], { ...here, replaces: true }, look, null, 'replace')
  if (sub === 'receive-pack') return (await ownBranches()) ? undefined : 'run git receive-pack, which changes branches by words on its standard input that this reader does not see'
  const reaches = sub === 'remote' ? t.rerouted && !remoteMovesNothing(args) : t.rerouted || fetchReaches(args)
  if (FETCHES.has(sub) && !fed && reaches && !(await ownBranches())) return UNNAMED_DELETE
  if (fed && FED_MAY_LOSE.has(sub) && !fedReads(sub, args)) return (await ownBranches()) ? undefined : fedRefusal(sub)
  if (sub === 'switch' || (sub === 'checkout' && checkoutMoves(args))) {
    if (throwaway) return undefined
    const untold = `run git ${sub} where it could not be told whether this is a primary checkout`
    // #3398: git moves the checkout of the repository the command names, never the folder the call
    // was typed in. A repository or a working folder named apart (--git-dir, --work-tree, GIT_DIR,
    // GIT_WORK_TREE, or one of those variables named anywhere in the call) is one no folder answers
    // for: until #3398 the folder it was typed in was asked, so a linked worktree let
    // `git --git-dir=<the primary checkout>/.git --work-tree=<it> checkout main` move the primary one.
    if (place.apart) return untold
    // The folder the last -C alone names is still asked first, in the same words, so nothing
    // refused before #3398 runs now; then the folder every -C leads to, where that is another
    // (`git -C /a -C b` runs in /a/b, and was asked about <the folder it runs in>/b alone).
    for (const at of place.runs === where ? [where] : [where, place.runs]) {
      const primary = at === null ? null : await look.isPrimary(at)
      if (primary === null) return untold
      if (primary) return `run git ${sub} in a primary checkout`
    }
    return undefined
  }
  return undefined
}

const ENV_SPLIT = /(?:^|[\s;&|(])env\s+(?:\S+\s+)*?(?:-S|--split-string)\b/
const GH_SETTING = /\b(GH_\w+|GITHUB_TOKEN|GITHUB_ENTERPRISE_TOKEN)\+?=/g
const GH_NAMING = /\b(GH_\w+|GITHUB_TOKEN|GITHUB_ENTERPRISE_TOKEN)\b/g
const ACCOUNT_TOKENS: ReadonlySet<string> = new Set(['GH_TOKEN', 'GITHUB_TOKEN'])
export const hidden = (call: Pick<OvernightCall, 'raw' | 'commands'>, tokens: 'count' | 'pass' = 'count'): string | undefined => {
  const first = (names: RegExp) => [...call.raw.matchAll(names)].map(m => m[1] as string).find(n => tokens === 'count' || !ACCOUNT_TOKENS.has(n))
  const set = first(GH_SETTING)
  if (set) return `${set} is set in the line`
  const named = tokens === 'pass' ? first(GH_NAMING) : undefined
  if (named) return `${named} is named in the line`
  if (call.commands.some(c => name(c.words[0]) === 'gh' && c.xargs)) return 'xargs feeds gh its words'
  // A file sourced in the same line can set any of those without the line showing it, and so can
  // a string env -S splits into a command.
  if (call.commands.some(c => ['source', '.'].includes(name(c.words[0])))) return 'the line sources a file'
  if (ENV_SPLIT.test(call.raw)) return 'env splits a string into a command'
  return call.commands.some(c => name(c.words[0]) === 'eval' && c.words.slice(1).some(w => /\bgh\b/.test(w))) ? 'eval runs text naming gh' : undefined
}
export const otherHost = (call: Pick<OvernightCall, 'ghHost'>): string | undefined => {
  if (!call.ghHost) return undefined
  const host = call.ghHost.trim().toLowerCase()
  if (host === 'github.com') return undefined
  return /^[a-z0-9.-]{1,253}(?::\d{1,5})?$/.test(host) ? host : 'something that is no host name'
}

const mergeTarget = async (a: ModKitGh, dir: string | null, call: OvernightCall, look: Look): Promise<{ why: string } | { repo: string }> => {
  const hid = hidden(call)
  if (hid) return { why: `merge a pull request in a line where gh may go somewhere its words do not show (${hid})` }
  const host = otherHost(call)
  if (host) return { why: `merge a pull request with GH_HOST set to ${host} in this session's environment` }
  if (a.unreadable || a.named === null) return { why: 'merge a pull request in a repository that could not be read from the command' }
  if (a.named !== undefined) return { repo: a.named }
  const here = dir === null || inTemp(dir) ? null : await look.repoOf(dir)
  if (here === null) return { why: 'merge a pull request from a folder that names no one GitHub repository (name it with --repo)' }
  if (call.ghRepo !== undefined && call.ghRepo !== here) return { why: `merge a pull request while GH_REPO names another repository than the checkout of ${here} (name it with --repo)` }
  return { repo: here }
}

// ---- claude-sync ----

/**
 * The claude-sync a command runs, by its own name or as a shell's script: the script as written
 * and its subcommand; undefined when it runs none. Shared with phase 7 (mergedeploy.ts), which
 * judges the pull as a deploy of the repository the clone it runs from is (#1106). A shell's own
 * options before its script (`bash -x`, `zsh -o pipefail`, `--`) are read past, an option known to
 * take a value with its value. A claude-sync the shell names anywhere else (after an option this
 * does not know, which may take a value, or a script of its own) is `unread`: where it runs, and
 * whether it runs at all, cannot be said.
 */
export const syncCall = (words: readonly string[]): { script: string; sub: string | undefined; unread?: true } | undefined => {
  if (name(words[0]) === 'claude-sync') return { script: words[0] as string, sub: words[1] }
  if (!SHELLS.has(name(words[0]))) return undefined
  let i = 1
  while (i < words.length && /^[-+]/.test(words[i] as string)) {
    const w = words[i] as string
    i += SHELL_VALUED.has(w) ? 2 : 1
    if (w === '--') break
  }
  if (name(words[i]) === 'claude-sync') return { script: words[i] as string, sub: words[i + 1] }
  const j = words.findIndex((w, k) => k > 0 && name(w) === 'claude-sync')
  return j < 0 ? undefined : { script: words[j] as string, sub: words[j + 1], unread: true }
}
// A shell's options that take the next word as their value: bash's and zsh's set options by name,
// bash's startup file, zsh's emulation.
const SHELL_VALUED: ReadonlySet<string> = new Set(['-o', '+o', '-O', '+O', '--rcfile', '--init-file', '--emulate'])
// The environment claude-sync runs with, changed where the words do not show it: an assignment (the
// reader takes it off the words, and claude-sync reads SYNC_REPO and CLAUDE_HOME among others), env
// with a flag, sudo, or a file sourced in the line. Read on the line as written, quotes included,
// which fails closed.
const ENV_CHANGED = /(?:^|[\s;&|(`])(?:(?:[A-Z_][A-Z0-9_]*|path)\+?=|env\s+-|sudo\b)/
const GIT_SETTINGS_HANDED = /(?:^|[\s;&|(`])(?:(?:PATH|path|FPATH|fpath|HOME|XDG_CONFIG_HOME|GIT_[A-Z0-9_]*)\+?=|env\s+-|sudo\b)/
export const SYNC_INSTALLS_OR_SENDS: ReadonlySet<string> = new Set(['sync', 'apply-only', 'install-autosync', 'install-schedule', 'send', 'push'])
const syncRefusal = (words: readonly string[], dir: string | null, call: OvernightCall): string | undefined => {
  const sync = syncCall(words)
  if (sync?.sub === undefined || (sync.sub !== 'pull' && !SYNC_INSTALLS_OR_SENDS.has(sync.sub))) return undefined
  const run = `run claude-sync ${sync.sub}`
  if (sync.unread) return `${run} through a shell whose options or script could not be read`
  if (ENV_CHANGED.test(call.raw) || call.commands.some(c => ['source', '.'].includes(name(c.words[0]))))
    return `${run} with its environment changed, so what it installs or sends cannot be told`
  const at = sync.script.includes('/') ? resolveDir(sync.script, dir, call.home) : null
  return at === `${call.home}/claude-config-sync/claude-sync` ? undefined : `${run} from a copy other than the live sync clone, ~/claude-config-sync`
}

export const readableWay = (what: string): string | undefined =>
  what === MARK_UNNAMED || what === HOOKS_UNNAMED
    ? 'It was refused because the files it changes could not be named, not for what it does. You may send it again written so that every file it changes is a plain path in the command itself (in code, written out where the file is opened; in the shell, no variable the command does not set, no output of another command, no pattern and no whole folder), or make the change with the Edit or Write tool; either is then judged by the file it changes. Do it no other way.'
    : undefined

const KEPT_FOR_MORNING = ' This session keeps it and takes it up when sleep mode ends, asking Dan only if it needs him, so there is no need to note it or keep it anywhere else.'

export const overnightDeny = (what: string, kept: boolean | 'asked' = false): string =>
  `Refused: sleep mode is on and Dan bans this while he sleeps, so this did not ${what}.${kept === 'asked' ? KEPT_AND_ASKED : kept ? KEPT_FOR_MORNING : ''} ${readableWay(what) ?? 'Do not look for another way to do it; it waits for the morning.'} Carry on with work that does not need it, or skip this issue.`

export const modeCheckFailed = (modes: string, asleep: boolean, why: string): string =>
  asleep
    ? `Blocked overnight: ${modes} is on and its check of this call failed (${why}), so the call did not run. Try it again once; if it fails the same way, leave it for the morning and note it.`
    : `Blocked: ${modes} is on and its check of this call failed (${why}), so the call did not run. Try it again; if it fails the same way, tell Dan.`

// ---- the awake marks (#4498) ----

// /wake-here takes one session out of the night by a mark its own hook writes (wakehere.ts), and a
// session that wrote its own would leave the night with nobody asking. So no tool call may change
// a mark, in a sleeping session or in one that left the night, judged by where the call's changes
// land as mod-kit's write reader finds them, never by one spelling of the write. Only the marks are
// held: every other file of the sleep state folder is written by sleep mode's own scripts, which a
// call runs and does not spell. What a script file writes is read by nobody before it runs, so a
// mark one puts there is found afterwards, by the session it marks (wakehere.ts, unexplainedMark).

export const MARK_REFUSAL = "change a session's awake mark in the sleep state folder, which only /wake-here typed by Dan writes"
/** In words of its own: the call may land on a mark, and no reader can say. */
export const MARK_UNNAMED = 'run a command that names the sleep state folder and changes files this reader cannot name'

// The folder of the marks, spelled in a word no path could be worked out for.
const AWAKE_WORD = /\.claude\/state\/sleep\/awake(?![\w.-])/i
// The sleep state folder named anywhere in a command: as a path, or as the parts code joins into one.
const SLEEP_NAMED = /(?<![\w-])state\/sleep(?![\w-]|\.\w)|['"]state['"]\s*[,/+]\s*['"]sleep['"]/i
/** Whether a call's text names the sleep state folder, for the caller whose own check of the call failed. */
export const namesSleepState = (text: string): boolean => SLEEP_NAMED.test(text)

type Landing = { word: string; path?: string; folder?: string; tree?: true; names?: string[]; mayBeFolder?: true; sources?: string[] }

/**
 * Why a call may not run because of the marks, or undefined: MARK_REFUSAL where a change lands on
 * one, MARK_UNNAMED where the call changes the whole sleep state folder at once, or names that
 * folder and holds a change no path can be given for.
 */
export const awakeMarkRefusal = (call: Pick<OvernightCall, 'tool' | 'input' | 'raw' | 'commands' | 'writes' | 'cwd' | 'home'>): string | undefined => {
  // The disk ignores letter case, so another case of the folder is the same folder.
  const flat = (p: string) => p.replace(/\/+$/, '').toLowerCase()
  const sleep = flat(sleepDir(call.home))
  const awake = flat(awakeDirOf(call.home))
  const marked = (p: string) => flat(p) === awake || flat(p).startsWith(`${awake}/`)
  if (EDITORS.has(call.tool)) {
    const file = String(call.input.file_path ?? call.input.notebook_path ?? '')
    return file && marked(resolveDir(file, call.cwd || null, call.home) ?? file) ? MARK_REFUSAL : undefined
  }
  if (!runsCommand(call.tool, call.input)) return undefined
  const w = call.writes
  // A change no path can be given for, and one that reaches everything under the sleep state folder.
  let unnamed = false
  let whole = false
  const onMark = (e: Landing): boolean => {
    const p = e.path ?? e.folder
    if (p === undefined) {
      if (AWAKE_WORD.test(e.word)) return true
      unnamed = true
      return false
    }
    if (marked(p)) return true
    if (flat(p) !== sleep) return false
    // A source put into the sleep state folder keeps its own name, so one named as the marks' folder becomes it.
    if (e.mayBeFolder && (e.sources ?? []).some(s => marked(`${p}/${base(s)}`))) return true
    if (e.tree) whole = true
    return false
  }
  if ([...w.files, ...w.changes].some(onMark)) return MARK_REFUSAL
  // A script file handed a mark is held as a write of it, as one handed LESSONS.md is. A word of
  // prose that mentions the folder (a note's text, a release's reason) is no file.
  const handed = (a: { word: string; path?: string; folder?: string }) => {
    const p = a.path ?? a.folder
    return p !== undefined ? marked(p) : !/\s/.test(a.word) && AWAKE_WORD.test(a.word)
  }
  if ((w.runs ?? []).some(r => r.args.some(handed))) return MARK_REFUSAL
  for (const u of w.unnamed) {
    if ((u.targets ?? []).some(marked) || (u.into !== undefined && marked(u.into))) return MARK_REFUSAL
    if (u.into !== undefined) whole ||= flat(u.into) === sleep
    else if (!u.targets) unnamed = true
  }
  if (w.unread?.length || call.commands.some(c => c.unread || c.verdict?.does === 'unreadable' || (c.program && 'unreadable' in c.program))) unnamed = true
  return whole || (unnamed && SLEEP_NAMED.test(call.raw)) ? MARK_UNNAMED : undefined
}

export const HOOKS_REFUSAL = 'change a file installed in ~/.claude/hooks, where the merge helper and the gates it runs behind live'
const HOOKS_WORD = /\.claude\/hooks(?![\w.-])/i
const HOOKS_NAMED = /\.claude\/hooks(?![\w.-])|['"]\.claude['"]\s*[,/+]\s*['"]hooks['"]/i
export const HOOKS_UNNAMED = 'run a command that names ~/.claude/hooks and changes files this reader cannot name'
export const HOOK_FILE_KINDS: ReadonlySet<string> = new Set(['sh', 'py', 'txt', 'json', 'tsv', 'mjs', 'js', 'stderr', 'md', 'jsonl', 'sed', 'sha256', 'readings', 'pl'])
const matchesNoHook = (pattern: string): boolean => {
  const kind = /\.([A-Za-z0-9_]+)$/.exec(pattern)?.[1]
  return kind !== undefined && !HOOK_FILE_KINDS.has(kind.toLowerCase())
}
const namedBesideRuns = (raw: string, scripts: readonly string[]): string =>
  [...new Set(scripts)].filter(Boolean).reduce((text, script) => (text.split(script).length - 1 > scripts.filter(x => x === script).length ? text : text.split(script).join(' ')), raw)

export const installedHooksRefusal = (call: Pick<OvernightCall, 'tool' | 'input' | 'raw' | 'commands' | 'writes' | 'cwd' | 'home'>): string | undefined => {
  const flat = (p: string) => p.replace(/\/+$/, '').toLowerCase()
  const hooks = flat(`${call.home}/.claude/hooks`)
  const inside = (p: string) => flat(p) === hooks || flat(p).startsWith(`${hooks}/`)
  if (EDITORS.has(call.tool)) {
    const file = String(call.input.file_path ?? call.input.notebook_path ?? '')
    return file && inside(resolveDir(file, call.cwd || null, call.home) ?? file) ? HOOKS_REFUSAL : undefined
  }
  if (!runsCommand(call.tool, call.input)) return undefined
  const w = call.writes
  const temp = tempWords(call.raw)
  let unnamed = false
  const lands = (e: Landing): boolean => {
    const p = e.path ?? e.folder
    if (p === undefined) {
      const inTemp = temp(e.word).startsWith(`${MARK}/`)
      if (HOOKS_WORD.test(e.word)) return !inTemp
      unnamed ||= !inTemp
      return false
    }
    if (inside(p)) return true
    return e.tree === true && hooks.startsWith(`${flat(p)}/`) && !(e.names?.length && e.names.every(matchesNoHook))
  }
  if ([...w.files, ...w.changes, ...(w.byGit ?? [])].some(lands)) return HOOKS_REFUSAL
  for (const u of w.unnamed) {
    if ((u.targets ?? []).some(inside) || (u.into !== undefined && inside(u.into))) return HOOKS_REFUSAL
    if (u.into === undefined && !u.targets) unnamed = true
  }
  if (w.unread?.length || call.commands.some(c => c.unread || c.verdict?.does === 'unreadable' || (c.program && 'unreadable' in c.program))) unnamed = true
  return unnamed && HOOKS_NAMED.test(namedBesideRuns(call.raw, (w.runs ?? []).map(r => r.script))) ? HOOKS_UNNAMED : undefined
}

const lessonsWritten = (w: ModKitWrites): boolean =>
  [...w.files, ...w.changes].some(f => isLessons(f.path ?? f.word)) ||
  w.unnamed.some(u => [...u.words, ...u.inputs, ...(u.targets ?? []), ...(u.into ? [u.into] : [])].some(isLessons)) ||
  (w.runs ?? []).some(r => r.args.some(a => isLessons(a.path ?? a.word)))

const ghRefusal = async (c: Cmd, dir: string | null, call: OvernightCall, look: Look): Promise<string | undefined> => {
  if (c.gh?.sub === 'pr' && c.gh.act === 'merge') {
    const to = await mergeTarget(c.gh, dir, call, look)
    if ('why' in to) return to.why
    if (!hasFlag(c.gh, '--admin')) return undefined
    return call.adminMerge ? call.adminMerge(c.gh, to.repo) : 'run gh pr merge with --admin, which nothing here could hold to green checks'
  }
  const ban = ghBan(c.gh)
  if (!ban) return undefined
  if ('refuse' in ban) return ban.refuse
  const elsewhere = hidden(call) !== undefined || otherHost(call) !== undefined || hasFlag(c.gh as ModKitGh, '--hostname')
  const repo = elsewhere ? null : ban.deletes.repo === undefined ? call.ghRepo : ban.deletes.repo
  return deleteRefusal([ban.deletes.branch], { dir, ...(repo !== undefined ? { repo } : {}), remote: true }, look)
}

const commandsRefusal = async (commands: readonly Cmd[], from: string | null, call: OvernightCall, look: Look): Promise<string | undefined> => {
  let dir = from
  const stack: (string | null)[] = []
  const temp = tempWords(call.raw)
  const worktrees = commands.some(c => c.git?.sub === 'worktree')
  const envNamed = gitEnvNamed(call.raw, [...commands])
  const variablesHandRules = variablesReroute(call.raw)
  const settingsHanded = GIT_SETTINGS_HANDED.test(call.raw) || commands.some(c => c.git !== undefined && !plainGlobals(c.words, c.git))
  const gone = !settingsHanded && commands.every(mayShareSpare) ? commands.flatMap(c => (c.git ? (localDeletes(c.git.sub ?? '', withoutRedirects(c.git.args)) ?? []) : [])) : null
  for (const c of commands) {
    let words = c.words
    while (['npx', 'bunx'].includes(name(words[0]))) words = words.slice(1).filter((x, i) => i > 0 || !x.startsWith('-'))
    const cmd = name(words[0])
    if (cmd === '(') {
      stack.push(dir)
      continue
    }
    if (cmd === ')') {
      dir = stack.length ? (stack.pop() as string | null) : dir
      continue
    }
    if (cmd === 'cd' || cmd === 'pushd') {
      const to = words.slice(1).find(a => !a.startsWith('-') || a === '-')
      dir = to === undefined ? resolveDir(to, dir, call.home) : resolveIn(to, dir, call.home, temp)
      continue
    }
    if (cmd === 'popd') {
      dir = null
      continue
    }
    if (c.program && 'text' in c.program && c.verdict && /lessons\.md/i.test(c.program.text)) return 'write to LESSONS.md'
    if (c.git) {
      const why = await gitRefusal(c.git, dir, call.home, look, { temp, elsewhere: gitElsewhere(c.words, c.git, envNamed, call.raw), worktrees, envNamed, rerouted: variablesHandRules || reroutedBy(c) }, gone, handedWords(c))
      if (why) return why
      continue
    }
    if (cmd === 'gh') {
      const why = await ghRefusal(c, dir, call, look)
      if (why) return why
      continue
    }
    const why = syncRefusal(words, dir, call) ?? serviceBan(words) ?? sendBan(words)
    if (why) return why
  }
  return undefined
}

export const overnightRefusal = async (call: OvernightCall, look: Look): Promise<string | undefined> => {
  const { tool, input } = call
  if (EDITORS.has(tool)) return isLessons(String(input.file_path ?? input.notebook_path ?? '')) ? 'write to LESSONS.md' : (awakeMarkRefusal(call) ?? installedHooksRefusal(call))
  if (!runsCommand(tool, input)) return connectorBan(tool, input)
  if (!call.raw.trim()) return 'run a Bash call with no command'
  if (lessonsWritten(call.writes)) return 'write to LESSONS.md'
  return awakeMarkRefusal(call) ?? installedHooksRefusal(call) ?? commandsRefusal(await expandCommands(call.commands, call.read, call.writes), call.cwd, call, look)
}
