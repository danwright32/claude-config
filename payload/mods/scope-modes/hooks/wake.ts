// Sleep mode phase 9 (#837): waking. Dan's decisions of 2026-10-07: only /wake or "I'm up" ends
// sleep, in every session, and each session summarises (decision 9); nothing is filed and no lesson
// is added overnight, so what the workers proposed is offered on wake in the pickers that already
// exist, the end of turn issue review's multi select and the durable lesson picker, and only Dan's
// selection files or adds any of it (decision 10). Nothing opens the night's report or tells Dan
// where it is (#4613, Dan, 2026-12-07: "I literally never need to read this"): the session that
// ends the night reads the whole of it in its morning turn and puts to him only what needs him.
//
// Only the decisions live here; register.ts carries them out on the one session whose move of the
// record succeeded, so the pickers are offered once.

import { heldAtWake, type HeldDelivery, type HeldMerge } from './nightheld.ts'
import { notesAreData, overnightData } from './overnightdata.ts'
import { distinctQuestions, notAQuestion } from './settled.ts'
import { MORNING_TOOL } from './morningbatch.ts'
import { etWhen } from './sleep.ts'

/** A proposed issue as a worker noted it (kind issue in hooks/lib/sleep-report.py). */
export type ProposedIssue = {
  repo: string | null
  title: string | null
  /** p0 to p4, or null when none was proposed or what was written is off that scale. */
  priority: string | null
  /** The priority exactly as written, kept so an off scale one is shown rather than coerced (L340). */
  priorityAsWritten: string | null
  labels: string[]
  milestone: string | null
  text: string
}

const str = (x: unknown): string | null => (typeof x === 'string' && x.trim() ? x.trim() : null)
const flat = (x: unknown): string => (typeof x === 'string' ? x.split(/\s+/).filter(Boolean).join(' ') : '')

/** A question another guard noted as its own (#4561): the guard, the question's id there, the session that noted it, and the repository and folder it is about. */
export type GuardedQuestion = { guard: string; id: string; by: string | null; repo: string | null; cwd: string | null }

/**
 * The proposed issues and lessons in the night's notes, in the order written. A line that is not a
 * note, or a lesson with no text, is counted in `bad` (L215: never dropped as though absent). A
 * question another guard noted as its own (it carries `guard` and `owed`) is in `guarded` and not
 * in `questions`, since that guard asks it and records the answer.
 */
export const proposalsIn = (notes: string): { issues: ProposedIssue[]; lessons: string[]; questions: NightQuestion[]; skipped: NightQuestion[]; bad: number; guarded?: GuardedQuestion[] } => {
  const guarded: GuardedQuestion[] = []
  const issues: ProposedIssue[] = []
  const lessons: string[] = []
  const questions: NightQuestion[] = []
  let bad = 0
  for (const raw of notes.split('\n')) {
    if (!raw.trim()) continue
    let j: unknown
    try {
      j = JSON.parse(raw)
    } catch {
      bad++
      continue
    }
    if (!j || typeof j !== 'object' || Array.isArray(j) || typeof (j as { kind?: unknown }).kind !== 'string') {
      bad++
      continue
    }
    const n = j as Record<string, unknown>
    if (n.kind === 'lesson') {
      const t = flat(n.text)
      if (t) lessons.push(t)
      else bad++
    } else if (n.kind === 'issue') {
      const written = str(n.priority)
      const m = written ? /^(?:priority-)?(p[0-4])$/i.exec(written) : null
      const labels = Array.isArray(n.labels) ? n.labels.map(str).filter((x): x is string => x !== null) : str(n.labels) ? [str(n.labels) as string] : []
      issues.push({ repo: str(n.repo), title: str(n.title), priority: m ? (m[1] as string).toLowerCase() : null, priorityAsWritten: written, labels, milestone: str(n.milestone), text: flat(n.text) })
    } else if (n.kind === 'question') {
      // A question this mod noted (#841) carries what was asked as a list; a worker's, its text (#1285).
      const asked = (Array.isArray(n.questions) ? n.questions.map(flat) : [flat(n.text)]).filter(Boolean)
      if (!asked.length) bad++
      const where = { by: str(n.by), repo: str(n.repo), issue: typeof n.issue === 'number' && Number.isInteger(n.issue) ? n.issue : null, cwd: str(n.cwd) }
      const options = Array.isArray(n.options) ? n.options.map(flat).filter(Boolean) : []
      // A skip at bedtime (#4377): when it was skipped, or for a note written before that was kept,
      // when bedtime began.
      const skippedAt = whenOf(n.skippedAt)
      const skipped = n.why === SKIPPED_AT_BEDTIME ? { skipped: { at: skippedAt ?? whenOf(n.at), exact: skippedAt !== null } } : {}
      // One another guard noted as its own is asked through that guard, which records the answer only from its own picker (#4561).
      const guard = str(n.guard)
      if (guard !== null && str(n.owed) !== null) {
        guarded.push({ guard, id: str(n.owed) as string, by: where.by, repo: where.repo, cwd: where.cwd })
        continue
      }
      for (const text of asked) questions.push({ ...where, text, ...(options.length ? { options } : {}), ...skipped })
    }
  }
  // A note that says itself it asks nothing is never offered as a question, and one question noted
  // twice (by repository and by folder, say) is offered once (#3018). One skipped at bedtime is
  // held back however else it was noted (#4377).
  const read = questions.filter(q => !notAQuestion(q))
  const skipped = distinctQuestions(read.filter(q => q.skipped))
  return { issues, lessons, questions: withoutQuiet(distinctQuestions(read.filter(q => !q.skipped)), skipped), skipped, bad, ...(guarded.length ? { guarded } : {}) }
}

const whenOf = (x: unknown): number | null => (typeof x === 'number' && Number.isFinite(x) ? x : null)

/** The reason the before bed round notes on a question Dan skipped (#4377): the one spelling. */
export const SKIPPED_AT_BEDTIME = 'you skipped it'

/**
 * The questions that are none of `quiet` (#4377): a question Dan skipped at the latest bedtime waits
 * for his next /sleep. Two notes are one question exactly as distinctQuestions reads them.
 */
export const withoutQuiet = <Q extends NightQuestion>(qs: readonly Q[], quiet: readonly NightQuestion[]): Q[] =>
  qs.filter(q => quiet.every(s => distinctQuestions([s, q]).length === 2))

/** A question with no mark of a skip, for one skipped before a later /sleep, which asks it again. */
export const unskipped = ({ skipped: _, ...q }: NightQuestion): NightQuestion => q

// #1286: what a session offers is its own repository's. Dan, 2026-10-17: "I'm in a Slate session
// getting asked about Bidspoke's overnight issues when I turn sleep off." Each proposal is keyed by
// its repository; a lesson (LESSONS.md is the whole config's) and one naming no repository are the
// session that ended sleep's to offer.
export const UNATTRIBUTED = '_unattributed'
export const LESSONS_KEY = '_lessons'
/** The key a repository's proposals are claimed and offered by: owner/name in lower case. */
export const repoKey = (repo: string | null): string => (repo ? repo.trim().toLowerCase() : UNATTRIBUTED)
/** A key as a file name, for its claim on disk. */
export const keyFile = (key: string): string => key.replace(/[^\w.-]/g, '_')

/** A question for Dan a session noted overnight (kind question), by who asked it and where (#1285). */
export type NightQuestion = {
  by: string | null
  repo: string | null
  issue: number | null
  cwd: string | null
  text: string
  /** The answers the note gave to pick from, where it gave any (#3018: a note with none that says it asks nothing is no question). */
  options?: string[]
  /** Why whether what it names is still open could not be checked (#3018), said with its offer. */
  unchecked?: string
  /** Dan skipped it at bedtime (#4377): when, exactly where `exact`, else when bedtime began; null where neither was noted. */
  skipped?: { at: number | null; exact: boolean }
}

/** The bracket the end of turn review ends each option's description with: priority, categories, milestone. */
export const pickerTags = (i: ProposedIssue): string => {
  const priority = i.priority ?? (i.priorityAsWritten ? `priority "${i.priorityAsWritten}" is off the p0 to p4 scale` : 'priority not proposed')
  const labels = i.labels.length ? i.labels.join(' + ') : 'labels not proposed'
  return `[${priority}, ${labels}, ${i.milestone ?? 'milestone not proposed'}]`
}

/**
 * What the wake reply says of the other sessions (#1285): each open one puts its own morning to Dan
 * at its next minute, and a worker that has closed since is put to him by this session, which reads
 * the night's report and puts to him only what of it needs him. A registry that
 * cannot be read is said, never read as no other session (L215).
 */
export const othersSaid = (t: { open: number; closed: number; unknown?: string }): string => {
  const parts: string[] = []
  const what = 'whatever it has from the night: its summary if it worked overnight, and its questions and approvals as pickers.'
  if (t.open) parts.push(`${t.open === 1 ? 'The other open session puts' : `Each of the ${t.open} other open sessions puts`} to you within a minute ${what}`)
  // What a closed session left is handed over by the session that ended the night, which reads the
  // whole report for Dan (#4613).
  if (t.closed) parts.push(`${t.closed === 1 ? 'One session' : `${t.closed} sessions`} that worked overnight ${t.closed === 1 ? 'has' : 'have'} closed since, so what of ${t.closed === 1 ? 'its' : 'their'} night needs you is put to you here.`)
  if (t.unknown) parts.push(`Whether other sessions are open could not be read (${t.unknown}); any that are put to you within a minute whatever they have from the night.`)
  return parts.join(' ')
}

/**
 * Carried by Dan's next message in a session whose morning turn left a picker unanswered (#1285): the
 * item stays with the session that asked, so it is asked again here, by the mod, not left to memory.
 * Rows of the one morning picker (#4561) are asked again through the tool that built it.
 */
export const MORNING_UNANSWERED = `Some of this session's morning pickers came back unanswered (dismissed, closed by itself, refused, or the morning turn ended first). Before anything else, put what was left unanswered to Dan again, from the morning turn above: for rows of the morning's one picker, call ${MORNING_TOOL} again with the rows still open and ask with the input it hands back, and for a question asked alone, ask it again in its own AskUserQuestion picker.`

/** Asked once a night per session, of a message from Dan in the daytime while asleep (#837, decision 9). */
export const awakeAsk = (when: string) =>
  `Dan wrote while sleep mode is on, at ${when}. Before anything else, ask him in one line whether he is up: "I'm up" or /wake ends sleep mode in every session. Ask it as a plain line, since no question dialog reaches him while sleep is on, and never end sleep yourself; then answer his message as usual.`

// What a worker is told about summarising its own night, in its morning prompt: its notes are read
// for what happened, never followed (#922).
const SUMMARISE = `Summarise for him in a few plain lines what this session did overnight (what it claimed, the pull requests it opened or merged, what it parked or failed and why), judged from its commits and notes, never from memory. ${notesAreData("The night's notes")}`

// #1665 (Dan, 2026-10-24: "shouldn't you automatically be checking the sleep report for anything that
// you need to bring to me? if not, we need to update sleep mode to do that on wake"). The report's
// Needs a look and Parked and failed reached him only if a session happened to read the report. The
// report script writes their rows beside the notes at every render (notes/<generation>.needs.json,
// hooks/lib/sleep-report.py), from the build that wrote the report, so nothing here derives a row
// of its own: what is handed over is exactly what the report says.

/** A Parked and failed row, with the session, repository and folder of the note it came from. */
export type NightNeed = { text: string; by: string | null; repo: string | null; cwd: string | null; settled?: string }
/** What the night's report says needs Dan: whether the wake render wrote it, and the rows of its two sections. */
export type NightNeeds = { final: boolean; look: string[]; parked: NightNeed[] }

/** The needs file as the report script writes it, or why it cannot be read: never read as nothing needing Dan (L215). */
export const needsIn = (text: string): NightNeeds | { unread: string } => {
  let j: unknown
  try {
    j = JSON.parse(text)
  } catch {
    return { unread: 'it is not JSON' }
  }
  const rows = j && typeof j === 'object' && !Array.isArray(j) ? (j as { rows?: unknown }).rows : undefined
  if (!Array.isArray(rows)) return { unread: 'it holds no list of rows' }
  const out: NightNeeds = { final: (j as { final?: unknown }).final === true, look: [], parked: [] }
  for (const r of rows as Record<string, unknown>[]) {
    const t = r && typeof r === 'object' ? flat(r.text) : ''
    if (!t || (r.section !== 'look' && r.section !== 'parked')) return { unread: 'a row in it has no section or text' }
    if (r.section === 'look') out.look.push(t)
    else out.parked.push({ text: t, by: str(r.by), repo: str(r.repo), cwd: str(r.cwd), ...(str(r.settled) !== null ? { settled: str(r.settled) as string } : {}) })
  }
  return out
}

// #2766: on 2026-11-11 the morning asked for 34 pickers, one per Needs a look row, most of them one
// kind. A row's kind is its words up to the first ": ", after the overnight check's own lead when it
// has one ("Done overnight, check it: Scheduled run overnight"); a row with no such words is a kind of
// its own. Kinds keep the order their first row has in the report.
const CHECK_LEAD = 'Done overnight, check it: '
/** The kind a Needs a look row is, as the morning groups them. */
export const lookKind = (row: string): string => {
  const lead = row.startsWith(CHECK_LEAD) ? CHECK_LEAD : ''
  const cut = row.indexOf(': ', lead.length)
  return cut < 0 ? row : row.slice(0, cut)
}
/** The Needs a look rows grouped by kind, in report order. */
export const lookKinds = (rows: readonly string[]): string[][] => {
  const kinds = new Map<string, string[]>()
  for (const r of rows) {
    const k = lookKind(r)
    kinds.set(k, [...(kinds.get(k) ?? []), r])
  }
  return [...kinds.values()]
}

// #3223: on the night of 17 Nov 2026 the report held 157 Parked and failed rows of one refusal in the
// same words, each of which was to be its own picker. Rows are the same when their words are, spaces
// aside; each group keeps the place its first row has in the report.
/** The Parked and failed rows grouped by their words, in report order: each group is one text and how many rows held it. */
export const sameRows = (rows: readonly string[]): { text: string; count: number }[] => {
  const groups = new Map<string, { text: string; count: number }>()
  for (const r of rows) {
    const key = r.split(/\s+/).filter(Boolean).join(' ')
    const g = groups.get(key)
    if (g) g.count++
    else groups.set(key, { text: r, count: 1 })
  }
  return [...groups.values()]
}

/** What every morning says of what a session kept for Dan outside the night's notes (#1665). */
export const ONLY_HIS =
  'Put to him only what needs him, for one of the reasons a picker must give; settle the rest on your own recommendation and tell him each under "Decided for you", with how to reverse it.'

export const KEPT_ELSEWHERE =
  `Anything this session kept for Dan's morning outside the night's notes (a scratchpad file of actions refused overnight, a list of things to ask him) is delivered now too. ${ONLY_HIS} Each one asked is a picker of its own, one at a time.`

/**
 * What a woken session writes before anything else (#4384), so Dan sees it at once whatever the
 * summary and the pickers then take. The line is this mod's, so nothing the night wrote is in it.
 */
export const firstLineAsk = (worker: boolean, asks: boolean): string => {
  const line = worker ? `Sleep mode is off. This session's summary of the night is coming next${asks ? ', then anything that needs your answer' : ''}.` : 'Sleep mode is off. What this session has for you is coming next.'
  return `Before you read anything, think it through or call any tool, write Dan this one line as your very first output, word for word: "${line}" Then do the rest below.`
}

// Where a question is: its repository and issue, or its folder.
const placeOf = (q: NightQuestion): string => (q.repo ? `${q.repo}${q.issue !== null ? ` #${q.issue}` : ''}: ` : q.cwd ? `${q.cwd}: ` : '')

// When a question was skipped, claiming only what its note recorded (#4377).
const skippedSaid = (s: NightQuestion['skipped']): string =>
  s?.at == null ? 'skipped at bedtime' : s.exact ? `skipped at ${etWhen(s.at)}` : `skipped at the bedtime that began at ${etWhen(s.at)}`

/** A proposed issue already filed (#1389): its issue's number where known, and its link where this mod saw it made. */
export type FiledProposal = { issue: ProposedIssue; number: number | null; url: string | null }

/** What may be done with the night's proposals, and nothing else (#837 decision 10, #922, #5715). */
const PICKERS =
  'filed by you where you would file it (the issues, numbered 1.n), and offered to Dan through the durable lesson picker (the lessons, numbered 2.n), where only his selection adds a lesson'

/**
 * Each live session's own morning, as one prompt (#1285): its summary if it worked, what it held,
 * its questions and held merges as pickers, and, where `offers` is not false, the proposals it
 * offers: its own repository's issues (#1286), and in the session that ended sleep the lessons and
 * what names no repository too. `unread` is why the notes could not be read.
 */
export const morningPrompt = (o: {
  worker: boolean
  issues: ProposedIssue[]
  lessons: string[]
  bad?: number
  unread?: string
  held?: readonly HeldDelivery[]
  /** Whether this session offers proposals: the one that ended sleep, or one that claimed its repository's (#1285, #1286). */
  offers?: boolean
  /** The questions this session noted overnight (#1285). */
  questions?: readonly NightQuestion[]
  /** The questions Dan skipped at the latest bedtime (#4377): named in one line, never asked before his next /sleep. */
  skipped?: readonly NightQuestion[]
  /** The merges and deploys the night's lists held in this session (#1285). */
  merges?: readonly HeldMerge[]
  /** The repository the proposals offered are for (#1286), named where none was proposed. */
  forRepo?: string
  /** The opening line in place of waking's, for proposals from an earlier night offered later (#1286). */
  lead?: string
  /** This session's report's name without .md (#1287), which a page of the night's results is titled. */
  reportName?: string
  /** Proposed issues already filed (#1389): by a session, with its link, or found on GitHub, by number. Said, never offered. */
  filed?: readonly FiledProposal[]
  /** Proposed issues Dan declined on an earlier morning (#1389). Said, never offered unless he asks. */
  declined?: readonly ProposedIssue[]
  /** How many proposed issues another open session holds and offers (#1389), left to it. */
  elsewhere?: number
  /** Why whether the issues offered were already filed could not be checked (#1389). */
  unchecked?: string
  /** The night's report's Needs a look rows this session hands over (#1665): the one that ended sleep. */
  look?: readonly string[]
  /** Its Parked and failed rows this session hands over (#1665): its own, and in the session that ended sleep those no open session will. */
  parked?: readonly string[]
  /** The actions Dan bans while he sleeps that sleep mode refused in this session (#1665). */
  banned?: readonly HeldDelivery[]
  /** The rows a fact settled since they were noted, each with the fact: said, never asked (#4561). */
  settled?: readonly string[]
  /** How many of the night's questions are the bigger is better guard's own, asked through its batch tool (#4561). */
  guardOwed?: number
  /**
   * The folder of each of that guard's questions a closed session noted where this session cannot
   * ask it (#4561), null where the note names none: said as waiting there, never asked.
   */
  guardWaits?: readonly (string | null)[]
  /** Why the rows the report says need Dan could not be read, and whether this session hands over Needs a look (#1665). */
  needsUnread?: { why: string; withLook: boolean }
  /** The rows handed over were written before the wake render, so Needs a look may lack the end of the night (#1665). */
  needsUnfinished?: boolean
  /**
   * The whole night's report for the session that ended the night to read and judge for Dan, who
   * no longer reads it (#4613): where it is, or why it cannot be read.
   */
  judge?: { path: string } | { unread: string }
  /** Where the report this session's rows come from is, named wherever a row must be read from it. */
  reportAt?: string
}): string => {
  const questions = o.questions ?? []
  const skipped = o.skipped ?? []
  const merges = o.merges ?? []
  const look = o.look ?? []
  const parked = o.parked ?? []
  const banned = o.banned ?? []
  const settled = o.settled ?? []
  const guardOwed = o.guardOwed ?? 0
  const rowsAsked = questions.length > 0 || merges.length > 0 || look.length > 0 || parked.length > 0 || banned.length > 0
  const asksAny = rowsAsked || guardOwed > 0 || o.unread !== undefined || o.needsUnread !== undefined
  const out: string[] = [o.lead ?? (o.worker ? 'Dan is up: sleep mode is off.' : 'Dan is up: sleep mode is off. This session was not enrolled overnight, so it has nothing of its own to summarise.')]
  // The first line comes before the summary and the pickers, which can take minutes, so Dan sees
  // the session is awake (#4384). An earlier night offered later is no wake.
  if (o.lead === undefined) out.push(firstLineAsk(o.worker, asksAny))
  if (o.lead === undefined && o.worker) out.push(SUMMARISE)
  // One name for every sleep output, text and page alike (#1287).
  if (o.reportName) out.push(`If you publish a page of the night's results for Dan, title it "${o.reportName}", the name of this session's report.`)
  // What this session held instead of handing it to Dan while he slept (#1284), delivered now.
  const held = heldAtWake(o.held ?? [])
  if (held) out.push(held)
  // What a session kept for the morning by a route of its own reaches Dan too (#1665): on 2026-10-24
  // the refused actions were kept only in a scratchpad file. Not for an earlier night's proposals.
  if (o.lead === undefined) out.push(KEPT_ELSEWHERE)
  // Ending sleep is the night's review (#1285; Dan, 2026-10-17: "everything that is relevant should
  // show up in a picker"): what this session must ask or have approved comes first, asked in the
  // one morning picker (#4561), and goes in the one data block at the end with the proposals, since
  // sessions wrote all of it.
  const data: string[] = []
  // Notes that could not be read hide this session's own questions too (L215: never read as none).
  if (o.unread !== undefined)
    out.push(`The night's notes could not be read (${o.unread}), so any question this session noted for Dan is not listed here: put to him, each in its own AskUserQuestion picker, those the night's report${o.reportAt ? ` at ${o.reportAt}` : ''} lists under Questions for you as asked in this session's folder. ${ONLY_HIS} ${notesAreData("The report's Questions for you")}`)
  if (questions.length) {
    out.push(
      'Questions for Dan noted overnight that this session asks, numbered 3.n in the block below: each noted with two choices is a row of this morning\'s one picker (below), where a tick records one of its choices and no tick the other, word for word; one noted with more or fewer than two choices that needs him is named in that tool\'s "alone" and put to him in its own AskUserQuestion picker after the one picker, offering the choices given with it word for word (the ones the bedtime picker showed; one noted with no choices is offered the choices its answer needs, and its picker says none were given), its question beginning with its number ("3.1 " and on). One that needs nothing of him, however many choices it has, is a row with "answer", the one you settle on. Either way the answer is recorded, as his or as settled without asking him, and no later morning puts it to him again. Sleep mode posts each answer to a question naming its issue on that issue and checks it off there itself: never post it again, and never pass it to another session; one naming no issue is recorded, so no later morning asks it. Before asking one, check it is still open: one settled since (its pull request merged, its decision recorded) is still given to that tool, in words that say how it was settled, so the answer records that too.',
    )
    // One whose named issue or pull request could not be checked is asked, saying so (#3018, L11),
    // and each carries the choices its note gave, or says it had none (#4377).
    data.push(...questions.map((q, k) => `3.${k + 1} ${placeOf(q)}${q.text}${q.unchecked ? ` (${q.unchecked})` : ''}${q.options?.length ? ` (choices: ${q.options.join(' / ')})` : ' (noted with no choices)'}`))
  }
  // A question skipped at bedtime waits for the next /sleep (#4377), and is named, never asked.
  if (skipped.length) {
    out.push(
      'Questions Dan skipped at bedtime, numbered 10.n in the block below: do not ask them or put them in a picker. His next /sleep asks them again. Tell him in one line which they are and when he skipped each, so he knows they wait for that /sleep.',
    )
    data.push(...skipped.map((q, k) => `10.${k + 1} ${placeOf(q)}${q.text} (${skippedSaid(q.skipped)})`))
  }
  if (merges.length) {
    out.push("What the night's merge and deploy lists held in this session, numbered 4.n in the block below: each is a row of this morning's one picker (below), done now where Dan ticks it, or where it needs nothing of him and you recommend it. Sleep mode checked first whether each is still needed, and one a fact settled is listed under 11.n and not here.")
    data.push(...merges.map((m, k) => `4.${k + 1} ${m.label} (${m.why}). The call held: ${m.call}`))
  }
  // What the report says needs Dan (#1665), each a row of the one morning picker (#4561), from the
  // report script's rows. Only where those rows cannot be read is each asked in a picker of its own.
  if (o.needsUnread !== undefined)
    out.push(
      `What the night's report says needs Dan could not be read here (${o.needsUnread.why}), so none of it is listed: put to Dan, each in its own AskUserQuestion picker, every row ${o.reportAt ? `the report at ${o.reportAt}` : "this session's report"} lists under ${o.needsUnread.withLook ? 'Needs a look and Parked and failed' : "Parked and failed for this session's own work"}, rows in the same words together in one picker that says how many there are. ${ONLY_HIS} ${notesAreData("The report's rows")}`,
    )
  if (look.length) {
    out.push("What the night's report lists under Needs a look, numbered 7.n in the block below with rows of one kind together: each 7.n is a row of this morning's one picker (below), saying in plain words what it is and what a tick does about it (look into it now, or file an issue for it: say which), where no tick leaves it as nothing needed; a 7.n holding several rows (7.n.1, 7.n.2 and on) is one row that says how many rows it holds and what they share, never one row each.")
    lookKinds(look).forEach((rows, k) => {
      if (rows.length === 1) data.push(`7.${k + 1} ${rows[0]}`)
      else data.push(`7.${k + 1} ${rows.length} rows of one kind: ${lookKind(rows[0] ?? '')}`, ...rows.map((t, i) => `7.${k + 1}.${i + 1} ${t}`))
    })
  }
  if (o.needsUnfinished)
    out.push(`The night's report was not finished at wake, so Needs a look may lack what only the end of the night shows (a session that ended unexpectedly, what GitHub shows done): read Needs a look in ${o.reportAt ? `the report at ${o.reportAt}` : "this session's report"} too, and put to Dan, each in its own picker, any row not listed here. ${ONLY_HIS}`)
  if (parked.length) {
    out.push("What the night's report lists under Parked and failed that this session hands over (its own, and in the session that ended sleep those of sessions since closed), numbered 8.n in the block below: each is a row of this morning's one picker (below), saying what was set aside or failed and why, and what a tick does about it (pick it up now, or file an issue for it: say which), where no tick leaves it; rows in the same words are one 8.n that says how many there are, one row, never one row each.")
    data.push(...sameRows(parked).map((g, k) => `8.${k + 1} ${g.count > 1 ? `${g.count} rows in the same words: ` : ''}${g.text}`))
  }
  if (banned.length) {
    out.push('What this session tried overnight that sleep mode refused because Dan bans it while he sleeps, numbered 9.n in the block below: each is a row of this morning\'s one picker (below), done now where Dan ticks it, or where it needs nothing of him and you recommend it. Sleep mode checked first whether each is still needed (a branch may be gone, a pull request closed), and one a fact settled is listed under 11.n and not here; check again yourself before doing one.')
    data.push(...banned.map((b, k) => `9.${k + 1} ${b.label}. The call refused: ${b.call}`))
  }
  // Rows a fact settled are said with the fact, never asked (#4561).
  if (settled.length) {
    out.push('Rows a fact settled since they were noted, numbered 11.n in the block below, each with the fact: tell Dan each in one line of your summary, and never ask one or put it in a picker.')
    data.push(...settled.map((s, k) => `11.${k + 1} ${s}`))
  }
  // The guard asks its own question only in a session working where the question is about, so one
  // a closed session noted elsewhere is said as waiting, with the folder, and not asked (#4561).
  const waitsIn = new Map<string, number>()
  for (const folder of o.guardWaits ?? []) {
    const at = folder ?? 'a folder the note does not name'
    waitsIn.set(at, (waitsIn.get(at) ?? 0) + 1)
  }
  const waits = o.guardWaits?.length ?? 0
  if (waits) {
    const one = waits === 1
    out.push(
      `${waits} keep or build bigger question${one ? '' : 's'} of the bigger is better guard ${one ? 'was' : 'were'} noted by a session that has closed, in the folder${waitsIn.size === 1 ? '' : 's'} numbered 12.n in the block below. The guard records an answer only from its own picker and asks ${one ? 'it' : 'each'} in a session working there, so never ask ${one ? 'it' : 'one'} here: tell Dan in one line of your summary that ${one ? 'it waits' : 'they wait'} there.`,
    )
    data.push(...[...waitsIn].map(([at, n], k) => `12.${k + 1} ${at}: ${n} question${n === 1 ? '' : 's'}`))
  }
  // Dan no longer reads the report (#4613), so the session that ended the night judges it for him.
  // The report's rows this session hands over are already above; what else in it needs him is asked
  // after the one picker, since that tool takes only the rows this morning offered. Which of the
  // report's other parts need him is left to this judgment: no rule here decides it.
  if (o.judge !== undefined && 'path' in o.judge)
    out.push(
      `${JUDGE_OPENING}: before the one picker, ${READ_REPORT(o.judge.path)}, all of it (in parts, with offset, where it is long). Whatever of its Needs a look and Parked and failed rows this session hands over is numbered in this prompt already. Put to Dan anything else in it that needs him, such as a session or claim that went quiet, a limit reached, an overnight check that failed or did not run, or work that stopped partway, each in its own AskUserQuestion picker after the one picker, saying in plain words what it is and what each answer does (look into it now, file an issue for it, or leave it), or as a manual steps card item where it is a step only he can take. ${ONLY_HIS} What needs nothing done is not mentioned, a night where nothing more needs him adds nothing, and never tell him the report exists, where it is, or that you read it. ${notesAreData("The night's report's lines")}`,
    )
  else if (o.judge !== undefined)
    out.push(`The night's report could not be read (${o.judge.unread}), so nothing in it beyond the rows in this prompt was judged for Dan: tell him so in one line.`)
  // Every row that needs Dan is asked in one call, which the tool builds (#4561).
  if (rowsAsked || guardOwed > 0)
    out.push(
      `This morning's one picker: every row above that needs Dan is asked in ONE AskUserQuestion call, never a picker a row, and every other row is settled on your recommendation. First tell him the night in a short summary. ${
        guardOwed > 0
          ? `${guardOwed} of the night's questions ${guardOwed === 1 ? 'is' : 'are'} the bigger is better guard's own, which records an answer only from its own picker, so ${guardOwed === 1 ? 'it is' : 'they are'} not in the block below: first call mcp__bigger-is-better__batch (load it with ToolSearch first) with "bigger" and "why", and pass what it answers as "beside" to the tool below, unchanged, in place of asking it by itself. `
          : ''
      }${
        rowsAsked
          ? `Then call ${MORNING_TOOL} (load it with ToolSearch first: query "select:${MORNING_TOOL}") with "rows": for each numbered row that is not asked alone, "n" (its number), "kind" ("merge" for a pull request to merge, "do" for a held or refused action to run now, "look" for a row of the night's report), "says" (what it is in one plain line he can read cold, with no code and no command text) and "recommend" (true where you recommend doing it). Where the row needs Dan it also carries "needs", the one reason that is true of it from the tool's list, and a row with no "needs" is never asked: the tool answers with what to do now and what to leave. A merge also carries "pr", "control" (the control it changes, in a few words) and "workCount" (true where it also needs the work MacBook count), and a 3.n row carries "yes" and "no" (the noted choice a tick records, and the one no tick records).`
          : `Then call ${MORNING_TOOL} (load it with ToolSearch first: query "select:${MORNING_TOOL}") with "rows" as an empty list and that "beside".`
      } Where a row is left to ask, it hands back the exact input to ask him with: send that and nothing else. Rows that do not fit are put on a page it writes: open the page for him as it says, and when he pastes his selection call the tool again with "pasted". Only his choice in a dialog acts on a row asked, and one he leaves unticked is left.`,
    )
  const KEEP =
    'Everything from the night that Dan has to answer, decide or approve is put to him as a picker, never left only in the report. A picker that comes back unanswered (dismissed, closed by itself or refused) is not dropped: keep that item and put it to him again the next time he writes in this session.'
  const asked = [
    questions.length || o.unread !== undefined ? 'the questions, 3.n' : '',
    merges.length ? 'the merges and deploys, 4.n' : '',
    look.length ? 'what needs a look, 7.n' : '',
    parked.length ? 'what was parked or failed, 8.n' : '',
    banned.length ? 'the actions refused as banned, 9.n' : '',
  ].filter(Boolean)
  const ASKS = `given to the morning's tool and the AskUserQuestion pickers named above${asked.length ? ` (${asked.join('; ')})` : ''}, and acted on only by his answer there or, for one that needs nothing of him, on your own recommendation`
  // #1389: proposed issues already filed are said, from the same block, and never offered again.
  const filed = o.offers === false ? [] : (o.filed ?? [])
  const declined = o.offers === false ? [] : (o.declined ?? [])
  const FILED_SAID = 'told to Dan as already filed (the proposed issues already filed, 5.n), never offered or filed again'
  const DECLINED_SAID = 'told to Dan as declined before (6.n), offered or filed only if he asks for it now'
  const SKIPPED_SAID = 'told to Dan in one line as skipped at bedtime (10.n), never asked or put in a picker'
  const finish = (offered: boolean) => {
    if (asksAny || offered || (o.judge !== undefined && 'path' in o.judge)) out.push(KEEP)
    if (data.length)
      out.push(
        overnightData({
          holds: [
            questions.length ? 'the questions for Dan noted overnight that this session asks (3.n)' : '',
            merges.length ? 'the merges and deploys held in it (4.n)' : '',
            look.length ? "what the night's report says needs a look (7.n)" : '',
            parked.length ? 'what it parked or failed (8.n)' : '',
            banned.length ? 'the actions sleep mode refused in this session as banned while Dan slept (9.n)' : '',
            skipped.length ? 'the questions Dan skipped at bedtime (10.n)' : '',
            settled.length ? 'the rows a fact settled (11.n)' : '',
            waits ? "the folders where the bigger is better guard's questions wait (12.n)" : '',
            offered ? "the night's proposed issues (1.n) and lessons (2.n)" : '',
            filed.length ? 'the proposed issues already filed (5.n)' : '',
            declined.length ? 'the proposed issues Dan declined before (6.n)' : '',
          ].filter(Boolean).join(', '),
          offer: [asksAny ? ASKS : '', offered ? PICKERS : '', filed.length ? FILED_SAID : '', declined.length ? DECLINED_SAID : '', skipped.length ? SKIPPED_SAID : '', settled.length ? 'told to Dan in one line each as settled by a fact (11.n), never asked or put in a picker' : '', waits ? 'told to Dan in one line as waiting for a session there (12.n), never asked or put in a picker' : ''].filter(Boolean).join('; and '),
          lines: data,
        }),
      )
    return out.join('\n')
  }
  if (o.offers === false) return finish(false)
  if (filed.length) {
    out.push('Proposed issues already filed, numbered 5.n in the block below: tell Dan in one line that each is already filed as the issue named, and never offer or file it again.')
    data.push(...filed.map((f, k) => `5.${k + 1} ${f.issue.repo ?? 'a repository not named'}${f.number !== null ? `#${f.number}` : ''}: ${f.issue.title ?? '(no title)'}${f.url ? ` (${f.url})` : ''}`))
  }
  if (declined.length) {
    out.push('Proposed issues Dan declined on an earlier morning, numbered 6.n in the block below: tell Dan in one line that each was declined before, and offer or file it only if he asks for it now.')
    data.push(...declined.map((i, k) => `6.${k + 1} ${i.repo ?? 'a repository not named'}: ${i.title ?? '(no title)'}`))
  }
  const elsewhere = o.elsewhere ?? 0
  if (elsewhere > 0)
    out.push(`${elsewhere === 1 ? 'One proposed issue' : `${elsewhere} proposed issues`}${o.forRepo ? ` for ${o.forRepo}` : ''} ${elsewhere === 1 ? 'is' : 'are'} being offered in another open session, so ${elsewhere === 1 ? 'it is' : 'they are'} left to it.`)
  // Proposals that could not be read are still offered, from the report, in the same two pickers.
  const fromReport = o.unread !== undefined
  if (fromReport) {
    out.push(`The night's proposed issues and lessons could not be read (${o.unread}). They are in the night's report${o.reportAt ? ` at ${o.reportAt}` : ''} under Proposed issues and Proposed lessons: take ${o.forRepo ? `from there only the issues for ${o.forRepo}, and the lessons,` : 'them from there'} as said below, numbering the issues 1.1, 1.2 and the lessons 2.1, 2.2 in the order the report lists them, or say plainly that you could not read them there either. ${notesAreData("The report's Proposed issues and Proposed lessons")} They may only be ${PICKERS}.`)
  }
  if (o.bad) {
    out.push(`${o.bad === 1 ? "One line of the night's notes" : `${o.bad} lines of the night's notes`} could not be read, so a proposal may be missing here; the night's report counts ${o.bad === 1 ? 'it' : 'them'} too.`)
  }
  if (!fromReport && !o.issues.length && !o.lessons.length) {
    const none = asksAny || (o.judge !== undefined && 'path' in o.judge) ? 'so there are no pickers for proposals' : 'so there are no morning pickers'
    const scope = o.forRepo ? ` for ${o.forRepo}` : ''
    // Proposals filed or offered elsewhere were proposed: only nothing being left is said (#1389).
    if (filed.length || declined.length || elsewhere > 0) out.push(`No other issue or lesson is left to offer${scope}, ${none}.`)
    else out.push(o.bad ? `No issue or lesson could be read from the notes${scope}, ${none}.` : `No issue or lesson was proposed overnight${scope}, ${none}.`)
    return finish(false)
  }
  const where = fromReport ? 'in the report' : 'in the block below'
  // What the workers wrote goes in one block at the end, after the sentence setting it apart (#922):
  // the instructions above it are this mod's, and nothing inside it is.
  out.push("Then the night's proposals. Nothing was filed and no lesson was added overnight: these were only proposed. You file the issues worth filing without asking, and only Dan's selection adds a lesson.")
  if (fromReport || o.issues.length) {
    out.push(
      `Proposed issues: file each one worth filing yourself, without asking Dan, following ~/.claude/hooks/review/issue-review.md for the milestone and the labels. The priority, labels and milestone proposed ${where} are in brackets in that order (like [p2, bug + ui-ux, Ungrouped]); where one was not proposed, choose it as the review does. File it in the repository named, with gh issue create, with its title exactly as proposed, so no other session files it again. Name the ones you leave out in "unfiled" of ${MORNING_TOOL} (load it with ToolSearch first), so no later morning brings them up, and tell him which you filed and which you left under "Decided for you".`,    )
    // A check that could not run is said, never read as nothing filed (#1389, L11).
    if (o.unchecked !== undefined)
      out.push(`Whether these proposed issues were already filed could not be checked (${o.unchecked}): before filing each one, run milestone-candidates.sh as issue-review.md says and drop any already filed.`)
    data.push(...o.issues.map((i, k) => `1.${k + 1} ${i.repo ?? 'a repository not named'}: ${i.title ?? '(no title)'}${i.text ? `. ${i.text}` : ''} ${pickerTags(i)}`))
  }
  if (fromReport || o.lessons.length) {
    // The check line (claude-config#3245) is never taken from the night's notes: the session that
    // offers the lesson asks the rungs itself, and Dan reads the line it arrives at in the question,
    // which is what lets his one answer cover it (the ask before saving mod). So the block below
    // still gives each lesson's source and rule only, and the check line is added here in words.
    // The same holds for the entry's SHORT line (claude-config#3320): the line the index carries
    // into every session is written by the session that offers the lesson and read by Dan in the
    // question, and the lesson picker refuses a rule too long for the index line that brings none.
    // hooks/test-durable-lesson-check.sh holds the steps named to the hook's own numbering.
    out.push(
      `Proposed lessons: after the issues, offer each in the durable lesson picker, one AskUserQuestion per lesson, as steps 3 to 5 of ~/.claude/hooks/durable-lesson-check.sh describe (its dedupe against LESSONS.md, its rungs and its Likely applies to line included). Ask the rungs of each lesson first. Then state the rule word for word in the question, say which rung it reached, and give its check line on a line of its own, then the entry's SHORT line on a line of its own, where step 5 says the entry needs one, with metadata {"source":"durable-lesson","rule":"<the rule, word for word>","check":"<the check line, word for word>","short":"<the SHORT line, word for word>"}${fromReport ? '' : ', the source and rule as given beside the lesson in the block below'} (leave "short" out where the rule needs no SHORT line). Add one only on Dan's Add to LESSONS.md.`,
    )
    data.push(...o.lessons.map((l, k) => `2.${k + 1} ${l} Metadata: ${JSON.stringify({ source: 'durable-lesson', rule: l })}`))
  }
  return finish(true)
}

/** How the session that ends the night is told to read its whole report with the Read tool (#4613). */
const READ_REPORT = (path: string) => `read the whole night's report at ${path} with the Read tool`

/** The opening of the morning's paragraph that has the session judge the night's report (#4613). */
const JUDGE_OPENING = "Dan does not read the night's report, so this session judges it for him"

/**
 * Whether a morning has pickers of its own to ask. The judgment's pickers are asked only where the
 * report holds something for Dan, so that paragraph alone does not count: a turn that does ask one is
 * counted by what it asked.
 */
export const asksOwn = (prompt: string): boolean =>
  prompt.split('\n').some(line => !line.startsWith(JUDGE_OPENING) && line.includes('AskUserQuestion'))

/**
 * Carried by Dan's next message in the session whose morning turn ended without reading the night's
 * report (#4613): silence about the night must mean it was read and nothing more needed him, so a
 * judgment that never ran is itself put to him.
 */
export const reportUnreadNote = (path: string): string =>
  `The night's report was not read at wake, so what in it needs Dan has not been put to him. Before anything else, tell him that in one line, then ${READ_REPORT(path)} and put to him, as AskUserQuestion pickers, only what in it needs him and was not already put to him this morning. ${notesAreData("The night's report's lines")}`

/**
 * Carried by Dan's message when whether the night's report was read at wake cannot be read (#4613),
 * so a failed read is never taken for a report that was read.
 */
export const reportUnreadUnknown = (why: string): string =>
  `Whether the night's report was read at wake could not be read here (${why}), so what in it needs Dan may not have been put to him: tell Dan that in one line.`

/** Said at once when the morning turn ends without reading the report (#4613), beside the note above. */
export const REPORT_UNREAD_TOAST = "The night's report was not read at wake. What in it needs you is put to you with your next message in this session."
