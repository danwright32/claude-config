import type { EngineInterface } from 'claude-code'
import { asksNumbered } from './answered.ts'
import { sameCall } from './mod-kit/morningpicker.ts'
import { NEEDS, ROW_NEEDS } from './mod-kit/needsdan.ts'
import { askFault } from './mod-kit/shown.ts'
import { MORNING_TOOL, isNoted, keptOf, listOf, morningPickers, pickersFromBefore, rowsLeft, rowsOf, settledSaid, settling, tickedIn, waitingSaid, waitingTold, type HisWords, type KeptMorning, type Offered, type TickRow } from './morningbatch.ts'
import { actsOf, dirsOf, type Act } from './mergedeploy.ts'
import { mustAskOf, NOT_TOLD, type HeldDelivery, type HeldRefused } from './nightheld.ts'
import { expandCommands } from './nightbans.ts'
import { databaseRefusal, ghOnlyReads, ghWords, type Cmd } from './nobuild.ts'
import { typedAsItRuns } from './overnight.ts'
import { commandReads } from './refusals.ts'
import { numberedWords, settledKey, type AsksIt, type ItemState, type Named } from './settled.ts'
import { lookKinds, questionRow, sameRows, type NightQuestion } from './wake.ts'
import { mergeRunOf, movesFolder } from './winddown.ts'

/** What the wiring needs of the mod around it, each already bound to the session. */
export type MorningIo = {
  /** The sleep folder under the home folder. */
  sleepDir: () => Promise<string>
  /** Writes a file whole, or says why it could not. */
  writeWhole: (path: string, text: string) => Promise<string | null>
  /** gh under any account that answers. */
  gh: (args: string[]) => Promise<{ stdout: string } | { failures: unknown[] }>
  /** What GitHub says of one issue or pull request. */
  itemState: (item: Named) => Promise<ItemState>
  /** The session's checkout and its repository as owner/name, each null where it could not be told. */
  repo: () => Promise<{ root: string | null; slug: string | null }>
  /** The home folder; it throws where that is not known. */
  home: () => Promise<string>
  /** A command line's commands, each with mod-kit's reading of it as a git command, a gh call or a merge helper run. */
  commands: (raw: string) => Promise<readonly Cmd[]>
  /** Where a folder stands: the issues its branch names, and whether it is a checkout of the session's repository. Null when it cannot be read. */
  branchOf: (dir: string) => Promise<{ issues: number[]; own: boolean } | null>
  questionAnswered: (dir: string, n: string, answer: string) => Promise<Recorded>
  questionSettled: (dir: string, n: string, answer: string) => Promise<Recorded>
  leftUnfiled: (n: string) => Promise<string | null>
  his: () => Promise<HisWords>
}

export type Recorded = { said: string[]; told?: string[]; again?: string; kept: boolean; overruled?: true }

export type Answered = { told: string[]; handed: string[] }

const morningPickerRef = { plugin: 'scope-modes', key: 'morningPicker' } as const
const morningRowsRef = { plugin: 'scope-modes', key: 'morningRows' } as const

export type Numbered = { q: NightQuestion; repo: string | null }
type KeptRows = {
  required: [string, readonly string[] | null][] | null
  put: string[]
  facts: string[]
  mustAsk?: [string, string][]
  key: string | null
  keys: string[]
  his: string[]
  unsettled: string[]
  ticked: string[]
  numbered: [string, Numbered][]
}

let morningRows: Offered | undefined
let morningKey: string | undefined
const keysGiven = new Set<string>()
const hisQuestions = new Set<string>()
const unsettled = new Set<string>()
const tickedBefore: string[] = []
const numbered = new Map<string, Numbered>()
let rowsRead = false

const why = (err: unknown): string => (err instanceof Error ? err.message : String(err))
const strings = (v: unknown): string[] => (Array.isArray(v) ? v.filter((s): s is string => typeof s === 'string') : [])
const pairs = (v: unknown): [string, unknown][] => (Array.isArray(v) ? v.filter((p): p is [string, unknown] => Array.isArray(p) && p.length === 2 && typeof p[0] === 'string') : [])
const isQuestion = (v: unknown): v is Numbered => typeof v === 'object' && v !== null && typeof (v as { q?: unknown }).q === 'object' && (v as { q?: unknown }).q !== null
const forget = () => {
  morningRows = undefined
  morningKey = undefined
  keysGiven.clear()
  hisQuestions.clear()
  unsettled.clear()
  tickedBefore.length = 0
  numbered.clear()
}
const takeKept = (v: unknown) => {
  forget()
  if (typeof v !== 'object' || v === null) return
  const k = v as Partial<Record<keyof KeptRows, unknown>>
  if (Array.isArray(k.required))
    morningRows = {
      required: new Map(pairs(k.required).map(([n, options]) => [n, Array.isArray(options) ? strings(options) : undefined])),
      put: new Set(strings(k.put)),
      facts: new Set(strings(k.facts)),
      mustAsk: new Map(pairs(k.mustAsk).map(([n, kind]) => [n, typeof kind === 'string' && kind.trim() ? kind : NOT_TOLD])),
    }
  morningKey = typeof k.key === 'string' ? k.key : undefined
  for (const key of strings(k.keys)) keysGiven.add(key)
  for (const n of strings(k.his)) hisQuestions.add(n)
  for (const n of strings(k.unsettled)) unsettled.add(n)
  tickedBefore.push(...strings(k.ticked))
  for (const [n, a] of pairs(k.numbered)) if (isQuestion(a)) numbered.set(n, a)
}
type Unread = { unread: string }
const owed: (() => void)[] = []
const READS = 2
async function readRows($: EngineInterface): Promise<Unread | null> {
  let unread = ''
  for (let i = 0; i < READS && !rowsRead; i++) {
    try {
      const v: unknown = (await $.state.get(morningRowsRef)).value
      if (rowsRead) return null
      takeKept(v)
      rowsRead = true
      const changes = owed.splice(0)
      for (const change of changes) change()
      if (changes.length) await writeRows($)
    } catch (err) {
      unread = why(err)
    }
  }
  if (rowsRead) return null
  $.ui.log(`scope-modes: the morning's rows this session kept could not be read (${unread}), so what it keeps now is held in memory and written once they can be: a reload of the mods before then loses it`, { to: 'debug' })
  return { unread }
}
async function writeRows($: EngineInterface): Promise<void> {
  const kept: KeptRows = {
    required: morningRows === undefined ? null : [...morningRows.required].map(([n, options]) => [n, options ?? null]),
    put: [...(morningRows?.put ?? [])],
    facts: [...(morningRows?.facts ?? [])],
    mustAsk: [...(morningRows?.mustAsk ?? [])],
    key: morningKey ?? null,
    keys: [...keysGiven],
    his: [...hisQuestions],
    unsettled: [...unsettled],
    ticked: [...tickedBefore],
    numbered: [...numbered],
  }
  try {
    await $.state.set(morningRowsRef, kept as never)
  } catch (err) {
    $.ui.log(`scope-modes: the morning's rows could not be kept in this session's state (${why(err)}), so a reload of the mods before they are answered loses them`, { to: 'debug' })
  }
}
async function changeRows($: EngineInterface, change: () => void): Promise<void> {
  const unread = await readRows($)
  change()
  if (unread === null) return writeRows($)
  owed.push(change)
}
export async function morningEnded($: EngineInterface): Promise<void> {
  forget()
  owed.length = 0
  answeredUnread = undefined
  rowsRead = true
  await $.state.set(morningPickerRef, null as never)
  await $.state.set(morningRowsRef, null as never)
}
const NUMBERED_UNREAD = 501
export async function numberAsked($: EngineInterface, asked: readonly Numbered[]): Promise<NightQuestion[]> {
  if (!asked.length) return []
  const unread = await readRows($)
  const now = new Map<string, Numbered>()
  let next = unread === null ? 1 : NUMBERED_UNREAD
  for (const a of asked) {
    const key = settledKey(a.repo, a.q)
    const had = [...numbered, ...now].find(([, b]) => settledKey(b.repo, b.q) === key)?.[0]
    while (had === undefined && (numbered.has(`3.${next}`) || now.has(`3.${next}`))) next++
    const n = had ?? `3.${next}`
    now.set(n, { q: { ...a.q, n }, repo: a.repo })
  }
  await changeRows($, () => {
    for (const [n, a] of now) numbered.set(n, a)
  })
  return [...now.values()].map(a => a.q)
}
const asksNow = (n: string, words: string): boolean => {
  const had = numbered.get(n)
  return had !== undefined && asksNumbered(words, had)
}
export async function numbersGiven($: EngineInterface): Promise<{ given: ReadonlyMap<string, Numbered>; asksIt: AsksIt; unread: string | null }> {
  const unread = await readRows($)
  return { given: new Map(numbered), asksIt: asksNow, unread: unread === null ? null : unread.unread }
}
export async function questionNumbered($: EngineInterface, n: string): Promise<Numbered | undefined> {
  await readRows($)
  return numbered.get(n)
}
export async function questionsOf($: EngineInterface, rows: readonly TickRow[]): Promise<Map<string, Numbered>> {
  await readRows($)
  return new Map(rows.filter(r => r.of === undefined || isNumberedHere(r)).flatMap(r => (numbered.has(r.n) ? [[r.n, numbered.get(r.n) as Numbered] as const] : [])))
}
export async function numberedIn($: EngineInterface, questions: unknown): Promise<Map<string, Numbered>> {
  const asked = numberedWords(questions)
  if (!asked.length) return new Map()
  await readRows($)
  return new Map(asked.filter(a => asksNow(a.n, a.words)).map(a => [a.n, numbered.get(a.n) as Numbered] as const))
}
const heldSaid = (lead: string, last: boolean): string => {
  const one = tickedBefore.length === 1
  return `${lead}He ticked ${tickedBefore.join('; ')} in the pickers he answered before. Do ${one ? 'it' : 'each'} now, checking first that it is still needed${last ? '.' : `: ${one ? 'it does' : 'they do'} not wait on the rows still owed to him.`}`
}
async function handHeld($: EngineInterface, lead = '', last = false): Promise<string> {
  if (!tickedBefore.length) return ''
  const said = heldSaid(lead, last)
  const told = new Set(tickedBefore)
  await changeRows($, () => {
    tickedBefore.splice(0, tickedBefore.length, ...tickedBefore.filter(t => !told.has(t)))
  })
  return said
}
const isOfThisMorning = (r: TickRow): boolean => morningRows === undefined || (morningKey !== undefined && r.of === morningKey)
const isNumberedHere = (r: TickRow): boolean => isNoted(r) && r.of !== undefined && keysGiven.has(r.of)
const nowPut = (rows: readonly string[]) => {
  if (morningRows !== undefined) morningRows = { ...morningRows, put: new Set([...(morningRows.put ?? []), ...rows]) }
}
const nowFacts = (rows: readonly { n: string; fact?: boolean }[]) => {
  if (morningRows !== undefined) morningRows = { ...morningRows, facts: new Set([...(morningRows.facts ?? []), ...rows.filter(r => r.fact).map(r => r.n)]) }
}
export async function morningAsked($: EngineInterface, kept: KeptMorning): Promise<void> {
  await changeRows($, () => nowPut(kept.rows.filter(isOfThisMorning).map(r => r.n)))
}
const onlyStillOpen = (open: (n: string) => boolean) => {
  if (morningRows === undefined) return
  morningRows = { ...morningRows, required: new Map([...morningRows.required].filter(([n]) => open(n))) }
  for (const n of [...unsettled]) if (!morningRows.required.has(n)) unsettled.delete(n)
}
const putSaidOf = (built: ReadonlySet<string>, named: readonly string[] = []): string => {
  const put = [...(morningRows?.required.keys() ?? [])].filter(n => !named.includes(n) && !built.has(n) && morningRows?.put?.has(n))
  const one = put.length === 1
  return put.length ? `${put.join(', ')} ${one ? 'was' : 'were'} put to Dan already: go by his answer, and name ${one ? 'it' : 'one'} again only where he gave none, or it did not reach you or could not be posted.` : ''
}
export async function askedAlone($: EngineInterface, questions: unknown): Promise<void> {
  const numberedHere = numberedWords(questions)
  if (!numberedHere.length) return
  await changeRows($, () => {
    const asked = numberedHere.filter(a => asksNow(a.n, a.words)).map(a => a.n)
    for (const n of asked) if (morningRows?.required.has(n)) hisQuestions.add(n)
    nowPut(asked)
  })
}
export async function answeredAlone($: EngineInterface, n: string): Promise<void> {
  await changeRows($, () => onlyStillOpen(other => other !== n))
}
const reportRows = (o: { look: readonly string[]; parked: readonly string[] }): [string, undefined][] => [
  ...lookKinds(o.look).map((_, k): [string, undefined] => [`7.${k + 1}`, undefined]),
  ...sameRows(o.parked).map((_, k): [string, undefined] => [`8.${k + 1}`, undefined]),
]
export async function holdsNumbered($: EngineInterface): Promise<boolean> {
  return (await readRows($)) !== null || [...(morningRows?.required.keys() ?? [])].some(n => /^[78]\./.test(n))
}
export async function setMorningRows($: EngineInterface, o: { questions: readonly NightQuestion[]; merges: number; look: readonly string[]; parked: readonly string[]; banned: readonly HeldRefused[] }): Promise<void> {
  const required = new Map<string, readonly string[] | undefined>()
  o.questions.forEach((q, k) => required.set(questionRow(q, k), q.options ?? []))
  for (let k = 1; k <= o.merges; k++) required.set(`4.${k}`, undefined)
  for (const [n, options] of reportRows(o)) required.set(n, options)
  for (let k = 1; k <= o.banned.length; k++) required.set(`9.${k}`, undefined)
  const mustAsk = mustAskOf(o.banned)
  await changeRows($, () => {
    morningRows = { required: new Map(required), facts: new Set([...(morningRows?.facts ?? [])].filter(n => n.startsWith('3.') && required.has(n))), mustAsk: new Map(mustAsk) }
    morningKey = undefined
    unsettled.clear()
  })
}
export async function addMorningQuestions($: EngineInterface, questions: readonly NightQuestion[], report: { look: readonly string[]; parked: readonly string[] } = { look: [], parked: [] }): Promise<void> {
  const added = [...questions.map((q, k) => [questionRow(q, k), q.options ?? []] as [string, readonly string[] | undefined]), ...reportRows(report)]
  await changeRows($, () => {
    const put = new Set(morningRows?.put)
    const facts = new Set(morningRows?.facts)
    for (const [n] of added) {
      put.delete(n)
      if (!n.startsWith('3.')) facts.delete(n)
    }
    morningRows = { required: new Map([...(morningRows?.required ?? []), ...added]), put, facts, ...(morningRows?.mustAsk ? { mustAsk: morningRows.mustAsk } : {}) }
  })
}

// A held or refused call whose label says the reader could not tell what it does: the only kind a green pull request settles.
const UNCERTAIN_CALL = /could not be read|cannot be read|cannot follow|could not judge|could not be told/
// The worktree a folder is in, from a folder already resolved to a whole path.
const WORKTREE_OF = /^(\/.+?\/\.claude\/worktrees\/[A-Za-z0-9._-]+)(?:\/|$)/
// The git commands that change no more than the working tree they run in and the branch checked
// out there. Any other may change what every worktree shares (a branch, a tag, a remote).
const GIT_IN_WORKTREE = new Set(['add', 'am', 'apply', 'checkout', 'cherry-pick', 'clean', 'commit', 'diff', 'log', 'merge', 'mv', 'pull', 'rebase', 'reset', 'restore', 'revert', 'rm', 'show', 'status', 'switch'])
const CALL_MERGES = /merge/i
// gh's subcommands whose one number is a pull request or an issue: a run's or a release's number is neither.
const NAMES_ITEM = new Set(['pr', 'issue'])
const MOOT_WHEN_CLOSED: Readonly<Record<string, ReadonlySet<string>>> = { pr: new Set(['merge', 'close', 'ready', 'update-branch']), issue: new Set(['close']) }

const prOpenAndGreen = async (io: MorningIo, repo: string, n: number): Promise<boolean> => {
  const r = await io.gh(['pr', 'view', String(n), '--repo', repo, '--json', 'state,statusCheckRollup'])
  if (!('stdout' in r)) return false
  try {
    const j = JSON.parse(r.stdout) as { state?: unknown; statusCheckRollup?: { conclusion?: unknown; state?: unknown }[] }
    const checks = Array.isArray(j.statusCheckRollup) ? j.statusCheckRollup : []
    return j.state === 'OPEN' && checks.length > 0 && checks.every(c => ['SUCCESS', 'SKIPPED', 'NEUTRAL'].includes(String(c.conclusion ?? c.state ?? '')))
  } catch {
    return false
  }
}

// The one worktree every command of a held call ran in, where no command of it acts outside that
// worktree, or null. A command runs where the call
// itself moved to (a cd or a pushd, and a git -C after one), followed as the night's merge check follows it: a
// path the call only mentions places nothing, and neither does a command before the first move.
// A gh command, the merge helper, and a git command that is not one of GIT_IN_WORKTREE reach
// GitHub, a remote or the repository every worktree shares, which outlive the worktree.
const ranOnlyIn = (cmds: readonly Cmd[], home: string, raw: string): string | null => {
  if (!home) return null
  const dirs = dirsOf([...cmds], '', home, raw)
  let tree: string | null = null
  for (const [k, c] of cmds.entries()) {
    const at = WORKTREE_OF.exec(dirs[k] ?? '')?.[1]
    if (at === undefined || (tree !== null && at !== tree)) return null
    tree = at
    if (c.mergeHelper || c.gh || ghWords(c.words)) return null
    if (c.git ? !GIT_IN_WORKTREE.has(c.git.sub ?? '') : (c.words[0] ?? '').split('/').pop() === 'git') return null
  }
  return tree
}

const readingOf = (c: Cmd) => c.mergeHelper ?? (c.gh && NAMES_ITEM.has(c.gh.sub) ? c.gh : undefined)
const GROUPS_OR_WAITS: ReadonlySet<string> = new Set(['(', ')', 'sleep', 'wait'])
const WRITES_OUT = /^(?:\d*|&)>>?\|?(.*)$/
const TO_NOWHERE = /^(?:&\d|\/dev\/null)$/
const writesNoFile = (words: readonly string[]): boolean => {
  for (let i = 0; i < words.length; i++) {
    const out = WRITES_OUT.exec(words[i] as string)
    if (out && !TO_NOWHERE.test(out[1] || (words[++i] ?? ''))) return false
  }
  return true
}
const leavesNothingUndone = (c: Cmd): boolean => {
  if (!writesNoFile(c.words)) return false
  if (commandReads(c)) return true
  if (!typedAsItRuns(c)) return false
  if (c.git) return GIT_IN_WORKTREE.has(c.git.sub ?? '')
  if (c.gh) return ghOnlyReads(c.gh)
  return movesFolder([c]) || GROUPS_OR_WAITS.has(c.words[0] ?? '')
}
const OUTLASTS_ITS_CALL: ReadonlySet<Act['kind']> = new Set(['database', 'deploy', 'rerun'])
const NO_CHECKOUT_READ = { defaultBranch: null, currentBranch: null, scripts: null }
const plainlyOutlasts = (cmds: readonly Cmd[]): boolean =>
  cmds.some(c => databaseRefusal(c) !== undefined || actsOf(c, NO_CHECKOUT_READ).some(act => OUTLASTS_ITS_CALL.has(act.kind)))

export async function heldSettled($: EngineInterface, io: MorningIo, h: HeldDelivery): Promise<string | null> {
  const text = `${h.label} ${h.call}`
  const { slug: own } = await io.repo().catch(() => ({ root: null, slug: null }))
  const named: Named[] = []
  let judged: Cmd[]
  try {
    judged = await expandCommands(await io.commands(h.call), io.commands)
  } catch {
    return null
  }
  const uncertain = UNCERTAIN_CALL.test(h.label)
  if (uncertain ? plainlyOutlasts(judged) : judged.some(c => !readingOf(c) && !leavesNothingUndone(c))) return null
  // A call held for an effect the reader did read (a merge, a push, a branch delete) acts on
  // something the end of a worktree says nothing of, so only one it could not tell is placed.
  const tree = uncertain ? ranOnlyIn(judged, await io.home().catch(() => ''), h.call) : null
  if (tree !== null) {
    let stands: boolean | null
    try {
      stands = await $.fs.exists(tree)
    } catch {
      // Not known, so not settled by this.
      stands = null
    }
    if (stands === false) return `the worktree it ran in, ${tree.split('/').pop()}, is gone`
    const at = stands ? await io.branchOf(tree).catch(() => null) : null
    if (at?.own && own) named.push(...at.issues.map(number => ({ repo: own, number })))
  }
  const moved = movesFolder(judged)
  const mootWhenClosed = new Set<string>()
  const onlyRead = new Set<string>()
  const actsWhenClosed = new Set<string>()
  for (const c of judged) {
    const reading = readingOf(c)
    if (!reading) continue
    const run = mergeRunOf(reading, moved)
    const repo = run?.repo ?? own
    if (!run || !repo) return null
    named.push({ repo, number: run.number })
    const key = `${repo}#${run.number}`
    if (c.mergeHelper !== undefined || MOOT_WHEN_CLOSED[reading.sub]?.has(reading.act)) mootWhenClosed.add(key)
    else if (!uncertain && c.gh && ghOnlyReads(c.gh)) onlyRead.add(key)
    else actsWhenClosed.add(key)
  }
  for (const key of onlyRead) if (!mootWhenClosed.has(key)) actsWhenClosed.add(key)
  const said: string[] = []
  const seen = new Set<string>()
  for (const item of named) {
    const key = `${item.repo}#${item.number}`
    if (seen.has(key)) continue
    seen.add(key)
    const name = item.repo === own ? `#${item.number}` : key
    const state = await io.itemState(item).catch((): ItemState => ({ state: 'unchecked', why: 'not read' }))
    if (state.state === 'closed' && !actsWhenClosed.has(key)) said.push(`${name} is closed or merged`)
    else if (state.state === 'open' && uncertain && !CALL_MERGES.test(text) && (await prOpenAndGreen(io, item.repo, item.number))) said.push(`pull request ${name} is open with every check green`)
    else return null
  }
  return said.length ? said.join(', and ') : null
}

const UNREAD_AT_ALL = /GitHub was not checked at all/
const UNREAD_FOR = /could not be read from GitHub for ([\w.-]+\/[\w-]+(?:\.[\w-]+)*)/

// The fact that settles a row saying GitHub could not be read overnight (#4561), or null: the same
// read answers now. For the night's whole check that is who is signed in; for one repository's
// reads it is that repository, whose read may have failed for a reason of its own.
export const githubSettles = async (io: MorningIo, row: string): Promise<string | null> => {
  const repo = UNREAD_FOR.exec(row)?.[1]
  const read = UNREAD_AT_ALL.test(row) ? ['api', 'user', '--jq', '.login'] : repo !== undefined ? ['api', `repos/${repo}`, '--jq', '.full_name'] : null
  if (read === null) return null
  try {
    if (!('stdout' in (await io.gh(read)))) return null
  } catch {
    return null
  }
  return read[1] === 'user' ? 'GitHub answers now' : `GitHub answers for ${repo} now`
}

export const MORNING_PICKER_SCHEMA = {
  type: 'object',
  properties: {
    rows: {
      type: 'array',
      description: 'Every numbered row of the morning that is not asked alone: the tool asks the ones that need Dan and settles the rest.',
      items: {
        type: 'object',
        properties: {
          n: { type: 'string', description: 'Its number in the morning block: 3.1, 4.2, 7.1, 8.1, 9.1 and on.' },
          kind: { type: 'string', enum: ['merge', 'do', 'look'], description: 'merge: a pull request to merge. do: a held or refused action to run now. look: a row of the night\'s report.' },
          says: { type: 'string', description: 'What it is, and what a tick does, in one plain line Dan can read cold: no code, no command text.' },
          recommend: { type: 'boolean', description: 'True where you recommend ticking it. A row you recommend leaving is not asked for a risk only a tick would take: cannot-be-undone, customer-record, loosens-access, spending.' },
          pr: { type: 'number', description: 'A merge: the pull request number.' },
          control: { type: 'string', description: 'A merge: the control it changes, in a few words ("what the Slack drafts gate decides").' },
          workCount: { type: 'boolean', description: 'A merge: whether it also needs the work MacBook count.' },
          needs: { type: 'string', enum: [...ROW_NEEDS], description: `Only where the row needs Dan, the one reason that is true of it: ${ROW_NEEDS.map(kind => `${kind} (${NEEDS[kind]})`).join('; ')}. Left out, the row is settled on your recommendation and not asked, unless it was already put to him or is a 3.n question during an interview he asked for: those are asked. A merge that weakens a check, or lets more past one, is loosens-access. A 9.n row the morning names as a database change held because it deletes data, or could not be told to delete nothing, always carries cannot-be-undone and is asked whatever you recommend: given any other way it is refused.` },
          quote: { type: 'string', description: 'With needs he-asked: his own words, copied from one message he typed in this session or in the one that handed over to it, or from text he pasted that itself tells you to ask him.' },
          waitsOn: { type: 'string', description: 'An 8.n row only, where a tick would only pick it up now and what it waits on has not happened yet: what that is, in one plain line. The row is left out of the pickers and the tool itself shows it to Dan in one line, unless it was already put to him or gives a reason in needs: those are asked.' },
          answer: { type: 'string', description: 'A 3.n row you settle: the noted choice you take, word for word, or what you settled on where it was noted with none.' },
          yes: { type: 'string', description: 'A 3.n row: the noted choice a tick records, word for word.' },
          no: { type: 'string', description: 'A 3.n row: the noted choice no tick records, word for word.' },
        },
        required: ['n', 'kind', 'says', 'recommend'],
      },
    },
    alone: { type: 'array', items: { type: 'string' }, description: 'The 3.n questions noted with more or fewer than two choices, which you ask in their own pickers after these. Only ones that need Dan: settle any other as a row with an answer.' },
    unfiled: { type: 'array', items: { type: 'string' }, description: 'The proposed issues (1.n) you did not file, so no later morning offers them again. Kept whatever becomes of the rows, and may be sent alone.' },
  },
} as const
export const MORNING_PICKER_DESCRIPTION =
  'Build this morning\'s pickers after a night of sleep mode: every row that needs Dan, asked in AskUserQuestion pickers of one question each, rows of a kind as up to three tick boxes, one picker after another. A row that gives no reason he is needed is settled on your recommendation instead, and he is not asked; a row already put to him, a 3.n question during an interview he asked for, and a database change sleep mode held because it deletes data or could not be told to delete nothing, are asked all the same, and such a database change is refused unless its "needs" is "cannot-be-undone". It answers with what to do and leave, and the exact input of the first picker; each answer of his hands you the next. Called with nothing, it hands back the picker still to ask. Only his choice in a dialog acts on a row asked.'

export const FILED_ALREADY = 'it is filed already'
export const leftOutSaid = (n: string, failed: string | null): string =>
  failed === null
    ? `${n} is kept as left unfiled, so no later morning offers it.`
    : failed === FILED_ALREADY
      ? `${n} is filed already, so no later morning offers it.`
      : `${n} could not be kept as left unfiled (${failed}), so a later morning may bring it up again.`

export const notMatched = (n: string, answer: string): string => `Your answer to ${n}, "${answer}", could not be matched to its question, so a later morning may ask it again.`

const HANDED_INPUT = 'exactly this input:'
const callOf = (kept: KeptMorning) => JSON.stringify({ questions: kept.questions, metadata: kept.metadata })
const handed = (kept: KeptMorning) => `Ask Dan now with AskUserQuestion and ${HANDED_INPUT} ${callOf(kept)}`
let answeredUnread: { picker: KeptMorning; next: KeptMorning | undefined; closed: ReadonlySet<string> } | undefined
async function keptNow($: EngineInterface): Promise<KeptMorning | undefined> {
  const stored = (await $.state.get(morningPickerRef)).value as KeptMorning | null | undefined
  const kept = Array.isArray(stored?.later) ? stored : undefined
  const owes = answeredUnread
  if (owes === undefined) return kept
  if (!isStillAsked(kept, owes.picker)) {
    answeredUnread = undefined
    return kept
  }
  await $.state.set(morningPickerRef, (owes.next ?? null) as never)
  answeredUnread = undefined
  await changeRows($, () => onlyStillOpen(n => !owes.closed.has(n)))
  return owes.next
}
export async function morningWaits($: EngineInterface): Promise<boolean> {
  return (await keptNow($)) !== undefined
}
const isWordedRight = (kept: KeptMorning): boolean => [kept, ...kept.later].every(p => p.before === true || p.rows.every(isOfThisMorning))
const wordedAgain = (id: string, rows: readonly TickRow[]): KeptMorning | undefined =>
  keptOf(id, [...morningPickers(id, rows.filter(isOfThisMorning)), ...pickersFromBefore(id, rows.filter(r => !isOfThisMorning(r)))])

export async function morningPickerTool($: EngineInterface, io: MorningIo, input: Record<string, unknown>, callId: unknown): Promise<{ deny: string } | { result: string }> {
  if (input.agentId !== undefined) return { deny: 'Only the main session asks Dan the morning picker. Hand what you have back to it in your report.' }
  const id = typeof callId === 'string' && /^[A-Za-z0-9_-]{1,80}$/.test(callId) ? callId : `m${(await $.clock.now()).toString(36)}`
  const unfiled = input.unfiled === undefined ? [] : input.unfiled
  if (!Array.isArray(unfiled) || !unfiled.every(n => typeof n === 'string')) return { deny: 'Nothing was built or kept: "unfiled" is not a list of proposal numbers. Send it as a list, like ["1.1", "1.2"], or leave it out.' }
  const leftOut: string[] = []
  for (const n of unfiled) {
    leftOut.push(leftOutSaid(n, await io.leftUnfiled(n)))
  }
  const withLeftOut = (text: string) => [text, ...leftOut].filter(Boolean).join('\n')
  const unread = await readRows($)
  const holds = unread ?? (await keptNow($).then(kept => ({ kept }), (err: unknown): Unread => ({ unread: why(err) })))
  if ('unread' in holds) return { deny: withLeftOut(`The rows this session's morning holds could not be read (${holds.unread}), so no picker was built or handed back and every row is still owed to Dan. Call this tool again.`) }
  const had = holds.kept
  const dir = await io.sleepDir()
  const waiting = had === undefined || isWordedRight(had) ? had : wordedAgain(id, rowsLeft(had))
  const waitingRows = waiting === undefined ? [] : rowsLeft(waiting)
  const own = waitingRows.filter(isOfThisMorning)
  const built = new Set(own.map(r => r.n))
  if (input.rows === undefined && input.alone === undefined) {
    if (waiting !== had) await $.state.set(morningPickerRef, waiting as never)
    const unnamed = [...(morningRows?.required.keys() ?? [])].filter(n => !morningRows?.put?.has(n) && !built.has(n))
    const tickedSaid = await handHeld($)
    const said = [
      tickedSaid,
      waiting !== undefined ? handed(waiting) : '',
      unnamed.length ? `${unnamed.join(', ')} still ${unnamed.length === 1 ? 'waits' : 'wait'}: name every row in "rows" or "alone" of this tool.` : '',
      putSaidOf(built),
    ].filter(Boolean)
    if (said.length || leftOut.length) return { result: withLeftOut(said.join('\n')) }
    if (morningRows !== undefined) return { deny: 'No row of this morning is left to ask Dan.' }
  }
  if (morningRows === undefined) return { deny: withLeftOut('There is no morning to ask about in this session: sleep mode handed it no rows.') }
  const read = rowsOf(input, { ...morningRows, built, hisQuestions }, await io.his())
  if ('problem' in read) return { deny: withLeftOut(read.problem) }
  const putSaid = putSaidOf(built, [...read.rows, ...read.settled, ...read.waiting].map(r => r.n).concat(read.alone))
  const key = morningKey ?? id
  const given = new Set(read.rows.map(r => r.n))
  const settle = async (): Promise<string> => {
    await changeRows($, () => {
      morningKey = key
      keysGiven.add(key)
      nowFacts(today)
      for (const r of today.filter(isNoted)) hisQuestions.add(r.n)
    })
    const said: string[] = []
    const done = new Set(read.settled.map(s => s.n))
    const stands = new Set(done)
    for (const s of read.settled) {
      if (s.answer === undefined) continue
      const recorded = await io.questionSettled(dir, s.n, s.answer)
      said.push(...recorded.said)
      if (!recorded.kept) done.delete(s.n)
      if (!recorded.kept || recorded.overruled) stands.delete(s.n)
    }
    if (read.waiting.length) $.ui.log(waitingTold(read.waiting))
    for (const r of read.waiting) done.add(r.n)
    await changeRows($, () => {
      for (const n of [...given, ...read.alone, ...done]) unsettled.delete(n)
      for (const s of read.settled) if (s.answer !== undefined && !done.has(s.n)) unsettled.add(s.n)
      onlyStillOpen(n => !done.has(n))
    })
    return withLeftOut([waitingSaid(read.waiting), settledSaid(read.settled.filter(s => stands.has(s.n))), ...said, putSaid].filter(Boolean).join('\n'))
  }
  const today =[...read.rows.map(r => ({ ...r, of: key })), ...own.filter(r => !given.has(r.n))]
  const before = waitingRows.filter(r => !isOfThisMorning(r) && !(isNumberedHere(r) && morningRows?.required.has(r.n)))
  const alone = read.alone.length ? `ask ${listOf(read.alone)}${read.alone.length > 1 ? ', each' : ''} in its own AskUserQuestion picker, as the morning says` : ''
  const kept = !read.rows.length && own.length + before.length === waitingRows.length ? waiting : keptOf(id, [...morningPickers(id, today), ...pickersFromBefore(id, before)])
  if (kept === undefined) {
    if (!alone && !read.settled.length && !read.waiting.length) return { deny: withLeftOut(`The morning picker was not built: there is no row to ask.${putSaid ? ` ${putSaid}` : ''}`) }
    if (had !== undefined) await $.state.set(morningPickerRef, null as never)
    const settledFirst = await settle()
    return { result: [settledFirst, alone ? `No row named in this call is one to tick, so it builds no picker. Now ${alone}.` : 'No row named in this call needs Dan, so it builds no picker.'].filter(Boolean).join('\n') }
  }
  const pickers = [kept, ...kept.later]
  for (const picker of pickers) {
    const fault = askFault({ questions: picker.questions, metadata: picker.metadata })
    if (fault !== undefined) return { deny: withLeftOut(`${fault.what} would not reach Dan as written: ${fault.fault}. Nothing was asked. Say each row in fewer, plainer words.`) }
  }
  await $.state.set(morningPickerRef, kept as never)
  const settledToo = await settle()
  const count = pickers.length
  const older = pickers.filter(p => p.before)
  const olderRows = older.flatMap(p => p.rows).length
  return {
    result: [
      `This morning has ${count === 1 ? 'one picker' : `${count} pickers, each of one question, asked one after another: his answer to one hands you the next`}. ${handed(kept)}`,
      `Send exactly that.${alone ? ` After ${count === 1 ? 'it' : 'the last of them'}, ${alone}.` : ''}`,
      older.length ? `The last ${older.length === 1 ? 'of them holds' : `${older.length} of them hold`} ${olderRows === 1 ? 'a row' : `${olderRows} rows`} still waiting from an earlier morning.` : '',
      settledToo,
    ]
      .filter(Boolean)
      .join('\n'),
  }
}

const isStillAsked = (now: KeptMorning | undefined, kept: KeptMorning): now is KeptMorning => now !== undefined && callOf(now) === callOf(kept)

async function afterPicker($: EngineInterface, next: KeptMorning | undefined): Promise<string[]> {
  if (next !== undefined) return [`${1 + next.later.length === 1 ? 'One picker is' : `${1 + next.later.length} pickers are`} left. ${handed(next)}`]
  const said: string[] = []
  const tickedSaid = await handHeld($, 'That was the last picker. ', true)
  if (tickedSaid) said.push(tickedSaid)
  if (morningKey === undefined) return said
  const open = [...(morningRows?.required.keys() ?? [])].filter(n => !morningRows?.put?.has(n))
  const unasked = open.filter(n => !unsettled.has(n))
  const toSettle = open.filter(n => unsettled.has(n))
  if (unasked.length) said.push(`That was the last of this morning's pickers of rows. Still to ask, each in its own AskUserQuestion picker: ${unasked.join(', ')}.`)
  if (toSettle.length) said.push(`What you settled for ${listOf(toSettle)} could not be recorded, so ${toSettle.length === 1 ? 'it is' : 'they are'} still to settle: name ${toSettle.length === 1 ? 'it' : 'each'} to ${MORNING_TOOL} again.`)
  return said
}
export async function withoutAnswered($: EngineInterface, kept: KeptMorning, answered: readonly string[]): Promise<string> {
  const gone = new Set(answered)
  const left = [...kept.rows.filter(r => !gone.has(r.n)), ...kept.later.flatMap(p => p.rows)]
  const today = left.filter(isOfThisMorning)
  const next = keptOf(kept.id, [...morningPickers(kept.id, today), ...pickersFromBefore(kept.id, left.filter(r => !isOfThisMorning(r)))])
  await $.state.set(morningPickerRef, (next ?? null) as never)
  await changeRows($, () => onlyStillOpen(n => !gone.has(n)))
  return (await afterPicker($, next)).join(' ')
}
export async function morningRecorded($: EngineInterface, io: MorningIo, kept: KeptMorning, result: { result?: unknown }, failed = false): Promise<Answered> {
  const unread = await readRows($)
  const t = tickedIn(kept, (result.result as { answers?: unknown } | undefined)?.answers)
  const rows = listOf(kept.rows.map(r => r.n))
  const holds = await keptNow($).then(now => ({ now }), (err: unknown): Unread => ({ unread: why(err) }))
  const now = 'unread' in holds ? undefined : holds.now
  const stands = isStillAsked(now, kept)
  if ('open' in t) {
    const still = now ?? kept
    const owes = `${kept.rows.length === 1 ? 'It is' : 'They are'} still owed to him${kept.later.length ? ', and so is every row after' : ''}`
    if (t.open === 'unanswered') {
      const tickedSaid = await handHeld($)
      return {
        told: [`Nothing is recorded for ${rows}: ${failed ? 'the picker came back as a failed call' : 'you gave no answer'}, so ${kept.rows.length === 1 ? 'it is' : 'they are'} asked again the next time you write here.`],
        handed: [
          `Nothing is recorded for ${rows}: ${failed ? 'the picker came back as a failed call, with no answer' : 'he gave that question no answer'}. ${owes}. Do not ask it again now: the next time he writes in this session, ask him with AskUserQuestion and ${HANDED_INPUT} ${callOf(still)}`,
          ...(tickedSaid ? [tickedSaid] : []),
        ],
      }
    }
    if (t.open === 'typed')
      return {
        told: [`Nothing is recorded for ${rows}: you typed words in place of an answer, so ${kept.rows.length === 1 ? 'it is' : 'they are'} asked again.`],
        handed: [`Nothing is recorded for ${rows}: he typed "${t.words.slice(0, 80)}" in place of ticking, so answer what he said first. ${owes}, so ask again. ${handed(still)}`],
      }
    const settle = stands ? settling(kept, t.ticked) : still
    if (stands) await $.state.set(morningPickerRef, settle as never)
    return {
      told: [`Nothing is recorded yet for ${rows}: you ticked None as well as ${listOf(t.ticked)}, so you are asked which you meant.`],
      handed: [`Nothing is recorded for ${rows}: he ticked None as well as ${listOf(t.ticked)}. ${owes}, so ask him which he meant. ${handed(settle)}`],
    }
  }
  const told: string[] = []
  const said: string[] = []
  const unkept = new Set<string>()
  const dir = await io.sleepDir()
  for (const r of kept.rows) {
    const answer = t.ticked.includes(r.n) ? r.yes : r.no
    if (!isNoted(r) || answer === undefined) continue
    if (r.of !== undefined && !isNumberedHere(r)) {
      told.push(notMatched(r.n, answer))
      if (unread !== null) {
        unkept.add(r.n)
        said.push(`${r.n} (${r.says}) is recorded for no question: the rows this session's morning holds could not be read (${unread.unread}). His answer is "${answer}": go by it now, and name row ${r.n} to ${MORNING_TOOL} again so it can be recorded.`)
        continue
      }
      said.push(`${r.n} (${r.says}) is recorded for no question: this session's mods were reloaded since it was numbered. "${answer}" stands here only, so a later morning may offer that question again.`)
      continue
    }
    const recorded = await io.questionAnswered(dir, r.n, answer)
    told.push(...(recorded.told ?? []))
    said.push(...recorded.said)
    if (!recorded.kept) unkept.add(r.n)
    if (!recorded.kept && recorded.again !== undefined && isOfThisMorning(r)) said.push(recorded.again)
  }
  const done = kept.rows.filter(r => !unkept.has(r.n))
  const ticked = done.filter(r => t.ticked.includes(r.n))
  const left = done.filter(r => !t.ticked.includes(r.n))
  const carried = stands || 'unread' in holds ? kept.rows.filter(r => unkept.has(r.n) && !isOfThisMorning(r)) : []
  const after = keptOf(kept.id, [...kept.later, ...pickersFromBefore(kept.id, carried)])
  const next = stands ? after : now
  const closed = new Set(done.filter(r => isOfThisMorning(r) || isNumberedHere(r)).map(r => r.n))
  if (carried.length) {
    const one = carried.length === 1
    said.push(`${listOf(carried.map(r => r.n))} ${one ? 'is a row' : 'are rows'} of an earlier morning, which the tool no longer takes by name: ${one ? 'it is' : 'they are'} kept in the pickers left, so ask ${one ? 'it' : 'them'} from there.`)
  }
  const named = (r: TickRow): string => (kept.before ? `${r.n} (${r.says})` : r.n)
  const shown = [
    ticked.some(r => !isNoted(r)) ? `Ticked: ${ticked.filter(r => !isNoted(r)).map(r => `${r.n} (${r.says})`).join('; ')}.` : '',
    left.some(r => !isNoted(r)) ? `Left unticked: ${listOf(left.filter(r => !isNoted(r)).map(named))}.` : '',
  ].filter(Boolean)
  if (shown.length) told.push(shown.join(' '))
  if (ticked.length) said.push(`Dan ticked ${ticked.map(r => `${r.n} (${r.says})`).join('; ')}. Do ${ticked.length === 1 ? 'it' : 'each'} ${next === undefined ? 'now' : 'once he has answered the pickers left'}, checking first that it is still needed.`)
  const chosen = left.filter(r => isNoted(r) && r.no !== undefined)
  const dropped = left.filter(r => !chosen.includes(r))
  if (chosen.length) said.push(`Dan left ${chosen.map(r => `${named(r)} unticked, which is his answer "${r.no}"`).join('; ')}: go by ${chosen.length === 1 ? 'it' : 'each'}.`)
  if (dropped.length) said.push(`Dan left ${listOf(dropped.map(named))} unticked: ${dropped.length === 1 ? 'do not do it' : 'do none of them'}.`)
  if (stands) {
    await $.state.set(morningPickerRef, (next ?? null) as never)
    await changeRows($, () => {
      onlyStillOpen(n => !closed.has(n))
      if (next !== undefined) tickedBefore.push(...ticked.map(r => `${r.n} (${r.says})`))
    })
  }
  if ('unread' in holds) {
    answeredUnread = { picker: kept, next: after, closed }
    said.push(`The pickers this session's morning still holds could not be read (${holds.unread}), so which comes next is not known: call ${MORNING_TOOL} with nothing in it for the picker still to ask.`)
  } else said.push(...(await afterPicker($, next)))
  return { told, handed: said }
}

const fileSafe = (name: string) => name.replace(/[^A-Za-z0-9._-]/g, '_')
const morningCountPath = (dir: string, generation: string, session: string) => `${dir}/morning-pickers/${fileSafe(generation)}/${fileSafe(session)}.jsonl`
let countKept: Promise<void> = Promise.resolve()
export async function noteMorningCount($: EngineInterface, io: MorningIo, generation: string | null, asked: number): Promise<void> {
  if (generation === null) return
  const keep = async (): Promise<void> => {
    try {
      const by = await $.session.id()
      const path = morningCountPath(await io.sleepDir(), generation, by)
      const had = (await $.fs.exists(path)) ? await $.fs.read(path) : ''
      const failed = await io.writeWhole(path, `${had}${JSON.stringify({ at: await $.clock.now(), by, asked })}\n`)
      if (failed) $.ui.log(`scope-modes: how many pickers this morning asked could not be kept (${failed}), so the next night's report cannot count them`, { to: 'debug' })
    } catch (err) {
      $.ui.log(`scope-modes: how many pickers this morning asked could not be kept (${err instanceof Error ? err.message : String(err)}), so the next night's report cannot count them`, { to: 'debug' })
    }
  }
  countKept = countKept.then(keep)
  return countKept
}

export async function morningKeptFor($: EngineInterface, call: Record<string, unknown>): Promise<KeptMorning | undefined> {
  const kept = await keptNow($)
  return kept !== undefined && sameCall(kept, call) ? kept : undefined
}
