// The account limits board's repository tools, run by node (never installed):
//
//   node tools/account-limits-board.ts fixtures <dir>
//     Writes one board.json fixture per state the helper can produce, and states.json naming, for
//     every state the design rounds list, its fixture or why the helper does not produce it. Each
//     fixture is the exact text a figures run writes, from the real core with every collaborator a
//     fake (payload/mods/account-room/tests/board-fakes.ts) on a fixed clock, so a rerun gives the
//     same bytes and tests/test-account-limits-board.sh fails when a committed one differs.
//
//   node tools/account-limits-board.ts shown-cases <file>
//     Writes the cases both judgments of which accounts a Mac shows are held to, the helper's
//     `shownOn` and the app's own in Swift: for the helper's boards and each set of hidden accounts,
//     the rows and the reset order left, and the hidden accounts file as it is written and read.
//     The committed copy is payload/mods/account-room/tests/shown-cases.ts, which the mod's
//     tests and the app's tests both read; tests/test-account-limits-board.sh fails when it differs.
//
//   node tools/account-limits-board.ts scan-source <entry.ts>...
//     R10 and R13: every file the helper loads, followed from its entry points through each relative
//     import and each path.join(__dirname, ...) it loads, must name no Anthropic address and read no
//     sign in. Exit 0 clean, 1 naming each finding, 2 when a file it loads cannot be found.
//
//   node tools/account-limits-board.ts invented <list> <file>...
//     R20: every email address and organisation in the files must be on the invented list. Exit 0
//     clean, 1 naming each one that is not, 2 when the list cannot be read.

import { readFileSync, writeFileSync, mkdirSync, existsSync } from 'node:fs'
import { dirname, join, resolve } from 'node:path'
import { figuresRun } from '../payload/mods/account-room/bin/board-core.ts'
import type { BoardFileV1 } from '../payload/mods/account-room/bin/board-core.ts'
import { isShown, shownOn } from '../payload/mods/account-room/hooks/board.ts'
import { accountKey, parseHidden } from '../payload/mods/account-room/hooks/store.ts'
import type { MacFile, MacEntry } from '../payload/mods/account-room/hooks/store.ts'
import { DAY, HOUR, makeWorld, MIN, OFFLINE, OUT, REPO, T0 } from '../payload/mods/account-room/tests/board-fakes.ts'
import type { World } from '../payload/mods/account-room/tests/board-fakes.ts'

type Reading = NonNullable<MacEntry['reading']>
/** A reading of every limit: the 5 hour and the week as given, and a Fable week a quarter used. */
const full = (five: number, week: number, takenAt: number, weekResetsIn = 4 * DAY): Reading => ({
  takenAt,
  five: { used: five, resetsAt: T0 + 3 * HOUR },
  week: { used: week, resetsAt: T0 + weekResetsIn },
  fable: { used: 25, resetsAt: T0 + 5 * DAY },
})
const entry = (n: number, org: string, reading?: Reading): MacEntry => ({ email: `user${n}@example.com`, org, seenAt: T0 - MIN, ...(reading ? { reading } : {}) })
const key = (n: number) => accountKey(`uuid-${n}`, n % 2 ? `org-uuid-${n}` : '')
const ORGS = ['Org A', 'Org B', '']
const mac = (name: string, accounts: Record<string, MacEntry>): MacFile => ({ v: 2, mac: name, accounts })
const login = (n: number) => ({ accountUuid: `uuid-${n}`, organizationUuid: n % 2 ? `org-uuid-${n}` : '', emailAddress: `user${n}@example.com`, organizationName: ORGS[n % 3] as string })

const accounts = async (readings: (Reading | undefined)[]) => {
  const out: Record<string, MacEntry> = {}
  for (const [i, r] of readings.entries()) out[await key(i + 1)] = entry(i + 1, ORGS[(i + 1) % 3] as string, r)
  return out
}

const run = async (w: World) => {
  await figuresRun(w.helper(), { out: OUT, version: 1, repo: REPO })
  return w.d.files[OUT] as string
}

/** The board of three accounts at a limit and one with room, with `who` signed in. */
const threeAtALimit = async (who: Parameters<typeof makeWorld>[1]) => {
  const at = T0 - 5 * MIN
  const atLimit = (fiveResetsIn: number, week: number, weekResetsIn: number): Reading => ({
    takenAt: at,
    five: { used: 100, resetsAt: T0 + fiveResetsIn },
    week: { used: week, resetsAt: T0 + weekResetsIn },
    fable: { used: 25, resetsAt: T0 + 5 * DAY },
  })
  const readings = [atLimit(3 * HOUR, 100, 3 * DAY), atLimit(20 * MIN, 60, 4 * DAY), atLimit(HOUR, 100, 2 * DAY + 9 * HOUR + 47 * MIN), full(10, 30, at)]
  return run(makeWorld({ 'mac-one': mac('mac-one', await accounts(readings)) }, who))
}

/** Each fixture: the world and the runs that leave the board in its state. */
const FIXTURES: Record<string, () => Promise<string>> = {
  'fresh-figures': async () => run(makeWorld({ 'mac-one': mac('mac-one', await accounts([full(20, 40, T0 - 5 * MIN), full(10, 30, T0 - 5 * MIN), full(5, 12, T0 - 5 * MIN)])) }, login(1))),
  'figure-with-time-read': async () => run(makeWorld({ 'mac-one': mac('mac-one', await accounts([full(20, 40, T0 - 2 * HOUR), full(10, 30, T0 - 5 * MIN)])) }, login(1))),
  'never-read-successfully': async () => {
    const w = makeWorld({ 'mac-one': mac('mac-one', await accounts([full(20, 40, T0 - 5 * MIN)])) }, login(1))
    w.r.state.fault = OFFLINE
    return run(w)
  },
  'no-accounts-yet': async () => run(makeWorld({}, {})),
  'reader-failed': async () => {
    const w = makeWorld({ 'mac-one': mac('mac-one', await accounts([full(20, 40, T0 - 5 * MIN), full(10, 30, T0 - 5 * MIN)])) }, login(1))
    await run(w)
    w.advance(2 * HOUR)
    w.r.state.fault = OFFLINE
    return run(w)
  },
  'limit-with-no-figure-yet': async () => run(makeWorld({ 'mac-one': mac('mac-one', await accounts([full(20, 40, T0 - 5 * MIN), { takenAt: T0 - 5 * MIN, five: { used: 15, resetsAt: T0 + 3 * HOUR } }, undefined])) }, login(1))),
  'not-read-for-8-days': async () => run(makeWorld({ 'mac-one': mac('mac-one', await accounts([full(20, 40, T0 - 5 * MIN), full(10, 30, T0 - 9 * DAY)])) }, login(1))),
  'more-accounts-than-fit': async () => run(makeWorld({ 'mac-one': mac('mac-one', await accounts(Array.from({ length: 9 }, (_, i) => full(5 + i * 9, 10 + i * 8, T0 - 5 * MIN)))) }, login(1))),
  'use-first-and-at-limit': async () => run(makeWorld({ 'mac-one': mac('mac-one', await accounts([full(20, 40, T0 - 5 * MIN), full(100, 60, T0 - 5 * MIN), full(10, 35, T0 - 5 * MIN, 6 * HOUR)])) }, login(1))),
  // R14, R36: one account whose week is full with a 5 hour limit at 30 that resets after the week,
  // the account in use with room, and one whose 5 hour limit is itself full and resets after the
  // week. The week resets inside the timeline, so its later entries show the 5 hour and Fable
  // limits' own figures again.
  'week-full': async () => {
    const at = T0 - 5 * MIN
    const weekFull = (five: number): Reading => ({
      takenAt: at,
      five: { used: five, resetsAt: T0 + 3 * HOUR },
      week: { used: 100, resetsAt: T0 + 20 * MIN },
      fable: { used: 40, resetsAt: T0 + 5 * DAY },
    })
    return run(makeWorld({ 'mac-one': mac('mac-one', await accounts([weekFull(30), full(10, 30, at), weekFull(100)])) }, login(2)))
  },
  // Three accounts at a limit, the one in use among them, and one with room: the board names one
  // reset time, for the account back soonest. That account's 5 hour limit resets inside the
  // timeline, so a later entry names the next one back, whose full week holds it until another day.
  'three-at-a-limit': async () => threeAtALimit(login(1)),
  'login-unreadable': async () => {
    const w = makeWorld({ 'mac-one': mac('mac-one', await accounts([full(20, 40, T0 - 5 * MIN), full(10, 30, T0 - 5 * MIN)])) }, login(1))
    await run(w)
    w.advance(MIN)
    w.who.account = null
    return run(w)
  },
  'mac-file-unparseable': async () => {
    const w = makeWorld({ 'mac-one': mac('mac-one', await accounts([full(20, 40, T0 - 5 * MIN)])), 'mac-two': mac('mac-two', {}) }, login(1))
    await run(w)
    w.advance(MIN)
    w.r.state.files['mac-two.json'] = '{ not json'
    return run(w)
  },
}

/** Every state the design rounds list (plan, phase 1), with its fixture or why the helper does not produce it. */
const STATES: Record<string, string | { not: string }> = {
  loading: { not: 'the app shows it before any board.json exists, so no board holds it' },
  'a figure with its time read': 'figure-with-time-read',
  'never read successfully': 'never-read-successfully',
  'no accounts yet': 'no-accounts-yet',
  'a failed lookup': 'reader-failed',
  'sign in again': { not: 'lookup sign ins come in phase 6, and this helper runs no lookup' },
  'lookups stopped': { not: 'lookup sign ins come in phase 6, and this helper runs no lookup' },
  'a limit with no figure yet': 'limit-with-no-figure-yet',
  'an account with no such limit': { not: 'a reading cannot say yet that a plan has no such limit, so a Fable week with no figure is on the board as a limit with no figure yet' },
  'not read for 8 days': 'not-read-for-8-days',
  'more accounts than fit': 'more-accounts-than-fit',
  'not updating': 'fresh-figures',
  'could not start the reader': { not: 'the app records it, since a reader that did not start writes no board (phase 4)' },
  'the app behind the code': { not: 'the app compares its own commit with the code on disk (phase 4)' },
  '"Go live" waiting': { not: 'Go live comes in phase 6' },
  '"Go live" timed out': { not: 'Go live comes in phase 6' },
  '"Go live" wrong account': { not: 'Go live comes in phase 6' },
  '"Go live" stopped': { not: 'Go live comes in phase 6' },
}

/**
 * The boards the shown cases are judged on, each the helper's own: three accounts at a limit and one
 * with room, with each account in turn in use and with none; an account to use first beside one at
 * a limit; and more accounts than a tile fits. The last is a board the helper never writes, whose
 * first reset time names an account with no row: hiding an account must leave that time where it
 * is, so that no other account's time is shown in its place.
 */
const STRAY = 'a reset time for an account with no row'
const SHOWN_BOARDS: Record<string, () => Promise<string>> = {
  ...Object.fromEntries([1, 2, 3, 4].map(n => [`three at a limit, account ${n} in use`, () => threeAtALimit(login(n))])),
  'three at a limit, no account in use': () => threeAtALimit({}),
  'use first and at a limit': FIXTURES['use-first-and-at-limit'] as () => Promise<string>,
  'more accounts than fit': FIXTURES['more-accounts-than-fit'] as () => Promise<string>,
  [STRAY]: () => threeAtALimit(login(1)),
}
/** A key no account carries. */
const NOBODY = '0000000000000000'

const subsets = <T>(of: T[]): T[][] => of.reduce<T[][]>((sets, x) => sets.concat(sets.map(s => [...s, x])), [[]])

/** The hidden accounts file as the app writes it for these keys. */
const hiddenText = (keys: string[]) => `${JSON.stringify({ v: 1, hidden: [...keys].sort() })}\n`

/** Texts that are no hidden accounts file this version reads. */
const UNREADABLE = ['', '{ not json', '[]', '{"v":1}', '{"hidden":[]}', '{"v":2,"hidden":[]}', '{"v":"1","hidden":[]}', '{"v":1,"hidden":["a",7]}', '{"v":1,"hidden":{}}', 'null']

/**
 * Writes the cases that hold the app's own judgment of which accounts are shown to this one: for
 * each board and each set of hidden accounts, the rows and the reset order `shownOn` gives, and the
 * hidden accounts file as each side must write and read it.
 */
const shownCases = async (file: string) => {
  const boards: Record<string, { rows: { key: string; inUse: boolean; atLimit: boolean }[]; resetOrder: { key: string; window: string; at: number }[] }> = {}
  const cases: { board: string; hidden: string[]; rows: string[]; resetOrder: string[] }[] = []
  for (const [name, make] of Object.entries(SHOWN_BOARDS)) {
    const written = (JSON.parse(await make()) as BoardFileV1).entries[0]
    if (!written) throw new Error(`the board "${name}" has no entry`)
    const now = name === STRAY ? { ...written, resetOrder: [{ key: NOBODY, window: 'five' as const, at: written.at + MIN }, ...written.resetOrder] } : written
    const keys = now.rows.map(r => r.key)
    boards[name] = { rows: now.rows.map(r => ({ key: r.key, inUse: r.inUse, atLimit: r.atLimit })), resetOrder: now.resetOrder.map(t => ({ key: t.key, window: t.window, at: t.at })) }
    const sets = keys.length <= 4 ? [...subsets(keys), [NOBODY], [NOBODY, ...keys]] : [[], ...keys.map(k => [k]), keys, [NOBODY]]
    for (const hidden of sets) {
      const shown = shownOn(now, new Set(hidden))
      if (shown.rows.some(r => !isShown(r.key, r.inUse, new Set(hidden)))) throw new Error(`"${name}": shownOn kept a row isShown refuses`)
      cases.push({ board: name, hidden, rows: shown.rows.map(r => r.key), resetOrder: shown.resetOrder.map(t => t.key) })
    }
  }
  const some = Object.values(boards)[0]?.rows.map(r => r.key) ?? []
  const files = [[], some.slice(0, 1), [...some].reverse()].map(hidden => ({ hidden: [...hidden].sort(), text: hiddenText(hidden) }))
  for (const f of files) {
    const read = parseHidden(f.text)
    if (typeof read === 'string' || [...read].sort().join() !== f.hidden.join()) throw new Error(`the mod does not read ${JSON.stringify(f.text)} as ${f.hidden.join()}`)
  }
  for (const text of UNREADABLE) if (typeof parseHidden(text) !== 'string') throw new Error(`the mod reads ${JSON.stringify(text)} as a hidden accounts file`)
  const line = (v: unknown) => JSON.stringify(v)
  // The mod's test runner loads code only, so the cases are a module: one line of code and then
  // JSON, which the app's tests read from the first brace on.
  const text = [
    '// Written by tools/account-limits-board.ts shown-cases. Never edit it by hand.',
    'export default {',
    `"boards": {\n${Object.entries(boards).map(([n, b]) => `${line(n)}: ${line(b)}`).join(',\n')}\n},`,
    `"cases": [\n${cases.map(line).join(',\n')}\n],`,
    `"files": [\n${files.map(line).join(',\n')}\n],`,
    `"unreadable": ${line(UNREADABLE)}`,
    '}',
    '',
  ].join('\n')
  mkdirSync(dirname(file), { recursive: true })
  writeFileSync(file, text)
  return 0
}

const fixtures = async (dir: string) => {
  mkdirSync(dir, { recursive: true })
  for (const [name, make] of Object.entries(FIXTURES)) writeFileSync(join(dir, `${name}.json`), await make())
  for (const [state, f] of Object.entries(STATES)) if (typeof f === 'string' && !(f in FIXTURES)) throw new Error(`the state "${state}" names ${f}, which is no fixture`)
  const manifest = Object.fromEntries(Object.entries(STATES).map(([state, f]) => [state, typeof f === 'string' ? { fixture: `${f}.json`, ...(state === 'not updating' ? { where: 'the last entry of every fixture' } : {}) } : { notProduced: f.not }]))
  writeFileSync(join(dir, 'states.json'), `${JSON.stringify(manifest, null, 2)}\n`)
  return 0
}

// R13: an Anthropic address as code would contact it. "claude.ai" alone is the site's name in copy.
const ADDRESS: readonly RegExp[] = [/anthropic\.com/i, /\/\/([a-z0-9-]+\.)*claude\.(ai|com)\b/i, /\b[a-z0-9-]+\.claude\.(ai|com)\b/i, /\bclaude\.(ai|com)\//i]
// R10 and R13: what reading a sign in takes on a Mac: the keychain, Claude Code's credentials file,
// or the variables that carry a key or token.
const SIGN_IN_READ: readonly RegExp[] = [/keychain/i, /security\s+find-(generic|internet)-password/i, /Claude Code-credentials/i, /\.credentials\.json/i, /CLAUDE_CODE_OAUTH_TOKEN/, /ANTHROPIC_API_KEY/, /ANTHROPIC_AUTH_TOKEN/]

/** The files a module loads: each relative import, and each path.join(__dirname, ...) of plain strings. */
const loads = (file: string, text: string): string[] => {
  const out: string[] = []
  for (const m of text.matchAll(/(?:from|import)\s*\(?\s*['"](\.{1,2}\/[^'"]+)['"]/g)) out.push(resolve(dirname(file), m[1] as string))
  for (const m of text.matchAll(/path\.join\(\s*__dirname\s*,((?:\s*'[^']*'\s*,?)+)\)/g)) {
    const parts = [...(m[1] as string).matchAll(/'([^']*)'/g)].map(p => p[1] as string)
    out.push(resolve(dirname(file), ...parts))
  }
  return out
}

const scanSource = (entries: string[]) => {
  const seen = new Set<string>()
  const queue = entries.map(e => resolve(e))
  const findings: string[] = []
  while (queue.length) {
    const file = queue.shift() as string
    if (seen.has(file)) continue
    seen.add(file)
    if (!existsSync(file)) {
      console.log(`scan-source: ${file} is loaded by the helper and is not there, so the scan cannot vouch for it`)
      return 2
    }
    const text = readFileSync(file, 'utf8')
    text.split('\n').forEach((line, i) => {
      const t = line.trim()
      // Whole comment lines are prose; a line of code is always read, strings included.
      if (t.startsWith('//') || t.startsWith('/*') || t.startsWith('*')) return
      for (const re of ADDRESS) if (re.test(line)) findings.push(`${file}:${i + 1}: names an Anthropic address (${re}): ${t.slice(0, 160)}`)
      for (const re of SIGN_IN_READ) if (re.test(line)) findings.push(`${file}:${i + 1}: reads a sign in (${re}): ${t.slice(0, 160)}`)
    })
    queue.push(...loads(file, text))
  }
  for (const f of findings) console.log(`scan-source: ${f}`)
  console.log(`scan-source: ${seen.size} files the helper loads were read, ${findings.length} findings`)
  return findings.length ? 1 : 0
}

const EMAIL = /[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}/g
const ORG = /["']?(?:org|organizationName)["']?\s*:\s*["']([^"']*)["']/g

const invented = (listPath: string, files: string[]) => {
  let list: string
  try {
    list = readFileSync(listPath, 'utf8')
  } catch (err) {
    console.log(`invented: the invented list ${listPath} could not be read: ${String((err as Error).message)}`)
    return 2
  }
  const allowed = { email: new Set<string>(), org: new Set<string>() }
  for (const line of list.split('\n')) {
    const m = /^(email|org)\t(.*)$/.exec(line)
    if (m) allowed[m[1] as 'email' | 'org'].add(m[2] as string)
  }
  const findings: string[] = []
  let checked = 0
  for (const file of files) {
    // A readings file held inside a board is JSON in a string, its quotes escaped, so it is read
    // with them undone too.
    let raw: string
    try {
      raw = readFileSync(file, 'utf8')
    } catch (err) {
      console.log(`invented: ${file} could not be read, so it was not checked: ${String((err as Error).message)}`)
      return 2
    }
    const text = `${raw}\n${raw.replace(/\\"/g, '"')}`
    for (const m of text.matchAll(EMAIL)) {
      checked++
      if (!allowed.email.has(m[0])) findings.push(`${file}: the email ${m[0]} is not on the invented list`)
    }
    for (const m of text.matchAll(ORG)) {
      // A personal account has no organisation, and an empty one names nobody.
      if (m[1] === '') continue
      checked++
      if (!allowed.org.has(m[1] as string)) findings.push(`${file}: the organisation "${m[1]}" is not on the invented list`)
    }
  }
  for (const f of [...new Set(findings)]) console.log(`invented: ${f}`)
  console.log(`invented: ${files.length} files, ${checked} emails and organisations checked, ${new Set(findings).size} not invented`)
  return findings.length ? 1 : 0
}

const [cmd, ...rest] = process.argv.slice(2)
const code =
  cmd === 'fixtures' && rest.length === 1
    ? await fixtures(rest[0] as string)
    : cmd === 'shown-cases' && rest.length === 1
      ? await shownCases(rest[0] as string)
      : cmd === 'scan-source' && rest.length >= 1
        ? scanSource(rest)
        : cmd === 'invented' && rest.length >= 2
          ? invented(rest[0] as string, rest.slice(1))
          : (console.log('usage: account-limits-board.ts fixtures <dir> | shown-cases <file> | scan-source <entry.ts>... | invented <list> <file>...'), 2)
process.exitCode = code
