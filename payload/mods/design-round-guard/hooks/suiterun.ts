import type { EngineInterface } from 'claude-code'
import type { DesignRoundPending, DesignRoundSubject } from '../types/index.d.ts'
import { CONTRACT, NOT_LOOK, SETTLED_QUESTION, SETTLED_SOURCE, SETTLED_YES, SKIP_QUESTION, SKIP_SOURCE, SKIP_YES, isSwiftUI, listed, lookKindIn, mentionsStore, notLookWhy, quotedWord, type RunCommand } from './rules.ts'
import { errorText } from './mod-kit/skew.ts'

const SUITE_FILE = /^test-[^/]*\.sh$/
const BASH = /^(?:.*\/)?bash$/
const PLAIN_FLAG = /^-[euvx]+$/
const REDIRECT_WORD = /^(?:\d*[<>]|&>)/
const PROCESS_SUBSTITUTION = /^\d*[<>]\(/
const REDIRECT_TAKES_THE_NEXT_WORD = /^(?:\d*(?:>>?[|!]?|>&|<>?|<&)|&>>?[|!]?)$/
const ENDS_THE_COMMAND = /[;\n)]|(?<![<>])\||(?<![<>])&(?!>)/
const NOT_AS_TYPED = /[$`*?[\]{}~\\'"\s]/
const NOT_COMMITTED = /^0+$/
const MOVED_TO_BACKGROUND = /^Command (?:running in background with ID|was manually backgrounded by user with ID|did not complete within its \S+ timeout and was moved to the background|was moved to the background)/
const STATUS = ['status', '--porcelain=v2', '--branch', '-z', '--untracked-files=all', '--no-renames']
const MASK = '\u0000'
const STARTS = String.raw`(?:^|[;\n]|(?<![<>&])&&?|(?<![<>|])\|[|&]?)\s*(?:(?:do|then|else|if|elif|while|until|time|!|\{)\s+|\(\s*)*`
const BASH_WORD = String.raw`(?:(?:[\w./~-]*/)?bash\s+(?:-[enuvx]+\s+)*)?`
const FOR_LOOP = new RegExp(`${STARTS}for\\s+([A-Za-z_]\\w*)\\s+in\\s([^;\\n|&<>(){}$\`\\\\${MASK}]*?)\\s*[;\\n]\\s*do\\s`, 'g')
const LOOP_END = /[;\n]\s*done\b/
const LOOP_WORD = /for\s+[A-Za-z_]\w*\s+in\s/
const ENDS_ALONE = /^[ \t]*(?:$|[;\n]|\|\||&(?!>))/
const SIMPLE_EXPANSION = /\$\{[^\s;{}`]*\}/g
const NEVER_ALONE = /\$\{|`|\b(?:exec|case|coproc)\b/
const OPENS = /\b(?:if|while|until|select|for)\b|\{(?=\s|$)/g
const CLOSES = /;[ \t]*(?:(?:fi|done)\b|\})/g
const DEFINES = /\(\s*\)/
const WORD_STARTS = '(?<![^\\s;&|(){}`])'
const WORD_ENDS = '(?![^\\s;&|(){}<>`])'
const RUNS_LATER_OR_RENAMES = ['exec', 'eval', 'source', 'function', 'alias', 'builtin', 'command', 'enable', 'hash', 'trap', 'set', 'shopt', 'setopt', 'unsetopt', 'emulate', 'autoload', 'functions', 'typeset', 'declare', 'disable']
const TAKES_AWAY_A_NAME = ['unalias', 'unfunction', 'unhash', 'unset', 'rehash']
const LOADS_OR_RUNS_AGAIN = ['zmodload', 'sched', 'fc', 'r']
const MOVES_UNFOLLOWED = ['chdir']
const SETS_A_NAME_IT_IS_HANDED = ['export', 'readonly', 'local', 'private', 'integer', 'float', 'let', 'read', 'getopts', 'vared', 'getln', 'zparseopts', 'zstyle', 'zformat', 'zregexparse', 'mapfile', 'readarray']
const CHANGES_WHAT_RUNS = new RegExp(`${WORD_STARTS}(?:${[...RUNS_LATER_OR_RENAMES, ...TAKES_AWAY_A_NAME, ...LOADS_OR_RUNS_AGAIN, ...MOVES_UNFOLLOWED].join('|')}|\\.)${WORD_ENDS}`)
const WORDS_AND_REDIRECTS = String.raw`(?:[^;&|\n<>]|[<>](?:&\|?|\|)?|&(?=>))`
const SETS_A_NAME_NOT_TYPED = new RegExp(`${WORD_STARTS}(?:${SETS_A_NAME_IT_IS_HANDED.join('|')})${WORD_ENDS}(?=${WORDS_AND_REDIRECTS}*?[ \\t](?!$|[-;&|)\\s]|[A-Za-z_]\\w*(?:\\+?=|${WORD_ENDS})))`)
const REDIRECT_ANYWHERE = String.raw`[<>]+(?:&\|?|[|!])?\s*(?:\([^()\n]*\)|[^\s;&|()<>]+)`
const FLAG_OR_REDIRECT = String.raw`(?:\s+-[^\s<>]+|\s+(?:\d+|&)?${REDIRECT_ANYWHERE}|&?${REDIRECT_ANYWHERE})`
const PRINTS_INTO_A_NAME = new RegExp(`${WORD_STARTS}(?:printf${FLAG_OR_REDIRECT}*?\\s+-[A-Za-z]*v|print${WORD_ENDS}${WORDS_AND_REDIRECTS}*?\\s-[A-Za-z]*v)`)
const SHELL_READS =
  /(?<![\w$])(?:PATH|ENV|BASH_ENV|SHELLOPTS|BASHOPTS|PS4|PROMPT4|IFS|CDPATH|FPATH|MODULE_PATH|GLOBIGNORE|EXECIGNORE|POSIXLY_CORRECT|NULLCMD|READNULLCMD|ZDOTDIR|ARGV0|HISTCHARS|LD_\w+|DYLD_\w+)(?!\w)/
const ZSH_READS = new RegExp(`${WORD_STARTS}(?:path|cdpath|fpath|module_path|histchars)(?![^\\s;&|(){}<>\`=+[])`)
const ZSH_TABLES = new RegExp(`${WORD_STARTS}(?:aliases|galiases|saliases|functions|commands|options|nameddirs|dis_\\w+|\\w+_functions)(?:\\+?=|\\[)`)
const FORCED_INTO_A_NAME = '::='
const COMMENT_MAY_START = /[\s;&|()`]/
const QUOTES_UNTOLD_IN_BRACES = /['"\\`$]/
const QUOTES_UNTOLD_IN_BRACKETS = /['"\\`#]|\bcase\b/
const RECORD_NAME = /design-round-guard_/
const ENDS_A_WORD = /[\s;&|(){}<>`]/
const ENDS_A_BRACE_WORD = /[\s;&|()<>]/
const BODY_GROUPS = /[(){}`]|\b(?:if|then|else|elif|fi|while|until|case|esac|select|function|coproc)\b/
const NESTED = /\b(?:do|done)\b/
const REDIRECTS_ON = /[<>]\s*$/
const LAST_WORD = /\$\{?_(?!\w)/
const ECHOES = /^\s*echo\s/
const PLAIN_PRINTF = /^\s*printf\s+(?:["'](?:[^-"'\\]|\\[A-Za-z0-9\\])|[A-Za-z0-9%=/.:_+@,^])/
const ARRAY = /[\w\]]\+?=\(/g
const NAMES_A_SUITE = /(?:^|[^\w.-])test-[^/\s"';&|()<>]*\.sh(?![\w.-])/
const LONE_AMPERSAND = /(?<![&<>|])&(?![&>])/g
export const SUITE_STATUS_MS = 10_000
export const SUITE_KEPT_MAX = 200
export const SUITE_NAMED_MAX = 10

type Ran = Awaited<ReturnType<EngineInterface['tool']['call']>>
type Unread = { unread: string }
type Kept = string | null | Unread
type Row = { committed: boolean }
export type SuiteState = { head: string; rows: Map<string, Row> }
type Before = { tree: string; state: SuiteState; texts: Map<string, Kept> } | { tree: string; unread: string }
type Change = { tree: string; rel: string; before: string | null; after: string | null }
type Noted = { before: Map<string, Before>; watched: boolean }
type Seen = { changed: Change[]; held?: Change[]; notes: string[] }
export type SuiteStatus = (tree: string) => Promise<{ exitCode: number; stdout: string; stderr: string; isStdoutTruncated?: boolean }>
export type SuiteIo = {
  stat: (path: string) => Promise<{ kind: string; isLink?: boolean } | undefined>
  tree: (path: string) => Promise<string | null>
  textNow: (path: string) => Promise<string | undefined>
  status: SuiteStatus
}
export const suiteStatusArgv = (tree: string): string[] => ['git', '--no-optional-locks', '-C', tree, ...STATUS]
export type SuiteDeps = {
  subjects: (tree: string) => Promise<{ subjects: DesignRoundSubject[] } | { why: string }>
  answered: (subject: DesignRoundSubject) => Promise<boolean>
  passed: (foundDigest: string) => Promise<boolean>
  status: SuiteStatus
  textNow: (path: string) => Promise<string | undefined>
  committed: (path: string, tree: string, head: string) => Promise<{ text: string } | { why: string }>
  waiting: () => Promise<DesignRoundPending | undefined>
  called: () => Promise<{ key: string; call: string }>
  wait: (pending: DesignRoundPending) => Promise<void>
  card: (reason: string, safeWay: string) => Promise<void>
  drawnBefore: () => SuiteCard | undefined
}
export type SuiteCard = { reason: string; safeWay: string }
export type SuiteCall = { id: string; tool: string; agent: boolean; background: boolean; command: string }

const noted = new WeakMap<object, Noted>()
const said = (err: unknown): string => errorText(err, 'design-round-guard')
const isUnread = (kept: Kept): kept is Unread => typeof kept === 'object' && kept !== null
const looks = (tree: string, rel: string): boolean => lookKindIn(`${tree}/${rel}`, tree) !== null
const escaped = (text: string): string => text.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')

const bracesExpand = (text: string): boolean => {
  for (let at = text.indexOf('{'); at >= 0; at = text.indexOf('{', at + 1)) {
    if (text[at - 1] === '$') continue
    let braces = 1
    let brackets = 0
    let lists = false
    for (let k = at + 1; k < text.length && braces > 0; k++) {
      const ch = text[k] as string
      if (ch === '(') brackets++
      else if (ch === ')' && brackets > 0) brackets--
      else if (brackets === 0 && ENDS_A_BRACE_WORD.test(ch)) break
      else if (ch === '{') braces++
      else if (ch === '}') braces--
      else if (braces === 1 && (ch === ',' || (ch === '.' && text[k + 1] === '.'))) lists = true
      if (braces === 0 && lists) return true
    }
  }
  return false
}

const CONTINUES = '\\\n'
const linesJoined = (typed: string): string => {
  if (!typed.includes(CONTINUES)) return typed
  let out = ''
  let quote = ''
  for (let at = 0; at < typed.length; at++) {
    const ch = typed[at] as string
    if (quote === "'") {
      if (ch === "'") quote = ''
      out += ch
    } else if (ch === '\\' && at + 1 < typed.length) {
      if (typed[at + 1] !== '\n') out += ch + typed[at + 1]
      at++
    } else {
      if (ch === quote) quote = ''
      else if (quote === '' && (ch === '"' || ch === "'")) quote = ch
      out += ch
    }
  }
  return out
}

const unquoted = (line: string): { bare: string; flat: string; words: string; sure: boolean } => {
  let bare = ''
  let flat = ''
  let words = ''
  let quote = ''
  let sure = !line.includes('<<') && !(line.includes('`') && line.includes('\\'))
  const inWord = (ch: string): string => (ENDS_A_WORD.test(ch) ? MASK : ch)
  const notReadAsText = (at: number): boolean => {
    if (line[at + 1] === '{') {
      const close = line.indexOf('}', at)
      return close < 0 || QUOTES_UNTOLD_IN_BRACES.test(line.slice(at + 2, close))
    }
    if (line[at + 1] !== '(') return false
    let depth = 0
    for (let k = at + 1; k < line.length; k++) {
      if (line[k] === '(') depth++
      else if (line[k] === ')' && --depth === 0) return QUOTES_UNTOLD_IN_BRACKETS.test(line.slice(at + 2, k)) || bracesExpand(line.slice(at + 2, k))
    }
    return true
  }
  for (let at = 0; at < line.length; at++) {
    const ch = line[at] as string
    if (quote === "'") {
      if (ch === "'") quote = ''
      else {
        flat += ch
        words += inWord(ch)
      }
      bare += MASK
    } else if (ch === '\\' && at + 1 < line.length) {
      flat += line[at + 1]
      words += inWord(line[at + 1] as string)
      bare += MASK + MASK
      at++
    } else if (quote === '"') {
      if (ch === '"') quote = ''
      else {
        if (ch === '`' || (ch === '$' && notReadAsText(at))) sure = false
        flat += ch
        words += inWord(ch)
      }
      bare += MASK
    } else if (ch === '"' || ch === "'") {
      if (bare.endsWith('$')) sure = false
      quote = ch
      bare += MASK
    } else {
      if (ch === '#' && (bare === '' || COMMENT_MAY_START.test(bare[bare.length - 1] as string))) sure = false
      bare += ch
      flat += ch
      words += ch
    }
  }
  return { bare, flat, words, sure: sure && quote === '' }
}

const withoutArrays = (bare: string): string => {
  let out = bare
  for (const found of bare.matchAll(ARRAY)) {
    const start = (found.index ?? 0) + found[0].length
    if (out[start - 1] === MASK) continue
    let depth = 1
    let end = start
    while (end < out.length && depth > 0) {
      if (out[end] === '(') depth++
      else if (out[end] === ')') depth--
      end++
    }
    out = out.slice(0, start - 1) + MASK.repeat(end - start + 1) + out.slice(end)
  }
  return out
}

const times = (text: string, found: RegExp): number => [...text.matchAll(found)].length
const nameIn = (name: string): RegExp => new RegExp(`${escaped(name)}(?![\\w.-])`, 'g')

const insideAnother = (before: string): boolean => {
  const text = before.replace(SIMPLE_EXPANSION, found => MASK.repeat(found.length))
  if (NEVER_ALONE.test(text)) return true
  let depth = 0
  let level = ''
  for (const ch of text) {
    if (ch === '(') depth++
    else if (ch === ')' && depth === 0) return true
    else if (ch === ')') depth--
    level += depth === 0 && ch !== ')' ? ch : MASK
  }
  if (depth > 0) return true
  const opens = times(level, OPENS)
  return opens > 0 && (level.includes('\n') || opens !== times(level, CLOSES))
}

const loopOnlyRunsItsWord = (line: string, bare: string, starts: number, from: number, word: string): boolean => {
  const end = LOOP_END.exec(bare.slice(from))
  if (!end) return false
  const body = bare.slice(from, from + end.index)
  if (NESTED.test(body)) return false
  if (BODY_GROUPS.test(body.replace(SIMPLE_EXPANSION, found => MASK.repeat(found.length)))) return false
  if (new RegExp(`\\$(?!\\{?${word}\\b|\\?)`).test(line.slice(from, from + end.index))) return false
  if (insideAnother(bare.slice(0, starts)) || !ENDS_ALONE.test(bare.slice(from + end.index + end[0].length))) return false
  const used = new RegExp(`\\$\\{?${word}\\b`, 'g')
  if (times(line.slice(from + end.index + end[0].length), used) > 0) return false
  const run = new RegExp(`^\\s*${BASH_WORD}(?:"\\$\\{?${word}\\}?"|\\$\\{?${word}\\}?)(?=$|\\s)`)
  const pieces = body.split(/([;\n|&])/)
  let at = from
  for (let k = 0; k < pieces.length; k += 2) {
    const piece = pieces[k] as string
    const starts = at
    const raw = line.slice(starts, starts + piece.length)
    at += piece.length + 1
    const uses = times(raw, used)
    if (uses === 0) continue
    if (k > 0 && REDIRECTS_ON.test(pieces[k - 2] as string)) return false
    const runs = uses === 1 ? run.exec(raw) : null
    if (runs && typedHandsNothing(bare.slice(starts + runs[0].length))) continue
    if (runs) return false
    const bothStreamsSent = pieces[k + 1] === '&' && (pieces[k + 2] ?? '').startsWith('>')
    const prints = ECHOES.test(piece) || PLAIN_PRINTF.test(raw)
    if (prints && !/[<>]/.test(piece) && pieces[k + 1] !== '|' && !bothStreamsSent && !raw.includes('`')) continue
    return false
  }
  return true
}

const handsNothing = (words: readonly string[], from: number): boolean => {
  for (let at = from; at < words.length; at++) {
    const word = words[at] as string
    if (!REDIRECT_WORD.test(word) || PROCESS_SUBSTITUTION.test(word)) return false
    if (REDIRECT_TAKES_THE_NEXT_WORD.test(word)) at++
  }
  return true
}

const typedHandsNothing = (bareBehind: string): boolean => {
  const ends = ENDS_THE_COMMAND.exec(bareBehind)
  return handsNothing((ends ? bareBehind.slice(0, ends.index) : bareBehind).split(/\s+/).filter(word => word !== ''), 0)
}

const namedOnlyWhereRun = (typed: string, word: string, name: string): boolean => {
  if (typed.includes('`') && typed.includes('\\')) return false
  const line = linesJoined(typed)
  const { bare: masked, flat, words, sure } = unquoted(line)
  const bare = withoutArrays(masked)
  if (!sure || bracesExpand(masked) || DEFINES.test(bare) || LAST_WORD.test(line) || line.includes(FORCED_INTO_A_NAME)) return false
  if (CHANGES_WHAT_RUNS.test(words) || SETS_A_NAME_NOT_TYPED.test(words) || PRINTS_INTO_A_NAME.test(words) || ZSH_READS.test(words) || ZSH_TABLES.test(words) || SHELL_READS.test(flat)) return false
  const named = nameIn(name)
  const run = new RegExp(`${STARTS}(?:[A-Za-z_]\\w*=[^\\s;&|<>()]*\\s+)*${BASH_WORD}${escaped(word)}(?=$|[\\s;&|)])`, 'g')
  let placed = 0
  for (const ran of bare.matchAll(run)) {
    if (!typedHandsNothing(bare.slice((ran.index ?? 0) + ran[0].length))) return false
    placed++
  }
  for (const loop of bare.matchAll(FOR_LOOP)) {
    const at = loop.index ?? 0
    if (loopOnlyRunsItsWord(line, bare, at + loop[0].search(LOOP_WORD), at + loop[0].length, loop[1] as string)) placed += times(loop[2] as string, named)
  }
  return placed > 0 && times(flat, named) === placed
}

export const plainSuiteRun = (c: RunCommand, run: { word: string }, path: string, line: string): boolean => {
  const name = path.slice(path.lastIndexOf('/') + 1)
  if (!SUITE_FILE.test(name) || NOT_AS_TYPED.test(run.word)) return false
  if (c.second || c.unread !== undefined || c.substitution || c.xargs || c.found !== undefined || c.program !== undefined || c.language !== undefined || (c.behind?.length ?? 0) > 0) return false
  if (!namedOnlyWhereRun(line, run.word, name)) return false
  if (c.script === undefined) return c.words[0] === run.word && handsNothing(c.words, 1)
  const at = c.words.indexOf(run.word)
  return !c.script.stdin && c.script.files[0] === run.word && at >= 1 && handsNothing(c.words, at + 1) && BASH.test(c.words[0] ?? '') && c.words.slice(1, at).every(word => PLAIN_FLAG.test(word))
}

export const mayRunOn = (typed: string): boolean => {
  const command = linesJoined(typed)
  const { bare, sure } = unquoted(command)
  const text = sure ? bare : command
  const at = [...text.matchAll(LONE_AMPERSAND)].map(found => found.index ?? 0)
  return at.length > 0 && !(at.length === 1 && text.slice((at[0] as number) + 1).trim() === 'wait')
}

export const readSuiteStatus = (out: string): SuiteState | Unread => {
  let head: string | undefined
  const rows = new Map<string, Row>()
  for (const row of out.split('\0')) {
    if (row.startsWith('# branch.oid ')) head = row.slice('# branch.oid '.length)
    else if (row.startsWith('? ')) {
      if (!row.endsWith('/')) rows.set(row.slice(2), { committed: false })
    } else if (row.startsWith('1 ')) {
      const fields = row.split(' ')
      if (fields.length < 9) return { unread: 'git status gave a row with too few parts' }
      rows.set(fields.slice(8).join(' '), { committed: !NOT_COMMITTED.test(fields[6] as string) })
    } else if (row.startsWith('u ')) {
      const fields = row.split(' ')
      if (fields.length < 11) return { unread: 'git status gave a row with too few parts' }
      rows.set(fields.slice(10).join(' '), { committed: true })
    } else if (row !== '' && !row.startsWith('# ')) return { unread: 'git status gave a row the guard does not read' }
  }
  return head === undefined ? { unread: 'git status named no commit the checkout stands on' } : { head, rows }
}

const stateOf = async (status: SuiteStatus, tree: string): Promise<SuiteState | Unread> => {
  try {
    const r = await status(tree)
    if (r.exitCode !== 0) return { unread: `git status exited ${r.exitCode}: ${r.stderr.trim().split('\n')[0] || 'with no message'}` }
    if (r.isStdoutTruncated) return { unread: 'git status listed more than could be read whole' }
    return readSuiteStatus(r.stdout)
  } catch (err) {
    return { unread: `git status could not be run: ${said(err)}` }
  }
}

const keptText = async (textNow: SuiteIo['textNow'], path: string): Promise<Kept> => {
  try {
    return (await textNow(path)) ?? null
  } catch (err) {
    return { unread: said(err) }
  }
}

const stateBefore = async (status: SuiteStatus, tree: string, textNow: SuiteIo['textNow']): Promise<Before> => {
  const state = await stateOf(status, tree)
  if ('unread' in state) return { tree, unread: state.unread }
  const rels = [...state.rows.keys()].filter(rel => looks(tree, rel))
  if (rels.length > SUITE_KEPT_MAX) return { tree, unread: `${rels.length} screen files there already differ from the newest commit, more than the ${SUITE_KEPT_MAX} whose text the guard keeps` }
  const texts = new Map<string, Kept>()
  for (const rel of rels) texts.set(rel, await keptText(textNow, `${tree}/${rel}`))
  return { tree, state, texts }
}

export const suiteReadInFull = (text: string | undefined): boolean => text === undefined || mentionsStore(text) || RECORD_NAME.test(text)

export const suiteLeftUnread = async (io: SuiteIo, asks: object, c: RunCommand, run: { word: string }, path: string, folder: string | undefined, line: string): Promise<boolean> => {
  if (folder === undefined || !plainSuiteRun(c, run, path, line)) return false
  let tree: string | null
  try {
    const kind = await io.stat(path)
    if (kind?.kind !== 'file' || kind.isLink === true) return false
    tree = await io.tree(path)
    if (tree === null || tree !== (await io.tree(folder))) return false
    if (suiteReadInFull(await io.textNow(path))) return false
  } catch {
    return false
  }
  const entry = noted.get(asks) ?? { before: new Map<string, Before>(), watched: false }
  noted.set(asks, entry)
  const before = entry.before.get(tree) ?? (await stateBefore(io.status, tree, io.textNow))
  entry.before.set(tree, before)
  return !('unread' in before)
}

export const suiteWatched = <V extends object>(asks: object, id: string, verdict: V): V => {
  const entry = noted.get(asks)
  if (!entry?.before.size || !id || !('pass' in verdict)) return verdict
  entry.watched = true
  return { ...verdict, watch: (verdict as { watch?: unknown[] }).watch ?? [] }
}

const LOOK_AGAIN = 'Look at what the run left with git status, and tell Dan if a screen file changed.'
const NOT_CHECKED = 'it is unread, never unchanged'
const UP_TO_THEN = 'the design round guard checked only the screen files changed by then, and what the run changes after this is not checked. When it has ended, look at what it left with git status, and tell Dan if a screen file changed.'
export const suiteUnreadBefore = (tree: string, why: string): string =>
  `The design round guard could not read how the screen files of ${tree} stood before the test suite ran (${why}), so it read the suite's own text first, as it does any script's, and what changed there while the suite ran was not checked: ${NOT_CHECKED}. ${LOOK_AGAIN}`
export const suiteUnreadAfter = (tree: string, why: string): string =>
  `The design round guard could not read how the screen files of ${tree} stood after the test suite ran (${why}), so what changed there while it ran was not checked: ${NOT_CHECKED}. ${LOOK_AGAIN}`
export const suiteCommitMoved = (tree: string, was: string, now: string): string =>
  `The newest commit moved in ${tree} while the test suite ran, from ${was} to ${now}. The design round guard still compared the screen files that differ from the newest commit with how they stood before the run, but what the commits themselves changed was not checked: ${NOT_CHECKED}. Compare the two commits with git -C ${quotedWord(tree)} diff --stat ${was} ${now}, and tell Dan if a screen file changed.`
const fewOf = (files: readonly string[]): string[] => (files.length > SUITE_NAMED_MAX ? [...files.slice(0, SUITE_NAMED_MAX), `${files.length - SUITE_NAMED_MAX} more`] : [...files])
export const suiteUnreadFiles = (files: readonly string[]): string =>
  `The design round guard could not read ${listed(fewOf(files))} before or after the test suite ran, so whether the run changed ${files.length === 1 ? 'it' : 'them'} was not checked: ${NOT_CHECKED}. ${LOOK_AGAIN}`
export const SUITE_STILL_RUNNING = `The test suite was still running when this call returned, so ${UP_TO_THEN}`
export const SUITE_MAY_RUN_ON = `The line puts a command in the background with &, so the test suite may still have been running when this call returned: ${UP_TO_THEN}`
export const suiteCut = (command: string, why: string): string | undefined =>
  NAMES_A_SUITE.test(command)
    ? `The command ran, but the design round guard's look afterward was cut short (${why}). The command names a test file, so if it ran a test suite, the screen files changed while the test suite ran were not checked: ${NOT_CHECKED}. ${LOOK_AGAIN}`
    : undefined
export const cutLook = async <R>(replay: () => R | Promise<R>, e: Record<string, unknown>, why: string, otherwise: (why: string) => string): Promise<R> => {
  const r = await replay()
  const got = r as { deny?: unknown; context?: readonly string[] }
  if (e.tool !== 'Bash' || got.deny !== undefined) return r
  const cut = suiteCut(String(e.command ?? ''), why)
  return { ...r, context: [...(got.context ?? []), ...(cut === undefined ? [] : [cut]), otherwise(why)] } as R
}
export const suiteUnchecked = (why: string): string => `The test suite ran, but the design round guard's look at the screen files changed while it ran failed (${why}), so nothing was checked. ${LOOK_AGAIN}`
export const SUITE_COMPARES =
  'The design round guard compares the checkout before and after the run, so it cannot tell whether the suite changed a file or somebody else working in that checkout did. No file it found changed while the suite ran was put back: each stands as it was found after the run. Do not stage, commit or push it, and build nothing on it, until Dan has accepted it.'
export const suiteUnheld = (why: string): string =>
  `The design round guard found that, and then its look failed (${why}), so the change could not be held for Dan: nothing waits on him, no card was drawn, and whatever else changed was not checked. Each file named is already in the checkout as the run left it. Tell Dan which files changed, and do not stage, commit or push them, or build on them, until he has accepted the change.`
const SUITE_CARD_CHANGED = 'file that may change how something looks on screen changed while a test suite ran, and the design round guard cannot tell whether the suite or somebody else in that checkout changed it'
const suiteCardLead = (before: SuiteCard | undefined): string => (before === undefined ? `A ${SUITE_CARD_CHANGED}` : `${before.reason} Beside that, a ${SUITE_CARD_CHANGED}`)
const UNTIL_ACCEPTED = 'Nothing is run again until you answer. The file stays uncommitted until you accept the change.'
const UNTIL_ACCEPTED_BESIDE = 'Nothing is run again until you answer. What the run changed stays uncommitted until you accept it.'
const asksWhatToDo = (before: SuiteCard | undefined): string =>
  before === undefined ? `Claude tells you which file changed and asks what to do with it. ${UNTIL_ACCEPTED}` : `${before.safeWay} Claude tells you what the run changed too, and asks what to do with it. ${UNTIL_ACCEPTED_BESIDE}`
const ALREADY_THERE = 'is already in the checkout, as the run left it, so nothing is to be made again'
const alone = (files: readonly string[]): boolean => files.length === 1
const theFilesAre = (files: readonly string[]): string => `${alone(files) ? 'The file is' : 'The files are'} ${listed(fewOf(files))}.`
const tellDan = (files: readonly string[]): string =>
  alone(files)
    ? 'Tell Dan which file changed (a subagent reports it to the main session, which tells him), and do not stage, commit or push it until he has accepted the change.'
    : 'Tell Dan which files changed (a subagent reports them to the main session, which tells him), and do not stage, commit or push them until he has accepted the change.'
const SUITE_ON_SCREEN = '<one plain sentence for Dan: what on screen the change alters, which control or area on which screen, or that nothing visible changes>'
const named = (subjects: readonly DesignRoundSubject[]): string => listed(subjects.map(s => s.label))
const looksChanged = (files: readonly string[]): string => `${listed(fewOf(files))} ${files.length === 1 ? 'changes' : 'change'} how the screen looks`
const mayStay = (files: readonly string[]): string => `${listed(fewOf(files))} may be staged and committed`
const staysOnlyOnce = (files: readonly string[]): string =>
  `${mayStay(files)} only once he answers ${SETTLED_YES} to its closing question, or ${SKIP_YES} or ${NOT_LOOK} when asked that. Any other answer leaves the change waiting on him.`

export const SUITE_HELD_KINDS = ['unsure', 'unreadable', 'missing'] as const
type HeldAs = {
  unsure: { unsure: string[]; why: string }
  unreadable: { unreadable: { files: string[]; subjects: DesignRoundSubject[]; why: string } }
  missing: { missing: { files: string[]; subjects: DesignRoundSubject[]; notNamedBefore?: DesignRoundSubject[] } }
}
type Held = HeldAs[(typeof SUITE_HELD_KINDS)[number]]

export const suiteSaid = (held: Held, call: { id: string; agent: boolean }, joined: boolean, before?: SuiteCard): { reason: string; safeWay: string; text: string } => {
  if ('unsure' in held)
    return {
      reason: `${suiteCardLead(before)}. The guard could not tell which issue or branch the file belongs to either. ${theFilesAre(held.unsure)}`,
      safeWay: asksWhatToDo(before),
      text: `${looksChanged(held.unsure)}, and the design round guard could not tell which issue or branch ${alone(held.unsure) ? 'it belongs' : 'they belong'} to (${held.why}), so it cannot tell whether Dan settled ${alone(held.unsure) ? 'its' : 'their'} design or skipped design rounds for ${alone(held.unsure) ? 'it' : 'them'}. The change ${ALREADY_THERE}. ${tellDan(held.unsure)}`,
    }
  if ('unreadable' in held)
    return {
      reason: `${suiteCardLead(before)}. The guard could not read its record of your answers either. ${theFilesAre(held.unreadable.files)}`,
      safeWay: asksWhatToDo(before),
      text: `${looksChanged(held.unreadable.files)}, and the design round guard's record of Dan's answers could not be read (${held.unreadable.why}), so it cannot tell whether he settled a design round for ${named(held.unreadable.subjects)}. The change ${ALREADY_THERE}. ${tellDan(held.unreadable.files)}`,
    }
  const { files, subjects } = held.missing
  const lead = `${looksChanged(files)}, and ${named(subjects)} has no design round Dan has settled, nor his word to skip one. The change ${ALREADY_THERE}.`
  const ways = joined
    ? `The answer the refusal above asks Dan for, from /design-rounds or "${SKIP_QUESTION}", decides this too, under the same id (${call.id}): ${staysOnlyOnce(files)}`
    : call.agent
      ? `A subagent never asks Dan. Stop, leave ${listed(fewOf(files))} as the run left it, and report it to the main session as waiting on Dan, with this line word for word: "${SKIP_SOURCE}:${call.id}", and one plain sentence saying what on screen the change alters (which control or area, on which screen), or that nothing visible changes, which the main session's question to Dan leads with. The main session starts /design-rounds or asks Dan "${SKIP_QUESTION}", and ${staysOnlyOnce(files)}`
      : `What waits on Dan is whether it may stay: he decides the look, so take one of these two ways on and no other. ` +
        `1. Start /design-rounds; once Dan answers ${SETTLED_YES} to its closing question, "${SETTLED_QUESTION}", asked with metadata {"source": "${SETTLED_SOURCE}", "call": "${call.id}", "contract": ${CONTRACT}}, ${mayStay(files)}. ` +
        `2. Ask Dan one AskUserQuestion, with metadata {"source": "${SKIP_SOURCE}:${call.id}", "onScreen": "${SUITE_ON_SCREEN}", "contract": ${CONTRACT}} and the question "${SKIP_QUESTION}"; the guard words the question and its answers itself, leading with your sentence and naming the file after it, and once he chooses ${SKIP_YES}, or ${NOT_LOOK} when the look does not change, ${mayStay(files)}.`
  const onCard = before === undefined ? subjects : (held.missing.notNamedBefore ?? subjects)
  const asksOrSkips = 'then starts /design-rounds or asks whether to skip them for this issue, or whether'
  return {
    reason: `${suiteCardLead(before)}${onCard.length ? `, for ${named(onCard)}, which has no settled design round` : ''}. ${theFilesAre(files)}`,
    safeWay:
      before === undefined
        ? `Claude tells you in plain words what changed, ${asksOrSkips} the change alters the look at all. ${UNTIL_ACCEPTED}`
        : joined
          ? `Claude tells you in plain words what would change and what the run changed, ${asksOrSkips} any of it changes the look at all. ${UNTIL_ACCEPTED_BESIDE}`
          : `${before.safeWay} Claude tells you in plain words what the run changed too, ${asksOrSkips} the change alters the look at all. ${UNTIL_ACCEPTED_BESIDE}`,
    text: `${lead} ${ways}`,
  }
}

export const suiteWords = (waiting: DesignRoundPending) => {
  const found = waiting.found
  if (found === undefined) return undefined
  const there = listed(fewOf(found.files))
  const rest = waiting.files.filter(file => !found.files.includes(file))
  const beside = (edit: (files: string) => string, change: string): string => (rest.length ? `${edit(listed(rest))}, and ${change}` : change)
  const staysUncommitted = `the change to ${there}, already in the checkout as the run left it, is not to be staged, committed or pushed until Dan has accepted it`
  return {
    shown: [...rest, ...fewOf(found.files)],
    why: notLookWhy(rest, there),
    again: (resend: (files: readonly string[]) => string): string =>
      `${rest.length ? `${resend(rest)} ` : ''}` +
      (waiting.agent
        ? `The change to ${there} was found after a subagent's test run and ${ALREADY_THERE}: tell that agent, or a new one, that ${mayStay(found.files)} now.`
        : `The change to ${there} ${ALREADY_THERE}: ${mayStay(found.files)} now.`),
    roundFirst: `The change to ${there} ${ALREADY_THERE}: do not stage, commit or push it until he answers ${SETTLED_YES}.`,
    notLook: beside(
      files => `this one edit to ${files} goes ahead`,
      `the change to ${there} stays as the run left it (for an hour, a run of the same command that leaves the same content there is not asked about again, and one that leaves anything else is)`,
    ),
    through: beside(files => `the edit to ${files} goes through, so make it again`, `the change to ${there} may stay: ${mayStay(found.files)}, with nothing made again.`),
    blocked: beside(files => `the edit to ${files} stays blocked`, staysUncommitted),
    unrecorded: `Beside that, ${staysUncommitted}.`,
    typed: (subjects: string) => ({
      still: `${beside(files => `the edit to ${files} stays held`, staysUncommitted)}, and edits that change the look on ${subjects} stay held`,
      again: 'ask him the same question again, with the same metadata',
    }),
    options: <O extends { label: string; description: string }>(given: O[]): O[] =>
      rest.length ? given : given.map(option => (option.label === NOT_LOOK ? { ...option, description: 'The look does not change, so the change stays, recorded as your word; a different change is asked about again' } : option)),
  }
}

export const suiteNamed = (c: { rel: string; before: string | null; after: string | null }): string => `${c.rel} was ${c.before === null ? 'made' : c.after === null ? 'taken away' : 'changed'} while the test suite ran.`
export const suiteNamedEach = (found: readonly { rel: string; before: string | null; after: string | null }[]): string[] => {
  const more = found.length - SUITE_NAMED_MAX
  if (more <= 0) return found.map(suiteNamed)
  return [...found.slice(0, SUITE_NAMED_MAX).map(suiteNamed), `${more} more screen ${more === 1 ? 'file differs' : 'files differ'} from how ${more === 1 ? 'it' : 'they'} stood before the run and ${more === 1 ? 'is' : 'are'} not named here: git status lists ${more === 1 ? 'it' : 'them'}.`]
}
const JOB_ID_SAID =
  /^Command (?:running in background with ID: |was manually backgrounded by user with ID: |(?:did not complete within its \S+ timeout and )?was moved to the background \(ID: )([a-z0-9]{6,12})(?![\w-])/
const suiteJobId = (field: unknown, firstLine: string): string | undefined => (typeof field === 'string' ? field : JOB_ID_SAID.exec(firstLine)?.[1])
export const suiteJob = (task: string | undefined): string =>
  task !== undefined ? `The run goes on in the background as job ${task}.` : "The run goes on in the background, and its job's id is not known to the design round guard."
const SAYS_WITHHELD = 'withheld with this refusal'
const RUN_AGAIN = 'Once Dan has answered, run the test suite again to read its result.'
const READ_THE_JOB = "Once Dan has answered, read the job's output for the test suite's result, or run the test suite again where the job cannot be read."

export const suiteEnded = (ran: { isError?: unknown; result?: unknown }): string => {
  if (ran.isError === true) return 'The command reported an error.'
  const result = typeof ran.result === 'object' && ran.result !== null ? (ran.result as { stdout?: unknown; interrupted?: unknown }) : undefined
  if (result?.interrupted === true) return 'The command was interrupted before it ended.'
  if (result?.interrupted === false && typeof result.stdout === 'string') return 'The command ended without an error.'
  return 'How the command ended is not known: its result came back in a form the design round guard does not read.'
}

const suiteResultUnknown = (saidAbove: boolean): string =>
  saidAbove
    ? 'As said above, what the command printed is withheld, so whether the test suite itself passed is not known from this refusal.'
    : `What the command printed is ${SAYS_WITHHELD}, so whether the test suite itself passed is not known from it.`

const changesIn = async (deps: SuiteDeps, before: Exclude<Before, { unread: string }>, now: SuiteState): Promise<{ changed: Change[]; unread: string[] }> => {
  const changed: Change[] = []
  const unread: string[] = []
  const rels = new Set([...before.texts.keys(), ...[...now.rows.keys()].filter(rel => looks(before.tree, rel))])
  for (const rel of rels) {
    const path = `${before.tree}/${rel}`
    const after = await keptText(deps.textNow, path)
    let was = before.texts.get(rel)
    if (was === undefined) {
      const tracked = now.rows.get(rel)?.committed === true
      if (!tracked && now.head === before.state.head) was = null
      else {
        const held = await deps.committed(path, before.tree, before.state.head)
        was = 'text' in held ? held.text : tracked ? { unread: held.why } : null
      }
    }
    if (isUnread(was) || isUnread(after)) {
      unread.push(rel)
      continue
    }
    if (was === after) continue
    if (lookKindIn(path, before.tree) === 'swift' && !isSwiftUI(`${was ?? ''}\n${after ?? ''}`)) continue
    changed.push({ tree: before.tree, rel, before: was, after })
  }
  return { changed, unread }
}

const withNotes = (r: Ran, notes: readonly string[]): Ran => {
  if (!notes.length) return r
  if (r.deny !== undefined) return { ...r, deny: `${r.deny} ${notes.join(' ')}` } as Ran
  return { ...r, context: [...(r.context ?? []), ...notes] } as Ran
}

const foundDigest = async (held: readonly Change[]): Promise<string> => {
  const written = JSON.stringify(held.map(c => [`${c.tree}/${c.rel}`, c.after] as const).sort((a, b) => (a[0] < b[0] ? -1 : a[0] > b[0] ? 1 : 0)))
  const bytes = new Uint8Array(await crypto.subtle.digest('SHA-256', new TextEncoder().encode(written)))
  return `sha256:${[...bytes].map(b => b.toString(16).padStart(2, '0')).join('')}`
}

const looked = async (deps: SuiteDeps, entry: Noted, ran: Ran, r: Ran, call: SuiteCall, seen: Seen): Promise<Ran> => {
  const result = ran as { result?: unknown; text?: unknown }
  const task = (result.result as { backgroundTaskId?: unknown } | undefined)?.backgroundTaskId
  const printed = String(result.text ?? '').trimStart()
  const moved = MOVED_TO_BACKGROUND.test(printed)
  const running = call.background || typeof task === 'string' || moved
  const jobId = running ? suiteJobId(task, printed) : undefined
  const job = running ? suiteJob(jobId) : undefined
  const { notes, changed } = seen
  let compared = false
  for (const before of entry.before.values()) {
    if ('unread' in before) {
      notes.push(suiteUnreadBefore(before.tree, before.unread))
      continue
    }
    const now = await stateOf(deps.status, before.tree)
    if ('unread' in now) {
      notes.push(suiteUnreadAfter(before.tree, now.unread))
      continue
    }
    compared = true
    if (now.head !== before.state.head) notes.push(suiteCommitMoved(before.tree, before.state.head, now.head))
    const found = await changesIn(deps, before, now)
    changed.push(...found.changed)
    if (found.unread.length) notes.push(suiteUnreadFiles(found.unread))
  }
  if (compared && running) notes.push(SUITE_STILL_RUNNING)
  else if (compared && mayRunOn(call.command)) notes.push(SUITE_MAY_RUN_ON)

  const held: Change[] = []
  const lacking: DesignRoundSubject[] = []
  const trees: string[] = []
  const unknown: { files: string[]; why: string[] } = { files: [], why: [] }
  const unreadable: { files: string[]; subjects: DesignRoundSubject[]; why: string[] } = { files: [], subjects: [], why: [] }
  const placed = new Map<string, Awaited<ReturnType<SuiteDeps['subjects']>>>()
  for (const c of changed) {
    const at = placed.get(c.tree) ?? (await deps.subjects(c.tree))
    placed.set(c.tree, at)
    let open: DesignRoundSubject[] = []
    if ('why' in at) {
      unknown.files.push(c.rel)
      if (!unknown.why.includes(at.why)) unknown.why.push(at.why)
    } else
      try {
        for (const subject of at.subjects) if (!(await deps.answered(subject))) open.push(subject)
      } catch (err) {
        unreadable.files.push(c.rel)
        for (const subject of at.subjects) if (!unreadable.subjects.some(x => x.key === subject.key)) unreadable.subjects.push(subject)
        if (!unreadable.why.includes(said(err))) unreadable.why.push(said(err))
        open = at.subjects
      }
    if (!('why' in at) && !open.length) continue
    held.push(c)
    if (!trees.includes(c.tree)) trees.push(c.tree)
    for (const subject of open) if (!lacking.some(x => x.key === subject.key)) lacking.push(subject)
  }
  seen.held = held
  const left = held.length ? await foundDigest(held) : ''
  if (!held.length || (await deps.passed(left))) return withNotes(r, r.deny !== undefined && job !== undefined ? [...notes, job] : notes)

  const earlier = r.deny === undefined ? undefined : await deps.waiting()
  const rels = held.map(c => c.rel)
  const before = r.deny === undefined ? undefined : deps.drawnBefore()
  let told: ReturnType<typeof suiteSaid>
  if (unknown.files.length) told = suiteSaid({ unsure: unknown.files, why: unknown.why.join('; ') }, call, false, before)
  else if (unreadable.files.length) told = suiteSaid({ unreadable: { files: unreadable.files, subjects: unreadable.subjects, why: unreadable.why.join('; ') } }, call, false, before)
  else {
    const notNamedBefore = lacking.filter(x => !earlier?.subjects.some(waits => waits.key === x.key))
    for (const subject of earlier?.subjects ?? []) if (!lacking.some(x => x.key === subject.key)) lacking.push(subject)
    for (const tree of earlier?.trees ?? []) if (!trees.includes(tree)) trees.push(tree)
    const files = [...(earlier?.files ?? []), ...rels.filter(rel => !earlier?.files.includes(rel))]
    const { key, call: text } = await deps.called()
    await deps.wait({ id: call.id, tool: call.tool, files, subjects: lacking, trees, key, call: text, ...(call.agent ? { agent: true as const } : {}), found: { files: rels, digest: left } })
    told = suiteSaid({ missing: { files: rels, subjects: lacking, ...(earlier === undefined ? {} : { notNamedBefore }) } }, call, earlier !== undefined, before)
  }
  await deps.card(told.reason, told.safeWay)
  const ended = [job ?? suiteEnded(ran), suiteResultUnknown(r.deny?.includes(SAYS_WITHHELD) === true), jobId === undefined ? RUN_AGAIN : READ_THE_JOB]
  const saidByTheLookBefore = (r.context ?? []).filter(note => !(ran.context ?? []).includes(note))
  return { deny: [...(r.deny === undefined ? [] : [r.deny]), ...suiteNamedEach(held), SUITE_COMPARES, told.text, ...saidByTheLookBefore, ...notes, ...ended].join(' ') } as Ran
}

export const suiteChecked = async (deps: SuiteDeps, asks: object, ran: Ran, r: Ran, call: SuiteCall): Promise<Ran> => {
  const entry = noted.get(asks)
  if (!entry?.watched) return r
  noted.delete(asks)
  if (ran.deny !== undefined) return r
  const seen: Seen = { changed: [], notes: [] }
  try {
    return await looked(deps, entry, ran, r, call, seen)
  } catch (err) {
    const left = seen.held ?? seen.changed
    return withNotes(r, left.length ? [...suiteNamedEach(left), suiteUnheld(said(err)), ...seen.notes] : [suiteUnchecked(said(err))])
  }
}
