// What a mod has read from a session's transcript, kept so the next read takes in only what was
// added (#4381). A transcript is written only by appending, and can reach hundreds of MB, so a reader
// that searches it whole on every ask runs past any sensible limit on a busy Mac.
//
// Each reading is one small file under ~/.claude/state/mod-kit/transcripts (this Mac only; the
// state folder is never synced), in one of SLOTS files picked from what was read and the
// transcript's path. It holds the path itself, so two paths sharing a slot are never mixed up: the
// newer reading takes the slot and the other transcript is read again. A fixed number of slots
// keeps the folder bounded with nothing ever removed.
//
// A reading says how far into the file it goes (hi, always the end of a whole line), the file's first
// bytes and the bytes just before hi, and the file's size and modification time when it was read.
// The reader that uses it is the one that proves it still true of the file: a file unchanged since
// (same size and time) needs no reading at all, and otherwise the bytes are compared before what was
// added is read. Anything that cannot be read or does not parse is the same as no reading, never an
// answer. A reading part written, or two written at once, fails to parse or to match and is read
// again from the file.
//
// The caller hands its own file calls, each a one line closure over its own $ (the engine requires
// $ spelled in place at every call).

/** The caller's own file calls. */
export type TranscriptIo = {
  /** The file's size in bytes and modification time ($.fs.stat); rejects when it is missing. */
  stat: (path: string) => Promise<{ size: number; mtimeMs: number }>
  /** A whole small file's text ($.fs.read). */
  text: (path: string) => Promise<string>
  write: (path: string, text: string) => Promise<void>
  /** Where a reading that could not be kept is said (the debug log): the answer stands without it. */
  said: (line: string) => void
}

/** Where the readings are kept, under the home folder given. */
export const transcriptCacheDir = (home: string): string => `${home.replace(/\/+$/, '')}/.claude/state/mod-kit/transcripts`

/** How many readings can be kept: one slot a transcript, far more than the sessions open at once. */
export const SLOTS = 4096

// FNV-1a over the kind and path, for a slot that does not depend on the order paths were read in.
const slotOf = (kind: string, path: string) => {
  let h = 0x811c9dc5
  const s = `${kind}\n${path}`
  for (let i = 0; i < s.length; i++) {
    h ^= s.charCodeAt(i)
    h = Math.imul(h, 0x01000193) >>> 0
  }
  return `${kind}-${(h % SLOTS).toString().padStart(4, '0')}.json`
}

/** A kept reading: how far it goes, the bytes it is checked by, the file as it stood, and what the caller kept. */
export type Reading<T> = { hi: number; head: string; near: string; size: number; mtimeMs: number; data: T }

const isWhole = (n: unknown): n is number => typeof n === 'number' && Number.isInteger(n) && n >= 0
const isBase64 = (s: unknown): s is string => typeof s === 'string' && /^[A-Za-z0-9+/]*={0,2}$/.test(s)

/** The reading kept for this transcript, or undefined for none, one that cannot be read or parsed, or one whose any field is not as written. */
export const keptReading = async <T>(io: TranscriptIo, dir: string, kind: string, path: string, valid: (data: unknown) => data is T): Promise<Reading<T> | undefined> => {
  let o: Record<string, unknown> | null
  try {
    o = JSON.parse(await io.text(`${dir}/${slotOf(kind, path)}`)) as Record<string, unknown> | null
  } catch {
    return undefined
  }
  if (!o || typeof o !== 'object' || o.v !== 1 || o.kind !== kind || o.path !== path) return undefined
  const { hi, head, near, size, mtimeMs, data } = o
  if (!isWhole(hi) || !isBase64(head) || !isBase64(near) || !isWhole(size) || typeof mtimeMs !== 'number' || !Number.isFinite(mtimeMs) || !valid(data)) return undefined
  return { hi, head, near, size, mtimeMs, data }
}

/**
 * Keeps a reading of this transcript, answering whether it was kept. Never throws: a reading not kept
 * costs the next read time, never its answer, and is said in the debug log.
 */
export const keepReading = async <T>(io: TranscriptIo, dir: string, kind: string, path: string, r: Reading<T>): Promise<boolean> => {
  try {
    await io.write(`${dir}/${slotOf(kind, path)}`, `${JSON.stringify({ v: 1, kind, path, ...r })}\n`)
    return true
  } catch (err) {
    io.said(`mod-kit: the ${kind} reading of ${path} could not be kept, so the next read starts again: ${err instanceof Error ? err.message : String(err)}`)
    return false
  }
}
