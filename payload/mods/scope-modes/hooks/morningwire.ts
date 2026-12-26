// The morning picker's wiring (claude-config#4561): the tool that builds the one call, the checks
// that settle a row before it is asked, the record of what Dan ticked, and the count of pickers a
// morning asked. What it needs of the mod around it (the sleep folder, a whole file write, gh, the
// record of an answered question) is handed in already bound to the session, so it can be read
// without the rest of the mod. The words Dan reads and what his answers tick are morningbatch.ts's.
import type { EngineInterface } from 'claude-code'
import { sameCall } from './mod-kit/morningpicker.ts'
import { NEEDS } from './mod-kit/needsdan.ts'
import { askFault } from './mod-kit/shown.ts'
import { MORNING_TOOL, besideOf, listOf, morningCall, pageOf, pastedTicks, readBackCall, rowsOf, settledSaid, tickedIn, type HisWords, type KeptMorning, type Offered } from './morningbatch.ts'
import { dirsOf } from './mergedeploy.ts'
import type { HeldDelivery } from './nightheld.ts'
import { expandCommands } from './nightbans.ts'
import { ghWords, type Cmd } from './nobuild.ts'
import type { ItemState, Named } from './settled.ts'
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

export type Recorded = { said: string[]; kept: boolean; overruled?: true }

const morningPickerRef = { plugin: 'scope-modes', key: 'morningPicker' } as const

let morningRows: Offered | undefined
const nowBuilt = (rows: readonly { n: string; fact?: boolean }[], newPage = false) => {
  if (morningRows !== undefined) morningRows = { ...morningRows, paged: newPage ? new Set() : morningRows.paged, built: new Set(rows.map(r => r.n)), facts: new Set([...(morningRows.facts ?? []), ...rows.filter(r => r.fact).map(r => r.n)]) }
}
const nowPut = (rows: readonly string[]) => {
  if (morningRows !== undefined) morningRows = { ...morningRows, put: new Set([...(morningRows.put ?? []), ...rows]), paged: new Set([...(morningRows.paged ?? [])].filter(n => !rows.includes(n))), built: new Set([...(morningRows.built ?? [])].filter(n => !rows.includes(n))) }
}
const nowPaged = (rows: readonly string[]) => {
  if (morningRows !== undefined) morningRows = { ...morningRows, paged: new Set([...(morningRows.paged ?? []), ...rows]), built: new Set([...(morningRows.built ?? [])].filter(n => !rows.includes(n))) }
}
export const morningAsked = (kept: { rows: readonly { n: string }[]; page: readonly string[]; readback?: readonly string[] }) => {
  const onPage = kept.readback === undefined ? kept.page : kept.rows.map(r => r.n)
  nowPut(kept.rows.map(r => r.n).filter(n => !onPage.includes(n)))
  nowPaged(onPage)
}
const onlyStillOpen = (open: (n: string) => boolean) => {
  if (morningRows !== undefined) morningRows = { ...morningRows, required: new Map([...morningRows.required].filter(([n]) => open(n))) }
}
const alreadyPutSaid = (named: readonly string[] = []): string => {
  const unnamed = [...(morningRows?.required.keys() ?? [])].filter(n => !named.includes(n))
  const built = unnamed.filter(n => morningRows?.built?.has(n))
  const paged = unnamed.filter(n => morningRows?.paged?.has(n) && !built.includes(n))
  const put = unnamed.filter(n => morningRows?.put?.has(n) && !built.includes(n) && !paged.includes(n))
  const one = put.length === 1
  const builtSaid = built.length ? `${built.join(', ')} ${built.length === 1 ? 'is' : 'are'} in the picker already built and not asked yet: ask Dan with it.` : ''
  const putSaid = put.length ? `${put.join(', ')} ${one ? 'was' : 'were'} put to Dan already: go by his answer, and name ${one ? 'it' : 'one'} again only where he gave none, or it did not reach you or could not be posted.` : ''
  const pagedSaid = paged.length ? `${paged.join(', ')} ${paged.length === 1 ? 'waits' : 'wait'} on this morning's page for Dan to tick and paste back: ask him for that, or name ${paged.length === 1 ? 'it' : 'them'} again to ask in the picker.` : ''
  return [builtSaid, pagedSaid, putSaid].filter(Boolean).join(' ')
}
export const askedAlone = (questions: unknown) =>
  nowPut((Array.isArray(questions) ? questions : []).map(q => /^\s*(3\.\d+)\b/.exec(String((q as { question?: unknown } | null)?.question ?? ''))?.[1]).filter((n): n is string => n !== undefined))
export const answeredAlone = (n: string) => onlyStillOpen(other => other !== n)
export const setMorningRows = (o: { questions: readonly NightQuestion[]; merges: number; look: readonly string[]; parked: readonly string[]; banned: number }) => {
  const required = new Map<string, readonly string[] | undefined>()
  o.questions.forEach((q, k) => required.set(questionRow(q, k), q.options ?? []))
  for (let k = 1; k <= o.merges; k++) required.set(`4.${k}`, undefined)
  lookKinds(o.look).forEach((_, k) => required.set(`7.${k + 1}`, undefined))
  sameRows(o.parked).forEach((_, k) => required.set(`8.${k + 1}`, undefined))
  for (let k = 1; k <= o.banned; k++) required.set(`9.${k}`, undefined)
  morningRows = { required }
  morningPage = undefined
  morningPageId = undefined
}
export const addMorningQuestions = (questions: readonly NightQuestion[]) => {
  const added = questions.map((q, k) => [questionRow(q, k), q.options ?? []] as const)
  const put = new Set(morningRows?.put)
  const built = new Set(morningRows?.built)
  const paged = new Set(morningRows?.paged)
  const facts = new Set(morningRows?.facts)
  for (const [n] of added) {
    put.delete(n)
    built.delete(n)
    paged.delete(n)
    facts.delete(n)
  }
  morningRows = { required: new Map([...(morningRows?.required ?? []), ...added]), built, paged, put, facts }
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
// worktree, or null. No folder is recorded with a held call, so a command runs where the call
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
  // A call held for an effect the reader did read (a merge, a push, a branch delete) acts on
  // something the end of a worktree says nothing of, so only one it could not tell is placed.
  const tree = UNCERTAIN_CALL.test(h.label) ? ranOnlyIn(judged, await io.home().catch(() => ''), h.call) : null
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
  const actsWhenClosed = new Set<string>()
  for (const c of judged) {
    const reading = c.mergeHelper ?? (c.gh && NAMES_ITEM.has(c.gh.sub) ? c.gh : undefined)
    if (!reading) continue
    const run = mergeRunOf(reading, moved)
    const repo = run?.repo ?? own
    if (!run || !repo) return null
    named.push({ repo, number: run.number })
    if (c.mergeHelper === undefined && !MOOT_WHEN_CLOSED[reading.sub]?.has(reading.act)) actsWhenClosed.add(`${repo}#${run.number}`)
  }
  const said: string[] = []
  const seen = new Set<string>()
  for (const item of named) {
    const key = `${item.repo}#${item.number}`
    if (seen.has(key)) continue
    seen.add(key)
    const name = item.repo === own ? `#${item.number}` : key
    const state = await io.itemState(item).catch((): ItemState => ({ state: 'unchecked', why: 'not read' }))
    if (state.state === 'closed' && !actsWhenClosed.has(key)) said.push(`${name} is closed or merged`)
    else if (state.state === 'open' && UNCERTAIN_CALL.test(h.label) && !CALL_MERGES.test(text) && (await prOpenAndGreen(io, item.repo, item.number))) said.push(`pull request ${name} is open with every check green`)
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
          needs: { type: 'string', enum: Object.keys(NEEDS), description: `Only where the row needs Dan, the one reason that is true of it: ${Object.entries(NEEDS).map(([kind, means]) => `${kind} (${means})`).join('; ')}. Left out, the row is settled on your recommendation and not asked, unless it was already put to him or is a 3.n question during an interview he asked for: those are asked. A merge that weakens a check, or lets more past one, is loosens-access.` },
          quote: { type: 'string', description: 'With needs he-asked: his own words, copied from one message he typed in this session.' },
          answer: { type: 'string', description: 'A 3.n row you settle: the noted choice you take, word for word, or what you settled on where it was noted with none.' },
          yes: { type: 'string', description: 'A 3.n row: the noted choice a tick records, word for word.' },
          no: { type: 'string', description: 'A 3.n row: the noted choice no tick records, word for word.' },
        },
        required: ['n', 'kind', 'says', 'recommend'],
      },
    },
    alone: { type: 'array', items: { type: 'string' }, description: 'The 3.n questions noted with more or fewer than two choices, which you ask in their own pickers after this one. Only ones that need Dan: settle any other as a row with an answer.' },
    unfiled: { type: 'array', items: { type: 'string' }, description: 'The proposed issues (1.n) you did not file, so no later morning offers them again. Kept whatever becomes of the rows, and may be sent alone.' },
    beside: { type: 'object', description: 'What the bigger is better guard\'s batch tool answered as "beside", unchanged.' },
    pasted: { type: 'string', description: 'Only after Dan ticked the page: the line he pasted, as he pasted it. The tool reads it back to him, and only his choice there records anything.' },
  },
} as const
export const MORNING_PICKER_DESCRIPTION =
  'Build this morning\'s one picker after a night of sleep mode: every row that needs Dan in ONE AskUserQuestion call of up to four questions, rows of a kind as tick boxes, with the rest on a page he ticks. A row that gives no reason he is needed is settled on your recommendation instead, and he is not asked; a row already put to him, and a 3.n question during an interview he asked for, are asked all the same. It answers with what to do and leave, and the exact input to ask him with where a row is left to ask. After he ticks the page and pastes his selection, call it again with "pasted" for the read back. Only his choice in a dialog acts on a row asked.'

export const FILED_ALREADY = 'it is filed already'
export const leftOutSaid = (n: string, failed: string | null): string =>
  failed === null
    ? `${n} is kept as left unfiled, so no later morning offers it.`
    : failed === FILED_ALREADY
      ? `${n} is filed already, so no later morning offers it.`
      : `${n} could not be kept as left unfiled (${failed}), so a later morning may bring it up again.`

const HANDED_INPUT = 'exactly this input:'
const morningPagePath = (dir: string, id: string) => `${dir}/morning/${id}.html`

// The morning picker tool: builds the one call from the rows the session names, or the read back of
// the page from the line Dan pasted, keeps it in this mod's own state, and hands back the input.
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
  const beside = input.beside === undefined ? undefined : besideOf(input.beside)
  if (input.beside !== undefined && beside === undefined) return { deny: withLeftOut('The morning picker was not built: "beside" is not a question a guard handed over. Pass what the guard\'s tool answered as "beside", unchanged, or leave it out.') }
  const dir = await io.sleepDir()
  const handed = (kept: KeptMorning) => `Ask Dan now with AskUserQuestion and ${HANDED_INPUT} ${JSON.stringify({ questions: kept.questions, metadata: kept.metadata })}`
  const unread = (kept: KeptMorning) => askFault({ questions: kept.questions, metadata: kept.metadata })
  if (input.pasted !== undefined) {
    const ticks = typeof input.pasted === 'string' ? pastedTicks(input.pasted) : undefined
    const pageId = morningPageId
    if (!morningPage || pageId === undefined) return { deny: withLeftOut('There is no morning page to read back: no row of this morning was put on one.') }
    if (ticks === undefined || ticks.id !== pageId) return { deny: withLeftOut(`That is not the line this morning's page copies. Ask Dan to press Copy selection on the page and paste what it copies; it begins "Morning ticks ${pageId}:".`) }
    const stray = ticks.rows.find(n => !morningPage?.page.includes(n))
    if (stray !== undefined) return { deny: withLeftOut(`The pasted line names ${stray}, which is no row on this morning's page.`) }
    const other = morningPage.besideRows ?? []
    if (ticks.other.some(k => !other.some(r => r.key === k))) return { deny: withLeftOut('The pasted line names a row of another guard that is not on this morning\'s page.') }
    if (ticks.other.length && beside === undefined)
      return { deny: withLeftOut(`The page also holds the bigger is better guard's rows, which only that guard reads back: call mcp__bigger-is-better__batch again with "ticked": ${JSON.stringify(ticks.other)} beside the same "bigger" and "why", then call this tool again with the same "pasted" and what it answers as "beside".`) }
    // A page of the other guard's rows alone, with none ticked, leaves this mod nothing to read back:
    // a call of no questions is never built. Only that guard's own picker keeps or builds its rows.
    if (!morningPage.page.length && beside === undefined)
      return { result: withLeftOut('Nothing was built to ask: the page held no row of this morning\'s own, and Dan ticked none of the bigger is better guard\'s rows on it. If he chose to pick those himself, call mcp__bigger-is-better__batch again with "ticked": [] beside the same "bigger" and "why", and ask with the input it hands back: his answer there is what keeps each as built. If he already answered the guard\'s question in the picker, nothing more is needed.') }
    const kept = readBackCall(id, morningPage, ticks.rows, beside)
    const fault = unread(kept)
    if (fault !== undefined) return { deny: withLeftOut(`${fault.what} would not reach Dan as written: ${fault.fault}. Nothing was asked.`) }
    await $.state.set(morningPickerRef, kept as never)
    nowBuilt(kept.rows)
    return { result: withLeftOut(`The read back of the page is built. ${handed(kept)}`) }
  }
  if (leftOut.length && input.rows === undefined && input.alone === undefined && beside === undefined) {
    const waiting = [...(morningRows?.required.keys() ?? [])].filter(n => !morningRows?.put?.has(n) && !morningRows?.paged?.has(n) && !morningRows?.built?.has(n))
    return {
      result: withLeftOut(
        [
          waiting.length ? `${waiting.join(', ')} still ${waiting.length === 1 ? 'waits' : 'wait'}: name every row in "rows" or "alone" of this tool.` : '',
          alreadyPutSaid(),
        ]
          .filter(Boolean)
          .join('\n'),
      ),
    }
  }
  if (morningRows === undefined) return { deny: withLeftOut('There is no morning to ask about in this session: sleep mode handed it no rows.') }
  const read = rowsOf(input, morningRows, await io.his())
  if ('problem' in read) return { deny: withLeftOut(read.problem) }
  const putSaid = alreadyPutSaid([...read.rows.map(r => r.n), ...read.settled.map(r => r.n), ...read.alone])
  const settle = async (): Promise<string> => {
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
    onlyStillOpen(n => !done.has(n))
    return withLeftOut([settledSaid(read.settled.filter(s => stands.has(s.n))), ...said, putSaid].filter(Boolean).join('\n'))
  }
  // A night whose every row is a question asked alone has no call to build, and the morning sent
  // the session here all the same: it is answered with what to ask, never refused.
  if (!read.rows.length && beside === undefined && read.alone.length) {
    const several = read.alone.length > 1
    const settledFirst = await settle()
    return { result: `${settledFirst ? `${settledFirst}\n` : ''}No row named in this call is one to tick, so it builds no picker. Ask ${several ? `${read.alone.slice(0, -1).join(', ')} and ${read.alone.at(-1)}` : read.alone[0]} now, ${several ? 'each in its own AskUserQuestion picker' : 'in its own AskUserQuestion picker'}, as the morning says.` }
  }
  const kept = morningCall(id, read.rows, beside)
  if (kept === undefined && read.settled.length) return { result: `No row named in this call needs Dan, so it builds no picker.\n${await settle()}` }
  if (kept === undefined) return { deny: withLeftOut(`The morning picker was not built: there is no row to ask and no question beside it.${putSaid ? ` ${putSaid}` : ''}`) }
  const fault = unread(kept)
  if (fault !== undefined) return { deny: withLeftOut(`${fault.what} would not reach Dan as written: ${fault.fault}. Nothing was asked. Say each row in fewer, plainer words.`) }
  let page = ''
  const makesPage = kept.page.length > 0 || Boolean(kept.besideRows?.length)
  const pageStands = !makesPage && morningPage !== undefined && !morningPage.page.some(n => read.rows.some(r => r.n === n)) && !(beside !== undefined && morningPage.besideRows?.length)
  const dropped = pageStands ? [] : [...(morningRows?.paged ?? [])].filter(n => morningRows?.required.has(n) && !read.rows.some(r => r.n === n))
  if (dropped.length) return { deny: withLeftOut(`The morning picker was not built: it would replace this morning's page, where ${listOf(dropped)} still ${dropped.length === 1 ? 'waits' : 'wait'} for Dan. Name ${dropped.length === 1 ? 'it' : 'them'} in "rows" too, or read back what he ticked on the page first.`) }
  if (makesPage) {
    const path = morningPagePath(dir, id)
    const failed = await io.writeWhole(path, pageOf(kept))
    if (failed) return { deny: withLeftOut(`The morning picker was not built: the page for the rows past it could not be written (${failed}). Send the call again, and if it fails again tell Dan.`) }
    morningPage = kept
    morningPageId = id
    page = ` ${kept.page.length ? `${kept.page.length} ${kept.page.length === 1 ? 'row does' : 'rows do'} not fit in the picker (${kept.page.join(', ')}) and ${kept.page.length === 1 ? 'is' : 'are'} on a page` : 'The other guard\'s rows are on a page, for where he chooses them himself'}: ${path}. Open it for him with: open -a "Google Chrome" "${path}". He ticks there, presses Copy selection and pastes the line to you; then call this tool again with "pasted". Nothing on the page is done until he confirms the read back.`
  }
  if (!pageStands && !makesPage) {
    morningPage = undefined
    morningPageId = undefined
  }
  await $.state.set(morningPickerRef, kept as never)
  nowBuilt(kept.rows, !pageStands)
  const settledToo = await settle()
  const alone = read.alone.length ? ` After it, ask ${read.alone.join(', ')} each in its own picker, as the morning says.` : ''
  return { result: `This morning's one picker is built, ${kept.questions.length} ${kept.questions.length === 1 ? 'question' : 'questions'}. ${handed(kept)}\nSend exactly that.${page}${alone}${settledToo ? `\n${settledToo}` : ''}` }
}
// The picker whose rows are on the page, kept until its read back: the page's rows are read from it.
let morningPage: KeptMorning | undefined
let morningPageId: string | undefined

// What Dan gave the morning picker (#4561): each row ticked or left is said to the session, and a
// row that is a question noted overnight has its choice recorded and posted as a single answer is.
export async function morningRecorded($: EngineInterface, io: MorningIo, kept: KeptMorning, result: { result?: unknown }): Promise<string[]> {
  const answers = (result.result as { answers?: unknown } | undefined)?.answers
  const t = tickedIn(kept, answers)
  const said: string[] = []
  const unkept = new Set<string>()
  const dir = await io.sleepDir()
  const rowOf = (n: string) => kept.rows.find(r => r.n === n)
  for (const [ns, chose] of [[t.ticked, 'yes'], [t.left, 'no']] as const) {
    for (const n of ns) {
      const row = rowOf(n)
      const answer = row?.[chose]
      if (!n.startsWith('3.') || answer === undefined) continue
      const recorded = await io.questionAnswered(dir, n, answer)
      said.push(...recorded.said)
      if (!recorded.kept) unkept.add(n)
    }
  }
  const names = (ns: readonly string[]) => ns.map(n => `${n} (${rowOf(n)?.says ?? ''})`).join('; ')
  const ticked = t.ticked.filter(n => !unkept.has(n))
  const left = t.left.filter(n => !unkept.has(n))
  if (ticked.length) said.push(`Dan ticked ${names(ticked)}. Do each now, checking first that it is still needed.`)
  if (left.length) said.push(`Dan left ${left.join(', ')} unticked: do none of them.`)
  for (const o of t.open) {
    const why = o.why === 'typed' ? `he typed "${(o.words ?? '').slice(0, 80)}" in place of ticking, so answer what he said` : o.why === 'mixed' ? 'he ticked a row beside the answer that ticks none, so tell him the two cannot both stand' : o.why === 'change' ? 'he asked to change his ticks, so he ticks again on the page and pastes the new line' : 'he gave that question no answer'
    said.push(`Nothing is recorded for ${o.rows.join(', ')}: ${why}. ${o.why === 'change' ? `Then call ${MORNING_TOOL} again with "pasted".` : `Then ask ${o.rows.length === 1 ? 'it' : 'them'} again: call ${MORNING_TOOL} with those rows and ask with the input it hands back.`}`)
  }
  // An answered picker is spent: the same call is built again before it is asked again.
  await $.state.set(morningPickerRef, null as never)
  if (kept.readback !== undefined && !t.open.length) {
    nowPut(kept.rows.map(r => r.n))
    morningPage = undefined
    morningPageId = undefined
  }
  const still = new Set(t.open.flatMap(o => o.rows))
  onlyStillOpen(n => !(ticked.includes(n) || left.includes(n)) || still.has(n))
  return said
}

// How many pickers this session's morning asked (#4561), kept by the night for the next report: one
// line a morning turn, in a file of this session's own. Every open session keeps its count in the
// same minute, and the only write there is replaces a whole file, so two sessions writing one file
// would each drop the other's line. A session's own counts are kept one after another.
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

/** The morning picker a call is, to the letter, where this mod's own state keeps one: nothing a session can set. */
export async function morningKeptFor($: EngineInterface, call: Record<string, unknown>): Promise<KeptMorning | undefined> {
  const kept = (await $.state.get(morningPickerRef)).value as KeptMorning | null | undefined
  return kept && sameCall(kept, call) ? kept : undefined
}
