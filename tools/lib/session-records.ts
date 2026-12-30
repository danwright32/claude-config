// session-records.ts: the session records a TypeScript count reads, from the one shared reader
// (payload/hooks/lib/transcript_records.py, claude-config#5949), with the reader's own statement of
// how far back each kind of record reaches, which the count prints with its result.
import { spawnSync } from 'node:child_process'
import { fileURLToPath } from 'node:url'

const READER = fileURLToPath(new URL('../../payload/hooks/lib/transcript_records.py', import.meta.url))

/** The main sessions' transcripts under `root`, those last written in `days` days when given.
 *  Throws, with the reader's words, when they could not all be listed. */
export const mainSessions = (root: string, days?: number): { paths: string[]; statement: string } => {
  const window = days === undefined ? [] : ['--days', String(days)]
  const r = spawnSync('python3', ['-B', READER, 'paths', '--only', 'sessions', '--root', root, ...window], { encoding: 'utf8', maxBuffer: 2 ** 31 - 1 })
  if (r.error) throw r.error
  if (r.status !== 0) throw new Error(r.stderr.trim() || `the reader of session records stopped with exit ${r.status}`)
  return { paths: r.stdout.split('\n').filter(Boolean), statement: r.stderr.trimEnd() }
}
