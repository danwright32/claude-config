import type { ModKitGh, ModKitWrites } from '../.claude-plugin/types/mod-kit/index.d.ts'
import { graphqlCall, graphqlWords, operations } from './mod-kit/apimerge.ts'
import { DEPLOYERS, EDITORS, databaseRefusal, dbToolRefusal, flagOf, hasFlag, inScratch, type Cmd } from './nobuild.ts'
import { browserRefusal, type Browser } from './browser.ts'
import { gitEnvNamed, gitEnvSpelled, gitGlobals, gitPlace, type GitRead } from './gitplace.ts'
import { awakeDirOf, sleepDir } from './sleep.ts'

// Sleep mode phase 3 (#834): what is refused while the Mac sleeps, judged by what a call DOES and
// by the repository it reaches, never by a phrase anywhere in it (L673). Dan's decision, 2026-10-06
// (plan-lite picker): "Everything not banned". Claude Code's own permission prompts are approved
// overnight in the enrolled sessions unless the call is on this list, and the list is refused
// outright in every session while asleep, whatever the classifier would say. The lessons audit
// recommended an allow list instead (L42, L615); Dan chose the ban list knowing an action it does
// not name is approved. So the list here is the plan's, item for item:
//
// - issue, label and milestone writes by gh or gh api, except filing an issue with its milestone
//   and labels on this checkout's repository (Dan, 2026-11-09, #2581), and except the one label that
//   repository's own merge gate requires, set by gh pr create or gh pr edit --add-label on a PR this
//   session opened (requiredlabel.ts, #3439); any other GitHub write (a comment, which
//   decision 3 needs on the issue being worked, a review, a close) only on the repository the
//   checkout is, everything gh does but a short list of known reads counting as a write, and one
//   whose repository cannot be told is refused (L75), each cause in its own words; from a folder
//   that is no checkout, a comment or a new issue alone goes to the repository the command itself
//   names, where the night's lists hold that repository open for a night worker (#4382), and no
//   write goes anywhere while the session's own GH_HOST names another host; whatever `rtk proxy`
//   runs is judged as the same command written plainly, and a line running gh that way may write
//   files only into the session notes folder or the scratchpad (#2937, recorded on its PR);
// - LESSONS.md written by any route in command position, a script file handed it as its argument
//   included (#1592);
// - a session's awake mark changed by any route, which only /wake-here's own hook writes (#4498,
//   awakeMarkRefusal below);
// - every write tool under mcp__claude_ai_* and mcp__posthog__*, and Supabase and psql writes;
// - on every other MCP server too, any tool whose own name says it deletes, removes or pauses
//   (#3740); every other tool on a server those two families do not hold is on no list;
// - any Chrome tool (mcp__claude-in-chrome__*) outside a tab this session created or off a test
//   host, readers included, and anything reaching past the session's tabs (browser.ts, #2064),
//   except closing a tab first listed in its tab group after its own click, typing, form fill
//   or script in a tab it created (#3099);
//   headless automation (Playwright, by tool or by command) is on no list;
// - git checkout or switch in a primary checkout (H7);
// - force pushes and branch deletes, except the merged branch a gh pr merge deletes with -d
//   (Dan, 2026-11-09, #2580);
//   none of these three in a throwaway repository under the temp folder (#1124), below;
// - claude-sync send, sync, apply-only and install, and a pull from anywhere but the live sync clone
//   or with its environment changed. The live clone's pull is the config repository's deploy step
//   (#1106), judged against the night's lists by phase 7 (mergedeploy.ts), never here.
//
// Pure but for the questions only the disk can answer, asked through `Look`; an answer it
// cannot give is null, which refuses. A text match always has a way around it, so the wake check
// (wakecheck.ts) reads what really happened overnight.

/** The questions only the disk can answer. Null when it cannot be said, which refuses. */
export type Look = {
  /** The one GitHub repository a folder's remotes name, as owner/name in lower case. */
  repoOf: (dir: string) => Promise<string | null>
  /** Whether a folder is in a primary checkout (true) or a linked worktree (false). */
  isPrimary: (dir: string) => Promise<boolean | null>
  /** What the disk shows at the path a command runs from: `none` only where a folder is there and it is in no git working tree. */
  standing: (dir: string) => Promise<Standing | null>
}

/**
 * What the disk shows at the path a command runs from: a folder in a git working tree, a folder in
 * none, nothing at all, or a file. A shell cannot stand in the last two, so a command after a cd to
 * one runs wherever the shell already was.
 */
export type Standing = 'checkout' | 'none' | 'missing' | 'file'

/**
 * One call as the mod reads it. `raw` is the Bash command as written; `ghRepo` the session's GH_REPO
 * as gh reads it (mod-kit's $.modkit.ghRepo, #961): absent when it is not set, null when it is set
 * but names no repository that can be read, which refuses every write that names none itself.
 * `ghHost` is the session's own GH_HOST as it is set, absent when it is not: gh sends every call
 * that names no host of its own there, so any but github.com refuses every write (#4382).
 */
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
  /** For a Chrome call: the tabs this session created, the ones its own action opened (#3099) and the project's test hosts; absent, none (#2064). */
  browser?: Browser
  /**
   * The judge of a `gh pr merge --admin` that passed the repository rule (adminmerge.ts, #2125): why
   * it is refused, or undefined to allow it. Absent, every admin merge is refused.
   */
  adminMerge?: (gh: ModKitGh, repo: string) => Promise<string | undefined>
  /**
   * The judge of a `gh pr create` or `gh pr edit` that sets a label and passed the repository rule
   * (requiredlabel.ts, #3439): why it is refused, or undefined to allow it. Absent, every label set
   * on a PR is refused.
   */
  requiredLabel?: (gh: ModKitGh, repo: string) => Promise<string | undefined>
  /**
   * The judge of a comment or a new issue posted from a folder that is no checkout, to the
   * repository the command itself names (mergedeploy.ts's postRefusal, #4382): why the night does
   * not hold that repository open for this session, or undefined to allow it. Absent, every write
   * from such a folder is refused.
   */
  nightPost?: (repo: string) => Promise<string | undefined>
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
// goes ahead, and the same reaching a real checkout or a remote stays refused. The temp folder is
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
/**
 * How the words of one Bash call read a folder in the temp folder: `$(mktemp ...)` making one
 * there, a variable every assignment of which in the line is such a mktemp, and $TMPDIR while the
 * line does not set it, each put in a word as a path under MARK. A variable set any other way
 * anywhere in the line (a second assignment, a for or a read, ${T:-x}) is left as written, so the
 * folder cannot be resolved and whatever needed it is judged as before.
 */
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
const gitElsewhere = (words: readonly string[], g: NonNullable<Cmd['git']>, envNamed: boolean, raw: string): boolean => {
  const globals = gitGlobals(words, g)
  const plain = globals.length === 0 || (globals.length === 2 && globals[0] === '-C')
  return !plain || envNamed || gitEnvSpelled(raw)
}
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

// Whether code that can run a process names a program where a process would run it (git #1124, gh
// #1132), rather than the word anywhere: on 2026-10-13 a python edit was refused for writing
// "Scanning git work" and "import subprocess" into a file. A program runs from code when it starts
// a quoted string or a shell command inside one (`['git', ...]`, `'/usr/bin/git'`, `"cd x && git
// push"`, a backtick), or when `calls` finds it runs from the words after it: the word straight
// after, then every word of the code text past that, since code has no command boundary to stop
// at. Prose naming it with neither (a git repository, the .gitignore, --git-dir, the gh CLI,
// gh-pages) runs nothing; prose that reads as a command ("then git push", "rerun with gh run
// rerun") still counts. A program with nothing after it in its string but a placeholder or the
// string's end (`'sudo gh ' + sub`, `f'sudo gh {sub}'`) runs from code when that string is built
// while the code runs (`built`), since the whole command arrives then (#2225). A quote with a
// letter straight after it is an apostrophe (`gh's own store`), not the string's end. Either way
// the program may be named by its path after another word (`sudo /opt/homebrew/bin/gh`, #2225).
// sitesFrom gives where in the text each such run starts, at the program's own name (past any path
// before it), so each one can be judged on its own (#2939); runsFrom is whether there is any.
const sitesFrom = (program: string, calls: (after: readonly string[]) => boolean, built: (text: string, at: number) => boolean = () => false) => {
  const starts = new RegExp(`(?:['"\`]|;|&&|\\|\\||\\||\\$\\(|\\(|\\n)[ \\t]*(?:[\\w.~/-]*\\/)?${program}(?=[\\s'"\`;|&)]|$)`, 'g')
  const followed = new RegExp(`(?<![\\w.$/-])(?:[\\w.~/-]*\\/)?${program}[ \\t]+(-[\\w-]*|[a-z][\\w-]*)`, 'g')
  const bare = new RegExp(`(?<![\\w.$/-])(?:[\\w.~/-]*\\/)?${program}(?=[ \\t]*(?:['"\`](?![A-Za-z])|[{$%]|$))`, 'g')
  const tail = new RegExp(`${program}[ \\t]+(?:-[\\w-]*|[a-z][\\w-]*)$`)
  const wordsAfter = (text: string, m: RegExpExecArray): string[] => [m[1] ?? '', ...(text.slice((m.index ?? 0) + m[0].length).match(/[\w-]+/g) ?? [])]
  return (text: string): number[] => {
    const at = new Set<number>()
    for (const m of text.matchAll(starts)) at.add(m.index + m[0].length - program.length)
    for (const m of text.matchAll(followed)) if (calls(wordsAfter(text, m)) || ((m[1] ?? '').startsWith('-') && built(text, m.index))) at.add(m.index + (tail.exec(m[0])?.index ?? 0))
    for (const m of text.matchAll(bare)) if (built(text, m.index)) at.add(m.index + m[0].length - program.length)
    return [...at].sort((a, b) => a - b)
  }
}
const runsFrom = (program: string, calls: (after: readonly string[]) => boolean, built: (text: string, at: number) => boolean = () => false) => {
  const sites = sitesFrom(program, calls, built)
  return (text: string): boolean => sites(text).length > 0
}
// Whether the string a word at `at` sits in is built while the code runs, so whatever follows the
// word there is only known then: a placeholder inside it after the word (`{sub}`, `%s`, `$SUB`), or
// something joined onto it (`+`, `%`, `.format`, `.join`, `.concat`, a variable or another string
// straight after it closes, `+` before it opens, or a `.join(` it is an argument of), or it is put
// in a variable (`cmd = '...'`, `cmd += '...'`) or held in a list (heldInList) that later code can
// join anything onto. A word outside any string is in no built string.
const QUOTES = `'"\``
const builtAround = (text: string, at: number): boolean => {
  let open = at - 1
  while (open >= 0 && !QUOTES.includes(text[open] ?? '')) open--
  if (open < 0) return false
  const close = text.indexOf(text[open] ?? '', at)
  if (/[{$]|%[\w(]/.test(text.slice(at, close < 0 ? undefined : close))) return true
  if (close < 0) return false
  const before = text.slice(0, open)
  return /\+\s*[A-Za-z]{0,2}$/.test(before) || /[^=!<>]=\s*[A-Za-z]{0,2}$/.test(before) || /\.join\(\s*\[?[^()]*$/.test(before) || /^(?:\s*(?:\+|%|\.(?:format|join|concat)\b)|[\w$'"`])/.test(text.slice(close + 1)) || heldInList(text, open)
}
// Whether the string opening at `open` is an element of a list (`['sudo gh -R o/r', sub]`), a tuple
// (`('sudo gh -R o/r', sub)`) or an item appended to one (`parts.append(...)`, `parts.push(...)`):
// the innermost bracket left open before it is a `[`, or a `(` that is no call's (nothing before
// it, or a keyword such as `in` or `return`) or one that appends. Code can join a list's elements with anything later (#2225). An argument of any other
// call (`print('see gh --help', x)`) is in no list.
const heldInList = (text: string, open: number): boolean => {
  let depth = 0
  for (let i = open - 1; i >= 0; i--) {
    const ch = text[i] ?? ''
    if (')]}'.includes(ch)) depth++
    else if ('([{'.includes(ch)) {
      if (depth > 0) { depth--; continue }
      if (ch === '[') return true
      if (ch === '{') return false
      const head = text.slice(0, i)
      return !/[\w$)\]]\s*$/.test(head) || /(?<![\w$.])(?:in|of|return|yield|and|or|not|if|elif|else|await)\s*$/.test(head) || /\.(?:append|push|unshift|insert)\s*$/.test(head)
    }
  }
  return false
}
// git runs from code when one of its subcommands or any option follows it.
const callsWith = (subcommands: ReadonlySet<string>) => (after: readonly string[]): boolean => {
  const next = after[0]
  return next !== undefined && (next.startsWith('-') || subcommands.has(next))
}
const GIT_SUBCOMMANDS: ReadonlySet<string> = new Set(['add', 'am', 'apply', 'archive', 'bisect', 'blame', 'branch', 'bundle', 'checkout', 'cherry-pick', 'clean', 'clone', 'commit', 'config', 'describe', 'diff', 'fetch', 'filter-branch', 'filter-repo', 'format-patch', 'fsck', 'gc', 'grep', 'init', 'log', 'ls-files', 'ls-remote', 'ls-tree', 'merge', 'mv', 'notes', 'pull', 'push', 'range-diff', 'rebase', 'reflog', 'remote', 'repack', 'replace', 'reset', 'restore', 'revert', 'rev-list', 'rev-parse', 'rm', 'shortlog', 'show', 'show-ref', 'sparse-checkout', 'stash', 'status', 'submodule', 'switch', 'tag', 'update-index', 'update-ref', 'worktree'])
const runsGitFrom = callsWith(GIT_SUBCOMMANDS)
export const runsGit = runsFrom('git', runsGitFrom)

// #2939: code whose every git call is a local read goes ahead overnight. Each place runsGit finds a
// git running is read on its own, and the code passes only when every one is a read. A call's
// arguments are taken from the code in one of two shapes. As an element of a list of arguments
// (`['git', '-C', wt, 'show', ref]`, `execFileSync('git', [...])`), each later element is one
// argument: a quoted string is one written out, and anything else is known only when the code runs,
// which only the folder -C names may be, since after the subcommand it could be --output. The list
// must also be the whole argument the process call is handed (handedWhole), or nothing is read.
// As a command line in a string or a script (`'git log -5'`), its words run up to the string's end or
// a command boundary, and the string must not be built while the code runs (builtAround), since a
// placeholder there could carry a second command. The arguments are then handed, each written out or
// marked unread, to mod-kit's one reading of a git command (through the call's own reader), which
// finds the subcommand. The call is a read when that subcommand is written out and reads without
// writing or reaching a remote, nothing before it but -C and its folder or an option that only quiets
// git, and no --output after it. Anything else (git alone in its string with its subcommand joined on
// later, a subcommand in a variable, -c, any other option) is not a read, so the code stays refused.
export const GIT_LOCAL_READS: ReadonlySet<string> = new Set(['show', 'cat-file', 'log', 'diff', 'rev-parse', 'rev-list', 'ls-files', 'ls-tree', 'merge-base', 'show-ref', 'for-each-ref', 'blame', 'describe', 'shortlog'])
const GIT_QUIET: ReadonlySet<string> = new Set(['--no-pager', '-P', '--no-optional-locks', '--literal-pathspecs', '--no-replace-objects'])
// The word an argument known only when the code runs stands as: no subcommand and no option.
const UNREAD_ARG = '<unread>'
type Arg = { lit: boolean; v: string }
const gitArgsRead = async (args: readonly Arg[], read: OvernightCall['read']): Promise<boolean> => {
  const words = ['git', ...args.map(a => (a.lit ? a.v : UNREAD_ARG))]
  const cmds = await read(words.map(w => `'${w.replace(/'/g, `'\\''`)}'`).join(' '))
  const c = cmds[0]
  // Read back as the one command it was written as, word for word, or it is not this call.
  if (cmds.length !== 1 || !c?.git?.sub || c.words.length !== words.length || c.words.some((w, i) => w !== words[i])) return false
  const { sub, args: after } = c.git
  if (!GIT_LOCAL_READS.has(sub)) return false
  const before = c.words.slice(1, c.words.length - after.length - 1)
  for (let i = 0; i < before.length; i++) {
    if (before[i] === '-C' && i + 1 < before.length) i++
    else if (!GIT_QUIET.has(before[i] as string)) return false
  }
  // An argument known only when the code runs could be --output, so the call is not read as a read.
  if (after.includes(UNREAD_ARG)) return false
  // --output writes a file; git takes any unambiguous prefix of four characters or more (--outp).
  return !after.some(a => {
    const flag = a.split('=')[0] ?? ''
    return flag.length >= 4 && '--output'.startsWith(flag)
  })
}
// The elements of a list of arguments from `from` to its closing bracket, with where that bracket is
// and whether the list opened its own `[` after `from` (`execFileSync('git', [...])`), or undefined
// when it never closes.
type ListRead = { args: Arg[]; close: number; own: boolean }
const listArgs = (text: string, from: number): ListRead | undefined => {
  const out: Arg[] = []
  let i = from
  let opened = false
  while (i < text.length) {
    const ch = text[i] as string
    if (/[\s,]/.test(ch)) { i++; continue }
    if (ch === '[' && !opened && out.length === 0) { opened = true; i++; continue }
    if (ch === ']' || ch === ')') return { args: out, close: i, own: opened }
    // One element: up to a comma or closing bracket outside any bracket or string of its own.
    const start = i
    let depth = 0
    while (i < text.length) {
      const c = text[i] as string
      if (QUOTES.includes(c)) {
        const end = text.indexOf(c, i + 1)
        if (end < 0) return undefined
        i = end + 1
        continue
      }
      if ('([{'.includes(c)) depth++
      else if (')]}'.includes(c)) { if (depth === 0) break; depth-- }
      else if (c === ',' && depth === 0) break
      i++
    }
    const el = text.slice(start, i).trim()
    const q = el[0] ?? ''
    // Written out: one quoted string and nothing joined on, with nothing inside a template can fill.
    const lit = QUOTES.includes(q) && el.length >= 2 && el.endsWith(q) && !el.slice(1, -1).includes(q) && !el.includes('\\') && !(q === '`' && el.includes('${'))
    out.push({ lit, v: lit ? el.slice(1, -1) : el })
  }
  return undefined
}
// The lessons review of #3009: a list read only up to its closing bracket says nothing about what the
// code does with it after, and `['git', 'log'] + extra`, `.concat(extra)`, `cmd += [...]`,
// `cmd.append(...)` or a list handed to a function of the code's own can each add --output. So the
// list passes only when it is the whole argument a process call is handed: the first positional
// argument of a call named in PROCESS_CALLS (or its `args=` keyword), or a variable assigned the list
// once and named nowhere else but as that whole argument; or, in `execFileSync('git', [...])`, the
// list after git in the call itself. After its closing bracket comes only the call's own closing or a
// separator. Anything else cannot be read, so the code stays refused.
const PROCESS_CALLS: ReadonlySet<string> = new Set(['run', 'call', 'check_call', 'check_output', 'Popen', 'execv', 'execvp', 'execvpe', 'execl', 'execlp', 'execle', 'execlpe', 'posix_spawn', 'posix_spawnp', 'execFileSync', 'execFile', 'spawnSync', 'spawn', 'system', 'exec', 'capture2', 'capture2e', 'capture3', 'popen3'])
const reEscape = (s: string) => s.replace(/[$]/g, '\\$')
// The index and character of the first one at or before `i` that is not white space ('' at the start).
const backTo = (text: string, i: number): [number, string] => {
  while (i >= 0 && /\s/.test(text[i] ?? '')) i--
  return [i, text[i] ?? '']
}
const forwardTo = (text: string, i: number): [number, string] => {
  while (i < text.length && /\s/.test(text[i] ?? '')) i++
  return [i, text[i] ?? '']
}
// Whether the `(` at `paren` opens a call to a process: its name is one of PROCESS_CALLS and the code
// does not define or rebind that name itself, where it could do anything with the list first.
const processCall = (text: string, paren: number): boolean => {
  const n = /(?:^|[^\w$])([A-Za-z_$][\w$]*)\s*$/.exec(text.slice(0, paren))?.[1]
  if (n === undefined || !PROCESS_CALLS.has(n)) return false
  const e = reEscape(n)
  return !new RegExp(`\\b(?:def|function|class|const|let|var|as)\\s+${e}(?![\\w$])|(?<![\\w$.])${e}\\s*=(?!=)`).test(text)
}
// The bracket the list git is in opens at: back from git's opening quote over white space, commas
// and written out strings only; -1 when anything else comes first (a variable, a spread, a join).
const listOpen = (text: string, quote: number): number => {
  let i = quote - 1
  while (i >= 0) {
    const ch = text[i] ?? ''
    if (/[\s,]/.test(ch)) { i--; continue }
    if (QUOTES.includes(ch)) {
      const o = text.lastIndexOf(ch, i - 1)
      if (o < 0) return -1
      i = o - 1
      continue
    }
    return ch === '[' || ch === '(' ? i : -1
  }
  return -1
}
// Whether what follows the argument ending at `close` is the call's own closing or the next argument.
const argumentEnds = (text: string, close: number): boolean => {
  const next = forwardTo(text, close + 1)[1]
  return next === ')' || next === ','
}
// Whether the expression from `start` to `close` (a list literal, or a variable's name) is the whole
// first argument of a process call, or its whole `args=` keyword argument.
const wholeArgument = (text: string, start: number, close: number): boolean => {
  if (!argumentEnds(text, close)) return false
  const [p, prev] = backTo(text, start - 1)
  if (prev === '(') return processCall(text, p)
  if (prev !== '=' || /[=!<>+\-*/%&|^:~]/.test(text[p - 1] ?? '')) return false
  const k = backTo(text, p - 1)[0]
  if (!/(?<![\w$.])args$/.test(text.slice(0, k + 1))) return false
  const [, sep] = backTo(text, k - 4)
  if (sep !== '(' && sep !== ',') return false
  // The keyword's call: the innermost bracket left open before it, which must be a process call's.
  let depth = 0
  for (let i = k - 4; i >= 0; i--) {
    const ch = text[i] ?? ''
    if (')]}'.includes(ch)) depth++
    else if ('([{'.includes(ch)) {
      if (depth > 0) { depth--; continue }
      return ch === '(' && processCall(text, i)
    }
  }
  return false
}
// Whether the list git is in, from `open` to `close`, is assigned to a variable the code names once
// more, and that once as the whole argument of a process call: nothing else can have changed it.
const heldWhole = (text: string, open: number, close: number): boolean => {
  const [p, prev] = backTo(text, open - 1)
  if (prev !== '=' || /[=!<>+\-*/%&|^:~]/.test(text[p - 1] ?? '')) return false
  const assigned = /(?<![\w$.])([A-Za-z_$][\w$]*)\s*$/.exec(text.slice(0, p))
  const name = assigned?.[1]
  if (assigned === null || name === undefined) return false
  // The assignment ends its statement: a `;`, the end, or a new line that starts another statement
  // (not one continuing the expression, such as `.concat(` on the next line).
  let i = close + 1
  let line = false
  while (i < text.length && /\s/.test(text[i] ?? '')) { if (text[i] === '\n') line = true; i++ }
  const next = text[i] ?? ''
  if (!(next === '' || next === ';' || (line && /[A-Za-z_$#}]/.test(next)))) return false
  // The name twice in the whole code: the assignment, then the one use after the list.
  const named = [...text.matchAll(new RegExp(`(?<![\\w$.])${reEscape(name)}(?![\\w$])`, 'g'))].map(m => m.index)
  const use = named[1]
  if (named.length !== 2 || named[0] !== assigned.index || use === undefined || use <= close) return false
  return wholeArgument(text, use, use + name.length - 1)
}
// Whether the list of git's arguments, git's quote at `quote`, is the whole of what the code hands the
// process call (see PROCESS_CALLS).
const handedWhole = (text: string, quote: number, list: ListRead): boolean => {
  const open = listOpen(text, quote)
  if (open < 0) return false
  if (list.own) return text[open] === '(' && processCall(text, open) && text[list.close] === ']' && argumentEnds(text, list.close)
  if (text[list.close] !== (text[open] === '[' ? ']' : ')')) return false
  // `system('git', 'log')`: the call's own brackets hold the arguments, so its closing is theirs.
  if (text[open] === '(' && processCall(text, open)) return true
  // A `(` straight after a name is some other call's (`print(`, a function of the code's own).
  if (text[open] === '(' && /[\w$)\]]$/.test(text.slice(0, open).trimEnd())) return false
  return wholeArgument(text, open, list.close) || heldWhole(text, open, list.close)
}
const gitSites = sitesFrom('git', runsGitFrom)
const gitCallReads = async (text: string, at: number, read: OvernightCall['read']): Promise<boolean> => {
  const end = at + 'git'.length
  let word = at
  while (word > 0 && /[\w.~/-]/.test(text[word - 1] ?? '')) word--
  const before = text[word - 1] ?? ''
  const after = text[end] ?? ''
  if (QUOTES.includes(before) && after === before) {
    const list = listArgs(text, end + 1)
    return list !== undefined && handedWhole(text, word - 1, list) && (await gitArgsRead(list.args, read))
  }
  if (after !== ' ' && after !== '\t') return false
  if (builtAround(text, at)) return false
  // A string git starts ends at its own closing quote; git anywhere else runs to a command boundary,
  // and a quote in a word there leaves the word unread. A word a shell would expand (a variable, a
  // substitution, a glob, a leading ~) or quote is unread too, so after the subcommand it refuses.
  let body = text.slice(end)
  if (QUOTES.includes(before)) {
    const close = body.indexOf(before)
    if (close < 0) return false
    body = body.slice(0, close)
  }
  // The & of an `&>` or `&>>` redirect ends no command (#3021: cut there, `git log &> notes.md` was
  // read as `git log` alone and the write went ahead), so the redirect stays a word of the line,
  // unread as every word holding a > is, and the call is refused.
  const stop = body.search(/[\n;|)]|&(?!>)/)
  const line = stop < 0 ? body : body.slice(0, stop)
  return gitArgsRead(line.split(/[ \t]+/).filter(Boolean).map(v => ({ lit: !/[{}$%`'"\\*?()<>[\]]/.test(v) && !v.startsWith('~'), v })), read)
}
/** Whether every git call runsGit finds in the code is a local read (#2939); false when it finds none. */
export const gitReadsOnly = async (text: string, read: OvernightCall['read']): Promise<boolean> => {
  const sites = gitSites(text)
  for (const at of sites) if (!(await gitCallReads(text, at, read))) return false
  return sites.length > 0
}
// gh's subcommands. A user's own gh alias or extension in that place is not seen; the wake check is
// the backstop.
const GH_SUBCOMMANDS: ReadonlySet<string> = new Set(['alias', 'api', 'attestation', 'auth', 'browse', 'cache', 'co', 'codespace', 'completion', 'config', 'extension', 'gist', 'gpg-key', 'issue', 'label', 'org', 'pr', 'project', 'release', 'repo', 'ruleset', 'run', 'search', 'secret', 'ssh-key', 'status', 'variable', 'workflow'])
// A gh given the words after it, as a word of another command (a wrapper passing it on, read as
// mod-kit's reader reads it) or in code text: it runs gh when one of gh's subcommands follows it,
// or when flags follow and a subcommand comes anywhere after them, whichever of those flags take a
// value (`gh -R o/r pr merge`). Flags with no subcommand after them are another command's own, as
// in a search for the word (`grep -n -e gh -e pipeline src`, #2127, and the same in code, #2159):
// gh could reach none of its commands. In code, flags after gh in a string built while the code
// runs (builtAround) count too, since the subcommand may only arrive then (Dan's condition for
// #2159, 2026-11-04).
const ghRunsFrom = (after: readonly string[]): boolean => {
  const next = after[0]
  if (next === undefined) return false
  return GH_SUBCOMMANDS.has(next) || (next.startsWith('-') && after.some(w => GH_SUBCOMMANDS.has(w)))
}
export const runsGh = runsFrom('gh', ghRunsFrom, builtAround)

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
const pushRefusal = (args: readonly string[]): string | undefined => {
  const short = shortFlags(args)
  if (args.some(a => spells(a, FORCES)) || short.includes('f')) return 'force push'
  if (args.some(a => spells(a, DELETES)) || short.includes('d')) return 'delete a branch'
  for (const a of args) {
    if (a.startsWith('-')) continue
    // A plus leading either side of a refspec forces it, as git reads one, or fails closed where it does not.
    if (a.split(':').some(side => side.startsWith('+'))) return 'force push'
    if (a.startsWith(':')) return 'delete a branch'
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

// How a call reads the temp folder (#1124): `temp`, its words as tempWords reads them; `elsewhere`,
// whether git was told to use another repository's git folder or work tree; `worktrees`, whether
// any git in the line adds or moves a worktree, which can put a real repository's branches there;
// `envNamed`, whether the call names GIT_DIR, GIT_WORK_TREE or GIT_COMMON_DIR anywhere (#3398).
type TempReading = { temp: (w: string) => string; elsewhere: boolean; worktrees: boolean; envNamed: boolean }
const gitRefusal = async (g: GitRead, dir: string | null, home: string, look: Look, t: TempReading): Promise<string | undefined> => {
  const sub = g.sub ?? ''
  const args = g.args
  if (GIT_PUTS_BACK.has(sub) && args.some(isLessons)) return 'write to LESSONS.md'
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
  if (sub === 'push') {
    const why = pushRefusal(args)
    return why && (t.elsewhere || !pushesToTemp(args, where, home, t.temp)) ? why : undefined
  }
  if (sub === 'branch') {
    const short = shortFlags(args)
    return (args.some(a => spells(a, ['--delete'])) || short.includes('d') || short.includes('D')) && !(await ownBranches()) ? 'delete a branch' : undefined
  }
  if (sub === 'update-ref' && args.includes('-d') && args.some(a => a.startsWith('refs/heads/'))) return (await ownBranches()) ? undefined : 'delete a branch'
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

// ---- gh ----

// Every gh call is read by mod-kit's one reading of gh's arguments ($.modkit.gh, #961), once per
// command, as the command's `gh`.
// Overnight, gh is judged by two short lists, never a list of what it must not do, which would
// always be missing the next one (#834 reviews): what only reads, which goes ahead wherever it
// points, and the few writes overnight work needs, which go only to the checkout's own repository.
// Everything else gh does is refused, on any repository: being on the right repository is not
// enough for a write (repo delete, release, secret, a workflow run).
const GH_READ_ACTS = new Set(['view', 'list', 'status', 'diff', 'checks', 'watch'])
const GH_READ_SUBS = new Set(['search', 'help', 'version', 'completion', 'status'])
// The writes overnight work needs, each a subcommand and action and the only flags it may carry
// beyond -R or --repo: a comment on the issue being worked (decision 3), filing an issue with its
// milestone and labels (Dan, 2026-11-09, #2581: the issue field gate still judges each one),
// opening, readying and merging its PR (phase 7 judges merges further), with the merged branch
// deleted (#2580), and changing that PR's title or body. No merge skips its checks: --admin is refused unless
// the judge handed in (`adminMerge`, adminmerge.ts, #2125) finds the repository opted in and its
// pinned head commit green on GitHub. One left to land once its checks pass (--auto) still waits on them.
const BODY = ['-t', '--title', '-b', '--body', '-F', '--body-file']
const GH_WRITES: Record<string, string[]> = {
  'issue comment': ['-b', '--body', '-F', '--body-file'],
  'issue create': [...BODY, '-m', '--milestone', '-l', '--label'],
  'pr comment': ['-b', '--body', '-F', '--body-file'],
  'pr create': [...BODY, '-B', '--base', '-H', '--head', '-d', '--draft', '-f', '--fill', '--fill-first', '--fill-verbose'],
  'pr edit': BODY,
  'pr ready': [],
  'pr merge': ['-s', '--squash', '-m', '--merge', '-r', '--rebase', '-t', '--subject', '-b', '--body', '-F', '--body-file', '--match-head-commit', '--auto', '-d', '--delete-branch'],
}
// GraphQL mutations that are issue, label and milestone writes, named in the refusal as such; every
// mutation is refused overnight, each by its exact name.
const BANNED_MUTATIONS = new Set(['createIssue', 'updateIssue', 'closeIssue', 'reopenIssue', 'deleteIssue', 'transferIssue', 'pinIssue', 'unpinIssue', 'createLinkedBranch', 'addSubIssue', 'removeSubIssue', 'reprioritizeSubIssue', 'updateIssueComment', 'deleteIssueComment', 'addLabelsToLabelable', 'removeLabelsFromLabelable', 'clearLabelsFromLabelable', 'createLabel', 'updateLabel', 'deleteLabel'])
const LABELS_ON_PR: Record<string, string[]> = {
  edit: ['--add-label', '--remove-label', '--milestone', '-m', '--remove-milestone'],
  create: ['--label', '-l', '--milestone', '-m'],
}
/** What every label or milestone on a PR is refused as; the judge of a required label adds why in brackets. */
export const LABEL_REFUSAL = 'set labels or a milestone on a PR'
/**
 * Of those flags, the ones that set a label, by `gh pr` action (#3439). A PR carrying one of these
 * and none of the others (no milestone, no label removed) is a write to judge further: the judge
 * handed in (`requiredLabel`, requiredlabel.ts) allows only the one label the repository's own merge
 * gate requires, on a PR this session opened. Everything else in LABELS_ON_PR is refused here.
 */
export const SETS_LABEL: Readonly<Record<string, readonly string[]>> = { create: ['--label', '-l'], edit: ['--add-label'] }
const COMMENT_ENDPOINT = /^repos\/[^/]+\/[^/]+\/(?:issues|pulls)\/\d+\/comments$/
const REPO_FLAGS = ['-R', '--repo', '--help', '-h']

// The two writes that are posts: a comment and a new issue. From a folder that is no checkout they
// alone may go to the repository the command names (#4382); every other listed write acts on a
// branch or on a pull request this session opened, which only a checkout holds.
const POSTS: ReadonlySet<string> = new Set(['issue comment', 'pr comment', 'issue create'])

// What gh is asked to do: refused outright, a write to judge by the repository it reaches, or a
// read (undefined). REST and GraphQL reach the same decision through the same outcomes. `a` is
// mod-kit's reading of the command (#961), asked once per command; with none, nothing it does or
// where it goes can be said. `unread` is a call whose act or repository cannot be read, saying
// which: refused like `refuse`, but only after the line itself is weighed (lineRefusal). `write` is
// the repository the call names itself, undefined for none; `what` names the write for a refusal,
// and `post` marks a comment or a new issue.
type GhWrite = { write: string | undefined; what: string; post?: true; admin?: ModKitGh; label?: ModKitGh }
type GhVerdict = { refuse: string } | { unread: string } | GhWrite | undefined
const SO_UNSAID = 'so what it does and where it goes cannot be said'
const ghVerdict = (a: ModKitGh | undefined): GhVerdict => {
  if (!a) return { unread: `run a gh command this reader was handed no reading of, ${SO_UNSAID}` }
  const { sub, act } = a
  // An unknown flag before the subcommand, or between it and its action: what the call does cannot
  // be read.
  if (a.unreadable) return { unread: `run a gh command with a flag its reader does not know before the subcommand or its action, ${SO_UNSAID}` }
  if (sub === 'api') return apiVerdict(a)
  // gh with no subcommand only prints its help or version.
  if (GH_READ_SUBS.has(sub) || GH_READ_ACTS.has(act) || !sub) return undefined
  // Changing or removing a comment is not posting one (decision 3 needs only that).
  if (act === 'comment' && hasFlag(a, '--delete-last', '--edit-last')) return { refuse: 'edit or delete a comment' }
  // The flags of a PR that set a label and nothing else on the label list (#3439), when it has any.
  let sets: readonly string[] = []
  if (sub === 'pr') {
    const labels = LABELS_ON_PR[act]
    if (labels && hasFlag(a, ...labels)) {
      // A milestone, or a label removed, beside it or alone: refused as every one was before #3439.
      sets = SETS_LABEL[act] ?? []
      if (hasFlag(a, ...labels.filter(f => !sets.includes(f)))) return { refuse: LABEL_REFUSAL }
    }
    // A merge deletes the branch it merged (Dan, 2026-11-09, #2580); closing a PR unmerged does not.
    if (act === 'close' && hasFlag(a, '-d', '--delete-branch')) return { refuse: 'delete a branch' }
  }
  const key = `${sub} ${act}`
  if (!Object.prototype.hasOwnProperty.call(GH_WRITES, key)) return { refuse: `run gh ${key}`.trim() }
  const allowed = GH_WRITES[key] as string[]
  // The repository it names itself is one gh reads as none: another host, or not an owner and a name.
  const named = (more: Pick<GhWrite, 'admin' | 'label'> = {}): GhVerdict =>
    a.named === null
      ? { unread: 'write to GitHub naming a repository gh does not read as owner/name on github.com' }
      : { write: a.named, what: `run gh ${key}`, ...(POSTS.has(key) ? { post: true as const } : {}), ...more }
  // An admin merge is a write to judge further: its shape and GitHub's answers are the judge's (#2125).
  if (key === 'pr merge' && hasFlag(a, '--admin')) return named({ admin: a })
  const other = a.flags.find(f => !allowed.includes(f.name) && !REPO_FLAGS.includes(f.name) && !sets.includes(f.name))
  if (other) return { refuse: `run gh ${key} with ${other.name}` }
  // A label set on a PR is a write to judge further too: which label, and on whose PR, are the judge's (#3439).
  return named(sets.length ? { label: a } : {})
}

const apiVerdict = (a: ModKitGh): GhVerdict => {
  // Another GitHub host is another place entirely, never this checkout's repository.
  const host = flagOf(a, '--hostname')
  if (host !== undefined && (typeof host !== 'string' || host.toLowerCase() !== 'github.com'))
    return { unread: typeof host === 'string' ? `call the GitHub API on another host (--hostname ${host})` : 'call the GitHub API with --hostname naming no host' }
  if (!a.api) return { unread: 'call the GitHub API in a command whose request could not be read' }
  const { method, endpoint, fields, query } = a.api
  const ep = (endpoint ?? '').replace(/^https:\/\/api\.github\.com\//, '').replace(/^\/+/, '').replace(/[?#].*$/, '')
  const graphql = graphqlCall(a.api)
  if (graphql) {
    const said = graphqlWords(graphql, endpoint)
    // A GraphQL document is always a POST: read it, and refuse one that cannot be read.
    if (query === null) return { refuse: said('call the GitHub API with a GraphQL document that could not be read') }
    for (const op of operations(query)) {
      if (op.kind !== 'mutation') continue
      if (op.spreads || !op.fields.length) return { refuse: said('call the GitHub API with a GraphQL document that could not be read') }
      if (op.fields.includes('deleteRef')) return { refuse: said('delete a branch') }
      return { refuse: said(`call the GitHub API to run ${op.fields.find(f => BANNED_MUTATIONS.has(f)) ?? op.fields[0]}`) }
    }
    if (graphql === 'sure') return undefined
  }
  if (method === 'GET') return undefined
  // The one API write overnight work needs: a comment on an issue or a PR of this repository, which
  // is the one its endpoint names as gh reaches it (mod-kit's reading: gh's placeholders for the
  // current repository name none, so the checkout decides; a spelling gh does not send to repos/,
  // or one placeholder beside a name, cannot be read).
  if (COMMENT_ENDPOINT.test(ep) && method === 'POST')
    return a.api.repo === null
      ? { unread: 'post a comment through the GitHub API at an endpoint whose repository gh would not reach as spelled' }
      : { write: a.api.repo, what: 'post a comment through the GitHub API', post: true }
  if (/(?:^|\/)(?:issues|labels|milestones)(?:\/|$)/.test(ep)) return { refuse: 'change issues, labels or milestones through the GitHub API' }
  if (/\/git\/refs\/heads\//.test(ep)) {
    if (method === 'DELETE') return { refuse: 'delete a branch' }
    if (fields.some(f => /^force=(?:true|1)$/i.test(f))) return { refuse: 'force push' }
  }
  return { refuse: `call the GitHub API to ${method} ${ep || 'an endpoint it does not name'}` }
}

// Whether a gh call in this command line reaches gh some way its words do not show. mod-kit's
// reader looks past the runners that change nothing about where gh goes (env, command, nohup,
// time, sudo, timeout, a shell's -c), so a gh they run is judged by its own words like any other.
// What it cannot show is refused: any GH_ variable or GitHub token set (it changes the repository,
// host, account or config gh uses), a gh that xargs feeds its operands to, and eval or source
// naming gh, which run text nobody reads. Read with mod-kit's reader only, never a quote reader of
// our own (tools/check-mod-shared-parts.sh); the variable check reads the line as written, so a
// quoted message that spells an assignment is refused too, which fails closed. `hidden` says which
// of them the line holds, for the refusal (#4382), or undefined for none.
const hidden = (call: OvernightCall): string | undefined => {
  // Anywhere in the line, quotes included, so `env -S 'GH_REPO=x gh ...'` is seen too. One written
  // NAME+=value reaches gh as well, the value added to what the name held.
  const set = /\b(GH_\w+|GITHUB_TOKEN|GITHUB_ENTERPRISE_TOKEN)\+?=/.exec(call.raw)
  if (set) return `${set[1]} is set in the line`
  if (call.commands.some(c => name(c.words[0]) === 'gh' && c.xargs)) return 'xargs feeds gh its words'
  // A file sourced in the same line can set any of those without the line showing it, and so can
  // a string env -S splits into a command.
  if (call.commands.some(c => ['source', '.'].includes(name(c.words[0])))) return 'the line sources a file'
  if (ENV_SPLIT.test(call.raw)) return 'env splits a string into a command'
  return call.commands.some(c => name(c.words[0]) === 'eval' && c.words.slice(1).some(w => /\bgh\b/.test(w))) ? 'eval runs text naming gh' : undefined
}
const wrapped = (call: OvernightCall): boolean => hidden(call) !== undefined
// env splitting a string into a command, read on the line as written, quotes included.
const ENV_SPLIT = /(?:^|[\s;&|(])env\s+(?:\S+\s+)*?(?:-S|--split-string)\b/

// Whether a command, as mod-kit's reader reads it, runs gh in command position: by its own name, or
// through a runner the reader reads past (env, sudo, timeout, a shell's -c).
const callsGh = (c: Cmd): boolean => name(c.words[0]) === 'gh' || c.gh !== undefined

// Where a gh the reader reads no command for could still run, in a line `wrapped` cannot vouch for
// (#1132): text eval or source runs, which is code, so gh anywhere in it; and a word handed to any
// other command that, read by mod-kit's reader as a command line of its own, runs gh, which a
// function a sourced file defines may do with it. A note, a message or JSON naming gh in prose
// ("then gh pr edit 702", "(gh run rerun 5)") runs nothing, as the same words do in a line that
// sources nothing; on 2026-10-12 and 13 the word anywhere in the line refused sleep_note calls.
// Each answers with where that gh would run, for the refusal (#4382), or undefined for nowhere.
const ghUnseen = async (c: Cmd, read: OvernightCall['read']): Promise<string | undefined> => {
  const args = c.words.slice(1)
  const cmd = name(c.words[0])
  if (['eval', 'source', '.'].includes(cmd)) return args.some(w => /\bgh\b/.test(w)) ? `text ${cmd === '.' ? 'source' : cmd} runs` : undefined
  for (const w of args) if (/\bgh\b/.test(w) && (await read(w)).some(callsGh)) return `a word handed to ${cmd || 'another command'}`
  return undefined
}
// The string env -S splits into a command is code too, read on the line as written.
const ghRunsUnread = async (call: OvernightCall): Promise<string | undefined> => {
  if (ENV_SPLIT.test(call.raw)) return /\bgh\b/.test(call.raw) ? 'the string env splits into a command' : undefined
  for (const c of call.commands) {
    const where = await ghUnseen(c, call.read)
    if (where) return where
  }
  return undefined
}

// GH_HOST in the session's own environment (#4382): gh sends every call that names no host of its
// own there, so `-R o/r` is o/r on that host and the repository rule below would weigh the wrong
// one. Any value but github.com refuses every write, a link to github.com included, which fails
// closed. A value that is not shaped like a host name is never printed back.
const otherHost = (call: OvernightCall): string | undefined => {
  if (!call.ghHost) return undefined
  const host = call.ghHost.trim().toLowerCase()
  if (host === 'github.com') return undefined
  return /^[a-z0-9.-]{1,253}(?::\d{1,5})?$/.test(host) ? host : 'something that is no host name'
}

// Why a GitHub write is refused whatever the call says: gh may go somewhere the line's words do not
// show. Weighed before an unread call's own reason, so those words win.
const lineRefusal = (call: OvernightCall): string | undefined => {
  // GH_REPO set inline in the command reaches gh past every word the reader gives.
  const hid = hidden(call)
  if (hid) return `write to GitHub in a line where gh may go somewhere its words do not show (${hid})`
  const host = otherHost(call)
  if (host) return `write to GitHub with GH_HOST set to ${host} in this session's environment, where gh sends every call that names no host of its own`
  return undefined
}

// A GitHub write goes only to the repository the checkout it runs in is. `v.write` is the one the
// call names (undefined: none, so gh takes GH_REPO, else the checkout's). The one exception is a
// post (a comment or a new issue) from a folder that is no checkout (#4382): it goes to the
// repository the command itself names, where the judge handed in finds the night holds that
// repository open for this session. A folder is no checkout only where the disk shows it is there
// and in none: one the line does not spell out, a path with no folder at it, one the disk cannot
// answer for, and a checkout whose remotes name no one repository each stay refused, in their own
// words.
// The repository the write reaches when the rule allows it, else why it is refused; every cause has
// its own words, and none says a repository the command named could not be resolved.
const writeTarget = async (v: GhWrite, dir: string | null, call: OvernightCall, look: Look): Promise<{ why: string } | { repo: string }> => {
  const target = v.write
  if (dir === null || dir === MARK || dir.startsWith(`${MARK}/`)) return { why: 'write to GitHub from a folder the command line does not spell out, so which checkout it runs in cannot be told' }
  const here = await look.repoOf(dir)
  if (here === null) {
    const at = await look.standing(dir)
    if (at === null) return { why: `write to GitHub from ${dir}, which could not be read as a checkout or as none` }
    if (at === 'missing') return { why: `write to GitHub from ${dir}, a folder that does not exist, so where gh runs cannot be told` }
    if (at === 'file') return { why: `write to GitHub from ${dir}, which is a file and no folder, so where gh runs cannot be told` }
    if (at === 'checkout') return { why: `write to GitHub from a checkout whose remotes could not be read as one GitHub repository (${dir})` }
    const from = `from a folder that is no checkout (${dir})`
    if (!v.post) return { why: `${v.what} ${from}, where only a comment or a new issue is posted` }
    // GH_REPO is the session's own setting, so it ties nothing to the night: the command names it.
    if (target === undefined) return { why: `write to GitHub ${from}, naming no repository in the command itself${call.ghRepo !== undefined ? ' (GH_REPO does not count there)' : ''}` }
    if (!call.nightPost) return { why: `write to ${target} ${from}, with no reading of the night's lists to judge it by` }
    const why = await call.nightPost(target)
    return why ? { why: `write to ${target} ${from}, which only a night worker does, and only to a repository open tonight: ${why}` } : { repo: target }
  }
  const to = target === undefined ? (call.ghRepo !== undefined ? call.ghRepo : here) : target
  if (!to) return { why: 'write to GitHub with GH_REPO set to what gh reads as no repository on github.com' }
  return to === here ? { repo: here } : { why: `write to ${to} from a checkout of ${here}` }
}

// ---- rtk proxy (#2937) ----

// rtk's proxy runs the words after its own options unfiltered. Until #2983 mod-kit's reader passed
// over rtk but not its proxy, so `rtk proxy gh issue view 5` reached this judge as a command named
// proxy (on the night of 13 to 14 November 2026 that refused a builder's reads of its own issue, and
// `rtk proxy git push --force` went ahead), and #2937 read the line again here to work round it.
// mod-kit now reads what the proxy runs as the command itself, for every mod, and marks it
// `proxied`; one it could not read (a single word the shell expands, which rtk splits into the
// command) carries `unread`, and is refused here whole.
const PROXY_UNREAD = 'run a command through rtk proxy that could not be read as written plainly'
// Where the files a line writes may be, when a gh in it runs through rtk proxy (Dan's standing rule
// for this repository, recorded on the PR for #2937's open question): the null device, the session
// notes folder and the scratchpad, never any other path. Taken from mod-kit's write reader, which
// does not say which command of the line writes a file, so it holds for every file the line writes.
// A file whose path the reader cannot give is judged by the folder it is in, where the reader names
// one: a pattern's (`folder`), or the folder a name holding an expansion is written in by its own
// text (`inFolder`, a loop's value in a log's name, #4044). The second is no promise: an expansion
// that holds a `..` lands the file elsewhere, unseen here. One with no folder (a variable for the
// whole word or its folder, a cd that cannot be followed) cannot be placed, and is refused.
const proxiedOutputRefusal = (writes: ModKitWrites, home: string): string | undefined => {
  const allowed = (p: string) => inScratch(p) || (!p.split('/').includes('..') && p.startsWith(`${home}/.claude/state/session-notes/`))
  for (const f of writes.files) {
    const p = f.path
    if (p !== undefined && (['/dev/null', '/dev/stdout', '/dev/stderr', '/dev/tty'].includes(p) || allowed(p))) continue
    // The folder with a slash after it, so the notes folder's own parent is never read as inside it.
    const folder = p === undefined ? (f.folder ?? f.inFolder) : undefined
    if (folder !== undefined && allowed(`${folder}/`)) continue
    return `write the output of gh run through rtk proxy to ${p ?? f.word}, outside the session notes folder and the scratchpad`
  }
  return undefined
}

// ---- MCP tools ----

// Chrome is judged by browser.ts before this list is read (#2064), so the list holds only the tools
// judged by their names.
const LISTED = ['mcp__claude_ai_', 'mcp__posthog__']
const READS = new Set(['get', 'list', 'search', 'read', 'fetch', 'find', 'lookup', 'query', 'view', 'describe'])
const WRITES = new Set(['create', 'update', 'delete', 'remove', 'send', 'post', 'add', 'set', 'edit', 'write', 'upload', 'apply', 'deploy', 'merge', 'reset', 'rebase', 'restore', 'pause', 'save', 'schedule', 'respond', 'complete', 'propose', 'start', 'execute', 'exec', 'run', 'insert', 'publish', 'batch', 'move', 'cancel', 'clear', 'submit', 'upsert', 'patch', 'put', 'invite', 'archive', 'enable', 'disable', 'authenticate', 'navigate', 'click', 'type', 'press', 'fill', 'select', 'drag', 'drop', 'close', 'install', 'register', 'assign', 'share', 'approve', 'reject'])
// A listed server's tool reads only when its own name says it reads and nothing in it says it writes.
const mcpWrites = (tool: string): boolean => {
  const own = tool.slice(tool.lastIndexOf('__') + 2)
  const words = own.replace(/([a-z])([A-Z])/g, '$1 $2').toLowerCase().split(/[^a-z0-9]+/).filter(Boolean)
  return !words.some(w => READS.has(w)) || words.some(w => WRITES.has(w))
}
// A tool that deletes, removes or pauses is refused on EVERY server, whichever family it is in
// (#3740). LISTED names two families, so such a tool on any other server (a plugin's own, one added
// by hand) was on no list: a worker's prompt for it was answered yes, and the call ran. That was
// read from this file and then reproduced in the tests on 2026-11-26, never seen on a real night.
// What is judged is the tool's own name, everything after the first `__` that follows the server,
// so each reading of a server whose name holds a double underscore is covered, and the whole name
// when no tool follows the server at all. The part of a word is matched, in any case, never the
// whole word: a name written with no separator (deletePage, bulkremovepages) and another form of
// the word (deletion, unpause) are refused too. The cost is a read whose name holds one of them (a
// list of deleted pages), refused where its name let it through before, which is the harmless side
// to be wrong on (L648). Every other tool on a server LISTED does not name still goes ahead: whether
// the list should refuse those too is Dan's to settle (#3740, its first open question).
const TAKES_AWAY = ['delet', 'remov', 'paus']
/**
 * The tools let past that rule by their whole names. None yet: naming one makes sleep mode approve
 * more, so each name here is Dan's decision, recorded with its date beside it (#3740).
 */
export const SAFE_BY_NAME: ReadonlySet<string> = new Set<string>()
const takesAway = (tool: string): boolean => {
  if (!tool.startsWith('mcp__') || SAFE_BY_NAME.has(tool)) return false
  const rest = tool.slice('mcp__'.length)
  const at = rest.indexOf('__')
  const own = (at < 0 ? rest : rest.slice(at + 2)).toLowerCase()
  return TAKES_AWAY.some(part => own.includes(part))
}

// The commands that name a program without running it: printing its name, or finding where it is.
const NAMES_ONLY: ReadonlySet<string> = new Set(['echo', 'printf', 'which', 'type', 'whereis', 'man', 'brew'])

// ---- claude-sync ----

/**
 * The claude-sync a command runs, by its own name or as a shell's script: the script as written
 * and its subcommand; undefined when it runs none. Shared with phase 7 (mergedeploy.ts), which
 * judges the pull as a deploy of the repository the clone it runs from is (#1106). A shell's own
 * options before its script (`bash -x`, `zsh -o pipefail`, `--`) are read past, an option known to
 * take a value with its value. A claude-sync the shell names anywhere else (after an option this
 * does not know, which may take a value, or a script of its own) is `unread`: where it runs, and
 * whether it runs at all, cannot be said, so phase 3 refuses it whatever its subcommand.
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
// Every claude-sync write but a pull: each changes the shared repository or this Mac's schedule.
const SYNC_REFUSED = (sub: string | undefined) => sub !== undefined && (sub === 'sync' || sub === 'send' || sub === 'apply-only' || sub.startsWith('install'))
// The environment a pull runs with, changed where the words do not show it: an assignment (the
// reader takes it off the words, and claude-sync reads SYNC_REPO and CLAUDE_HOME among others), env
// with a flag, sudo, or a file sourced in the line. Read on the line as written, quotes included,
// which fails closed.
const ENV_CHANGED = /(?:^|[\s;&|(`])(?:[A-Za-z_]\w*=|env\s+-|sudo\b)/
/**
 * Why a claude-sync pull is refused overnight, or undefined for the live sync clone's own, which is
 * the config repository's deploy step and left to phase 7 (#1106). Any other copy installs whatever
 * it holds (a development checkout's feature branch), and a bare name is whichever copy PATH finds.
 */
const pullRefusal = (script: string, dir: string | null, call: OvernightCall): string | undefined => {
  if (ENV_CHANGED.test(call.raw) || call.commands.some(c => ['source', '.'].includes(name(c.words[0]))))
    return 'run claude-sync pull with its environment changed, so what it installs cannot be told'
  const at = script.includes('/') ? resolveDir(script, dir, call.home) : null
  return at === `${call.home}/claude-config-sync/claude-sync` ? undefined : 'run claude-sync pull from a copy other than the live sync clone, ~/claude-config-sync'
}

// Code the reader cannot read (#834 review of 46f07ff) is refused for that alone: it may do anything
// on the list. Since #3287 the refusal says what was seen and how the same work is written so that
// it is read, because a builder refused a read only measurement on 2026-11-19 (inline python running
// part of a file through exec) was told only to look for no other way, and dropped the measurement.
// What it names: the language and the call the code reader saw (`inline python that uses exec`), or
// why a program's text could not be had (`a program fed by what curl pipes into it`).
const UNREAD_CODE = 'run code this reader cannot read'
const unreadCode = (c: Cmd): string | undefined => {
  if (c.program && 'unreadable' in c.program) return `${UNREAD_CODE}: a program ${c.program.unreadable}`
  if (c.verdict?.does === 'unreadable') return `${UNREAD_CODE}: inline ${c.language ?? 'code'} that uses ${c.verdict.seen}`
  return undefined
}
/**
 * For a refusal of code the reader could not read, how to write it so that it can be (#3287), said
 * in the refusal itself, since a refused call is otherwise done no other way. Undefined for every
 * other refusal: what Dan bans waits for the morning however it is written. It names one way only,
 * the code written out in the command, where the code reader reads it and the call is judged by
 * what it does. It never names a file run by name: no reader opens a script file, so sending
 * refused code there would turn "could not be read" into "ran unread".
 */
export const readableWay = (what: string): string | undefined =>
  what.startsWith(UNREAD_CODE)
    ? 'It was refused because it could not be read, not for what it does. Written so that it can be read, you may send it again, and it is then judged by what it does: put the code in the command itself, with nothing built or loaded as it runs (no exec, eval or compile, no module loaded by a name worked out as it runs). Do it no other way.'
    : what === MARK_UNNAMED
      ? 'It was refused because the files it changes could not be named, not for what it does. You may send it again written so that every file it changes is a plain path in the command itself (in code, written out where the file is opened; in the shell, no variable the command does not set, no output of another command, no pattern and no whole folder), or make the change with the Edit or Write tool; either is then judged by the file it changes. Do it no other way.'
      : undefined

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

type Landing = { word: string; path?: string; folder?: string; tree?: true; mayBeFolder?: true; sources?: string[] }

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
  if (call.tool !== 'Bash') return undefined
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

/**
 * What the call would have done, when it is on the overnight list ("run gh issue create", "force
 * push"), or undefined when it is not. A question only the disk can answer that comes back null
 * refuses the call.
 */
export const overnightRefusal = async (call: OvernightCall, look: Look): Promise<string | undefined> => {
  const { tool, input } = call
  if (EDITORS.has(tool)) return isLessons(String(input.file_path ?? input.notebook_path ?? '')) ? 'write to LESSONS.md' : awakeMarkRefusal(call)
  const db = dbToolRefusal(tool, input)
  if (db && db !== 'reads') return db.what
  if (db === 'reads') return undefined
  if (tool.startsWith('mcp__claude-in-chrome__')) return browserRefusal(tool, input, call.browser)
  if (takesAway(tool)) return `use ${tool}`
  if (LISTED.some(p => tool.startsWith(p))) return mcpWrites(tool) ? `use ${tool}` : undefined
  if (tool !== 'Bash') return undefined
  // A Bash call whose command cannot be read is refused, never approved as an empty one.
  if (!call.raw.trim()) return 'run a Bash call with no command'

  // LESSONS.md by what the call changes on the disk, as mod-kit's write reader finds it.
  const w = call.writes
  if (w.files.some(f => isLessons(f.path ?? f.word)) || w.changes.some(c => isLessons(c.path ?? c.word))) return 'write to LESSONS.md'
  if (w.unnamed.some(u => [...u.words, ...u.inputs, ...(u.targets ?? []), ...(u.into ? [u.into] : [])].some(isLessons))) return 'write to LESSONS.md'
  // A script file the command runs, handed LESSONS.md as its argument (mod-kit's `runs`, #1586): what
  // it does with the file cannot be read before it runs, so it is held as an Edit of it is (#1592).
  if ((w.runs ?? []).some(r => r.args.some(a => isLessons(a.path ?? a.word)))) return 'write to LESSONS.md'
  const mark = awakeMarkRefusal(call)
  if (mark) return mark

  // Each command in order, in the folder it runs in: a cd moves it, a subshell keeps its own.
  // gh run where this reader reads no gh command at all (eval, a string it cannot open): neither
  // the call nor where it goes can be read, so it is refused (#834 review).
  if (!call.commands.some(c => name(c.words[0]) === 'gh') && wrapped(call)) {
    const where = await ghRunsUnread(call)
    if (where) return `run gh from ${where}, which this reader does not read as a command, ${SO_UNSAID}`
  }
  let dir: string | null = call.cwd
  const stack: (string | null)[] = []
  const temp = tempWords(call.raw)
  const worktrees = call.commands.some(c => c.git?.sub === 'worktree')
  const envNamed = gitEnvNamed(call.raw, call.commands)
  // What rtk's proxy runs is read by mod-kit as that command, marked proxied (#2983). Every command
  // mod-kit marks unread is refused whole, with mod-kit's own reason (#3021): the word rtk's proxy
  // splits, and eval, a command a value names, an alias, ssh and a trap whose text the shell
  // expands, whose words are not what runs.
  const unread = call.commands.find(c => c.unread)?.unread
  if (unread) return unread.startsWith('split by rtk proxy') ? PROXY_UNREAD : `run a command ${unread}`
  for (const c of call.commands) {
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
    // Code whose effects the reader cannot see fails closed (#834 review of 46f07ff): a program it
    // cannot read at all, and one that runs a process naming gh, git, a database client or
    // claude-sync, which would reach what the list bans past every rule above.
    const unreadable = unreadCode(c)
    if (unreadable) return unreadable
    // Code whose every git call is a local read is judged by that reading and goes ahead (#2939).
    if (c.verdict?.does === 'run a process' && c.program && 'text' in c.program && (/\b(?:psql|mysql|mariadb|supabase|claude-sync)\b/.test(c.program.text) || (runsGit(c.program.text) && !(await gitReadsOnly(c.program.text, call.read))) || runsGh(c.program.text)))
      return 'run code that runs gh, git or a database client, which cannot be judged'
    // gh as a word of any other command, outside quotes: a wrapper the reader does not look past
    // (chronic, one nobody has written yet) runs it, so it is refused whatever the
    // wrapper is called (#834 review of 46f07ff). Only the commands that name a program without
    // running it are let through; a command missing from that list fails closed. The word is a gh
    // call only when gh could reach one of its subcommands from it (ghRunsFrom): a search term or a
    // path (`grep gh README.md`, `ls gh`, `grep -n -e gh -e x src`) runs nothing.
    if (cmd !== 'gh' && !NAMES_ONLY.has(cmd) && !(cmd === 'command' && /^-[vV]$/.test(words[1] ?? '')) && words.slice(1).some((w, i) => (w === 'gh' || w.endsWith('/bin/gh')) && ghRunsFrom(words.slice(i + 2))))
      return `run gh as a word of ${cmd || 'another command'}, a command this reader does not look past, so what gh does and where it goes cannot be said`
    if (c.git) {
      const why = await gitRefusal(c.git, dir, call.home, look, { temp, elsewhere: gitElsewhere(c.words, c.git, envNamed, call.raw), worktrees, envNamed })
      if (why) return why
      continue
    }
    if (cmd === 'gh') {
      const v = ghVerdict(c.gh)
      if (v && 'refuse' in v) return v.refuse
      const out = c.proxied && proxiedOutputRefusal(call.writes, call.home)
      if (out) return out
      if (v) {
        const early = lineRefusal(call)
        if (early) return early
        // A call that could not be read never passes the rule, so only a write is left below.
        if ('unread' in v) return v.unread
        const to = await writeTarget(v, dir, call, look)
        if ('why' in to) return to.why
        // An admin merge passes the same repository rule first, then goes to the judge handed in;
        // with none, it is refused as every other flag a merge may not carry (#2125).
        if (v.admin) {
          if (!call.adminMerge) return 'run gh pr merge with --admin'
          const why = await call.adminMerge(v.admin, to.repo)
          if (why) return why
        }
        // A label set on a PR passes the repository rule first too, then goes to its judge; with
        // none, it is refused as every label on a PR was (#3439).
        if (v.label) {
          if (!call.requiredLabel) return LABEL_REFUSAL
          const why = await call.requiredLabel(v.label, to.repo)
          if (why) return why
        }
      }
      continue
    }
    const sync = syncCall(words)
    if (sync?.unread) return 'run claude-sync through a shell whose options or script could not be read'
    if (sync?.sub === 'pull') {
      const why = pullRefusal(sync.script, dir, call)
      if (why) return why
    } else if (sync && SYNC_REFUSED(sync.sub)) return `run claude-sync ${sync.sub}`
    if (cmd === 'supabase' && DEPLOYERS.supabase?.(words.slice(1))) return 'change a database with supabase'
    // The one list of database clients no build reads too (L370), sqlite3 included.
    const sql = databaseRefusal({ ...c, words })
    if (sql) return sql.what
  }
  return undefined
}
