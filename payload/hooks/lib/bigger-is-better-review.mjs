// The bigger is better guard's review (claude-config#4184): tallies of what its record files hold on
// this Mac, printed and nothing else. It writes no file, and it prints counts and the labels of the
// two fixed lists only, never a path, a branch, a session or a word a record carried.
//
//   node --experimental-strip-types --no-warnings bigger-is-better-review.mjs [--since YYYY-MM-DD]
//   node --experimental-strip-types --no-warnings bigger-is-better-review.mjs --weekly
//
// The first prints the whole review, of every line or of those written since the start of a day in
// US Eastern time, and exits 1 when a record file or the pairings file could not be read, which the
// printout also says. The second prints the weekly line when one is due and something needs Dan,
// and otherwise prints nothing; lib/bigger-is-better-weekly.sh runs it for the end of turn review
// and records when the line went out. Both exit 2, printing no tally, when they cannot start.
//
// The folder is the mod's own rule (CLAUDE_BIGGER_IS_BETTER_DIR, or ~/.claude-bigger-is-better), and
// under a test run with no folder named nothing is read. The clock is CLAUDE_BIGGER_IS_BETTER_NOW
// (ms) when set, so tests never wait; one that is not a number refuses rather than reading the real
// time. What is counted and how it is worded is payload/mods/bigger-is-better/hooks/review.ts; this
// only reads files. Proved by tests/test-bigger-is-better-review.sh.
import { readFileSync, readdirSync } from 'node:fs'
import { lineDue, stampTime } from '../../mods/area-check/hooks/weekly.ts'
import { PAIRINGS_FILE, readPairings } from '../../mods/bigger-is-better/hooks/pairings-format-1.ts'
import { DECISIONS, DIR_ENV, ERRORS, EVENTS, recordFolder } from '../../mods/bigger-is-better/hooks/records.ts'
import { WEEKLY_STAMP, dayStart, reviewLines, tally, weeklyLine, weeklySince } from '../../mods/bigger-is-better/hooks/review.ts'

const refuse = why => {
  process.stderr.write(`bigger-is-better-review: ${why}\n`)
  process.exit(2)
}

const args = process.argv.slice(2)
let weekly = false
let since
for (let i = 0; i < args.length; i++) {
  if (args[i] === '--weekly') weekly = true
  else if (args[i] === '--since') {
    since = dayStart(args[++i] ?? '')
    if (since === undefined) refuse(`--since takes a day written like 2026-12-03, and was given ${String(args[i] ?? 'nothing').slice(0, 40)}`)
  } else refuse(`${String(args[i]).slice(0, 40)} is no argument of this script: it takes --since YYYY-MM-DD, or --weekly`)
}
if (weekly && since !== undefined) refuse('--weekly counts since the last weekly line, so it takes no --since')

const given = process.env.CLAUDE_BIGGER_IS_BETTER_NOW
const now = given === undefined || given === '' ? Date.now() : Number(given)
if (!Number.isFinite(now)) refuse(`CLAUDE_BIGGER_IS_BETTER_NOW is not a time in milliseconds: ${String(given).slice(0, 40)}`)

if (!process.env[DIR_ENV] && process.env.CLAUDE_SUITE_RUN_ID) refuse(`a test run names its own folder in ${DIR_ENV}, and this one named none, so the real records were not read`)
const place = recordFolder(process.env.HOME ?? '', process.env[DIR_ENV])
if ('why' in place) refuse(place.why)
const dir = place.dir

const codeOf = e => (e && typeof e === 'object' && 'code' in e && e.code ? String(e.code) : 'unknown error')
const textOr = (file, missing) => {
  try {
    return readFileSync(file, 'utf8')
  } catch (e) {
    if (codeOf(e) === 'ENOENT') return missing
    throw e
  }
}
const whole = file => {
  try {
    const t = textOr(`${dir}/${file}`, null)
    return t === null ? { state: 'missing' } : { state: 'read', texts: [t] }
  } catch (e) {
    return { state: 'unreadable', why: codeOf(e) }
  }
}

const rotatedNames = () => {
  try {
    return readdirSync(`${dir}/rotated`).filter(name => name.endsWith(`.${EVENTS}`)).sort()
  } catch (e) {
    if (codeOf(e) === 'ENOENT') return []
    throw e
  }
}
// The events file and the files a rotation moved aside, oldest first. A rotation renames the events
// file between a listing and a read, so the listing is made again after the reads, and the reads
// stand only when the two listings agree; a file it moved meanwhile would be counted twice or not at
// all. A file rotated before `from` holds nothing written since, and is not opened.
const events = from => {
  for (let attempt = 0; attempt < 3; attempt++) {
    try {
      const names = rotatedNames()
      const texts = []
      for (const name of names) {
        const rotatedAt = stampTime(name)
        if (from !== undefined && rotatedAt !== null && rotatedAt < from) continue
        texts.push(readFileSync(`${dir}/rotated/${name}`, 'utf8'))
      }
      const live = textOr(`${dir}/${EVENTS}`, null)
      if (rotatedNames().join('\n') !== names.join('\n')) continue
      if (live === null && names.length === 0) return { state: 'missing' }
      if (live !== null) texts.push(live)
      return { state: 'read', texts }
    } catch (e) {
      if (codeOf(e) === 'ENOENT') continue
      return { state: 'unreadable', why: codeOf(e) }
    }
  }
  return { state: 'unreadable', why: 'its rotated files kept moving while being read' }
}
const records = from => ({ decisions: whole(DECISIONS), events: events(from), errors: whole(ERRORS) })

if (weekly) {
  let stamp = null
  try {
    stamp = textOr(`${dir}/${WEEKLY_STAMP}`, null)
  } catch {
    stamp = null // an unreadable stamp makes the line due: one extra line, never silence
  }
  if (!lineDue(stamp, now)) process.exit(0)
  const last = stamp === null ? undefined : Number(stamp.trim())
  const line = weeklyLine(records(weeklySince(now, last)), now, last)
  if (line !== null) process.stdout.write(`${line}\n`)
  process.exit(0)
}

let pairings
try {
  pairings = readPairings(readFileSync(new URL(`../../mods/bigger-is-better/${PAIRINGS_FILE}`, import.meta.url), 'utf8'))
} catch (e) {
  pairings = { unread: `it could not be opened, ${codeOf(e)}` }
}
const read = records(since)
process.stdout.write(`${reviewLines(tally(read, pairings, { now, ...(since === undefined ? {} : { since }) })).join('\n')}\n`)
process.exit('unread' in pairings || Object.values(read).some(source => source.state === 'unreadable') ? 1 : 0)
