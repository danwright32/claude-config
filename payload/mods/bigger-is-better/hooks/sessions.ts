// The sessions open on this Mac, as Claude Code's own record of them (~/.claude/sessions) lists
// them: one read, shared by every part of the guard that asks which sessions are still open.
//
// It imports no feature of the guard, so any module can import it without a cycle.
//
// A caller can rely on: `openSessions` throwing where the records cannot be read, never answering
// with a shorter list; and a record that does not read as a session being counted, never passed
// over unsaid.

import type { EngineInterface } from 'claude-code'
import { MOD } from './feature.ts'
import { isFields } from './offer-format-4.ts'
import { SESSION_WORD, linesIn } from './records.ts'
import { ran } from './step.ts'

/** Where Claude Code keeps a record of each session open on the Mac, under the home folder. */
export const SESSIONS_DIR = '.claude/sessions'
const LIST_MS = 5_000

/**
 * Prints the record of each session in the folder $1, each on a line of its own, and nothing where
 * the folder is not there. A record is one JSON object, which Claude Code writes on one line with
 * no line end. One that cannot be read fails the call.
 */
export const SESSION_RECORDS_SCRIPT = ['for f in "$1"/*.json; do', '  [ -f "$f" ] || continue', '  tr -d "\\n" < "$f" || exit 1', '  printf "\\n"', 'done', 'exit 0'].join('\n')

/**
 * A session as Claude Code's record gives it: its id, its process and when that started, as ps
 * words a start (`started`) and as a time (`startedMs`), and whether somebody is at its prompt.
 */
export type Open = { id: string; pid: number; started: string; startedMs: number; isAtPrompt: boolean; cwd: string; name: string; release: string }

// The longest a session's name is kept.
const NAME_MAX = 60

const flat = (text: string) => text.replace(/\s+/g, ' ').trim()

const MONTHS = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec']
/** The time a process start names, as ps words one in UTC ("Wed Dec 2 05:10:03 2026"), or null where it is no such start. */
export const startMs = (started: string): number | null => {
  const m = /^[A-Za-z]{3} ([A-Za-z]{3}) (\d{1,2}) (\d{2}):(\d{2}):(\d{2}) (\d{4})$/.exec(flat(started))
  const month = m === null ? -1 : MONTHS.indexOf(m[1] as string)
  if (m === null || month === -1) return null
  const ms = Date.UTC(Number(m[6]), month, Number(m[2]), Number(m[3]), Number(m[4]), Number(m[5]))
  return Number.isFinite(ms) ? ms : null
}

// Claude Code's record gives a run with nobody at the prompt the same kind as a session with
// somebody there, and tells the two apart by the entry point, which begins with this for a run.
const AT_THE_PROMPT = 'interactive'
const RUN_ENTRY = 'sdk'

/** The sessions a list of records names, and how many of the records could not be read as one. */
export const sessionsIn = (records: readonly unknown[]): { sessions: Open[]; unread: number } => {
  const sessions: Open[] = []
  let unread = 0
  for (const r of records) {
    const startedMs = isFields(r) && typeof r.procStart === 'string' ? startMs(r.procStart) : null
    if (!isFields(r) || typeof r.sessionId !== 'string' || !SESSION_WORD.test(r.sessionId) || typeof r.pid !== 'number' || !Number.isInteger(r.pid) || r.pid < 1 || typeof r.procStart !== 'string' || startedMs === null) {
      unread += 1
      continue
    }
    sessions.push({
      id: r.sessionId,
      pid: r.pid,
      started: flat(r.procStart),
      startedMs,
      isAtPrompt: r.kind === AT_THE_PROMPT && !(typeof r.entrypoint === 'string' && r.entrypoint.startsWith(RUN_ENTRY)),
      cwd: typeof r.cwd === 'string' ? r.cwd : '',
      name: typeof r.name === 'string' ? flat(r.name).slice(0, NAME_MAX) : '',
      release: typeof r.version === 'string' ? r.version : '',
    })
  }
  return { sessions, unread }
}

/** The record of each session open on the Mac. Throws where the records cannot be read. */
export async function openSessions($: EngineInterface): Promise<{ sessions: Open[]; unread: number }> {
  const home = (await $.env.get('HOME')) ?? ''
  if (!home.startsWith('/')) throw new Error('HOME is not set')
  const r = await ran($, ['/bin/sh', '-c', SESSION_RECORDS_SCRIPT, MOD, `${home}/${SESSIONS_DIR}`], { timeoutMs: LIST_MS })
  if (r.exitCode !== 0) throw new Error(`the records of the sessions open here could not be read: ${flat(r.stderr).slice(0, 160) || `exit ${r.exitCode}`}`)
  if (r.isStdoutTruncated) throw new Error('the records of the sessions open here hold more than could be read whole')
  const read = linesIn(r.stdout)
  const found = sessionsIn(read.lines)
  return { sessions: found.sessions, unread: found.unread + read.unread }
}
