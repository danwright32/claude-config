import { spawnSync } from 'node:child_process'
import { fileURLToPath } from 'node:url'

const READER = fileURLToPath(new URL('../../payload/hooks/lib/transcript_records.py', import.meta.url))

export class NoPython extends Error {}

export const mainSessions = (root: string, days?: number): { paths: string[]; statement: string } => {
  const window = days === undefined ? [] : ['--days', String(days)]
  const r = spawnSync('python3', ['-B', READER, 'paths', '--only', 'sessions', '--kinds', 'own,run', '--root', root, ...window], { encoding: 'utf8', maxBuffer: 2 ** 31 - 1 })
  if ((r.error as { code?: string } | undefined)?.code === 'ENOENT') throw new NoPython('python3 could not be run, so no session record was read.')
  if (r.error) throw r.error
  if (r.status !== 0) throw new Error(r.stderr.trim() || `the reader of session records stopped with exit ${r.status}`)
  return { paths: r.stdout.split('\n').filter(Boolean), statement: r.stderr.trimEnd() }
}
