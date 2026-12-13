// What a command may have changed with no word of it naming the file: after which commands, and
// in which folders, the watcher (watcher.ts) asks git what changed, how git's answer is read, and
// what the last answer for a subject listed. Nothing here refuses, holds or writes a line.
//
// Whether a command could have written is mod-kit's write reader's answer, never a list kept here.
// The reader gives the same empty reading for a program it knows only reads and for one handed no
// file, so each command of a call is put to it again with one more word that spells a path: the
// reader then answers a run for a script, a tool or a program it does not know, an unnamed write,
// or a command it cannot read, and nothing for a program it reads as only reading. A write the
// reader names (a copy, a redirect) calls for no reading, since the watcher judges that file by
// its name.
//
// A caller can rely on: readsAfter naming each folder once, and never the session's folder for a
// command whose own folder mod-kit could not follow, which it counts instead; a reader that marks
// no program it does not know clearing no command; statusFiles giving each name as it is on disk;
// and a subject that was never listed reading as null, which is not the same as one that listed
// nothing.
//
// This module imports only the runner (programs.ts), which registers nothing and runs nothing when
// loaded, so a count of recorded commands can load it as it is.

import type { EngineInterface } from 'claude-code'
import type { BiggerIsBetterListed } from '../types/index.d.ts'
import { started, type StartInit, type Started } from './programs.ts'

/** A program no reader knows, run on the line ahead of the command asked about. */
export const ASKS = 'bigger-is-better-asks'
/** The path a command asked about is handed. It names no file of any checkout. */
export const PATH_HANDED = '/bigger-is-better-asks/handed'

/** The git subcommands that leave the working tree as it was, after which git status is not read. */
export const GIT_READS: ReadonlySet<string> = new Set([
  'status', 'log', 'diff', 'show', 'rev-parse', 'rev-list', 'ls-files', 'ls-tree', 'ls-remote', 'cat-file', 'blame', 'grep', 'fetch', 'remote', 'describe', 'for-each-ref', 'check-ignore', 'config', 'shortlog', 'reflog', 'add', 'commit', 'push', 'tag',
])

/** The most changed and new files of one checkout the guard follows. Past it a reading is not judged. */
export const LISTED_MAX = 5000
/** The most subjects a session keeps a listing for. Past it the one listed longest ago is dropped, and reads as never listed. */
export const LISTED_SUBJECTS_MAX = 50

// ---- Which commands are followed by a reading ----

const quoted = (word: string) => `'${word.replace(/'/g, `'\\''`)}'`

/**
 * The line the write reader is asked about one command with: a program no reader knows handed a
 * path, then the command's own words handed the same path. Each word is quoted whole, so a
 * redirect, a heredoc's opening or a variable in it is a plain word to the reader.
 */
export const asked = (words: readonly string[]): string => `${ASKS} ${PATH_HANDED}\n${[...words, PATH_HANDED].map(quoted).join(' ')}`

/** One command of a call, as mod-kit's `pipeline` gives it. */
export type Ran = { words: string[]; env?: string[]; unread?: string; arithmetic?: true; folder?: string | null }
/** What mod-kit's `writes` gives for the whole call, as far as it is read here. */
export type Read = { unnamed: { into?: string; folder?: string }[] }

/**
 * Whether one command may have changed a file none of its words name, by the write reader's own
 * reading of it. A reader that does not mark the program no reader knows marks none, so nothing it
 * says clears a command.
 */
export async function mayChange($: EngineInterface, c: Ran, cwd: string, home: string): Promise<boolean> {
  if (c.arithmetic === true || c.words.length === 0) return false
  if (c.unread !== undefined) return true
  // Asked only whether the program writes, which no folder changes: the path it is handed is
  // absolute, so the folder given here places nothing.
  const w = await $.modkit.writes({ command: asked(c.words), cwd: c.folder ?? cwd, home })
  const runs = w.runs ?? []
  if (!runs.some(r => r.script === ASKS && r.unknown === true)) return true
  return runs.some(r => r.script !== ASKS) || w.unnamed.length > 0 || (w.unread ?? []).length > 0
}

/** What a command ran in a folder mod-kit could not follow comes to: nowhere git can be asked about it. */
const UNFOLLOWED = Symbol('unfollowed')

/**
 * The folder a git command acts in: where its -C points, read from the folder the command runs in,
 * or that folder. Null where the command runs in a folder mod-kit could not follow and its -C does
 * not name one from the root.
 */
export const gitFolder = (git: { dir?: string | undefined }, c: Ran, cwd: string): string | null => {
  if (git.dir?.startsWith('/')) return git.dir
  if (c.folder === null) return null
  const ran = c.folder ?? cwd
  return git.dir === undefined ? ran : `${ran}/${git.dir}`
}

// Where git is asked after one command: a folder, null where the command calls for no reading, or
// UNFOLLOWED where it may have changed a file and the folder it ran in is not known. That folder
// is never taken to be the session's.
async function readAfter($: EngineInterface, c: Ran, cwd: string, home: string): Promise<string | null | typeof UNFOLLOWED> {
  const git = await $.modkit.git({ words: c.words, ...(c.env !== undefined ? { env: c.env } : {}) })
  if (git !== undefined) {
    if (git.sub === undefined || GIT_READS.has(git.sub)) return null
    return gitFolder(git, c, cwd) ?? UNFOLLOWED
  }
  if (!(await mayChange($, c, cwd, home))) return null
  return c.folder === null ? UNFOLLOWED : (c.folder ?? cwd)
}

/**
 * The folders git is asked about once a call has returned, each once: where a command that may
 * have changed a file no word names ran, where a git command that can change the working tree
 * ran or was pointed, and where a write the reader could not name lands. `unfollowed` counts the
 * commands that call for a reading in a folder mod-kit could not follow: no folder stands in for
 * theirs, so what they changed is for the caller to say is not judged.
 */
export async function readsAfter($: EngineInterface, w: Read, commands: readonly Ran[], cwd: string, home: string): Promise<{ dirs: string[]; unfollowed: number }> {
  const dirs = new Set<string>()
  let unfollowed = 0
  // A run the whole call is read as making is its own command's, which the loop below reads where
  // that command ran. A write it cannot name is read where it lands.
  for (const u of w.unnamed) {
    const at = u.folder ?? cwd
    dirs.add(u.into === undefined ? at : u.into.startsWith('/') ? u.into : `${at}/${u.into}`)
  }
  for (const c of commands) {
    const at = await readAfter($, c, cwd, home)
    if (at === UNFOLLOWED) unfollowed += 1
    else if (at !== null) dirs.add(at)
  }
  return { dirs: [...dirs], unfollowed }
}

// ---- What git says changed ----

/** How git is asked what changed in a checkout: every new file by its own name, each name as it is on disk, no lock taken. */
export const statusArgv = (root: string): string[] => ['git', '--no-optional-locks', '-C', root, 'status', '--porcelain', '-z', '--untracked-files=all']

/** How git is started for a reading. A hook hands in step.ts's `ran`, which says what the runner cannot. */
export type Runner = (argv: readonly string[], init: StartInit) => Promise<Started>

/**
 * git's answer to one reading of `root`. A git still running after `timeoutMs` is ended by the
 * engine, which rejects. With no `run` handed in the runner is called as it is, and a failure to
 * keep where git was found is said by nobody.
 */
export async function statusRun($: EngineInterface, root: string, timeoutMs: number, run?: Runner): Promise<Started> {
  const init = { timeoutMs }
  return run !== undefined ? run(statusArgv(root), init) : (await started($, statusArgv(root), init)).r
}

/** A file git status lists. `isNew` marks one git does not track. */
export type Changed = { path: string; isNew: boolean }

/** The file each entry of `git status --porcelain -z` names, a rename or a copy by where it went. */
export const statusFiles = (z: string): Changed[] => {
  const out: Changed[] = []
  const entries = z.split('\0')
  for (let i = 0; i < entries.length; i++) {
    const entry = entries[i] as string
    if (entry.length < 4) continue
    const state = entry.slice(0, 2)
    out.push({ path: entry.slice(3), isNew: state === '??' })
    // A rename or a copy is followed by an entry of its own for where it came from.
    if (/[RC]/.test(state)) i++
  }
  return out
}

// ---- What the last reading listed ----

// The engine lists what a module keeps from the words of its reference, so the plugin is spelled out here.
const listedRef = { plugin: 'bigger-is-better', key: 'listed' } as const

const listedIn = (kept: unknown): BiggerIsBetterListed => {
  const out: BiggerIsBetterListed = {}
  if (typeof kept !== 'object' || kept === null || Array.isArray(kept)) return out
  for (const [subject, files] of Object.entries(kept)) if (Array.isArray(files)) out[subject] = files.filter((f): f is string => typeof f === 'string')
  return out
}

/** The files the last reading of a subject listed this session, or null where it has had none. */
export async function listedOf($: EngineInterface, subject: string): Promise<string[] | null> {
  const all = listedIn((await $.state.get(listedRef)).value)
  return Object.prototype.hasOwnProperty.call(all, subject) ? (all[subject] as string[]) : null
}

/** Keeps what a reading of a subject listed, in place of what the reading before it did. */
export async function keepListed($: EngineInterface, subject: string, files: readonly string[]): Promise<void> {
  const all = listedIn((await $.state.get(listedRef)).value)
  // Taken out before it is put back, so the subject just read is the newest kept.
  delete all[subject]
  all[subject] = [...files]
  const next = Object.entries(all)
  await $.state.set(listedRef, Object.fromEntries(next.slice(Math.max(0, next.length - LISTED_SUBJECTS_MAX))))
}
