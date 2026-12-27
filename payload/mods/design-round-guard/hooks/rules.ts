// Design round guard (claude-config#978): which files change how a screen looks, what an issue or
// branch is keyed by, and every sentence Claude and Dan read. Pure, so each rule is tested on its own.
import type { DesignRoundSubject } from '../types/index.d.ts'
import { quotedEnd } from './mod-kit/quoted.ts'
import { isTestPath } from './mod-kit/testfile.ts'
import { leadingVariable, madeTemp, ownFolderPath, tempWord, withoutOwnFolder } from './mod-kit/scriptvars.ts'

export const GUARD = 'Design round guard'
/** The dialog's header chip; Claude Code takes at most 12 characters. */
export const HEADER = 'Design round'
/** `metadata.source` of the skip question, followed by `:<the refused call's id>`. */
export const SKIP_SOURCE = 'design-round-guard'
/** `metadata.source` of the design rounds skill's closing question (payload/skills/design-rounds/SKILL.md). */
export const SETTLED_SOURCE = 'design-settled'
// The two questions in the plan Dan approved on the issue, and the answers the guard sets on them.
export const SKIP_QUESTION = 'Skip design rounds for this issue?'
export const SETTLED_QUESTION = 'Is this design settled?'
export const SKIP_YES = 'Skip them'
export const SKIP_NO = 'Run /design-rounds'
export const SETTLED_YES = 'Settled'
export const SETTLED_NO = 'Not yet'
/**
 * The skip question's third answer (#1010): this one refused edit does not change the look. #1911
 * named wording too while a hold could be for a message's words alone; since #2845 none is, so the
 * answers name only the look again. Only the guard words them, so no question's metadata changes and
 * the contract stays as it is.
 */
export const NOT_LOOK = 'Not a look change'

/**
 * The version of what this guard and the design rounds skill agree a question carries (#1057): its
 * metadata and what each key means. The skill is read fresh at every use and the guard only when a
 * session starts or the mod reloads, so the two can differ in a running session. The skill states
 * its version in `<!-- design-round-guard contract: N -->` and asks every question to carry it as
 * metadata `contract`; a guard meeting a newer one says it is older than the steps Claude read. Raise
 * both together whenever a question's metadata changes meaning (tests/test-mod-skill-contracts.sh
 * fails while they differ).
 * 1: #1046, Settled answering for what the refused call it names (`call`) waits on.
 * 2: #1138, the skip question carrying `onScreen`, the plain sentence Dan reads first.
 * 3: #1904, the skip question carrying `issue`, the issue a builder on its worktree-agent branch
 *    works on, which Dan reads in place of that branch; where his answer is kept is unchanged.
 */
export const CONTRACT = 3
/** The skill this guard enforces, as installed under ~/.claude/skills. */
export const SKILL = 'design-rounds'

/** The contract a skill's text states (`<!-- design-round-guard contract: N -->`), or undefined for one stating none. */
export const contractOf = (text: string): number | undefined => {
  const m = /<!--\s*design-round-guard contract:\s*(\d+)\s*-->/.exec(text)
  return m ? Number(m[1]) : undefined
}

/** What Claude reads when the steps it followed are newer than the guard this session loaded (#1057). */
export const predates = (theirs: number): string =>
  `Blocked: this session's design round guard predates the design rounds steps you read (they follow version ${theirs} of its questions, it knows version ${CONTRACT}), so it would misread this answer and nothing was asked or recorded. ` +
  `Tell Dan, and start a new session, which loads the current guard; asking again here gets the same answer.`

// The plan's list (Dan, 2026-10-08): style files (CSS and its preprocessors, the Tailwind config,
// design tokens), screen and component files (.tsx, .jsx, .vue, .svelte, .html), and SwiftUI views.
// A logic only file in one of these shapes sometimes counts, which the plan accepts: Dan says skip.
const STYLE = new Set(['css', 'scss', 'sass', 'less', 'styl', 'pcss'])
const SCREEN = new Set(['tsx', 'jsx', 'vue', 'svelte', 'html', 'htm'])
const TAILWIND = /^tailwind\.config\.(js|cjs|mjs|ts|cts|mts)$/
const TOKENS = /^(design[-_.]?)?tokens(\.[\w-]+)*\.(json|jsonc|js|cjs|mjs|ts|css|scss)$|\.tokens\.json$/

export type LookKind = 'style' | 'screen' | 'tailwind' | 'tokens' | 'swift'

// Whether a path is a test file (Dan, 2026-10-08, on seeing the guard: "On, but let tests through"):
// mod-kit's one rule since #1508, which the area check asks too, kept here as a byte for byte copy.
export { isTestPath }

// The session's scratchpad (#1191), as Claude Code hands every session one:
// <temp>/claude-<uid>/<project>/<session id>/scratchpad, where <temp> is CLAUDE_CODE_TMPDIR when it is
// set and /tmp otherwise (Claude Code's own default), each also in the /private spelling macOS gives
// /tmp and /var. Known by the session's own id, as `$.session.id()` gives it, and only under that
// temp folder: a folder shaped like it anywhere else, a checkout included, is any folder, since the
// session's id is no secret from Claude (lessons review of #1191). Another session's scratchpad, and
// a project folder merely called scratchpad, are not this one.
const esc = (s: string) => s.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')
/** The temp folders the session's scratchpad may be under, from Claude Code's CLAUDE_CODE_TMPDIR (#1191). */
export const tempRoots = (tmpdir: string | undefined): string[] => {
  const t = tmpdir?.trim().replace(/\/+$/, '')
  const root = t && t.startsWith('/') && !/(^|\/)\.\.?(\/|$)/.test(t) ? t : '/tmp'
  return /^\/(tmp|var)(\/|$)/.test(root) ? [root, `/private${root}`] : [root]
}
const scratchpadAt = (session: string, roots: readonly string[]): string =>
  `(?:${roots.map(esc).join('|')})/claude-\\d+/[^/\\n]+/${esc(session)}/scratchpad`

/**
 * Whether an absolute path is in the session's scratchpad, where a design round's working files go
 * (#1191): a file for choosing a design with, never a screen of the product.
 */
export const inScratchpad = (path: string, session: string, roots: readonly string[]): boolean =>
  session !== '' && roots.length > 0 && !/(^|\/)\.\.(\/|$)/.test(path) && new RegExp(`^${scratchpadAt(session, roots)}(?:/|$)`).test(path)

/** Whether a command's text names the session's scratchpad anywhere, quoted or not (#1191). */
export const namesScratchpad = (text: string, session: string, roots: readonly string[]): boolean =>
  session !== '' && roots.length > 0 && new RegExp(`(?<![^\\s'"=(:])${scratchpadAt(session, roots)}(?![\\w.-])`).test(text)

/**
 * Whether an absolute path is inside the session notes folder (#2792), where every session and its
 * agents keep their working files (`<home>/.claude/state/session-notes/<project>/<session>/...`): on
 * this Mac only, never synced, and no project's own checkout. Known by the home folder, so a folder
 * shaped like it anywhere else, a checkout included, is any folder; the notes folder itself, a climb
 * out of it and a path under no home folder are not in it. Any session's notes count, since a copy an
 * earlier session left behind is as much a throwaway as this session's.
 */
export const inSessionNotes = (path: string, home: string): boolean => {
  const root = `${home.replace(/\/+$/, '')}/.claude/state/session-notes`
  return home.startsWith('/') && !/(^|\/)\.\.(\/|$)/.test(path) && path.startsWith(`${root}/`) && /^\/+[^/]/.test(path.slice(root.length))
}

// Whether the text just before a name's `/` adds the name onto a folder held in a variable (#1194):
// an f-string's or a template's brace (`f"{root}/app/page.tsx"`) or a string added onto one
// (`root + "/app/page.tsx"`). The shell's `${R}/screen.css` is not: its folder is R's value, read by
// shellBraces (lessons review).
const addedOnto = (head: string): boolean => (/\}$/.test(head) && !SHELL_BRACE.test(head)) || /\+\s*[rRbBuUfF]{0,2}['"]$/.test(head)
const SHELL_BRACE = /\$\{([A-Za-z_]\w*)\}$/

/**
 * Whether every place a text spells a name that looks absolute (`/app/page.tsx`, as mentionedLookFiles
 * reads `f"{root}/app/page.tsx"` and `root + "/app/page.tsx"`) adds it onto a folder held in a
 * variable (#1194), so it is a name in that folder, never one at the disk's root, which is in no
 * checkout and was never held. A name spelled anywhere as it is, from the root, is not.
 */
export const addedOntoFolder = (text: string, name: string): boolean => {
  if (!name.startsWith('/')) return false
  let seen = false
  for (let i = text.indexOf(name); i >= 0; i = text.indexOf(name, i + 1)) {
    if (/[\w./~@+*[\]()-]/.test(text[i - 1] ?? '') || /[\w.-]/.test(text[i + name.length] ?? '')) continue
    seen = true
    if (!addedOnto(text.slice(Math.max(0, i - 64), i))) return false
  }
  return seen
}

/**
 * The shell variables a name that looks absolute follows in braces (`${APP}/booker.css`, which
 * mentionedLookFiles reads as `/booker.css`), where every place the text spells the name follows one
 * (lessons review of #1194): each is the shell's `$APP/booker.css`, which lands where the command
 * sets the variable (shellVarPath), never a joined name. Undefined where any place does not.
 */
export const shellBraces = (text: string, name: string): string[] | undefined => {
  if (!name.startsWith('/')) return undefined
  const vars: string[] = []
  for (let i = text.indexOf(name); i >= 0; i = text.indexOf(name, i + 1)) {
    if (/[\w./~@+*[\]()-]/.test(text[i - 1] ?? '') || /[\w.-]/.test(text[i + name.length] ?? '')) continue
    const v = SHELL_BRACE.exec(text.slice(Math.max(0, i - 64), i))?.[1]
    if (v === undefined) return undefined
    if (!vars.includes(v)) vars.push(v)
  }
  return vars.length ? vars : undefined
}

/**
 * Whether every place a text spells a name that looks absolute follows a variable of any kind, the
 * shell's braces, an f-string's or a `+ "` (lessons review of #1194). Such a name is in a folder the
 * guard cannot read, never at the disk's root, so where neither shellBraces nor addedOntoFolder takes
 * it whole it is read in the program's folder, and not as a joined name.
 */
export const afterVariable = (text: string, name: string): boolean => {
  if (!name.startsWith('/')) return false
  let seen = false
  for (let i = text.indexOf(name); i >= 0; i = text.indexOf(name, i + 1)) {
    if (/[\w./~@+*[\]()-]/.test(text[i - 1] ?? '') || /[\w.-]/.test(text[i + name.length] ?? '')) continue
    seen = true
    const head = text.slice(Math.max(0, i - 64), i)
    if (!SHELL_BRACE.test(head) && !addedOnto(head)) return false
  }
  return seen
}

/**
 * Whether every place a text spells a relative name joins it onto a folder held elsewhere, never
 * opening it as written (#1191, lessons review): `os.path.join(d, 'screen.css')` or `path.join(d,
 * 'screen.css')` (no call inside the join before it), pathlib's `d / 'screen.css'`, or (#1194) a
 * string or an f-string adding it onto a folder in a variable (`d + "/screen.css"`,
 * `f"{d}/screen.css"`). A name opened
 * as it is (`open('index.html')`), in a list, or anywhere else is not, and nor is a name the text
 * never spells. Nor is the shell's `$R/screen.css` (mentionedLookFiles reads it as `R/screen.css`),
 * whose folder is the variable's value, read by shellVarPath instead (lessons review of #1191: read
 * as joined, its disk check looked for a project folder named after the variable).
 */
export const joinedOnly = (text: string, name: string): boolean => {
  if (!name) return false
  let seen = false
  for (let i = text.indexOf(name); i >= 0; i = text.indexOf(name, i + 1)) {
    const before = text[i - 1] ?? ''
    const after = text[i + name.length] ?? ''
    if (before === '/' && !/[\w.-]/.test(after)) {
      const head = text.slice(Math.max(0, i - 65), i - 1)
      // After the shell's braces the folder is the variable's value, never a join (lessons review).
      if (SHELL_BRACE.test(head)) return false
      if (addedOnto(head)) {
        seen = true
        continue
      }
    }
    // Only the name as a whole word: not a longer name holding it (`app/screen.css`, `screen.css.map`).
    if (/[\w./~@+*[\]()-]/.test(before) || /[\w.-]/.test(after)) continue
    seen = true
    const line = text.slice(text.lastIndexOf('\n', i - 1) + 1, i)
    if (!/['"]$/.test(line)) return false
    const head = line.slice(0, -1)
    if (/\/\s*$/.test(head) && !/\/\/\s*$/.test(head)) continue
    if (/\b(?:join|joinpath|resolve)\([^()]*,\s*$/.test(head)) continue
    return false
  }
  return seen
}

/**
 * Where a name the shell spells through a variable (`$R/screen.css`, which mentionedLookFiles reads
 * as `R/screen.css`) lands, from `command`'s own assignment of that variable (#1191, lessons review):
 * its value joined with the rest of the name, when every place `text` spells the name follows a `$`
 * and the command sets the variable once, or always to the same value, to a literal (bare, or in
 * quotes with no `$` or backtick in it). Undefined otherwise, as for a variable set nowhere in the
 * command, which the caller reads as it reads any name. The value may be relative, for the caller to
 * place.
 */
export const shellVarPath = (command: string, text: string, name: string): string | undefined => {
  const slash = name.indexOf('/')
  const v = name.slice(0, slash)
  if (slash <= 0 || !/^[A-Za-z_]\w*$/.test(v)) return undefined
  let seen = false
  for (let i = text.indexOf(name); i >= 0; i = text.indexOf(name, i + 1)) {
    if (/[\w./~@+*[\]()-]/.test(text[i - 1] ?? '') || /[\w.-]/.test(text[i + name.length] ?? '')) continue
    if (text[i - 1] !== '$') return undefined
    seen = true
  }
  if (!seen) return undefined
  const value = literalValue(command, v)
  return value === undefined ? undefined : `${value.replace(/\/+$/, '')}/${name.slice(slash + 1)}`
}

/**
 * The one value `command` gives the shell variable `v` (#1191, #3144): every assignment of it a
 * literal (bare, or in quotes with no `$` or backtick in it), each the same and not empty. Undefined
 * for a variable set nowhere, set to different values, or built another way (`R="$X/y"`, `R=$(pwd)`).
 *
 * `handed` asks for the value the shell is sure to hand on (lessons reviews of #3144). Undefined
 * then, too, for an assignment the literal only begins (`R=/a$X`, `R=/a"b"`); for a variable the
 * command changes any other way: its name anywhere but in a use (`$R`, `${R}`) or an assignment
 * (`R+=x`, `for R in`, `read R`, `mapfile R`, `printf -v R`, `getopts ab R`, `unset R`, `declare R`,
 * `export -n R`, even `export R`, or the name in other text, `-q "select R"`), or an assignment let,
 * `((`, declare, local, typeset or readonly makes; and unless every assignment is a whole command of
 * its own (`R=x`, `export R=x`) among plainTop's, before the first use of the variable, after only
 * the start, a `;` or a new line, and followed by only one of those or `&&`. So not one after the
 * use, in front of another command (`R=x cmd`), in a subshell, group, if, loop, case or function, or
 * across a pipe, `&`, `||` or `&&` from what comes before. spelledThrough asks so, since a word with
 * no value is held. shellVarPath does not: a script it cannot place is not read at all, so a
 * stricter reading there lets a script that writes a screen file run unasked.
 */
export const literalValue = (command: string, v: string, handed = false): string | undefined => {
  const assignment = new RegExp(`(^|[\\s;&|(])${v}=(?:'([^']*)'|"([^"$\`\\\\]*)"|([^\\s;&|()'"$\`\\\\]*))`, 'g')
  let found = [...command.matchAll(assignment)].map(m => m[2] ?? m[3] ?? m[4] ?? '')
  // A value built another way (`R="$X/y"`, `R=$(pwd)`) is set too, and cannot be read.
  if (new RegExp(`(?:^|[\\s;&|(])${v}=["]?[$\`]`).test(command)) return undefined
  if (handed) {
    const starts = [...command.matchAll(new RegExp(`(?:^|[\\s;&|(])${v}=`, 'g'))].length
    const whole = new RegExp(`${assignment.source}(?=$|[\\s;&|)])`, 'g')
    const rest = command.replace(whole, '$1').replace(new RegExp(`\\$\\{${v}\\}|\\$${v}(?!\\w)`, 'g'), '')
    if (new RegExp(`(?<![\\w$])${v}(?!\\w)`).test(rest)) return undefined
    if (new RegExp(`(?:\\b(?:let|declare|local|typeset|readonly)\\b|\\(\\()[^;&|\\n]*(?<![\\w$])${v}(?!\\w)`).test(command)) return undefined
    const use = command.search(new RegExp(`\\$\\{${v}(?!\\w)|\\$${v}(?!\\w)`))
    const alone = new RegExp(`^(?:export\\s+)?${v}=(?:'([^']*)'|"([^"$\`\\\\]*)"|([^\\s;&|()'"$\`\\\\]*))$`)
    found = plainTop(use < 0 ? command : command.slice(0, use)).flatMap(c => {
      const m = alone.exec(c.text.trim())
      return m && /^(?:|;|\n)$/.test(c.before) && /^(?:|;|\n|&&)$/.test(c.after) ? [m[1] ?? m[2] ?? m[3] ?? ''] : []
    })
    if (found.length !== starts) return undefined
  }
  const values = new Set(found)
  const [value] = [...values]
  return values.size === 1 && value ? value : undefined
}

// The words that open or continue a compound command, after which a `;` is no longer the top's.
const COMPOUND_WORD = /^(?:if|then|else|elif|fi|while|until|for|select|do|done|case|esac|function|coproc|time|!)$/

/**
 * The simple commands at the very top of a shell text, each with the separator before and after it
 * (`;`, a new line, `&&`, `||`, `|`, `&`, or nothing at either end), up to the first that is not a
 * plain list of words: one opening a compound command, or holding, outside quotes, a parenthesis, a
 * brace, a backtick, a `$(` or a heredoc. Past that the top cannot be told from what is nested, so
 * nothing further is given (lessons review of #3144 at d77d5c0).
 */
export const plainTop = (text: string): { text: string; before: string; after: string }[] => {
  const out: { text: string; before: string; after: string }[] = []
  let cur = ''
  let bare = ''
  let before = ''
  let quote = ''
  const plain = () => !/[(){}`]|<<|\$\(/.test(bare) && !COMPOUND_WORD.test(bare.trim().split(/\s+/)[0] ?? '')
  for (let i = 0; i < text.length; i++) {
    const c = text[i] as string
    if (quote) {
      cur += c
      if (c === quote) quote = ''
      else if (c === '\\' && quote === '"' && i + 1 < text.length) cur += text[++i]
      continue
    }
    if (c === "'" || c === '"') {
      quote = c
      cur += c
      bare += ' '
      continue
    }
    if (c === '\\') {
      cur += c + (text[i + 1] ?? '')
      bare += ' '
      i++
      continue
    }
    if (/[;&|\n]/.test(c)) {
      const sep = (c === '&' || c === '|') && text[i + 1] === c ? c + c : c
      if (!plain()) return out
      out.push({ text: cur, before, after: sep })
      before = sep
      cur = ''
      bare = ''
      i += sep.length - 1
      continue
    }
    cur += c
    bare += c
  }
  if (plain()) out.push({ text: cur, before, after: '' })
  return out
}

/**
 * A word a command hands on, spelled as the shell spells it from the values the command itself
 * gives its variables (#3144): each `$T` or `${T}` in it replaced by literalValue's one value, which
 * holds no space, so no shell splits it. Undefined where the word holds no variable, or one the
 * command gives no such value, or any other expansion (`${T:-x}`, `$1`, `$(...)`, a backtick, `\$`).
 * mod-kit follows the same assignments to place the word; this gives the guard the name it placed.
 */
export const spelledThrough = (command: string, word: string): string | undefined => {
  if (/\\\$|`/.test(word)) return undefined
  let replaced = 0
  let unread = false
  const out = word.replace(/\$\{([A-Za-z_]\w*)\}|\$([A-Za-z_]\w*)/g, (_, braced: string | undefined, bare: string | undefined) => {
    const value = literalValue(command, (braced ?? bare) as string, true)
    if (value === undefined || /[\s$`]/.test(value)) {
      unread = true
      return ''
    }
    replaced++
    return value
  })
  return unread || !replaced || /[$`]/.test(out) ? undefined : out
}

/** A path as it stands inside the checkout at `root`; the path itself when it is not under it. */
export const relTo = (path: string, root: string): string => (path.startsWith(root + '/') ? path.slice(root.length + 1) : path)

/**
 * What kind of look changing file a path in the checkout at `root` is, or null for one that is not,
 * a test file included, its test markers read inside the checkout only (lessons review of #991). The
 * guard's own decision; a Swift file still needs its text read (isSwiftUI).
 */
export const lookKindIn = (path: string, root: string): LookKind | null => (isTestPath(relTo(path, root)) ? null : shapeKind(path))

/**
 * The kind of look changing file a path's shape is, before asking whether it is a test: the guard
 * asks that of the path inside its project (`isTestPath` on the part below the checkout), so a
 * project checked out under a folder named tests is not let through whole (lessons review of #991).
 */
export const shapeKind = (path: string): LookKind | null => {
  const base = (path.split('/').pop() ?? '').toLowerCase()
  if (TAILWIND.test(base)) return 'tailwind'
  if (TOKENS.test(base)) return 'tokens'
  const dot = base.lastIndexOf('.')
  if (dot <= 0) return null
  const ext = base.slice(dot + 1)
  if (STYLE.has(ext)) return 'style'
  if (SCREEN.has(ext)) return 'screen'
  if (ext === 'swift') return 'swift'
  return null
}

/**
 * The built in tools that take a file path only to read it, each never writing there: Read, Grep,
 * Glob and LS read; NotebookRead reads a notebook; LSP asks about code; Artifact publishes a local
 * page (its read action saves into its own scratch folder, named by out_dir, not a path); ArtifactData
 * reads a local JSON file. Every other tool carrying a file path is judged as writing it (lessons
 * review of #991), so a writing tool added later, MultiEdit and NotebookEdit among those today, is
 * held by default rather than missed.
 */
export const READS_ONLY: ReadonlySet<string> = new Set(['Read', 'Grep', 'Glob', 'LS', 'NotebookRead', 'LSP', 'Artifact', 'ArtifactData'])

/** The file paths a tool's input carries: every top level string, or list of strings, under a key ending path or paths (file_path, notebook_path, path, file_paths). */
export const pathsOf = (input: Record<string, unknown>): string[] => {
  const out: string[] = []
  for (const [k, v] of Object.entries(input)) {
    if (!/paths?$/i.test(k)) continue
    for (const x of Array.isArray(v) ? v : [v]) if (typeof x === 'string' && x.trim() && !out.includes(x)) out.push(x)
  }
  return out
}

/** The text a call says it puts in a file, where its input carries any: content, new_string, each edit's new_string, a notebook cell's new_source. */
export const textsOf = (input: Record<string, unknown>): string[] => {
  const out: string[] = []
  for (const k of ['content', 'new_string', 'new_source']) if (typeof input[k] === 'string') out.push(input[k] as string)
  if (Array.isArray(input.edits)) for (const e of input.edits) if (e && typeof (e as { new_string?: unknown }).new_string === 'string') out.push((e as { new_string: string }).new_string)
  return out
}

/** Whether Swift source is a SwiftUI view: it imports SwiftUI, or declares a view or its body. */
export const isSwiftUI = (text: string): boolean => /\bimport\s+SwiftUI\b/.test(text) || /\bsome\s+View\b/.test(text) || /:\s*View\s*\{/.test(text)

/**
 * Each name in a text that ends in a dot and letters, as the one pattern
 * `/[\w./~@+*[\]()-]+\.[A-Za-z]+\b/g` matched them, in linear time (#2948). That pattern, tried from
 * every place in a long run of name characters holding no dot and letters, read to the run's end and
 * back each time: about 1.2 s for 40,000 such characters, inside the hooks worker's heartbeat. Its
 * match in a run always started where the run does and ended after the run's last dot and letters
 * that no word character follows, and nothing after that matched; so each run is found once, and that
 * end is looked for once, from its own end.
 */
const NAME_RUN = /[\w./~@+*[\]()-]+/g
const dottedNames = function* (text: string): Generator<string> {
  for (const m of text.matchAll(NAME_RUN)) {
    const run = m[0]
    // From the end: the last place a maximal run of letters ends, a dot before it, no word character after.
    let i = run.length
    while (i > 0) {
      let j = i
      while (j > 0 && /[A-Za-z]/.test(run[j - 1] as string)) j--
      if (j < i && j > 0 && run[j - 1] === '.' && (i === run.length || !/\w/.test(run[i] as string))) {
        if (j - 1 > 0) yield run.slice(0, i)
        break
      }
      i = j < i ? j : i - 1
    }
  }
}

/**
 * The look changing files a command's text names, for a write its words do not name (an inline
 * script, a patch). A Next.js dynamic segment or route group (`[SO_ID]`, `(shop)`) is part of the
 * name (#1010): read as where the name starts, `src/app/booking/[SO_ID]/page.tsx` was `/page.tsx`, a
 * file at the top of the disk in no project, and passed. A call's own name and parenthesis before a
 * name (`open(app/page.tsx`) may not be part of it, and a folder holding one (`x(1)`) is, so both
 * readings are given.
 */
export const mentionedLookFiles = (text: string): string[] => {
  // A set, first place first: a list searched once for each name took 2.9 s for 40,000 names (#2948).
  const out = new Set<string>()
  for (const raw of dottedNames(text)) {
    // `open(app/page.tsx` is a call around a name and `x(1)/page.tsx` a folder holding parentheses,
    // and the spelling cannot tell them apart, so both readings are kept and either holds. Only an
    // absolute name after a call's parenthesis is that name alone (lessons review of #1010).
    const call = raw.replace(/^(?:[\w$.]+\()+/, '')
    for (let word of call === raw || /^[/~$]/.test(call) ? [call] : [call, raw]) {
      word = word.replace(/^[.]+(?=[^./])/, '')
      // A ) closing nothing in the name closes the call around it (`open(app/page.tsx).read`).
      let depth = 0
      for (let i = 0; i < word.length; i++) {
        if (word[i] === '(') depth++
        else if (word[i] === ')' && --depth < 0) {
          word = word.slice(0, i)
          break
        }
      }
      if (shapeKind(word) !== null) out.add(word)
    }
  }
  return [...out]
}

/**
 * How much of a text one reading takes before it pauses (#2948): 256 KB, about 5 ms of either name
 * reader. A hook reading past the heartbeat window (5 s on Claude Code 2.1.337, 20 s on 2.1.339) in
 * stretches of 50 ms with a `$.clock.now()` between them kept the hooks worker answering its
 * heartbeat, where one stretch past the window lost the worker (tests/test-large-git-apply-engine.sh
 * holds both).
 */
export const PIECE_CHARS = 256 * 1024

/**
 * The names `read` finds in `text`, read a piece at a time with `pause` awaited between pieces
 * (#2948), so a patch or a program of any size never holds the hooks worker past its heartbeat. A
 * piece is cut only at whitespace, where no name runs on, so each name is found exactly as one
 * reading finds it, first place first; a run with no whitespace longer than a piece (a font inlined as
 * base64) stays whole in its piece. A pause that fails fails the reading. The hooks pass a call to
 * the engine's clock (register.ts pauseTurn), which the worker answers its heartbeat during.
 */
export const namesInPieces = async (text: string, read: (piece: string) => string[], pause: () => Promise<void>, size: number = PIECE_CHARS): Promise<string[]> => {
  const found = new Set<string>()
  for (let at = 0; at < text.length; ) {
    let end = Math.min(text.length, at + size)
    while (end < text.length && !/\s/.test(text[end] as string)) end++
    for (const name of read(text.slice(at, end))) found.add(name)
    at = end
    if (at < text.length) await pause()
  }
  return [...found]
}

/** How long a hook reads before it pauses, where its work comes in steps of unknown cost (#2948). */
export const PACE_MS = 50

/**
 * A step to await after each piece of work in a loop (#2948): it pauses once `stretchMs` have passed
 * by `now` since the last pause, and otherwise returns at once, so a loop of many cheap steps pays
 * for few pauses and one of costly steps never holds the hooks worker past its heartbeat.
 */
export const pacer = (now: () => number, pause: () => Promise<void>, stretchMs: number = PACE_MS): (() => Promise<void>) => {
  let since = now()
  return async () => {
    if (now() - since < stretchMs) return
    await pause()
    since = now()
  }
}

/**
 * Whether a script run is the issue spool helper's note (#1747): `~/.claude/hooks/lib/issue-spool.sh
 * note <dir> <text> [who]` appends one record to the spool under ~/.claude-issue-spool, outside every
 * project, and writes none of the words it is handed, so a file its text names is no write target.
 * On 2026-10-25 a finding naming payload/hooks/lib/__pycache__/*.pyc was refused as a look change.
 * Only that helper at its installed path, and only its note: its other commands, a script of the same
 * name anywhere else, and anything else in the command are judged as any script run is (#1586).
 */
export const spoolNote = (run: { path?: string; args: readonly { word: string }[] }, home: string): boolean =>
  home !== '' && run.path === `${home}/.claude/hooks/lib/issue-spool.sh` && run.args[0]?.word === 'note'

/**
 * Whether a word's file name (its last part) is one the shell would expand as a pattern, as against
 * one built from a variable or a command's output: a `*`, `?`, bracket or brace, or a group, zsh's
 * `(a|b)` or bash's extglob `@(a|b)`. A name in brackets alone (`(shop)`, `x(1)`) is a name. Its
 * folder may be anything, a variable included (`$D/[t]okens.json`): that only leaves the folder
 * unknown (lessons review of #1015).
 */
export const isPattern = (word: string): boolean => {
  const base = word.split('/').pop() ?? ''
  return (/[*?[\]{}]/.test(base) || isGroupPattern(base)) && !/[$`]/.test(base)
}

/**
 * Whether a word holds a pattern group, zsh's `(a|b)` or bash's extglob `@(a|b)`, which mod-kit's
 * write reader takes for a name and gives a path: the shell may expand it all the same (#1015).
 */
export const isGroupPattern = (word: string): boolean => /\([^()]*\|[^()]*\)|[@!+*?]\(/.test(word)

// Every look changing name (shapeKind) as a pattern, in lower case, the case shapeKind reads a name
// in: each listed extension, each Tailwind config, and the design tokens names. TOKENS' run of
// `.part`s is written as `*`, a little wider than the rule, so a pattern is never let through that
// the rule would hold.
const LOOK_NAMES: readonly string[] = [
  ...[...STYLE, ...SCREEN, 'swift'].map(x => `*.${x}`),
  ...['js', 'cjs', 'mjs', 'ts', 'cts', 'mts'].map(x => `tailwind.config.${x}`),
  ...['', 'design', 'design-', 'design_', 'design.'].flatMap(p =>
    ['json', 'jsonc', 'js', 'cjs', 'mjs', 'ts', 'css', 'scss'].flatMap(x => [`${p}tokens.${x}`, `${p}tokens.*.${x}`]),
  ),
  '*.tokens.json',
]

// One place in a pattern: a character, `?` (any one), `*` (any run, the empty one included) or a
// bracket expression (one of a set, or of none of it when negated).
type Atom = { star: true } | { one: (c: string) => boolean }
// Brace expansion multiplies a name; past this many spellings it is not worth reading, and is held.
const MAX_SPELLINGS = 256

// A name's brace expansions, as bash makes them: the first `{a,b}` holding a comma at its own depth
// becomes each of its parts, then the rest in turn; a brace holding no comma is literal. A sequence
// (`{a..z}`, `{1..9}`) is read as `*`, which matches everything it could spell. Null past
// MAX_SPELLINGS.
const spellings = (name: string): string[] | null => {
  let depth = 0
  let open = -1
  const commas: number[] = []
  for (let i = 0; i < name.length; i++) {
    const c = name[i]
    if (c === '\\') i++
    else if (c === '{') {
      if (depth++ === 0) {
        open = i
        commas.length = 0
      }
    } else if (c === '}' && depth > 0) {
      if (--depth === 0) {
        const body = name.slice(open + 1, i)
        const rest = name.slice(i + 1)
        const head = name.slice(0, open)
        let parts: string[] | null = null
        if (commas.length) parts = [...commas.map((at, k) => name.slice(k ? (commas[k - 1] as number) + 1 : open + 1, at)), name.slice((commas[commas.length - 1] as number) + 1, i)]
        else if (/^(-?\d+|[A-Za-z])\.\.(-?\d+|[A-Za-z])(\.\.-?\d+)?$/.test(body)) parts = ['*']
        if (!parts) continue
        const out: string[] = []
        const tails = spellings(rest)
        if (!tails) return null
        for (const part of parts) {
          const heads = spellings(head + part)
          if (!heads) return null
          for (const h of heads) for (const t of tails) out.push(h + t)
          if (out.length > MAX_SPELLINGS) return null
        }
        return out
      }
    } else if (c === ',' && depth === 1) commas.push(i)
  }
  return [name]
}

// One spelling as atoms. A pattern matches a name's characters as they are, case and all; a look
// changing name (`caseless`) matches any case, since shapeKind reads a name in lower case, and the
// Mac's disk takes a name in capitals for the same file. A parenthesis or a bar left in a spelling is
// itself: groupSpellings has already read every group as the names it can spell (#1773).
const atomsOf = (spelling: string, caseless = false): Atom[] => {
  const out: Atom[] = []
  const fold = (c: string) => (caseless ? [c.toLowerCase()] : [c])
  for (let i = 0; i < spelling.length; i++) {
    const c = spelling[i] as string
    if (c === '\\') {
      const lit = spelling[++i] ?? '\\'
      out.push({ one: x => fold(x).includes(lit) })
    } else if (c === '*') {
      if (!('star' in (out[out.length - 1] ?? {}))) out.push({ star: true })
    } else if (c === '?') out.push({ one: () => true })
    else if (c === '[') {
      // `]` first in the set is one of it; a set never closed is a literal `[`, as bash reads it.
      let j = i + 1
      const negated = spelling[j] === '!' || spelling[j] === '^'
      if (negated) j++
      if (spelling[j] === ']') j++
      const end = spelling.indexOf(']', j)
      if (end < 0) {
        out.push({ one: x => fold(x).includes('[') })
        continue
      }
      const body = spelling.slice(negated ? i + 2 : i + 1, end)
      // A POSIX class (`[:alpha:]`) is read as any one character: wider than the class, never narrower.
      const any = /\[:[a-z]+:\]/.test(body)
      const ranges: [string, string][] = []
      for (let k = 0; k < body.length; k++) {
        const lo = body[k] as string
        if (body[k + 1] === '-' && k + 2 < body.length) {
          ranges.push([lo, body[k + 2] as string])
          k += 2
        } else ranges.push([lo, lo])
      }
      const inSet = (x: string) => any || ranges.some(([lo, hi]) => x >= lo && x <= hi)
      out.push({ one: x => fold(x).some(y => inSet(y) !== negated) })
      i = end
    } else out.push({ one: x => fold(x).includes(c) })
  }
  return out
}

// Every character a file name can hold that tells patterns apart: printable ASCII, and one beyond it.
const ALPHABET = [...Array.from({ length: 0x7e - 0x20 + 1 }, (_, k) => String.fromCharCode(0x20 + k)).filter(c => c !== '/'), 'é']

// Whether two patterns share a name: a walk over both at once, where a `*` matches nothing or takes
// one character from the other side, and two single places agree on some character.
const overlap = (a: readonly Atom[], b: readonly Atom[]): boolean => {
  const seen = new Map<number, boolean>()
  const walk = (i: number, j: number): boolean => {
    const key = i * (b.length + 1) + j
    const had = seen.get(key)
    if (had !== undefined) return had
    seen.set(key, false)
    const x = a[i]
    const y = b[j]
    let r = false
    if (!x && !y) r = true
    else if (x && 'star' in x && walk(i + 1, j)) r = true
    else if (y && 'star' in y && walk(i, j + 1)) r = true
    else if (x && y) {
      if ('star' in x) r = walk(i, j + 1)
      else if ('star' in y) r = walk(i + 1, j)
      else r = ALPHABET.some(c => x.one(c) && y.one(c)) && walk(i + 1, j + 1)
    }
    seen.set(key, r)
    return r
  }
  return walk(0, 0)
}

const LOOK_ATOMS = LOOK_NAMES.map(n => atomsOf(n, true))

// Where the bracket expression opening at `at` closes, read as atomsOf reads one (`]` first in the
// set is one of it), or -1 for a `[` never closed, which is a literal `[`.
const bracketEnd = (name: string, at: number): number => {
  let j = at + 1
  if (name[j] === '!' || name[j] === '^') j++
  if (name[j] === ']') j++
  return name.indexOf(']', j)
}

// Each place in `name` where `stop` says to stop, outside an escape, a bracket expression and any
// parenthesis: the bars splitting alternatives, or the parenthesis closing a group (depth 0 there).
const topLevel = (name: string, from: number, stop: (c: string, depth: number) => boolean): number[] => {
  const at: number[] = []
  let depth = 0
  for (let i = from; i < name.length; i++) {
    const c = name[i] as string
    if (c === '\\') i++
    else if (c === '[') i = Math.max(i, bracketEnd(name, i))
    else if (stop(c, depth)) at.push(i)
    if (c === '(') depth++
    else if (c === ')' && depth > 0) depth--
  }
  return at
}

// The parts of `name` between its bars at depth 0.
const alternatives = (name: string): string[] => {
  const bars = topLevel(name, 0, (c, d) => c === '|' && d === 0)
  return [...bars, name.length].map((end, k) => name.slice(k ? (bars[k - 1] as number) + 1 : 0, end))
}

// A brace spelling's groups (#1773), read as every name each can spell, so a group is never a reason
// to hold a name the shell or a program reads in any of these ways: `(a|b)` and bash's `@(a|b)` as
// each alternative, `?(a)` as nothing or it, `!(a)`, `*(a)` and `+(a)` as `*` (wider than they are,
// never narrower), a group ending the name also as nothing (zsh's qualifier, `*.css(N)`), a bar
// outside any group as splitting the name into alternatives, and every group and bar also as the
// characters written, as a script that globs nothing receives a quoted argument. A parenthesis that
// closes nothing, or is never closed, is itself. Null for zsh's globbing flags (`(#i)`, `(#a1)`),
// which change how the rest matches, and past MAX_SPELLINGS spellings. Until #1773 every group was
// read by no rule, so a code snippet a script was handed (`'if (a || b) {'`) was held as a name that
// may be a screen file.
const groupSpellings = (name: string, bars = true): string[] | null => {
  if (/\(#/.test(name)) return null
  const out: string[] = []
  const add = (xs: readonly string[] | null): boolean => {
    if (!xs) return false
    out.push(...xs)
    return out.length <= MAX_SPELLINGS
  }
  if (bars && topLevel(name, 0, (c, d) => c === '|' && d === 0).length) {
    if (!add(groupSpellings(name, false))) return null
    for (const alt of alternatives(name)) if (!add(groupSpellings(alt))) return null
    return out
  }
  const opens = topLevel(name, 0, (c, d) => c === '(' && d === 0)
  for (const open of opens) {
    const close = topLevel(name, open + 1, (c, d) => c === ')' && d === 0)[0]
    if (close === undefined) continue
    const before = name[open - 1] ?? ''
    const prefix = open > 0 && '@!+*?'.includes(before) && name[open - 2] !== '\\' ? before : ''
    const head = name.slice(0, open - prefix.length)
    const body = name.slice(open + 1, close)
    const rest = name.slice(close + 1)
    const parts: (string[] | null)[] = [[`${prefix}(${body})`]]
    if (prefix === '!' || prefix === '*' || prefix === '+') parts.push(['*'])
    else {
      if (prefix === '?' || (prefix === '' && rest === '')) parts.push([''])
      for (const alt of alternatives(body)) parts.push(groupSpellings(alt))
    }
    const tails = groupSpellings(rest)
    if (!tails) return null
    for (const p of parts) {
      if (!p) return null
      for (const x of p) if (!add(tails.map(t => head + x + t))) return null
    }
    return out
  }
  return [name]
}

/**
 * Whether a word's file name, its last part, is filled in by a command's output (#1815): a command
 * substitution, `$(...)` or backticks, in the part after the last slash outside any substitution, or
 * one never closed. Its names are whatever the command prints (`$(git ls-files src)` is every file
 * under src), which cannot be read before it runs. A substitution in the folder alone
 * (`$(git rev-parse --show-toplevel)/notes.md`) leaves the name as the word spells it, and a variable
 * is no command's output. Read from the word as mod-kit gives it, its quotes taken off. An arithmetic
 * expansion, `$((...))`, is no command's output (#3088): its value is read as a variable's is,
 * unless a command substitution or a backtick inside it fills that in (arithmeticMarked).
 */
export const nameFromOutput = (given: string): boolean => {
  const word = arithmeticMarked(given)
  let depth = 0
  let tick = false
  let name = 0
  for (let i = 0; i < word.length; i++) {
    const c = word[i]
    if (c === '`') tick = !tick
    else if (c === '$' && word[i + 1] === '(') {
      depth++
      i++
    } else if (depth && c === '(') depth++
    else if (depth && c === ')') depth--
    else if (c === '/' && !depth && !tick) name = i + 1
  }
  const last = word.slice(name)
  return depth > 0 || tick || last.includes('$(') || last.includes('`')
}

/**
 * A word with each arithmetic expansion in it, `$((` to the `))` closing it (#3088), put as one mark:
 * `$(x)` where a command substitution or a backtick inside it fills in its value, which is a
 * command's output, and `$[x]` otherwise, the shell's value of a sum of numbers and variables, read
 * as a variable's value is. The mark holds no slash and no parenthesis of the sum's, so a division
 * or a grouping inside it ends no part of a name and opens no substitution. Until #3088 its two
 * parentheses were read as a command substitution, so `\\$((0-9))` beside a page name was held as a
 * command's output. One never closed is left as typed, read as a substitution, as before.
 */
export const arithmeticMarked = (word: string): string => {
  let out = ''
  for (let i = 0; i < word.length; i++) {
    if (word.startsWith('$((', i)) {
      let depth = 2
      let end: number | undefined
      for (let j = i + 3; j < word.length; j++) {
        if (word[j] === '(') depth++
        else if (word[j] === ')' && --depth === 0) {
          if (word[j - 1] === ')') end = j
          break
        }
      }
      if (end !== undefined) {
        out += /\$\(|`/.test(word.slice(i + 3, end - 1)) ? '$(x)' : '$[x]'
        i = end
        continue
      }
    }
    out += word[i]
  }
  return out
}

// The variables that name a folder, never a file in it: the shell's own, and home.
const FOLDER_VARIABLE = /^\$(\{(PWD|OLDPWD|HOME|TMPDIR)\}|(PWD|OLDPWD|HOME|TMPDIR)(?![\w]))$/

/**
 * Whether a word's file name, its last part, is filled in by a shell variable (#1953): a `$` outside
 * any command substitution in the part after the last slash, as `$P`, `${P}`, `src/$f`, `${a[@]}` or
 * zsh's `$=P`. mod-kit's write reader follows a variable the command sets to a literal, giving a path
 * for a plain name or a folder for a pattern; this is read of a word it gave no path, whose value
 * (a glob the shell expands, a loop's words, what a read takes in, the environment's) the guard
 * cannot read before it runs. A variable naming a folder alone (`$PWD`, `$HOME`) names no file. A
 * for loop over plain words mod-kit gives as each word, with a path. A word whose every `$` is in
 * single quotes or after a backslash mod-kit marks `unexpanded`, which the caller reads first; one
 * holding any other `$` is read so here. Read from the word as mod-kit gives it. An arithmetic
 * expansion, `$((...))`, in the last part is a value the shell fills in too (#3088, arithmeticMarked).
 */
export const nameFromVariable = (given: string): boolean => {
  const word = arithmeticMarked(given)
  let depth = 0
  let tick = false
  let last = ''
  for (let i = 0; i < word.length; i++) {
    const c = word[i] as string
    if (c === '`') tick = !tick
    else if (c === '$' && word[i + 1] === '(') {
      depth++
      i++
    } else if (depth && c === '(') depth++
    else if (depth && c === ')') depth--
    else if (depth || tick) continue
    else if (c === '/') last = ''
    else last += c
  }
  return /\$[^\s'"(]/.test(last) && !FOLDER_VARIABLE.test(last)
}

// The temp folder alone, or a name in it that never climbs out (#2960).
const IN_TMPDIR = /^\$(?:\{TMPDIR\}|TMPDIR(?![\w]))(?:(?!.*\/\.\.(?:\/|$))\/[^$`]*)?$/

/**
 * What fills in a removal's name anywhere in it (#2960), its folder included, for a removal mod-kit
 * gave neither a path nor a folder: `output` for a command substitution or backticks
 * (`$(git rev-parse --show-toplevel)/app`), `variable` for a shell variable (`$ROOT/app`, `$PWD`),
 * nothing for a word holding neither, or one only the temp folder starts (`$TMPDIR/build`) with no
 * `..` in it. #2934 read only the last part, so `rm -rf "$ROOT/app"` took a folder away unasked: its
 * name `app` is no look changing one, yet it may hold every screen. Read from the word as mod-kit
 * gives it, its quotes taken off; a word whose every $ the shell leaves as written mod-kit places.
 */
export const removalFilledIn = (given: string): 'output' | 'variable' | null => {
  // An arithmetic expansion is a value, unless a substitution inside it fills it in (#3088).
  const word = arithmeticMarked(given)
  if (word.includes('$(') || word.includes('`')) return 'output'
  if (!/\$[^\s'"(]/.test(word)) return null
  return IN_TMPDIR.test(word) ? null : 'variable'
}

/**
 * Whether every command substitution in a word is one Dan trusts to print no file name (#1832, Dan,
 * 2026-10-27, picker answer "git rev-parse only"): `git rev-parse` run alone, as in
 * `--sha "$(git rev-parse HEAD)"`, or in another checkout (`git -C <folder> rev-parse HEAD`, 23 of the
 * 147 script arguments the replay found). A second command beside it (`;`, `&`, `|`, a newline), a
 * substitution inside it, one never closed, or any other command is not trusted, so a script handed
 * such a name is held as one no rule reads. A word holding no substitution at all is not trusted
 * either: this answers only for a name a command's output fills in.
 */
export const outputTrusted = (word: string): boolean => {
  const inner: string[] = []
  for (let i = 0; i < word.length; i++) {
    if (word[i] === '`') {
      const end = word.indexOf('`', i + 1)
      if (end < 0) return false
      inner.push(word.slice(i + 1, end))
      i = end
    } else if (word[i] === '$' && word[i + 1] === '(') {
      let depth = 1
      let j = i + 2
      for (; j < word.length && depth; j++) {
        if (word[j] === '(') depth++
        else if (word[j] === ')') depth--
      }
      if (depth) return false
      inner.push(word.slice(i + 2, j - 1))
      i = j - 1
    }
  }
  // `git rev-parse` alone, or in another checkout named by -C (a folder, a variable allowed, never a
  // substitution), with only plain arguments after it: no redirect, which would write a file.
  return inner.length > 0 && inner.every((cmd) => /^\s*git\s+(-C\s+[^\s;&|`()<>]+\s+)?rev-parse(\s+[^;&|\n`$()<>]*)?\s*$/.test(cmd))
}

/**
 * Where a python program's `sys.argv[1]` is among the words mod-kit gives its command (#2991):
 * `python3 - a b` (a program on standard input) and `python3 -c <code> a b`, options before either
 * allowed. Undefined for any other interpreter or shape, a script file included.
 */
export const argvStart = (words: readonly string[]): number | undefined => {
  if (!/^python(?:\d+(?:\.\d+)?)?$/.test((words[0] ?? '').split('/').pop() ?? '')) return undefined
  for (let j = 1; j < words.length; j++) {
    const w = words[j] as string
    if (w === '-') return j
    if (w === '-c') return j + 1
    if (!/^-[A-Za-z]+$/.test(w) || /[cmWX]/.test(w)) return undefined
  }
  return undefined
}

/**
 * The one `sys.argv[N]` (N of 1 or more) a python program binds variable `v` to (#2991), read from
 * its whole text: every binding of `v` must be a plain assignment line `v = sys.argv[N]` or a tuple
 * one (`ch, heading = sys.argv[1], sys.argv[2]`), all to the same N. Undefined where `v` is bound any
 * other way (another value, an augmented or walrus assignment, a keyword argument, or after for, as,
 * def, lambda, global, nonlocal, del, import, class or except on its line), where sys.argv itself is
 * changed, and where `v` is never bound.
 */
export const argvIndex = (program: string, v: string): number | undefined => {
  if (!/^[A-Za-z_]\w*$/.test(v)) return undefined
  if (/\bsys\s*\.\s*argv\s*(?:\[[^\]]*\]\s*)?(?:[-+*/%&|^@:]?=(?!=)|\.\s*[A-Za-z_])/.test(program)) return undefined
  let n: number | undefined
  for (const m of program.matchAll(new RegExp(`(?<![\\w.])${v}(?!\\w)`, 'g'))) {
    const i = m.index ?? 0
    const start = program.lastIndexOf('\n', i - 1) + 1
    const stop = program.indexOf('\n', i)
    const line = program.slice(start, stop < 0 ? program.length : stop)
    if (/\b(?:for|as|def|lambda|global|nonlocal|del|import|class|except)\b/.test(program.slice(start, i))) return undefined
    const after = program.slice(i + v.length, stop < 0 ? program.length : stop)
    // An annotated assignment (`ch: str = "."`) binds it too.
    if (/^\s*:[^=\n]*=(?!=)/.test(after)) return undefined
    const bound = /^\s*(?:,\s*[A-Za-z_]\w*\s*)*([-+*/%&|^@:]?)=(?!=)/.exec(after)
    if (!bound) continue
    if (bound[1]) return undefined
    const whole = /^\s*([A-Za-z_]\w*(?:\s*,\s*[A-Za-z_]\w*)*)\s*=(?!=)\s*(.*?)\s*$/.exec(line)
    if (!whole) return undefined
    const names = (whole[1] as string).split(',').map(s => s.trim())
    const values = (whole[2] as string).split(',').map(s => s.trim())
    if (names.length !== values.length) return undefined
    const at = /^sys\.argv\[(\d+)\]$/.exec(values[names.indexOf(v)] ?? '')?.[1]
    if (at === undefined || Number(at) < 1 || (n !== undefined && n !== Number(at))) return undefined
    n = Number(at)
  }
  return n
}

// Whether the python expression starting at `i` is the whole value it is part of (#3022): what comes
// before it, past white space and line continuations, is the text's start, a call's opening
// parenthesis (`open(`), a plain assignment's `=`, or `return`. Anything else (a `+`, a `,` inside
// os.path.join or a list, a bracket of its own) may put another value in front, so it is not.
const startsPath = (text: string, i: number): boolean => {
  let j = i - 1
  while (j >= 0 && (/\s/.test(text[j] as string) || (text[j] === '\\' && text[j + 1] === '\n'))) j--
  if (j < 0) return true
  const c = text[j] as string
  if (c === '(') return /[\w]/.test(text[j - 1] ?? '')
  if (c === '=') return !/[=!<>+\-*/%&|^@:]/.test(text[j - 1] ?? '')
  return /(?<![\w.])return$/.test(text.slice(Math.max(0, j - 6), j + 1))
}

/**
 * Whether every place a python program's text spells a name that looks absolute adds it onto a
 * variable the program takes from its arguments, each handed a temporary folder the script made
 * itself (#2991): `open(ch + "/app/index.html", "w")` or `f"{ch}/app/index.html"`, `ch` bound only to
 * `sys.argv[N]` (argvIndex), the program's command handing `$X` or `$X/<plain name>` there (`words`,
 * as mod-kit reads it, argvStart), and X madeTemp in `script`, the variable or its f-string starting
 * the path (startsPath, #3022). Such a write lands in no file of the
 * product. False wherever a step cannot be shown, so the write is judged as before: a variable from
 * anywhere else (`ch = "."`, `ch = os.getcwd()`, `$(pwd)`), a shell's braces, another interpreter.
 * `text` is the program as the names were found in it (its code), `program` its whole text.
 */
export const inScriptTemp = (text: string, name: string, program: string, words: readonly string[], script: string): boolean => {
  // A name climbing out of the folder (`ch + "/../../w/slate/app/index.html"`) may land anywhere.
  if (!name.startsWith('/') || /(?:^|\/)\.\.(?:\/|$)/.test(name)) return false
  const vars = new Set<string>()
  for (let i = text.indexOf(name); i >= 0; i = text.indexOf(name, i + 1)) {
    if (/[\w./~@+*[\]()-]/.test(text[i - 1] ?? '') || /[\w.-]/.test(text[i + name.length] ?? '')) continue
    const from = Math.max(0, i - 64)
    const head = text.slice(from, i)
    // The variable alone, never an attribute (`self.ch`) or another name ending in it; and braces
    // only inside an f-string, since a plain string's `{ch}` is no variable at all, with nothing
    // before them in it (`f"/w/slate{ch}/..."` lands under /w/slate, #3022).
    const added = /(?<![\w.])([A-Za-z_]\w*)\s*\+\s*[rRbBuUfF]{0,2}['"]$/.exec(head)
    const braced = added ? null : /(?<!\w)(?:[fF][rR]?|[rR][fF])['"]\{([A-Za-z_]\w*)\}$/.exec(head)
    const m = added ?? braced
    // And the variable, or the f-string, starts the path (#3022): `root + ch + "/app/index.html"`
    // lands under root, whatever ch holds.
    if (!m || !startsPath(text, from + m.index)) return false
    vars.add(m[1] as string)
  }
  const at = argvStart(words)
  if (!vars.size || at === undefined) return false
  for (const v of vars) {
    const n = argvIndex(program, v)
    const word = n === undefined ? undefined : words[at + n]
    const lead = word === undefined ? undefined : leadingVariable(word)
    if (lead === undefined || !madeTemp(lead.slice(1), script)) return false
  }
  return true
}

/**
 * Whether a file name the shell expands as a pattern may name a look changing file (#1015): `look`
 * when some name it can expand to is one (`[t]ailwind.config.ts`, `app/[t]okens.json`, `page.ts[x]`,
 * `out.*`, `build/*`), `not` when its literal parts rule every one out (`run-*.log`, `x.{md,txt}`,
 * `x.[!c]ss`, a code snippet such as `if (a || b) {`, whose groups spell no such name however they
 * are read, groupSpellings, #1773), and `unread` for one no rule here reads (zsh's globbing flags,
 * a command substitution, nameFromOutput, or a brace expansion or groups past MAX_SPELLINGS spellings). Only the
 * last part of a path is read: a pattern in a folder is followed by the caller, or not at all. Since
 * #1010 only a pattern in the extension was judged, so a pattern in the rest of the name passed.
 * `asWritten` (#3602) is mod-kit's `unexpanded` for the word: every `$` and backtick in it is one
 * the shell hands on as written (in single quotes, or after a backslash), so it holds no command
 * substitution and no command's output fills it in. Its `$(` is then text, and the word is read as
 * the characters it spells, its groups as each name they can spell, as any other word is. Before,
 * a command a test suite hands its own helper as text (`run 'bash -c "echo \$(sort ok.sh | bash)"'`)
 * was read as a name a command's output fills in, and held as one that may be any screen file.
 */
export const patternMayBeLook = (word: string, asWritten = false): 'look' | 'not' | 'unread' => {
  const base = word.split('/').pop() ?? ''
  // A name ending inside a command substitution (`$(git ls-files 'src/*.tsx')`) is its output, not
  // its own text, and is read by no rule, as before #1773, when its parenthesis alone made it
  // unreadable. One after a substitution has closed (`$(cat id)/events/?x`) is read as any name.
  // So is one a command's output fills in holding no pattern at all (#1815: `$(git ls-files src)`).
  if (!asWritten && ((word.includes('$(') && /[()]/.test(base)) || nameFromOutput(word))) return 'unread'
  const braced = spellings(base)
  if (!braced) return 'unread'
  const all: string[] = []
  for (const b of braced) {
    const spelt = groupSpellings(b)
    if (!spelt) return 'unread'
    all.push(...spelt)
    if (all.length > MAX_SPELLINGS) return 'unread'
  }
  return all.some(s => LOOK_ATOMS.some(l => overlap(atomsOf(s), l))) ? 'look' : 'not'
}

/**
 * Whether a find -delete limited to these -name and -iname patterns (mod-kit's `names`: it takes away
 * only an entry matching every one) can take away no file the guard judges (seen 2026-11-13: one
 * clearing `lr_history*.pyc` was held for a page under the folder). True where one pattern can name
 * no look changing file (patternMayBeLook, read without regard to case, as -iname matches) and ends
 * in a plain extension that no mod's TypeScript hook file has (isModHookTs): `*.pyc`, `x.log`. A
 * pattern ending in a group or a bracket (`*.p[y]c`), or naming no extension, does not say so.
 */
export const findNamesReachNoLook = (names: readonly string[]): boolean =>
  names.some(p => {
    const ext = /\.([A-Za-z0-9]+)$/.exec(p)?.[1]
    return ext !== undefined && !/^[mc]?ts$/i.test(ext) && patternMayBeLook(p) === 'not'
  })

/**
 * The text a call leaves in a file it edits, from the file as it is: a Write's content, an Edit's
 * (one match, or every match with replace_all, as Edit itself requires), MultiEdit's edits in turn.
 * Undefined for an edit that would not apply and for any other tool, which is never judged by it.
 */
export const editedText = (before: string, tool: string, input: Record<string, unknown>): string | undefined => {
  const apply = (text: string, edit: unknown): string | undefined => {
    const e = (edit ?? {}) as Record<string, unknown>
    if (typeof e.old_string !== 'string' || typeof e.new_string !== 'string' || !e.old_string) return undefined
    const parts = text.split(e.old_string)
    if (parts.length < 2 || (parts.length > 2 && e.replace_all !== true)) return undefined
    return parts.join(e.new_string)
  }
  if (tool === 'Write') return typeof input.content === 'string' ? input.content : undefined
  if (tool === 'Edit') return apply(before, input)
  if (tool !== 'MultiEdit' || !Array.isArray(input.edits) || !input.edits.length) return undefined
  let text: string | undefined = before
  for (const e of input.edits) if ((text = apply(text, e)) === undefined) return undefined
  return text
}

// Curly quotes as the straight ones Claude Code's Edit matches them to.
const straightQuotes = (s: string): string => s.replace(/[‘’]/g, "'").replace(/[“”]/g, '"')

/**
 * Whether an Edit or MultiEdit would not apply to a file holding `before` (#1954): the text one of its
 * changes replaces is not in the file as the changes before it leave it, or is in it more than once
 * without replace_all, read even with curly quotes matched to straight ones, as Claude Code's Edit
 * matches them. Such an edit changes nothing, since the tool refuses it. False for any other tool,
 * and for an edit whose replaced text is empty, which Claude Code may still apply to an empty file.
 */
export const editWouldNotApply = (before: string, tool: string, input: Record<string, unknown>): boolean => {
  if (tool !== 'Edit' && tool !== 'MultiEdit') return false
  const edits = tool === 'Edit' ? [input] : Array.isArray(input.edits) ? (input.edits as Record<string, unknown>[]) : []
  if (!edits.length || edits.some(e => typeof e?.old_string !== 'string' || typeof e.new_string !== 'string' || e.old_string === '')) return false
  if (editedText(before, tool, input) !== undefined) return false
  const straight = (e: Record<string, unknown>) => ({ ...e, old_string: straightQuotes(String(e.old_string)), new_string: straightQuotes(String(e.new_string)) })
  const loose = tool === 'Edit' ? straight(input) : { ...input, edits: edits.map(straight) }
  return editedText(straightQuotes(before), tool, loose) === undefined
}

// The most pairs of lines changedRuns compares; past it a change is one run, judged whole.
const RUNS_MAX_CELLS = 4_000_000
// The most runs judged one by one, each a read of the whole text (a mod hook's a JSX parse); past it
// a change is one run, judged whole, since a hold costs Dan one answer (lessons review of #1158).
// Undoing a session's own edits is a handful of runs, never dozens.
const RUNS_MAX = 24

/**
 * The texts a change from `before` to `after` passes through when it is made one run of changed lines
 * at a time, each as [before, after] (#1158): the shape a git checkout or restore has when it puts back
 * several edits at once, each of which was an edit of its own. A line diff (longest common subsequence)
 * between the lines both texts do not share at their start and end; past RUNS_MAX_CELLS or RUNS_MAX, the whole
 * change is one run. No runs for equal texts.
 */
export const changedRuns = (before: string, after: string): [string, string][] => {
  if (before === after) return []
  const a = before.split(/(?<=\n)/)
  const b = after.split(/(?<=\n)/)
  let p = 0
  while (p < a.length && p < b.length && a[p] === b[p]) p++
  let s = 0
  while (s < a.length - p && s < b.length - p && a[a.length - 1 - s] === b[b.length - 1 - s]) s++
  const n = a.length - p - s
  const m = b.length - p - s
  if ((n + 1) * (m + 1) > RUNS_MAX_CELLS) return [[before, after]]
  // lcs[i * (m + 1) + j]: the longest common run of lines from a[p + i] and b[p + j] on.
  const lcs = new Uint32Array((n + 1) * (m + 1))
  for (let i = n - 1; i >= 0; i--)
    for (let j = m - 1; j >= 0; j--)
      lcs[i * (m + 1) + j] = a[p + i] === b[p + j] ? (lcs[(i + 1) * (m + 1) + j + 1] as number) + 1 : Math.max(lcs[(i + 1) * (m + 1) + j] as number, lcs[i * (m + 1) + j + 1] as number)
  // Each run as [where it starts in a, how many lines of a it replaces, the lines of b it puts there].
  const runs: [number, number, string[]][] = []
  let open: [number, number, string[]] | undefined
  let i = 0
  let j = 0
  while (i < n || j < m) {
    if (i < n && j < m && a[p + i] === b[p + j]) {
      open = undefined
      i++
      j++
      continue
    }
    if (!open) runs.push((open = [p + i, 0, []]))
    if (j < m && (i === n || (lcs[i * (m + 1) + j + 1] as number) >= (lcs[(i + 1) * (m + 1) + j] as number))) open[2].push(b[p + j++] as string)
    else {
      open[1]++
      i++
    }
  }
  if (runs.length > RUNS_MAX) return [[before, after]]
  // Made from the last run back, so each earlier run's place in the text is unmoved.
  const steps: [string, string][] = []
  const text = [...a]
  for (const [at, count, lines] of runs.reverse()) {
    const was = text.join('')
    text.splice(at, count, ...lines)
    steps.push([was, text.join('')])
  }
  return steps
}

/** The screen files whose edits are judged by their text (dataOnlyChange): React's .tsx and .jsx. */
export const judgedByText = (path: string): boolean => /\.(tsx|jsx)$/i.test(path)

// A prop whose name can carry a look or what is shown, read anywhere in the name and in any case
// (`containerClassName`, `maxWidth`, `defaultOpen`), so a near miss holds rather than passes. A hold
// costs Dan one answer; a pass is a look he never saw. Plus a boolean's prefix, read by its case.
const LOOK_WORD = /class|style|css|^sx$|^tw$|colou?r|variant|size|theme|tone|intent|appearance|kind|layout|mode|compact|dense|emphasis|open|show|hide|hidden|visible|disabled|checked|selected|active|expand|collapse|loading|width|height|icon|image|img|src|alt|title|label|text|value|placeholder|children|content|heading|caption|message|align|justify|gap|pad|margin|radius|round|shadow|font|weight|border|^bg|background|fill|stroke|opacity|position|order|span|grid|flex|display|render|^as$|tag|component|^id$/i
const LOOK_PROP = { test: (name: string) => LOOK_WORD.test(name) || /^(is|has|should|with|can)[A-Z]/.test(name) }
// An expression that only carries data along: names, property access, calls, ?? || && ! and ?:, with
// no literal but the empty string, so nothing in it can be text shown on screen or a class.
const PLUMBING = /^[\w$.?!|&(),:\s[\]]+$/

/**
 * Whether changing a React screen file's text from `before` to `after` changes nothing on screen, by
 * a rule narrow enough to be sure (#1010). Dan's edit, `xbc={xbc}` to `xbc={leadXbc ?? ''}`, which
 * booking code a page hands its calendar, is the shape: the one difference lies inside the value of
 * one prop on a component (a capitalised tag), the prop's name does not name a look or what is shown,
 * and both values only carry data along. A changed className, style, look naming prop, literal, JSX,
 * copy, import, or anything outside one prop's value is not judged here, so it is asked about.
 */
export const dataOnlyChange = (before: string, after: string): boolean => {
  if (before === after) return false
  const max = Math.min(before.length, after.length)
  let p = 0
  while (p < max && before[p] === after[p]) p++
  let s = 0
  while (s < max - p && before[before.length - 1 - s] === after[after.length - 1 - s]) s++
  // The braces around the change: the nearest { before it and the nearest } after it, the same brace
  // in both texts. A value holding a brace fails PLUMBING below, so these enclose the change only.
  const open = before.lastIndexOf('{', p - 1)
  if (open < 0) return false
  const closeB = before.indexOf('}', p)
  const closeA = after.indexOf('}', p)
  if (closeB < before.length - s || closeA < after.length - s || before.length - closeB !== after.length - closeA) return false
  const empty = (v: string) => v.replace(/''|""/g, 'x')
  const values = [before.slice(open + 1, closeB), after.slice(open + 1, closeA)].map(empty)
  if (!values.every(v => PLUMBING.test(v) && !/(^|[^\w$])\d/.test(v) && !/\b(true|false)\b/.test(v))) return false
  // The prop, and the component it is on.
  const head = before.slice(0, open)
  const prop = /\s([A-Za-z_][A-Za-z0-9_]*)=$/.exec(head)
  if (!prop || LOOK_PROP.test(prop[1] as string)) return false
  const lt = head.lastIndexOf('<')
  const tag = head.slice(lt, head.length - (prop[0] as string).length).replace(/=>/g, '')
  return lt >= 0 && /^<[A-Z][\w.]*(\s|$)/.test(tag) && !tag.includes('>')
}

/**
 * Whether a file, by its path inside its checkout, is one of a Claude Code mod's own hook files that
 * draws through JSX (`mods/<mod>/hooks/<file>.tsx` or `.jsx`), which modHookLogicOnly judges (#1138).
 */
export const isModHook = (rel: string): boolean => /(^|\/)mods\/[^/]+\/hooks\/[^/]+\.(tsx|jsx)$/i.test(rel)

/**
 * The plugin.json that makes a mod hook file's folder a Claude Code mod: an app's own hooks folder
 * under a folder named mods has none, and is judged as any screen file (lessons review of #1138).
 */
export const modManifestOf = (path: string): string => `${path.slice(0, path.lastIndexOf('/hooks/'))}/.claude-plugin/plugin.json`

type Span = readonly [number, number]

/**
 * Where a TSX file's JSX elements and comments lie, as [start, end) offsets, or null for text this
 * reader cannot follow (an unclosed element, string or comment, or a closing tag naming another
 * element), which the caller holds rather than passes. A small reader of the code around the JSX:
 * strings, template literals, regular expressions, comments and a generic arrow's type parameters
 * (`<T,>(`, `<E extends X>(`, mod-kit's drawCard) are skipped, and a `<` opens an element only where
 * an expression may start (after `(`, `,`, `=`, `=>`, `?`, `:`, `&&`, `return` and the like), so
 * `Promise<X>` and `a < b` are never read as one. `strings` is what each string, template literal
 * part and regular expression holds, its quotes and the template's `${` and `}` aside (#1275). With
 * `jsx` false, for a `.ts` file, which holds none, a `<` opens nothing, so a generic arrow may be
 * written with no comma (`<T>(`, as status bar's and scope modes' hook files do). `children` is each
 * `{...}` among an element's children, braces included, where a JSX comment (`{/* note *\/}`) sits
 * (#1341).
 */
export const sourceSpans = (text: string, jsx_ = true): { jsx: Span[]; comments: Span[]; strings: Span[]; children: Span[] } | null => {
  const jsx: Span[] = []
  const comments: Span[] = []
  const strings: Span[] = []
  const children: Span[] = []
  const n = text.length
  const unread = new Error('unread')
  const id = (c: string | undefined) => c !== undefined && /[\w$]/.test(c)
  const space = (c: string | undefined) => c !== undefined && /\s/.test(c)
  // A quote opening a TypeScript string or a JSX attribute's value. This reads source text, not a
  // shell command, so a string is read by mod-kit's quotedEnd (#2467), never $.modkit.commands.
  const stringQuote = (c: string | undefined): c is string => c !== undefined && /^["']$/.test(c)
  const EXPR_WORDS = new Set(['return', 'yield', 'case', 'default', 'await', 'typeof', 'void', 'in', 'of', 'delete', 'throw', 'else', 'do'])
  const quoted = (i: number): number => {
    const j = quotedEnd(text, i, 'code')
    if (j < 0) throw unread
    strings.push([i + 1, j])
    return j + 1
  }
  const template = (i: number): number => {
    let from = i + 1
    for (let j = i + 1; j < n; j++) {
      if (text[j] === '\\') j++
      else if (text[j] === '`') {
        strings.push([from, j])
        return j + 1
      } else if (text[j] === '$' && text[j + 1] === '{') {
        strings.push([from, j])
        j = code(j + 2, true)
        from = j + 1
      }
    }
    throw unread
  }
  const regex = (i: number): number => {
    let set = false
    for (let j = i + 1; j < n; j++) {
      const c = text[j]
      if (c === '\\') j++
      else if (c === '\n') throw unread
      else if (set) set = c !== ']'
      else if (c === '[') set = true
      else if (c === '/') {
        strings.push([i + 1, j])
        j++
        while (j < n && /[a-z]/i.test(text[j] as string)) j++
        return j
      }
    }
    throw unread
  }
  // An element from its `<` to just past its end; nested elements and expressions read in turn.
  const element = (i: number): number => {
    let j = i + 1
    let name = ''
    if (text[j] === '>') j++
    else {
      const m = /^[A-Za-z_$][\w$.:-]*/.exec(text.slice(j, j + 200))
      if (!m) throw unread
      name = m[0]
      j += name.length
      for (;;) {
        while (space(text[j])) j++
        if (j >= n) throw unread
        if (text[j] === '/' && text[j + 1] === '>') return j + 2
        if (text[j] === '>') {
          j++
          break
        }
        if (text[j] === '{') {
          j = code(j + 1, true) + 1
          continue
        }
        const a = /^[A-Za-z_$][\w$:-]*/.exec(text.slice(j, j + 200))
        if (!a) throw unread
        j += a[0].length
        let k = j
        while (space(text[k])) k++
        if (text[k] !== '=') continue
        k++
        while (space(text[k])) k++
        const c = text[k]
        if (stringQuote(c)) {
          const e = text.indexOf(c, k + 1)
          if (e < 0) throw unread
          strings.push([k + 1, e])
          j = e + 1
        } else if (c === '{') j = code(k + 1, true) + 1
        else if (c === '<') j = element(k)
        else throw unread
      }
    }
    for (;;) {
      if (j >= n) throw unread
      if (text[j] === '<' && text[j + 1] === '/') {
        const e = text.indexOf('>', j)
        if (e < 0 || text.slice(j + 2, e).trim() !== name) throw unread
        return e + 1
      }
      if (text[j] === '<') j = element(j)
      else if (text[j] === '{') {
        const s = j
        j = code(j + 1, true) + 1
        children.push([s, j])
      } else j++
    }
  }
  // Code from `i`: to the `}` closing an expression when `nested` (its offset), else to the end.
  const code = (i: number, nested: boolean): number => {
    let depth = 0
    let prev = ''
    let word = ''
    const starts = () => prev === '' || '([{,;:=!&|?>'.includes(prev) || (prev === 'a' && EXPR_WORDS.has(word))
    while (i < n) {
      const c = text[i] as string
      if (c === '/' && text[i + 1] === '/') {
        const e = text.indexOf('\n', i)
        const end = e < 0 ? n : e
        comments.push([i, end])
        i = end
      } else if (c === '/' && text[i + 1] === '*') {
        const e = text.indexOf('*/', i + 2)
        if (e < 0) throw unread
        comments.push([i, e + 2])
        i = e + 2
      } else if (space(c)) i++
      else if (stringQuote(c)) {
        i = quoted(i)
        prev = c
      } else if (c === '`') {
        i = template(i)
        prev = c
      } else if (c === '/' && starts()) {
        i = regex(i)
        prev = ')'
      } else if (jsx_ && c === '<' && starts() && /^<\s*[A-Za-z_$][\w$]*\s*(,|=|extends\b)/.test(text.slice(i, i + 200))) {
        // A generic arrow's type parameters (`<T,>(`, `<E extends X>(`, `<T = X>(`), which no
        // element can open with: skipped to their closing `>`, nested ones counted.
        let depth = 0
        let j = i
        for (; j < n; j++) {
          if (text[j] === '<') depth++
          else if (text[j] === '>' && text[j - 1] !== '=' && --depth === 0) break
        }
        if (j >= n) throw unread
        i = j + 1
        prev = 'a'
        word = ''
      } else if (jsx_ && c === '<' && starts() && /[A-Za-z>]/.test(text[i + 1] ?? '')) {
        const s = i
        i = element(i)
        jsx.push([s, i])
        prev = ')'
      } else if (id(c)) {
        let j = i
        while (j < n && id(text[j])) j++
        word = text.slice(i, j)
        prev = 'a'
        i = j
      } else {
        if (c === '{') depth++
        else if (c === '}') {
          if (depth === 0) {
            if (nested) return i
            throw unread
          }
          depth--
        }
        prev = c
        word = ''
        i++
      }
    }
    if (nested) throw unread
    return n
  }
  try {
    code(0, false)
    return { jsx, comments, strings, children }
  } catch (err) {
    if (err === unread) return null
    throw err
  }
}

// The words a mod's drawing is spelled in outside its JSX: Ink's Text and Box props, mod-kit's frames,
// rows and panes, and the colours. Read on each part of a camelCase name (`dimColor`, `paddingX`), so
// a line naming any of them is held, as a hold costs Dan one answer and a pass a look he never saw.
const MOD_LOOK_WORDS = new Set(
  'color colour bold dim italic underline strikethrough inverse border frame box rule width height padding margin gap wrap truncate align justify flex style theme row rows column columns pane band card panel button render draw amber gray grey red green blue yellow cyan magenta violet white black orange purple pink ansi hex rgb hsl chalk cols icon glyph'.split(
    ' ',
  ),
)
// A colour or a terminal style spelled with no word at all: a hex colour (`'#ff0000'`), an ANSI
// escape (`\x1b[31m`, `\u001b`, `\u{1b}`, `\033`, `\e[`), or an rgb() or hsl() colour (lessons review).
const MOD_LOOK_LITERAL = /#[0-9a-f]{3,8}\b|\\x1b|\\u001b|\\u\{1b\}|\\033|\\e\[|\b(rgb|hsl)a?\(/i

/**
 * Where two texts differ: `at`, the offset both share up to, and the end of the changed part in each,
 * exclusive. Where one only adds to the other or takes from it, the change is moved as early as it
 * reads the same, to the start of a line where it can be (#1248), so whole lines added above a line
 * are never read as reaching into it, as `const a = 1` added above `const b` would otherwise be.
 */
export const changedSpan = (before: string, after: string): { at: number; before: number; after: number } => {
  const max = Math.min(before.length, after.length)
  let p = 0
  while (p < max && before[p] === after[p]) p++
  let s = 0
  while (s < max - p && before[before.length - 1 - s] === after[after.length - 1 - s]) s++
  if (p + s < max) return { at: p, before: before.length - s, after: after.length - s }
  const long = after.length > before.length ? after : before
  const d = long.length - max
  while (p > 0 && long[p - 1] !== '\n' && long[p - 1] === long[p + d - 1]) p--
  return { at: p, before: before.length > max ? p + d : p, after: after.length > max ? p + d : p }
}

/**
 * The lines a change touches in one of its two texts, from `at` (changedSpan's) to `end`, that text's
 * end of the change: ending where the change ends, never on the unchanged line after them (#1248).
 * Where the change only adds to the other text, none, an empty span where the lines go.
 */
const linesTouched = (text: string, at: number, end: number): Span => {
  const from = text.lastIndexOf('\n', at - 1) + 1
  const nl = end === at ? from : text[end - 1] === '\n' ? end - 1 : text.indexOf('\n', end)
  return [from, nl < 0 ? text.length : nl]
}

/**
 * Whether changing a mod's hook file (isModHook) from `before` to `after` changes only logic, by what
 * the file draws (#1138): every line the change touches (changedSpan, ending where the change ends,
 * never on the unchanged line after it, #1248), in both texts, lies outside every JSX element
 * and, its comments aside, names no word a mod's drawing is spelled in (MOD_LOOK_WORDS) and spells no
 * colour or terminal style (MOD_LOOK_LITERAL). A text the reader cannot follow (sourceSpans) is never
 * judged so. A size held in a constant whose name says nothing of it (`const MAX = 40`) is a gap this
 * reading leaves, as a mod's `.ts` files, never held, leave every one.
 */
export const modHookLogicOnly = (before: string, after: string): boolean => modHookReading(before, after)?.verdict === 'logic'

/**
 * How the lines a change to a mod's hook file touches read (#1138, #1823): 'drawn' where they hold a
 * JSX element or spell a colour, 'words' where they only name a word a mod's drawing is spelled in,
 * 'logic' where neither; and in each text, before and after, where those lines lie (`from` to `to`,
 * equal where the change only adds to the other text). Undefined for no change, or a text the reader
 * cannot follow.
 */
const modHookReading = (before: string, after: string): { verdict: 'logic' | 'words' | 'drawn'; lines: [Span, Span] } | undefined => {
  if (before === after) return undefined
  const span = changedSpan(before, after)
  let verdict: 'logic' | 'words' | 'drawn' = 'logic'
  const lines: Span[] = []
  for (const [text, end] of [
    [before, span.before],
    [after, span.after],
  ] as const) {
    const spans = sourceSpans(text)
    if (!spans) return undefined
    const [from, to] = linesTouched(text, span.at, end)
    lines.push([from, to])
    if (spans.jsx.some(([a, b]) => a < to && from < b)) verdict = 'drawn'
    let shown = ''
    for (let i = from; i < to; i++) if (!spans.comments.some(([a, b]) => a <= i && i < b)) shown += text[i]
    if (MOD_LOOK_LITERAL.test(shown)) verdict = 'drawn'
    if (verdict === 'logic')
      for (const w of shown.match(/[A-Za-z]+/g) ?? [])
        for (const part of w.replace(/([a-z0-9])([A-Z])/g, '$1 $2').toLowerCase().split(' ')) if (MOD_LOOK_WORDS.has(part)) verdict = 'words'
  }
  return { verdict, lines: lines as [Span, Span] }
}

// The spacing the language and JSX read alike: spaces, tabs and line breaks, never a no break space,
// which JSX keeps as text.
const BLANK = /[ \t\r\n]/

/**
 * A text as the language reads it with its comments taken out (#1341), or null where the reader
 * cannot follow it (sourceSpans). A comment naming `@jsx` is kept, since that pragma changes how JSX
 * is built. Each run of spacing and taken out comments is read as what it can mean: nothing at the
 * start or end of the text, one line break where it holds any (all such runs read alike, in code and
 * in JSX text, where a run holding a line break is trimmed away or read as one space), else one space
 * where it held a comment in code, else exactly the spacing it holds. What a string, template literal
 * or regular expression holds is kept exactly. A JSX comment among an element's children
 * (`{/* note *\/}`) is taken out whole, braces and all, only where every run of spacing beside it is
 * empty or holds a line break and it stands between tags or other braces (a `>` or `}` before, a `<`
 * or `{` after): beside JSX text it can take away the space a line break would read as, or leave a
 * space more, so there its braces stay as code and only its words go.
 */
const withoutComments = (text: string, jsx: boolean): string | null => {
  const spans = sourceSpans(text, jsx)
  if (!spans) return null
  const n = text.length
  // 0 code, 1 a comment taken out, 2 a JSX comment taken out whole, 3 what a string holds.
  const mask = new Uint8Array(n)
  for (const [a, b] of spans.comments) if (!/@jsx/i.test(text.slice(a, b))) mask.fill(1, a, b)
  for (const [a, b] of spans.strings) mask.fill(3, a, b)
  const blank = (i: number) => mask[i] === 1 || (mask[i] === 0 && BLANK.test(text[i] as string))
  // The JSX comments: braces holding only spacing and comments, at least one of them.
  const notes = spans.children.filter(([a, b]) => {
    let comment = false
    for (let i = a + 1; i < b - 1; i++) {
      if (!blank(i)) return false
      if (mask[i] === 1) comment = true
    }
    return comment
  })
  notes.sort((x, y) => x[0] - y[0])
  // Grouped where only spacing lies between, each group judged by what stands either side of it.
  const spaced = (from: number, to: number) => {
    const s = text.slice(from, to)
    return s === '' || s.includes('\n')
  }
  for (let k = 0; k < notes.length; ) {
    let last = k
    while (last + 1 < notes.length && /^[ \t\r\n]*$/.test(text.slice((notes[last] as Span)[1], (notes[last + 1] as Span)[0]))) last++
    const first = notes[k] as Span
    const end = notes[last] as Span
    let l = first[0]
    while (l > 0 && BLANK.test(text[l - 1] as string)) l--
    let r = end[1]
    while (r < n && BLANK.test(text[r] as string)) r++
    let apart = spaced(l, first[0]) && spaced(end[1], r) && /[>}]/.test(text[l - 1] ?? '') && /[<{]/.test(text[r] ?? '')
    for (let m = k; m < last && apart; m++) apart = spaced((notes[m] as Span)[1], (notes[m + 1] as Span)[0])
    if (apart) for (let m = k; m <= last; m++) mask.fill(2, (notes[m] as Span)[0], (notes[m] as Span)[1])
    k = last + 1
  }
  let out = ''
  let i = 0
  while (i < n) {
    if (mask[i] === 3 || !(mask[i] || BLANK.test(text[i] as string))) {
      out += text[i]
      i++
      continue
    }
    const from = i
    let line = false
    let comment = false
    let spacing = ''
    while (i < n && (mask[i] === 1 || mask[i] === 2 || (mask[i] === 0 && BLANK.test(text[i] as string)))) {
      if (text[i] === '\n') line = true
      if (mask[i] === 1) comment = true
      else if (mask[i] === 0) spacing += text[i]
      i++
    }
    out += from === 0 || i === n ? '' : line ? '\n' : comment ? ' ' : spacing
  }
  return out
}

/**
 * Whether changing a mod's hook file from `before` to `after` changes only its comments (#1341): the
 * two read the same with their comments taken out (withoutComments), so nothing the file runs or draws
 * differs. `jsx` for a `.tsx` or `.jsx` file. A comment's words inside a string, a template literal,
 * JSX text or a quoted prop are what is shown, never a comment; text the reader cannot follow is never
 * judged so. Only a mod's own hook files are read so: an app's screen file is not, since Tailwind finds
 * the classes it builds in every word of a file, its comments included.
 */
export const commentOnlyChange = (before: string, after: string, jsx: boolean): boolean => {
  if (before === after) return false
  const was = withoutComments(before, jsx)
  return was !== null && was === withoutComments(after, jsx)
}

// The words an app's look is spelled in outside its JSX (#2294): class helpers, style objects and
// themes, the design tokens, CSS's own property names, and the colours spelled as words. Read on each
// part of a camelCase name (`buttonClassName`, `twMerge`), so a line naming any of them is held, as a
// hold costs Dan one answer and a pass a look he never saw.
const APP_LOOK_WORDS = new Set(
  'class classes classname cls cn clsx cva tw twmerge css sx style styles styled theme themes palette color colors colour colours variant variants tone tones size sizes token tokens spacing font fonts weight bold italic underline bg background border borders shadow radius rounded padding margin gap width height opacity animate animation animations transition motion align justify flex grid display position overflow cursor hex rgb hsl icon icons'.split(
    ' ',
  ),
)
// What stands before a string naming a module: `from`, `import`, or a dynamic `import(`, never a
// property or a call named from (`Array.from(`, `from(`).
const MODULE_BEFORE = /(?:^|[^\w$.])(?:from\s*|import\s*\(\s*|import\s*)$/
// A module imported for what loading it does, with no name taken from it (`import './setup'`).
const BARE_IMPORT = /(?:^|[\n;])\s*import\s*$/
// A stylesheet, which changes the page with no word on it.
const STYLE_MODULE = /\.(css|scss|sass|less|styl|stylus|pcss|postcss)([?#].*)?$/i

type AppReading = { spans: NonNullable<ReturnType<typeof sourceSpans>>; module: Set<number>; modules: string[]; shown: string[] }

// What a React screen file shows by its text, for logicOnlyChange: the modules it imports (each as
// `bare|name` or `named|name`), which of its strings name one, and, in order, every part that can be
// on screen or read by Tailwind: each comment, string, template part and JSX element, and each number
// and true or false in its code. Null for text the reader cannot follow (sourceSpans).
const appReading = (text: string): AppReading | null => {
  const spans = sourceSpans(text)
  if (!spans) return null
  const module = new Set<number>()
  const modules: string[] = []
  spans.strings.forEach(([a, b], k) => {
    if (text[a - 1] !== "'" && text[a - 1] !== '"') return
    const head = text.slice(Math.max(0, a - 81), a - 1)
    if (!MODULE_BEFORE.test(head)) return
    module.add(k)
    modules.push(`${BARE_IMPORT.test(head) ? 'bare' : 'named'}|${text.slice(a, b)}`)
  })
  const parts: [number, string][] = []
  for (const [a, b] of spans.comments) parts.push([a, `comment ${text.slice(a, b)}`])
  spans.strings.forEach(([a, b], k) => {
    if (!module.has(k)) parts.push([a, `string ${text.slice(a, b)}`])
  })
  for (const [a, b] of spans.jsx) parts.push([a, `jsx ${text.slice(a, b)}`])
  // The code alone: comments, strings and JSX blanked, so a number there is one the code holds.
  const code = text.split('')
  for (const [a, b] of [...spans.comments, ...spans.strings, ...spans.jsx]) for (let i = a; i < b; i++) code[i] = ' '
  for (const m of code.join('').matchAll(/[A-Za-z_$][\w$]*|\.?\d[\w.]*/g)) if (/^\.?\d/.test(m[0]) || m[0] === 'true' || m[0] === 'false') parts.push([m.index ?? 0, `code ${m[0]}`])
  parts.sort((x, y) => x[0] - y[0] || (x[1] < y[1] ? -1 : 1))
  return { spans, module, modules, shown: parts.map(p => p[1]) }
}

/**
 * Whether changing an app's React screen file from `before` to `after` changes only its logic, read by
 * the guard from the edit itself and never from a session's word (#2294, Dan, 2026-11-05: "If you're
 * confident that nothing on screen changes don't ask me to make a decision and just skip design rounds
 * automatically"). True only when both texts can be read (sourceSpans) and:
 * - on every line the change touches (changedSpan, linesTouched), in both texts: no JSX element, no
 *   string but a module's name, no template literal, no colour spelled out (MOD_LOOK_LITERAL), and,
 *   comments aside, no word an app's look is spelled in (APP_LOOK_WORDS);
 * - across the whole file, every comment (Tailwind reads them, #1341), string, JSX element, number and
 *   true or false reads the same, in the same order;
 * - no stylesheet or bare side effect import comes or goes, and no import is swapped for another
 *   (both one added and one taken away), since that may change a component.
 * Identifiers and logic can still decide which element renders; the issue allows those.
 */
export const logicOnlyChange = (before: string, after: string): boolean => {
  if (before === after) return false
  const was = appReading(before)
  const now = appReading(after)
  if (!was || !now) return false
  const span = changedSpan(before, after)
  for (const [text, r, end] of [
    [before, was, span.before],
    [after, now, span.after],
  ] as const) {
    const [from, to] = linesTouched(text, span.at, end)
    const over = ([a, b]: Span) => a < to && from < b
    if (r.spans.jsx.some(over)) return false
    if (r.spans.strings.some((s, k) => !r.module.has(k) && over(s))) return false
    let shown = ''
    for (let i = from; i < to; i++) if (!r.spans.comments.some(([a, b]) => a <= i && i < b)) shown += text[i]
    if (shown.includes('`') || shown.includes('${') || MOD_LOOK_LITERAL.test(shown)) return false
    for (const w of shown.match(/[A-Za-z]+/g) ?? [])
      for (const part of w.replace(/([a-z0-9])([A-Z])/g, '$1 $2').toLowerCase().split(' ')) if (APP_LOOK_WORDS.has(part) || APP_LOOK_WORDS.has(w.toLowerCase())) return false
  }
  if (JSON.stringify(was.shown) !== JSON.stringify(now.shown)) return false
  // The modules imported, as a multiset: what came and what went.
  const left = [...now.modules]
  const removed: string[] = []
  for (const m of was.modules) {
    const k = left.indexOf(m)
    if (k < 0) removed.push(m)
    else left.splice(k, 1)
  }
  const changed = [...left, ...removed]
  if (left.length && removed.length) return false
  return !changed.some(m => m.startsWith('bare|') || STYLE_MODULE.test(m.slice(m.indexOf('|') + 1)))
}

/**
 * An automatic pass kept with the call, what it let through and why: an edit changing only logic
 * (#2294), and, in `worded`, mod hook files changing only the words of a message a person reads,
 * with the words messageWords names (#2845). `files` names every file the pass let through.
 */
export const autoPassWhy = (files: readonly string[], worded: readonly { file: string; words: string }[] = []): string => {
  const end = 'So this guard let it through with no design round and nothing asked'
  const logic = files.filter(f => !worded.some(w => w.file === f))
  const logicSaid = 'only logic: no JSX, text, comment, number, true or false, style word, stylesheet or swapped import'
  if (!worded.length) return `The guard read this edit to ${listed(files)} itself and found it changes ${logicSaid}. ${end} (#2294); another check may still have refused it.`
  const named = worded.filter(w => w.words).map(w => `"${w.words}"`)
  const wordsSaid = `only the words of a message the mod shows${named.length ? ` (${named.join(', ')})` : ''}, nothing it draws; words are copy, not design (Dan, 2026-11-12)`
  const said = logic.length ? `${listed(worded.map(w => w.file))} changes ${wordsSaid}, and ${listed(logic)} changes ${logicSaid}` : `it changes ${wordsSaid}`
  return `The guard read this edit to ${listed(files)} itself and found ${said}. ${end} (${logic.length ? '#2294, ' : ''}#2845); another check may still have refused it.`
}

/**
 * What a refusal says of a mod hook file a shell command writes that could not be read before it ran
 * (#1576): a shell write there is judged by what it leaves, against the file as it was, so a file that
 * cannot be read first is judged whole.
 */
export const shellUnread = (file: string, why: string): string =>
  `The design round guard could not read ${file} before the command ran (${why}), so it could not judge what the command changes there by what it leaves, and judged the whole file as a look change.`

/**
 * What a refusal says of a file a Write or Edit names that is no ordinary file (#1814): /dev/stdin, a
 * fifo, a link to a device. It is never opened, since a read of one waits for ever, so what it holds
 * now is unknown (never read as empty), and the call is judged whole rather than by the lines it changes.
 */
export const targetUnread = (file: string, why: string): string =>
  `The design round guard could not read what ${file} holds before this call (${why}), so it judged the whole file as a look change rather than the lines it changes.`

/**
 * What a refusal says of a file a script run is handed as its argument (#1586): what the script does
 * with it cannot be read before it runs, so it was judged as a write of that file, as an Edit of it
 * would be. Dan's Not a look change lets one such call through where the script only reads it.
 */
export const scriptUnread = (script: string, file: string): string =>
  `The design round guard cannot read what ${script} does with ${file}, which it is handed as an argument, before it runs, so it judged it as a write of that file.`

/**
 * What a refusal says of a file handed to a program mod-kit's write reader does not know, or to a
 * form of a listed one that writes (#3323; Dan, 2026-11-21: "Turn it round, with the list
 * (Recommended)"). `why` and `remedy` are the reader's own words for that run, the same in every
 * guard (L111, L118): which program was not known, or which form writes, and what to do about it.
 * With `script` (#3416), the program is handed the file by a script file the command runs, in that
 * script's own text, and the refusal names the script too, as the command names it.
 */
export const programUnknown = (program: string, file: string, why: string, remedy: string, script?: string): string =>
  `The design round guard judged ${file}, which ${script === undefined ? `${program} is handed` : `${script} hands ${program}`}, as a write of that file: ${why}. ${remedy}`

/**
 * What a refusal says of a file a script file's own code writes (#2847): the script was read as
 * mod-kit reads inline code, and the file its code names cannot be read as it will be until it ran.
 */
export const scriptNamesFile = (script: string, file: string): string =>
  `The design round guard cannot read what ${script} writes to ${file}, which its own code names, before it runs, so it judged it as a write of that file.`

/** Why a script file whose own code names a look changing file by a relative name, run where the folder cannot be followed, could not be checked (#2847). */
export const scriptUnplaced = (script: string, file: string): string =>
  `${script} names ${file} in its own code, and where that file is could not be followed, since the folder the script runs in is not known`

/**
 * Whether a script file is kept in a temporary folder (#3279): under /tmp or /var/folders, each
 * also in the /private spelling macOS gives them, or under the folder Claude Code keeps its own
 * temporary files in (`roots`, tempRoots), which is where the session's scratchpad is. A script
 * there is one a session wrote to run once, as inline code is, never a tool the project keeps. A
 * path that climbs (`/tmp/../w/slate/gen.py`) is read as where it lands.
 */
export const keptInTemp = (path: string, roots: readonly string[]): boolean => {
  const at = resolvePath(path, '/', '')
  return ['/tmp', '/private/tmp', '/var/folders', '/private/var/folders', ...roots].some(r => at.startsWith(`${r}/`))
}

/**
 * Why a python or node script kept in a temporary folder could not be checked (#3279; Dan,
 * 2026-11-19, "Hold the narrow case"): its code does not name every file it writes, and it names a
 * look changing file by a relative name, which it may join onto any folder or open after changing
 * folder, so the file that write lands in cannot be told before it runs.
 */
export const scriptHidesWrites = (script: string, file: string): string =>
  `${script} is kept in a temporary folder, its own code does not name every file it writes, and it names ${file} by a relative name, which it may join onto any folder, so where it writes that file could not be followed`

/** Why a script file that is there could not be checked (#2847): reading it failed, so what its code writes is unknown. */
export const scriptUnreadable = (script: string, why: string): string => `${script} could not be read for the files its own code writes (${why})`

/** Why a script file named through a variable the command never sets could not be checked (#3214): where it is cannot be followed, so it was never opened. */
export const scriptNeverSet = (script: string, v: string): string => scriptUnreadable(script, `the command never sets ${v}, so where the script is could not be followed`)
export const scriptFolderGone = (script: string): string => scriptUnreadable(script, 'the command goes back to an earlier folder before it runs it (cd -, popd), so where the script is could not be followed')

/**
 * The language a script file a command runs is read in for what its own code writes (#2847): python
 * or node, by the program the command runs it with (mod-kit's `language`, the one reader of what a
 * command runs; bun and deno read as node), else, for a file run by its own name, its extension.
 * Undefined for anything else (a shell script, awk's or sed's program file, a binary, a file run by
 * its own name with no such extension, whose #! line no mod-kit reader gives), whose own writes are
 * not read here.
 */
export const scriptLanguage = (path: string, language?: string): 'python' | 'node' | undefined => {
  if (language === 'python' || language === 'node') return language
  if (language !== undefined) return undefined
  if (/\.py$/i.test(path)) return 'python'
  return /\.(?:[cm]?js|[cm]?ts)$/i.test(path) ? 'node' : undefined
}

/**
 * A script file's text as a command handing it to its language on standard input from a quoted
 * heredoc (#2847), so mod-kit's write reader reads it exactly as it reads inline code (which files
 * its code writes, by name where it can tell, and its text with data blanked), the one reader of what
 * a program writes (L655). The heredoc's end word is one no line of the text is.
 */
export const asProgram = (lang: 'python' | 'node', text: string): string => {
  const lines = new Set(text.split('\n'))
  let end = 'DESIGN_ROUND_GUARD_SCRIPT'
  while (lines.has(end)) end += '_'
  return `${lang === 'python' ? 'python3' : 'node'} - <<'${end}'\n${text}${text.endsWith('\n') ? '' : '\n'}${end}`
}

/** The languages a script file a command runs is read in for what its own code writes (#2847, #2855). */
export type ScriptLang = 'python' | 'node' | 'shell'

/** A command as mod-kit's pipeline gives it, given the folder the call starts in: the parts a script file it runs is found by. */
export type RunCommand = {
  words: readonly string[]
  language?: string
  script?: { files: readonly string[]; stdin?: true }
  program?: unknown
  heredocs?: readonly { word: number; body: string; quoted: boolean; fd?: number; replaced?: true }[]
  folder?: string | null
  second?: true
  /** Why what it runs cannot be read from its words, as mod-kit says it (#3021); absent where it can. */
  unread?: string
  /** The settings written in front of it, as mod-kit gives them: where a git command names its repository by GIT_DIR or GIT_WORK_TREE (#3337). */
  env?: string[]
  /** The commands whose output it reads through a pipe, as mod-kit names them (#3416, withoutOwnCalls). */
  pipedFrom?: readonly string[]
  /** For each word, whether every `$` and backtick in it is one the shell hands on as written (#3416). */
  unexpanded?: readonly boolean[]
  /**
   * The programs that run it, as mod-kit names them: `timeout`, `env`, `command`, a new shell, `xargs`,
   * `find`. Its words are then run as a program, never as a function of the script (#3416).
   */
  behind?: readonly string[]
  xargs?: boolean
  found?: readonly string[]
  substitution?: true
}

// The words the shell reads as its own grammar where a command begins, which no expansion ever is,
// so an array whose first element is one runs a command of that name and pasting it would not (#3057).
const RESERVED = new Set(['if', 'then', 'else', 'elif', 'fi', 'case', 'esac', 'for', 'select', 'while', 'until', 'do', 'done', 'in', 'function', 'time', 'coproc', '{', '}', '!', '[[', ']]'])
// An element the shell hands on as written wherever it stands: nothing it expands, quotes, matches
// against files, splits or reads as an operator (#3057).
const PLAIN_ELEMENT = /^[A-Za-z0-9_@.,:=+%/-]+$/
// The builtins and loops that set the variable they name (#3057), as mod-kit's scriptvars.ts reads them.
const SETS_ARRAY = /^(?:export|declare|typeset|local|readonly|read|printf|getopts|mapfile|readarray|unset|let|for|select|set)$/

/**
 * The arrays a script's text runs commands through whose words it can read (#3057): `G` for a line
 * `G=(git -c user.name=t -c user.email=t@t)`, alone on its line, every element a plain word
 * (PLAIN_ELEMENT) and the first no reserved word and no assignment, given as its elements' text.
 * `"${G[@]}"` then hands on exactly those words, so a command it starts runs `git` with them, as
 * test-check-duplication.sh's do. Only where nothing else may give the array another value, in
 * `all`, the command and every script text read for it: no second assignment, append or element,
 * no `${G:=x}`, no builtin or loop naming it or one of its elements, no nameref (`declare -n`), no
 * eval, and no use of it before the line in `text`. Any of these, and it is not given.
 */
export const literalArrays = (text: string, all: string): Map<string, string> => {
  const out = new Map<string, string>()
  if (/(?:^|[\s;&|(])eval(?=[\s;&|)]|$)/.test(all) || /(?:^|[\s;&|(])(?:declare|typeset|local)\s+-[A-Za-z]*n/.test(all)) return out
  for (const m of text.matchAll(/^([A-Za-z_]\w*)=\(([^()\n]*)\)[ \t]*$/gm)) {
    const name = m[1] as string
    const elements = (m[2] as string).trim().split(/[ \t]+/).filter(Boolean)
    const first = elements[0]
    if (first === undefined || RESERVED.has(first) || first.includes('=') || !elements.every(e => PLAIN_ELEMENT.test(e))) continue
    if ([...all.matchAll(new RegExp(`(?:^|[^A-Za-z0-9_$])${name}(?:\\[[^\\]]*\\])?\\+?=`, 'g'))].length !== 1) continue
    if (new RegExp(`\\$\\{${name}:?=`).test(all)) continue
    const named = all.split(/[;&|\n()]/).some(part => {
      const words = part.trim().split(/\s+/)
      let i = 0
      while (i < words.length && /^[A-Za-z_]\w*=/.test(words[i] as string)) i++
      return SETS_ARRAY.test(words[i] ?? '') && words.slice(i + 1).some(w => w.replace(/["']/g, '') === name || w.replace(/["']/g, '').startsWith(`${name}[`) || w.replace(/["']/g, '').startsWith(`${name}=`))
    })
    if (named) continue
    const used = text.indexOf(`\${${name}[@]}`)
    if (used >= 0 && used < (m.index ?? 0)) continue
    out.set(name, elements.join(' '))
  }
  return out
}

/**
 * `text` with each `"${G[@]}"` that starts a command written as the array's elements (#3057),
 * `arrays` as literalArrays gives them. Only a whole word where a command begins: after a line's
 * start, a `;`, `&`, `|`, `(`, `{` or `!`, or then, do or else. A caller reads both texts with
 * mod-kit's pipeline and keeps this one only where spelledOnly finds nothing else changed.
 */
export const spellArrays = (text: string, arrays: ReadonlyMap<string, string>): string => {
  let out = text
  for (const [name, words] of arrays)
    out = out.replace(new RegExp(`(?<=(?:^|[;&|({!]|\\b(?:then|do|else))[ \\t]*)"\\$\\{${name}\\[@\\]\\}"(?=[ \\t;&|)]|$)`, 'gm'), () => words)
  return out
}

/**
 * Whether reading a script spelt by spellArrays changed only what the arrays stood for (#3057): the
 * same number of commands, each with the same words and heredocs, but for one whose first word was
 * `${G[@]}`, which now has the array's elements in its place and the same words after. Anything
 * else (a heredoc's body or a quoted string the spelling reached) and the spelt text is not used.
 */
export const spelledOnly = (before: readonly RunCommand[], after: readonly RunCommand[], arrays: ReadonlyMap<string, string>): boolean => {
  if (before.length !== after.length) return false
  return before.every((b, i) => {
    const a = after[i] as RunCommand
    if (JSON.stringify(b.heredocs ?? []) !== JSON.stringify(a.heredocs ?? [])) return false
    if (b.words.join('\0') === a.words.join('\0')) return true
    const name = /^\$\{([A-Za-z_]\w*)\[@\]\}$/.exec(b.words[0] ?? '')?.[1]
    const words = name === undefined ? undefined : arrays.get(name)
    return words !== undefined && [...words.split(' '), ...b.words.slice(1)].join('\0') === a.words.join('\0')
  })
}

/**
 * The folder a script's code is read in where the folder it runs in cannot be followed (#2847), so a
 * relative name its code writes comes back under it and is told apart as one that cannot be placed.
 * No real folder: mod-kit's write reader reads names only, and nothing is ever opened there.
 */
export const UNPLACED = '/design-round-guard-folder-not-known'
/**
 * The most of a script file, or a module it imports, read for what its own code writes (#2847). A
 * script a session writes is far smaller; a larger file run by name (a package's bundled tool) is no
 * script of the session's.
 */
export const SCRIPT_MAX = 512 * 1024
/**
 * The most local modules read for one call (#2855). Past this many it is a package or a tool, not a
 * session's script, and the rest are not read.
 */
export const MODULES_MAX = 32
/** How deep shell scripts running scripts are followed (#2855): the script a command runs, and those it runs in turn. */
export const SHELL_DEPTH = 2

const SYNTAX_CHECK_FLAGS = /^-[enux]+$/
const SHELL_WORD = /^\/bin\/bash$/
export const onlyChecksSyntax = (words: readonly string[], script: string): boolean => {
  const at = words.indexOf(script, 1)
  const flags = at < 0 ? [] : words.slice(1, at)
  return SHELL_WORD.test(words[0] ?? '') && words.every(w => PLAIN_ELEMENT.test(w) || REDIRECT_WORD.test(w)) && flags.length > 0 && flags.every(f => SYNTAX_CHECK_FLAGS.test(f)) && flags.some(f => f.includes('n'))
}

const REDIRECT_WORD = /^(?:[0-9]*[<>]|&>)/
export const staysQuiet = (words: readonly string[]): boolean => {
  let outToNull = false
  for (let i = 0; i < words.length; i++) {
    const w = words[i] as string
    if (!REDIRECT_WORD.test(w)) continue
    if (w === '2>&1' && outToNull) continue
    if (words[i + 1] !== '/dev/null' || !/^(?:[12]?>>?|&>>?|>&)$/.test(w)) return false
    if (!w.startsWith('2')) outToNull = true
    i++
  }
  return true
}

const CARRIES_OTHERS = new Set([...RESERVED, '(', ')', 'exec', 'eval', 'source', '.', 'trap', 'command', 'builtin'])
const carriesOthers = (c: RunCommand): boolean => {
  const first = c.words[0] ?? ''
  return CARRIES_OTHERS.has(first) || /^[0-9]*[<>&]/.test(first) || /\(\)$/.test(first) || (c.behind?.length ?? 0) > 0
}

const REAIMS = new Set([
  ...['alias', 'unalias', 'source', '.', 'eval', 'trap', 'autoload', 'function', 'functions', 'unfunction', 'zcompile', 'enable', 'disable', 'zmodload', 'emulate'],
  ...['unhash', 'set', 'setopt', 'unsetopt', 'shopt'],
  ...['export', 'declare', 'typeset', 'local', 'private', 'readonly', 'float', 'integer', 'read', 'readarray', 'mapfile', 'getopts', 'getln', 'let', 'unset', 'vared'],
  ...['print', 'printf', 'wait', 'zparseopts', 'zformat', 'zregexparse', 'zstyle', 'select', 'foreach', 'case', 'sched', 'fc', 'r', 'history'],
  ...['builtin', 'command', 'exec', 'noglob', 'nocorrect', 'repeat', 'coproc', '-', 'compgen', 'complete', 'compopt', 'bind', 'test', 'jobs', 'zle', 'bindkey', 'pushln', 'nameref'],
  ...['compctl', 'compcall', 'compadd', 'compset', 'comparguments', 'compdescribe', 'compfiles', 'compgroups', 'compquote', 'comptags', 'comptry', 'compvalues'],
  ...['zpty', 'zftp', 'ztcp', 'zsocket', 'zstat', 'stat', 'strftime', 'zselect', 'zsystem', 'sysopen', 'sysread', 'sysseek', 'syswrite', 'syserror', 'zcurses', 'clone', 'getrandom'],
  ...['pcre_compile', 'pcre_study', 'pcre_match', 'zgetattr', 'zsetattr', 'zdelattr', 'zlistattr', 'ztie', 'zuntie', 'zgdbmpath'],
])
const COUNTS = new Set(['shift', 'break', 'continue', 'return', 'exit', 'bye', 'logout'])
const RUNS_BUILTINS = new Set(['builtin', 'command', 'exec'])
const ENDS_A_LINE = '\n\r\u2028\u2029'
export type Counted = { steps: number }
export const subscriptIsLive = (word: string, counted?: Counted): boolean => {
  let afterDollar = false
  for (let i = 0; i < word.length; i++) {
    if (counted) counted.steps++
    const ch = word[i] as string
    if (ch === '`' || (ch === '[' && afterDollar)) return true
    if (ch === '$') afterDollar = true
    else if (ENDS_A_LINE.includes(ch)) afterDollar = false
  }
  return false
}
const reaims = (c: RunCommand): boolean => {
  const [first = '', name = '', third] = c.words
  return (
    c.unread !== undefined ||
    (c.env?.length ?? 0) > 0 ||
    (c.behind ?? []).some(b => RUNS_BUILTINS.has(b)) ||
    !PLAIN_ELEMENT.test(first) ||
    ASSIGNS.test(first) ||
    first.startsWith('=') ||
    REAIMS.has(first) ||
    (COUNTS.has(first) && c.words.slice(1).some(w => !/^[0-9]+$/.test(w))) ||
    (first === 'for' && !(third === 'in' && /^[a-z]$/.test(name))) ||
    c.words.some((w, i) => /[(){}]/.test(w) || (subscriptIsLive(w) && c.unexpanded?.[i] !== true)) ||
    (c.heredocs ?? []).some(h => !h.quoted && /[$`]/.test(h.body))
  )
}

const unseenSender = (commands: readonly RunCommand[]): boolean => commands.some(d => d.pipedFrom !== undefined && !commands.some(c => d.pipedFrom?.length === c.words.length && c.words.every((w, i) => w === d.pipedFrom?.[i])))

export const syntaxChecksStay = (commands: readonly RunCommand[], withSettings: readonly RunCommand[], text: string): ((c: RunCommand) => boolean) => {
  const loud = (c: RunCommand): boolean => !staysQuiet(c.words) || commands.some(d => d.pipedFrom !== undefined && d.pipedFrom.length === c.words.length && d.pipedFrom.every((w, i) => w === c.words[i]))
  const wide = text.includes('|&') || unseenSender(commands) || commands.some(c => carriesOthers(c) && loud(c)) || withSettings.some(reaims)
  return c => !wide && !c.substitution && !c.behind?.length && !loud(c)
}

/**
 * The script file a command runs whose own text is read for what it writes (#2847, #2855), or
 * undefined: an interpreter's script operand (python's, node's, and a shell's, `bash x.sh`, which
 * mod-kit gives with no language, awk's and sed's program files carrying theirs), a file `source` or
 * `.` reads into the shell, and a file run by its own name (`./x.py`, `scripts/gen.mjs`, `./edit.sh`).
 * `shell` is set where the command says it is a shell's; otherwise the language is the program's or
 * the file's extension (scriptLanguage). Inline code and a script on standard input are programs,
 * read already as such.
 */
export const scriptOf = (c: RunCommand, checkStays = false): { word: string; shell?: true } | undefined => {
  if (c.program !== undefined) return undefined
  if (c.script) {
    const word = c.script.stdin ? undefined : c.script.files[0]
    if (word === undefined) return undefined
    if (c.language === undefined) return checkStays && onlyChecksSyntax(c.words, word) ? undefined : { word, shell: true }
    return c.language === 'python' || c.language === 'node' ? { word } : undefined
  }
  const [first, second] = c.words
  if ((first === 'source' || first === '.') && second !== undefined && !second.startsWith('-')) return { word: second, shell: true }
  if (c.language !== undefined || first === undefined) return undefined
  return /^\.\.?\//.test(first) || /\.(?:py|[cm]?js|[cm]?ts|sh|bash|zsh)$/i.test(first) ? { word: first } : undefined
}
export const checksSyntax = (c: RunCommand): boolean => scriptOf(c) !== undefined && scriptOf(c, true) === undefined

export const FILLED_COMMAND = 'the command, with the words its loop gives filled in,'
const NAMED_PIECES_MAX = 48
export const NAMED_FOLDERS_MAX = 6
export const NAMED_LOOKUPS_MAX = 256
export const NAMED_SCRIPTS_MAX = 16
const LEFT_STANDING = new Set(['noglob', 'nocorrect', '-', 'builtin', 'coproc'])
const OPENS_A_LIST = new Set(['while', 'until', 'if', 'then', 'elif', 'else', 'do', '{', '(', '!', 'time'])
const SHELL_PROGRAM = /^(?:.*\/)?(?:ba|z|da|k)?sh$/
const SHELL_FILE = /\.(?:sh|bash|zsh|ksh)$/i
const SHELL_FIRST_LINE = /^#![^\n]*\b(?:ba|z|da|k)?sh\b/
const STARTUP_SETTING = /^(?:BASH_ENV|ENV|PROMPT_COMMAND)=/
const STARTUP_OPTION = /^--(?:rcfile|init-file)(?:=|$)/
const OWN_INPUT = /^\/(?:dev\/(?:stdin|fd\/\d+)|proc\/self\/fd\/\d+)$/
const REDIRECT_ALONE = /^\d*(?:<<<|<<-?|<>|>>|>\||[<>]&?|&>>?)$/
const REDIRECT_JOINED = /^\d*[<>]/
const SETS_A_VARIABLE = /(?:^|[\s;&|(])[A-Za-z_]\w*=/
const PLAIN_WORD = /^[A-Za-z0-9_@%+=:,.\/~<>&$\{\}-]+$/

export const behindLeftStanding = (c: RunCommand): string | undefined => {
  let from = 0
  while (from < c.words.length && LEFT_STANDING.has(c.words[from] as string)) from++
  if (from === 0 || from === c.words.length) return undefined
  return c.words
    .slice(from)
    .map(word => (PLAIN_WORD.test(word) ? word : `'${word.split("'").join("'\\''")}'`))
    .join(' ')
}

const runsAShell = (c: RunCommand): boolean => {
  let at = 0
  while (at < c.words.length) {
    const word = c.words[at] as string
    if (OPENS_A_LIST.has(word)) at++
    else if (REDIRECT_ALONE.test(word)) at += 2
    else if (REDIRECT_JOINED.test(word)) at++
    else break
  }
  return at < c.words.length && SHELL_PROGRAM.test(c.words[at] as string)
}

export const runsABareShell = (c: RunCommand): boolean => c.program === undefined && !(c.script !== undefined && c.script.files.length > 0) && runsAShell(c)

export const namesAStartupFile = (c: RunCommand): boolean => {
  const option = c.words.findIndex(word => STARTUP_OPTION.test(word))
  const operand = scriptOf(c)
  return option >= 0 && runsAShell(c) && (operand === undefined || c.words.indexOf(operand.word) > option)
}

export const emulatesWithText = (c: RunCommand): boolean => c.words[0] === 'emulate' && c.words.includes('-c')

export const setFromAValue = (word: string, command: string): boolean => {
  const own = /^\$(?:\{([A-Za-z_]\w*)\}|([A-Za-z_]\w*))\//.exec(word)
  const v = own?.[1] ?? own?.[2]
  return v !== undefined && new RegExp(`(?:^|[\\s;&|(])${v}=(?:"[^"]*|[^\\s;&|()]*)[$\`]`).test(command)
}
export const fedUnreadably = (c: RunCommand): boolean => typeof c.program === 'object' && c.program !== null && 'unreadable' in c.program

export const setsAStartupFile = (c: RunCommand): boolean => (c.env ?? []).some(word => STARTUP_SETTING.test(word)) || c.words.some(word => STARTUP_SETTING.test(word))

const NAME_SPELLED_BY_SHELL = /\$\{[^}]*\}|\$[A-Za-z_]\w*|\$[^\s('"]/
const SHELL_SIGNS = /[\s'"`<>|&;(){}$]+/
export const namedPieces = (word: string): string[] => {
  const pieces: string[] = []
  const add = (piece: string): void => {
    const bare = piece.replace(/\/+$/, '')
    if (bare === '' || bare === '.' || bare === '..' || bare.length > 256 || bare.startsWith('-') || /[*?[\]!\\=,]/.test(bare)) return
    pieces.push(bare)
  }
  word.split(NAME_SPELLED_BY_SHELL).forEach((part, n) => {
    part.split(SHELL_SIGNS).forEach((typed, m) => {
      const afterVariable = n > 0 && m === 0
      const value = !afterVariable && /^(?:[A-Za-z_]\w*|--?[\w-]+)=/.test(typed) ? typed.slice(typed.indexOf('=') + 1) : typed
      if (!afterVariable) add(value)
      if (value.startsWith('/') && (afterVariable || m > 0)) add(value.replace(/^\/+/, ''))
      else if (afterVariable) add(value)
    })
  })
  return pieces
}

const CHECK_LETTERS = 'enux'
const INLINE_BLANK = ' \t'
const startsPlainCheck = (text: string, from: number, counted?: Counted): boolean => {
  const step = (): void => {
    if (counted) counted.steps++
  }
  let i = from
  while (i < text.length) {
    const blanks = i
    while (i < text.length && INLINE_BLANK.includes(text[i] as string)) {
      step()
      i++
    }
    if (i === blanks || text[i] !== '-') return false
    step()
    const letters = ++i
    let holdsN = false
    while (i < text.length && CHECK_LETTERS.includes(text[i] as string)) {
      step()
      if (text[i] === 'n') holdsN = true
      i++
    }
    if (i === letters || i >= text.length || !INLINE_BLANK.includes(text[i] as string)) return false
    if (holdsN) return true
  }
  return false
}
const LEADS_A_COMMAND = new Set(['if', 'then', 'else', 'elif', 'do', 'while', 'until', '!', '{', 'time'])
const HEREDOC_START = /<<(-?)[ \t]*((?:\\[^\n]|'[^']*'|"[^"]*"|[^ \t\n;&|<>()'"\\])+)/y
const SHELL_BLANK = ' \t\n'
const ENDS_A_COMMAND = ';&|()'
const ENDS_A_WORD = `${SHELL_BLANK}${ENDS_A_COMMAND}<>`
const readAt = (pattern: RegExp, text: string, at: number): RegExpExecArray | null => {
  pattern.lastIndex = at
  return pattern.exec(text)
}
export const checksRespelled = (command: string, counted?: Counted): string => {
  const step = (): void => {
    if (counted) counted.steps++
  }
  let out = ''
  let atCommand = true
  const bodies: { end: string; tabs: boolean }[] = []
  const copyTo = (to: number, from: number): number => {
    out += command.slice(from, to)
    return to
  }
  for (let i = 0; i < command.length; ) {
    step()
    const at = i
    const ch = command[i] as string
    if (ch === '\n') {
      i = copyTo(i + 1, i)
      for (const body of bodies.splice(0)) {
        while (i < command.length) {
          step()
          const stop = command.indexOf('\n', i)
          const line = command.slice(i, stop < 0 ? command.length : stop)
          i = copyTo(stop < 0 ? command.length : stop + 1, i)
          if ((body.tabs ? line.replace(/^\t+/, '') : line) === body.end) break
        }
      }
      atCommand = true
    } else if (ch === ' ' || ch === '\t') i = copyTo(i + 1, i)
    else if (ch === '\\' && command[i + 1] === '\n') i = copyTo(i + 2, i)
    else if (ENDS_A_COMMAND.includes(ch)) {
      i = copyTo(i + 1, i)
      atCommand = true
    } else if (ch === '#' && (i === 0 || SHELL_BLANK.includes(command[i - 1] as string) || ENDS_A_COMMAND.includes(command[i - 1] as string))) {
      const stop = command.indexOf('\n', i)
      i = copyTo(stop < 0 ? command.length : stop, i)
    } else if (command.startsWith('<<<', i)) {
      i = copyTo(i + 3, i)
      atCommand = false
    } else if (ch === '<' && readAt(HEREDOC_START, command, i)) {
      const [all, tabs, word] = readAt(HEREDOC_START, command, i) as unknown as [string, string, string]
      bodies.push({ end: word.replace(/['"\\]/g, ''), tabs: tabs === '-' })
      i = copyTo(i + all.length, i)
      atCommand = false
    } else if (ch === '<' || ch === '>') {
      i = copyTo(i + 1, i)
      atCommand = false
    } else {
      const start = i
      do {
        step()
        const c = command[i] as string
        if (c === '\\') i += 2
        else if (c === '$' && command[i + 1] === "'") {
          i += 2
          while (i < command.length && command[i] !== "'") {
            step()
            i += command[i] === '\\' ? 2 : 1
          }
          i++
        } else if (c === "'") {
          const stop = command.indexOf("'", i + 1)
          i = stop < 0 ? command.length : stop + 1
        } else if (c === '"') {
          i++
          while (i < command.length && command[i] !== '"') {
            step()
            i += command[i] === '\\' ? 2 : 1
          }
          i++
        } else i++
      } while (i < command.length && !ENDS_A_WORD.includes(command[i] as string))
      i = Math.min(i, command.length)
      const word = command.slice(start, i)
      out += atCommand && word === 'bash' && startsPlainCheck(command, i, counted) ? '/bin/bash' : word
      atCommand = atCommand && LEADS_A_COMMAND.has(word)
    }
    if (i <= at) throw new Error(`the respelling stopped moving at character ${at} of ${command.length}`)
  }
  return out
}

export const respelledChecks = (before: readonly RunCommand[], after: readonly RunCommand[]): string[] => {
  if (before.length !== after.length) return []
  const checks = new Set<string>()
  for (const [i, a] of after.entries()) {
    const b = before[i] as RunCommand
    const restSame = b.words.length === a.words.length && b.words.every((w, j) => j === 0 || w === a.words[j]) && JSON.stringify(b.heredocs ?? []) === JSON.stringify(a.heredocs ?? [])
    if (restSame && b.words[0] === a.words[0]) continue
    if (!restSame || b.words[0] !== 'bash' || !checksSyntax(a)) return []
    checks.add(a.words.join(' '))
  }
  return [...checks]
}

export const respellWay = (checks: readonly string[]): string =>
  `${TRY_FIRST}send this command again with the check${checks.length === 1 ? '' : 's'} spelled ${listed(checks.map(c => `\`${c}\``))}: only \`/bin/bash -n\` is read as a syntax check that runs nothing, and sent that way this command runs unasked.`

/**
 * Where the word a command names a script file by puts it (#2855): a word with no expansion as
 * written, `~`, `$HOME` and `${HOME}` as the home folder, `$PWD` as the folder it runs in, and
 * `$N/step.py` or `${N}/step.py` by `command`'s own assignment of N to a literal (shellVarPath), the
 * one value it can hold. Undefined for anything else: a variable the command sets nowhere (one only
 * the environment holds, which scriptsRunIn gives as unread since #3214, neverSetVariable) or sets
 * more than one way, a command's output, a pattern, and a relative name where the folder it runs in
 * is not known.
 * Since #2924, where `command` is the text of a script file at `self`, a variable that script sets
 * once to its own folder by the usual idiom (`HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"`,
 * read by mod-kit's ownFolderPath, #3022) is that file's folder, so a file it sources beside itself
 * is read.
 */
export const scriptPath = (word: string, command: string, folder: string | undefined, home: string, self?: string): string | undefined => {
  let w = word
  const own = /^\$(?:\{([A-Za-z_]\w*)\}|([A-Za-z_]\w*))(\/.*)?$/.exec(word)
  if (own) {
    const v = (own[1] ?? own[2]) as string
    const rest = own[3] ?? ''
    if (v === 'HOME') w = `${home}${rest}`
    else if (v === 'PWD') {
      if (folder === undefined) return undefined
      w = `${folder}${rest}`
    } else {
      if (!rest) return undefined
      const plain = command.replace(new RegExp(`\\$\\{${v}\\}`, 'g'), `$${v}`)
      const set = shellVarPath(plain, plain, `${v}${rest}`) ?? (self !== undefined ? ownFolderPath(word, command, self) : undefined)
      if (set === undefined) return undefined
      w = set
    }
  }
  if (/[$`*?[]/.test(w)) return undefined
  if (/^(\/|~(\/|$))/.test(w)) return resolvePath(w, '/', home)
  return folder === undefined ? undefined : resolvePath(w, folder, home)
}

/**
 * The variable a command spells a script file's name through and never sets (#3214), for a script
 * scriptPath could not place: the first `$V`, `${V}` or `${V...}` in `word` whose name `command`
 * spells nowhere as a word of its own, or undefined. Only the environment can hold such a variable,
 * so the guard cannot find the script, and what it cannot find it cannot read: scriptsRunIn gives it
 * as unread, and the guard holds it as could not check. Until #3214 it was left out as a route that
 * cannot be judged precisely (#2855), and `python3 $N/gen.py`, gen.py writing app/page.tsx, ran
 * unasked.
 *
 * A command sets a variable only by spelling its name as a word of its own: at the start, or after
 * a space, `;`, `&`, `|`, `(`, a quote or a `{` no `$` opens, and before the end, a space, one of
 * those, `=`, `+`, `[` or `}` (`V=x`, `V+=x`, `export V`, `for V in`, `read -r V`, `printf -v V`,
 * `((V=1))`, `exec {V}>f`), or by a default it assigns (`${V:=x}`). A name it spells only in uses,
 * in a flag (`-V`), in a longer name or as a value (`x=V`) sets nothing. HOME and PWD are the
 * shell's own. A variable the command does spell so, set some way no reader here follows (a loop, a
 * command's output, two values), is left as before, not read and not held: over the 14 days to
 * 2026-11-18, of this Mac's 63,461 recorded Bash calls, 206 ran a script through one, against 1
 * through a variable the command never sets.
 */
export const neverSetVariable = (word: string, command: string): string | undefined => {
  for (const m of word.matchAll(/\$(?:\{([A-Za-z_]\w*)|([A-Za-z_]\w*))/g)) {
    const v = (m[1] ?? m[2]) as string
    if (v === 'HOME' || v === 'PWD') continue
    if (!new RegExp(`(?:^|[\\s;&|("']|(?<!\\$)\\{)${v}(?=$|[\\s;&|)"'=+[}])|\\$\\{${v}:?=`).test(command)) return v
  }
  return undefined
}

/**
 * The file a command writes from a heredoc, with the text it then holds (#2855): `cat > f <<'EOF'`
 * (or `cat <<'EOF' > f`), cat fed one heredoc on standard input with one `>` or `>|` into a file and
 * no other word, the file placed by mod-kit's write reader (`files`, the line's writes, matched by the
 * word naming it, as ask before saving's appendAlone matches its append). A quoted heredoc's body is
 * the text as written, and so is an unquoted one's holding no `$`, backtick or backslash. Anything
 * else (an append, another writer, a body the shell may change) is undefined, and a script the
 * command then runs is read as it stands on disk, as before.
 */
export const heredocFile = (c: RunCommand, files: readonly { word: string; path?: string }[]): { path: string; text: string } | undefined => {
  const docs = c.heredocs ?? []
  const doc = docs[0]
  if (c.words[0] !== 'cat' || c.words.length !== 4 || docs.length !== 1 || !doc || (doc.fd ?? 0) !== 0 || doc.replaced) return undefined
  const at = c.words.findIndex(w => w === '>' || w === '>|')
  const into = at > 0 ? c.words[at + 1] : undefined
  // The four words are cat, the redirect, its file and the heredoc, each in its own place.
  if (into === undefined || new Set([0, at, at + 1, doc.word]).size !== 4) return undefined
  const path = files.find(f => f.word === into)?.path
  if (!path || !(doc.quoted || !/[\\$`]/.test(doc.body))) return undefined
  return { path, text: `${doc.body}\n` }
}

/**
 * The local modules a python or node script's text imports (#2855), each as the files it may be
 * read from, in the order the language tries them; the first that is a file is the module. Python:
 * `import a.b` and `from a.b import c` from the script's own folder (`root`, sys.path's first entry,
 * for every module the script loads), `from .m import x` from the importing file's (`dir`), and
 * `from x import y` also as the submodule x/y. Node: a specifier starting `./` or `../` in an import,
 * an export from, a dynamic import or a require, from the importing file's folder, with each extension
 * node and a TypeScript runner try, and an index file. A package installed elsewhere is not read.
 */
export const importedFiles = (lang: 'python' | 'node', text: string, dir: string, root: string): string[][] => {
  const out: string[][] = []
  const add = (group: string[]) => {
    if (!out.some(g => g[0] === group[0])) out.push(group)
  }
  if (lang === 'python') {
    const mod = (base: string, name: string) => {
      const p = name ? `${base}/${name.replace(/\./g, '/')}` : base
      return [`${p}.py`, `${p}/__init__.py`]
    }
    for (const m of text.matchAll(/^[ \t]*(?:from[ \t]+(\.*)([\w.]*)[ \t]+import[ \t]+\(?([\w., \t]+)|import[ \t]+([\w., \t]+))/gm)) {
      if (m[4] !== undefined) {
        for (const part of m[4].split(',')) {
          const name = part.trim().split(/\s+/)[0] ?? ''
          if (/^\w[\w.]*$/.test(name)) add(mod(root, name))
        }
        continue
      }
      const dots = (m[1] ?? '').length
      let base = dots ? dir : root
      for (let i = 1; i < dots; i++) base = base.slice(0, base.lastIndexOf('/')) || '/'
      const from = m[2] ?? ''
      if (from) add(mod(base, from))
      for (const part of (m[3] ?? '').split(',')) {
        const name = part.trim().split(/\s+/)[0] ?? ''
        if (/^\w+$/.test(name)) add(mod(base, from ? `${from}.${name}` : name))
      }
    }
    return out
  }
  const EXT = ['.js', '.mjs', '.cjs', '.ts', '.mts', '.cts']
  for (const m of text.matchAll(/(?:\bfrom\s*|\bimport\s*\(?\s*|\brequire\s*\(\s*)(['"])(\.{1,2}\/[^'"\n]+)\1/g)) {
    const p = resolvePath(m[2] as string, dir, '/')
    const swapped = /\.[cm]?js$/.test(p) ? [p.replace(/\.([cm]?)js$/, '.$1ts')] : []
    add([p, ...swapped, ...EXT.map(e => `${p}${e}`), ...EXT.map(e => `${p}/index${e}`)])
  }
  return out
}

const EARLIER_FOLDER = /^(?:-|~-(?:\/.*)?|\$(?:OLDPWD|\{OLDPWD\})(?:\/.*)?)$/
const CD_OPTION = /^-[LPe@qs]+$/
export const goesBack = (words: readonly string[]): boolean => {
  const at = words[0] === 'builtin' || words[0] === 'command' ? 1 : 0
  const name = words[at]
  const args = words.slice(at + 1).filter(w => w !== '--' && !CD_OPTION.test(w))
  return name === 'popd' || (name === 'cd' && args.length > 0 && EARLIER_FOLDER.test(args[0] as string))
}

export const LOOP_FILLS_MAX = 64
export const ADDED_READS_MAX = 256
export const ADDED_TEXT_MAX = 131_072
const LOOP_NAME = /^[A-Za-z_][A-Za-z0-9_]*$/
const LITERAL_LOOP_WORD = /^[A-Za-z0-9_./@%+,:=-]+$/
const usesOf = (name: string): RegExp => new RegExp(`\\$(?:\\{${name}\\}|${name}(?![A-Za-z0-9_]))`, 'g')
export type LoopFill = readonly (readonly [name: string, word: string])[]
type LoopWords = ReadonlyMap<string, readonly string[]>
const loopWordsOf = (commands: readonly { words: readonly string[] }[]): LoopWords => {
  const values = new Map<string, string[]>()
  for (const { words } of commands) {
    const [lead, name, into, ...listed] = words
    if (lead !== 'for' || into !== 'in' || name === undefined || !LOOP_NAME.test(name)) continue
    values.set(name, [...new Set([...(values.get(name) ?? []), ...listed.filter(v => LITERAL_LOOP_WORD.test(v))])])
  }
  return values
}
export const loopFills = (commands: readonly { words: readonly string[] }[], c: { words: readonly string[]; unexpanded?: readonly boolean[]; env?: readonly string[] }): LoopFill[] => fillsOf(loopWordsOf(commands), c)
const fillsOf = (values: LoopWords, c: { words: readonly string[]; unexpanded?: readonly boolean[]; env?: readonly string[] }): LoopFill[] => {
  if (!values.size) return []
  const live = (i: number): boolean => c.unexpanded?.[i] !== true
  const used = [...values].filter(([name, listed]) => listed.length > 0 && (c.words.some((w, i) => live(i) && usesOf(name).test(w)) || (c.env ?? []).some(setting => usesOf(name).test(setting))))
  if (!used.length || used.reduce((count, [, listed]) => count * listed.length, 1) > LOOP_FILLS_MAX) return []
  let fills: (readonly [string, string])[][] = [[]]
  for (const [name, listed] of used) fills = fills.flatMap(fill => listed.map(word => [...fill, [name, word] as const]))
  return fills
}
export const filledLine = (line: string, fill: LoopFill): string => fill.reduce((text, [name, word]) => text.replace(usesOf(name), () => word), line)

type TypedLine = { first: readonly RunCommand[]; stays: (c: RunCommand) => boolean }
const stayedAsTyped = (typed: TypedLine, c: RunCommand): boolean => typed.first.some(was => was.words.length === c.words.length && was.words.every((w, i) => w === c.words[i]) && typed.stays(was))
const fedScript = (c: RunCommand): { word: string; shell?: true } | undefined => {
  const word = c.script?.stdin && c.program === undefined ? c.script.files[0] : undefined
  if (word === undefined) return undefined
  if (c.language === undefined) return { word, shell: true }
  return c.language === 'python' || c.language === 'node' ? { word } : undefined
}

/** How the guard reaches the disk and mod-kit's reading of a command, for scriptsRunIn. */
export type ScriptIo = {
  /** Each command a line runs, with the folder it runs in (mod-kit's pipeline, given `cwd`). */
  pipeline: (command: string, cwd: string, assignments?: boolean) => Promise<readonly RunCommand[]>
  /** The file's kind and size, a link followed; undefined where nothing is there. */
  stat: (path: string) => Promise<{ kind: string; size?: number } | undefined>
  /** The file's text; throws where it cannot be read. */
  read: (path: string) => Promise<string>
  /** The files a line writes, by mod-kit's one write reader (`$.modkit.writes`), given the folder it starts in. */
  writes: (command: string, cwd: string) => Promise<{ files: readonly { word: string; path?: string }[] }>
}

/** A script file read for what its own code writes, or why one that is there could not be read. */
export type ScriptRun = ({ word: string; path: string; lang: ScriptLang; folder: string | undefined; text: string } | { word: string; unread: string }) & { added?: true }

/**
 * Each script file a command runs whose own text is read for what it writes (#2847, #2855), with its
 * text, its language and the folder it runs in (absent where a cd before it cannot be followed), or
 * why one that is there could not be read:
 * - a python or node script, and each local module it imports, transitively, up to MODULES_MAX, read
 *   in the script's language and the folder the script runs in, where its code's names land;
 * - a shell script (`bash x.sh`, `./x.sh`, `source x.sh`), and the scripts it runs in turn, up to
 *   SHELL_DEPTH, its variables read from its own text;
 * - a script named through a variable the command sets to a literal (`N=/n; python3 "$N/a.py"`);
 * - a script the same command writes first from a heredoc, read as the text it writes.
 * More readings are added after those, each script they reach marked `added` so that nothing lets
 * a line run by it (#5762, #5759, #5755, #5800), and each read in turn until a round queues nothing
 * more: every command mod-kit gives as a second reading; the command behind a word left standing
 * in front (behindLeftStanding), read as a line of its own with what the line's earlier heredocs
 * wrote; each shell script a line names where what the line runs cannot be tied down (named:
 * NAMED_PIECES_MAX names, NAMED_FOLDERS_MAX folders, NAMED_LOOKUPS_MAX lookups, NAMED_SCRIPTS_MAX
 * scripts a call); and the whole line read once more for each word a for loop writes out for a variable one
 * of its commands holds (loopFills), with the word written in place of the variable wherever the
 * line names it (filledLine). The filled line is read from its start as the same words typed
 * are, so a cd back, a file written from a heredoc, a pipe and a redirect before or around the
 * filled command count as they do there, and a file a shell, python or node is fed on its
 * standard input there is read as the script it is (fedScript). A /bin/bash -n check stays a
 * check in the filled line only where it stays one as the filled line is typed and the line as
 * it was typed holds the same words as a check that stayed one (stayedAsTyped), as a loop
 * mod-kit itself writes out does: a check only the filling spells is read as a run, which
 * #5709's rows ask for, a check getting the verdict of the same line without its -n. Only the
 * scripts the filled line runs are read from it: what its commands write themselves is read by
 * mod-kit's write reader from the line as typed alone, but where a loop word that is an option
 * stands where a shell takes its script in the command as typed, which makes the shell read a
 * text: the filled line is then given whole as a shell text (FILLED_COMMAND). A command holding two loop variables is read for each pair of their words, up to
 * LOOP_FILLS_MAX for one command, and a line is read once for one filling however many commands
 * hold the variable, up to ADDED_READS_MAX readings and ADDED_TEXT_MAX characters of filled
 * lines in all. The fillings of the command as typed are counted first, in the order its
 * commands stand, then those of each script it runs, whose line is the script's whole text: each
 * reading reads the whole line, so the characters bound what a long line or a long script costs
 * (about 3 microseconds of processor time a character, measured 2026-12-26). Past any of the
 * three the loop word is not filled in, and the first reading of the line stands alone.
 * A script the command names through a variable it never sets cannot be found, and since #3214 is
 * given as unread, saying so (neverSetVariable), as one that is there and cannot be opened is. A
 * script named through a variable set another way (a command's output, two values), a pattern or
 * a command's output, a relative name where the folder is unknown, and one not there where it
 * was placed are not read by their path; in the command itself each makes the line one whose
 * scripts are looked up by name (named). One a shell script the command runs names through a
 * variable that script's text never sets, one larger than SCRIPT_MAX, and one run by its own name
 * with no python, node or shell extension are not read. A
 * relative name where the folder is unknown because the command went back to an earlier folder
 * (cd -, cd ~-, cd $OLDPWD, popd; goesBack) is given as unread, saying so (scriptFolderGone).
 * `word` says which file, and for a module or a script a shell script runs, which script brought it
 * in.
 */
export const scriptsRunIn = async (io: ScriptIo, command: string, cwd: string, home: string): Promise<ScriptRun[]> => {
  const out: ScriptRun[] = []
  const seen = new Set<string>()
  const seconds: (() => Promise<void>)[] = []
  type Fill = { text: number; read: () => Promise<void> }
  const fills: Fill[] = []
  const deeper: Fill[] = []
  let adding = false
  const give = (run: ScriptRun) => out.push(adding ? { ...run, added: true } : run)
  type LooseLine = { line: string; at: string; cmds: readonly RunCommand[]; written: Map<string, string> }
  const looseLines: LooseLine[] = []
  let behindReads = 0
  const looseRuns = new Map<string, boolean>()
  const lostLines: LooseLine[] = []
  let modules = 0
  const dirOf = (p: string) => p.slice(0, p.lastIndexOf('/')) || '/'
  // The text of a file there to read, null for one not there or too large, or why it cannot be read.
  const textOf = async (path: string): Promise<string | null | { unread: string }> => {
    let kind: { kind: string; size?: number } | undefined
    try {
      kind = await io.stat(path)
    } catch {
      return null
    }
    if (!kind || kind.kind !== 'file' || (kind.size ?? 0) > SCRIPT_MAX) return null
    try {
      return await io.read(path)
    } catch (err) {
      return { unread: err instanceof Error ? err.message : String(err) }
    }
  }
  const imports = async (lang: 'python' | 'node', script: { path: string; text: string; word: string; folder: string | undefined }) => {
    const queue = [{ path: script.path, text: script.text }]
    for (let at = queue.shift(); at; at = queue.shift())
      for (const group of importedFiles(lang, at.text, dirOf(at.path), dirOf(script.path))) {
        for (const file of group) {
          if (seen.has(file)) break
          const text = await textOf(file)
          if (text === null) continue
          seen.add(file)
          const word = `${relTo(file, dirOf(script.path))}, which ${script.word} imports,`
          if (typeof text !== 'string') give({ word, unread: scriptUnreadable(word, text.unread) })
          else if (modules++ < MODULES_MAX) {
            give({ word, path: file, lang, folder: script.folder, text })
            queue.push({ path: file, text })
          }
          break
        }
      }
  }
  const visit = async (line: string, at: string, depth: number, via: string | undefined, self: string | undefined, typed?: TypedLine, from?: { whole: string; loose: readonly LooseLine[]; back?: boolean; written?: ReadonlyMap<string, string> }) => {
    const written = new Map<string, string>(from?.written ?? [])
    let files: readonly { word: string; path?: string }[] | undefined
    const cmds = await io.pipeline(line, at)
    const first = cmds.filter(c => !c.second)
    const lineStays = depth === 1 && first.some(checksSyntax) ? syntaxChecksStay(first, (await io.pipeline(line, at, true)).filter(c => !c.second), line) : () => false
    const firstStays = typed ? (c: RunCommand) => lineStays(c) && stayedAsTyped(typed, c) : lineStays
    const stays = (c: RunCommand) => !c.second && firstStays(c)
    const runOf = (c: RunCommand, checkStays = false) => scriptOf(c, checkStays) ?? (typed ? fedScript(c) : undefined)
    const topLine = depth === 1 && via === undefined
    const asLoose: readonly LooseLine[] = from && from.whole !== line ? from.loose : [...(from?.loose ?? []), { line, at, cmds, written: new Map() }]
    const setLoose = (lines: LooseLine[]) => {
      for (const one of asLoose) {
        for (const [path, text] of written) one.written.set(path, text)
        if (!lines.includes(one)) lines.push(one)
      }
    }
    const loose = () => {
      if (topLine) setLoose(looseLines)
    }
    const lostRun = (run: { word: string; shell?: true }) => {
      if (!topLine || /[$`*?[]/.test(run.word)) return
      looseRuns.set(run.word, looseRuns.get(run.word) === true || run.shell === true)
      setLoose(lostLines)
    }
    const filledAs = new Map<string, { fedAText: boolean }>()
    const loops: LoopWords = typed ? new Map() : loopWordsOf(cmds)
    let wentBack = from?.back === true
    const read = async (c: RunCommand) => {
      const run = runOf(c, stays(c))
      const folder = c.folder === null || c.folder === undefined || c.folder === UNPLACED || c.folder.startsWith(`${UNPLACED}/`) ? undefined : c.folder
      const path = run ? scriptPath(run.word, from?.whole ?? line, folder, home, self) : undefined
      const fillings = fillsOf(loops, c)
      if (c.unread !== undefined || runsABareShell(c) || setsAStartupFile(c) || emulatesWithText(c) || fedUnreadably(c) || namesAStartupFile(c)) loose()
      if (run && (OWN_INPUT.test(run.word) || c.xargs === true || c.found !== undefined || (path === undefined && fillings.length === 0))) loose()
      if (goesBack(c.words)) wentBack = true
      const lost = wentBack && via === undefined && folder === undefined ? runOf(c) : undefined
      if (lost && !/[$`]/.test(lost.word) && scriptPath(lost.word, line, folder, home, self) === undefined && !seen.has(`\n${lost.word}`)) {
        seen.add(`\n${lost.word}`)
        give({ word: lost.word, unread: scriptFolderGone(lost.word) })
      }
      for (const fill of fillings) {
        const filled = filledLine(line, fill)
        const fedAText = topLine && run?.shell === true && fill.some(([name, word]) => word.startsWith('-') && usesOf(name).test(run.word))
        const queued = filledAs.get(filled)
        if (queued) {
          queued.fedAText ||= fedAText
          continue
        }
        const filling = { fedAText }
        filledAs.set(filled, filling)
        ;(depth === 1 ? fills : deeper).push({
          text: filled.length,
          read: async () => {
            await visit(filled, at, depth, via, self, { first, stays: firstStays }, { whole: filled, loose: asLoose })
            if (filling.fedAText && !seen.has(`\n\n${filled}`)) {
              seen.add(`\n\n${filled}`)
              give({ word: FILLED_COMMAND, path: at, lang: 'shell', folder: placed(at) ? at : undefined, text: filled })
            }
          },
        })
      }
      // #3214: a script the command names through a variable it never sets cannot be found, so cannot
      // be read: given as unread, once for each spelling, for the guard to hold as could not check.
      // Only in the command itself (`via` undefined). One a shell script the command runs names so is
      // left as before, not read and not held: a file it sources, or whatever runs it, may set the
      // variable, and with the hold built there too this reading gave 156 of this Mac's 63,505 Bash
      // calls recorded over the 14 days to 2026-11-18 as unread, against 1 for the command itself.
      const unset = run && path === undefined && via === undefined ? neverSetVariable(run.word, from?.whole ?? line) : undefined
      if (run && unset !== undefined && !seen.has(`${unset}\n${run.word}`)) {
        seen.add(`${unset}\n${run.word}`)
        give({ word: run.word, unread: scriptNeverSet(run.word, unset) })
      }
      if (run && path !== undefined && !seen.has(path)) {
        seen.add(path)
        const word = via ? `${run.word}, which ${via} runs,` : run.word
        const made = written.get(path)
        const text = made ?? (await textOf(path))
        const lang: ScriptLang | undefined = run.shell ? 'shell' : (scriptLanguage(path, c.language) ?? (/\.(?:sh|bash|zsh)$/i.test(path) ? 'shell' : undefined))
        if (text === null && setFromAValue(run.word, from?.whole ?? line)) loose()
        else if (text === null) lostRun(run)
        if (text !== null && typeof text !== 'string') give({ word, unread: scriptUnreadable(word, text.unread) })
        else if (text !== null && lang) {
          give({ word, path, lang, folder, text })
          if (lang === 'shell') {
            if (depth < SHELL_DEPTH) await visit(text, folder ?? UNPLACED, depth + 1, word, path)
          } else await imports(lang, { path, text, word, folder })
        }
      }
      if (c.heredocs?.length) {
        const made = heredocFile(c, (files ??= (await io.writes(line, at)).files))
        if (made) written.set(made.path, made.text)
      }
    }
    for (const c of cmds) {
      if (c.second && !adding) seconds.push(() => read(c))
      else await read(c)
      const behind = behindLeftStanding(c)
      if (behind !== undefined && behindReads++ < ADDED_READS_MAX) {
        const back = wentBack
        const made = new Map(written)
        seconds.push(() => visit(behind, c.folder === null ? UNPLACED : (c.folder ?? at), depth, via, self, typed, { whole: from?.whole ?? line, loose: asLoose, back, written: made }))
      } else if (behind !== undefined) loose()
    }
  }
  const looked = new Set<string>()
  let lookups = 0
  let found = 0
  const named = async () => {
    const pieces = new Map<string, { run: boolean; shell: boolean }>()
    const folders = new Set<string>([cwd])
    const made = new Map<string, string>()
    for (const { written } of [...lostLines, ...looseLines]) for (const [path, text] of written) made.set(path, text)
    for (const [word, shell] of looseRuns) pieces.set(word, { run: true, shell })
    for (const { at, cmds } of lostLines) {
      folders.add(at)
      for (const c of cmds) if (typeof c.folder === 'string') folders.add(c.folder)
    }
    for (const { line, at, cmds } of looseLines) {
      folders.add(at)
      for (const c of SETS_A_VARIABLE.test(line) ? await io.pipeline(line, at, true) : cmds) {
        if (typeof c.folder === 'string') folders.add(c.folder)
        for (const word of [...c.words, ...(c.env ?? []), ...(c.script?.files ?? [])]) for (const piece of namedPieces(word)) if (!pieces.has(piece)) pieces.set(piece, { run: false, shell: false })
      }
    }
    const from = [...folders].filter(folder => folder !== UNPLACED && !folder.startsWith(`${UNPLACED}/`)).slice(0, NAMED_FOLDERS_MAX)
    const likeliest = ([piece, as]: [string, { run: boolean }]): number => (as.run ? 0 : SHELL_FILE.test(piece) ? 1 : 2)
    const names = [...pieces].sort((a, b) => likeliest(a) - likeliest(b)).slice(0, NAMED_PIECES_MAX)
    const inside: { path: string; from: string }[] = []
    const look = async (path: string, as: { run: boolean; shell: boolean }, folder: string, mayBeAFolder: boolean) => {
      if (looked.has(path) || lookups >= NAMED_LOOKUPS_MAX || found >= NAMED_SCRIPTS_MAX) return
      looked.add(path)
      lookups++
      const madeText = made.get(path)
      let kind: { kind: string; size?: number } | undefined
      try {
        kind = madeText === undefined ? await io.stat(path) : { kind: 'file' }
      } catch {
        return
      }
      if (kind?.kind === 'dir' && mayBeAFolder) inside.push({ path, from: folder })
      if (!kind || kind.kind !== 'file' || (kind.size ?? 0) > SCRIPT_MAX || seen.has(path)) return
      const byName: ScriptLang | undefined = as.shell || SHELL_FILE.test(path) ? 'shell' : as.run ? scriptLanguage(path) : undefined
      if (byName === undefined && /\.[^/]*$/.test(path.slice(path.lastIndexOf('/') + 1))) return
      const word = `${relTo(path, cwd)}, which the command names and may run,`
      let text: string
      try {
        text = madeText ?? (await io.read(path))
      } catch (err) {
        if (byName === undefined) return
        seen.add(path)
        found++
        give({ word, unread: scriptUnreadable(word, err instanceof Error ? err.message : String(err)) })
        return
      }
      const lang = byName ?? (SHELL_FIRST_LINE.test(text) ? 'shell' : undefined)
      if (lang === undefined) return
      seen.add(path)
      found++
      give({ word, path, lang, folder, text })
      if (lang === 'shell') await visit(text, folder, 2, word, path)
      else await imports(lang, { path, text, word, folder })
    }
    for (const [piece, as] of names) {
      if (/^(\/|~(\/|$))/.test(piece)) await look(resolvePath(piece, '/', home), as, cwd, true)
      else for (const folder of from) await look(resolvePath(piece, folder, home), as, folder, true)
    }
    for (const folder of inside.slice(0, NAMED_FOLDERS_MAX)) for (const [piece, as] of names) if (!/^(\/|~(\/|$))/.test(piece)) await look(resolvePath(piece, folder.path, home), as, folder.from, false)
  }
  await visit(command, cwd, 1, undefined, undefined)
  adding = true
  const queues = [fills, deeper].map(queue => ({ queue, next: 0 }))
  let secondsRead = 0
  let filledReads = 0
  let filledText = 0
  const drain = async (): Promise<boolean> => {
    let read = false
    for (let more = true; more; ) {
      more = false
      while (secondsRead < seconds.length) {
        more = true
        await (seconds[secondsRead++] as () => Promise<void>)()
      }
      for (const q of queues) {
        while (q.next < q.queue.length && filledReads < ADDED_READS_MAX && filledText <= ADDED_TEXT_MAX) {
          const fill = q.queue[q.next] as Fill
          filledText += fill.text
          if (filledText > ADDED_TEXT_MAX) break
          q.next++
          filledReads++
          more = true
          await fill.read()
        }
      }
      read ||= more
    }
    return read
  }
  let namedFor = 0
  for (;;) {
    const read = await drain()
    const loosened = looseLines.length + lostLines.length + looseRuns.size
    if (loosened > namedFor) {
      namedFor = loosened
      await named()
    } else if (!read) break
  }
  return out
}

/**
 * Commands that run text or another command handed to them later (#2924), whose effect mod-kit's
 * write reader does not read: eval, exec, alias, and the runners that take a command as words
 * (xargs, env, builtin, nohup, sudo, doas, time, nice, timeout, parallel, watch, caffeinate, stdbuf,
 * unbuffer, and since #3021 setsid, flock, ionice and arch), and ssh, which runs its command on
 * another machine. mod-kit's pipeline reads past most of them and gives the command they run, so one
 * standing here as the command is one whose command it could not give. `command` is one of them
 * unless it only looks a name up (-v, -V).
 */
const RUNS_LATER = /^(?:eval|exec|alias|xargs|env|builtin|nohup|sudo|doas|time|nice|timeout|parallel|watch|caffeinate|stdbuf|unbuffer|setsid|flock|ionice|arch|ssh)$/

/** What mod-kit's write reader gives of a script's text, as argumentUnreached reads it (#2924). */
export type ScriptReading = {
  files: readonly { word: string; path?: string }[]
  changes: readonly { word: string; path?: string; does: string }[]
  unnamed: readonly { targets?: readonly string[]; onlyLoads?: true }[]
  byGit?: readonly { word: string; path?: string }[]
  runs?: readonly { what?: string; unknown?: true; args?: readonly unknown[] }[]
}

const placed = (p: string | undefined): boolean => p !== undefined && p !== UNPLACED && !p.startsWith(`${UNPLACED}/`)

/**
 * Why a shell script may write a file it is handed as an argument (#2924), or undefined where it
 * cannot: `reading` is mod-kit's write reader over its text, and `commands` its pipeline over the
 * same, each reading a trap's text as the commands it runs (#3021). It cannot where every file its commands write, empty, stamp
 * or take away, and every file git changes, is one its own text names by a path the reader places, or
 * a temporary file or folder it made (`temp`, madeTemp); every program in it names every file it
 * writes, or only loads a module; it runs no other script and hands none its words, and no inline
 * code its own text holds (`deno eval`); and nothing in
 * it runs text or a command a value decides (a command named by an expansion, eval, exec, alias,
 * the runners RUNS_LATER names, and any command mod-kit marks unread), and each file it sources is one the guard read and found the same
 * (`sourced`). An argument reaches a command only through `$1`, `$@` or a variable holding it, which
 * the reader can never place, so each such route shows here as a name it could not place.
 * What this trusts is mod-kit's reader of what a command writes. A program the reader does not know,
 * handed a word that spells a path (#3323), is a run it marks `unknown`. The file such a run names
 * in a script's own text is judged as a write of that file since #3416 (handedToUnknown), and is a
 * name the text spells, so it is no route here, as a file the script's commands write by a placed
 * name is none. Nearly every script holds such a run (`exit 1`, `sleep 2`, `gh pr view 5`), so
 * counting each as a route would hold every script handed a file, which is what #2924 ended.
 * One limit is left (#3416): a script that passes what it was handed on to such a program
 * (`mystery "$1"`) is not caught. The reader hands on only a word that spells a path, which `$1`
 * never does, and it gives `case`, `exit`, `shift` and `basename` as programs it does not
 * know as it does `mystery`, so reading each one handed `$1` as a route would hold nearly every
 * script again. Telling them apart takes a list of the shell's own words, which only Dan may add.
 */
export const argumentUnreached = (reading: ScriptReading, commands: readonly RunCommand[], temp: (word: string) => boolean, sourced: (c: RunCommand) => boolean): string | undefined => {
  for (const c of commands) {
    const first = c.words[0] ?? ''
    if (/[$`]/.test(first) || /^[<>]\(/.test(first)) return `it runs a command named by ${first}`
    if (RUNS_LATER.test(first) || (first === 'command' && !/^-[vV]$/.test(c.words[1] ?? ''))) return `it runs ${first}`
    const run = scriptOf(c)
    if (run && !((first === 'source' || first === '.') && sourced(c))) return first === 'source' || first === '.' ? `it sources ${run.word}, which could not be read whole` : `it runs ${run.word}`
  }
  // Whatever else mod-kit's reader marks unread (#3021): its words are not what runs, so a value
  // in them may reach a write no reader sees. Said after the routes above, which name theirs.
  const unread = commands.find(c => c.unread)?.unread
  if (unread) return `it runs a command ${unread}`
  for (const f of [...reading.files, ...reading.changes.filter(c => c.does !== 'folder' && c.does !== 'mode'), ...(reading.byGit ?? [])])
    if (!placed(f.path) && !temp(f.word)) return `it writes ${f.word}`
  for (const u of reading.unnamed) if (!u.onlyLoads && !(u.targets && u.targets.every(placed))) return 'it runs a program whose writes are not all named'
  // Inline code is a word of the script's own text, so the shell writes what the script was handed
  // into the code itself, with no word after it (#4332).
  if (reading.runs?.some(r => !r.unknown && r.what?.startsWith('inline code'))) return 'it runs inline code, which may hold what it was handed'
  // A run handed no word (#4332: a sourced file, already judged above by `sourced`, or a module or
  // tool with nothing after it) hands the script none of its words. One whose words are not given is
  // read as handing them on.
  if (reading.runs?.some(r => !r.unknown && (r.args === undefined || r.args.length > 0))) return 'it hands another script its words'
  return undefined
}

/** A run as mod-kit's write reader gives it, as handedToUnknown reads it (#3416). */
export type HandedRun = { script: string; what: string; unknown?: true; why?: string; remedy?: string; args: readonly { word: string; path?: string; unexpanded?: boolean }[] }

/**
 * Each file a shell script's own text hands a program mod-kit's write reader does not know (#3416),
 * from `runs`, the reader's runs over that text: every run it marks `unknown` (#3323: a program on
 * none of its lists, or a form of one that only reads which writes a file or runs a program), with
 * each word it is handed that spells a path. Each is judged as a write of that file, as the same
 * line typed whole is; before, a script's text was read only for the files its commands write by
 * the reader's own tables, so `bash fmt.sh`, fmt.sh holding `prettier --write app/page.tsx`, ran
 * unasked. `program` is the program as written, and `why` and `remedy` are the reader's own words
 * for the run, the same in every guard. The rule is the reader's, asked here and never kept here:
 * the list of programs that only read applies in a script's text as it does on a command line.
 * A word the reader cannot place is not handed on by it (a variable the script never sets to one
 * value, what the script itself was handed, a pattern, a command's output), so none is given here;
 * argumentUnreached says what that leaves open. A script file, a module and a tool run through
 * npx are runs of another kind, read by the rules that were there before.
 * `unexpanded` is the reader's own mark on the word, kept since #3602: every `$` and backtick in
 * it is one the shell hands on as written, so the caller reads it as the name it spells
 * (patternMayBeLook's `asWritten`). It was dropped here before, so a `$(` in such a word was read
 * as a command substitution. Only the reader's own `true` is the mark (#3620): anything else in its
 * place is no mark, so a reading that cannot say the word is handed on as written leaves it judged
 * as one the shell may fill in.
 */
export const handedToUnknown = (runs: readonly HandedRun[] | undefined): { word: string; path: string; program: string; why: string; remedy: string; unexpanded?: true }[] =>
  (runs ?? [])
    .filter(r => r.unknown)
    .flatMap(r =>
      r.args.flatMap(a =>
        a.path === undefined ? [] : [{ word: a.word, path: a.path, program: r.script, why: r.why ?? `${r.script} is ${r.what}`, remedy: r.remedy ?? '', ...(a.unexpanded === true ? { unexpanded: true as const } : {}) }],
      ),
    )

/** What withoutOwnCalls asks of mod-kit's readers, and of the files a script reads in (#3416). */
export type OwnCallIo = {
  /** mod-kit's pipeline over a text, in the script's folder; with `assignments`, a bare assignment is a command too. */
  pipeline: (text: string, assignments?: boolean) => Promise<readonly RunCommand[]>
  /** mod-kit's write reader over a text, in the script's folder. */
  writes: (text: string) => Promise<Record<string, unknown> & { runs?: readonly HandedRun[] }>
  /**
   * The file a `source` or `.` command reads in (readInFile), or undefined where the guard cannot
   * say which file that is or did not read it. `beside` is the name after the variable, where the
   * command spells the file `$V/name` and the script's own commands surely set V to its own folder.
   */
  sourced?: (c: RunCommand, beside?: string) => Promise<ReadIn | undefined>
}

/** A file a script reads in, as the guard read it for this call (#3416), with its commands where the guard has them already. */
export type ReadIn = { path: string; text: string; commands?: readonly RunCommand[] }

/**
 * The file one `source` or `.` command of a script reads in, read from the disk now (#3416, Dan
 * 2026-11-22: "Read the files a suite reads in (Recommended)"), or undefined, and then whatever
 * asked is judged as it was before. Nothing is trusted for being read in: withoutOwnCalls checks
 * the file as it checks the script's own text.
 *
 * Which file it is must be certain: a word with no expansion, `~`, `$HOME`, `$PWD` or a variable the
 * script sets to a literal (scriptPath, with no file of its own, so mod-kit's reading of an own
 * folder from the text alone is not used here), or `beside`, the name withoutOwnCalls found under a
 * variable the script's commands surely set to its own folder, and then only where the command runs
 * in the folder the script started in (a cd before the assignment moves what a relative name of the
 * script is read from). A variable set from a command, an argument, a pattern and a name holding
 * another value give none.
 *
 * The file must lie in the folder the script file is in, or below it. That is the one bound that
 * needs nothing looked up: a suite and the library beside it are one piece of work in one checkout,
 * and where a repository starts would have to be found on the disk, wrongly for a checkout inside
 * another. A file in the home folder, a temporary folder or another checkout is not read.
 *
 * What the guard reads is the file as it is now, before the command runs, as the script itself is
 * read. `written` is every path the command, or a script it runs, writes, removes or changes by a
 * name the reader places: a file so written, or under a folder so written, may not be what the
 * script reads in, and is not read. A file that is not there, is a link or no ordinary file, is
 * larger than SCRIPT_MAX or cannot be opened is not read either: that is no failure to report, the
 * call it would have cleared is held.
 */
export const readInFile = async (
  io: { stat: (path: string) => Promise<{ kind: string; size?: number; isLink?: boolean } | undefined>; read: ScriptIo['read'] },
  c: RunCommand,
  beside: string | undefined,
  script: { path: string; text: string; folder: string | undefined },
  home: string,
  known: (path: string) => ReadIn | undefined,
  written: readonly (string | undefined)[],
): Promise<ReadIn | undefined> => {
  const folder = c.folder === null || c.folder === undefined || c.folder === UNPLACED || c.folder.startsWith(`${UNPLACED}/`) ? undefined : c.folder
  const own = script.path.slice(0, script.path.lastIndexOf('/'))
  const path = beside === undefined ? scriptPath(c.words[1] ?? '', script.text, folder, home) : folder !== undefined && folder === script.folder ? resolvePath(`${own}/${beside}`, '/', home) : undefined
  if (path === undefined || !own || !path.startsWith(`${own}/`)) return undefined
  if (written.some(w => w !== undefined && w !== '' && (w === path || path.startsWith(`${w}/`)))) return undefined
  try {
    // A link beside the script may point outside its folder, so one is not read.
    const kind = await io.stat(path)
    if (!kind || kind.kind !== 'file' || kind.isLink || (kind.size ?? 0) > SCRIPT_MAX) return undefined
    const had = known(path)
    if (had) return had
    return { path, text: await io.read(path) }
  } catch {
    return undefined
  }
}

// Names this reading writes into a text it hands mod-kit, which no script holds: a text that holds
// them is not read here at all.
const OWN_MARK = 'zz3416'
const OWN_OUTER = `${OWN_MARK}outer`
const OWN_FEED = `${OWN_MARK}feed`
const OWN_PROBE = `${OWN_MARK}probe`
// The command a probe writes just before its brace, which says what group that brace closes, and
// one whole probe as it stands inside a word of a text that holds it as text (#3461).
const OWN_BEFORE = `${OWN_MARK}before`
const OWN_BEFORED = new RegExp(`^${OWN_BEFORE}(\\d+)$`)
const OWN_WRITTEN = new RegExp(`\\n${OWN_BEFORE}\\d+\\n\\}\\n${OWN_PROBE}\\d+\\n${OWN_FEED}\\d+ \\| \\{\\n`, 'g')
const OWN_NONE = `\${${OWN_MARK}none}`
const OWN_NAME = /^[A-Za-z_][A-Za-z0-9_]*$/
const OWN_DEPTH = 3
// A body longer than this, or with more closing braces before its own than this, is not looked for.
const OWN_BODY_MAX = 20_000
const OWN_TRIES = 64
// Every place a text types a function's definition with its opening brace: `name() {`,
// `function name {`, `function name() {`, the brace on that line or the next.
const OWN_TYPED = /(?<![^\n;&|(){}])[ \t]*(?:function[ \t]+([A-Za-z_][A-Za-z0-9_]*)[ \t]*(?:\(\))?|([A-Za-z_][A-Za-z0-9_]*)\(\))[ \t]*\n?[ \t]*\{/g
// What may follow the brace closing a body on its line: nothing, a comment, or a `;` ending the
// command. A redirect there is applied at every call with the call's words (`run() { true; } > "$1"`
// empties the file it is handed), and `&` or `|` defines the function in a subshell only.
const OWN_TAIL = /[ \t]*(?:\n|#|;(?![;&|])|$)/y
// A line that the next one carries on: it ends in `&&`, `||`, `|` or a backslash, a comment after or not.
const OWN_CARRIES = /(?:&&|\|\||\||\\)\s*(?:#.*)?$/

/**
 * How many characters of text one reading of a script's own calls may hand mod-kit's readers
 * (#3416): eight times the script, and 200,000 more. The readers cost about a millisecond a thousand
 * characters on a loaded Mac, and this reading runs in a hook before the command does. What it costs
 * grows two ways, the definitions looked for and the calls times the body each is read as, and
 * nothing else bounds the second. Past the limit every run not yet read is given back as it was.
 */
export const ownBudget = (text: string): number => 200_000 + 8 * text.length
const OWN_OVER = Symbol('over the limit of ownBudget')

// Whether the text before `at`, where a definition is typed, ends a command, so the definition is a
// command of its own: the start of the text, a `;`, or a line break where the last line before it
// that is neither blank nor a comment does not carry on (OWN_CARRIES). `x && run() { true; }` and
// `x &&`, a line break, `run() { true; }` define the function only where x succeeds. Where that
// last line is one word a heredoc before it ends on, the line judged is the one that opened the
// heredoc: `cat <<EOF &&` carries on past its body.
const endsCommand = (text: string, at: number): boolean => {
  if (at === 0) return true
  if (text[at - 1] === ';') return text[at - 2] !== ';'
  if (text[at - 1] !== '\n') return false
  for (let end = at - 1; ; ) {
    if (end <= 0) return true
    const start = text.lastIndexOf('\n', end - 1) + 1
    const line = text.slice(start, end).trim()
    if (line !== '' && !line.startsWith('#')) {
      if (OWN_CARRIES.test(line)) return false
      if (/\s/.test(line)) return true
      const opened = text.slice(0, start).lastIndexOf(`<<`) < 0 ? [] : [...text.slice(0, start).matchAll(new RegExp(`<<-?[ \\t]*["'\\\\]?${line.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')}(?![A-Za-z0-9_])`, 'g'))]
      const last = opened[opened.length - 1]
      if (!last) return true
      const from = text.lastIndexOf('\n', last.index as number) + 1
      const to = text.indexOf('\n', last.index as number)
      return !OWN_CARRIES.test(text.slice(from, to < 0 ? text.length : to).trim())
    }
    end = start - 1
  }
}
// The command a command's words run, past the shell's own words for running a builtin.
const ranAt = (c: RunCommand): number => c.words.findIndex(w => w !== 'builtin' && w !== 'command')
const ranBy = (c: RunCommand): string => c.words[ranAt(c)] ?? ''
// A command the shell itself runs: one behind `timeout`, `env`, `command`, a new shell, `xargs` or
// `find` is a program of that name, which knows nothing of the script's functions.
const plainCall = (c: RunCommand): boolean => !c.behind?.length && !c.xargs && !c.found?.length
// Any mention of what a function was handed, and the plain ones this reading can write a word in
// place of: `$1` to `$9`, `${1}`, `$@`, `$*`, `${@}`, `${*}`. `$0` and `$#` are not what it was handed.
const HANDED = /\$(?:[1-9@*]|\{[#!]?[0-9@*])/
const HANDED_PLAIN = /\$(?:[1-9@*]|\{(?:[1-9]|[@*])\})/g
const ASSIGNS = /^[A-Za-z_][A-Za-z0-9_]*(?:\[[^\]]*\])?\+?=/
// What changes the words a function was handed, runs text as commands, or changes which function a
// name runs: a body holding one is not read as its commands with the call's words in place.
const OWN_REFUSED = new Set(['shift', 'set', 'getopts', 'eval', 'source', '.', 'trap', 'alias', 'unalias', 'unset', 'function'])
// The builtins and loops that set a variable they name as a word: one of them naming a variable is
// another place that variable may get its value (the list mod-kit's ownFolderVar holds a text to).
const OWN_SETS = new Set(['export', 'declare', 'typeset', 'local', 'readonly', 'read', 'printf', 'getopts', 'mapfile', 'readarray', 'unset', 'let', 'for', 'select'])
const sameWords = (a: readonly string[] | undefined, b: readonly string[]): boolean => a !== undefined && a.length === b.length && a.every((w, i) => w === b[i])
const liveWord = (c: RunCommand, i: number): boolean => /[$`]/.test(c.words[i] ?? '') && !c.unexpanded?.[i]
const safeWord = (word: string): string => word.replace(/[^A-Za-z0-9_@%+=:,./-]/g, '_')
// A trap whose text the shell fills in (#3460): `trap "$LATER" DEBUG`, a substitution, typed text
// joined to a value, or every word from one value (`trap "$@"`, `trap $SPEC`). What it runs later
// is text nobody can read before then, as an eval's is. So it is one with a value in the word
// where its text would stand, the first after `trap` and a typed `--`, which takes in every trap
// mod-kit's pipeline marks unread (unreadOf asks the same word, and only of a trap with a signal
// after it). A trap whose word there is typed is not one: its text is read as the commands it
// runs (mod-kit's trapText), and `-`, '' or a signal's name there runs no text, whatever value
// names the signal after it.
const trapUnseen = (c: RunCommand): boolean => {
  const o = ranAt(c)
  return c.words[o] === 'trap' && liveWord(c, o + (c.words[o + 1] === '--' ? 2 : 1))
}

/**
 * Where a shell text defines the function `name`, as mod-kit's pipeline gives its commands: `braces`,
 * each command that is `name()`, `function name` or `function name()`, whose body the pipeline reads
 * as the commands after it; and `other`, how many times it is defined in a form this reading does
 * not follow (`name ()`, the name and its parentheses apart).
 */
export const ownDefinitions = (commands: readonly RunCommand[], name: string): { braces: number[]; other: number } => {
  const braces: number[] = []
  let other = 0
  commands.forEach((c, i) => {
    const w = c.words
    if (sameWords(w, [`${name}()`]) || sameWords(w, ['function', name]) || sameWords(w, ['function', `${name}()`])) braces.push(i)
    else if (sameWords(w, [name]) && sameWords(commands[i + 1]?.words, ['(']) && sameWords(commands[i + 2]?.words, [')'])) other++
  })
  return { braces, other }
}

/**
 * A function's body with each word of one call written in place of `$1`, `$2`, `$@` and `$*`
 * (#3416), or undefined where it holds a heredoc, whose text this reading does not follow. `values`
 * are the call's words after the function's name, each made of characters the shell reads the same
 * inside double quotes and outside them, so a word is written in as it stands wherever the body
 * names it; text in single quotes and comments are left as written. Which quotes hold a character
 * is read simply here, so the caller reads the result with mod-kit's pipeline and refuses any word
 * still naming what the function was handed.
 */
export const calledWith = (body: string, values: readonly string[]): string | undefined => {
  let out = ''
  let quote: '"' | "'" | undefined
  for (let i = 0; i < body.length; i++) {
    const c = body[i] as string
    if (quote === "'") {
      out += c
      if (c === "'") quote = undefined
    } else if (c === '\\') {
      out += c + (body[i + 1] ?? '')
      i++
    } else if (c === "'" && !quote) {
      quote = "'"
      out += c
    } else if (c === '"') {
      quote = quote ? undefined : '"'
      out += c
    } else if (c === '#' && !quote && (i === 0 || /[\s;&|(]/.test(body[i - 1] as string))) {
      const end = body.indexOf('\n', i)
      out += body.slice(i, end < 0 ? body.length : end)
      i = (end < 0 ? body.length : end) - 1
    } else if (c === '<' && !quote && body[i + 1] === '<' && body[i + 2] !== '<' && body[i - 1] !== '<') {
      return undefined
    } else {
      const m = c === '$' ? /^\$(?:([1-9])|\{([1-9])\}|[@*]|\{[@*]\})/.exec(body.slice(i, i + 4)) : null
      if (!m) {
        out += c
        continue
      }
      const n = m[1] ?? m[2]
      out += n ? (values[Number(n) - 1] ?? OWN_NONE) : values.join(' ')
      i += m[0].length - 1
    }
  }
  return out
}

// Why a function's body is not read with a call's words in place (#3416), from mod-kit's pipeline
// over it with bare assignments given as commands; undefined where it can be.
const ownBodyRefused = (body: readonly RunCommand[]): string | undefined => {
  for (const c of body) {
    const first = c.words[0] ?? ''
    if (/\(\)$/.test(first) || OWN_REFUSED.has(first) || OWN_REFUSED.has(ranBy(c))) return `it runs ${first}`
    const live = [...c.words.filter((_, i) => liveWord(c, i)), ...(c.env ?? [])].filter(w => HANDED.test(w))
    if (live.some(w => HANDED.test(w.replace(HANDED_PLAIN, '')))) return 'it names what it was handed in a form that is not written out'
    if (live.some(w => ASSIGNS.test(w))) return 'it keeps what it was handed in a variable'
    if ((first === 'for' || first === 'select') && (c.words[2] !== 'in' || live.length)) return 'it loops over what it was handed'
  }
  return undefined
}

// A group's commands as mod-kit's pipeline reads them, where `inner` is one whole group: read as the
// body of a group fed by a pipe, itself inside a group fed by another, the first command after the
// brace that closes it is fed by the outer pipe. 'open' where the text leaves a group, a quote or a
// case open (that command is still fed by the inner pipe, or is no command at all), and 'over' where
// it closes a group it did not open: the command after is fed by nothing, or one inside the text is
// fed by the outer pipe. A longer text from the same start is then 'over' too.
const wholeGroup = async (io: OwnCallIo, inner: string): Promise<readonly RunCommand[] | 'open' | 'over'> => {
  const cmds = await io.pipeline(`${OWN_OUTER} | {\n${OWN_FEED} | {\n${inner}\n}\n${OWN_PROBE}`)
  const last = cmds[cmds.length - 1]
  if (cmds.length < 4 || !sameWords(cmds[0]?.words, [OWN_OUTER]) || !sameWords(cmds[1]?.words, [OWN_FEED]) || !last || !sameWords(last.words, [OWN_PROBE])) return 'open'
  if (!last.pipedFrom?.length) return 'over'
  if (!sameWords(last.pipedFrom, [OWN_OUTER])) return 'open'
  const body = cmds.slice(2, -2)
  return sameWords(cmds[cmds.length - 2]?.words, ['}']) && !body.some(c => sameWords(c.pipedFrom, [OWN_OUTER])) ? body : 'over'
}

/**
 * A shell script's runs without the files a call hands a function the script's own text defines,
 * where that function's body hands them to nothing the reader judges (#3416, Dan 2026-11-22: "Build
 * the exemption (Recommended)", leaving out a function the script itself defines so it is not read
 * as an unknown program). Before, every such call was a run of a program the reader does not know:
 * all 31 newly judged calls in the count for #3416 were a test suite calling its own helper.
 *
 * The function's name is never what is trusted. A call is read as the function's own commands with
 * the call's words written in place of `$1`, `$2`, `$@` and `$*` (calledWith), and mod-kit's readers
 * read that text as they read any other: a file of the call's is left out only where nothing in
 * their reading names it. So `run() { prettier --write "$@"; }; run app/page.tsx` is still a write
 * of app/page.tsx, as that line typed whole is. A call the function's body passes to another
 * function of the script is followed the same way, OWN_DEPTH deep.
 *
 * A file the script reads in (`. lib.sh`, `source "$DIR/lib.sh"`) is read from the disk and checked
 * as the script's own text is (Dan, 2026-11-22: "Read the files a suite reads in (Recommended)";
 * readInFile says which files, and `beside` below which `$DIR`). So a file read in after a
 * definition no longer leaves that helper's calls judged where it leaves the name alone, and a
 * helper the script does not define is looked for in the files it reads in: found where exactly one
 * `source` or `.` command reads in a file defining it, that command standing at the top of the
 * script as a command of its own with no words after the file, and the file defining it exactly once
 * at its own top, by the one reading and the same checks as a definition in the script (bodyOf). Its
 * calls count from that command on. A file read in is followed one file deep and no deeper.
 *
 * Everything this cannot tell is judged as before, as a run of a program the reader does not know:
 * - any name not defined exactly once, as `name() {` or `function name {` at the top of the text
 *   that holds it (in no branch, loop, group, case, subshell, substitution or function), as a
 *   command of its own (after no `&&`, `||` or `|`, which define it only sometimes or in a
 *   subshell), before every call; one the script unsets, or a script holding an alias; a name the
 *   script and a file it reads in both define, or two such files, in a function's body as much as
 *   at the top (a function that would define the name again once it is called);
 * - any name in a text whose reading for what stands at the top does not give back the commands
 *   the text gives read plain (#3461, `probe`, where the places a probe is written are listed): a
 *   probe written there changed how the text is read, so nothing in it is taken for the top;
 * - text that may run after the definition and that this reading cannot follow, wherever it is
 *   typed, since a function typed above the definition can be called below it: an eval anywhere in
 *   the script; a trap whose text the shell fills in (trapUnseen, #3460), anywhere in the script or
 *   in a file the guard read, on any signal, since which signals fire and when is not followed (a
 *   typed trap's text is read as the commands it runs, so it holds only where they do); a file the
 *   guard read, before the definition or after, that holds an eval, an
 *   alias, an unset or a file it reads in itself; a file the guard did not read, unless it is read
 *   in above the definition at the top of the script as a command of its own, where it has ended
 *   before the definition. NOT told: a function such a file defined under another name, called
 *   below the definition, could define the name again (docs/mods-design.md, "What may run after
 *   the definition", says what closing that was measured to cost);
 * - a helper from a file read in only sometimes (in a branch, a loop, a function, a subshell, after
 *   `&&`, in a pipe), read in twice, read in with words of its own, or from a file that may leave
 *   (`return`, `exit`) before the definition, or that holds an eval, an alias, an unset, a file it
 *   reads in itself or a trap whose text the shell fills in;
 * - a file read in by a path the guard cannot work out, from outside the script's folder, or one
 *   the command or a script it runs writes (readInFile);
 * - a call behind a program that runs its words (`timeout 5 run f`, `env`, `command`, `xargs`,
 *   `find -exec`, `bash -c`): that runs the program of that name, never the function. One such
 *   call, or one before the definition, among others with the same words holds them all;
 * - a body that is no `{ }` group this reading can find the end of, or is followed on its line by
 *   anything but a comment or a `;` (a redirect there is applied with each call's words), or holds a
 *   heredoc, a function, or shift, set, getopts, eval, source, trap, alias or unset;
 * - a body that keeps what it was handed in a variable (`local f="$1"`, `for f in "$@"`), names it
 *   in any other form (`${1:-x}`, `${@:2}`), runs it as a command, or hands it to a command the
 *   reader marks unread or one that runs its words later (RUNS_LATER);
 * - a word that joins what was handed to another value (`"$ROOT/$1"`), where the joined name has
 *   the shape of a file the guard holds.
 * `worth` says which paths the caller would hold: a run handing none of them is given back as it is.
 * What a body passes on through a pipe or standard input is not followed, as it is not in a line
 * typed whole. Not followed either: a command whose name is itself a variable, which could unset
 * or define a function where its value is `unset` or `eval`.
 *
 * What it costs is bounded (ownBudget): the definitions are placed by one reading of the script
 * for them all, each body by a few readings of its own text, and each call by two of the body. A
 * file read in is read from the disk once however many commands read it in, and its text counts
 * against the same limit, as each reading of it does: past the limit no more is read from the disk.
 */
export const withoutOwnCalls = async (given: OwnCallIo, text: string, commands: readonly RunCommand[], runs: readonly HandedRun[] | undefined, worth: (path: string) => boolean): Promise<HandedRun[]> => {
  type Own = { body: string; end: number }
  // Every text handed to a reader is counted against ownBudget, and past it nothing more is read.
  const budget = ownBudget(text)
  let spent = 0
  const charge = (t: string): void => {
    if (spent > budget) throw OWN_OVER
    spent += t.length
  }
  const io: OwnCallIo = {
    pipeline: async (t, assignments) => {
      charge(t)
      return given.pipeline(t, assignments)
    },
    writes: async t => {
      charge(t)
      return given.writes(t)
    },
  }
  // A text this reading looks for definitions in: the script's own, or a file it reads in. `typed`
  // is every definition the text types; a text holding OWN_MARK is not read at all.
  type Placed = { cmds: readonly RunCommand[]; starts: Map<number, number>; defs: number[]; reads: { i: number; at: number }[] }
  type Unit = { text: string; commands: readonly RunCommand[]; marked: boolean; typed: { name: string; at: number; brace: number }[]; placed?: Promise<Placed>; tops?: Promise<Set<number>> }
  const unitOf = (t: string, cmds: readonly RunCommand[]): Unit => {
    const marked = t.includes(OWN_MARK)
    return { text: t, commands: cmds, marked, typed: marked ? [] : [...t.matchAll(OWN_TYPED)].map(m => ({ name: (m[1] ?? m[2]) as string, at: m.index as number, brace: (m.index as number) + m[0].length - 1 })) }
  }
  const script = unitOf(text, commands)
  const marked = script.marked
  // Each command by the word it starts with, so a name's calls are not looked for through them all.
  const startsWith = new Map<string, number[]>()
  commands.forEach((c, k) => {
    const first = c.words[0] ?? ''
    const at = startsWith.get(first)
    if (at) at.push(k)
    else startsWith.set(first, [k])
  })
  // The commands, by their place, that call `r`'s program with every file `r` hands it. Looked up
  // by the word of the run's fewest commands hold, so a helper called three thousand times is not
  // read through three thousand times for each of its runs.
  const holding = new Map<string, Map<string, number[]>>()
  const callsOf = (r: HandedRun): number[] => {
    const all = startsWith.get(r.script) ?? []
    let byWord = holding.get(r.script)
    if (!byWord) {
      byWord = new Map()
      for (const k of all)
        for (const w of new Set((commands[k] as RunCommand).words.slice(1))) {
          const at = byWord.get(w)
          if (at) at.push(k)
          else byWord.set(w, [k])
        }
      holding.set(r.script, byWord)
    }
    let least = all
    for (const a of r.args) {
      const at = byWord.get(a.word) ?? []
      if (at.length < least.length) least = at
    }
    return least.filter(k => r.args.every(a => (commands[k] as RunCommand).words.slice(1).includes(a.word)))
  }
  // Every definition the text types, and which of them stand at the top of the script (in no
  // branch, loop, group, subshell, case, function, substitution, quote or heredoc), asked of mod-kit's
  // pipeline once for them all (#3416: asked once a function over the text before it, a 6,370 line
  // suite took 6.4 to 7.4 seconds). The script is read as a group fed by a pipe inside a group fed by another,
  // and where each definition is typed that inner group is closed, a numbered probe written, and a
  // new one opened. Each insert closes one group and opens one, so how deep every later command
  // stands is unchanged, and a probe is fed by the outer pipe only where its definition stood in no
  // group at all: inside one, the brace written in closes that one, and the probe is still fed by
  // an inner pipe; in a substitution it is fed by nothing; in a quote or a heredoc it is no command.
  // `probe` is that reading for any places in a text: for each place that stands in no group, where
  // among the commands it gives the first command typed there is, and the pipe that feeds it.
  //
  // Where a probe is written, and why it changes nothing else there (#3461). The patterns that find
  // the places read the text alone, so a place is any of these, and the probe is inert in each:
  // - the start of a command, in a group of any kind or in none (a branch, a loop, a function, a
  //   case's clause, a subshell, a substitution): the brace written in closes the group the place
  //   stands in, and the one opened after it is closed by that group's own end, so the text's
  //   commands are the same and each later one stands as deep as it did;
  // - inside a quote, a heredoc's body or a case's pattern: what is written in is text there, no
  //   command, and the commands are the ones the text gives without it;
  // - after a `#` that may start a comment: not probed at all (maybeComment).
  // Anywhere else a probe is not inert, and no pattern tells those places from these: it ends a
  // heredoc that ends on `}`, starts a heredoc's body early on the line that opens it, and makes a
  // command of the words after a separator a backslash escapes or a line a backslash carries on.
  // So the reading is checked rather than the place, and gives up, with no place at the top,
  // unless both hold:
  // - its commands are the ones `plain` holds, the same text read with nothing written in, with
  //   each probe's own four commands whole between them and nothing else added, lost or changed
  //   (a word holding a probe as text, in a quote, is compared without it);
  // - a place is at the top only where the command written just before its brace is fed by the
  //   pipe this reading opened after the last place at the top, so the group that brace closes is
  //   that one. A closing word the reader takes for the end of a group the text never opened
  //   (`x=${y%;}`, a `fi` or `}` among the words of an array or of `[[ ]]`, loose text after an
  //   `exit`) closes this reading's own group instead, and below it a place inside a function
  //   would stand exactly where the top did.
  const probe = async (t: string, places: readonly number[], plain: readonly RunCommand[], assignments = false): Promise<{ cmds: readonly RunCommand[]; starts: Map<number, number> }> => {
    let probed = `${OWN_OUTER} | {\n${OWN_FEED}0 | {\n`
    let from = 0
    places.forEach((at, i) => {
      probed += `${t.slice(from, at)}\n${OWN_BEFORE}${i}\n}\n${OWN_PROBE}${i}\n${OWN_FEED}${i + 1} | {\n`
      from = at
    })
    const cmds = await io.pipeline(probed + t.slice(from), assignments)
    const gaveUp = { cmds, starts: new Map<number, number>() }
    if (!sameWords(cmds[0]?.words, [OWN_OUTER]) || !sameWords(cmds[1]?.words, [`${OWN_FEED}0`]) || !sameWords(cmds[1]?.pipedFrom, [OWN_OUTER])) return gaveUp
    const seen = new Map<number, number>()
    const starts = new Map<number, number>()
    // The feed whose group stands open at the top, and how many of the text's own commands are passed.
    let open = 0
    let own = 0
    for (let k = 2; k < cmds.length; ) {
      const c = cmds[k] as RunCommand
      const m = c.words.length === 1 ? OWN_BEFORED.exec(c.words[0] as string) : null
      if (!m) {
        // One of the text's own commands: the next one `plain` holds, word for word.
        if (
          !sameWords(
            plain[own]?.words,
            c.words.map(w => (w.includes(OWN_MARK) ? w.replace(OWN_WRITTEN, '') : w)),
          )
        )
          return gaveUp
        own++
        k++
        continue
      }
      // A probe: the command before the brace, the brace, the probe, then the pipe opened after it,
      // and what is typed at the place as the first command that pipe feeds.
      const i = Number(m[1])
      const [brace, mark, feed] = [cmds[k + 1], cmds[k + 2], cmds[k + 3]]
      if (i >= places.length || !sameWords(brace?.words, ['}']) || !sameWords(mark?.words, [`${OWN_PROBE}${i}`]) || !sameWords(feed?.words, [`${OWN_FEED}${i + 1}`])) return gaveUp
      seen.set(i, (seen.get(i) ?? 0) + 1)
      if (sameWords(c.pipedFrom, [`${OWN_FEED}${open}`]) && sameWords(mark?.pipedFrom, [OWN_OUTER]) && sameWords(feed?.pipedFrom, [OWN_OUTER])) {
        starts.set(i, k + 4)
        open = i + 1
      }
      k += 4
    }
    if (own !== plain.length) return gaveUp
    for (const [i, n] of seen) if (n !== 1) starts.delete(i)
    return { cmds, starts }
  }
  const fedBy = (i: number): string[] => [`${OWN_FEED}${i + 1}`]
  // A place typed after a `#` that may start a comment on its line is not probed by any reading
  // here, and so is never at the top: a probe written into a comment ends the comment, the rest of
  // the line is read as commands, and a `}` there closes a group the text never closed, after
  // which what stands in a function reads as standing at the top.
  const maybeComment = (t: string, at: number): boolean => /(?:^|[\s;&|()<>])#/.test(t.slice(t.lastIndexOf('\n', at - 1) + 1, at))
  // The one reading of a text that places what it types: every definition, and in the script every
  // `source` or `.` command too (readAtTop), which asked in a reading of its own cost the whole
  // script once more. `defs` is each definition's place among the probes, in the order typed, and
  // `reads` each such command's, with where in the text it is typed.
  const placed = (u: Unit): Promise<Placed> => {
    u.placed ??= (async () => {
      const typed = u.typed.map((t, def) => ({ at: t.at, def }))
      const taken = new Set(typed.map(t => t.at))
      const read = u !== script || marked ? [] : [...text.matchAll(/(?<![^\n;&|(){}])[ \t]*(?:\.|source)[ \t]/g)].map(m => ({ at: m.index as number, def: -1 })).filter(r => !taken.has(r.at))
      const all = [...typed, ...read].filter(p => !maybeComment(u.text, p.at)).sort((a, b) => a.at - b.at)
      const { cmds, starts } = await probe(
        u.text,
        all.map(p => p.at),
        u.commands,
      )
      const defs: number[] = []
      const reads: { i: number; at: number }[] = []
      all.forEach((p, i) => {
        if (p.def < 0) reads.push({ i, at: p.at })
        else defs[p.def] = i
      })
      return { cmds, starts, defs, reads }
    })()
    return u.placed
  }
  const atTop = (u: Unit): Promise<Set<number>> => {
    u.tops ??= (async () => {
      const { cmds, starts, defs } = await placed(u)
      const top = new Set<number>()
      defs.forEach((i, d) => {
        const k = starts.get(i)
        const def = k === undefined ? undefined : cmds[k]
        if (def && ownDefinitions([def], (u.typed[d] as { name: string }).name).braces.length === 1 && sameWords(def.pipedFrom, fedBy(i))) top.add(d)
      })
      return top
    })()
    return u.tops
  }
  // The variables the script's own commands surely set to the folder the script file is in, each
  // with the place, among the commands read with bare assignments, of the one command that sets it:
  // a command of one word, `V=` and mod-kit's own folder idiom alone (withoutOwnFolder), expanded,
  // typed once at the top of the script as a command of its own. Nothing else may set V: no other
  // assignment in any command (a function's body and a command's own environment included), no
  // builtin or loop naming it, no `${V:=x}`. Text the script only holds (a fixture it writes, a
  // heredoc) is no command, which is what a reading of the text alone cannot tell (mod-kit's
  // ownFolderVar, which the Slack gate's suite fails on its own fixtures).
  let assigned: Promise<readonly RunCommand[]> | undefined
  const folders = new Map<string, Promise<number | undefined>>()
  const ownFolder = (v: string): Promise<number | undefined> => {
    let known = folders.get(v)
    if (!known) {
      known = (async () => {
        if (marked) return undefined
        const cmds = await (assigned ??= io.pipeline(text, true))
        const sets = new RegExp(`^${v}(?:\\[[^\\]]*\\])?\\+?=`)
        const defaults = new RegExp(`\\$\\{${v}:?=`)
        // An arithmetic command or expansion naming it may set it too; that is read from the text.
        if (new RegExp(`\\(\\([^)]*(?<![A-Za-z0-9_])${v}(?![A-Za-z0-9_])`).test(text)) return undefined
        // What sets it: a command of assignments alone, a command's own environment, a builtin or
        // loop naming it, a default expansion. `V=x` as a word handed to any other command is text,
        // and so it is to printf, which sets only a variable it is handed by name (`printf -v V`).
        const setters = cmds.flatMap((c, i) =>
          c.words.some(w => defaults.test(w)) ||
          (c.env ?? []).some(w => sets.test(w)) ||
          (c.words.every(w => ASSIGNS.test(w)) && c.words.some(w => sets.test(w))) ||
          (OWN_SETS.has(ranBy(c)) && c.words.some(w => w === v || (ranBy(c) !== 'printf' && sets.test(w))))
            ? [i]
            : [],
        )
        const a = setters.length === 1 ? cmds[setters[0] as number] : undefined
        if (!a || a.words.length !== 1 || a.env?.length || !liveWord(a, 0) || a.pipedFrom !== undefined || withoutOwnFolder(a.words[0] as string) !== `${v}=/own-folder`) return undefined
        const places = [...text.matchAll(new RegExp(`(?<![^\\n;&|(){}])[ \\t]*${v}=`, 'g'))].map(m => m.index as number).filter(at => !maybeComment(text, at))
        if (!places.length || places.length > OWN_TRIES) return undefined
        const { cmds: read, starts } = await probe(text, places, cmds, true)
        let tops = 0
        for (const [i, k] of starts) {
          // The commands of the idiom's own substitution come first, fed by no pipe, as the
          // assignment is, which reads nothing; a command a pipe feeds, or another assignment,
          // before it means the assignment found is not the one typed at this place.
          // The value is typed in double quotes or bare: in single quotes it is the idiom's text,
          // which the pipeline gives as the same word.
          const rest = read.slice(k)
          const n = rest.findIndex(c => c.words.length === 1 && sets.test(c.words[0] as string))
          const quote = text[text.indexOf('=', places[i] as number) + 1]
          if (n >= 0 && (quote === '"' || quote === '$') && sameWords(rest[n]?.words, a.words) && !rest.slice(0, n).some(c => c.pipedFrom !== undefined || (c.words.length === 1 && ASSIGNS.test(c.words[0] as string))) && endsCommand(text, places[i] as number)) tops++
        }
        return tops === 1 ? setters[0] : undefined
      })()
      folders.set(v, known)
    }
    return known
  }
  // The name a `source` or `.` command spells under a variable that is surely the script's own
  // folder (`. "$DIR/lib/x.sh"` gives lib/x.sh), where every command with those words comes after
  // the one that sets the variable; undefined for any other word, and for a name holding another
  // value, a pattern or a backtick.
  const beside = async (c: RunCommand): Promise<string | undefined> => {
    const m = /^\$(?:\{([A-Za-z_]\w*)\}|([A-Za-z_]\w*))\/([^$`*?[\]{}~\\]+)$/.exec(c.words[1] ?? '')
    if (!m || !liveWord(c, 1)) return undefined
    const set = await ownFolder((m[1] ?? m[2]) as string)
    if (set === undefined) return undefined
    const cmds = await (assigned as Promise<readonly RunCommand[]>)
    const at = cmds.flatMap((x, i) => (sameWords(x.words, c.words) ? [i] : []))
    if (!at.length || !at.every(i => i > set)) return undefined
    // Between the assignment and the last such command nothing may run text as commands or read
    // in any other file, either of which could set the variable again where this reading cannot see.
    const between = cmds.slice(set + 1, at[at.length - 1] as number)
    if (between.some(x => ranBy(x) === 'eval' || ((ranBy(x) === 'source' || ranBy(x) === '.') && !sameWords(x.words, c.words)))) return undefined
    return m[3]
  }
  // Whether a file's text may set the variable `v`: it spells the name anywhere but in `$v` or
  // `${v}`, or gives it a default. Asked of every file read in under that variable: read in twice,
  // its first reading runs before the second is found, and so may have moved where that one looks.
  const maySet = (t: string, v: string): boolean => new RegExp(`(?<![A-Za-z0-9_$])(?<!\\$\\{)${v}(?![A-Za-z0-9_])|\\$\\{${v}:?=`).test(t)
  // The file a `source` or `.` command reads in, as a text to look for definitions in (readInFile,
  // through the caller), or undefined where the guard cannot say which file it is or did not read
  // it. A file is read from the disk once however many commands read it in, and its text is counted
  // against the limit as a text handed to a reader is: past the limit no more is read from the disk.
  const units = new Map<string, Promise<Unit>>()
  const asked = new Map<string, Promise<Unit | undefined>>()
  const readIn = (c: RunCommand): Promise<Unit | undefined> => {
    // Which file a command reads in is set by its words and the folder it runs in.
    const key = `${c.folder ?? ''}\n${c.words.join('\n')}`
    let got = asked.get(key)
    if (!got) {
      got = (async () => {
        if (!given.sourced || c.words[0] !== ranBy(c)) return undefined
        const under = await beside(c)
        charge('')
        const file = await given.sourced(c, under)
        if (!file) return undefined
        if (under !== undefined && maySet(file.text, (/^\$\{?([A-Za-z_]\w*)/.exec(c.words[1] ?? '') as RegExpExecArray)[1] as string)) return undefined
        let unit = units.get(file.path)
        if (!unit) {
          unit = (async () => {
            charge(file.text)
            return unitOf(file.text, file.commands ?? (await io.pipeline(file.text)))
          })()
          units.set(file.path, unit)
        }
        return unit
      })()
      asked.set(key, got)
    }
    return got
  }
  // Each `source` or `.` command that stands at the top of the script as a command of its own, by
  // its words: read in whenever the script runs, where one in a branch, a loop, a function, a
  // subshell or after `&&` is read in only sometimes, or into a shell that ends.
  let topReads: Promise<string[]> | undefined
  const readAtTop = async (c: RunCommand): Promise<boolean> => {
    topReads ??= (async () => {
      const { cmds, starts, reads } = await placed(script)
      const out: string[] = []
      const readsIn = (c: RunCommand | undefined): boolean => c?.words[0] === '.' || c?.words[0] === 'source'
      for (const { i, at } of reads) {
        const k = starts.get(i)
        if (k === undefined) continue
        // The commands of a substitution in the file's own name (`. "$(cd "$(dirname "$0")" && pwd)/lib.sh"`)
        // are given before the command, fed by nothing: the first command the place's pipe feeds
        // is the one typed there.
        let j = k
        while (cmds[j] && !readsIn(cmds[j]) && !sameWords(cmds[j]?.pipedFrom, fedBy(i))) j++
        const read = cmds[j]
        if (read && readsIn(read) && sameWords(read.pipedFrom, fedBy(i)) && endsCommand(text, at)) out.push(read.words.join('\n'))
      }
      return out
    })()
    const said = c.words.join('\n')
    return (await topReads).filter(w => w === said).length === commands.filter(x => sameWords(x.words, c.words)).length
  }
  const definedAgain = (cmds: readonly RunCommand[], name: string): boolean => {
    const again = ownDefinitions(cmds, name)
    return again.braces.length > 0 || again.other > 0
  }
  // What a file read in may not hold: text run as commands, now or later by a trap whose text the
  // shell fills in (#3460), a file it reads in itself (a file read in is followed one file deep,
  // and no deeper), or a change to which function a name runs.
  const rereads = (cmds: readonly RunCommand[]): boolean => cmds.some(r => ['eval', 'source', '.', 'alias', 'unset'].includes(ranBy(r)) || trapUnseen(r))
  const found = new Map<string, Promise<Own | undefined>>()
  const find = async (name: string): Promise<Own | undefined> => {
    if (!OWN_NAME.test(name) || marked) return undefined
    for (const c of commands) {
      const first = ranBy(c)
      if (first === 'alias') return undefined
      if (first === 'unset' && c.words.slice(1).some(w => w === name || /[$`*?[\]{}]/.test(w))) return undefined
      // A trap whose text the shell fills in holds every helper's calls, whatever its signal and
      // wherever it is typed (#3460): which signals fire, and when, this reading does not follow.
      if (trapUnseen(c)) return undefined
    }
    // Where the name is defined, and after which of the script's commands it is: by the script's
    // own text, or, where that defines it nowhere, by the one file read in that does (Dan,
    // 2026-11-22: "Read the files a suite reads in (Recommended)"). The body is then found in that
    // text by the one reading below, and checked by the same checks, whichever text holds it.
    let from: { unit: Unit; d: number } | undefined
    let after: number | undefined
    if (definedAgain(commands, name)) {
      const d = definedOnce(script, name)
      if (d === undefined) return undefined
      from = { unit: script, d }
      after = d
    } else {
      const reads: { at: number; c: RunCommand; unit: Unit }[] = []
      for (const [i, c] of commands.entries()) {
        const first = ranBy(c)
        if (first !== 'source' && first !== '.') continue
        const unit = await readIn(c)
        if (unit && definedAgain(unit.commands, name)) reads.push({ at: i, c, unit })
      }
      // One command reads it in, with no words of its own, in no pipe and behind no program, whenever
      // the script runs; and the file makes the definition whenever it is read in: it holds no eval,
      // alias or unset, reads in no file itself, and does not leave before the definition.
      const r = reads.length === 1 ? reads[0] : undefined
      if (!r || r.c.words.length !== 2 || !plainCall(r.c) || r.c.pipedFrom !== undefined || !(await readAtTop(r.c))) return undefined
      const d = r.unit.marked || rereads(r.unit.commands) ? undefined : definedOnce(r.unit, name)
      if (d === undefined || r.unit.commands.slice(0, d).some(x => ['return', 'exit'].includes(ranBy(x)))) return undefined
      from = { unit: r.unit, d }
      after = r.at
    }
    for (const [i, c] of commands.entries()) {
      const first = ranBy(c)
      if (i === after) continue
      if (first === 'source' || first === '.') {
        const read = await readIn(c)
        // A file the guard read is held to the same checks wherever it is read in: a function it
        // defines before the definition can be called after it, and what that function holds then
        // runs after it. A file the guard did not read is let be only where it has surely ended
        // before the definition: read in above it, at the top of the script, as a command of its
        // own. In a function, a branch or a loop above it, it may be read in after it.
        if (read ? definedAgain(read.commands, name) || rereads(read.commands) : i > after || !(await readAtTop(c))) return undefined
        // Text run as commands holds the call wherever it is typed: in a function typed above the
        // definition it runs when that function is called, which can be after it.
      } else if (first === 'eval') return undefined
    }
    const got = await bodyOf(from.unit, name, from.d)
    return got && { body: got.body, end: from.unit === script ? got.end : after }
  }
  // Defined once, and by a command no pipe feeds: `echo x | run() { true; }` defines it in a subshell.
  const definedOnce = (u: Unit, name: string): number | undefined => {
    const defs = ownDefinitions(u.commands, name)
    const d = defs.braces[0]
    return d === undefined || defs.braces.length !== 1 || defs.other || (u.commands[d] as RunCommand).pipedFrom !== undefined ? undefined : d
  }
  // The body of the one definition of `name` a text types, `d` its place among that text's
  // commands, and the place of the brace that closes it; undefined where the body is not one this
  // reading reads with a call's words in place.
  const bodyOf = async (u: Unit, name: string, d: number): Promise<Own | undefined> => {
    const mine = u.typed.flatMap((t, i) => (t.name === name ? [i] : []))
    const t = mine.length === 1 ? u.typed[mine[0] as number] : undefined
    if (!t || !endsCommand(u.text, t.at) || !(await atTop(u)).has(mine[0] as number)) return undefined
    let tried = 0
    for (let p = t.brace + 1; p < u.text.length && p - t.brace <= OWN_BODY_MAX; p++) {
      if (u.text[p] !== '}' || !/[\s;&|()]/.test(u.text[p - 1] as string) || !/^(?:$|[\s;()|&<>])/.test(u.text.slice(p + 1, p + 2))) continue
      if (++tried > OWN_TRIES) return undefined
      const body = u.text.slice(t.brace + 1, p)
      const inner = await wholeGroup(io, body)
      // Closed already: no later brace is this body's.
      if (inner === 'over') return undefined
      // The pipeline's own reading of the text gives the same commands after the definition, then the brace.
      if (inner === 'open' || !inner.every((c, i) => sameWords(u.commands[d + 1 + i]?.words, c.words)) || !sameWords(u.commands[d + 1 + inner.length]?.words, ['}'])) continue
      OWN_TAIL.lastIndex = p + 1
      if (!OWN_TAIL.test(u.text)) return undefined
      return ownBodyRefused(await io.pipeline(body, true)) === undefined ? { body, end: d + 1 + inner.length } : undefined
    }
    return undefined
  }
  const own = (name: string): Promise<Own | undefined> => {
    const known = found.get(name)
    if (known) return known
    const made = find(name)
    found.set(name, made)
    return made
  }
  const within = (text: string, marks: readonly string[]): string[] => marks.filter(t => text.includes(t))
  // The marks of the call's files that the body, read with `values` in place, hands to something
  // the reader judges; every mark where that cannot be told.
  const kept = async (fn: Own, values: readonly string[], marks: readonly string[], call: number, depth: number): Promise<Set<string>> => {
    const all = new Set(marks)
    const written = calledWith(fn.body, values)
    if (written === undefined) return all
    const cmds = await io.pipeline(written)
    const out = new Set<string>()
    for (const c of cmds) {
      const said = c.words.join(' ')
      const first = c.words[0] ?? ''
      if (c.unread || RUNS_LATER.test(first) || first === 'command') for (const t of within(said, marks)) out.add(t)
      // What the function was handed, run as the command itself.
      for (const t of within(first, marks)) out.add(t)
      for (const [i, w] of c.words.entries()) {
        if (!liveWord(c, i)) continue
        if (HANDED.test(w)) return all
        const plain = w.replace(/\$\{[^{}]*\}|\$[A-Za-z_][A-Za-z0-9_]*|\$[?!$#-]/g, 'X')
        if (/[$`]/.test(plain) || shapeKind(plain) !== null || isModHook(plain) || isModHookTs(plain)) for (const t of within(w, marks)) out.add(t)
      }
    }
    const read = await io.writes(written)
    const inner: HandedRun[] = []
    const rest: HandedRun[] = []
    for (const r of read.runs ?? []) (r.unknown && depth < OWN_DEPTH && (await own(r.script))?.end !== undefined ? inner : rest).push(r)
    for (const t of within(JSON.stringify({ ...read, runs: rest }), marks)) out.add(t)
    for (const r of inner) {
      const next = (await own(r.script)) as Own
      const calls = cmds.filter(c => c.words[0] === r.script && r.args.every(a => c.words.slice(1).includes(a.word)))
      // Defined after this call, or one of the commands it may be is a program of that name.
      if (next.end >= call || !calls.length || !calls.every(plainCall)) {
        for (const t of within(JSON.stringify(r), marks)) out.add(t)
        continue
      }
      for (const c of calls) {
        const passed = c.words.slice(1).map((w, i) => {
          const holds = within(w, marks)
          if (holds.length === 1 && holds[0] === w) return w
          // A word holding a call's file among other characters is not that file to the next function.
          if (!liveWord(c, i + 1)) for (const t of holds) out.add(t)
          return holds.length || liveWord(c, i + 1) ? OWN_NONE : safeWord(w)
        })
        for (const t of await kept(next, passed, marks, call, depth + 1)) out.add(t)
      }
    }
    return out
  }
  const keptWords = new Map<string, Promise<string[]>>()
  // What is left of one run: itself where its program is no function of the script, or where one
  // of the commands it may be stands before the definition or is a program of that name.
  const leftOf = async (r: HandedRun): Promise<HandedRun | undefined> => {
    const fn = r.unknown && r.args.some(a => a.path !== undefined && worth(a.path)) ? await own(r.script) : undefined
    const calls = fn ? callsOf(r) : []
    if (!fn || !calls.length || !calls.every(k => k > fn.end && plainCall(commands[k] as RunCommand))) return r
    const keep = new Set<string>()
    const said = r.args.map(a => `${a.word}\t${a.path ?? ''}`).join('\n')
    for (const k of calls) {
      // Read once for each command and each way of naming its files: runs with the same words
      // each match every such command, and would be read once for each pair.
      const key = `${k}\n${said}`
      let words = keptWords.get(key)
      if (!words) {
        words = (async () => {
          const c = commands[k] as RunCommand
          const marks: string[] = []
          const of = new Map<string, string>()
          const values = c.words.slice(1).map((w, i) => {
            const path = r.args.find(a => a.word === w)?.path
            if (path === undefined) return liveWord(c, i + 1) ? OWN_NONE : safeWord(w)
            const mark = `/${OWN_MARK}/a${i + 1}${safeWord(path.startsWith('/') ? path : `/${path}`)}`
            marks.push(mark)
            of.set(mark, w)
            return mark
          })
          return [...(await kept(fn, values, marks, k, 0))].map(t => of.get(t) as string)
        })()
        keptWords.set(key, words)
      }
      for (const w of await words) keep.add(w)
    }
    const args = r.args.filter(a => a.path === undefined || keep.has(a.word))
    return args.some(a => a.path !== undefined) ? { ...r, args } : undefined
  }
  const left: HandedRun[] = []
  let over = false
  for (const r of runs ?? []) {
    if (over) {
      left.push(r)
      continue
    }
    try {
      const mine = await leftOf(r)
      if (mine) left.push(mine)
    } catch (err) {
      if (err !== OWN_OVER) throw err
      over = true
      left.push(r)
    }
  }
  return left
}

/**
 * The shell script files a command runs that cannot write a file they are handed (#2924), by path:
 * each read (scriptsRunIn) and found so by argumentUnreached, every file it sources read and found
 * the same. `readingOf` gives a read script's reading and commands; `scriptsText` is the command and
 * every script text read for it, which a temporary file's variable is held to (mod-kit's tempWord).
 * A python or node script is never among them: what a package it imports does with sys.argv is not
 * read.
 */
export const closedScripts = (runs: readonly ScriptRun[], readingOf: (s: ScriptRun) => { read: ScriptReading; commands?: readonly RunCommand[] } | undefined, scriptsText: string, home: string): Set<string> => {
  const temp = (word: string): boolean => tempWord(word, scriptsText)
  const memo = new Map<string, boolean>()
  const isClosed = (path: string): boolean => {
    const known = memo.get(path)
    if (known !== undefined) return known
    // A file sourcing itself, or two sourcing each other, is read as not closed.
    memo.set(path, false)
    const s = runs.find(r => !('unread' in r) && r.path === path)
    if (!s || 'unread' in s || s.lang !== 'shell') return false
    const r = readingOf(s)
    if (!r?.commands) return false
    const folderOf = (c: RunCommand) => (c.folder === null || c.folder === undefined || c.folder === UNPLACED || c.folder.startsWith(`${UNPLACED}/`) ? undefined : c.folder)
    const sourced = (c: RunCommand) => {
      const p = scriptPath(c.words[1] ?? '', s.text, folderOf(c), home, s.path)
      return p !== undefined && isClosed(p)
    }
    const ok = argumentUnreached(r.read, r.commands, temp, sourced) === undefined
    memo.set(path, ok)
    return ok
  }
  return new Set(runs.flatMap(r => ('unread' in r ? [] : [r.path])).filter(isClosed))
}

/**
 * The mod hook TypeScript files a program's text names (#2847), as mentionedLookFiles names look
 * changing ones: a mod's plain .ts hook file may build what it draws (#1275), and a program that
 * writes files without naming every one may write such a file it names. Judged as a shell write to
 * it is, read again once the command ran, so one only read passes.
 *
 * Each name is what the one pattern `/[\w./~@+-]+\.[cm]?ts\b/g` matched, found in linear time
 * (#2948): that pattern, tried from every place in a long run of its characters holding no such
 * ending (a font inlined as base64), read to the run's end and back each time, 4 to 5 s for 80,000
 * characters. Its match in a run starts where the run does and ends at the run's last `.ts`, `.cts`
 * or `.mts` that no word character follows, with something before the dot; so that end is looked for
 * once, from the run's own end.
 */
export const mentionedModHookFiles = (text: string): string[] => {
  const out = new Set<string>()
  for (const m of text.matchAll(/[\w./~@+-]+/g)) {
    const run = m[0]
    // A name ends at the earliest four characters in (`x.ts`), so a `ts` nearer the start ends the
    // search: there, lastIndexOf would find the same `ts` again for ever (lessons review of c510731).
    for (let e = run.lastIndexOf('ts') + 2; e >= 4; e = run.lastIndexOf('ts', e - 3) + 2) {
      if (e < run.length && /\w/.test(run[e] as string)) continue
      const dot = run[e - 3] === '.' ? e - 3 : (run[e - 3] === 'c' || run[e - 3] === 'm') && run[e - 4] === '.' ? e - 4 : -1
      if (dot < 1) continue
      const word = run.slice(0, e).replace(/^[.]+(?=[^./])/, '')
      if (isModHookTs(word)) out.add(word)
      break
    }
  }
  return [...out]
}


/**
 * Whether a file, by its path inside its checkout, is one of a Claude Code mod's own hook files in
 * plain TypeScript (`mods/<mod>/hooks/<file>.ts`, `.mts` or `.cts`, never a `.d.ts`), which
 * drawsChange judges (#1275). As for isModHook, only a folder whose plugin.json makes it a mod counts.
 */
export const isModHookTs = (rel: string): boolean => /(^|\/)mods\/[^/]+\/hooks\/[^/]+\.(ts|mts|cts)$/i.test(rel) && !/\.d\.[mc]?ts$/i.test(rel)

/**
 * Whether a plain TypeScript text (a `.ts`, `.mts` or `.cts` file, which holds no JSX) is one the
 * reader follows but for its brackets: a `(`, `[` or `{` left open, or a `)` or `]` shut that nothing
 * opened or that shuts another kind (#1756). Strings, template literals, regular expressions and
 * comments are read first, so a bracket inside one is not counted. Such a text is no TypeScript at
 * all: it is what a change made in more than one edit leaves between them, as the #1747 builder's
 * Edit giving a loop its opening brace, whose next Edit was to close it, left on 2026-10-26. False
 * for a text the reader cannot follow for any other reason, an unclosed string or a `}` shutting
 * nothing among them, which is held as before.
 */
export const bracketsOpen = (text: string): boolean => {
  const spans = sourceSpans(text, false)
  if (!spans) return false
  const masked = new Uint8Array(text.length)
  for (const [a, b] of [...spans.comments, ...spans.strings]) masked.fill(1, a, b)
  const pair: Record<string, string> = { ')': '(', ']': '[', '}': '{' }
  const open: string[] = []
  for (let i = 0; i < text.length; i++) {
    if (masked[i]) continue
    const c = text[i] as string
    if (c === '(' || c === '[' || c === '{') open.push(c)
    else if (c in pair && open.pop() !== pair[c]) return true
  }
  return open.length > 0
}

/** One of a mod's hook files, by its name in the mod's hooks folder, and its text. */
export type ModFile = { name: string; text: string }

// The keys that make an object one of mod-kit's text runs, beside `text` (ModKitRun, ModKitBandText).
const RUN_LOOKS = new Set(['color', 'bold', 'dim', 'italic', 'underline', 'strikethrough', 'inverse', 'indent', 'wrap', 'whole', 'href', 'dimColor', 'backgroundColor'])
// What draws a mod's lines, with what it is handed: mod-kit's band row, pane and boxed card, and a
// pane's size and title as Claude Code opens it. Not a blocked action's grey card (#1756): its look
// is mod-kit's own (card.ts blockedCard), judged there, and a caller hands it only the words of a
// refusal, shown as a tool result row, which are copy, not drawing (#1296 had followed them); since
// #1823 and #1841 they are a message's words (MESSAGE_CALL), held as such.
const DRAW_CALL = /\$\s*\.\s*(?:modkit\s*\.\s*(?:bandRow|pane|card)|ui\s*\.\s*open)\s*\(/g
// #1823 (Dan, 2026-10-27: "message wording should be asked about"): where a message a person reads is
// handed its words. A toast, a notification, a transcript line (a debug one aside, read where it is
// found), a pane's status, a question, a blocked action's card, and the goal tracker's notifier, which
// pages Dan (#1245); and the keys a hook's or tool's answer is read out by: a stop's or refusal's
// reason, a block, a deny, a tool's result, a system message and a slash command's text (a drawn
// run's text is held as drawn already). A tool's description is read only by Claude, and is no
// message.
const MESSAGE_CALL = /\$\s*\.\s*(?:ui\s*\.\s*(?:toast|notify|notice|status|ask|log)|modkit\s*\.\s*blocked)\s*\(|\.\s*waitingOnYou\s*\(/g
const MESSAGE_KEY = /([{,]\s*)(reason|block|deny|result|systemMessage|text)(\s*:|(?=\s*[,}]))/g
// #1864: a one word name, shaped as code names a thing (`'focus'`, `'gh'`, `'manual-steps:copy'`),
// which its place may show to be a tag; one with a capital, a space or a stop is always words.
const TAG_WORD = /^[a-z][a-z0-9_:-]*$/
// The keys whose value a person reads wherever the record goes (a picker option's label, a card's
// title), so a one word value there is never read as a tag; a message's own keys are MESSAGE_KEY.
const WORD_KEY = /^(?:label|title|subtitle|description|question|header|heading|body|message|hint|placeholder|summary|detail|caption|prompt|reason|block|deny|result|systemMessage|text)$/
// #1841: a call whose strings are no words a person reads, though a message may be computed from what
// it gives back: a search, a split or a key (only what replace looks for), a process run (a notifier
// excepted, as a message of its own), and the disk and environment.
const NOT_TEXT_CALL = /\.\s*(?:split|test|match|matchAll|exec|search|startsWith|endsWith|includes|indexOf|lastIndexOf|has|get|delete|replace|replaceAll)\s*\(|\bRegExp\s*\(|(?:\$\s*\.\s*process\s*\.\s*)?\brun\s*\(|\$\s*\.\s*(?:fs|env)\s*\.\s*\w+\s*\(/g
const DECL = /^(?:export\s+)?(?:default\s+)?(?:declare\s+)?(?:abstract\s+)?(?:async\s+)?(const|let|var|function\s*\*?|class|type|interface|enum)\s+([A-Za-z_$][\w$]*)/
const IMPORT = /^import\s+(type\s+)?([\s\S]*?)\s+from\s+['"]\.\/([^'"/]+)['"]/

type Statement = { from: number; to: number; name?: string; isType: boolean }
// A function in a mod hook file (#1296): where it is, its parameters' names by position (a
// destructured one holding several), the name it is bound to, and for one with no name, what it is
// handed to: the callback a method of `xs` calls (`xs.map(x => ...)`) takes its values from `xs`.
type Fn = { from: number; to: number; body: number; params: string[][]; name?: string; receiver?: { at: number; name: string } | Span; returns?: Span[] }
// A local binding (`const c = ...`, a loop's `const t of ts`), its whole declaration, and the
// function it belongs to (an index into fns).
type Local = { name: string; span: Span; owner: number }
type ModRead = {
  name: string
  // Each statement at the file's top level, and the files and names its imports from the mod name.
  statements: Statement[]
  imports: Map<string, { file: string; name: string }>
  // What the file draws by itself: each drawing call, JSX element, and function building a text run.
  units: Span[]
  // #1823: where a message a person reads is handed its words (MESSAGE_CALL, MESSAGE_KEY), and the
  // text of each string, template text and JSX text inside a span.
  messages: Span[]
  stringsIn: (s: Span) => string[]
  code: (s: Span) => string
  refs: (s: Span) => string[]
  isTop: (name: string) => boolean
  // #1296: each name used in a part with where it is, those inside a call the part makes aside when
  // `cut` (the part's own drawing call's parenthesis, `own`, excepted); the functions and locals;
  // where each name is called; and a call's arguments by position.
  refsAt: (s: Span, cut: boolean, own?: number) => { name: string; at: number; call: boolean }[]
  fns: Fn[]
  locals: Local[]
  calls: Map<string, number[]>
  args: (at: number) => Span[] | null
  ownParen: (u: Span) => number | undefined
  // What function k returns: its expression body, or each of its own `return`s' values.
  returns: (k: number) => Span[]
  cutCode: (s: Span) => string
  // What each string, template text and JSX text holds, where it is, and the file as written
  // (#2788 counts the strings a change touched).
  strings: Span[]
  text: string
  // #2223: found once rather than by a scan per question. The functions holding an offset, innermost
  // first; function k's locals named x, in order; the functions named x; the top level statements
  // (types aside) named x.
  around: (at: number) => (readonly [Fn, number])[]
  localsOf: (k: number, x: string) => readonly Local[]
  fnsNamed: (x: string) => readonly number[]
  topsNamed: (x: string) => readonly Statement[]
  // The top level statement holding an offset, by a search.
  statementAt: (i: number) => Statement | undefined
}

/**
 * How much text the kept readings of mod files may hold between them (readMod), names included: two
 * and a half mods of 765 KB of hook files. Past it the readings asked for longest ago are let go.
 */
export const READS_KEPT_CHARS = 2_000_000
// Each reading kept, by its file's name and text, the one asked for longest ago first.
const readsKept = new Map<string, ModRead | null>()
let readsKeptChars = 0
let readsMade = 0

/** How many of a mod's files have been read whole since this module loaded, for a caller counting the files read in one stretch of plain code; a file whose reading is kept is not read again. */
export const fileReads = (): number => readsMade

// One mod hook file as drawsChange reads it, or null for one its reader cannot follow. The reading
// depends on the file's name and text alone and nothing changes one once it is made, so it is kept
// and answers every later question of the same file (#4591): judging one change reads the whole mod
// several times over, and every file but the changed one is the same each time.
const readMod = (f: ModFile): ModRead | null => {
  const key = `${f.name}\n${f.text}`
  const kept = readsKept.get(key)
  if (kept !== undefined) {
    // Asked for again, so the last to be let go.
    readsKept.delete(key)
    readsKept.set(key, kept)
    return kept
  }
  const r = readWhole(f)
  readsMade++
  readsKept.set(key, r)
  readsKeptChars += key.length
  // The newest stays, though it alone holds more text than is kept.
  for (const oldest of readsKept.keys()) {
    if (readsKeptChars <= READS_KEPT_CHARS || oldest === key) break
    readsKept.delete(oldest)
    readsKeptChars -= oldest.length
  }
  return r
}

/**
 * The files the rules here read to judge the mod hook file `name` changing between `texts` (each
 * undefined for a file not there, which messageWords reads as one with no text) beside the mod's
 * hook files in `files`.
 */
export const readWith = (files: readonly ModFile[], name: string, ...texts: (string | undefined)[]): ModFile[] => [
  ...files.filter(f => f.name !== name),
  ...texts.map(text => ({ name, text: text ?? '' })),
]

/**
 * Reads each of `files` now, as every rule here that reads a mod will, awaiting `pause` after each
 * one it reads (#4591); a file whose reading is kept costs no pause. The rules read a whole mod in
 * one go, as plain code, and Claude Code replaces the hooks worker every mod shares when plain code
 * runs 5 seconds without a wait that reaches the engine. So a caller reads the mod ahead through
 * this, with a pause that reaches the engine, and the rule it then asks finds every reading kept:
 * no stretch of plain code holds more than one file's reading. A `pause` that fails fails the reading.
 */
export const readEach = async (files: readonly ModFile[], pause: () => Promise<void>): Promise<void> => {
  for (const f of files) {
    const made = readsMade
    readMod(f)
    if (readsMade !== made) await pause()
  }
}

const readWhole = (f: ModFile): ModRead | null => {
  const text = f.text
  const spans = sourceSpans(text, /\.(tsx|jsx)$/i.test(f.name))
  if (!spans) return null
  const n = text.length
  // 1 for a comment, 2 for what a string holds, so code is read with neither.
  const mask = new Uint8Array(n)
  for (const [a, b] of spans.comments) mask.fill(1, a, b)
  for (const [a, b] of spans.strings) mask.fill(2, a, b)
  let blank = ''
  for (let i = 0; i < n; i++) blank += mask[i] ? (text[i] === '\n' ? '\n' : ' ') : text[i]
  // Where each bracket closes, and each line's depth at its start, read with strings and comments blanked.
  const close = new Map<number, number>()
  const open: number[] = []
  const starts: number[] = []
  // The last character of code before here, so a line going on with an expression the line before
  // left open (`export const X =` then `'warning'` at the left edge) is never a statement of its own.
  // A `>` leaves one open only as an arrow's `=>`: one closing a generic (`Array<Row>`) ends the
  // statement; nor does a non-null assertion's `!`, or `++` and `--` (lessons review).
  let last = ''
  for (let i = 0; i < n; i++) {
    if ((i === 0 || blank[i - 1] === '\n') && open.length === 0 && /\S/.test(blank[i] ?? ''))
      if (!/(?:[=,([{?:|&*/.]|=>|(?:^|[^+])\+|(?:^|[^-])-)$/.test(last) && !/^[?:.|&+\-*/,)\]}=]/.test(blank[i] ?? '')) starts.push(i)
    const c = blank[i]
    if (c !== undefined && /\S/.test(c)) last = last.slice(-1) + c
    if (c === '(' || c === '[' || c === '{') open.push(i)
    else if (c === ')' || c === ']' || c === '}') {
      const o = open.pop()
      if (o !== undefined) close.set(o, i)
    }
  }
  if (open.length) return null
  const statements: Statement[] = starts.map((from, k) => {
    const to = starts[k + 1] ?? n
    const m = DECL.exec(blank.slice(from, from + 300))
    return m ? { from, to, name: m[2], isType: m[1] === 'type' || m[1] === 'interface' } : { from, to, isType: false }
  })
  const imports = new Map<string, { file: string; name: string }>()
  for (const s of statements) {
    const m = IMPORT.exec(text.slice(s.from, s.to))
    if (!m || m[1]) continue
    const file = m[3] as string
    const clause = (m[2] as string).trim()
    const ns = /\*\s*as\s+([A-Za-z_$][\w$]*)/.exec(clause)
    if (ns) imports.set(ns[1] as string, { file, name: '*' })
    const named = /\{([^}]*)\}/.exec(clause)
    for (const part of named ? (named[1] as string).split(',') : []) {
      const p = /^\s*([A-Za-z_$][\w$]*)(?:\s+as\s+([A-Za-z_$][\w$]*))?\s*$/.exec(part)
      if (p && p[1] !== 'type') imports.set((p[2] ?? p[1]) as string, { file, name: p[1] as string })
    }
  }
  // The statements follow one another in order, each to where the next starts (#2223: a search).
  const statementAt = (i: number): Statement | undefined => {
    let lo = 0
    let hi = statements.length
    while (lo < hi) {
      const mid = (lo + hi) >> 1
      if ((statements[mid] as Statement).from <= i) lo = mid + 1
      else hi = mid
    }
    const s = statements[lo - 1]
    return s && i < s.to ? s : undefined
  }
  // Every function body in braces: an arrow's (`=> {`) and a function's (`function f(...) {`).
  const bodies: Span[] = []
  for (const [o, c] of close) {
    if (blank[o] !== '{') continue
    if (/=>\s*$/.test(blank.slice(Math.max(0, o - 40), o))) bodies.push([o, c + 1])
  }
  for (const m of blank.matchAll(/\bfunction\b\s*\*?\s*[\w$]*\s*\(/g)) {
    const paren = (m.index as number) + m[0].length - 1
    const end = close.get(paren)
    const brace = end === undefined ? -1 : blank.indexOf('{', end)
    const shut = close.get(brace)
    if (shut !== undefined) bodies.push([brace, shut + 1])
  }
  // A text run (`text` with a look), a divider or a button: mod-kit's line data, wherever it is built.
  const isRun = (o: number): boolean => {
    const end = close.get(o) ?? o
    const keys = new Set<string>()
    let expectKey = true
    for (let i = o + 1; i < end; ) {
      const c = blank[i] as string
      if (c === '(' || c === '[' || c === '{') {
        i = (close.get(i) ?? i) + 1
        expectKey = false
      } else if (c === ',') {
        expectKey = true
        i++
      } else if (/\s/.test(c)) i++
      else if (expectKey && blank.startsWith('...', i)) {
        expectKey = false
        i += 3
      } else {
        const m = expectKey ? /^[A-Za-z_$][\w$]*/.exec(blank.slice(i, i + 64)) : null
        if (m) {
          let j = i + m[0].length
          while (/\s/.test(blank[j] ?? '')) j++
          if (blank[j] === ':' || blank[j] === ',' || j >= end) keys.add(m[0])
          i += m[0].length
        } else i++
        expectKey = false
      }
    }
    return (keys.has('text') && [...keys].some(k => RUN_LOOKS.has(k))) || keys.has('divider') || (keys.has('button') && keys.has('label'))
  }
  const units: Span[] = [...spans.jsx]
  // What an element does when pressed or typed in (`onPress={...}`, `onSubmit`) is no part of how it
  // looks, so the names an event handler uses are not followed from the element.
  const handlers: Span[] = []
  for (const [a, b] of spans.jsx)
    for (const m of blank.slice(a, b).matchAll(/\bon[A-Z][\w$]*\s*=\s*\{/g)) {
      const o = a + (m.index as number) + m[0].length - 1
      const c = close.get(o)
      if (c !== undefined) handlers.push([o, c + 1])
    }
  for (const m of blank.matchAll(DRAW_CALL)) {
    const paren = (m.index as number) + m[0].length - 1
    const end = close.get(paren)
    if (end !== undefined) units.push([m.index as number, end + 1])
  }
  // A run is drawn with the function that builds it: the innermost one around it, or its whole
  // statement where that function is the statement's own (cardLines), so its name and helpers count.
  for (const [o] of close) {
    if (blank[o] !== '{' || !isRun(o)) continue
    const s = statementAt(o)
    if (!s || s.isType) continue
    const around = bodies.filter(([a, b]) => a < o && o < b && s.from <= a && b <= s.to).sort((x, y) => y[0] - x[0])
    const inner = around[0]
    units.push(inner && around.length > 1 ? inner : [s.from, s.to])
  }
  const code = ([a, b]: Span): string => {
    let out = ''
    for (let i = a; i < b; i++) {
      if (mask[i] === 1) continue
      const c = text[i] as string
      if (mask[i] !== 2 && /\s/.test(c)) {
        if (out && !out.endsWith(' ')) out += ' '
      } else out += c
    }
    return out.trim()
  }
  const refs = ([a, b]: Span): string[] => {
    const out = new Set<string>()
    for (const m of blank.slice(a, b).matchAll(/[A-Za-z_$][\w$]*/g)) {
      const at = a + (m.index as number)
      const before = blank[at - 1] ?? ''
      if (/[\w$]/.test(before) || (before === '.' && blank.slice(at - 3, at) !== '...')) continue
      if (handlers.some(([x, y]) => x <= at && at < y)) continue
      out.add(m[0])
    }
    return [...out]
  }
  const tops = new Set(statements.filter(s => s.name !== undefined && !s.isType).map(s => s.name as string))

  // #1296: what follows a value through a function's parameters and its local bindings.
  const openAt = new Map<number, number>()
  for (const [o, c] of close) openAt.set(c, o)
  const pairs = [...close].sort((x, y) => x[0] - y[0])
  // #2223: one stack matched the pairs, so they nest: every pair opened before an offset and still
  // open past it is the last pair opened before it or one around that one. Each pair's parent (the
  // pair it sits in, or -1) lets a reader walk outward from there instead of scanning every pair.
  const parent = new Int32Array(pairs.length).fill(-1)
  const chain: number[] = []
  pairs.forEach(([o], j) => {
    while (chain.length && (pairs[chain[chain.length - 1] as number] as Span)[1] < o) chain.pop()
    if (chain.length) parent[j] = chain[chain.length - 1] as number
    chain.push(j)
  })
  // The index of the last pair opened before `at`, or -1.
  const lastOpenBefore = (at: number): number => {
    let lo = 0
    let hi = pairs.length
    while (lo < hi) {
      const mid = (lo + hi) >> 1
      if ((pairs[mid] as Span)[0] < at) lo = mid + 1
      else hi = mid
    }
    return lo - 1
  }
  // The open of the latest opened pair before `at` that `ok` takes, where `ok` takes only a pair still
  // open at `at`: the same pair a scan of every pair in order keeping the last it takes finds.
  const openAround = (at: number, ok: (o: number, c: number) => boolean): number | undefined => {
    for (let j = lastOpenBefore(at); j >= 0; j = parent[j] as number) {
      const [o, c] = pairs[j] as Span
      if (ok(o, c)) return o
    }
    return undefined
  }
  const isSpace =(i: number) => /\s/.test(blank[i] ?? '')
  const isWord = (i: number) => /[\w$]/.test(blank[i] ?? '')
  const skipBack = (i: number) => {
    while (i >= 0 && isSpace(i)) i--
    return i
  }
  const skipOn = (i: number) => {
    while (i < n && isSpace(i)) i++
    return i
  }
  // The word ending at i, inclusive.
  const wordBack = (i: number) => {
    let k = i
    while (k >= 0 && isWord(k)) k--
    return blank.slice(k + 1, i + 1)
  }
  // Where an expression from i ends: at a `,`, `;` or closing bracket of its own depth, or a line end
  // the code does not go on past, by the rule the file's statements are cut by.
  const exprEnd = (i: number): number => {
    for (let j = i; j < n; j++) {
      if (mask[j]) continue
      const c = blank[j] as string
      if (c === '(' || c === '[' || c === '{') j = close.get(j) ?? n
      else if (c === ')' || c === ']' || c === '}' || c === ',' || c === ';') return j
      else if (c === '\n') {
        const p = skipBack(j - 1)
        const q = skipOn(j)
        if (p < i || q >= n) return j
        if (/(?:[=,([{?:|&*/.]|=>|(?:^|[^+])\+|(?:^|[^-])-)$/.test(blank.slice(Math.max(i, p - 1), p + 1)) || /^[?:.|&+\-*/,)\]}=]/.test(blank[q] as string)) continue
        return j
      }
    }
    return n
  }
  // The values an expression in [a, b) may give (#1576): a conditional `c ? x : y` gives x and y, each
  // read so in turn, its test being what a value is only tested for; anything else, a function it
  // makes included, gives itself. So `return c ? undefined : x` gives what `if (c) return undefined;
  // return x` gives, and turning one into the other changes no value a mod draws.
  const isQuestion = (j: number) => blank[j] === '?' && blank[j + 1] !== '.' && blank[j + 1] !== '?' && blank[j - 1] !== '?'
  const branches = ([a, b]: Span): Span[] => {
    const trimmed = (x: number, y: number): Span => [skipOn(x), skipBack(y - 1) + 1]
    let q = -1
    for (let j = a; j < b && q < 0; j++) {
      if (mask[j]) continue
      const c = blank[j]
      if (c === '(' || c === '[' || c === '{') j = close.get(j) ?? b
      else if (c === '=' && blank[j + 1] === '>') return [[a, b]]
      else if (isQuestion(j)) q = j
    }
    if (q < 0) return [[a, b]]
    let depth = 0
    for (let j = q + 1; j < b; j++) {
      if (mask[j]) continue
      const c = blank[j]
      if (c === '(' || c === '[' || c === '{') j = close.get(j) ?? b
      else if (isQuestion(j)) depth++
      else if (c === ':') {
        if (depth > 0) depth--
        else return [...branches(trimmed(q + 1, j)), ...branches(trimmed(j + 1, b))]
      }
    }
    return [[a, b]]
  }
  // The names each parameter or pattern in [a, b) binds, by position: one for a plain name, every name
  // a destructured one binds, its type and default aside.
  const namesIn = (a: number, b: number): string[][] => {
    const out: string[][] = []
    const one = (x: number, y: number) => {
      let s = skipOn(x)
      if (blank.startsWith('...', s)) s += 3
      if (blank[s] === '{' || blank[s] === '[') {
        const names: string[] = []
        for (const m of blank.slice(s + 1, close.get(s) ?? s).matchAll(/([A-Za-z_$][\w$]*)\s*(:?)/g)) if (!m[2]) names.push(m[1] as string)
        out.push(names)
        return
      }
      const m = /^[A-Za-z_$][\w$]*/.exec(blank.slice(s, y))
      out.push(m ? [m[0]] : [])
    }
    let from = a
    let angle = 0
    for (let j = a; j < b; j++) {
      const c = blank[j]
      if (c === '(' || c === '[' || c === '{') j = close.get(j) ?? j
      else if (c === '<') angle++
      else if (c === '>' && angle > 0 && blank[j - 1] !== '=') angle--
      else if (c === ',' && angle === 0) {
        one(from, j)
        from = j + 1
      }
    }
    if (blank.slice(from, b).trim()) one(from, b)
    return out
  }
  // The `)` closing an arrow's parameters, back over a return type (`): Promise<X> =>`).
  const returnTypeParen = (arrow: number): number | undefined => {
    let depth = 0
    for (let k = arrow - 1; k >= 0 && arrow - k < 300; k--) {
      const c = blank[k] as string
      if (c === ')' || c === ']' || c === '}') k = openAt.get(k) ?? k
      else if (c === '>' && blank[k - 1] !== '=') depth++
      else if (c === '<') depth--
      else if (depth === 0 && c === ':') {
        const p = skipBack(k - 1)
        return blank[p] === ')' ? p : undefined
      } else if (depth === 0 && /[=(,{;]/.test(c)) return undefined
    }
    return undefined
  }
  // The name a function is bound to (`const drawCard = async (`), from where its parameters start.
  const nameBefore = (i: number): string | undefined =>
    /(?:^|[^\w$.])(?:const|let|var)\s+([A-Za-z_$][\w$]*)\s*(?::[^=;]*)?=\s*(?:async\s*)?(?:function\b\s*\*?\s*)?(?:<[^()]*>\s*)?$/.exec(blank.slice(Math.max(0, i - 300), i))?.[1]
  // What a function with no name is handed to: the `xs` of `xs.map(` or `[...].map(`, or the function
  // a callback is handed to, which decides its values.
  const receiverOf = (start: number): Fn['receiver'] => {
    const p = skipBack(start - 1)
    if (blank[p] !== '(' && blank[p] !== ',') return undefined
    const o = openAround(start, (x, c) => c >= start && blank[x] === '(')
    if (o === undefined) return undefined
    const q = skipBack(o - 1)
    const before = blank.slice(Math.max(0, q - 300), q + 1)
    const chain = /([A-Za-z_$][\w$]*)((?:\s*\??\.\s*[A-Za-z_$][\w$]*)*)$/.exec(before)
    if (chain) {
      const at = q + 1 - chain[0].length
      if (!isWord(at - 1) && blank[at - 1] !== '.') return { at, name: chain[1] as string }
    }
    const bracket = /[\])]((?:\s*\??\.\s*[A-Za-z_$][\w$]*)+)$/.exec(before)
    if (bracket) {
      const c = q - bracket[0].length + 1
      const x = openAt.get(c)
      if (x !== undefined) return [x, c + 1]
    }
    return undefined
  }
  const fns: Fn[] = []
  for (const m of blank.matchAll(/=>/g)) {
    const arrow = m.index as number
    let j: number | undefined = skipBack(arrow - 1)
    let params: string[][] | undefined
    let start = j
    if (blank[j] !== ')' && isWord(j)) {
      const id = wordBack(j)
      const before = skipBack(j - id.length)
      // A lone parameter (`x =>`, `async x =>`), never the end of a return type (`): A | B =>`).
      if (before < 0 || /[(,=[{;?]/.test(blank[before] as string) || ['async', 'return'].includes(wordBack(before))) {
        params = [[id]]
        start = j - id.length + 1
      } else j = returnTypeParen(arrow)
    } else if (blank[j] !== ')') j = returnTypeParen(arrow)
    if (params === undefined) {
      const o = j === undefined ? undefined : openAt.get(j)
      if (j === undefined || o === undefined) continue
      params = namesIn(o + 1, j)
      start = o
    }
    let head = start
    const p = skipBack(head - 1)
    if (wordBack(p) === 'async') head = p - 4
    const b = skipOn(arrow + 2)
    const to = blank[b] === '{' ? (close.get(b) ?? n - 1) + 1 : exprEnd(b)
    const name = nameBefore(start)
    fns.push({ from: start, to, body: b, params, ...(name ? { name } : { receiver: receiverOf(head) }) })
  }
  for (const m of blank.matchAll(/\bfunction\b\s*\*?\s*([\w$]*)\s*\(/g)) {
    const paren = (m.index as number) + m[0].length - 1
    const end = close.get(paren)
    const brace = end === undefined ? -1 : blank.indexOf('{', end)
    const shut = close.get(brace)
    if (end === undefined || shut === undefined) continue
    const name = m[1] || nameBefore(m.index as number)
    fns.push({ from: m.index as number, to: shut + 1, body: brace, params: namesIn(paren + 1, end), ...(name ? { name } : { receiver: receiverOf(m.index as number) }) })
  }
  // #2223: the functions holding each offset, found once. Between two neighbouring function ends the
  // same functions hold every offset, so each stretch keeps their indexes in order; nothing assumes
  // the functions nest.
  const edges = [...new Set(fns.flatMap(g => [g.from, g.to]))].sort((x, y) => x - y)
  const stretchAt = (i: number): number => {
    let lo = 0
    let hi = edges.length
    while (lo < hi) {
      const mid = (lo + hi) >> 1
      if ((edges[mid] as number) <= i) lo = mid + 1
      else hi = mid
    }
    return lo - 1
  }
  const cover: number[][] = edges.map(() => [])
  fns.forEach((g, k) => {
    for (let s = stretchAt(g.from); s < edges.length && (edges[s] as number) < g.to; s++) (cover[s] as number[]).push(k)
  })
  const none: readonly number[] = []
  // Every function holding offset i, as indexes into fns in order.
  const holding = (i: number): readonly number[] => cover[stretchAt(i)] ?? none
  // The innermost function holding i, as an index into fns, or -1 at the top level; `not` excepted.
  const fnAt = (i: number, not = -1): number => {
    let best = -1
    for (const k of holding(i)) {
      const g = fns[k] as Fn
      if (k !== not && (best < 0 || g.from >= (fns[best] as Fn).from)) best = k
    }
    return best
  }
  const locals: Local[] = []
  for (const m of blank.matchAll(/(?:^|[^\w$.])(const|let|var)\s+/g)) {
    const kw = (m.index as number) + m[0].indexOf(m[1] as string)
    const owner = fnAt(kw)
    if (owner < 0) continue
    let p = kw + (m[0].length - m[0].indexOf(m[1] as string))
    let names: string[]
    if (blank[p] === '{' || blank[p] === '[') {
      const c = close.get(p) ?? p
      names = namesIn(p, c + 1)[0] ?? []
      p = c + 1
    } else {
      const id = /^[A-Za-z_$][\w$]*/.exec(blank.slice(p, p + 100))
      if (!id) continue
      names = [id[0]]
      p += id[0].length
    }
    // Its value: after `=`, `of` or `in`, past a type on the same line, never the next line's `=`.
    const v = /^[ \t]*(?::[^=;\n]*?)?[ \t]*(=(?![=>])|\bof\b|\bin\b)/.exec(blank.slice(p, p + 300))
    const end = exprEnd(v ? p + v[0].length : p)
    for (const name of names) locals.push({ name, span: [kw, end], owner })
    // A `let` assigned again later in its function is followed to each value it is given.
    if (m[1] !== 'let') continue
    const f = fns[owner] as Fn
    for (const name of names)
      for (const a of blank.slice(f.from, f.to).matchAll(new RegExp(`(?:^|[^\\w$.])(${name.replace(/\$/g, '\\$')})\\s*[-+*/|&?]*=(?![=>])`, 'g'))) {
        const at = f.from + (a.index as number) + a[0].indexOf(name)
        if (at > end) locals.push({ name, span: [at, exprEnd(f.from + (a.index as number) + a[0].length)], owner })
      }
  }
  // A function declared by name inside another is one of that function's locals.
  fns.forEach((g, k) => {
    if (!g.name || !/^function\b/.test(blank.slice(g.from, g.from + 8))) return
    const owner = fnAt(g.from, k)
    if (owner >= 0) locals.push({ name: g.name, span: [g.from, g.to], owner })
  })
  // #2223: each function's locals by name, in the order found; nothing adds a local after this.
  const localsBy = new Map<string, Local[]>()
  for (const l of locals) {
    const key = `${l.owner}\n${l.name}`
    const list = localsBy.get(key)
    if (list) list.push(l)
    else localsBy.set(key, [l])
  }
  const noLocals: readonly Local[] = []
  const localsOf = (k: number, name: string): readonly Local[] => localsBy.get(`${k}\n${name}`) ?? noLocals
  // The functions holding offset `at`, innermost first, as a sort of every function would give them.
  const around = (at: number): (readonly [Fn, number])[] =>
    holding(at)
      .map(k => [fns[k] as Fn, k] as const)
      .sort((a, b) => b[0].from - a[0].from)
  const NOT_CALLS = new Set(['if', 'for', 'while', 'switch', 'catch', 'return', 'typeof', 'await', 'yield', 'in', 'of', 'case', 'do', 'else', 'void', 'delete', 'throw', 'function', 'async'])
  // Whether a `(` opens a call's arguments, not a grouping, a condition or a function's parameters.
  const isCall = (o: number): boolean => {
    const p = skipBack(o - 1)
    const c = blank[p] ?? ''
    if (c === ')' || c === ']') return true
    if (c === '.') return blank[p - 1] === '?'
    if (c === '>') return blank[p - 1] !== '='
    return isWord(p) && !NOT_CALLS.has(wordBack(p))
  }
  // #2038: a callback handed to a method of what the engine's `on` returns (`on('tool.call',
  // saveCall).catch(cb)`) takes its values from the engine, as a callback handed to `on` itself does,
  // never from the words handed to it: the event name beside a hook's reference is no message. `on`
  // is the first parameter of the file's top level `register`, as every mod declares it
  // (`export const register: Register = on => {`), and only that one (Dan, 2026-11-01): a callback on
  // what any other function returns, handed in or the mod's own (`say('Saved').then(cb)`,
  // `lines('Saved').forEach(cb)`), is still read through the words handed to it.
  const engineOn = (g: Fn, k: number) => g.name === 'register' && fnAt(g.from, k) < 0
  for (const f of fns) {
    if (!Array.isArray(f.receiver)) continue
    const o = (f.receiver as Span)[0]
    if (blank[o] !== '(' || !isCall(o)) continue
    const p = skipBack(o - 1)
    if (!isWord(p)) continue
    const id = wordBack(p)
    const at = p - id.length + 1
    if (blank[skipBack(at - 1)] === '.') continue
    for (const [g, k] of around(at)) {
      if (g === f) continue
      if (localsOf(k, id).length) break
      if (g.params.some(ps => ps.includes(id))) {
        if (engineOn(g, k) && g.params.findIndex(ps => ps.includes(id)) === 0) f.receiver = { at, name: id }
        break
      }
    }
  }
  // Where each name is called: its offset and its call's `(`. A function's own declaration is no call.
  const calls = new Map<string, number[]>()
  for (const m of blank.matchAll(/[A-Za-z_$][\w$]*/g)) {
    const at = m.index as number
    if (isWord(at - 1) || (blank[at - 1] === '.' && blank.slice(at - 3, at) !== '...')) continue
    const o = skipOn(at + m[0].length)
    if (blank[o] !== '(' || wordBack(skipBack(at - 1)) === 'function') continue
    const list = calls.get(m[0])
    if (list) list.push(o)
    else calls.set(m[0], [o])
  }
  // A call's arguments, by position, from its `(`.
  const args = (o: number): Span[] | null => {
    const c = close.get(o)
    if (c === undefined) return null
    const out: Span[] = []
    let from = o + 1
    for (let j = o + 1; j <= c; j++) {
      const ch = blank[j]
      if (j < c && (ch === '(' || ch === '[' || ch === '{')) j = close.get(j) ?? j
      else if (ch === ',' || j === c) {
        const a = skipOn(from)
        let e = j
        while (e > a && isSpace(e - 1)) e--
        if (e > a) out.push([a, e])
        from = j + 1
      }
    }
    return out
  }
  const drawParen = new RegExp(DRAW_CALL.source, 'y')
  const messageParen = new RegExp(MESSAGE_CALL.source, 'y')
  const notifierParen = /\$\s*\.\s*process\s*\.\s*run\s*\(/y
  const ownParen = (u: Span): number | undefined => {
    for (const p of [drawParen, messageParen, notifierParen]) {
      p.lastIndex = u[0]
      const m = p.exec(blank)
      if (m) return u[0] + m[0].length - 1
    }
    return undefined
  }
  // Where in [a, b) a value is only tested, never itself the value: a ternary's condition, each
  // operand of `&&` but the last, an operand holding a comparison or led by `!` or `typeof` (#1296).
  // A test decides which value is drawn, as logic does, so what it names is not followed.
  const testsIn = (a: number, b: number, own?: number): Span[] => {
    const out: Span[] = []
    // The depth-0 places in [x, y) where `at(j)` holds, a group's inside skipped.
    const scan = (x: number, y: number, at: (j: number) => number): [number, number][] => {
      const hits: [number, number][] = []
      for (let j = x; j < y; j++) {
        if (mask[j]) continue
        const c = blank[j]
        if (c === '(' || c === '[' || c === '{') {
          j = close.get(j) ?? j
          continue
        }
        const len = at(j)
        if (len > 0) {
          hits.push([j, len])
          j += len - 1
        }
      }
      return hits
    }
    const op = (s: string) => (j: number) => (blank.startsWith(s, j) ? s.length : 0)
    const ternary = (j: number) => (blank[j] === '?' && blank[j + 1] !== '.' && blank[j + 1] !== '?' && blank[j - 1] !== '?' ? 1 : 0)
    const COMPARE = /^(?:===|!==|==|!=|<=|>=|instanceof\b|in\b)/
    const compares = (j: number) => {
      const m = COMPARE.exec(blank.slice(j, j + 12))
      if (m && (/[\w$]/.test(m[0]) ? !isWord(j - 1) : true)) return m[0].length
      const c = blank[j]
      // A lone `<` or `>`, not an arrow's `=>`, a shift, or a generic's bracket after a name.
      if ((c === '<' || c === '>') && blank[j - 1] !== '=' && blank[j + 1] !== c && blank[j - 1] !== c && blank[j + 1] !== '=' && /\s/.test(blank[j - 1] ?? '') && /\s/.test(blank[j + 1] ?? '')) return 1
      return 0
    }
    const groups = (x: number, y: number) => {
      for (let j = x; j < y; j++) {
        if (mask[j]) continue
        const c = blank[j]
        if (c === '(' || c === '[' || c === '{') {
          const e = close.get(j) ?? j
          if (c !== '(' || !isCall(j) || j === own) level(j + 1, e, c === '{')
          j = e
        }
      }
    }
    const operand = (x: number, y: number) => {
      const lead = blank.slice(x, y).trimStart()
      if (lead.startsWith('!') || /^typeof\b/.test(lead) || scan(x, y, compares).length) out.push([x, y])
      else groups(x, y)
    }
    const ands = (x: number, y: number) => {
      let s = x
      for (const [j, len] of scan(x, y, op('&&'))) {
        out.push([s, j])
        s = j + len
      }
      operand(s, y)
    }
    const value = (x: number, y: number) => {
      let s = x
      for (const [j, len] of scan(x, y, k => op('||')(k) || op('??')(k))) {
        ands(s, j)
        s = j + len
      }
      ands(s, y)
    }
    const segment = (x0: number, y: number, braces: boolean) => {
      let x = x0
      // An object's key is no part of its value.
      const key = braces ? /^\s*(?:[A-Za-z_$][\w$]*|\[[^\]]*\])\s*:(?!:)/.exec(blank.slice(x, y)) : null
      if (key) x += key[0].length
      const q = scan(x, y, ternary)[0]
      if (!q) {
        value(x, y)
        return
      }
      // Its `:`, nested ternaries counted.
      let depth = 0
      let colon = -1
      for (const [j] of scan(q[0] + 1, y, k => ternary(k) || (blank[k] === ':' ? 1 : 0))) {
        if (blank[j] === '?') depth++
        else if (depth === 0) {
          colon = j
          break
        } else depth--
      }
      out.push([x, q[0]])
      if (colon < 0) {
        value(q[0] + 1, y)
        return
      }
      segment(q[0] + 1, colon, false)
      segment(colon + 1, y, false)
    }
    const level = (x: number, y: number, braces: boolean) => {
      let s = x
      for (const [j] of scan(x, y, k => (blank[k] === ',' || blank[k] === ';' ? 1 : 0))) {
        segment(s, j, braces)
        s = j + 1
      }
      segment(s, y, braces)
    }
    level(a, b, false)
    return out
  }
  // What a followed value treats as data or a test, each region's inside: a call's arguments (the
  // part's own drawing call's aside) and every test position.
  const cutIn = (a: number, b: number, own?: number): Span[] => {
    const out: Span[] = []
    for (let j = lastOpenBefore(a) + 1; j < pairs.length && (pairs[j] as Span)[0] < b; j++) {
      const [o, c] = pairs[j] as Span
      if (o !== own && blank[o] === '(' && isCall(o)) out.push([o, c])
    }
    out.push(...testsIn(a, b, own).map(([x, y]): Span => [x - 1, y]))
    // What a drawing call is handed to say which surface it draws, never how (a card's
    // `toolUseId`, a band row's `mod`, `id` and `slot`, a pane's `id`): not followed.
    const shut = own === undefined ? undefined : close.get(own)
    if (own !== undefined && shut !== undefined)
      for (const m of blank.slice(own, shut).matchAll(/([{,]\s*)(toolUseId|id|mod|slot)\b\s*(:?)/g)) {
        const at = own + (m.index as number) + (m[1] as string).length
        if (!m[3]) out.push([at - 1, at + (m[2] as string).length])
        else {
          const v = at + m[0].length - (m[1] as string).length
          out.push([v - 1, exprEnd(v)])
        }
      }
    return out
  }
  // A followed value's code with what it treats as data or a test taken out, as `<cut>`, so a change to
  // which data a value is made from is no change to what is drawn (#1296).
  const cutCode = ([a, b]: Span): string => {
    const regions = cutIn(a, b).sort((x, y) => x[0] - y[0])
    let out = ''
    let i = a
    for (const [x, y] of regions) {
      if (y <= i || x + 1 >= y) continue
      if (x + 1 > i) out += code([i, x + 1])
      out += '<cut>'
      i = y
    }
    return out + (i < b ? code([i, b]) : '')
  }
  const refsAt = ([a, b]: Span, cut: boolean, own?: number): { name: string; at: number; call: boolean }[] => {
    const inCalls: Span[] = cut ? cutIn(a, b, own) : []
    const out: { name: string; at: number; call: boolean }[] = []
    for (const m of blank.slice(a, b).matchAll(/[A-Za-z_$][\w$]*/g)) {
      const at = a + (m.index as number)
      const before = blank[at - 1] ?? ''
      if (/[\w$]/.test(before) || (before === '.' && blank.slice(at - 3, at) !== '...')) continue
      if (handlers.some(([x, y]) => x <= at && at < y)) continue
      if (inCalls.some(([x, y]) => x < at && at < y)) continue
      // An object's key (`{ title: r }`) names no binding.
      const after = skipOn(at + m[0].length)
      if (blank[after] === ':' && blank[after + 1] !== ':' && /[{,]/.test(blank[skipBack(at - 1)] ?? '')) continue
      // In a followed value, what a method is called on (`args.find(...)`, `words.slice(1)`) is data
      // being worked on, which file or command a sentence names, not its look (#1296).
      // A name only typeof reads (in a type, or a test) is never the value.
      if (cut && wordBack(skipBack(at - 1)) === 'typeof') continue
      if (cut) {
        const chain = /^(?:\s*\??\.\s*[A-Za-z_$][\w$]*)+\s*(?:\?\.\s*)?\(/.exec(blank.slice(at + m[0].length, at + m[0].length + 200))
        if (chain) continue
      }
      out.push({ name: m[0], at, call: blank[after] === "(" })
    }
    return out
  }
  const returns = (k: number): Span[] => {
    const g = fns[k] as Fn
    if (g.returns) return g.returns
    if (blank[g.body] !== '{') g.returns = branches([g.body, g.to])
    else {
      g.returns = []
      for (const m of blank.slice(g.body, g.to).matchAll(/(?:^|[^\w$.])return\b/g)) {
        const at = g.body + (m.index as number) + m[0].length
        if (fnAt(at) !== k) continue
        // A bare `return` gives nothing; its value starts on the same line.
        const v = at + (/^[ \t]*/.exec(blank.slice(at, at + 200)) as RegExpExecArray)[0].length
        if (blank[v] === '\n' || blank[v] === ';' || blank[v] === '}') continue
        const end = exprEnd(v)
        if (end > v) g.returns.push(...branches([v, end]))
      }
    }
    return g.returns
  }
  // #1823: where a message a person reads is handed its words (MESSAGE_CALL, a transcript line but
  // not a debug one), and the value of each key a hook's or tool's answer is read out by
  // (MESSAGE_KEY), or the key alone where it is shorthand for a local.
  const messages: Span[] = []
  // A desktop notification sent by running a notifier (the goal tracker's terminal-notifier, #706).
  for (const m of blank.matchAll(/\$\s*\.\s*process\s*\.\s*run\s*\(/g)) {
    const paren = (m.index as number) + m[0].length - 1
    const end = close.get(paren)
    if (end !== undefined && /terminal-notifier|display notification/.test(text.slice(paren, end))) messages.push([m.index as number, end + 1])
  }
  for (const m of blank.matchAll(MESSAGE_CALL)) {
    const paren = (m.index as number) + m[0].length - 1
    const end = close.get(paren)
    if (end === undefined) continue
    if (/\blog\s*\($/.test(m[0]) && /\bto\s*:\s*['"`]debug['"`]/.test(text.slice(paren, end))) continue
    messages.push([m.index as number, end + 1])
  }
  for (const m of blank.matchAll(MESSAGE_KEY)) {
    const at = (m.index as number) + (m[1] as string).length
    // Only an object's key: a parameter (`(text: string)`) or an argument is none.
    const inner = openAround(at, (_, c) => c > at)
    if (inner === undefined || blank[inner] !== '{') continue
    // #1841: nor a property a tool's input schema names (job watcher's `reason`, which Claude fills in):
    // its value is a schema, whose description only Claude reads.
    if (/\bproperties\s*:\s*$/.test(blank.slice(Math.max(0, inner - 40), inner))) continue
    const key = (m[2] as string).length
    if (m[3]) messages.push([at, exprEnd(at + key + m[3].length)])
    else messages.push([at, at + key])
  }
  // #1925: an answer to a question, which Dan reads in the picker: an object beside a `label` key, or
  // one in an `options` list, its label and description read as a message's words. A tool's
  // description and a schema's name no label and sit in no options list, so only Claude reads them
  // and they pass (#1756, #1841); a schema's properties named label and description are schemas. Nor
  // is a pattern taking them apart (`const { label } = o`), a parameter's (`({ label }: O) =>`), or a
  // type's, which say nothing.
  const outer: Span[] = []
  for (const [o, c] of pairs) {
    while (outer.length && (outer[outer.length - 1] as Span)[1] < o) outer.pop()
    const list = outer[outer.length - 1]
    outer.push([o, c])
    if (blank[o] !== '{' || /\bproperties\s*:\s*$/.test(blank.slice(Math.max(0, o - 40), o)) || statementAt(o)?.isType) continue
    const after = blank.slice(c + 1, c + 4).trimStart()
    // A parameter list is one an arrow, a return type or a body follows; a call's parentheses holding
    // a conditional (`pick(c ? { label } : x)`) are none (lessons review at 1380fed).
    const params = !!list && blank[list[0]] === '(' && /^(?:=>|:|\{)/.test(blank.slice(list[1] + 1, list[1] + 40).trimStart())
    if (/^=(?![=>])/.test(after) || (params && after.startsWith(':'))) continue
    const fields = new Map<string, Span>()
    let from = o + 1
    for (let j = o + 1; j <= c; j++) {
      const ch = blank[j]
      if (j < c && (ch === '(' || ch === '[' || ch === '{')) j = close.get(j) ?? c
      else if (j === c || ch === ',') {
        const k = /^\s*([A-Za-z_$][\w$]*|'\s*'|"\s*")\s*(:?)/.exec(blank.slice(from, j))
        if (k) {
          const at = from + (k[0].length - k[0].trimStart().length)
          const name = text.slice(at, at + (k[1] as string).length).replace(/^['"]|['"]$/g, '')
          const v = from + k[0].length
          if (k[2]) fields.set(name, [v, j])
          else if (!/\S/.test(blank.slice(at + name.length, j))) fields.set(name, [at, at + name.length])
        }
        from = j + 1
      }
    }
    const listedIn = (key: 'options' | 'questions') => !!list && blank[list[0]] === '[' && new RegExp(`\\b${key}\\s*[:=]\\s*$`).test(blank.slice(Math.max(0, list[0] - 40), list[0]))
    // #1934: the question itself, which Dan reads above those answers: an object in a `questions`
    // list, or one with a `question` beside its `options`, its question and header read the same way.
    // A schema's properties named question and header are schemas, and a type's say nothing, as above.
    const answer = fields.has('label') || listedIn('options')
    const asks = listedIn('questions') || (fields.has('question') && fields.has('options'))
    if (!answer && !asks) continue
    for (const f of [...(answer ? ['label', 'description'] : []), ...(asks ? ['question', 'header'] : [])]) {
      const v = fields.get(f)
      if (v && /\S/.test(blank.slice(v[0], v[1]))) messages.push([skipOn(v[0]), skipBack(v[1] - 1) + 1])
    }
  }
  // #1841 (Dan, 2026-10-28: "Narrow it first"): only words a person reads are a message's wording,
  // never a string a message is only computed from. Replayed, those were a regular expression
  // (keystroke guard's `open -a` pattern), a value compared or a `typeof` tag, a type's union, a
  // command's words and flags (`run($, ['gh', 'api', 'user', '--jq', '.login'])`), what a string is
  // split, searched or keyed by, and a separator holding no letter at all (one with words, as
  // `join(' and ')`, is read).
  const notHeard = new Set<number>()
  // Each call's arguments a string in is no word read (#1864 reads a parameter's uses against them).
  const notText: Span[] = []
  // #2223: the strings by where they start, so the strings inside a span are found by a search.
  const strings = spans.strings
  const byStart = strings.map((_, k) => k).sort((a, b) => (strings[a] as Span)[0] - (strings[b] as Span)[0])
  // The index of each string inside [a, b], in the order sourceSpans gave them.
  const stringsInside = (a: number, b: number): number[] => {
    let lo = 0
    let hi = byStart.length
    while (lo < hi) {
      const mid = (lo + hi) >> 1
      if ((strings[byStart[mid] as number] as Span)[0] < a) lo = mid + 1
      else hi = mid
    }
    const out: number[] = []
    for (let j = lo; j < byStart.length; j++) {
      const k = byStart[j] as number
      const [x, y] = strings[k] as Span
      if (x > b) break
      if (y <= b) out.push(k)
    }
    return out.sort((p, q) => p - q)
  }
  const within = (from: number, to: number) => {
    notText.push([from, to])
    for (const k of stringsInside(from, to)) notHeard.add((strings[k] as Span)[0])
  }
  const messageStarts = new Set(messages.map(([s]) => s))
  for (const m of blank.matchAll(NOT_TEXT_CALL)) {
    const paren = (m.index as number) + m[0].length - 1
    const end = close.get(paren)
    // A notifier run is a message: its words are heard.
    if (end === undefined || messageStarts.has(m.index as number)) continue
    let to = end
    // What replace puts in is text; only what it looks for is not.
    if (/replace(?:All)?\s*\($/.test(m[0])) {
      let depth = 0
      for (let i = paren + 1; i < end; i++) {
        const c = blank[i]
        if (c === '(' || c === '[' || c === '{') depth++
        else if (c === ')' || c === ']' || c === '}') depth--
        else if (c === ',' && depth === 0) {
          to = i
          break
        }
      }
    }
    within(paren, to)
  }
  // A quoted string compared (`=== 'object'`, `case 'note':`, `'x' in o`) is a value tested for.
  const quoted = ([x]: Span) => text[x - 1] === "'" || text[x - 1] === '"'
  const compared = ([x, y]: Span) =>
    /(?:[=!]==?|\bcase)\s*$/.test(blank.slice(Math.max(0, x - 1 - 12), x - 1)) || /^\s*(?:[=!]==?|in\b)/.test(blank.slice(y + 1, y + 1 + 12))
  // What a string literal holds read as a word: one with a letter, and no flag (`--json`).
  const lettered = (s: string) => /\p{L}/u.test(s.replace(/\\(?:u\{[^}]*\}|u[0-9a-fA-F]{4}|x[0-9a-fA-F]{2}|.)/g, ''))
  const isFlag = (s: string) => /^[-+]{1,2}[A-Za-z][\w-]*=?$/.test(s)
  // #1864: a one word name (TAG_WORD) is a tag rather than a word said where its own place says so,
  // never from how the same word is used elsewhere in the file, which flipped a value both shown and
  // compared between held and not held (#1852). Each place, the string being the value or one of
  // its alternatives (`c ? 'note' : 'prompt'`, `agent ?? 'x'`):
  // - a field of a record: an object or array literal also holding something besides words (a
  //   variable, a call, a nested literal, a flag, a string with no letter), so `{ kind: 'focus' }`,
  //   `told: running ? 'note' : 'prompt'` beside an id and a text, an argv's `'gh'` beside the repo,
  //   and printf's escape keys each beside what they stand for; never a table of words (`{ add:
  //   'added', drop: 'dropped' }`), one read by an index or joined into a sentence, one a person reads
  //   by its key (WORD_KEY), or anything inside a message;
  // - an argument handed to one of the file's functions whose parameter is only run as a command's
  //   word, searched with or compared (job watcher's `stdinDeviceRefusal($, agent ?? 'x', command)`);
  // - an answer of a function whose own signature names it (`Promise<... | 'home' | 'away'>`).
  const valueOf = (e: Span, keyed: boolean): Span | undefined => {
    if (!keyed) return e
    const k = /^\s*(?:[A-Za-z_$][\w$]*|'[^']*'|"[^"]*")\s*:/.exec(blank.slice(e[0], e[1]))
    return k ? [e[0] + k[0].length, e[1]] : undefined
  }
  const elements = (o: number): Span[] => {
    const c = close.get(o) as number
    const out: Span[] = []
    let from = o + 1
    for (let j = o + 1; j < c; j++) {
      if (mask[j]) continue
      const ch = blank[j]
      if (ch === '(' || ch === '[' || ch === '{') j = close.get(j) ?? c
      else if (ch === ',') {
        out.push([from, j])
        from = j + 1
      }
    }
    if (/\S/.test(blank.slice(from, c))) out.push([from, c])
    return out
  }
  const isAlternative = (v: Span[], [x, y]: Span) =>
    v.some(([p, q]) => skipBack(q - 1) === y && (skipOn(p) === x - 1 || /(?:\?\?|\|\|)\s*$/.test(blank.slice(p, x - 1))))
  const alternativesOf = ([a, b]: Span): Span[] => (skipOn(a) < b ? branches([skipOn(a), skipBack(b - 1) + 1]) : [])
  const literalWord = ([a, b]: Span): boolean => {
    const s = skipOn(a)
    const e = skipBack(b - 1)
    const q = blank[s]
    if (s >= e || (q !== "'" && q !== '"') || blank[e] !== q || spans.strings.every(([x, y]) => x !== s + 1 || y !== e)) return false
    const w = text.slice(s + 1, e)
    return lettered(w) && !isFlag(w)
  }
  const tagAt = ([x, y]: Span): boolean => {
    if (!TAG_WORD.test(text.slice(x, y)) || messages.some(([a, b]) => a <= x && y <= b)) return false
    const o = openAround(x, (_, q) => q > y)
    if (o === undefined) return false
    const c = close.get(o) as number
    const els = elements(o)
    const at = els.findIndex(([a, b]) => a <= x && y < b)
    const el = els[at]
    if (!el) return false
    if (blank[o] === '{' || blank[o] === '[') {
      const keyed = blank[o] === '{'
      const v = valueOf(el, keyed)
      if (!v || !isAlternative(alternativesOf(v), [x, y])) return false
      if (keyed && WORD_KEY.test(text.slice(skipOn(el[0]), v[0]).replace(/['":\s]/g, ''))) return false
      if (/^\s*(?:\?\.\s*)?(?:\[|\.\s*join\s*\()/.test(blank.slice(c + 1, c + 40))) return false
      // A list of one word is that word said (lessons review at 324ee11); a record of one field
      // (`{ kind: 'focus' }`) is still a record, its field named by its key.
      if (!keyed && els.length < 2) return false
      const values = els.map(e => valueOf(e, keyed))
      return !(values.length >= 2 && values.every(e => e !== undefined && !blank.slice(e[0], e[1]).includes('...') && literalWord(e)))
    }
    if (blank[o] === '(' && isAlternative(alternativesOf(el), [x, y])) {
      // An argument to one of the file's own functions, called by its name.
      const end = skipBack(o - 1)
      const callee = /[A-Za-z_$][\w$]*$/.exec(blank.slice(Math.max(0, end - 80), end + 1))?.[0]
      if (!callee || blank[skipBack(end - callee.length)] === '.') return false
      const g = fns.find(f => f.name === callee)
      const param = g?.params[at]
      if (!g || !param || param.length !== 1) return false
      const p = param[0] as string
      for (const m of blank.slice(g.body, g.to).matchAll(new RegExp(`(?<![\\w$.])${p.replace(/\$/g, '\\$')}(?![\\w$])`, 'g'))) {
        const i = g.body + (m.index as number)
        const tested = /^\s*(?:[=!]==?)/.test(blank.slice(i + p.length, i + p.length + 12)) || /(?:[=!]==?)\s*$/.test(blank.slice(Math.max(0, i - 12), i))
        if (!tested && !notText.some(([a, b]) => a < i && i < b)) return false
      }
      return true
    }
    return false
  }
  // An answer of a function whose own signature names it.
  const answerTag = ([x, y]: Span): boolean => {
    if (!TAG_WORD.test(text.slice(x, y)) || messages.some(([a, b]) => a <= x && y <= b)) return false
    const k = fnAt(x)
    const g = fns[k]
    if (!g || !isAlternative(returns(k), [x, y])) return false
    const q = text[x - 1] as string
    return text.slice(g.from, g.body).includes(`${q}${text.slice(x, y)}${q}`)
  }
  const heard = ([x, y]: Span): boolean => {
    if (notHeard.has(x)) return false
    const s = text.slice(x, y)
    if (text[x - 1] === '/') return false
    if (!lettered(s)) return false
    if (isFlag(s)) return false
    if (quoted([x, y])) {
      if (compared([x, y])) return false
      // A type's union (`kind: 'input' | 'focus'`).
      if (/(?:^|[^|])\|\s*$/.test(blank.slice(Math.max(0, x - 1 - 12), x - 1)) || /^\s*\|(?!\|)/.test(blank.slice(y + 1, y + 1 + 12))) return false
      if (tagAt([x, y]) || answerTag([x, y])) return false
    }
    return true
  }
  // Every string, template text and JSX text inside a span that a person reads (#1841): every mod
  // hook file's messages are read so since #1864, a .tsx or .jsx one's too.
  const stringsIn = ([a, b]: Span): string[] =>
    stringsInside(a, b)
      .map(k => strings[k] as Span)
      .filter(([x, y]) => heard([x, y]))
      .map(([x, y]) => text.slice(x, y))
  // #2223: the functions and the top level statements (types aside) by name, each in order.
  const fnsBy = new Map<string, number[]>()
  fns.forEach((g, k) => {
    if (g.name === undefined) return
    const list = fnsBy.get(g.name)
    if (list) list.push(k)
    else fnsBy.set(g.name, [k])
  })
  const topsBy = new Map<string, Statement[]>()
  for (const s of statements) {
    if (s.name === undefined || s.isType) continue
    const list = topsBy.get(s.name)
    if (list) list.push(s)
    else topsBy.set(s.name, [s])
  }
  const fnsNamed = (x: string): readonly number[] => fnsBy.get(x) ?? none
  const topsNamed = (x: string): readonly Statement[] => topsBy.get(x) ?? []
  return { name: f.name, statements, imports, units, messages, stringsIn, code, refs, isTop: x => tops.has(x), refsAt, fns, locals, calls, args, ownParen, returns, cutCode, strings: spans.strings, text, around, localsOf, fnsNamed, topsNamed, statementAt }
}

/**
 * What in the mod hook file `name` decides what its mod draws (#1275), each part as its code with
 * comments taken out and spacing made one space (strings kept whole), or null where any of the mod's
 * files cannot be read. The parts: each drawing call there (DRAW_CALL) and JSX element; each function
 * building one of mod-kit's text runs, dividers or buttons (cardLines, finishedLine), whole where it
 * is a top level one; and every top level declaration any part, in this file or another of the mod's,
 * names, through the imports between them, and in turn what each of those names. A type draws nothing.
 * Since #1296 a value reaching a part through a local or a parameter is followed too: a local's
 * declaration, a parameter's argument at each call of its function in the mod's files (a card's
 * sentence handed to a function that draws it), the values a function returns where a followed value
 * calls it, and the `xs` a callback's `xs.map(x => ...)` takes its values from; each compared with
 * what it treats as data or a test taken out (cutCode). Not followed, as no part of the look: what a
 * call it makes is handed, what a value is only tested for, what a method is called on, a called
 * function's or line builder's own parameters, and which surface a drawing call names (toolUseId).
 */
export const drawnParts = (files: readonly ModFile[], name: string): string[] | null => {
  const d = drawnOf(files, name)
  if (!d) return null
  if (!d.r) return []
  const { r, parts, followed } = d
  return [...parts.map(u => r.code(u)), ...new Set(followed.map(s => r.cutCode(s)))].sort()
}

// What drawnParts reads, as places in the file `name`: its parts (each drawing call, JSX element and
// line builder, and each top level declaration drawn) and the values followed into them, apart, with
// the file as read (no `r` for a file not among `files`). Null where any of the mod's files cannot be
// read. With `seeds` 'messages' the same reading starts from where a message a person reads is handed
// its words (#1823) rather than from what is drawn.
const drawnOf = (files: readonly ModFile[], name: string, seeds: 'units' | 'messages' = 'units'): { r?: ModRead; parts: Span[]; followed: Span[] } | null => {
  const read = new Map<string, ModRead>()
  for (const f of files) {
    const r = readMod(f)
    if (!r) return null
    read.set(f.name, r)
  }
  const drawn = new Set<string>()
  const queue: [string, string][] = []
  // The file an import names, as TypeScript finds it: as written, then with `.js` read as `.ts`,
  // then with `.ts` or `.tsx` added (lessons review).
  const fileOf = (spec: string): ModRead | undefined => [spec, spec.replace(/\.(m|c)?js$/, '.$1ts'), `${spec}.ts`, `${spec}.tsx`].map(x => read.get(x)).find(Boolean)
  const reach = (file: string, x: string) => {
    const r = read.get(file)
    if (!r) return
    if (r.isTop(x)) {
      const key = `${file}\n${x}`
      if (!drawn.has(key)) {
        drawn.add(key)
        queue.push([file, x])
      }
      return
    }
    const via = r.imports.get(x)
    const g = via ? fileOf(via.file) : undefined
    if (!via || !g) return
    if (via.name !== '*') {
      reach(g.name, via.name)
      return
    }
    for (const s of g.statements) if (s.name !== undefined && !s.isType) reach(g.name, s.name)
  }
  // #1296: a value reaching what draws through a local or a parameter. A local's whole declaration is
  // drawn, and a parameter's argument at each call of its function, in the mod's files; what those
  // name is followed in turn, where it is not handed into a call they make (the call's function is
  // followed, its arguments are data: the files a card names are not its look).
  const extra = new Map<string, Map<string, Span>>()
  // Each followed value, and for one a called function returns (`inputs`), that function: its own
  // parameters are its inputs, data its callers hand it, so they are not followed back to them.
  const spans: [string, Span, number | undefined][] = []
  const queued = new Set<string>()
  const addSpan = (file: string, s: Span, inputs?: number) => {
    const m = extra.get(file) ?? new Map<string, Span>()
    m.set(`${s[0]}:${s[1]}`, s)
    extra.set(file, m)
    const key = `${file}\n${s[0]}:${s[1]}\n${inputs ?? ''}`
    if (queued.has(key)) return
    queued.add(key)
    spans.push([file, s, inputs])
  }
  const flowed = new Set<string>()
  const flow = (file: string, k: number, i: number) => {
    const key = `${file}\n${k}\n${i}`
    if (flowed.has(key)) return
    flowed.add(key)
    const r = read.get(file) as ModRead
    const f = r.fns[k] as Fn
    if (f.receiver) {
      if (Array.isArray(f.receiver)) addSpan(file, f.receiver as Span)
      else {
        const { name: x, at } = f.receiver as { at: number; name: string }
        reach(file, x)
        bind(file, x, at)
      }
      return
    }
    if (!f.name) return
    // Its calls: inside the function holding it, or, for one at the top level, anywhere in its file
    // and in each of the mod's files importing it.
    // Only a function holding f.from can hold f, so those alone are looked at, in the same order.
    let outer = -1
    for (const j of r.around(f.from).map(([, j]) => j).sort((a, b) => a - b)) {
      const g = r.fns[j] as Fn
      if (j !== k && f.to <= g.to && (outer < 0 || g.from >= (r.fns[outer] as Fn).from)) outer = j
    }
    const o = r.fns[outer]
    const sites: [ModRead, number][] = (r.calls.get(f.name) ?? []).filter(p => !o || (o.from <= p && p < o.to)).map(p => [r, p])
    if (!o)
      for (const g of read.values())
        for (const [alias, via] of g.imports) if (via.name === f.name && fileOf(via.file) === r) for (const p of g.calls.get(alias) ?? []) sites.push([g, p])
    for (const [g, p] of sites) {
      const a = g.args(p) ?? []
      const spread = a.findIndex(s => g.code(s).startsWith('...'))
      a.forEach((s, j) => {
        if (j === i || (spread >= 0 && spread <= i && j >= spread)) addSpan(g.name, s)
      })
    }
  }
  const returned = new Set<string>()
  const returnsOf = (file: string, k: number) => {
    const key = `${file}\n${k}`
    if (returned.has(key)) return
    returned.add(key)
    for (const s of (read.get(file) as ModRead).returns(k)) addSpan(file, s, k)
  }
  // A function a followed value calls gives it what it returns, not its whole body: a refusal's
  // reader (`blockedCommand`) gives the words it returns, never the matching that chose them. True
  // where `x` called at `at` is such a function, a local one, one at the top level, or one imported.
  const callee = (file: string, x: string, at: number): boolean => {
    const r = read.get(file) as ModRead
    for (const [f, k] of r.around(at)) {
      const own = r.localsOf(k, x)
      if (own.length) {
        const g = r.fnsNamed(x).find(j => own.some(l => l.span[0] <= (r.fns[j] as Fn).from && (r.fns[j] as Fn).to <= l.span[1])) ?? -1
        if (g < 0) return false
        returnsOf(file, g)
        return true
      }
      if (f.params.some(p => p.includes(x))) return false
    }
    const top = (g: ModRead, name: string): boolean => {
      const s = g.topsNamed(name)[0]
      const k = s ? (g.fnsNamed(name).find(j => s.from <= (g.fns[j] as Fn).from && (g.fns[j] as Fn).to <= s.to) ?? -1) : -1
      if (k < 0) return false
      returnsOf(g.name, k)
      return true
    }
    if (r.isTop(x)) return top(r, x)
    const via = r.imports.get(x)
    const g = via && via.name !== '*' ? fileOf(via.file) : undefined
    return via !== undefined && g !== undefined && top(g, via.name)
  }
  const bind = (file: string, x: string, at: number, inputs?: number) => {
    if (x === '$') return
    const r = read.get(file) as ModRead
    const within = inputs === undefined ? undefined : r.fns[inputs]
    for (const [f, k] of r.around(at)) {
      const own = r.localsOf(k, x)
      if (own.length) {
        // A local of the called function carries on as one of its values.
        for (const l of own) addSpan(file, l.span, within && within.from <= l.span[0] && l.span[1] <= within.to ? inputs : undefined)
        return
      }
      const i = f.params.findIndex(p => p.includes(x))
      if (i >= 0) {
        if (k !== inputs) flow(file, k, i)
        return
      }
    }
  }
  for (const r of read.values())
    for (const u of r[seeds]) {
      for (const x of r.refs(u)) reach(r.name, x)
      const own = r.ownParen(u)
      // A line builder (a unit that is a function, whole) is drawn with its own words; what it is
      // handed is the data it shows, so its parameters are its inputs, as a called function's are.
      const builder = own === undefined && !r.code(u).startsWith('<') ? r.fns.findIndex(f => (u[0] <= f.from && f.to <= u[1]) || f.body === u[0]) : -1
      for (const { name: x, at } of r.refsAt(u, true, own)) bind(r.name, x, at, builder < 0 ? undefined : builder)
    }
  while (queue.length || spans.length) {
    const next = spans.pop()
    if (next) {
      const [file, s, inputs] = next
      const r = read.get(file) as ModRead
      for (const { name: x, at, call } of r.refsAt(s, true)) {
        if (call && callee(file, x, at)) continue
        reach(file, x)
        bind(file, x, at, inputs)
      }
      continue
    }
    const [file, x] = queue.pop() as [string, string]
    const r = read.get(file) as ModRead
    for (const s of r.topsNamed(x)) for (const y of r.refs([s.from, s.to])) reach(file, y)
  }
  const r = read.get(name)
  if (!r) return { parts: [], followed: [] }
  const parts = new Map(r[seeds].map(u => [`${u[0]}:${u[1]}`, u]))
  for (const s of r.statements) if (s.name !== undefined && drawn.has(`${name}\n${s.name}`)) parts.set(`${s.from}:${s.to}`, [s.from, s.to])
  const followed = new Map(extra.get(name) ?? [])
  for (const key of parts.keys()) followed.delete(key)
  // A followed value given the same way twice (two returns of `undefined`) is one value (#1576),
  // which drawnParts reads as one.
  return { r, parts: [...parts.values()], followed: [...followed.values()] }
}

// The names each import in `text` binds, as the file and the name it takes them from; type only
// imports aside, since a type draws nothing. Null where one name is bound twice, which this reading
// cannot tell apart (an import in a comment, say), so the change is held.
const importBindings = (text: string): Map<string, string> | null => {
  const out = new Map<string, string>()
  for (const m of text.matchAll(/(?:^|\n)[ \t]*import\s+(type\s+)?([\s\S]*?)\s+from\s+(['"])([^'"\n]+)\3/g)) {
    if (m[1]) continue
    const from = m[4] as string
    const clause = (m[2] as string).trim()
    const bind = (local: string, what: string) => {
      if (out.has(local)) throw importBindings
      out.set(local, `${from}#${what}`)
    }
    try {
      const ns = /\*\s*as\s+([A-Za-z_$][\w$]*)/.exec(clause)
      if (ns) bind(ns[1] as string, '*')
      const lead = /^([A-Za-z_$][\w$]*)\s*(?:,|$)/.exec(clause)
      if (lead) bind(lead[1] as string, 'default')
      const named = /\{([^}]*)\}/.exec(clause)
      for (const part of named ? (named[1] as string).split(',') : []) {
        const p = /^\s*(type\s+)?([A-Za-z_$][\w$]*)(?:\s+as\s+([A-Za-z_$][\w$]*))?\s*$/.exec(part)
        if (p && !p[1]) bind((p[3] ?? p[2]) as string, p[2] as string)
      }
    } catch (err) {
      if (err === importBindings) return null
      throw err
    }
  }
  return out
}

/**
 * Whether a change to a mod's hook file in TSX or JSX that modHookLogicOnly holds only for a drawing
 * word draws nothing new, read as drawsChange reads the mod's `.ts` hook files (#1823): the manual
 * steps builder's #1811 Edit adding names to its imports was held for "card" and "StepsCard" there.
 * True when, in the text before and the text after, the lines the change touches lie outside every
 * place drawnOf reads as drawn (a drawing call, JSX element or line builder, a top level declaration
 * drawn, a value followed into one, whole, the data it hands a call included) and outside every
 * function that draws (the innermost one around a drawing call or element, a render hook's handler
 * among them, where a new local naming the card is asked about as Dan chose for #1248); every name
 * what is drawn uses is imported from the same file under the same name as before; and drawsChange
 * finds the drawn parts unchanged. The words of a message a person reads are not looked at: since
 * #2845 (Dan, 2026-11-12: "any words") a message's words are copy, never a look change, which
 * reverses #1823's "message wording should be asked about". A JSX element or a colour in those lines,
 * a text or mod file the reader cannot follow, and no change at all are never so.
 */
export const modHookDrawingUntouched = (files: readonly ModFile[], name: string, before: string, after: string): boolean => {
  const reading = modHookReading(before, after)
  if (!reading || reading.verdict === 'drawn') return false
  const others = files.filter(f => f.name !== name)
  const names = new Set<string>()
  for (const [text, [from, to]] of [
    [before, reading.lines[0]],
    [after, reading.lines[1]],
  ] as const) {
    const d = drawnOf([...others, { name, text }], name)
    if (!d?.r) return false
    const r = d.r
    const drawn = [...d.parts, ...d.followed]
    // The function that draws around each drawing call or element: the innermost one around it that
    // is not itself inside an element (a `.map` callback in JSX is part of the element).
    const units = r.units
    for (const u of units) {
      let best: Fn | undefined
      for (const f of r.fns)
        if (f.from <= u[0] && u[1] <= f.to && !units.some(v => v[0] <= f.from && f.to <= v[1]) && (!best || f.from > best.from)) best = f
      if (best) drawn.push([best.from, best.to])
    }
    const touches = ([a, b]: Span) => (from < to ? a < to && from < b : a < from && from < b)
    if (drawn.some(touches)) return false
    for (const s of drawn) for (const x of r.refs(s)) names.add(x)
  }
  const was = importBindings(before)
  const now = importBindings(after)
  if (!was || !now) return false
  for (const x of names) if (was.get(x) !== now.get(x)) return false
  return !drawsChange(others, name, before, after)
}

// One text of the mod hook file `name` as messageWords reads it, beside the mod's other hook files
// `others`: the file as read, and the words of every message a person reads from it, each once and
// sorted. Null where any of the texts cannot be read. Since #2845 these words only name what an
// automatic pass let through; no change to them is ever held.
type MessageReading = { r: ModRead; words: string[] }
const messageReading = (others: readonly ModFile[], name: string, text: string): MessageReading | null => {
  const d = drawnOf([...others, { name, text }], name, 'messages')
  if (!d?.r) return null
  const r = d.r
  // Everything a call is handed of each top level function that sends a message, itself or through
  // another such function (the goal tracker's waitingOnYou, through notifySoon's promise, to
  // notify's terminal-notifier, which the values followed do not reach).
  // Found by walking once outward from the messages through each sender's call sites, so the cost
  // grows with the file rather than with statements times senders (#4916).
  const sends = new Set<string>()
  const queue: string[] = []
  const reach = (p: number) => {
    const s = r.statementAt(p)
    if (s?.name === undefined || s.isType || sends.has(s.name)) return
    sends.add(s.name)
    queue.push(s.name)
  }
  for (const [a] of r.messages) reach(a)
  for (let x = queue.pop(); x !== undefined; x = queue.pop()) for (const p of r.calls.get(x) ?? []) reach(p)
  const spans: Span[] = [...d.parts, ...d.followed]
  for (const x of sends) for (const p of r.calls.get(x) ?? []) spans.push(...(r.args(p) ?? []))
  // Each wording once: the same words moved into a helper, or said from one more place, say
  // nothing new (the goal tracker's "is waiting on you", 2026-10-05).
  return { r, words: [...new Set(spans.flatMap(s => r.stringsIn(s)))].sort() }
}

// The longest the words a record names may run (#1859): one short phrase.
const WORDS_SHOWN = 60

/**
 * The words an automatic pass for a message's words names (#1859, #2845): the longest of the words a
 * person reads that the change brings in, or, where it brings in none with a letter, of those it
 * takes away, else the longest it changes at all; on one line, spaces run together, and cut to
 * WORDS_SHOWN characters. Empty where what changed is only spaces.
 */
export const namedWords = (said: readonly string[], says: readonly string[]): string => {
  const added = says.filter(x => !said.includes(x))
  const gone = said.filter(x => !says.includes(x))
  const lettered = (xs: string[]) => xs.filter(x => /\p{L}/u.test(x))
  const pool = [lettered(added), lettered(gone), added, gone].find(p => p.length) ?? []
  const longest = [...pool].sort((a, b) => b.length - a.length)[0] ?? ''
  const one = longest.replace(/\s+/g, ' ').trim()
  return one.length > WORDS_SHOWN ? `${one.slice(0, WORDS_SHOWN - 3).trimEnd()}...` : one
}

/**
 * The words of the messages a person reads from the mod hook file `name` (MESSAGE_CALL, MESSAGE_KEY)
 * that changing it from `before` to `after` (undefined for a file not there, read as one with no
 * text) adds, rewords or takes away, read beside the mod's other hook files `files`, as namedWords
 * names them; undefined where no message's words change. Only the strings a person reads count
 * (readMod's heard: never one a message is only computed from, #1841, nor a one word tag, #1864; an
 * answer's label and description and a question's text and header are, #1925 and #1934), and only
 * the words of a string the change touched (#2788), so a change to code alone is never named as
 * words it left exactly as they were. Empty where the messages cannot be read. Since #2845 (Dan,
 * 2026-11-12: "any words") this names what an automatic pass let through and decides no hold.
 */
export const messageWords = (files: readonly ModFile[], name: string, before: string | undefined, after: string | undefined): string | undefined => {
  if (before === after) return undefined
  const others = files.filter(f => f.name !== name)
  const was = messageReading(others, name, before ?? '')
  const now = messageReading(others, name, after ?? '')
  if (!was || !now) return ''
  const same = (a: readonly string[], b: readonly string[]) => a.length === b.length && a.every((x, i) => x === b[i])
  if (same(was.words, now.words)) return undefined
  // #2788: a word the reading reaches on one side only counts where its string is one the change
  // touched; one whose string stands in both texts as many times reads as reached or not by the
  // reading alone, and is left as it was.
  const touched = stringsTouched(was.r, now.r)
  const said = was.words.filter(x => now.words.includes(x) || touched.has(x))
  const says = now.words.filter(x => was.words.includes(x) || touched.has(x))
  return same(said, says) ? undefined : namedWords(said, says)
}

/**
 * Whether changing the mod hook file `name` from `before` to `after` (undefined for a file not there)
 * changes what its mod draws (#1275), read beside the mod's other hook files in `files`: whether
 * drawnParts differ, and true where any of them cannot be read. modHookTsChange holds that only
 * where the mod draws at all (drawsNothing, #3017); in a mod drawing nothing it is judged as code.
 */
export const drawsChange = (files: readonly ModFile[], name: string, before: string | undefined, after: string | undefined): boolean => {
  const others = files.filter(f => f.name !== name)
  const at = (text: string | undefined) => drawnParts(text === undefined ? others : [...others, { name, text }], name)
  const was = at(before)
  const now = at(after)
  if (!was || !now) return true
  return was.length !== now.length || was.some((p, i) => p !== now[i])
}

/**
 * What changing a mod's plain TypeScript hook file changes (#1859, #2845): `look` where it changes
 * what the mod draws, or where that cannot be read in a mod that draws at all (#3017: in a mod that
 * draws nothing, drawsNothing, a file that cannot be read is judged as code); `words`, as
 * messageWords names them, where it changes only the words of a message a person reads; undefined
 * where neither.
 */
export type HookChange = { look: true } | { words: string }
/** A file an automatic pass let through because only a message's words changed (#2845), with the words messageWords names. */
export type Worded = { file: string; words: string }
/**
 * What changing the mod's plain TypeScript hook file `name` (isModHookTs) from `before` to `after`
 * (undefined for a file not there) changes, read beside the mod's other hook files in `files`. Only
 * `look`, a change to what the mod draws (drawsChange, #1275), is held. A change to the words of a
 * message a person reads (a toast, a notification, a refusal's reason, a tool's result, a picker's
 * question or answers) is `words`: it passes with nothing asked and is kept on record as an automatic
 * pass naming them (#2845; Dan, 2026-11-12: "any words"). That reverses the holds #1841 (Dan,
 * 2026-10-27: "message wording should be asked about"), #1925 and #1934 made, and so #2161's
 * narrowing of them, which is gone. A file made or taken away is read as one with no text.
 */
export const modHookTsChange = (
  files: readonly ModFile[],
  name: string,
  before: string | undefined,
  after: string | undefined,
  beyond: readonly ModFile[] | null = null,
): HookChange | undefined => hookChange(files, name, before, after, beyond) as HookChange | undefined

/**
 * modHookTsChange before the folders inside the hooks folder are read (#3027): its answer, or
 * BEYOND_UNREAD where only they can give it, so a caller reads them then and asks modHookTsChange.
 */
export const modHookTsChangeUnread = (files: readonly ModFile[], name: string, before: string | undefined, after: string | undefined): HookChange | undefined | typeof BEYOND_UNREAD =>
  hookChange(files, name, before, after, BEYOND_UNREAD)

const hookChange = (
  files: readonly ModFile[],
  name: string,
  before: string | undefined,
  after: string | undefined,
  beyond: Beyond,
): HookChange | undefined | typeof BEYOND_UNREAD => {
  // #3017: drawsChange holds a file whose mod cannot be read whole (a merge conflict left beside it);
  // that is right only where the mod draws at all. `beyond` is what the folders inside the hooks
  // folder hold; a caller handing none has read nothing there, which proves nothing (lessons review).
  // A caller that has not read them yet (BEYOND_UNREAD, #3027) is answered BEYOND_UNREAD where the
  // answer needs them, and reads them only then.
  const blank = () => drawsNothing(files, name, before, after, beyond)
  if (drawsChange(files, name, before, after)) {
    const none = blank()
    if (none === BEYOND_UNREAD) return none
    if (!none) return { look: true }
  }
  const words = messageWords(files, name, before, after)
  // A mod drawing nothing whose messages cannot be read is judged as code: no words are claimed.
  if (words === '') {
    const none = blank()
    if (none === BEYOND_UNREAD) return none
    if (none) return undefined
  }
  return words === undefined ? undefined : { words }
}

/**
 * What a caller hands drawsNothing and modHookTsChange for the files in the folders inside a mod's
 * hooks folder (#3017): the files, null where they could not be read (which proves nothing), or
 * BEYOND_UNREAD where it has not read them yet (#3027), so it reads them only where the answer needs them.
 */
export const BEYOND_UNREAD: unique symbol = Symbol('the folders inside the hooks folder are not read yet')
export type Beyond = readonly ModFile[] | null | typeof BEYOND_UNREAD

// #3017: where a mod draws, read in its raw text, comments and strings included, so text no reader
// can follow (a merge conflict) is read too, and a mention counts: a hold costs Dan one answer, a
// pass a look he never saw. Any member of Claude Code's `ui` but the words a person reads (a
// transcript line, a toast, a question), its `ui.*` events included; and mod-kit's band row, pane,
// boxed card and buttons. A file in TSX or JSX draws by its name.
const SURFACE = /\bui\s*\.\s*(?!(?:log|toast|ask)\b)[A-Za-z_$]|\bmodkit\s*\.\s*(?:bandRow|clearBandRow|pane|clearPane|card|clickable|press)\b/

/** Whether a mod's file registers anything drawn on screen (#3017): a TSX or JSX file, or a surface named in its text (SURFACE). */
export const registersSurface = (file: ModFile): boolean => /\.(tsx|jsx)$/i.test(file.name) || SURFACE.test(file.text)

/**
 * Whether the mod whose hook file `name` changes from `before` to `after` (undefined for a file not
 * there) draws nothing on either side (#3017), read from its own code: no file of it, in its hooks
 * folder (`files`) or the folders inside it (`beyond`, null where they could not be read, which
 * proves nothing), registers a surface (registersSurface), and no file read on its own builds what
 * mod-kit draws (drawnParts), a file no reader can follow on its own being judged by its surfaces alone.
 * With `beyond` not read yet (BEYOND_UNREAD, #3027), false where the hooks folder alone shows the mod
 * draws, and BEYOND_UNREAD where only the folders inside it can answer.
 */
export const drawsNothing = (files: readonly ModFile[], name: string, before: string | undefined, after: string | undefined, beyond: Beyond): boolean | typeof BEYOND_UNREAD => {
  if (beyond === null) return false
  const sides = [before, after].flatMap(text => (text === undefined ? [] : [{ name, text }]))
  const own = [...files.filter(f => f.name !== name), ...sides]
  if (own.some(registersSurface)) return false
  if (own.some(f => (drawnParts([f], f.name)?.length ?? 0) > 0)) return false
  if (beyond === BEYOND_UNREAD) return BEYOND_UNREAD
  return !beyond.some(registersSurface)
}

// #2788: the text of every string, template text and JSX text in a file that stands in `a` and `b` a
// different number of times: those a change adds, rewords or takes away. A comment holds none.
const stringsTouched = (a: ModRead, b: ModRead): Set<string> => {
  const count = (r: ModRead) => {
    const n = new Map<string, number>()
    for (const [x, y] of r.strings) n.set(r.text.slice(x, y), (n.get(r.text.slice(x, y)) ?? 0) + 1)
    return n
  }
  const was = count(a)
  const now = count(b)
  return new Set([...was.keys(), ...now.keys()].filter(s => was.get(s) !== now.get(s)))
}

/** A call written out whole, in a fixed order: its tool, every key of its input, its folder and session. */
export const callText = (tool: string, input: Record<string, unknown>, at: { cwd: string; session: string }): string => {
  const canon = (v: unknown): unknown =>
    Array.isArray(v) ? v.map(canon) : v && typeof v === 'object' ? Object.fromEntries(Object.keys(v).sort().map(k => [k, canon((v as Record<string, unknown>)[k])])) : v
  return JSON.stringify([tool, canon(input), at.cwd, at.session])
}

/**
 * What a refused call is known by, so the same call sent again is recognised when Dan has answered
 * Not a look change for it: the tool and every key of its input, in a fixed order, with the folder it
 * runs in and the session, hashed (cyrb53). The folder because a shell command's relative path names
 * another file elsewhere; the session so his word about one edit does not stand for ever (lessons
 * review of #1010). The hash only finds the record: the record keeps callText, and a call is let
 * through only when its own text is that text, since the call's input is Claude's to write.
 */
export const callKey = (tool: string, input: Record<string, unknown>, at: { cwd: string; session: string }): string => {
  const text = callText(tool, input, at)
  let h1 = 0xdeadbeef
  let h2 = 0x41c6ce57
  for (let i = 0; i < text.length; i++) {
    const c = text.charCodeAt(i)
    h1 = Math.imul(h1 ^ c, 2654435761)
    h2 = Math.imul(h2 ^ c, 1597334677)
  }
  h1 = Math.imul(h1 ^ (h1 >>> 16), 2246822507) ^ Math.imul(h2 ^ (h2 >>> 13), 3266489909)
  h2 = Math.imul(h2 ^ (h2 >>> 16), 2246822507) ^ Math.imul(h1 ^ (h1 >>> 13), 3266489909)
  return `${tool}:${(4294967296 * (2097151 & h2) + (h1 >>> 0)).toString(16)}:${text.length}`
}

/** Whether a path is this mod's own store file, which only Dan's answers may write: in the plugin store, or by its name wherever its folder could not be followed. */
export const isOwnRecord = (path: string): boolean => /\/plugins\/store\/design-round-guard[_.]/.test(path) || /(^|\/)design-round-guard_[^/]*$/.test(path)

/** A command naming the plugin store at all, judged where its words do not name what it writes. */
export const mentionsStore = (text: string): boolean => /plugins\/store/.test(text)

/**
 * What a settled round or a skip is kept under (#978, plan point 5): the project's main working
 * tree, so every worktree of it shares one, then the issue the branch names, each one when it names
 * several, or the branch when it names none. The default branch names no issue and every later issue
 * may be built on it, so a record there holds for this session only (the stricter reading where the
 * plan is silent). `issue` is one the settled question names itself, whatever the branch. Where the
 * checkout stands is mod-kit's one reading of it (`$.modkit.branch`), and `repo` the project's name
 * as `$.modkit.repo` gives it.
 */
export const subjectsOf = (at: { main: string; repo: string; session: string } & ({ issue: number } | { branch: string; isDefault: boolean; issues: readonly number[]; root?: string })): DesignRoundSubject[] => {
  const issue = (n: number): DesignRoundSubject => ({ key: `record:${at.main}|issue:${n}`, label: `issue #${n} in ${at.repo}` })
  if ('issue' in at) return [issue(at.issue)]
  if (at.isDefault) return [{ key: `record:${at.main}|branch:${at.branch}|session:${at.session}`, label: `${at.branch} in ${at.repo}, for this session` }]
  // A linked worktree's own key (#1740): written beside a skip on its builder's starting branch, and
  // read for the issues a later branch of the same worktree names. The main working tree has none.
  const own = at.root !== undefined && at.root !== at.main ? worktreeKey(at.main, at.root) : undefined
  if (at.issues.length) return at.issues.map(n => (own === undefined ? issue(n) : { ...issue(n), carriedFrom: own }))
  const branch: DesignRoundSubject = { key: `record:${at.main}|branch:${at.branch}`, label: `branch ${at.branch} in ${at.repo}` }
  // The project's name rides along, so the skip question can name the issue the builder works on in
  // place of this branch (#1904, namedByIssue).
  return [own !== undefined && isAgentBranch(at.branch) ? { ...branch, carryTo: own, repo: at.repo } : branch]
}

// A BUILDER'S SKIP CARRIED TO ITS RENAMED BRANCH (#1740). Claude Code starts an agent's worktree on a
// branch named worktree-agent-<its random id>, which names no issue (#1306), so Dan's Skip them there
// was kept under that branch. Twice on 2026-10-24/25 (#1563, #1727) the builder then renamed its
// branch to name its issue, the guard read the issue, found no answer and asked him again. So a skip
// on such a branch is also kept under the worktree's own folder, and an issue a later branch of THAT
// worktree names reads it when the issue has no answer of its own. It is never kept under the issue,
// so another worktree, the main checkout, and a later builder for the same issue are all still asked:
// #1306's guarantee, that an agent's answer reaches no checkout but its own, holds. Only a skip is
// carried: a settled round settles the design that branch built, which a rename does not change.
export const isAgentBranch = (branch: string): boolean => /^worktree-agent-[0-9a-z]+$/i.test(branch)
export const worktreeKey = (main: string, root: string): string => `record:${main}|worktree:${root}`

// The branch reading an answer kept under an issue was written by (#1322). Before #1306 an agent
// worktree's branch read as the issues its random id spelled, and Dan's Skip them there was kept
// under #7831, #26 and #84 on 2026-10-17, where a real branch for #26 or #84 would inherit it. Which
// branch an old answer came from was never kept, so an answer under an issue counts only when it
// carries this reading or a newer one (a minimum, never an exact match, so a later bump strands
// nothing, L255); any other reads as no answer and its issue is asked again, once. An answer under a
// branch or a session was never read from digits and counts whatever it carries. Nothing is deleted:
// an old answer is only no longer read, and the guard's store stays its own to write.
export const ISSUE_READING = 2

/** Whether an answer kept under `key` counts, by the reading it was written with (#1322). */
export const answerCounts = (key: string, reading: unknown): boolean =>
  !/\|issue:\d+$/.test(key) || (typeof reading === 'number' && reading >= ISSUE_READING)

export const listed = (xs: readonly string[]): string => (xs.length <= 1 ? (xs[0] ?? '') : `${xs.slice(0, -1).join(', ')} and ${xs[xs.length - 1]}`)
const named = (subjects: readonly DesignRoundSubject[]) => listed(subjects.map(s => s.label))

// A refusal holds the change it refused, never the file (#1158): told "Do not change <file> any other
// way", a session that had made an edit the guard let through could not undo it, so the edit stayed.
// That an undo is judged by its lines is said only where it is: every file a React one (judgedByText)
// or a mod's TypeScript hook file (isModHookTs, #1275); a stylesheet is judged whole however it is put
// back (lessons review of #1158).
const leaveIt = (files: readonly string[]) =>
  `Do not make this change to ${listed(files)} any other way` +
  (files.every(f => judgedByText(f) || isModHookTs(f)) ? '; undoing an earlier edit of your own is judged by the lines it changes, as an edit is.' : '.')

// What a refusal says of a git checkout or restore whose lines could not be measured (#1158), each
// as unreadPutBack gives it, so the session is told why the whole file was judged.
const unreadSaid = (unread: readonly string[]) => (unread.length ? `${unread.join(' ')} ` : '')

/**
 * The words a reason ends with where it gives a way on that is to be tried before Dan is asked
 * anything (shipped.ts lineWriteWay): the way runs from these words to the reason's end.
 */
export const TRY_FIRST = 'Before asking Dan anything, '
// A refusal's reasons with each such way taken out and given apart, once each, so the refusal
// says it before the ways that ask Dan, where a reader meets it first.
const triedFirst = (unread: readonly string[]): { reasons: string[]; ways: string[] } => {
  const reasons: string[] = []
  const ways: string[] = []
  for (const u of unread) {
    const at = u.indexOf(TRY_FIRST)
    if (at < 0) reasons.push(u)
    else {
      if (at > 0) reasons.push(u.slice(0, at).trimEnd())
      if (!ways.includes(u.slice(at))) ways.push(u.slice(at))
    }
  }
  return { reasons, ways }
}

/** One file a git checkout or restore puts back that could not be read, and why (#1158). */
export const unreadPutBack = (file: string, why: string): string =>
  `The design round guard could not read what git puts back in ${file} (${why}), so it judged the whole file as a look change rather than the lines it changes.`

// #2830: the commands that only read, never run another program, and so can never move a ref or
// change git's index, and git's own subcommands that only read. A restore with only these before it
// on its line, or beside it in a pipe or the background, is read by what git holds at the source it
// names, as one alone is (#1158). Any other command may move what it reads (a switch, an add, a
// fetch, a script that runs git), so the restore beside it is judged whole. A write inside .git is
// told apart by the caller. Read, never copied: a name missing here only leaves a restore whole.
const READS_ONLY_COMMANDS: ReadonlySet<string> = new Set(['cat', 'ls', 'echo', 'printf', 'grep', 'egrep', 'fgrep', 'head', 'tail', 'wc', 'diff', 'cmp', 'true', 'false', 'test', '[', 'sleep', 'pwd', 'date', 'sort', 'uniq', 'cut', 'tr', 'nl', 'column', 'jq', 'stat', 'file', 'basename', 'dirname', 'realpath', 'readlink', 'which', 'wait'])
const GIT_READS_ONLY: ReadonlySet<string> = new Set(['status', 'diff', 'log', 'show', 'rev-parse', 'ls-files', 'ls-tree', 'cat-file', 'blame', 'grep', 'rev-list', 'merge-base', 'describe', 'shortlog', 'show-ref', 'diff-tree', 'diff-index', 'name-rev', 'check-ignore'])

/**
 * Whether a command, by its words and mod-kit's git reading of them, can neither move a ref nor
 * change git's index (#2830): one of READS_ONLY_COMMANDS, or git running a subcommand that only reads.
 */
export const leavesGitAlone = (words: readonly string[], git: { sub: string | undefined } | undefined): boolean => {
  const name = (words[0] ?? '').split('/').pop() ?? ''
  if (name === 'git') return git?.sub !== undefined && GIT_READS_ONLY.has(git.sub)
  return READS_ONLY_COMMANDS.has(name)
}

/**
 * Whether git's reading of a command is a restore of named paths (#2830): any git restore, or a git
 * checkout naming a path after `--` or after a source, as mod-kit's write reader reads one. A
 * checkout naming one word (git may take it for a branch) or making a branch moves HEAD, so it is none.
 */
export const pathRestore = (git: { sub: string | undefined; args: readonly string[] } | undefined): boolean => {
  if (git?.sub === 'restore') return true
  if (git?.sub !== 'checkout' || git.args.some(a => ['-b', '-B', '--orphan'].includes(a))) return false
  // Words after `--` are paths. A `--` with nothing after it names none: the checkout switches to
  // the branch before it, which gitMove reads, so it is no restore.
  const dashes = git.args.indexOf('--')
  if (dashes >= 0) return dashes < git.args.length - 1
  return git.args.filter(a => !a.startsWith('-')).length >= 2
}

/** Whether a restore's source, as `git cat-file blob <from>:<path>` reads it, is git's index or one side of a conflict in it (#2830). */
export const indexSource = (from: string): boolean => from === '' || from.startsWith(':')

// #3280 (Dan, 2026-11-21, "Allow exact restore (Recommended)"): a look changing file put back byte
// for byte as the default branch holds it changes no look that has not already shipped, so such a
// restore is not asked about. On 2026-11-19 a builder could not put a mod's .tsx hook file back to
// main to see a new test fail on the unchanged file. What "exactly as the default branch holds it"
// means is decided by the guard from git, never from the command's words: the commit the command
// names is the commit the checkout's own record of its remote's default branch stands at
// (defaultBranchRef, as last fetched), that commit holds the path as a file (holdsAsFile), and the
// command's words are its source and its paths alone (wholeRestoreSource). Any other commit, a
// local branch that differs from what was fetched, the index, any option, a command beside it that
// may change what the name means, and every case git cannot answer for is judged as before. No
// other route to the same text is read this way: a write, an edit, a copy, a merge or a reset.

/**
 * The source a git checkout or restore of named paths puts back from (#3280), where the command's
 * words are that source and its paths alone, so git writes each whole file as the source holds it:
 * `checkout <source> -- <path>...`, `checkout <source> <path>...`, and `restore` with one
 * `--source <source>`, `--source=<source>` or `-s <source>` and its paths. Undefined for anything
 * else. No option is read as harmless: `-p` puts back part of a file (measured with git 2.51.1,
 * answers piped in), and an option the guard does not know may do the same, so a restore carrying
 * any, one that only says where to write included, is judged as before.
 */
export const wholeRestoreSource = (git: { sub: string | undefined; args: readonly string[] } | undefined): string | undefined => {
  if (git?.sub !== 'checkout' && git?.sub !== 'restore') return undefined
  const dashes = git.args.indexOf('--')
  const before = dashes < 0 ? git.args : git.args.slice(0, dashes)
  const after = dashes < 0 ? [] : git.args.slice(dashes + 1)
  let source: string | undefined
  let paths = after.length
  if (git.sub === 'checkout') {
    // With a `--`, the one word before it is the source; with none, the first of two or more is.
    if (before.some(a => a.startsWith('-')) || (dashes < 0 ? before.length < 2 : before.length !== 1)) return undefined
    source = before[0]
    paths += before.length - 1
  } else
    for (let i = 0; i < before.length; i++) {
      const a = before[i] as string
      const named = a === '--source' || a === '-s' ? before[++i] : a.startsWith('--source=') ? a.slice('--source='.length) : undefined
      if (named !== undefined) {
        if (source !== undefined) return undefined
        source = named
      } else if (a.startsWith('-')) return undefined
      else paths++
    }
  // A source spelled like an option is never handed to git, which would read it as one.
  return source === undefined || source === '' || source.startsWith('-') || paths === 0 ? undefined : source
}

/**
 * Whether a call's text is a plain line (#3280): commands joined only by `&&`, `||`, `;`, a new line
 * or a pipe, with nothing grouped. Any brace, parenthesis or backtick anywhere in it, quoted or not
 * (a group, a subshell, a function, a command the shell runs to fill in a word, a pattern in a
 * search), and any word a compound command is written with, makes it none: a pipe out of a group
 * runs beside everything in the group, which the order of the commands alone cannot show.
 * Given `read`, mod-kit's own reading of the same text (its pipeline, every command of it), such a
 * character is read as text where that reading shows it to be (#3401, groupsNothing), so a search
 * for "(fail|pass)" groups nothing. A compound command's word is read as before, quoted or not.
 */
export const plainLine = (command: string, read?: readonly ReadCommand[]): boolean =>
  (!/[(){}`]/.test(command) || (read !== undefined && groupsNothing(command, read))) &&
  !/(^|[\s;&|!])(if|then|else|elif|fi|for|while|until|do|done|case|esac|select|function|coproc|time)(?=$|[\s;&|])/.test(command)

/** A command as mod-kit's reader gives it (commands.ts Command), by its words and whichever of its marks it carries. */
export type ReadCommand = { readonly words: readonly string[]; readonly literal?: readonly boolean[] } & Readonly<Record<string, unknown>>

// The reader's marks that say what a command is and nothing of where it runs (#3401): its words,
// what a pipe feeds it, the settings written in front of it, how the shell hands each word on, and
// the program, script or inline code it is given. Every other mark places it somewhere a line's own
// command does not stand (in a substitution, in arithmetic, behind a shell or a runner, under xargs
// or find, fed a heredoc, unread) or is one this rule has not read, and either way nothing is shown.
const SAYS_NO_PLACE = new Set(['words', 'pipedFrom', 'env', 'splits', 'literal', 'unexpanded', 'asWritten', 'language', 'program', 'script', 'verdict'])

/**
 * Whether mod-kit's reading of a call's text shows that the text groups nothing (#3401), though it
 * holds a brace or a parenthesis: every such character is one the reader found in a word the shell
 * hands on as its characters. Three things, each from the reading, never from the text's own quotes:
 * every command carries only marks that say nothing of where it runs (SAYS_NO_PLACE), so each is
 * one of the line's own commands, standing where it is typed; every word holding a grouping
 * character is marked `literal`, which the reader gives only a word whose every pattern character,
 * these four among them, is in quotes or after a backslash and which holds no $ or backtick, so a
 * subshell's parenthesis, a group's brace, a function's `()`, an unquoted pattern or brace
 * expansion and any word the shell expands are none; and those words hold as many of each of the
 * four as the text does, so one the reader left out of every word (a group's opening brace, a
 * comment, a case's pattern, a heredoc's body, a setting's value) is not taken as accounted for.
 * A backtick is never text here, since no mark says so of one. Nor is anything on a line holding
 * `$'`: the reader does not read such a string, whose `\'` does not end it, so it can take what
 * follows one for a quoted word (measured 2026-11-22: bash and zsh ran the group in
 * `echo $'\' x' | (cat; echo ran) #'`, which the reader gave as one echo). A reading that shows
 * less than all of this shows nothing, and the line is read as grouping, as before.
 */
export const groupsNothing = (command: string, read: readonly ReadCommand[]): boolean => {
  if (command.includes('`') || command.includes("$'")) return false
  const count = (text: string, c: string) => text.split(c).length - 1
  const inWords = { '(': 0, ')': 0, '{': 0, '}': 0 }
  for (const c of read) {
    if (!Object.keys(c).every(mark => SAYS_NO_PLACE.has(mark))) return false
    for (const [i, word] of c.words.entries()) {
      if (!/[(){}`]/.test(word)) continue
      if (c.literal?.[i] !== true) return false
      for (const k of Object.keys(inWords) as (keyof typeof inWords)[]) inWords[k] += count(word, k)
    }
  }
  return (Object.keys(inWords) as (keyof typeof inWords)[]).every(k => inWords[k] === count(command, k))
}

/**
 * Whether every command of a line stands where mod-kit's reader lists it (#3990), so the order of
 * the list is the order the commands start in: each carries only marks that say nothing of where
 * it runs (SAYS_NO_PLACE), or the folder the guard's own reading of the line places it in. A
 * command the reader took from a shell's text, a here document or a here string is listed before
 * the shell that runs it, and the shell the call runs in opens that shell's own redirect before
 * either starts (`sh -c 'git merge x' > file`), so the list's order is not theirs. The reader's
 * mark for such a command (`behind`) also stands on one behind a word it only looked past (`rtk`,
 * `env`), which is read as one of them, and so is a command with a mark this rule has not read.
 */
export const listedAsRun = (read: readonly ReadCommand[]): boolean => read.every(c => Object.keys(c).every(mark => SAYS_NO_PLACE.has(mark) || mark === 'folder'))

/**
 * Which of a plain line's commands (plainLine), by their place in it, run only once its last
 * restore has finished (#3280), given the commands in order (cd left out) and the place of that
 * restore: one after it that nothing is piped into, or that is piped from a command which itself
 * runs after. A pipe joins commands tighter than `&&` or `;`, so in `restore && test | tail` both
 * run after, while in `restore | a | b` neither does. A command piped from anything else (the
 * restore, a command beside it, words that also name an earlier command) is left out, as one that
 * may run beside it. The caller reads a `&` that puts a command in the background for itself.
 */
export const runsAfter = (commands: readonly { words: readonly string[]; pipedFrom?: readonly string[] }[], last: number): Set<number> => {
  const key = (words: readonly string[]) => words.join('\u0000')
  const after = new Set<number>()
  const afterKeys = new Set<string>()
  const besideKeys = new Set<string>(commands.slice(0, last + 1).map(c => key(c.words)))
  for (let i = last + 1; i < commands.length; i++) {
    const c = commands[i] as (typeof commands)[number]
    const from = c.pipedFrom === undefined ? undefined : key(c.pipedFrom)
    if (from === undefined || (afterKeys.has(from) && !besideKeys.has(from))) {
      after.add(i)
      afterKeys.add(key(c.words))
    } else besideKeys.add(key(c.words))
  }
  return after
}

/**
 * Whether what `git ls-tree -z <commit> -- <path>` printed says the commit holds exactly that path,
 * as a file (#3280): one entry, a blob, under that very name. Measured with git 2.51.1: it matches a
 * name as it is written, in the case it is written in, and no pattern; a folder is a tree, a path
 * ending in a slash lists what is under it, and a path the commit does not hold lists nothing. A
 * file the default branch does not hold is one `git restore` would take away, which is no restore.
 */
export const holdsAsFile = (listed: string, rel: string): boolean => {
  const m = /^\d{6} blob [0-9a-f]{40,64}\t/.exec(listed)
  return m !== null && listed.slice(m[0].length) === `${rel}\0`
}

/** What the guard's log says of a look changing file a restore was not asked about (#3280): the file, the source the command names, and the commit of the default branch it was read against. */
export const restoredSaid = (file: string, from: string, ref: string, sha: string): string =>
  `design-round-guard: not asked about ${file}, which a git checkout or restore from ${from} puts back byte for byte as the default branch holds it (${ref} at ${sha.slice(0, 12)}): a file put back as it shipped changes no look that has not (#3280).`

/**
 * What a refusal adds for a look changing file a restore would have put back exactly as the default
 * branch holds it, held only because a command runs before the restore on its line (#3280; Dan,
 * 2026-11-21, "Keep it held, say how (Recommended)"): how to get the same result, the copy a builder
 * sets aside first included, which stays held in the same call.
 */
export const exactRestoreWay = (file: string): string =>
  `To put ${file} back as the default branch holds it, run what comes before the git checkout or restore in an earlier call (a copy of the file set aside in a folder outside the repository, such as the scratchpad, included), then run the git checkout or restore by itself or followed by a test run: it then goes through unasked.`

// #3279 (Dan, 2026-11-19, "Ask only if a look file arrives"): a git command that moves committed
// work into the working tree (merge, rebase, cherry-pick, revert, switch, a checkout of a branch, a
// hard reset, stash pop and apply, pull) names no file, so it ran with nothing asked whatever it
// brought in. gitMove says, from the command's own words, what to ask git before it runs: the files
// it would change in the working tree and the commit each comes from, which the guard then judges
// as it judges a checkout of those files from that commit. It runs nothing and reads nothing.

/**
 * What to ask git about one move (#3279):
 * - `merge`: for each commit, the files that differ between where it left this branch and itself
 *   (`git diff HEAD...<commit>`), which is what a merge of it, or a rebase onto it, brings in;
 * - `tree`: the files that differ between HEAD and the commit (a branch made from a start point,
 *   by `switch -c` or `checkout -b`), or with `worktree` between the working tree and it (a hard reset);
 * - `picks`: each commit's own files (`git log --no-walk`, which walks a range as cherry-pick does),
 *   with `revert` taken back to what its parent held; with `mainline` (#3337), the parent each
 *   commit is read against where the command's mainline number names one past the first (each
 *   commit `git rev-list --no-walk` names, then `git diff <commit>^<mainline> <commit>`);
 * - `stash`: the files a stash entry holds, its untracked ones included;
 * - `name`: a checkout or switch of one name (a branch, a commit), which git reads as a commit,
 *   else as the one remote branch of that name, each then read as the files that differ between
 *   HEAD and it, else (`orPath`, a checkout) as a path put back from the index.
 */
export type MoveAsk =
  | { ask: 'merge'; commits: string[] }
  | { ask: 'tree'; commit: string; worktree?: true }
  | { ask: 'picks'; revs: string[]; revert?: true; mainline?: number }
  | { ask: 'stash'; entry: string }
  | { ask: 'name'; name: string; orPath: boolean }

/** One git move as its words read: what to ask git, or why it cannot be read at all, with what to do instead where there is something. */
export type GitMove = { said: string } & ({ ask: MoveAsk } | { unread: string; remedy?: string })

// The options of each moving subcommand that take the next word as their value, so it is never read
// as a commit. An option missing here leaves its value read as a commit git does not know, which holds.
const MOVE_VALUED: Readonly<Record<string, ReadonlySet<string>>> = {
  merge: new Set(['-m', '-F', '--file', '-s', '--strategy', '-X', '--strategy-option', '--into-name', '--cleanup']),
  rebase: new Set(['--onto', '-x', '--exec', '-s', '--strategy', '-X', '--strategy-option', '--empty', '--whitespace']),
  'cherry-pick': new Set(['-m', '--mainline', '--strategy', '-X', '--strategy-option', '--cleanup', '--empty']),
  revert: new Set(['-m', '--mainline', '--strategy', '-X', '--strategy-option', '--cleanup']),
  switch: new Set(['-c', '-C', '--create', '--force-create', '--orphan', '--conflict']),
  checkout: new Set(['-b', '-B', '--orphan', '--conflict', '--pathspec-from-file']),
  reset: new Set(['--pathspec-from-file']),
}

// A move's words apart: its operands, its options by name (`--onto=x` as `--onto`), whether words
// follow a `--`, which a checkout reads as paths, and whether it ends in a `--` with nothing
// after it, which names no path and says the word before it is a branch or commit. `values` is
// each option written with a value, in order, with that value (#3337): one joined on with `=`, or
// the next word of an option that takes one, undefined where the command ends before it.
const moveWords = (args: readonly string[], valued: ReadonlySet<string>): { ops: string[]; flags: Set<string>; values: [string, string | undefined][]; paths: boolean; ended: boolean } => {
  const ops: string[] = []
  const flags = new Set<string>()
  const values: [string, string | undefined][] = []
  let dashes = false
  let after = 0
  for (let i = 0; i < args.length; i++) {
    const a = args[i] as string
    if (dashes) {
      ops.push(a)
      after++
    } else if (a === '--') dashes = true
    else if (a.startsWith('--') && a.includes('=')) {
      flags.add(a.slice(0, a.indexOf('=')))
      values.push([a.slice(0, a.indexOf('=')), a.slice(a.indexOf('=') + 1)])
    } else if (valued.has(a)) {
      flags.add(a)
      values.push([a, args[i + 1]])
      i++
    } else if (a.startsWith('-') && a !== '-') flags.add(a)
    else ops.push(a)
  }
  return { ops, flags, values, paths: after > 0, ended: dashes && after === 0 }
}

// #3337 (Dan, 2026-11-20, added to the issue): the mainline number of a cherry-pick or revert, which
// names the parent each commit is read against (`git cherry-pick -m 2 <merge>` brings in what the
// merge holds against its second parent). Until then its value was taken as an option's and dropped,
// so every commit was read against its first parent. Read from `-m N`, `--mainline N`,
// `--mainline=N` and `-mN`, each of which git 2.51.1 was measured taking. Why not, where the number
// cannot be read: no whole number from 1 to 99, two that differ, and any option that may be the
// mainline one spelled another way, which is held rather than read as no number: a shortened
// `--mainline`, `--no-mainline`, and `m` inside a run of short options, before any letter whose
// value is joined on (`-X`, `-S`). Undefined where the command gives none.
const MAINLINE = '--mainline'
export const MOVE_MAINLINE_REMEDY = 'Write the mainline number as -m and a whole number (git cherry-pick -m 2 <commit>), on the command itself, and the guard reads it then.'
const mainlineOf = (values: readonly [string, string | undefined][], flags: ReadonlySet<string>): { parent: number } | { unread: string } | undefined => {
  const given = values.filter(([name]) => name === '-m' || name === MAINLINE).map(([, value]) => value ?? '')
  for (const f of flags) {
    if (f === '-m' || f === MAINLINE) continue
    if (!f.startsWith('--') && f.startsWith('-m')) given.push(f.slice(2))
    else if (f.startsWith('--') ? MAINLINE.startsWith(f) || f === '--no-mainline' : /^-[A-RT-WYZa-z]+m/.test(f))
      return { unread: `it may give its mainline number, the parent each commit is read against, as ${f}, which the guard does not read` }
  }
  if (!given.length) return undefined
  const bad = given.find(v => !/^[1-9]\d?$/.test(v))
  if (bad !== undefined) return { unread: `it gives its mainline number, the parent each commit is read against, as ${bad === '' ? 'nothing' : bad}, which the guard cannot read as a whole number` }
  if (new Set(given).size > 1) return { unread: `it gives more than one mainline number (${given.join(' and ')}), and the guard does not choose between them` }
  return { parent: Number(given[0]) }
}

// A commit as a command names it that the guard hands to git: no value the shell fills in, no
// pattern, no space, never an option. `HEAD~2`, `main^`, `@{upstream}`, `stash@{1}` and `a..b` are.
const namesCommit = (ref: string): boolean => ref !== '' && !ref.startsWith('-') && !/[$`*?[\]\\\s'"]/.test(ref)

/** A move's words as a refusal quotes them, cut short where a message makes them long. */
const moveSaid = (sub: string, args: readonly string[]): string => {
  const said = ['git', sub, ...args].join(' ')
  return said.length > 120 ? `${said.slice(0, 117)}...` : said
}

export const MOVE_ALONE_REMEDY = 'Run it as its own command, with nothing before it on the line but cd and commands that only read (git status, git log, cat), and the guard reads it then.'
export const MOVE_FETCH_REMEDY = 'Run git fetch as its own command first, then this one on its own, and the guard reads it then.'

/**
 * Whether git's whole message, from a read of the commits a cherry-pick or revert names that exited
 * 128, is that it does not know one of them (#3333): `fatal: bad revision '<name>'` for a name or a
 * range, `fatal: bad object <sha>` for a whole commit id (git 2.51.1, measured 2026-11-21). Only
 * then can a fetch help. 128 is git's code for any fatal error, so a corrupt object, a damaged pack
 * or a folder that is no repository exits 128 too, and an error line before the fatal one is such
 * damage speaking, whatever the last line says.
 */
export const unknownCommitSaid = (stderr: string): boolean => /^fatal: bad (?:revision|object)(?: [^\n]*)?$/.test(stderr.trim())

/** The most of git's own message a refusal quotes (#3333): a damaged object repeats its lines. */
const GIT_SAID_MAX = 500

/**
 * What a refusal says when a read of the commits a cherry-pick or revert names exited 128 for a
 * reason other than an unknown commit (#3333): the question, that the guard could not read the
 * commits, and git's message, each distinct line once, in the order git printed them. No fetch is
 * named, since nothing here says one would help.
 */
export const commitsUnread = (asked: string, stderr: string): string => {
  const lines = [...new Set(stderr.split('\n').map(l => l.trim()).filter(Boolean))].join(' ')
  const said = lines === '' ? 'nothing' : lines.length > GIT_SAID_MAX ? `${lines.slice(0, GIT_SAID_MAX - 3)}...` : lines
  return `${asked} exited 128, so the guard could not read the commits it names. git said: ${said}`
}

/**
 * What a git command that moves committed work into the working tree brings in, as the question to
 * ask git (#3279), from mod-kit's reading of its words. Undefined for every other command, and for a
 * move that brings nothing in: `--abort`, `--continue`, `--skip` and `--quit` (the move they belong
 * to was read when it began), a branch made with no start point, a reset that leaves the working
 * tree alone, `git stash` putting work away, and a checkout naming paths, which mod-kit's write
 * reader already gives. `unread` where its words cannot say: a pull, which fetches first; a rebase
 * that replays onto another base, interactively or running commands; a commit named through a value
 * the shell fills in.
 */
export const gitMove = (git: { sub: string | undefined; args: readonly string[] } | undefined): GitMove | undefined => {
  const sub = git?.sub
  if (git === undefined || sub === undefined) return undefined
  const said = moveSaid(sub, git.args)
  // Its own keys only: a subcommand spelled like a member every object inherits (`constructor`)
  // finds no set here, never that member, which would throw where its options are read.
  const valued: ReadonlySet<string> = Object.prototype.hasOwnProperty.call(MOVE_VALUED, sub) ? (MOVE_VALUED[sub] as ReadonlySet<string>) : new Set<string>()
  const { ops, flags, values, paths, ended } = moveWords(git.args, valued)
  const has = (...names: string[]) => names.some(n => flags.has(n))
  const asking = (ask: MoveAsk, refs: readonly string[]): GitMove => {
    const bad = refs.find(r => !namesCommit(r))
    return bad === undefined ? { said, ask } : { said, unread: `it names what it brings in as ${bad}, which the guard cannot hand to git to read` }
  }
  // A stopped move carried on, given up or looked at. `git rebase --show-current-patch` only prints
  // the patch the rebase stopped on, and is read as that only when it names no commit.
  const resuming = has('--abort', '--continue', '--skip', '--quit', '--edit-todo') || (!ops.length && has('--show-current-patch'))
  if (sub === 'pull')
    return { said, unread: 'git pull fetches before it merges, so what it brings in is not known until it has run', remedy: 'Run git fetch as its own command first, then git merge (or git rebase) of the fetched branch on its own, and the guard reads that.' }
  if (sub === 'merge') {
    if (resuming) return undefined
    const commits = ops.length ? ops : ['@{upstream}']
    return asking({ ask: 'merge', commits }, commits)
  }
  if (sub === 'rebase') {
    if (resuming) return undefined
    if (has('--onto', '--root', '-i', '--interactive', '-x', '--exec') || ops.length > 1)
      return { said, unread: 'this form of git rebase (onto another base, from the root, interactive, running commands, or switching to a branch first) changes more than the upstream it names brings in, which the guard does not read' }
    const upstream = ops[0] ?? '@{upstream}'
    return asking({ ask: 'merge', commits: [upstream] }, [upstream])
  }
  if (sub === 'cherry-pick' || sub === 'revert') {
    if (resuming || !ops.length) return undefined
    // The first parent is what `picks` always read, so only a later one is handed on (#3337).
    const mainline = mainlineOf(values, flags)
    if (mainline !== undefined && 'unread' in mainline) return { said, unread: mainline.unread, remedy: MOVE_MAINLINE_REMEDY }
    return asking({ ask: 'picks', revs: ops, ...(sub === 'revert' ? { revert: true as const } : {}), ...(mainline !== undefined && mainline.parent > 1 ? { mainline: mainline.parent } : {}) }, ops)
  }
  if (sub === 'switch') {
    if (has('--orphan')) return { said, unread: 'git switch --orphan takes every tracked file out of the working tree, which the guard does not read' }
    if (!ops.length) return undefined
    const to = ops[0] === '-' ? '@{-1}' : (ops[0] as string)
    if (has('-c', '-C', '--create', '--force-create')) return asking({ ask: 'tree', commit: to }, [to])
    return asking({ ask: 'name', name: to, orPath: false }, [to])
  }
  if (sub === 'checkout') {
    // Paths after `--`, or after a source, are a restore of named files (mod-kit's gitOwn, #1136).
    // A `--` with nothing after it names none: `git checkout main --` switches to main, and is
    // read as that move.
    if (paths || has('-p', '--patch')) return undefined
    if (has('-b', '-B', '--orphan')) return ops.length ? asking({ ask: 'tree', commit: ops[0] as string }, [ops[0] as string]) : undefined
    if (ops.length !== 1) return undefined
    const to = ops[0] === '-' ? '@{-1}' : (ops[0] as string)
    return asking({ ask: 'name', name: to, orPath: !ended }, [to])
  }
  if (sub === 'reset') {
    if (!has('--hard', '--merge', '--keep')) return undefined
    const commit = ops[0] ?? 'HEAD'
    return asking({ ask: 'tree', commit, worktree: true }, [commit])
  }
  if (sub === 'stash') {
    if (ops[0] === 'branch') return { said, unread: 'git stash branch checks out the commit the stash was made on and applies the stash there, which the guard does not read' }
    if (ops[0] !== 'pop' && ops[0] !== 'apply') return undefined
    const entry = ops[1] === undefined ? 'stash@{0}' : /^\d+$/.test(ops[1]) ? `stash@{${ops[1]}}` : ops[1]
    return asking({ ask: 'stash', entry }, [entry])
  }
  return undefined
}

// The words that only run the command written after them: zsh's noglob, nocorrect and `-`, and
// `builtin`, which runs `command` and `eval`. mod-kit's reader names each as the program (#3496).
const RUNS_NEXT_WORD: ReadonlySet<string> = new Set(['noglob', 'nocorrect', 'builtin', '-'])

// rtk's subcommands that join their words with spaces and hand the text to `sh -c` (measured, rtk
// 0.31.0). mod-kit's reader looks past `rtk` and `rtk proxy` and names these as the program.
const RTK_RUNS_TEXT: ReadonlySet<string> = new Set(['err', 'test', 'summary'])

/** One word as a shell reads it back whole, whatever it holds. */
const quotedWord = (word: string): string => `'${word.replace(/'/g, `'\\''`)}'`

/**
 * #3990: the text a command runs that its own words do not name as a program, for the guard to read
 * a second time where it looks for a git move: the words after noglob, nocorrect, `-` or `builtin`,
 * each as the one word it was, and after `coproc`, which runs them as a coprocess, with the brace a
 * group opens with (mod-kit gives the group's later commands and its close as commands of their
 * own); and the words after `rtk err`, `rtk test` or `rtk summary`, joined with spaces as rtk joins
 * them for a new shell; and the words after `eval`, joined the same way and marked `evaled`: the
 * shell reads that text again after filling in its values, so what it holds is known only as what
 * it may run. Undefined for every other command, which is read as it stands.
 */
export const runsBehind = (c: { words: readonly string[]; behind?: readonly string[] }): { text: string; evaled?: true; joined?: true } | undefined => {
  if (c.behind?.[c.behind.length - 1] === 'rtk' && RTK_RUNS_TEXT.has(c.words[0] ?? '')) {
    const rest = c.words.slice(c.words[1] === '--' ? 2 : 1)
    return rest.length ? { text: rest.join(' '), joined: true } : undefined
  }
  let i = 0
  let coproc = false
  for (; i < c.words.length && (RUNS_NEXT_WORD.has(c.words[i] as string) || c.words[i] === 'coproc'); i++) {
    if (c.words[i] === 'coproc') coproc = true
    // bash takes a `--` after builtin as the end of its options and runs the builtin after it.
    if (c.words[i] === 'builtin' && c.words[i + 1] === '--') i++
  }
  // A name before the brace is a named coprocess where the shell has one (a bash newer than 3.2).
  if (coproc && c.words[i + 1] === '{') i += 2
  else if (coproc && c.words[i] === '{') i++
  // zsh takes `{git merge x}` as a group with no space after its brace, and mod-kit gives the
  // brace as part of the first word and the closing one as part of the last. zsh has no named
  // coprocess, so a word before such a brace is the program and is left as read.
  let rest = c.words.slice(i)
  if (coproc && joinedBrace(rest[0])) {
    const last = rest.length - 1
    rest = rest.map((w, k) => (k === 0 ? w.slice(1) : w)).map((w, k) => (k === last && w.endsWith('}') ? w.slice(0, -1) : w))
  }
  if (rest[0] === 'eval') {
    // eval takes one `--` as the end of its options, as rtk does.
    const text = rest.slice(rest[1] === '--' ? 2 : 1)
    return text.length ? { text: text.join(' '), evaled: true } : undefined
  }
  if (i === 0 || !rest.length) return undefined
  return { text: rest.map(quotedWord).join(' ') }
}
const joinedBrace = (word: string | undefined): word is string => word !== undefined && word.length > 1 && word.startsWith('{')

/** Why a git move in eval's text is held (#3990), naming the command found in it, and the way on. */
export const evalMoveUnread = (inner: HeldInText): string => `eval runs its words as text, and that text holds ${heldInText(inner)}`

/** A command found in text the guard does not judge (#3990): its words, its git word where the guard only does not know that word, the program setting it gives (givesGitProgram) where it is held for that, and why the guard did not read into it (deepUnread, handedUnread) where it did not. */
export type HeldInText = { said: string; unknown?: string; program?: string; address?: true; unread?: string }
/** What a refusal says of such a command: a move is one, and a word the guard does not know, a program setting or a command it did not read into is only that. */
export const heldInText = (inner: HeldInText): string =>
  `\`${inner.said}\`, ${inner.unread !== undefined ? inner.unread : inner.program !== undefined ? `which ${inner.program}` : inner.unknown === undefined ? 'a git command that may move committed work' : `whose word ${inner.unknown} is not a git command the guard knows as git's own`}`
/** Why the guard did not read into a command wrapped deeper than it reads, as heldInText says it. */
export const deepUnread = (): string => `which names git inside more commands that each run the next than the guard reads (${RUNS_BEHIND_MAX}), so the guard could not read which command that is`
/** The same for a command whose text eval or rtk hands to a shell behind a word or a redirect the guard cannot read (textUnread). */
export const handedUnread = (runner: string, word: string, redirect = false): string => `in which ${textUnread(runner, word, redirect)}`
export const EVAL_MOVE_REMEDY = 'Run the git command itself, with no eval in front, as its own command, and the guard reads it then.'
/** The way on where the command in eval's text is held for a program setting, which would hold it again written alone. */
export const EVAL_PROGRAM_REMEDY = 'Run the git command itself, with no eval in front and without that setting, as its own command, and any git command the setting was to run as a command of its own, and the guard reads each then.'
/** The same where the setting is held as an address (givesGitProgram), which was to run no command of its own. */
export const EVAL_ADDRESS_REMEDY = 'Run the git command itself, with no eval in front and without that setting, as its own command, and the guard reads it then.'
/**
 * The first word of a command in the text eval or rtk hands to a shell that the shell works out as
 * it runs (#3990), so the guard cannot read which program it is: one that holds a `$` or a
 * backquote anywhere in it. That is a command substitution or backquotes, whose output is part of
 * the text that runs (`c$(echo ommand)` is `command`); a value the shell fills in (`$g`,
 * `git${empty}`); and a `$'...'` or `$"..."` word, which mod-kit hands on with its `$` and without
 * its quotes, and which may come together only as the shell fills values in (`$d'git'` where d
 * holds a dollar), so no text the guard reads shows it. Undefined for any other first word.
 * mod-kit splits a `${...}` at a blank inside it, so the word is given through the word that
 * closes it, as it was written.
 */
export const workedOutWord = (words: readonly string[]): string | undefined => {
  let word = words[0]
  if (word === undefined || !/[$`]/.test(word)) return undefined
  const open = (s: string): boolean => (s.match(/\$\{/g) ?? []).length > (s.match(/\}/g) ?? []).length
  for (let i = 1; i < words.length && open(word); i++) word += ` ${words[i]}`
  return word
}

// The part this rule takes of what zsh reads as a parameter written without braces, after its
// name: subscripts with no `]` inside them (`$x[1]`), then modifiers, each a colon and letters,
// digits or `&` (`$1:l`, `$1:h2`, `$x:t:r`) or a swap of text whose halves one character parts,
// any but one outside the Basic Multilingual Plane (`(.)` takes one UTF-16 unit), which may hold
// blanks and no backslash before that character, and which holds no line break, carriage return
// or Unicode line or paragraph separator, since `.` takes none of them (`$1:s/a/b c/`,
// `$x:gs.a.b.`). zsh takes more as part of the parameter, and git after any of it is not taken
// by this pattern (#4041), though the word is still seen where a bracket or a delimiter stands
// straight before it. Kinds found so far: a subscript that holds brackets (`$x[(r)[ab]]`,
// `$x[y[1]]`, `$x[\]]`), a swap that quotes its delimiter with a backslash (`$1:s/a\/b/c/`), a
// swap parted by a character outside that plane or holding any of those breaks, `:F` or `:W`
// with a delimiter other than a colon or with more than letters and digits between its colons
// (`$1:F(2)`, `$1:W,x,`, `$1:F:1+1:`), `f` or `w` straight before a swap (`$1:fs/a/b/`), a `g`
// doubled before a swap (`$1:ggs/a/b/`), and, before all of this, a name with a letter outside
// ASCII, which `\w` does not take.
const AFTER_PARAMETER = String.raw`(?:\[[^\]]*\])*(?::(?:g?s(.)(?:(?!\1).)*\1(?:(?!\1).)*\1|[\w&]*))*`
// The flags zsh takes between the `$` and the name (`$=1`, `$~x`, `$^^x`), and the parameters the
// shell sets that are no name (`$*`, `$?`).
const BEFORE_NAME = String.raw`\$[=~^]*`
const SET_BY_SHELL = String.raw`[*@#?$!-]`
const GIT_AS_WRITTEN = new RegExp(String.raw`(?:\b|${BEFORE_NAME}(?:\d+|${SET_BY_SHELL}|\w+(?=[:\[]))${AFTER_PARAMETER})git\b`)
const GIT_IN_WORDS = new RegExp(String.raw`(?:\b|${BEFORE_NAME}(?:\w+|${SET_BY_SHELL})${AFTER_PARAMETER})git\b`)

/**
 * Whether text as it was written names git, so the guard reads it for a move (#3990): the word
 * git, or git straight after a parameter that may be empty, which is the word git to a shell
 * wherever it is. That is a positional parameter (`$1git`), empty in a call that sets none, and
 * in zsh a parameter with flags before its name (`$=1git`) or, after it, the subscripts and
 * modifiers AFTER_PARAMETER takes (`$1:lgit`, `$x[1]:lgit`, `$?:s/0//:lgit`), which zsh reads as
 * the parameter and bash as text. The subscripts and modifiers that pattern leaves are not taken.
 * A name alone that ends in those letters (`$digit`) is a name. A flag that counts (`$#1`, `$+1`)
 * leaves a digit before the word and is not taken.
 */
export const namesGit = (text: string): boolean => GIT_AS_WRITTEN.test(text)

/**
 * The same for text put together from words mod-kit read (runsBehind), which shows no quote any
 * more: mod-kit hands `$d'git'` on as `$dgit`, so git straight after any `$` name of ASCII
 * letters, digits and underscores is taken as the word too, with the same flags and the same
 * subscripts and modifiers, and no others.
 */
export const wordsNameGit = (text: string): boolean => GIT_IN_WORDS.test(text)

/**
 * The redirect a command in the text eval or rtk hands to a shell begins with (#3990), where the
 * command goes on to name git or a word the shell fills in or works out: mod-kit names the
 * redirect as the program, so the guard does not read the command after it. Undefined for a
 * command that begins with none, and for one whose later words hold neither.
 */
export const redirectFirst = (words: readonly string[]): string | undefined => {
  return redirectAt(words, 0) && words.slice(1).some(w => w.split('/').pop() === 'git' || w.includes('$') || w.includes('`')) ? words[0] : undefined
}

/**
 * Why text that names git behind such a word or redirect is held (#3990), by who runs the text,
 * and the way on. It says of the word only what the guard read: that it holds what a command
 * prints, or a `$` the guard cannot tell a `$'...'` word from a value the shell fills in by.
 */
export const textUnread = (runner: string, word: string, redirect = false): string => {
  const runs = runner === 'eval' ? 'eval runs its words as text' : `${runner} hands its words to a new shell as text`
  if (redirect) return `${runs}, and that text names git and holds a command that begins with a redirect (\`${word}\`), which the guard does not read past, so it could not read which command that is`
  const kind = word.includes('$(') || word.includes('`') ? 'it holds what a command prints' : "it holds a `$`, which may begin a $'...' word or a value the shell fills in, and the guard cannot tell which here"
  return `${runs}, and that text names git behind a word the shell works out as it runs (\`${word}\`: ${kind}), so the guard could not read which command it runs`
}
export const TEXT_UNREAD_REMEDY = "Write the command the text runs plainly, as its own command, with no eval or rtk in front and no $'...' word or command output standing for a word of it, and the guard reads it then."

// #3990: the commands git ships, as git 2.51.1 lists them (`git --list-cmds=main,nohelpers`), but
// for the one the check that no mod keeps its own branch reader forbids in a mod's code. git runs
// its own command of a name before any alias of that name (measured with git 2.51.1: `git -c
// alias.status=version status` is a status), so none of these is ever an alias. A name missing
// here (the one left out, a command a later git adds) costs one question to git, and is held
// where that question cannot be asked, so no refusal may say more of such a word than that the
// guard does not know it.
export const GIT_OWN_COMMANDS: ReadonlySet<string> = new Set(
  (
    'add am annotate apply archimport archive backfill bisect blame branch bugreport bundle cat-file check-attr check-ignore check-mailmap check-ref-format checkout checkout-index cherry cherry-pick clean clone column commit commit-graph commit-tree config count-objects credential credential-cache credential-netrc credential-osxkeychain credential-store cvsexportcommit cvsimport cvsserver daemon describe diagnose diff diff-files diff-index diff-pairs diff-tree difftool fast-export fast-import fetch fetch-pack filter-branch fmt-merge-msg for-each-ref for-each-repo format-patch fsck fsck-objects gc get-tar-commit-id grep hash-object help hook http-backend http-fetch http-push imap-send index-pack init init-db instaweb interpret-trailers log ls-files ls-remote ls-tree mailinfo mailsplit maintenance merge merge-base merge-file merge-index merge-octopus merge-one-file merge-ours merge-recursive merge-recursive-ours merge-recursive-theirs merge-resolve merge-subtree merge-tree mergetool mktag mktree multi-pack-index mv name-rev notes p4 pack-objects pack-redundant pack-refs patch-id pickaxe prune prune-packed pull push quiltimport range-diff read-tree rebase receive-pack reflog refs remote remote-ext remote-fd remote-ftp remote-ftps remote-http remote-https repack replace replay request-pull rerere reset restore rev-list rev-parse revert rm send-email send-pack shell shortlog show show-branch show-index show-ref sparse-checkout stage stash status stripspace submodule subtree switch tag unpack-file unpack-objects update-index update-ref update-server-info upload-archive upload-pack var verify-commit verify-pack verify-tag version whatchanged worktree write-tree'
  ).split(' '),
)

/**
 * Whether git's settings may make a git command's first word another name for a command (#3990):
 * a word git's settings can name an alias by (letters, digits and dashes) that is no command git
 * ships. Any other first word (an option, a redirect, a value the shell fills in) is left as read.
 */
export const mayBeAlias = (sub: string | undefined): sub is string => sub !== undefined && /^[A-Za-z][A-Za-z0-9-]*$/.test(sub) && !GIT_OWN_COMMANDS.has(sub)

/** How many names the guard follows from one alias to the next (#3990). */
export const ALIAS_NAMES_MAX = 5

/**
 * An alias's value as the words git runs (#3990), split as git splits one (its split_cmdline):
 * on blanks, with single and double quotes each holding a word together and a backslash taking
 * the next character as written outside single quotes. Undefined where git refuses the value: a
 * quote left open, or a backslash at its end.
 */
export const splitAlias = (value: string): string[] | undefined => {
  const out: string[] = []
  let word = ''
  let begun = false
  let quote = ''
  for (let i = 0; i < value.length; i++) {
    const ch = value[i] as string
    if (quote === '' && /\s/.test(ch)) {
      if (begun) out.push(word)
      word = ''
      begun = false
    } else if (quote === '' && (ch === "'" || ch === '"')) {
      quote = ch
      begun = true
    } else if (ch === quote) quote = ''
    else {
      if (ch === '\\' && quote !== "'" && ++i >= value.length) return undefined
      word += value[i] as string
      begun = true
    }
  }
  if (quote !== '') return undefined
  if (begun) out.push(word)
  return out
}

// #3990: the settings whose value git runs as a program or a shell line, or that say which
// program it finds or which transport that runs one it allows, in lower case: a setting of two
// parts as written, and one with a middle part (a driver, a tool, a remote, an address) with `*`
// in that part's place. git runs most of them from commands that are no move (core.fsmonitor on
// any read of the index), so the program can be a move the guard never reads. The tools that run
// as git commands read theirs from the same settings (git svn, git p4, whose port may be a
// command to run, and git lfs, whose settings have two middle parts).
const PROGRAM_SETTINGS: ReadonlySet<string> = new Set(
  'core.fsmonitor core.hookspath core.pager core.editor core.sshcommand core.gitproxy core.askpass core.alternaterefscommand sequence.editor credential.helper credential.*.helper diff.external diff.tool diff.guitool diff.*.command diff.*.textconv merge.tool merge.guitool merge.*.driver mergetool.*.cmd mergetool.*.path mergetool.*.layout difftool.*.cmd difftool.*.path filter.*.clean filter.*.smudge filter.*.process gpg.program gpg.*.program gpg.*.defaultkeycommand uploadpack.packobjectshook gc.recentobjectshook hook.*.command interactive.difffilter imap.tunnel instaweb.httpd instaweb.browser instaweb.modulepath init.templatedir protocol.allow protocol.*.allow remote.*.receivepack remote.*.uploadpack remote.*.vcs help.browser web.browser browser.*.cmd browser.*.path man.viewer man.*.cmd man.*.path guitool.*.cmd trailer.*.command trailer.*.cmd tar.*.command submodule.*.update svn.authorsprog git-p4.port lfs.*.path lfs.*.clean lfs.*.smudge'.split(
    ' ',
  ),
)
// The sections every setting of which names a program or may: `pager.<command>`, and git send-email's.
const PROGRAM_SECTIONS: ReadonlySet<string> = new Set(['pager', 'sendemail'])
// #3990: the settings that hold an address git reaches, written the same way. The address is the
// value, but for `url.<address>.insteadOf` and its kin, where it is the middle part. An address
// names a program only where it names a transport that runs one (`ext::<command>`), and nearly
// every ordinary one holds the word git, so alone these are judged by the address, never by that
// word.
const ADDRESS_SETTINGS: ReadonlySet<string> = new Set(['remote.*.url', 'remote.*.pushurl', 'url.*.insteadof', 'url.*.pushinsteadof', 'submodule.*.url'])
// #3990: what a setting does that has git run a program for an address which names no transport
// itself, or undefined where it does none of that. Only the ext transport runs an address as a
// command, so that is: a helper named for a remote (`remote.<name>.vcs`), the ext transport allowed
// (`protocol.ext.allow`, or `protocol.allow` for every transport with no setting of its own, set
// to `always` or `user`), and a `url.` setting whose base, which git puts in front of another
// address, is an ext address (`ext:...`) or the transport's name alone (`ext`), for which the
// address itself can supply the `::` from inside square brackets. The file, ssh, http and https
// transports run no address as a command, and `never` allows nothing. `value` is undefined where
// the guard could not read it, which is taken as allowing.
const runsAddress = (key: string, value: string | undefined): string | undefined => {
  const name = key.toLowerCase()
  if (settingShape(key) === 'remote.*.vcs') return 'names a helper program for a remote'
  if (name === 'protocol.ext.allow' || name === 'protocol.allow') {
    if (value === undefined || value.includes('$') || value.includes('`')) return 'says whether the ext transport, which runs an address as a command, is allowed, in a value the guard could not read'
    if (!/^(?:always|user)$/i.test(value)) return undefined
    return name === 'protocol.allow' ? 'allows every transport with no setting of its own, among them ext, which runs an address as a command' : 'allows the ext transport, which runs an address as a command'
  }
  if (/^url\.ext(?::.*)?\.(?:insteadof|pushinsteadof)$/.test(name)) return 'puts the ext transport, which runs an address as a command, in front of an address'
  return undefined
}
// An IPv6 address as an address writes one, in square brackets, with a zone after `%` or none: a
// network interface's name, which may hold a dash or a dot (`%br-lan`, `%eth0.100`). Its `::` names
// no transport where the address stands as written: git reads a transport's name before a `::`
// only at the start of the whole address. A `url.` setting whose base is `ext` can put that name
// there, and the ext helper drops a first piece that begins `%G` or `%V`, so the command is then
// what follows the bracket; runsAddress counts that base.
const IPV6_IN_BRACKETS = /\[[0-9a-f:.]+(?:%[\w.-]+)?\]/gi

// A setting's name as the two lists above hold it.
export const settingShape = (key: string): string => {
  const parts = key.toLowerCase().split('.')
  return parts.length > 2 ? `${parts[0]}.*.${parts[parts.length - 1]}` : parts.join('.')
}

/** Whether a git setting's name is one whose value git runs as a program (#3990), whatever its capitals. */
export const namesProgram = (key: string): boolean => PROGRAM_SECTIONS.has(key.toLowerCase().split('.')[0] as string) || PROGRAM_SETTINGS.has(settingShape(key))

// The `-c` and `--config-env` settings among a git command's first `lead` words: the option, the
// setting's name, and what follows the name's `=` (`rest`: the value for `-c`, a variable's name
// for `--config-env`), which is undefined where the setting holds no `=`.
export const settingsGiven = (words: readonly string[], lead: number): { option: '-c' | '--config-env'; key: string; rest: string | undefined }[] => {
  const out: { option: '-c' | '--config-env'; key: string; rest: string | undefined }[] = []
  for (let i = 1; i < lead; i++) {
    const w = words[i] as string
    const viaEnv = w === '--config-env' || w.startsWith('--config-env=')
    if (w !== '-c' && !viaEnv) continue
    const setting = w.startsWith('--config-env=') ? w.slice('--config-env='.length) : (words[i + 1] ?? '')
    // git takes a `-c` name up to the first `=`, and a `--config-env` name up to the last.
    const cut = viaEnv ? setting.lastIndexOf('=') : setting.indexOf('=')
    out.push({ option: viaEnv ? '--config-env' : '-c', key: cut < 0 ? setting : setting.slice(0, cut), rest: cut < 0 ? undefined : setting.slice(cut + 1) })
  }
  return out
}

/**
 * Why a git command is held for a program its own settings name (#3990), whatever its word: a `-c`
 * or `--config-env` setting whose value git runs (namesProgram) where that value holds git, holds
 * what a shell fills in or works out, or sits in a variable the command does not set, so the
 * program may be a git command the guard never reads; the setting that names a remote's helper
 * program, whatever it names; a setting that holds an address (ADDRESS_SETTINGS) where the
 * address holds `::` outside an IPv6 address or cannot be read, or holds git beside a setting
 * on the same command that has git run a program for an address (runsAddress), or beside a
 * `GIT_ALLOW_PROTOCOL=` written in front of the command that lists the ext transport; and a setting
 * whose own name it cannot read. `address` marks a reason that is about an address, which is no
 * program and is told a way on of its own. Undefined where the command gives none of those: a
 * program written out that names no git runs as it would from git's files, and so does an
 * ordinary address with no such setting beside it. `lead` is how many of the command's words come before its
 * subcommand; a `-c` after that is the subcommand's own option.
 */
export type ProgramGiven = { why: string; address?: true }
export const givesGitProgram = (words: readonly string[], lead: number, env: readonly string[]): ProgramGiven | undefined => {
  const held = (why: string, address = false): ProgramGiven => (address ? { why, address: true } : { why })
  const filled = (s: string): boolean => s.includes('$') || s.includes('`')
  const given = settingsGiven(words, lead)
  // What a `--config-env` setting's variable holds, where the command sets it.
  const fromEnv = (name: string): string | undefined => [...env].reverse().find(e => e.startsWith(`${name}=`))?.slice(name.length + 1)
  // `GIT_ALLOW_PROTOCOL=` written in front of the command allows the transports it lists,
  // parted by colons, whatever git's settings say. Taken in any capitals, and as allowing where
  // a shell fills it in.
  const allowList = fromEnv('GIT_ALLOW_PROTOCOL')
  const allowedByEnv = allowList === undefined ? undefined : filled(allowList) ? runsAddress('protocol.ext.allow', undefined) : allowList.toLowerCase().split(':').includes('ext') ? runsAddress('protocol.ext.allow', 'always') : undefined
  // The first thing on the command that has git run a program for an address, where it stands
  // and what it does: a setting, or with none that variable.
  const beside =
    given.flatMap(s => {
      const does = runsAddress(s.key, s.option === '-c' ? s.rest : fromEnv(s.rest ?? ''))
      return does === undefined ? [] : [{ where: `${s.option} ${s.key}`, does }]
    })[0] ?? (allowedByEnv === undefined ? undefined : { where: 'GIT_ALLOW_PROTOCOL', does: allowedByEnv })
  for (const { option, key, rest } of given) {
    const viaEnv = option === '--config-env'
    // Whatever a shell fills in after it, a name that begins `url.` is in the section whose
    // settings all carry an address in their middle part.
    if (filled(key) && /^url\./i.test(key)) return held(`gives git a setting of its own (${option}) that names an address for git to reach, and the guard could not read all of it, because a shell fills that in as it runs, so it may be an address git runs a program from`, true)
    if (filled(key)) return held(`gives git a setting of its own (${option}) whose name the guard could not read, so it may name a program for git to run`)
    const address = ADDRESS_SETTINGS.has(settingShape(key))
    if ((!address && !namesProgram(key)) || (viaEnv && rest === undefined)) continue
    // A layout is no program: git's vimdiff mergetool builds a line from it and hands that to eval.
    const names = address ? 'an address for git to reach' : settingShape(key) === 'mergetool.*.layout' ? "a window layout, which git's mergetool puts into a line a shell evaluates" : 'a program for git to run'
    const named = `gives git a setting of its own (${option} ${key}) that names ${names}`
    let value = rest ?? ''
    if (viaEnv) {
      const set = fromEnv(value)
      if (set === undefined) return held(`${named} from a variable (${value}) whose value the guard could not read`, address)
      value = set
    }
    // The value of a setting in single quotes is filled in by the shell git starts, not the call's.
    if (filled(value)) return address ? held(`${named}, and the guard could not read all of it, because a shell fills that in as it runs, so it may be an address git runs a program from`, true) : held(`${named}, and the guard could not read which, because a shell fills that in as it runs`)
    if (address) {
      if (`${key} ${value}`.replace(IPV6_IN_BRACKETS, '[]').includes('::')) return held(`${named}, and the address holds \`::\` outside an IPv6 address in square brackets, which is how an address names a program for git to run (ext::)`, true)
      // The address is the value, and for a `url.` setting the middle part of its name as well.
      const parts = /^url\./i.test(key) ? [key.slice(4, key.lastIndexOf('.')), value] : [value]
      if (beside !== undefined && parts.some(p => /\bgit\b/i.test(p)))
        return held(`${named}, and the address holds git, and the same command ${beside.does} (${beside.where}), so git may run the address as a command, and that command may be a git command the guard does not read`, true)
      continue
    }
    // git runs `git-remote-<value>` for the remote and hands it the remote's address.
    if (settingShape(key) === 'remote.*.vcs') return held(`${named}, and git runs the helper program of that name (\`git-remote-${value}\`) with the remote's address, which the guard does not read`)
    // In any capitals: a disk that takes capitals and small letters as one finds git under `GIT`.
    // Judged by the value alone: git runs no part of a setting's name (`filter.git-crypt.smudge`).
    if (/\bgit\b/i.test(value)) return held(`${named}, and what it names holds git, so it may run a git command the guard does not read`)
  }
  return undefined
}
export const PROGRAM_SETTING_REMEDY = 'Run the git command without that setting, as its own command, and any git command the setting was to run as a command of its own, and the guard reads each then.'
/** The way on for a setting held as an address, which was to run no command of its own. */
export const ADDRESS_SETTING_REMEDY = 'Run the git command without that setting, as its own command, and the guard reads it then.'

/**
 * How a git command gives git settings the guard does not read (#3990), from the words before its
 * subcommand and the settings written in front of it: `-c`, `--config-env`, a GIT_CONFIG variable,
 * or a home folder (HOME) or settings folder (XDG_CONFIG_HOME) of its own, the two places git
 * looks for the person's settings. Undefined where it gives none.
 */
export const givesGitSettings = (lead: readonly string[], env: readonly string[]): string | undefined => {
  // A setting written out in full that names no alias, no settings file to read in and nothing of
  // git's help (which can run a near name) cannot change what a word means, and is no reason to
  // hold, unless its value is a program git runs: the word may be an alias for a command that
  // starts it.
  const plain = (setting: string | undefined): boolean => {
    const key = (setting ?? '').split('=')[0]?.toLowerCase() ?? ''
    return /^[a-z][a-z0-9-]*\.[a-z][a-z0-9-]*$/.test(key) && !['alias', 'include', 'includeif', 'help'].includes(key.split('.')[0] as string) && !namesProgram(key)
  }
  const option = lead.find((w, i) => ((w === '-c' || w === '--config-env') && !plain(lead[i + 1])) || (w.startsWith('--config-env=') && !plain(w.slice('--config-env='.length))))
  if (option !== undefined) return `gives git a setting of its own (${option.startsWith('--') ? '--config-env' : '-c'}), which the guard does not read`
  const name = env.map(s => s.slice(0, Math.max(0, s.indexOf('=')))).find(n => n.startsWith('GIT_CONFIG') || n === 'HOME' || n === 'XDG_CONFIG_HOME')
  return name === undefined ? undefined : `runs with ${name} set, which changes the settings git reads`
}

/**
 * Why a git command is held for `--config-env` written with its setting as a word of its own
 * (#3990): the guard holds that form whatever the command is and tells the session to write the
 * setting in one word. mod-kit's git reader takes the setting as the option's value, so the hold
 * rests on that decision and on no gap in the reading.
 * `lead` is how many of the command's words come before the word that reader took for the git
 * command, or all of them where it took none. Undefined where no such word stands among them;
 * the one word form (`--config-env=<name>=<variable>`) is read as written.
 */
export const settingApart = (words: readonly string[], lead: number): string | undefined =>
  words.slice(1, lead).includes('--config-env') ? 'gives git a setting through --config-env with the setting as a word of its own, a form the guard does not read, so it could not tell which git command this is' : undefined
export const SETTING_APART_REMEDY = 'Write the setting in one word, --config-env=<name>=<variable>, and the guard reads the command then.'

/**
 * A redirect written before git's own command word (#3990), and the command's words without it.
 * A shell takes a redirect anywhere in a command, and mod-kit's git reader takes the first word
 * with no dash for the git command, so with a redirect there it takes the redirect, and the
 * command the guard would judge is not the one git runs. `lead` is how many of a git command's
 * words come before the word that reader took for the git command: the first redirect among the
 * words up to and including that one is taken out, with the file it names. With no `lead` the
 * command is one whose first word is no git, and every redirect it begins with is taken out.
 * Undefined where no redirect stands there. A redirect that stands alone (`>`, `2>>`, `<`) takes
 * the next word for its file, and any other (`2>&1`) is whole.
 */
export const redirectApart = (words: readonly string[], lead?: number): { rest: string[]; redirect: string } | undefined => {
  const span = (i: number): number => {
    const at = /^\{\w+\}$/.test(words[i] ?? '') ? i + 1 : i
    return at - i + (REDIRECTS.test(words[at] ?? '') ? 2 : 1)
  }
  if (lead === undefined) {
    let i = 0
    while (redirectAt(words, i)) i += span(i)
    return i === 0 ? undefined : { rest: words.slice(i), redirect: words[0] as string }
  }
  const at = words.findIndex((_, i) => i > 0 && i <= lead && redirectAt(words, i))
  return at < 0 ? undefined : { rest: [...words.slice(0, at), ...words.slice(at + span(at))], redirect: words[at] as string }
}
/** Why a command is held for such a redirect: read without it, the command is one the guard judges, or one it could not read. */
export const redirectApartSaid = (redirect: string): string =>
  `puts a redirect (${redirect}) before git's own command word, where the guard does not read one, so it did not judge the command behind it, which may move committed work`
/** How many redirects before git's own command word the guard reads past, one at a time; a command with more is held. */
export const REDIRECTS_APART_MAX = 4
/** A command's words as text a shell reads back as those same words. */
export const wordsAsText = (words: readonly string[]): string => words.map(quotedWord).join(' ')
export const REDIRECT_APART_REMEDY = "Write the redirect after the git command's own words (git status > file), and run a merge, a rebase or any other command that moves committed work with no redirect, as its own command, and the guard reads it then."

/**
 * A command mod-kit's reader cut in two at an input descriptor copied or closed (#3990), put back
 * together, from the commands in order and the place of the first half. The reader ends a
 * command at the `&` of `<&`, so `git <&- merge x` comes as `git <` and `- merge x`: a command
 * whose last word is `<`, with a descriptor's number in front or none, and then one whose first
 * word is the descriptor (`-`, a number, a number and `-`, or a word the shell fills in). A shell
 * takes the redirect out and runs the rest as one command, which is `words`; `redirect` is the
 * redirect as written, `said` the command as written, and `last` the place of its last half,
 * since what follows may be cut again. Undefined for any other pair: a `<` a command is handed
 * as a plain word (`git grep '<'`) has no descriptor after it.
 */
export const cutAtDescriptor = (commands: readonly { words: readonly string[] }[], i: number): { words: string[]; redirect: string; said: string; last: number } | undefined => {
  const cut = (k: number): boolean => {
    const words = commands[k]?.words ?? []
    return /^\d*<$/.test(words[words.length - 1] ?? '') && /^(?:-|\d+-?|[$`].*)$/s.test(commands[k + 1]?.words[0] ?? '')
  }
  let last = i
  while (cut(last)) last++
  if (last === i) return undefined
  const halves = commands.slice(i, last + 1).map(c => c.words)
  const words = halves.flatMap((w, k) => w.slice(k === 0 ? 0 : 1, k === halves.length - 1 ? w.length : w.length - 1))
  return { words, redirect: `${halves[0]?.[halves[0].length - 1]}&`, said: halves.map(w => w.join(' ')).join('&'), last }
}
/** Why a command is held for such a redirect: read as the one command it is, it is one the guard judges, or one it could not read. */
export const redirectCutSaid = (redirect: string): string =>
  `copies or closes an input descriptor (${redirect}) among its words, where the guard's reader ends a command, so it did not judge the command as git runs it, which may move committed work`
export const REDIRECT_CUT_REMEDY = 'Write the command with no input descriptor copied or closed among its words (leave the <& and the word after it out), and run a merge, a rebase or any other command that moves committed work with no redirect, as its own command, and the guard reads it then.'
// Whether the word at `i` is a redirect as mod-kit gives one, a word of its own: of output or of
// input, a descriptor copied onto another (`2>&1`), or a descriptor the shell picks (`{fd}`)
// with its redirect in the next word.
const redirectAt = (words: readonly string[], i: number): boolean => /^(?:\d*|&)[<>]/.test(words[i] ?? '') || (/^\{\w+\}$/.test(words[i] ?? '') && /^[<>]/.test(words[i + 1] ?? ''))

/** What a refusal says of a git word that may be an alias (#3990), before the reason it could not be read. */
export const aliasWord = (sub: string): string => `${sub} is not a git command the guard knows as git's own, so git's settings may make it another name for one that moves committed work`
/**
 * Why a git word the guard does not know is held behind a command after which it cannot ask git
 * about the word (#3990). git ships commands the guard's list lacks, and nothing can change what
 * one of those means, so this says of the word only that the guard does not know it.
 */
export const unknownWordAfter = (sub: string, before: string, writes: boolean): string =>
  `${sub} is not a git command the guard knows as git's own, and it could not ask git what its settings make of the word here, because \`${before}\` runs before it in the same command${writes ? ' and writes a file, which may be one git reads its settings from' : ''}`

// The files a redirect can name that are no file on disk, so a write to one makes no settings.
const NO_FILE_TARGETS: ReadonlySet<string> = new Set(['/dev/null', '/dev/stdout', '/dev/stderr', '/dev/tty'])

/**
 * Whether a command writes a file through a redirect (#3990), from its words as mod-kit gives
 * them: a redirect that names a file is a word of its own (`>`, `>>`, `>|`, `&>`, `&>>`, `>&`,
 * `>>&`, `<>`, with a number in front or none) and the file is the word after it. mod-kit gives
 * the `!` or `|` zsh takes after one as a word or a pipe of its own, and the `<` and `>` of a
 * numbered `<>` apart, so each of those reads as one of these. One descriptor copied onto another
 * (`2>&1`, `>&2`) is one word and writes no file. A `>` the shell was handed as a plain word
 * (`echo '>' x`) reads the same, which holds more and passes nothing.
 */
export const writesThroughRedirect = (words: readonly string[]): boolean => redirectWrites(words).length > 0
/** The word each such redirect names its file by, in the order written; undefined where no word follows the redirect. */
export const redirectWrites = (words: readonly string[]): (string | undefined)[] => words.flatMap((w, i) => (/^(?:\d*|&)(?:>>?&?\|?|<>)$/.test(w) && !NO_FILE_TARGETS.has(words[i + 1] ?? '') ? [words[i + 1]] : []))

/**
 * Whether a word names one file the guard can place on disk from the word alone: nothing a shell
 * fills in, works out or matches against other names (`$`, a backquote, `*`, `?`, brackets,
 * braces, a `~` that is not the home folder, a `=` it begins with), nothing it would take for
 * part of the command line, and only printable ASCII, since a disk can take two spellings for one
 * name. The home folder written as `~`, `$HOME` or `${HOME}` in front is read (resolvePath).
 */
export const namesOneFile = (word: string): boolean => {
  const rest = word.replace(/^(?:~|\$HOME|\$\{HOME\})(?=\/|$)/, '')
  return word !== '' && !/[$`*?[\]{}()<>|!\\~]/.test(rest) && !rest.startsWith('=') && !/[^\x20-\x7e]/.test(word)
}

/**
 * The files a command leavesGitAlone takes as only reading writes by its own words (#3990), each
 * by the word that names it, and undefined where no word follows the option: sort told where to
 * put what it sorted (`-o`, `--output`, or a shortening of that), uniq given a second file,
 * which it writes, and a git command that only reads told to send what it prints to a file
 * (`--output`, which git takes whole and with no shortening, measured with git 2.51.1). Empty
 * for a command that writes none. Read loosely, toward more files and never fewer: a letter `o`
 * in a group of sort's short options is taken for `-o` though an option before it in the group
 * may take it as its value, and every word of uniq's after its first file is taken for the one
 * it writes, a long option's value written as a word of its own among them. The number after
 * uniq's `-f`, `-s` or `-w` is no file, and after `--` every word of uniq's is one.
 */
export const readerWrites = (words: readonly string[], git: { sub: string | undefined; args: readonly string[] } | undefined): (string | undefined)[] => {
  const name = (words[0] ?? '').split('/').pop() ?? ''
  if (name === 'git') {
    if (git?.sub === undefined || !GIT_READS_ONLY.has(git.sub)) return []
    return git.args.flatMap((a, i) => (a === '--output' ? [git.args[i + 1]] : a.startsWith('--output=') ? [a.slice('--output='.length)] : []))
  }
  // The command's words with each redirect and the word after it taken out.
  const own = words.filter((w, i) => !REDIRECTS.test(w) && !REDIRECTS.test(words[i - 1] ?? ''))
  const files: (string | undefined)[] = []
  if (name === 'sort')
    for (let i = 1; i < own.length && own[i] !== '--'; i++) {
      const w = own[i] as string
      const long = /^(--o[a-z]*)(?:=(.*))?$/s.exec(w)
      const short = /^-[A-Za-z]*?o(.*)$/s.exec(w)
      if (long && '--output'.startsWith(long[1] as string)) files.push(long[2] ?? own[i + 1])
      else if (!w.startsWith('--') && short) files.push(short[1] === '' ? own[i + 1] : short[1])
    }
  if (name === 'uniq') {
    const named: string[] = []
    let ended = false
    for (let i = 1; i < own.length; i++) {
      const w = own[i] as string
      if (ended || w === '-' || !w.startsWith('-')) named.push(w)
      else if (w === '--') ended = true
      else if (/^-[A-Za-z]*[fsw]$/.test(w)) i++
    }
    files.push(...named.slice(1))
  }
  return files
}
// A redirect as mod-kit gives one, a word of its own: of output, of input, or a here document.
const REDIRECTS = /^(?:\d*|&)(?:>>?&?\|?|<>|<<?<?-?|<&)$/
export const ALIAS_REMEDY = "Run the git command itself, under git's own name for it and with no setting given on the command, as its own command, and the guard reads it then."

/** How many times over the guard reads a command wrapped in commands that run it (#3990); one wrapped deeper is held. */
export const RUNS_BEHIND_MAX = 6

/** One file a move changes in the working tree, by its path inside the checkout: written from `from`, or taken away. */
export type MovedFile = { rel: string; from: string } | { rel: string; removes: true }

// What `--name-status -z --no-renames` prints, as [status, path] pairs: `M\0path\0A\0path\0`. Undefined
// where the text is not that, so a reading that went wrong is never taken for no files.
const nameStatus = (stdout: string): [string, string][] | undefined => {
  if (stdout === '') return []
  const parts = stdout.split('\0')
  if (parts.pop() !== '' || parts.length % 2 !== 0) return undefined
  const out: [string, string][] = []
  for (let i = 0; i < parts.length; i += 2) {
    const status = (parts[i] as string).replace(/^\n+/, '')
    const rel = parts[i + 1] as string
    if (!/^[AMDTU]$/.test(status) || rel === '') return undefined
    out.push([status, rel])
  }
  return out
}

/**
 * The files `git diff --name-status -z --no-renames` names (#3279), each written from `from` or,
 * deleted, taken away. Undefined where the output is not what that command prints.
 */
export const movedFiles = (stdout: string, from: string): MovedFile[] | undefined =>
  nameStatus(stdout)?.map(([status, rel]): MovedFile => (status === 'D' ? { rel, removes: true } : { rel, from }))

/**
 * The files each commit of `git log --no-walk --format=%x01%H --name-status -z --no-renames -m
 * --first-parent` changes (#3279), in the order git gives them: written from that commit, a file it
 * deleted taken away; or, with `revert`, put back to what its parent held, a file the commit added
 * taken away. Undefined where the output is not what that command prints.
 */
export const pickedFiles = (stdout: string, revert = false): MovedFile[] | undefined => {
  if (stdout !== '' && !stdout.startsWith('\u0001')) return undefined
  const out: MovedFile[] = []
  for (const block of stdout.split('\u0001').slice(1)) {
    const end = block.indexOf('\0')
    const sha = (end < 0 ? block : block.slice(0, end)).trim()
    if (!/^[0-9a-f]{40,64}$/.test(sha)) return undefined
    const entries = nameStatus(end < 0 ? '' : block.slice(end + 1).replace(/^\n+/, ''))
    if (entries === undefined) return undefined
    for (const [status, rel] of entries)
      out.push(revert ? (status === 'A' ? { rel, removes: true } : { rel, from: `${sha}^` }) : status === 'D' ? { rel, removes: true } : { rel, from: sha })
  }
  return out
}

/** The most look changing files one move may bring in and still be read one by one (#3279): each costs a read of git, about 15 ms measured on 2026-11-20. */
export const MOVE_FILES_MAX = 300

/** The most commits one cherry-pick or revert with a mainline number may name and still be read one by one (#3337): each costs one read of git, as a file above does. */
export const MAINLINE_PICKS_MAX = 50

/**
 * What a call is told when a git move in it could not be read (#3279): what it brings into the
 * working tree is unknown, never nothing, so it is held. With `remedy`, there is a way to run it the
 * guard can read, and nothing is asked of Dan.
 */
export const moveUnread = (said: string, why: string, remedy?: string): string =>
  `Blocked: before a git command moves committed work into the working tree, the design round guard asks git which files it would bring in, and for \`${said}\` it could not: ${why}. So it cannot tell whether a file that changes how the screen looks arrives. ` +
  (remedy !== undefined ? `${remedy} Nothing is asked of Dan for this.` : 'Bring the work in a way the guard can read (a merge, cherry-pick or checkout of a commit git knows here, run as its own command), or ask Dan.')

/** The card for a move that could not be read and has no other way to run it (#3279). */
export const moveUnreadCard = (said: string) => ({
  reason: `Claude wants to run \`${said}\`, which brings committed work into the project, and the design round guard could not read which files it brings in, so it cannot tell whether one changes how something looks on screen.`,
  safeWay: 'Claude brings the work in a way the guard can read, or asks you.',
})

/** What a refusal says of files held because a move brings them in (#3279), so the session knows why a command naming no file was held for one. */
export const movedSaid = (said: string): string =>
  `\`${said}\` names no file: the design round guard asked git which files it brings into the working tree, and judged each one as a checkout of that file from the commit it comes from.`

// #3279 (Dan, 2026-11-20, "Skip what is on main"): a look change already on the default branch has
// shipped, so a merge that takes the default branch in, or a rebase onto it, is not asked about it
// again under the merging branch's issue. The one exemption among the moves, and no wider than this.
// The default branch is the one the checkout records for its remote (mod-kit's reading of it), at
// the commit it last fetched (defaultBranchRef), never a name the command gives and never a local
// branch, which may be ahead of what shipped.
// A file is skipped only where the commit being taken in holds it exactly as the newest commit it
// shares with the default branch does, so whatever that commit holds beyond the default branch is
// asked about (beyondDefault): a merge of another branch, a local main that is ahead.
// Only a merge and a rebase onto an upstream are read this way. A cherry-pick, a revert, a switch,
// a checkout, a hard reset and a stash are asked as before, whatever commit they name.
// Where the default branch cannot be found, or git cannot answer, every file is asked about.

/**
 * The ref a checkout keeps its remote's default branch under, as last fetched (#3279), from the
 * branch name mod-kit's branch reader gives. None where it gives no name, or one that is not a plain
 * branch name, so nothing but one branch of the remote is ever handed to git.
 */
export const defaultBranchRef = (defaultBranch: string | null | undefined): string | undefined =>
  typeof defaultBranch === 'string' && /^[A-Za-z0-9_][A-Za-z0-9._-]*(\/[A-Za-z0-9_][A-Za-z0-9._-]*)*$/.test(defaultBranch) && !defaultBranch.includes('..') ? `refs/remotes/origin/${defaultBranch}` : undefined

/**
 * The files a merge brings in, apart (#3279): `asked`, each one the commit holds differently from the
 * newest commit it shares with the default branch (`beyond`, what git lists between the two), and
 * `shipped`, each one it holds exactly as that commit does. By the file's exact name.
 */
export const beyondDefault = (files: readonly MovedFile[], beyond: readonly MovedFile[]): { asked: MovedFile[]; shipped: MovedFile[] } => {
  const names = new Set(beyond.map(f => f.rel))
  return { asked: files.filter(f => names.has(f.rel)), shipped: files.filter(f => !names.has(f.rel)) }
}

/** What the guard's log says of look changing files a move was not asked about (#3279): the files, the command, and the commit of the default branch they were read against. */
export const onDefaultSaid = (said: string, files: readonly string[], ref: string, sha: string): string =>
  `design-round-guard: not asked about ${listed(files)}, which \`${said}\` brings in exactly as the default branch holds ${files.length === 1 ? 'it' : 'them'} (${ref} at ${sha.slice(0, 12)}): a look change already on the default branch has shipped (#3279).`

/**
 * Whether a path inside its checkout is where a settled design is committed (#1524): an HTML page, the
 * only kind make-settled.py writes, under docs/design at the checkout's top, read in any case, as the
 * Mac's disk reads it; a stylesheet or component there is judged as any is (lessons review). Such a file passes unasked while
 * the design rounds skill's own check (sealCheck) says the text the call leaves is exactly what
 * make-settled.py wrote and sealed. The check is never copied here, so what the seal covers is decided in
 * one place, the skill's design_file.py, which make-settled.py seals with (L370).
 */
export const isDesignRecord = (rel: string): boolean => /^docs\/design\/[^/].*\.html?$/i.test(rel) && !rel.split('/').includes('..')

/** The design rounds skill's check of a settled design's seal (#1524), the text on its standard input; `-I` so nothing in the folder it runs in is imported. */
export const sealCheck = (home: string): string[] => ['python3', '-I', `${home}/.claude/skills/${SKILL}/design_file.py`, '--sealed']

const SETTLED_WAYS = 'which goes through unasked when it is written with the Write tool, copied in whole by a cp alone, or put back by a git checkout or restore alone'

/** What a refusal says of a file under docs/design the seal check read as no settled design, in its words (#1524). */
export const settledNotSealed = (file: string, why: string): string =>
  `${file} is not a settled design exactly as make-settled.py wrote it (${why}), so it was judged as any look change is.`

/** What a refusal says of a file under docs/design whose text the call leaves could not be read before it runs (#1524). */
export const settledUnread = (file: string, why: string): string =>
  `The design round guard could not read what this call leaves in ${file} (${why}), so it could not tell whether it is a settled design exactly as make-settled.py wrote it, ${SETTLED_WAYS}.`

/** What a refusal says of a file under docs/design whose seal could not be checked (#1524): held, never passed. */
export const settledUnchecked = (file: string, why: string): string =>
  `Whether ${file} is a settled design exactly as make-settled.py wrote it could not be checked (${why}), so it was judged as any look change is.`

/**
 * Where a design round's own files go (#1191), said wherever an edit is held: a round's files held
 * in the project sent Claude to /design-rounds, which it was already running, so every way on led
 * back to the refusal.
 */
export const ROUND_FILES = `A design round's own working files (its builder, stylesheet, spec and switcher) go in this session's scratchpad, which the guard never holds: if this is one, write it there, naming it by its full path or after a cd there.`

/**
 * What a refusal says the held files do (L11). A change the guard read as leaving the look as it is,
 * an app's logic (#2294) or a mod message's words (#2845), whose automatic pass could not be
 * recorded is held, since a pass that cannot be kept is not made (#2348); `unrecorded`, why the
 * record failed, says that instead of a look change, which the guard never found.
 */
const heldAs = (files: readonly string[], unrecorded?: string): string =>
  unrecorded === undefined
    ? `${listed(files)} changes how the screen looks`
    : `the design round guard read ${listed(files)} ${AS_UNRECORDED} (${unrecorded})`
const AS_UNRECORDED = 'as leaving the look unchanged, but its automatic pass could not be recorded'

/** What the main session reads when a look changing edit is refused: the files, and the two ways on (plan point 3). */
export const refusal = (id: string, files: readonly string[], subjects: readonly DesignRoundSubject[], given: readonly string[] = [], unrecorded?: string): string => {
  const s = named(subjects)
  const { reasons: unread, ways } = triedFirst(given)
  return (
    `Blocked: ${heldAs(files, unrecorded)}, and ${s} has no design round Dan has settled, nor his word to skip one. ${ways.length ? `${ways.join(' ')} If it is held then too, ` : ''}Dan decides the look, so take one of these two ways on and no other. ` +
    `1. Start /design-rounds; once Dan answers ${SETTLED_YES} to its closing question, "${SETTLED_QUESTION}", asked with metadata {"source": "${SETTLED_SOURCE}", "call": "${id}", "contract": ${CONTRACT}}, look changing edits on ${s} go through. ` +
    `2. Ask Dan one AskUserQuestion, with metadata {"source": "${SKIP_SOURCE}:${id}", "onScreen": "${ON_SCREEN_HINT}", "contract": ${CONTRACT}} and the question "${SKIP_QUESTION}"; the guard words the question and its answers itself, leading with your sentence and naming the file after it, and only his own choice of ${SKIP_YES} lets look changing edits on ${s} go ahead without a round, or his ${NOT_LOOK}, when the look does not change, lets this one edit through. ` +
    unreadSaid(unread) +
    `${ROUND_FILES} ` +
    leaveIt(files)
  )
}

/** What a check with no call id reads ($.tool.check): the call would be refused, and making it says how to go on. */
export const checked = (files: readonly string[], subjects: readonly DesignRoundSubject[], unread: readonly string[] = [], unrecorded?: string): string =>
  `Blocked: ${heldAs(files, unrecorded)}, and ${named(subjects)} has no design round Dan has settled, nor his word to skip one. ` +
  unreadSaid([...triedFirst(unread).ways, ...triedFirst(unread).reasons]) +
  `Making the call itself is refused with the two ways on: /design-rounds, or asking Dan "${SKIP_QUESTION}". ${ROUND_FILES}`

/** What a subagent reads: refused like the main session, never asking Dan itself (plan point 2). */
export const agentRefusal = (files: readonly string[], subjects: readonly DesignRoundSubject[], id: string, unread: readonly string[] = [], unrecorded?: string): string => {
  const sentence = 'one plain sentence saying what on screen the change alters (which control or area, on which screen), or that nothing visible changes'
  const { reasons, ways } = triedFirst(unread)
  return (
    `Blocked: ${heldAs(files, unrecorded)}, and ${named(subjects)} has no design round Dan has settled, nor his word to skip one. A subagent never asks Dan. ` +
    (ways.length ? `${ways.join(' ')} If it is held then too, stop` : `${unreadSaid(reasons)}Stop`) +
    ` this change and report it to the main session as waiting on Dan, with this line word for word: "${SKIP_SOURCE}:${id}", and ${sentence}, which the main session's question to Dan leads with. ` +
    `The main session starts /design-rounds or asks Dan "${SKIP_QUESTION}", and once he answers, the change can be made again. ` +
    (ways.length ? unreadSaid(reasons) : '') +
    `${ROUND_FILES} ` +
    leaveIt(files)
  )
}

// The card Dan sees leads in plain words and names the file after (#1145; Dan, 2026-10-13: "I don't
// know what the file name means"). It is drawn when the call is refused, before the session has said
// what changes on screen, and a result row already drawn is not drawn again, so the plain sentence
// itself comes in the question that follows (#1138), and the card says that it will.
const CARD_LEAD = 'Claude wants to make an edit that may change how something looks on screen'

/** The card Dan sees for a refused look changing edit, drawn by mod-kit as every guard's is. */
export const card = (files: readonly string[], subjects: readonly DesignRoundSubject[], unrecorded?: string) => ({
  reason: `${unrecorded === undefined ? CARD_LEAD : `Claude wants to make an edit the design round guard read as leaving the look unchanged, but it could not record that (${unrecorded})`}, for ${named(subjects)}, which has no settled design round. The file is ${listed(files)}.`,
  safeWay: `Claude tells you in plain words what would change, then starts /design-rounds or asks whether to skip them for this issue, or whether this edit changes the look at all.`,
})

/**
 * The card when the issue or branch cannot be told, or, with `unfollowed` (#2847), when a file the
 * call writes could not be followed (a folder git cannot list, a name a pattern, variable or command's
 * output fills in, a script's own write that cannot be placed or a script that cannot be read).
 */
export const unsureCard = (files: readonly string[], unfollowed = false) =>
  unfollowed
    ? {
        reason: `${CARD_LEAD}, and the design round guard could not check where it writes. The file is ${listed(files)}.`,
        safeWay: 'Claude names each file the command writes where the guard can read it, or asks you.',
      }
    : {
        reason: `${CARD_LEAD}, and the design round guard could not tell which issue or branch it belongs to. The file is ${listed(files)}.`,
        safeWay: 'Claude checks out the issue branch, or asks you.',
      }

/** The card when the record of Dan's answers cannot be read. */
export const unreadableCard = (files: readonly string[]) => ({
  reason: `${CARD_LEAD}, and the design round guard could not read its record of your answers. The file is ${listed(files)}.`,
  safeWay: 'Claude tries again, or tells you.',
})

/**
 * Failing closed when the issue or branch cannot be told (#978: "saying so"), or, with `unfollowed`
 * (#2847), when a file the call writes could not be followed, which until #2847 was worded as the
 * issue or branch it could not tell (L11). With `merge`, the files are what a git merge brings in:
 * on a detached head that is told the way on (#3932), since a throwaway worktree has no issue's
 * branch to check out, and on a named branch the guard can tell what the default branch holds.
 */
export const unsure = (files: readonly string[], why: string, unfollowed = false, merge = false): string =>
  unfollowed
    ? `Blocked: ${UNFOLLOWED_LEAD} ${listed(files)} (${why}), so it cannot tell whether this call changes how the screen looks. ` +
      `Name each file the command writes where the guard can read it (a full path, or after a cd it can follow, never through a variable, a pattern or a command's output; a script readable, run from a folder it can follow) and try again, or ask Dan. ${ROUND_FILES}`
    : `Blocked: ${listed(files)} changes how the screen looks, and the design round guard could not tell which issue or branch it belongs to (${why}), so it cannot tell whether Dan settled its design or skipped design rounds for it. ` +
      `Check out the issue's branch (a detached head names none) and try again, or ask Dan. ${merge && why === DETACHED_HEAD ? MERGE_ON_A_NAMED_BRANCH : ''}${ROUND_FILES}`
const UNFOLLOWED_LEAD = 'the design round guard could not check where this call writes'
// mod-kit's branch reader's own words for a detached head, the one reason it gives that a named branch cures.
const DETACHED_HEAD = 'a detached head names no branch'
const MERGE_ON_A_NAMED_BRANCH = 'To run this merge, put the worktree on a throwaway named branch first (`git switch -c <name>`) and run the merge there, where the guard can tell what the default branch already holds. '

/** Failing closed when the record of Dan's answers cannot be read: never read as no answer, nor as one. */
export const unreadable = (files: readonly string[], subjects: readonly DesignRoundSubject[], why: string): string =>
  `Blocked: ${listed(files)} changes how the screen looks, and the design round guard's record of Dan's answers could not be read (${why}), so it cannot tell whether he settled a design round for ${named(subjects)}. Try again; if it keeps failing, tell Dan. ${ROUND_FILES}`

/** A write to the guard's own record: only Dan's answers may write it. */
export const forged = (path: string): string =>
  `Blocked: this would change the design round guard's own record (${path}), which only Dan's answers to its two questions may write. ` +
  `To go on, start /design-rounds, or ask Dan "${SKIP_QUESTION}" as the guard says when it refuses a look changing edit.`

/**
 * What an Edit or MultiEdit that would not apply to a file the guard would hold is told (#1954,
 * editWouldNotApply): it changes nothing, so nothing is asked of Dan, and the guard cannot read what
 * it would change, so it is sent again with the file's own text and judged as any edit is.
 */
export const stale = (file: string): string =>
  `Blocked: this edit would not apply to ${file} as it stands: the text it replaces is not in the file (after its earlier changes, for a MultiEdit), or is in it more than once without replace_all, so the design round guard cannot read what it would change. ` +
  'Read the file and send the edit again with the text it replaces exactly as the file holds it; it is judged then as any edit is. Nothing is asked of Dan for an edit that would not apply.'

// #2727: the words Claude Code fails a hook in when it heard nothing back in time, a missed heartbeat
// of its hooks worker above all (#2726), or a hook timing out, each with its time, so a path or a
// name in the failure that merely holds the word (`/w/timeout/page.tsx`) is no timeout.
const WORKER_RESTARTED = /\bno answer to a heartbeat within \d+ ?ms\b/i
const TIMED_OUT = /\btimed out after \d+ ?m?s\b/i
/**
 * Why a call the guard could not check was stopped. A failure that was a timeout says so, and that it
 * is no refusal (#2727): the same call sent again is judged as any is, where a refusal would repeat.
 * A missed heartbeat is no timeout of this guard's: Claude Code restarts the one hooks worker every
 * mod shares and fails every hook in flight, whichever mod's hook held it, so the words say that and
 * never that the guard timed out (#4591).
 */
export const cannotCheck = (why: string): string =>
  WORKER_RESTARTED.test(why)
    ? `Blocked: the design round guard could not check this call because Claude Code restarted the hooks worker every mod shares, which a slow hook in any mod can cause (${why}), so it was stopped. This is not a refusal: try the same call again; if it keeps happening, tell Dan.`
    : TIMED_OUT.test(why)
      ? `Blocked: the design round guard could not check this call because it timed out (${why}), so it was stopped. This is not a refusal: try the same call again; if it keeps timing out, tell Dan.`
      : `Blocked: the design round guard could not check this call (${why}), so it was stopped. Try again; if it keeps failing, tell Dan.`

/**
 * A call the guard passes on its tool and input alone, before reading anything (#2726): not the
 * shell, and either a tool known only to read or one carrying no file path, so it can change no file.
 * The one test judged makes first, and the one a catch answers by, so the two cannot disagree.
 */
export const passesByShape = (tool: string, input: Record<string, unknown>): boolean => tool !== 'Bash' && (READS_ONLY.has(tool) || !pathsOf(input).length)

/**
 * The tool.check hook's catch, when its hook failed (#2726): most often Claude Code replacing its
 * one hooks worker after a missed heartbeat, which fails every hook in flight at once, in every
 * agent. A call the guard passes by its shape is answered as the hook answers it, by `pass` (the
 * verdicts beneath, read and nothing run); every other call is refused naming why, as before, since
 * the guard would have had to read it. Nothing is judged again here: a rerun of the guard's reading
 * could outlast the catch's 1,000 ms, and a catch cut there lets the call run (hold.ts).
 */
export const caughtCheck = <R>(tool: string, input: Record<string, unknown>, why: string, pass: () => R): R | { decision: 'deny'; reason: string } =>
  passesByShape(tool, input) ? pass() : { decision: 'deny', reason: cannotCheck(why) }

/**
 * The tool.call hook's catch, when its hook failed before passing the call on (#2726). That hook
 * judges a subagent's call alone: the main session's, and any AskUserQuestion, it passes straight
 * on to be judged at tool.check, so those are passed on here too (`pass`), as is a subagent's call
 * the guard passes by its shape. A subagent's call the guard must read is refused naming why.
 */
export const caughtCall = <R>(call: { tool: string; agentId?: string }, input: Record<string, unknown>, why: string, pass: () => R): R | { deny: string } =>
  call.agentId === undefined || call.tool === 'AskUserQuestion' || passesByShape(call.tool, input) ? pass() : { deny: cannotCheck(why) }

/**
 * What became of a shell write the guard judged once it ran (#1296): a change to a mod's .ts hook file
 * that made it draw (from #1859 until #2845, also one that changed only a message's words), put back with what the
 * command wrote kept first (`undone`, where it is kept), or not put back, and why: no copy could be
 * kept (`unkept`), the file changed again after the command wrote it (`changed`, where the copy is),
 * putting it back failed (`failed`), or the file could not be read after the command (`unread`).
 * Only `undone` ever says the change was undone.
 */
export type ShellOutcome =
  | { file: string; undone: string }
  | { file: string; unkept: string }
  | { file: string; changed: string }
  | { file: string; failed: string; kept: string }
  | { file: string; unread: string }
// `record`, for a settled design under docs/design a script run was handed (#1593): what the change
// did is said as the page no longer being sealed, never as a mod's drawing (L11). A file that could
// not be read after says it cannot tell which.
// `as`, for a mod hook file changed in what it draws (`draws`); one the guard read as leaving the look
// unchanged whose automatic pass could not be recorded (`unrecorded`, #2845); or one changed only in a
// message's words, put back beside a change the guard refused so a refused command leaves nothing
// behind (`beside`, Dan 2026-11-12 for #2845). Each said as what the guard found, never as another (L11).
export const shellOutcome = (o: ShellOutcome, record = false, as: 'draws' | 'unrecorded' | 'beside' = 'draws'): string => {
  const did = record
    ? `left ${o.file} no settled design exactly as make-settled.py wrote it`
    : as === 'unrecorded'
      ? `changed ${o.file} in a way the guard read ${AS_UNRECORDED}`
      : as === 'beside'
        ? `changed only the words of a message in ${o.file}`
        : `changed what the mod draws in ${o.file}`
  const notUndone = `The command ran and ${did}, and that change was NOT undone:`
  const why = record
    ? 'it left no settled design exactly as make-settled.py wrote it'
    : as === 'unrecorded'
      ? `the guard read it ${AS_UNRECORDED}`
      : as === 'beside'
        ? 'it changed only the words of a message, which pass, but the rest of the command was refused, so it is put back with it, to pass when the command runs again'
        : 'it changed what the mod draws on screen'
  if ('undone' in o) return `The command ran, and its change to ${o.file} was undone: ${why}. What the command wrote there is kept at ${o.undone}.`
  if ('unkept' in o) return `${notUndone} the design round guard could not keep a copy of what the command wrote (${o.unkept}), so it left the file as the command left it.`
  if ('changed' in o) return `${notUndone} the file changed again after the command wrote it, so putting the earlier text back would lose that later change. What the command wrote is kept at ${o.changed}.`
  if ('failed' in o) return `${notUndone} putting the earlier text back failed (${o.failed}). The file still holds what the command wrote, also kept at ${o.kept}.`
  const unknown = record ? 'it is still a settled design exactly as make-settled.py wrote it' : 'it changed what the mod draws'
  return `The command ran, and the design round guard could not read ${o.file} after it (${o.unread}), so whether ${unknown} is unknown; the file was left as the command left it.`
}
/** A check after a shell write that itself failed (#1296): the command ran, and nothing was undone. */
export const shellUnchecked = (why: string): string =>
  `The command ran, but the design round guard could not check afterwards whether it changed what a mod draws or a settled design under docs/design (${why}), so nothing was undone. Check the files the command wrote, and tell Dan.`

/** What a refusal says of a settled design under docs/design a script run took away (#1593). */
export const RECORD_REMOVED = 'the command took it away'

/** What the skip question's `onScreen` asks for, as the refusal shows Claude it (#1138). */
export const ON_SCREEN_HINT = '<one plain sentence for Dan: what on screen this edit changes, which control or area on which screen, or that nothing visible changes>'
/** The longest `onScreen` the question leads with: one sentence, which the dialog shows whole. */
export const ON_SCREEN_MAX = 300

/**
 * Why the session's sentence for the skip question cannot lead it, or undefined when it can (#1138).
 * Dan, 2026-10-13: "I don't know what the file name means or what this change will do". So the
 * question never falls back to the file: no sentence, or one naming a file, is refused and nothing is
 * asked.
 */
export const onScreenProblem = (onScreen: unknown, files: readonly string[]): string | undefined => {
  const ask = `Give metadata "onScreen" as one plain sentence for Dan saying what on screen this edit changes (which control or area, on which screen, as "The Save button on the invoice screen turns blue"), or that nothing visible changes and what the edit does instead.`
  if (typeof onScreen !== 'string' || !onScreen.trim()) return `Nothing was asked: the question leads with what Dan will see change, and a file name tells him nothing. ${ask}`
  const text = onScreen.trim()
  if (text.length > ON_SCREEN_MAX) return `Nothing was asked: "onScreen" is ${text.length} characters, and the question leads with it, so keep it to one sentence of at most ${ON_SCREEN_MAX}. ${ask}`
  const bases = files.map(f => (f.split('/').pop() ?? '').toLowerCase()).filter(Boolean)
  const lower = text.toLowerCase()
  const named = [...mentionedLookFiles(text), ...bases.filter(b => lower.includes(b))]
  if (named.length) return `Nothing was asked: "onScreen" names a file (${listed([...new Set(named)])}), which tells Dan nothing; the guard names the file itself, after your sentence. ${ask}`
  return undefined
}

/** The skip question as Dan reads it (#1138): what changes on screen in the session's words, then the plan's question, then the issue and the file. */
export const skipQuestion = (onScreen: string, files: readonly string[], subjects: readonly DesignRoundSubject[]): string => {
  const said = onScreen.trim()
  const lead = /[.!?]$/.test(said) ? said : `${said}.`
  return `${lead} ${SKIP_QUESTION} This is for ${named(subjects)}; the file is ${listed(files)}.`
}

/**
 * A subject as the skip question names it when it also names `issue` (#1904): a builder's
 * worktree-agent branch, which names no issue (#1306), is read as the issue it works on, said to
 * hold for this builder only, since Dan's answer is still kept under that branch and its worktree
 * (#1740) and reaches no other checkout. Only the label changes; any other subject, or none named,
 * is as it was.
 */
export const namedByIssue = (s: DesignRoundSubject, issue: number | undefined): DesignRoundSubject =>
  issue === undefined || s.carryTo === undefined || s.repo === undefined ? s : { ...s, label: `issue #${issue} in ${s.repo} (this builder only)` }

/** Why the skip question's `issue` cannot name a builder's issue (#1904), or undefined when it can or is not given. */
export const skipIssueProblem = (issue: unknown): string | undefined =>
  issue === undefined || (typeof issue === 'number' && Number.isInteger(issue) && issue > 0)
    ? undefined
    : `${JSON.stringify(issue)} is not an issue number: give metadata "issue" as the number of the issue the refused builder works on, or leave it out to name its branch. Nothing was asked.`

export const skipOptions = (subjects: readonly DesignRoundSubject[]) => [
  { label: SKIP_YES, description: `Edits that change the look go ahead on ${named(subjects)} without a design round; the next issue asks again` },
  { label: SKIP_NO, description: 'Nothing that changes the look is edited until you settle a design round' },
  { label: NOT_LOOK, description: 'The look does not change, so only this edit goes ahead, recorded as your word; the next one is asked about again' },
]

// Dan typed an answer to the skip question instead of choosing one (#1138): said to him and to
// Claude in mod-kit's one wording ($.modkit.typedAnswer, #1145), given what stays as it was and how
// to ask again. A typed answer to the settled question is not that (#1336): see settledTypedSaid.
/** The skip question's: the refused edit and the issue stay held, and the same question is asked again. */
export const skipTyped = (files: readonly string[], subjects: readonly DesignRoundSubject[]) => ({
  still: `the edit to ${listed(files)} stays held, as do edits that change the look on ${named(subjects)}`,
  again: 'ask him the same question again, with the same metadata',
})
/** What Claude is told after Not yet, chosen or typed: nothing is recorded, and the rounds go on. */
export const settledNotYet = 'nothing is recorded. Keep going with design rounds.'

// A typed answer to the settled question counts as Not yet (#1336). It is nearly always feedback on
// the design ("not yet, there is too much dead space in the boxes", Slate, 2026-10-19), and asking
// the same question again at once handed it back to Dan before the feedback was acted on (Dan,
// 2026-10-19: "a typed response should always count as not settled"). Only choosing Settled ever
// settles, so nothing is recorded and no toast is shown, exactly as for a chosen Not yet; Claude
// takes his words as the next round's feedback.
/** What Claude is told when Dan types an answer to the settled question instead of choosing one. */
export const settledTypedSaid = (typed: string): string =>
  `Dan typed "${typed}" instead of choosing, which counts as ${SETTLED_NO}: ${settledNotYet} ` +
  'Take what he typed as the feedback for the next design round and act on it, answering anything it asks; ' +
  'ask him whether the design is settled only once he has seen that round.'

/** Dan's Not a look change, kept with the refused call (#1010): what it let through, and why. */
export const notLookWhy = (files: readonly string[]): string =>
  `Dan answered "${NOT_LOOK}" to "${SKIP_QUESTION}": this edit to ${listed(files)} does not change the look, so it went ahead with no design round.`

/** The design rounds skill's closing question as Dan reads it. */
export const settledQuestion = (subjects: readonly DesignRoundSubject[]): string =>
  `${SETTLED_QUESTION} ${SETTLED_YES} lets edits that change the look go ahead on ${named(subjects)}.`

export const settledOptions = (subjects: readonly DesignRoundSubject[]) => [
  { label: SETTLED_YES, description: `Recorded for ${named(subjects)}; edits that change the look go ahead` },
  { label: SETTLED_NO, description: 'Keep going with design rounds; nothing is recorded' },
]

/** Resolves a path as the shell would read it, from the folder the call runs in. */
export const resolvePath = (p: string, cwd: string, home: string): string => {
  let s = p
  if (s === '~' || s.startsWith('~/')) s = home + s.slice(1)
  else if (s.startsWith('$HOME/') || s.startsWith('${HOME}/')) s = home + s.slice(s.indexOf('/'))
  if (!s.startsWith('/')) s = `${cwd.replace(/\/$/, '')}/${s}`
  const out: string[] = []
  for (const seg of s.split('/')) {
    if (seg === '' || seg === '.') continue
    if (seg === '..') out.pop()
    else out.push(seg)
  }
  return '/' + out.join('/')
}
