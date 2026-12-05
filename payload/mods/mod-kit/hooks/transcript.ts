// What a mod has read from a session's transcript, kept so the next read takes in only what was
// added (#4381). A transcript is written only by appending, and can reach hundreds of MB, so a reader
// that searches it whole on every ask runs past any sensible limit on a busy Mac.
//
// Each reading is one small file under ~/.claude/state/mod-kit/transcripts (this Mac only; the
// state folder is never synced), named by what was read and the transcript's path, and holding the
// path itself, so two paths that share a name are never mixed up. It says how far into the file the
// reading goes (always the end of a whole line) and carries the first bytes of the file and the
// bytes just before that point. A reading is used only while the file is at least that long and
// both sets of bytes are still there: a transcript written anew in its place, or cut short, fails
// that and is read again from its start. Anything that cannot be read or does not parse is the
// same as no reading, never an answer.
//
// Written whole beside itself and moved into place in one step, so a reader never meets half a
// file, and two sessions writing at once leave one whole reading or the other. Either is true of the
// file, since each covers a part of it that never changes; the one left may only cover less.
//
// The caller hands its own file calls, each a one line closure over its own $ (the engine requires
// $ spelled in place at every call).

/** The caller's own file calls. */
export type TranscriptIo = {
  /** The file's size in bytes ($.fs.stat); rejects when it is missing. */
  size: (path: string) => Promise<number>
  /** That range of the file's bytes, as base64 ($.fs.read with as: 'bytes'). */
  bytes: (path: string, offset: number, length: number) => Promise<string>
  /** A whole small file's text ($.fs.read). */
  text: (path: string) => Promise<string>
  write: (path: string, text: string) => Promise<void>
  /** Moves one file over another in one step ($.fs.rename). */
  rename: (from: string, to: string) => Promise<void>
  list: (dir: string) => Promise<readonly { name: string; mtimeMs: number }[]>
  remove: (path: string) => Promise<void>
  now: () => Promise<number>
  /** Where a reading that could not be kept is said (the debug log): the answer stands without it. */
  said: (line: string) => void
}

/** Where the readings are kept, under the home folder given. */
export const transcriptCacheDir = (home: string): string => `${home.replace(/\/+$/, '')}/.claude/state/mod-kit/transcripts`

/** The most bytes the engine reads in one call, so the most a reading takes in without a process. */
export const TAIL_MAX = 4 * 1024 * 1024
/** A line longer than this is never a record a reader wants, as the perl readers skip it. */
export const LINE_MAX = 1024 * 1024
/** The most readings kept: about one a session read, so months of sessions. */
export const KEPT_MAX = 2000
const PRUNE = 50
const HEAD = 512
const NEAR = 1024

// FNV-1a over the path, twice with different starts, for a file name of fixed length.
const fnv = (s: string, start: number) => {
  let h = start >>> 0
  for (let i = 0; i < s.length; i++) {
    h ^= s.charCodeAt(i)
    h = Math.imul(h, 0x01000193) >>> 0
  }
  return h.toString(16).padStart(8, '0')
}
const nameOf = (kind: string, path: string) => `${kind}-${fnv(path, 0x811c9dc5)}${fnv(path, 0x050c5d1f)}.json`

type Kept<T> = { v: 1; kind: string; path: string; hi: number; head: string; near: string; data: T }

const isWhole = (n: unknown): n is number => typeof n === 'number' && Number.isInteger(n) && n >= 0

/** The bytes a reading up to hi is checked against: the file's first, and those just before hi. */
const marks = async (io: TranscriptIo, path: string, hi: number) => {
  if (hi === 0) return { head: '', near: '' }
  const head = await io.bytes(path, 0, Math.min(HEAD, hi))
  const from = Math.max(0, hi - NEAR)
  const near = await io.bytes(path, from, hi - from)
  return { head, near }
}

/**
 * The reading kept for this transcript, while it can be shown to still be true of the file as it is
 * now (size its size): how far it goes, and what the caller kept. Undefined for none, and for one
 * that cannot be read, does not parse, fails `valid`, or no longer matches the file.
 */
export const keptReading = async <T>(io: TranscriptIo, dir: string, kind: string, path: string, size: number, valid: (data: unknown) => data is T): Promise<{ hi: number; data: T } | undefined> => {
  let o: Partial<Kept<unknown>> | null
  try {
    o = JSON.parse(await io.text(`${dir}/${nameOf(kind, path)}`)) as Partial<Kept<unknown>> | null
  } catch {
    return undefined
  }
  if (!o || typeof o !== 'object' || o.v !== 1 || o.kind !== kind || o.path !== path) return undefined
  const { hi, head, near, data } = o
  if (!isWhole(hi) || hi > size || typeof head !== 'string' || typeof near !== 'string' || !valid(data)) return undefined
  try {
    const now = await marks(io, path, hi)
    if (now.head !== head || now.near !== near) return undefined
  } catch {
    return undefined
  }
  return { hi, data }
}

/**
 * Keeps a reading of this transcript up to hi (the end of a whole line), answering whether it was
 * kept. Never throws: a reading not kept costs the next read time, never its answer, and is said in
 * the debug log.
 */
export const keepReading = async <T>(io: TranscriptIo, dir: string, kind: string, path: string, hi: number, data: T, isNew: boolean): Promise<boolean> => {
  const final = `${dir}/${nameOf(kind, path)}`
  try {
    const { head, near } = await marks(io, path, hi)
    const kept: Kept<T> = { v: 1, kind, path, hi, head, near, data }
    const part = `${final}.${await io.now()}-${Math.random().toString(36).slice(2, 10)}.tmp`
    await io.write(part, `${JSON.stringify(kept)}\n`)
    await io.rename(part, final)
  } catch (err) {
    io.said(`mod-kit: the ${kind} reading of ${path} could not be kept, so the next read starts again: ${err instanceof Error ? err.message : String(err)}`)
    return false
  }
  if (isNew) await prune(io, dir)
  return true
}

// Past KEPT_MAX the oldest readings go, a few at a time, and so does a part written file left by a
// write that stopped between its two steps once it is an hour old. Each is a copy of what a
// transcript holds, so one removed is only read again.
const prune = async (io: TranscriptIo, dir: string) => {
  try {
    const all = await io.list(dir)
    const now = await io.now()
    const stale = all.filter(e => e.name.endsWith('.tmp') && now - e.mtimeMs > 3_600_000)
    const kept = all.filter(e => e.name.endsWith('.json')).sort((a, b) => a.mtimeMs - b.mtimeMs)
    const over = kept.slice(0, Math.max(0, kept.length - KEPT_MAX))
    for (const e of [...stale, ...over].slice(0, PRUNE)) await io.remove(`${dir}/${e.name}`)
  } catch (err) {
    io.said(`mod-kit: old transcript readings could not be cleared: ${err instanceof Error ? err.message : String(err)}`)
  }
}

/**
 * The whole lines holding mark in bytes from to size of the file, oldest first, and hi, the end of
 * the last whole line (from when none ends there). A line not yet ended (still being written) is left
 * for the next read, and one longer than LINE_MAX is skipped. size - from must be at most TAIL_MAX.
 */
export const markedLines = async (io: TranscriptIo, path: string, from: number, size: number, mark: string): Promise<{ lines: string[]; hi: number }> => {
  if (size <= from) return { lines: [], hi: from }
  const raw = atob(await io.bytes(path, from, size - from))
  const end = raw.lastIndexOf('\n')
  if (end < 0) return { lines: [], hi: from }
  const decode = new TextDecoder()
  const lines: string[] = []
  // raw holds one character a byte, so a newline found in it is a newline byte, which UTF-8 never
  // uses inside a character.
  for (let at = raw.indexOf(mark); at >= 0 && at < end; ) {
    const s = raw.lastIndexOf('\n', at) + 1
    const e = raw.indexOf('\n', at)
    if (e - s <= LINE_MAX) lines.push(decode.decode(Uint8Array.from(raw.slice(s, e), c => c.charCodeAt(0))))
    at = raw.indexOf(mark, e + 1)
  }
  return { lines, hi: from + end + 1 }
}
