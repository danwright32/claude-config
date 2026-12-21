// The bigger is better guard's record files, and the one way any feature of the mod writes or reads
// them: where they are kept, what every line carries, the shell calls that write, read and rotate
// them, and the mod's own failure line. The first half is pure, so the mod's tests and the
// repository's shell suite (tests/test-bigger-is-better-records.sh, which runs these scripts against a
// real /bin/sh) read the same words the mod runs. The second half is what a feature calls.
//
// The files, in a folder beside ~/.claude and never inside it, so the sync never carries them and
// no mod's store is touched by reading them:
// - decisions.jsonl: every offer made and every choice Dan gave. Never rotated: it is what the
//   reviews count from, and a few dozen lines a day stay small.
// - events.jsonl: what the mod did that is no decision (loaded, an offer refused, a picker refused
//   or left unanswered). Moved aside whole at a session start once it is over ROTATE_BYTES, into
//   rotated/, and nothing is deleted.
// - errors.jsonl: the mod's own failures, each written by a call of its own, so the failure of a
//   write to one of the other two is still kept.
// - archive.jsonl: a record moved out of the mod's store, under its store key, whole but for the
//   words Dan typed, which no record file keeps. Appended to, and a line is dropped once it is
//   ARCHIVE_KEEP_DAYS old.

import type { EngineInterface } from 'claude-code'
import type {} from '../types/index.d.ts'
import { GUARD_SAID, MOD } from './feature.ts'
import { errorText } from './mod-kit/skew.ts'
import { FolderGone, started } from './programs.ts'

/** The variable that moves every record file, for a test or a proof run. The engine needs a variable's name written out where it is read, so overrideOf below spells this same name as a literal. */
export const DIR_ENV = 'CLAUDE_BIGGER_IS_BETTER_DIR'
const HOME_DIR = '.claude-bigger-is-better'
export const DIR_SHOWN = `~/${HOME_DIR}`
export const DECISIONS = 'decisions.jsonl'
export const EVENTS = 'events.jsonl'
export const ERRORS = 'errors.jsonl'
export const ARCHIVE = 'archive.jsonl'

/** The format every line is written in. A reader that meets a larger number reads what it knows and never refuses the file. */
export const FORMAT = 1

/**
 * Where the files are kept (`dir`), and how a sentence names the folder (`shown`); or why it cannot
 * be had. An empty value is unset, as a shell's ${VAR:-default} reads it. A value that is no
 * absolute path is refused: never resolved against whatever folder the engine runs in, and never
 * replaced by the real folder, so a proof run that set the variable wrongly fails and says why.
 */
export const recordFolder = (home: string, set: string | undefined): { dir: string; shown: string } | { why: string } => {
  if (set) {
    if (!set.startsWith('/')) return { why: `${DIR_ENV} names ${set}, which is not an absolute path` }
    const dir = set.replace(/\/+$/, '') || '/'
    return { dir, shown: dir }
  }
  if (!home) return { why: 'HOME is not set' }
  return { dir: `${home}/${HOME_DIR}`, shown: DIR_SHOWN }
}

const OWN_KEYS = new Set(['v', 'kind', 'at', 'session', 'headless'])

/**
 * One line of a record file. Whatever the line is about comes after what every line carries
 * (OWN_KEYS), and can never replace one of them. `headless` is null where the session's start never
 * said, which is a different fact from false.
 */
export const lineOf = (kind: string, atMs: number, session: string, headless: boolean | null, rest: Record<string, unknown>): Record<string, unknown> => ({
  v: FORMAT,
  kind,
  at: new Date(atMs).toISOString(),
  session,
  headless,
  ...Object.fromEntries(Object.entries(rest).filter(([k]) => !OWN_KEYS.has(k))),
})

/** Appends its stdin to a file, making the folder first. Appended, never read and written whole, so two sessions writing at once cannot lose each other's lines. */
export const APPEND_SCRIPT = 'mkdir -p "$1" && cat >> "$2"'

/** The call that appends one line, handed on stdin, to `file` in `dir`. */
export const appendArgv = (dir: string, file: string): string[] => ['/bin/sh', '-c', APPEND_SCRIPT, MOD, dir, `${dir}/${file}`]

/** The events file is moved aside at a session start once it is over this many bytes. */
export const ROTATE_BYTES = 4 * 1024 * 1024

/** The name a rotation gives the file it moves aside: the time and the session, so two can never share one. */
export const rotationStamp = (atMs: number, session: string): string =>
  `${new Date(atMs).toISOString().replace(/[:.]/g, '-')}-${session.replace(/[^A-Za-z0-9-]/g, '-')}`

/**
 * The rotation, one sh call. Arguments: the folder, the stamp and the size. The events file is
 * renamed whole into rotated/<stamp>.events.jsonl, so nothing is copied and nothing deleted, and a
 * line being appended as it moves lands in one file or the other. A file another session moved
 * first is no error; a rename that fails while the file is still too big is, and leaves it where
 * it was. The decisions and errors files are never named here.
 */
export const ROTATE_SCRIPT = [
  'd=$1; stamp=$2; max=$3',
  'f=$d/events.jsonl; r=$d/rotated',
  'big() { [ -f "$f" ] && [ "$(($(wc -c < "$f")))" -gt "$max" ]; }',
  'big || exit 0',
  'mkdir -p "$r" || exit 1',
  'to=$r/$stamp.events.jsonl',
  'if [ -e "$to" ]; then echo "$to already exists, so the events file was left where it is" >&2; exit 1; fi',
  'if e=$(mv "$f" "$to" 2>&1); then exit 0; fi',
  'if big; then echo "$e" >&2; exit 1; fi',
  'exit 0',
].join('\n')

/** The call that rotates the events file in `dir`. */
export const rotateArgv = (dir: string, stamp: string): string[] => ['/bin/sh', '-c', ROTATE_SCRIPT, MOD, dir, stamp, String(ROTATE_BYTES)]

/** Prints a record file whole, and nothing where there is none yet. */
export const READ_SCRIPT = 'if [ -e "$1" ]; then cat "$1"; fi'

/** The call that prints `file` in `dir`. */
export const readArgv = (dir: string, file: string): string[] => ['/bin/sh', '-c', READ_SCRIPT, MOD, `${dir}/${file}`]

/**
 * Prints each session among $2 onward that an events file in the folder $1 holds a line of, one to
 * a line, the files moved aside by a rotation included. A session counts only where a line is its
 * own, named at the head of the line as lineOf writes it, never where another session's line
 * names it further in. The file being written to is read first, since a session at work has a
 * line there. A file that cannot be read fails the call: a session whose lines were not read must
 * never pass for one that wrote none. Each session is a word of letters, digits and dashes.
 */
export const SEEN_SCRIPT = [
  'd=$1; shift',
  'for s in "$@"; do',
  '  for f in "$d/events.jsonl" "$d"/rotated/*.events.jsonl; do',
  '    [ -f "$f" ] || continue',
  '    grep -q -e "^{\\"v\\":[0-9]*,\\"kind\\":\\"[^\\"]*\\",\\"at\\":\\"[^\\"]*\\",\\"session\\":\\"$s\\"" "$f"; rc=$?',
  '    if [ "$rc" -eq 0 ]; then printf "%s\\n" "$s"; break; fi',
  '    if [ "$rc" -ne 1 ]; then echo "$f could not be read" >&2; exit 1; fi',
  '  done',
  'done',
  'exit 0',
].join('\n')

/** The call that prints which of `sessions` the events files in `dir` hold a line of. */
export const seenArgv = (dir: string, sessions: readonly string[]): string[] => ['/bin/sh', '-c', SEEN_SCRIPT, MOD, dir, ...sessions]

/** A line of the archive file is dropped once it is this many days old. */
export const ARCHIVE_KEEP_DAYS = 365

// The awk both halves of the pruning run: `at` is when a line was written, read from the head
// lineOf gives it, and `strip` takes every list named typed out of a line, with the comma beside
// it. A line with no such head, or whose list has no end, is kept as it is.
const PRUNE_AWK = String.raw`
function strip(s,   i, j, n, c, depth, instr, esc) {
  while ((i = index(s, "\"typed\":[")) > 0) {
    depth = 0; instr = 0; esc = 0; n = length(s)
    for (j = i + 8; j <= n; j++) {
      c = substr(s, j, 1)
      if (instr) { if (esc) esc = 0; else if (c == "\\") esc = 1; else if (c == "\"") instr = 0 }
      else if (c == "\"") instr = 1
      else if (c == "[") depth++
      else if (c == "]") { depth--; if (depth == 0) break }
    }
    if (j > n) return s
    if (substr(s, j + 1, 1) == ",") j++
    else if (substr(s, i - 1, 1) == ",") i--
    s = substr(s, 1, i - 1) substr(s, j + 1)
  }
  return s
}
function at(s) { return match(s, /^\{"v":[0-9]+,"kind":"[^"]*","at":"[^"]*"/) ? substr(s, RSTART + RLENGTH - 25, 24) : "" }
function old(s,   a) { a = at(s); return a != "" && a < cut }
`

/**
 * The pruning of the archive file, one sh call. Arguments: the folder, and the time before which a
 * line is dropped, as lineOf writes one. A line older than that is dropped, and a list of words
 * Dan typed is taken out of any line that still holds one. Where no line needs either, the file is
 * not touched. Otherwise it is moved aside and its kept lines are appended to a new file, so a line
 * another session appends meanwhile lands in one file or the other, and one that lands in the file
 * moved aside after it was read is carried over before that file is removed. A file left aside by
 * a run that was stopped is carried over whole first: its lines may then be there twice, and none
 * is lost. Prints how many lines it dropped or changed.
 */
export const ARCHIVE_PRUNE_SCRIPT = [
  'd=$1; cut=$2',
  'f=$d/archive.jsonl; t=$d/archive.jsonl.pruning',
  `prog='${PRUNE_AWK}'`,
  'carry() { awk -v cut="$cut" "$prog"\'{ if (!old($0)) print strip($0) }\' >> "$f"; }',
  'if [ -e "$t" ]; then carry < "$t" || exit 1; rm "$t" || exit 1; fi',
  '[ -f "$f" ] || { echo 0; exit 0; }',
  'n=$(awk -v cut="$cut" "$prog"\'{ if (old($0) || index($0, "\\"typed\\":[")) n++ } END { print n + 0 }\' "$f") || exit 1',
  '[ "$n" -gt 0 ] || { echo 0; exit 0; }',
  'mv "$f" "$t" || exit 1',
  'read=0',
  'while size=$(($(wc -c < "$t"))) && [ "$size" -gt "$read" ]; do',
  '  tail -c "+$((read + 1))" "$t" | carry || exit 1',
  '  read=$size',
  'done',
  'rm "$t" || exit 1',
  'echo "$n"',
].join('\n')

/** The call that prunes the archive file in `dir` of every line written before `cutMs`. */
export const archivePruneArgv = (dir: string, cutMs: number): string[] => ['/bin/sh', '-c', ARCHIVE_PRUNE_SCRIPT, MOD, dir, new Date(cutMs).toISOString()]

/**
 * Prints the store key of each pass the archive file $1 holds that had ended when it was moved
 * out, one to a line, and nothing where there is no file yet. A file that cannot be read fails the
 * call: a pass whose line was not read must never pass for one that was never there.
 */
export const ARCHIVE_ENDED_SCRIPT = [
  '[ -e "$1" ] || exit 0',
  '[ -r "$1" ] || { echo "$1 could not be read" >&2; exit 1; }',
  'grep -a -F -e \'"kind":"archived"\' "$1" | grep -a -F -e \'"key":"pass:\' | grep -a -F -e \'"ended":{\' | sed -n -e \'s/^.*"key":"\\(pass:[0-9a-f]*\\)".*$/\\1/p\'',
  'exit 0',
].join('\n')

/** The call that prints the keys of the ended passes the archive file in `dir` holds. */
export const archiveEndedArgv = (dir: string): string[] => ['/bin/sh', '-c', ARCHIVE_ENDED_SCRIPT, MOD, `${dir}/${ARCHIVE}`]

/** How a session is named where it is handed to a shell call: a word of letters, digits and dashes. */
export const SESSION_WORD = /^[A-Za-z0-9-]{1,100}$/

export type Lines = { lines: Record<string, unknown>[]; unread: number }

/**
 * The lines of a record file's text, oldest first, each as it was written. A line that is not one
 * JSON object is counted in `unread` and never dropped unseen. A line in a larger format than
 * FORMAT is handed over like any other, for its reader to take what it knows.
 */
export const linesIn = (text: string): Lines => {
  const lines: Record<string, unknown>[] = []
  let unread = 0
  for (const raw of text.split('\n')) {
    if (!raw.trim()) continue
    let v: unknown
    try {
      v = JSON.parse(raw)
    } catch {
      v = undefined
    }
    if (typeof v === 'object' && v !== null && !Array.isArray(v)) lines.push(v as Record<string, unknown>)
    else unread++
  }
  return { lines, unread }
}

// ---- What a feature calls ----
//
// A feature writes a line with `event` (the events file) or `logged` (the file it names), reads
// one of the files with `readRecords`, and reports a failure of the mod's own with `failed`. A
// feature never runs a shell call against the folder itself: the folder, the format of a line and
// the failure line would then each have a second home.
//
// Everything here that takes `$` is a function declaration: past an import, the engine follows `$`
// into a function declaration and into nothing else, so one written as a const fails the load.

const APPEND_MS = 5_000
const READ_MS = 10_000
const ROTATE_MS = 30_000
// The engine lists what a module keeps from the words of its reference, so the plugin is spelled out here.
const headlessRef = { plugin: 'bigger-is-better', key: 'headless' } as const
const toldRef = { plugin: 'bigger-is-better', key: 'tooOldTold' } as const

const msg = (err: unknown) => errorText(err, MOD)
const firstLine = (s: string) => s.trim().split('\n')[0] ?? ''

async function homeOf($: EngineInterface) {
  return (await $.env.get('HOME')) ?? ''
}
// Read on every use, so every write of one run agrees. The engine needs the variable's name
// written out here, so it is the literal spelling of DIR_ENV.
async function overrideOf($: EngineInterface) {
  return (await $.env.get('CLAUDE_BIGGER_IS_BETTER_DIR')) ?? undefined
}
async function folderOf($: EngineInterface) {
  const f = recordFolder(await homeOf($), await overrideOf($))
  if ('why' in f) throw new Error(`${f.why}, so the record has nowhere to go`)
  return f
}
// How a sentence names the folder; never throws. A folder that cannot be had is named as it was set.
async function shownOf($: EngineInterface): Promise<string> {
  try {
    const set = await overrideOf($)
    const f = recordFolder(await homeOf($), set)
    return 'why' in f ? set || DIR_SHOWN : f.shown
  } catch {
    return DIR_SHOWN
  }
}

/** Whether the session's start said nobody is at the prompt; null where no start has said. */
export async function headlessOf($: EngineInterface): Promise<boolean | null> {
  try {
    return (await $.state.get(headlessRef)).value ?? null
  } catch {
    return null
  }
}
/** Keeps what a session start said about anybody being at the prompt, for every line written after it. */
export async function keepHeadless($: EngineInterface, isInteractive: boolean | undefined): Promise<void> {
  await $.state.set(headlessRef, isInteractive === true ? false : isInteractive === false ? true : null)
}
async function lineFor($: EngineInterface, kind: string, rest: Record<string, unknown>) {
  return lineOf(kind, await $.clock.now(), await $.session.id(), await headlessOf($), rest)
}

async function append($: EngineInterface, file: string, record: Record<string, unknown>) {
  const { dir } = await folderOf($)
  const { r } = await started($, appendArgv(dir, file), { stdin: JSON.stringify(record) + '\n', timeoutMs: APPEND_MS })
  if (r.exitCode !== 0) throw new Error(`the record could not be written: ${firstLine(r.stderr) || `exit ${r.exitCode}`}`)
}

/** The folder, inside the records folder, of the pages that explain offers. */
export const PAGES = 'pages'
/**
 * The script that writes one page whole, handed on stdin, over any page already there. The page
 * is written beside its place and moved in, so a reader never finds half of one.
 */
export const PAGE_SCRIPT = 'mkdir -p "$1" && cat > "$2.new" && mv "$2.new" "$2"'
/** The call that writes the page explaining offer `id` in `dir`. Its last word is where the page is. */
export const pageArgv = (dir: string, id: string): string[] => ['/bin/sh', '-c', PAGE_SCRIPT, MOD, `${dir}/${PAGES}`, `${dir}/${PAGES}/${id}.html`]

/**
 * Writes the page that explains offer `id`, whole, and answers where it is. It throws when the page
 * could not be written: a page that is not there is never named as one that is.
 */
export async function writePage($: EngineInterface, id: string, html: string): Promise<string> {
  const { dir } = await folderOf($)
  const argv = pageArgv(dir, id)
  const { r } = await started($, argv, { stdin: html, timeoutMs: APPEND_MS })
  if (r.exitCode !== 0) throw new Error(`the page could not be written: ${firstLine(r.stderr) || `exit ${r.exitCode}`}`)
  return argv[argv.length - 1] as string
}
/** The folder the pages are kept in, as writePage names it. Throws where the records folder cannot be had. */
export async function pagesFolder($: EngineInterface): Promise<string> {
  const { dir } = await folderOf($)
  return `${dir}/${PAGES}`
}
/** What the read of a page exits with where no file is at the page's place. */
export const PAGE_ABSENT = 66
/** What the read of a page exits with where the file holds more bytes than the read was handed as the most. */
export const PAGE_OVER = 67
/**
 * Prints a page whole. Where no file is at its place it prints nothing and exits with its second
 * word, so a page that is not there is told from one that is there and empty. Its third word is one
 * more than the most bytes the file may hold: it reads no further into the file than that, and
 * where the file reaches it, it prints nothing and exits with its fourth word. So what it prints is
 * bounded by the call, whatever stands at the page's place.
 */
export const PAGE_READ_SCRIPT = 'if [ -e "$1" ]; then [ "$(($(head -c "$3" "$1" | wc -c)))" -lt "$3" ] || exit "$4"; head -c "$3" "$1"; else exit "$2"; fi'
/** The call that prints the page explaining offer `id` in `dir`, where the file holds no more than `most` bytes. */
export const pageReadArgv = (dir: string, id: string, most: number): string[] => ['/bin/sh', '-c', PAGE_READ_SCRIPT, MOD, `${dir}/${PAGES}/${id}.html`, String(PAGE_ABSENT), String(most + 1), String(PAGE_OVER)]
/**
 * The most bytes a file holding `page` can be. A page is written as UTF-8, which takes no more than
 * three bytes for each unit of a string's length, so no file over this is that page.
 */
export const pageMost = (page: string): number => page.length * 3
/** What readPage answers for a file of more bytes than the page it was read for can be: that most, in bytes. */
export type PageOver = { over: number }
/**
 * The file at the place of the page that explains offer `id`, read for `page`, the page the guard
 * draws for that offer: its text as it stands now, undefined where no file is there, or how many
 * bytes it holds more than where it is larger than `page` can be. It throws when the file cannot be
 * read, or when a file no larger than `page` can be is still more than one call hands back.
 */
export async function readPage($: EngineInterface, id: string, page: string): Promise<string | undefined | PageOver> {
  const { dir } = await folderOf($)
  return readFor($, pageReadArgv(dir, id, pageMost(page)), pageMost(page))
}
async function readFor($: EngineInterface, argv: string[], most: number): Promise<string | undefined | PageOver> {
  const { r } = await started($, argv, { timeoutMs: READ_MS })
  if (r.exitCode === PAGE_ABSENT) return undefined
  if (r.exitCode === PAGE_OVER) return { over: most }
  if (r.exitCode !== 0) throw new Error(`the page could not be read: ${firstLine(r.stderr) || `exit ${r.exitCode}`}`)
  if (r.isStdoutTruncated) throw new Error('the page holds more than could be read whole')
  return r.stdout
}
/** The call that prints the file at `path`, wherever it is, where it holds no more than `most` bytes: the read of a page, of a copy of one. */
export const copyReadArgv = (path: string, most: number): string[] => ['/bin/sh', '-c', PAGE_READ_SCRIPT, MOD, path, String(PAGE_ABSENT), String(most + 1), String(PAGE_OVER)]
/** A file anywhere, read for `page` as readPage reads the file at a page's place, and answered the same three ways. `path` is a full path. */
export async function readCopy($: EngineInterface, path: string, page: string): Promise<string | undefined | PageOver> {
  return readFor($, copyReadArgv(path, pageMost(page)), pageMost(page))
}

/**
 * Prints each meta tag of a file that names a mark, one a line, with the file's line ends read as
 * spaces: from the tag's opening through the mark and up to 200 bytes on, which reaches the end of
 * the tag a page of the guard's is marked with (grep on macOS takes no count over 255). A tag is
 * found however it is written: in capitals, far into its attributes, split over lines. That is the
 * reading page.ts's markedFor makes of a text, so a file and a text that hold the same bytes are
 * read as marked or not alike; tests/page-programs.fixture.ts holds both to the same cases. It
 * reads a file of any size and any bytes, prints nothing for a file that names no mark, fails for
 * a file it cannot read, and exits with its second word where no file is at the path. Its third
 * word is the mark, which must be plain letters and dashes.
 */
export const MARKS_SCRIPT =
  'if [ ! -f "$1" ]; then exit "$2"; fi; if [ ! -r "$1" ]; then echo "the file cannot be read" >&2; exit 2; fi; LC_ALL=C tr "\\n" " " < "$1" | LC_ALL=C grep -a -o -i "<meta[^A-Za-z0-9_>][^>]*$3[^>]\\{0,200\\}>\\{0,1\\}" || [ "$?" -eq 1 ]'
/** The call that prints where the file at `path` names `mark`. */
export const marksArgv = (path: string, mark: string): string[] => ['/bin/sh', '-c', MARKS_SCRIPT, MOD, path, String(PAGE_ABSENT), mark]
/**
 * Each meta tag of the file at `path` that names `mark`, as MARKS_SCRIPT prints them: an empty
 * text for a file that names none, and undefined where no file is there. `path` is a full path. A
 * file that names the mark more often than one call hands back is answered with what came back:
 * it is marked, which is all a caller reads of a print that was cut. Throws when the file cannot
 * be searched.
 */
export async function marksIn($: EngineInterface, path: string, mark: string): Promise<string | undefined> {
  const { r } = await started($, marksArgv(path, mark), { timeoutMs: READ_MS })
  if (r.exitCode === PAGE_ABSENT) return undefined
  if (r.exitCode !== 0) throw new Error(`the file could not be searched for the guard's mark: ${firstLine(r.stderr) || `exit ${r.exitCode}`}`)
  return r.stdout
}

/** A full path with its empty parts, its dots and its steps back taken out. */
export const plain = (path: string): string => {
  const parts: string[] = []
  for (const part of path.split('/')) {
    if (part === '' || part === '.') continue
    if (part === '..') parts.pop()
    else parts.push(part)
  }
  return `/${parts.join('/')}`
}
// A full path with its empty parts and its dots taken out and every step back left in: a step back
// from a link leads to where the link points, which only the disk knows.
const tidy = (path: string): string => `/${path.split('/').filter(part => part !== '' && part !== '.').join('/')}`
/**
 * Prints where each path handed as a word really is, one a line. A last name that is a link is
 * followed, no more than 40 times, and the folder it is in is entered as the disk has it, so a link
 * or a step back anywhere in the path leads where the system would take a program that opens it. A
 * file that is not there in a folder that is prints where it would be. A path whose folder cannot
 * be entered is printed as it was handed over. Each word is a full path with no empty part.
 */
export const REAL_SCRIPT =
  'for p do n=0; while [ -L "$p" ] && [ "$n" -lt 40 ]; do t=$(readlink "$p") || break; case $t in /*) p=$t ;; *) p=${p%/*}/$t ;; esac; n=$((n + 1)); done; d=${p%/*}; [ -n "$d" ] || d=/; r=$(cd -P "$d" 2>/dev/null && pwd -P) && p=${r%/}/${p##*/}; printf "%s\\n" "$p"; done'
/** The call that prints where each of `paths` really is. */
export const realArgv = (paths: readonly string[]): string[] => ['/bin/sh', '-c', REAL_SCRIPT, MOD, ...paths.map(tidy)]
/**
 * Where each of `paths` really is, in their order, as REAL_SCRIPT finds it: with every link
 * followed and every step back taken from where it leads, and then made plain. Each is a full
 * path. Throws when the read fails, or answers with another count of lines than it was handed
 * paths (a name with a line end in it).
 */
export async function realPaths($: EngineInterface, paths: readonly string[]): Promise<string[]> {
  if (paths.length === 0) return []
  const { r } = await started($, realArgv(paths), { timeoutMs: READ_MS })
  if (r.exitCode !== 0) throw new Error(`where the files of the call really are could not be read: ${firstLine(r.stderr) || `exit ${r.exitCode}`}`)
  const lines = r.stdout.split('\n').slice(0, -1)
  if (r.isStdoutTruncated || lines.length !== paths.length) throw new Error('where the files of the call really are could not be read: the read answered for another count of paths than it was handed')
  return lines.map(plain)
}

/**
 * Every line of one of the record files (DECISIONS, EVENTS or ERRORS), as linesIn reads them. A
 * file not there yet is no lines. It throws when the file cannot be read, or holds more than one
 * call can hand back: half a record read as all of it is a wrong answer.
 */
export async function readRecords($: EngineInterface, file: string): Promise<Lines> {
  const { dir } = await folderOf($)
  const { r } = await started($, readArgv(dir, file), { timeoutMs: READ_MS })
  if (r.exitCode !== 0) throw new Error(`${file} could not be read: ${firstLine(r.stderr) || `exit ${r.exitCode}`}`)
  if (r.isStdoutTruncated) throw new Error(`${file} holds more than could be read whole`)
  return linesIn(r.stdout)
}

/**
 * Which of `sessions` have a line of their own in the events file, the files a rotation moved
 * aside included. It throws when a file cannot be read, and for a session that is no SESSION_WORD.
 */
export async function sessionsSeen($: EngineInterface, sessions: readonly string[]): Promise<Set<string>> {
  if (sessions.length === 0) return new Set()
  const odd = sessions.find(s => !SESSION_WORD.test(s))
  if (odd !== undefined) throw new Error(`a session is named ${JSON.stringify(odd).slice(0, 60)}, which is no session's id`)
  const { dir } = await folderOf($)
  const { r } = await started($, seenArgv(dir, sessions), { timeoutMs: READ_MS })
  if (r.exitCode !== 0) throw new Error(`${EVENTS} could not be searched: ${firstLine(r.stderr) || `exit ${r.exitCode}`}`)
  if (r.isStdoutTruncated) throw new Error(`the search of ${EVENTS} printed more than could be read whole`)
  return new Set(r.stdout.split('\n').filter(Boolean))
}

// The errors file's line for one failure, by a write of its own. Never throws. It answers the
// words saying where the error went, for the line Dan reads.
async function keepError($: EngineInterface, doing: string, error: string): Promise<string> {
  const where = `${await shownOf($)}/${ERRORS}`
  try {
    await append($, ERRORS, await lineFor($, 'error', { doing, error }))
    return `the error is kept in ${where}`
  } catch (again) {
    const why = msg(again)
    try {
      await $.ui.log(`${MOD}: an error could not be kept in ${where} (${why}); it was: ${error}`, { to: 'debug' })
    } catch {
      // Nothing more can be said.
    }
    return `the error could not be kept in ${where} either${why === error ? ', for the same reason' : ` (${why})`}`
  }
}

/**
 * One line of the errors file that keeps, beside a failure to read a stored value, the value itself
 * in `replaced`, for a caller about to write over it. It answers the words saying where it went.
 * Throws where the line is not written, and says nothing itself: the caller then writes nothing
 * over the value.
 */
export async function errorKept($: EngineInterface, doing: string, error: string, replaced: unknown): Promise<string> {
  await append($, ERRORS, await lineFor($, 'error', { doing, error, replaced }))
  return `it is kept in ${await errorsShown($)}`
}

/** The errors file as Dan reads its path. */
export async function errorsShown($: EngineInterface): Promise<string> {
  return `${await shownOf($)}/${ERRORS}`
}

/**
 * What a feature throws where this Claude Code is older than the first release that does what the
 * feature asked of it. `running` is the release this session is on and `needs` the first that does.
 */
export class TooOld extends Error {
  readonly running: string
  readonly needs: string
  constructor(running: string, needs: string) {
    super(`this Claude Code is ${running}, older than the ${needs} the guard needs`)
    this.name = 'TooOld'
    this.running = running
    this.needs = needs
  }
}

/** The line a session is told, once, where its Claude Code is too old for the guard. `where` says where the error went. */
export const tooOldLine = (running: string, needs: string, where: string): string =>
  `${GUARD_SAID} cannot judge changes in this session: this Claude Code is ${running}, too old for it, and the guard needs ${needs} or newer. No claim, cover or exemption is kept, and nothing is held. This is said once a session; ${where}.`

/** What a call is answered once its session has been told that line. */
export const TOLD_BEFORE = `${GUARD_SAID} recorded nothing: this Claude Code is too old for it, as its earlier line in this session says.`

// Whether this is the first telling in this session. The session told is kept by its id and
// written at the version it was read at, so two failures at the same moment tell one line between
// them. A session whose state cannot be read or written is told again: a line said twice costs
// less than one never said.
async function firstTelling($: EngineInterface): Promise<boolean> {
  try {
    const session = await $.session.id()
    const held = await $.state.get(toldRef)
    if (held.value === session) return false
    return (await $.state.set(toldRef, session, { ifVersion: held.version })).isSet
  } catch {
    return true
  }
}

// A Claude Code too old, said once a session: the release does not change under a session, so a
// second telling says nothing the first did not. Never throws. It answers what the caller hands
// on to whoever called it.
async function tooOld($: EngineInterface, err: TooOld): Promise<string> {
  if (!(await firstTelling($))) return TOLD_BEFORE
  const where = await keepError($, 'judge changes on this Claude Code', err.message)
  await event($, 'too-old', { running: err.running, needs: err.needs })
  const said = tooOldLine(err.running, err.needs, where)
  try {
    await $.ui.log(said)
  } catch {
    // Nothing more can be said.
  }
  return said
}

const goneToldRef = { plugin: 'bigger-is-better', key: 'goneTold' } as const

const GONE_MAX = 200
/**
 * The folders a kept list of gone folders holds for this session. A list is kept as the session's
 * id and its folders, like the release above, so one a past session left counts for nothing.
 */
const goneThisSession =(kept: unknown, session: string): string[] => {
  const x = typeof kept === 'object' && kept !== null ? (kept as { session?: unknown; folders?: unknown }) : {}
  return x.session === session && Array.isArray(x.folders) ? x.folders.filter((f): f is string => typeof f === 'string') : []
}

/** A kept list of gone folders: read with its version, and written only at the version read. */
export type GoneList = {
  read: () => Promise<{ value: unknown; version: number }>
  write: (kept: { session: string; folders: string[] }, version: number) => Promise<{ isSet: boolean }>
}

const GONE_TRIES = 3

/**
 * Whether `folder` is new this session to a kept list of gone folders, which then holds it. A
 * write refused at its version says only that it did not land: another call wrote the list first,
 * or the state would not take the write. So the list is read again, and the folder counts as
 * already there only where the list holds it. Throws where no write lands in GONE_TRIES tries, so
 * a folder nobody noted is never taken for one already told.
 */
export async function newlyGone(list: GoneList, session: string, folder: string): Promise<boolean> {
  for (let tries = 0; tries < GONE_TRIES; tries++) {
    const held = await list.read()
    const folders = goneThisSession(held.value, session)
    if (folders.includes(folder)) return false
    if ((await list.write({ session, folders: [...folders, folder].slice(-GONE_MAX) }, held.version)).isSet) return true
  }
  throw new Error('the state did not take the note of it')
}

// Whether this is the first telling in this session that `folder` is gone. Told again where that
// cannot be read or written.
async function firstGone($: EngineInterface, folder: string): Promise<boolean> {
  try {
    const told: GoneList = { read: () => $.state.get(goneToldRef), write: (kept, version) => $.state.set(goneToldRef, kept, { ifVersion: version }) }
    return await newlyGone(told, await $.session.id(), folder)
  } catch {
    return true
  }
}

// A folder a program was to run in that is gone: kept in the errors file every time, and said once
// a session for that folder, since it stays gone however often it is met. Never throws.
async function goneSaid($: EngineInterface, doing: string, so: string, err: FolderGone): Promise<string> {
  const where = await keepError($, doing, err.message)
  const said = `${GUARD_SAID} could not ${doing}: the folder ${err.folder} it runs ${err.program} in is gone, so ${so}. This is said once a session for that folder; ${where}.`
  if (!(await firstGone($, err.folder))) return said
  try {
    await $.ui.log(said)
  } catch {
    // Nothing more can be said.
  }
  return said
}

/**
 * The mod's own failure: kept in the errors file and said to Dan, every time it happens and never
 * once a session, since a guard that broke on the second job is as broken as on the first. `doing`
 * completes "could not", and `so` says what that means. Each step is caught on its own, so nothing
 * here can reach the call. It answers the line it said. Two failures are said once a session
 * instead, each in a line of its own: a Claude Code too old for what was asked of it (`TooOld`),
 * and a folder a program was to run in that is gone (`FolderGone`), once for each folder.
 */
export async function failed($: EngineInterface, doing: string, so: string, err: unknown): Promise<string> {
  if (err instanceof TooOld) return tooOld($, err)
  if (err instanceof FolderGone) return goneSaid($, doing, so, err)
  let error = 'a failure that could not be read'
  try {
    error = msg(err)
  } catch {
    // The line below still says what failed.
  }
  const where = await keepError($, doing, error)
  const said = `${GUARD_SAID} could not ${doing} (${error}), so ${so}; ${where}.`
  try {
    await $.ui.log(said)
  } catch {
    // Nothing more can be said.
  }
  return said
}

/**
 * One thing a line says its write took the place of:
 *
 *   pass      a live pass written over: its kind, the offer where it was a claim, and the issue
 *             where the write is one of a cover's
 *   unread    a pass the guard kept that did not read as one, written over or removed for a claim
 *             under Dan's pick: why it did not read, and the issue as above
 *   pick      a bigger pick whose job is offered again, by its offer
 *   dispatch  a dispatch written over, by the route it recorded
 *   result    a result written over, by the label it was recorded with
 */
export type Replaced =
  | { what: 'pass'; kind: string; offer?: string; issue?: number }
  | { what: 'unread'; why: string; issue?: number }
  | { what: 'pick'; offer: string }
  | { what: 'dispatch'; route: string }
  | { what: 'result'; label: string }

/**
 * What a line holds beside its kind. A line that says something was replaced says it as a list
 * under `replaced`, and nothing else is taken under that name, so a reader of the files meets one
 * shape whichever tool wrote the line.
 */
export type LineRest = Record<string, unknown> & { replaced?: readonly Replaced[] }

/** The `replaced` field of a line: the list where it holds anything, and no field where it holds nothing. */
export const replacedSaid = (list: readonly Replaced[]): { replaced?: readonly Replaced[] } => (list.length ? { replaced: list } : {})

/**
 * One line appended to `file`, and whether it was written. A line whose write fails is a failure
 * of its own, said through `failed` with `doing` and `so`: whatever the line was about stands.
 * Never throws.
 */
export async function logged($: EngineInterface, file: string, kind: string, rest: LineRest, doing: string, so: string): Promise<boolean> {
  try {
    await append($, file, await lineFor($, kind, rest))
    return true
  } catch (err) {
    await failed($, doing, so, err)
    return false
  }
}
/**
 * The records moved out of the store, each as one line of the archive file, all written by one
 * call so that none of them is there without the others. Throws where they could not be written,
 * and then no record may be removed from the store for them.
 */
export async function archivedAway($: EngineInterface, records: readonly { key: string; value: unknown }[]): Promise<void> {
  if (records.length === 0) return
  const { dir } = await folderOf($)
  const head = await lineFor($, 'archived', {})
  const text = records.map(r => `${JSON.stringify({ ...head, key: r.key, value: r.value })}\n`).join('')
  const { r } = await started($, appendArgv(dir, ARCHIVE), { stdin: text, timeoutMs: APPEND_MS })
  if (r.exitCode !== 0) throw new Error(`the archive lines could not be written: ${firstLine(r.stderr) || `exit ${r.exitCode}`}`)
}

/**
 * Prunes the archive file of every line older than ARCHIVE_KEEP_DAYS and of any words Dan typed,
 * and answers how many lines it dropped or changed. Throws where the file could not be pruned.
 */
export async function archivePruned($: EngineInterface): Promise<number> {
  const { dir } = await folderOf($)
  const { r } = await started($, archivePruneArgv(dir, (await $.clock.now()) - ARCHIVE_KEEP_DAYS * 24 * 60 * 60 * 1000), { timeoutMs: ROTATE_MS })
  if (r.exitCode !== 0) throw new Error(firstLine(r.stderr) || `the pruning exited ${r.exitCode}`)
  return Number(r.stdout.trim()) || 0
}

/**
 * The store key of every pass the archive file holds that had ended when it was moved out. Throws
 * where the file cannot be read, or holds more keys than one call can hand back.
 */
export async function archivedEnded($: EngineInterface): Promise<Set<string>> {
  const { dir } = await folderOf($)
  const { r } = await started($, archiveEndedArgv(dir), { timeoutMs: READ_MS })
  if (r.exitCode !== 0) throw new Error(`${ARCHIVE} could not be searched: ${firstLine(r.stderr) || `exit ${r.exitCode}`}`)
  if (r.isStdoutTruncated) throw new Error(`the search of ${ARCHIVE} printed more than could be read whole`)
  return new Set(r.stdout.split('\n').filter(Boolean))
}

/** One line appended to the events file: what the mod did that is no decision. Never throws. */
export async function event($: EngineInterface, kind: string, rest: LineRest): Promise<void> {
  await logged($, EVENTS, kind, rest, `write its ${kind} line`, `the line is missing from ${EVENTS} and nothing else changed`)
}

async function rotate($: EngineInterface) {
  const { dir } = await folderOf($)
  const { r } = await started($, rotateArgv(dir, rotationStamp(await $.clock.now(), await $.session.id())), { timeoutMs: ROTATE_MS })
  if (r.exitCode !== 0) throw new Error(firstLine(r.stderr) || `the rotation exited ${r.exitCode}`)
}

/** The record files' own part of a session start: the line saying the mod loaded, then the rotation. */
export async function opened($: EngineInterface, cwd: string): Promise<void> {
  await event($, 'loaded', { cwd })
  try {
    await rotate($)
  } catch (err) {
    await failed($, 'rotate its events file', 'the file stays where it was and nothing was lost', err)
  }
}
