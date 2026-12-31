// The command line entry of sleep mode's record of the night's merges that deploy and of the stop
// after a failed one (claude-config#4920), for a caller that is not a mod and so cannot call them.
// lib/merge-when-ready.sh asks `judge` as the last thing before each merge it sends, which no hook
// sees, and lib/sleep-report.py asks `report` for the rows the morning report leads with. Every
// rule is the scope modes mod's (mods/scope-modes/hooks/deploynight.ts, with readSleep, policyOf,
// deploysPinned and deployChecksOf beside it) and is written nowhere else: this only reads the
// sleep record as the mod's sleepNow reads it, hands the night's folder over as files on this
// disk, and asks GitHub through gh as the caller's environment signs it in.
//
//   node --experimental-strip-types --no-warnings sleep-deploys.mjs judge \
//     <the sleep record> <owner/name> <the pull request's number> <now, ms since the epoch> \
//     <what `sysctl -n kern.boottime` printed> <what `sysctl -n kern.bootsessionuuid` printed> \
//     <the session asking, or nothing>
//
// The two sysctl answers may be empty, as for lib/sleep-admin-merge.mjs. Prints one JSON object:
//   {"verdict": "awake", "why": "none" | "expired" | "other-boot"}   sleep mode is off
//   {"verdict": "not-held"}     asleep, and a merge in that repository is not one the record keeps
//   {"verdict": "allowed"}      asleep, the merge is in the night's record and nothing holds it
//   {"verdict": "refused", "why": <the mod's words>, "next": <what to do>, "again": <true when the
//                same command may be sent again tonight>}
//   {"verdict": "unreadable", "why": <the mod's words>}    the sleep record cannot be read
//
//   node --experimental-strip-types --no-warnings sleep-deploys.mjs report \
//     <the folder of one night's deploys> final|stored [<ms GitHub may take in all>]
//
// `final` reads from GitHub how each deploy ended; `stored` asks GitHub nothing. Prints a JSON list
// of the report's rows, each {"text": <the line>, "look": <true for one Dan is asked about>,
// "repo": <the repository it is about, or null>}, empty for a night with no such merge. It writes nothing.
//
// Exit codes, each distinct (L11): 0 answered, 2 its arguments could not be read (said on stderr,
// nothing printed). A caller that cannot run this, or reads no answer it knows, must not take that
// as permission or as a night with no deploys. Proved by payload/hooks/test-merge-when-ready-bypass.sh
// (judge) and payload/hooks/test-sleep-report.sh (report).
import { spawnSync } from 'node:child_process'
import { existsSync, linkSync, mkdirSync, readdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs'
import { dirname, join } from 'node:path'
import { ghApiOf } from '../../mods/scope-modes/hooks/adminmerge.ts'
import { deploysDirOf, judgeDeployStop, nightReport } from '../../mods/scope-modes/hooks/deploynight.ts'
import { deployChecksOf, deploysPinned, policyOf } from '../../mods/scope-modes/hooks/mergedeploy.ts'
import { bootOf, bootSessionOf, readSleep } from '../../mods/scope-modes/hooks/sleep.ts'

const refuse = why => {
  process.stderr.write(`sleep-deploys: ${why}\n`)
  process.exit(2)
}
const say = answer => {
  process.stdout.write(`${JSON.stringify(answer)}\n`)
  process.exit(0)
}
const msg = err => (err instanceof Error ? err.message : String(err))
const gone = err => err && typeof err === 'object' && err.code === 'ENOENT'

// One read of GitHub may take this long before it counts as GitHub not answering.
const GH_CALL_MS = 20_000

// gh as the mod's reader of GitHub expects a command to answer. `until`, where given, is the time
// after which nothing more is asked, so a report under a deadline says which deploys it could not
// read in place of running past it.
const ghRun = until => async argv => {
  const left = until === undefined ? GH_CALL_MS : Math.min(GH_CALL_MS, until - Date.now())
  if (left <= 0) return { exitCode: 1, stdout: '', stderr: 'the time allowed for reading GitHub ran out' }
  const r = spawnSync(argv[0], argv.slice(1), { encoding: 'utf8', timeout: left, maxBuffer: 16 * 1024 * 1024, stdio: ['ignore', 'pipe', 'pipe'] })
  if (r.error) return { exitCode: 1, stdout: '', stderr: r.error.code === 'ETIMEDOUT' ? `gh did not answer within ${Math.ceil(left / 1000)} s` : msg(r.error) }
  return { exitCode: r.status ?? 1, stdout: r.stdout ?? '', stderr: r.stderr ?? '' }
}

// The night's folder as files on this disk. A file is made whole under another name and then
// linked to its own, which fails where that name is taken, so a reader never sees half a record and
// of two writers of one name exactly one makes it.
const storeOf = (dir, writes) => ({
  list: async () => {
    try {
      return readdirSync(dir)
    } catch (err) {
      if (gone(err)) return []
      throw err
    }
  },
  read: async name => {
    try {
      return readFileSync(join(dir, name), 'utf8')
    } catch (err) {
      if (gone(err)) return null
      throw err
    }
  },
  create: async (name, text) => {
    if (!writes) throw new Error('this reading of the record writes nothing')
    mkdirSync(dir, { recursive: true })
    const tmp = join(dir, `${name}.${process.pid}.${Math.random().toString(36).slice(2, 10)}.tmp`)
    writeFileSync(tmp, text)
    try {
      linkSync(tmp, join(dir, name))
      return true
    } catch (err) {
      if (err && typeof err === 'object' && err.code === 'EEXIST') return false
      throw err
    } finally {
      rmSync(tmp, { force: true })
    }
  },
})

const [mode, ...rest] = process.argv.slice(2)

if (mode === 'judge') {
  const [record, repo, prText, nowText, bootText = '', sessionText = '', asking = ''] = rest
  if (!record || !repo || !prText || nowText === undefined) refuse('judge takes the sleep record, the repository, the pull request number and now in ms, then what sysctl printed for this boot and the session asking')
  if (!/^[\w.-]+\/[\w.-]+$/.test(repo)) refuse(`the repository is not owner/name: ${repo}`)
  if (!/^[1-9]\d*$/.test(prText)) refuse(`the pull request is not a number: ${prText}`)
  if (!/^\d+$/.test(nowText)) refuse(`now is not a whole number of ms: ${nowText}`)

  let text = null
  if (existsSync(record)) {
    try {
      text = readFileSync(record, 'utf8')
    } catch (err) {
      // Moved aside between the look and the read (a wake elsewhere) is no record, not a broken one.
      if (existsSync(record)) say({ verdict: 'unreadable', why: `the sleep record could not be read (${msg(err)})` })
    }
  }
  const reading = readSleep(text, Number(nowText), { session: bootSessionOf(sessionText), time: bootOf(bootText) })
  if (reading.state === 'unreadable') say({ verdict: 'unreadable', why: reading.why })
  if (reading.state !== 'asleep') say({ verdict: 'awake', why: reading.state })
  const policy = policyOf(reading.record.repos, repo)
  if (!deploysPinned(policy)) say({ verdict: 'not-held' })

  const store = storeOf(deploysDirOf(dirname(record), reading.record.generation), true)
  let stop
  try {
    stop = await judgeDeployStop({ repo, pr: Number(prText), session: asking, now: Number(nowText), checks: deployChecksOf(policy) }, store, ghApiOf(ghRun()))
  } catch (err) {
    say({ verdict: 'refused', why: `the record of tonight's deploys could not be checked for this merge (${msg(err)})`, next: 'Leave the green PR open and write a note for the morning report saying what is waiting and why; carry on with other work.', again: false })
  }
  say(stop.letThrough ? { verdict: 'allowed' } : { verdict: 'refused', why: stop.why, next: stop.next, again: stop.again })
}

if (mode === 'report') {
  const [dir, how, budgetText] = rest
  if (!dir || (how !== 'final' && how !== 'stored')) refuse('report takes the folder of one night\'s deploys, then final or stored, then the ms GitHub may take in all')
  if (budgetText !== undefined && !/^\d+$/.test(budgetText)) refuse(`the time GitHub may take is not a whole number of ms: ${budgetText}`)
  const until = budgetText === undefined ? undefined : Date.now() + Number(budgetText)
  say(await nightReport(storeOf(dir, false), how === 'final' ? ghApiOf(ghRun(until)) : null))
}

refuse(`it takes judge or report first, not ${mode ?? 'nothing'}`)
