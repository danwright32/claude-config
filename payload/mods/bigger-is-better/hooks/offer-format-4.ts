// Format 4 of an offer: what its fields may hold, and how an offer of this format lies in the
// store with Dan's answer and, while it waits, with the record of a dialog open on it. Everything
// a format 4 offer is read by is in this file, which imports nothing, so no change made outside it
// can change how an offer already stored is read.
//
// An offer's own fields are those of format 3, under the rules of format 3: an offer of two
// versions says what the job is, what the version asked for gets, the figure both start from and
// each version's change from it, each plan in plain words, and what could break with who would
// notice, and each version carries the paths of the files it deletes (`removesPaths`) as a list of
// its own beside the sentences in `removes`.
//
// What format 4 adds lies beside the offer in the store: `asking`, the record that a session has
// its dialog open on the offer. It names that session, its process by number and by when the
// process started, the folder the session works in, and when the dialog opened, so another
// session can tell whether the dialog is still open and say where Dan is being asked.
//
// Frozen. Offers Dan has answered are stored under this format and are read back by these rules
// for as long as they are kept, so a rule here is never edited in place: a rule that changes is a
// new format, in a module of its own beside this one. docs/mods-design.md says how one is added
// ("How a later part is added"), and the repository's tests/test-bigger-is-better-format-frozen.sh
// fails on any edit to this file.
//
// A caller can rely on: readOffer4 giving the offer an input holds, its texts trimmed and each
// version's list of paths there, empty where the input named none, or every fault of the input in
// words that name its field, up to a count; readStored4 giving a stored value back as an offer
// with its id, its answer and the record of a dialog open on it, or the one reason it does not
// read as one; and readAsking giving such a record back whole, or undefined where a value is
// none. None of them throws, and none reads anything but its arguments.

/** The kind of work a job is. A fixed list: a label outside it is refused, so every pick on record can be counted by it. */
export const KINDS_OF_WORK = ['number goal', 'new feature', 'bug fix', 'visual design', 'upkeep'] as const
/** What the work is for. A fixed list, as above. */
export const WHAT_IT_IS_FOR = ['customer screen', 'internal tool screen', 'alert or automated message', 'background job', 'config and tooling', 'integration or data'] as const
export const CEILING_LABELS = ['measured', 'estimated'] as const
export const RECOMMENDED = ['asked', 'bigger'] as const
export const DIRECTIONS = ['higher', 'lower'] as const

/** `removes` is what the version takes away that people use, a sentence each; `removesPaths` is each file it deletes, by its path from the repository's root. */
export type Version = { what: string; size: { files: number; lines: number }; risk: string; removes: string[]; removesPaths: string[]; recurringCost: string; safetyControls: string }
export type Promises = { text: string; number?: number; unit?: string; direction?: (typeof DIRECTIONS)[number] }
/** What a version of two is explained by: its plan in plain words, what could break and who would notice, and its change from the figure both start from, where there is one. */
export type Explained = { plan: string; breaks: string; noticedBy: string; change?: string }
/** A result in words, with its number where it has one. The number is in the unit of the bigger version's promise. */
export type Figure = { text: string; number?: number }
/** The version Dan asked for, in an offer of two: what it gets stands here. What the bigger version gets is its promise. */
export type AskedOfTwo = Version & Explained & { gets: Figure }
export type Bigger = Version & Explained & { ceilingBasis: string; ceilingLabel: (typeof CEILING_LABELS)[number]; promises: Promises }
type Labels = { kindOfWork: (typeof KINDS_OF_WORK)[number]; whatItIsFor: (typeof WHAT_IT_IS_FOR)[number] }
export type TwoVersions = Labels & { subject: string; now?: Figure; asked: AskedOfTwo; bigger: Bigger; reason: string; recommended: (typeof RECOMMENDED)[number] }
export type NoBigger = Labels & { asked: Version; noBigger: { basis: string } }
export type Offer = TwoVersions | NoBigger

export const ASKED = 'the version Dan asked for'
export const BIGGER = 'the bigger version'

/**
 * Why a text would not reach Dan as written, or undefined where it would. The caller hands it in:
 * what a screen can show changes with the screen, so it is no rule of a format and cannot be
 * frozen with one.
 */
export type Shown = (text: string) => string | undefined

const about = (path: string): string => {
  const v = path.startsWith('bigger.') ? BIGGER : ASKED
  const named: Record<string, string> = {
    kindOfWork: 'the kind of work',
    whatItIsFor: 'what the work is for',
    asked: ASKED,
    reason: 'why the recommended version is the one to build',
    recommended: 'which version is recommended',
    'bigger.ceilingBasis': 'what the ceiling of the bigger version rests on',
    'bigger.ceilingLabel': 'whether that ceiling was measured or estimated',
    'bigger.promises': 'what the bigger version promises',
    'bigger.promises.text': 'what the bigger version promises, in words',
    'bigger.promises.number': 'the number the bigger version promises',
    'bigger.promises.unit': 'the unit of the number it promises',
    'bigger.promises.direction': 'whether a higher or a lower number is better',
    'noBigger.basis': `why ${ASKED} is already at its ceiling`,
    subject: 'what the job is, in words that complete "Two versions of", such as "making the report page faster"',
    now: 'the figure both versions start from, as "text", with its "number" where there is one',
    'now.text': 'the figure both versions start from, in words, such as "4.1 s"',
    'now.number': 'the figure both versions start from, as a number in the unit of the promise',
    'asked.gets': `what ${ASKED} gets, as "text", with its "number" where there is one`,
    'asked.gets.text': `what ${ASKED} gets, in words, such as "Loads in 3.7 s"`,
    'asked.gets.number': `what ${ASKED} gets, as a number in the unit of the promise`,
  }
  const field: Record<string, string> = {
    what: `what ${v} does`,
    size: `the size of ${v}, as "files" and "lines"`,
    'size.files': `how many files ${v} changes`,
    'size.lines': `about how many lines ${v} changes`,
    risk: `what could go wrong with ${v}`,
    removes: `the list of what ${v} takes away that people use, empty when it takes nothing away`,
    recurringCost: `any new cost of ${v} that recurs, or "none"`,
    safetyControls: `the security, permission, compliance or data safety controls ${v} touches, or "none touched"`,
    plan: `the plan of ${v} in plain words, for someone who does not write code`,
    breaks: `what could break with ${v}, in a few words`,
    noticedBy: `who would notice if ${v} broke that, in words that complete "noticed by"`,
    change: `the change ${v} makes from the figure both start from, such as "10% faster"`,
  }
  return named[path] ?? field[path.slice(path.indexOf('.') + 1)] ?? path
}

export type Fields = Record<string, unknown>
export const isFields = (v: unknown): v is Fields => typeof v === 'object' && v !== null && !Array.isArray(v)
const SHOWN_MAX = 80
const show = (v: unknown): string => {
  const s = JSON.stringify(v) ?? String(v)
  return s.length > SHOWN_MAX ? `${s.slice(0, SHOWN_MAX - 3)}...` : s
}
const UNKNOWN_NAMED_MAX = 5
// Above the faults of an offer of two versions whose every field is at fault once, the fields it
// may leave out among them, so an honest mistake has each of its faults named. What it cuts is a
// list with a fault in entry after entry, which has no such end.
const PROBLEMS_MAX = 50

// One reading of an input: the problems it has, each in words that name its field, and the values
// read on the way. A reader returns undefined for a field it found fault with.
class Reading {
  readonly problems: string[] = []
  readonly shown: Shown
  constructor(shown: Shown) {
    this.shown = shown
  }
  missing(path: string): undefined {
    this.problems.push(`it is missing "${path}" (${about(path)})`)
    return undefined
  }
  wrong(path: string, value: unknown, must: string): undefined {
    this.problems.push(`"${path}" is ${show(value)}, and it must be ${must}`)
    return undefined
  }
  says(problem: string): undefined {
    this.problems.push(problem)
    return undefined
  }
  /** One fact as Dan will read it: words, on one line, with nothing in them he could not see. */
  text(from: Fields, key: string, path: string): string | undefined {
    const v = from[key]
    if (v === undefined) return this.missing(path)
    if (typeof v !== 'string') return this.wrong(path, v, 'words')
    const t = v.trim()
    if (t === '') return this.missing(path)
    return this.line(path, t)
  }
  line(path: string, t: string): string | undefined {
    if (t.includes('\n')) return this.says(`"${path}" holds a line break, and each fact is one line of the picker`)
    const fault = this.shown(t)
    if (fault !== undefined) return this.says(`"${path}" would not reach Dan as written (${fault})`)
    return t
  }
  /** A text only the page shows, which no row of the picker bounds, held to a length of its own. */
  upTo(from: Fields, key: string, path: string, most: number): string | undefined {
    const t = this.text(from, key, path)
    if (t === undefined || Array.from(t).length <= most) return t
    return this.says(`"${path}" is ${Array.from(t).length} characters, and it is held to ${most}`)
  }
  /** A result in words, with its number where it has one. */
  figure(from: Fields, key: string, path: string): Figure | undefined {
    const f = from[key]
    if (f === undefined) return this.missing(path)
    if (!isFields(f)) return this.wrong(path, f, 'the figure in words as "text", with its "number" where there is one')
    this.only(f, `${path}.`, ['text', 'number'])
    const text = this.text(f, 'text', `${path}.text`)
    if (f.number === undefined) return text === undefined ? undefined : { text }
    if (typeof f.number !== 'number' || !Number.isFinite(f.number)) return this.wrong(`${path}.number`, f.number, 'a number')
    return text === undefined ? undefined : { text, number: f.number }
  }
  wholeNumber(from: Fields, key: string, path: string): number | undefined {
    const v = from[key]
    if (v === undefined) return this.missing(path)
    if (typeof v !== 'number' || !Number.isSafeInteger(v) || v < 0) return this.wrong(path, v, 'a whole number, 0 or more, written as a number')
    return v
  }
  oneOf<T extends string>(from: Fields, key: string, path: string, list: readonly T[]): T | undefined {
    const v = from[key]
    if (v === undefined) return this.missing(path)
    if (!list.some(l => l === v)) return this.wrong(path, v, `one of: ${list.join(', ')}`)
    return v as T
  }
  /**
   * Fields the offer has no place for: said, never dropped quietly, or the session believes they
   * were kept. A name is the sender's own text, so it is cut as a value is, and past a few the
   * rest are counted: what a refusal comes to must not grow with what was sent.
   */
  only(from: Fields, prefix: string, known: readonly string[]): void {
    const unknown = Object.keys(from).filter(k => !known.includes(k))
    for (const k of unknown.slice(0, UNKNOWN_NAMED_MAX)) this.says(`${show(`${prefix}${k}`)} is not a field of an offer`)
    const more = unknown.length - UNKNOWN_NAMED_MAX
    if (more > 0) this.says(`${prefix === '' ? 'it' : `"${prefix.slice(0, -1)}"`} holds ${more} more that ${more === 1 ? 'is not a field' : 'are not fields'} of an offer`)
  }
}

// A reason or a basis has to say something Dan can weigh: it is more than one word, and more than
// its own label said back. What it begins with is not judged: a quoted word, a sum of money or a
// file's name in backticks begins a reason as well as a letter does.
const FILLERS = ['the', 'a', 'an', 'it', 'is', 'was', 'one', 'version', 'option', 'recommended', 'this', 'that', 'be', 'and', 'of']
const wordsOf = (text: string): string[] =>
  text
    .split(/\s+/)
    .map(t => t.toLowerCase().replace(/[^\p{L}\p{N}]/gu, ''))
    .filter(Boolean)
const saysSomething = (r: Reading, path: string, text: string | undefined, labels: readonly string[]): string | undefined => {
  if (text === undefined) return undefined
  const said = wordsOf(text)
  if (said.length < 2) return r.says(`"${path}" ${said.length ? 'is one word' : 'holds no word'}, which gives Dan nothing to weigh`)
  const empty = new Set([...FILLERS, ...labels.flatMap(wordsOf)])
  if (said.every(w => empty.has(w))) return r.says(`"${path}" only repeats its label, and says nothing more`)
  return text
}

// Why a text is not the path of one file as the repository names it, or undefined where it is.
// A listed path is compared whole with the path of a deleted file, so one written any other way
// (from outside the repository, through a "." or ".." part, as a folder or as a pattern) would
// match no file while reading as if it covered some.
const pathFault = (path: string): string | undefined => {
  if (path.startsWith('/') || path.startsWith('~/')) return 'it starts outside the repository'
  if (path.includes('\\')) return 'it holds a backslash, and a path is written unquoted with "/" between its parts'
  if (path.includes('*')) return 'it is a pattern, and each file is listed by itself'
  if (path.endsWith('/')) return 'it names a folder, and each file is listed by itself'
  if (path.split('/').some(part => part === '' || part === '.' || part === '..')) return 'it holds an empty part, or a part that is "." or ".."'
  return undefined
}

// The paths of the files a version deletes. Left out, it deletes none.
const readPaths = (r: Reading, v: Fields, path: string): string[] | undefined => {
  const list = v.removesPaths
  if (list === undefined) return []
  if (!Array.isArray(list)) return r.wrong(path, list, 'a list of file paths, empty when the version deletes no file')
  const seen = new Set<string>()
  const read: (string | undefined)[] = list.map((entry: unknown, i) => {
    if (typeof entry !== 'string' || entry.trim() === '') return r.says(`"${path}" holds an entry that says nothing (entry ${i + 1})`)
    const t = r.line(path, entry.trim())
    if (t === undefined) return undefined
    const fault = pathFault(t)
    if (fault !== undefined) return r.says(`"${path}" holds ${show(t)}, which is not one file's path from the root of the repository: ${fault} (entry ${i + 1})`)
    if (seen.has(t)) return r.says(`"${path}" holds ${show(t)} twice (entry ${i + 1})`)
    seen.add(t)
    return t
  })
  return read.every(e => e !== undefined) ? (read as string[]) : undefined
}

const VERSION_KEYS = ['what', 'size', 'risk', 'removes', 'removesPaths', 'recurringCost', 'safetyControls'] as const
const readVersion = (r: Reading, from: Fields, key: 'asked' | 'bigger', extra: readonly string[] = []): Version | undefined => {
  const v = from[key]
  if (v === undefined) return r.missing(key)
  if (!isFields(v)) return r.wrong(key, v, 'the fields of a version')
  r.only(v, `${key}.`, [...VERSION_KEYS, ...extra])
  const what = r.text(v, 'what', `${key}.what`)
  let size: Version['size'] | undefined
  if (v.size === undefined) r.missing(`${key}.size`)
  else if (!isFields(v.size)) r.wrong(`${key}.size`, v.size, 'two whole numbers, "files" and "lines"')
  else {
    r.only(v.size, `${key}.size.`, ['files', 'lines'])
    const files = r.wholeNumber(v.size, 'files', `${key}.size.files`)
    const lines = r.wholeNumber(v.size, 'lines', `${key}.size.lines`)
    if (files !== undefined && lines !== undefined) size = { files, lines }
  }
  const risk = r.text(v, 'risk', `${key}.risk`)
  let removes: string[] | undefined
  if (v.removes === undefined) r.missing(`${key}.removes`)
  else if (!Array.isArray(v.removes)) r.wrong(`${key}.removes`, v.removes, 'a list, empty when the version takes nothing away')
  else {
    const read: (string | undefined)[] = v.removes.map((entry: unknown, i) =>
      typeof entry !== 'string' || entry.trim() === '' ? r.says(`"${key}.removes" holds an entry that says nothing (entry ${i + 1})`) : r.line(`${key}.removes`, entry.trim()),
    )
    if (read.every(e => e !== undefined)) removes = read as string[]
  }
  const removesPaths = readPaths(r, v, `${key}.removesPaths`)
  const recurringCost = r.text(v, 'recurringCost', `${key}.recurringCost`)
  const safetyControls = r.text(v, 'safetyControls', `${key}.safetyControls`)
  if (what === undefined || size === undefined || risk === undefined || removes === undefined || removesPaths === undefined || recurringCost === undefined || safetyControls === undefined) return undefined
  return { what, size, risk, removes, removesPaths, recurringCost, safetyControls }
}

const readPromises = (r: Reading, from: Fields): Promises | undefined => {
  const p = from.promises
  if (p === undefined) return r.missing('bigger.promises')
  if (!isFields(p)) return r.wrong('bigger.promises', p, 'the promise in words as "text", with a number, its unit and its direction where there is one')
  r.only(p, 'bigger.promises.', ['text', 'number', 'unit', 'direction'])
  const text = r.text(p, 'text', 'bigger.promises.text')
  if (p.number === undefined && p.unit === undefined && p.direction === undefined) return text === undefined ? undefined : { text }
  // A number without its unit and direction cannot be checked against a result later.
  let number: number | undefined
  if (p.number === undefined) r.missing('bigger.promises.number')
  else if (typeof p.number !== 'number' || !Number.isFinite(p.number)) r.wrong('bigger.promises.number', p.number, 'a number')
  else number = p.number
  const unit = r.text(p, 'unit', 'bigger.promises.unit')
  const direction = r.oneOf(p, 'direction', 'bigger.promises.direction', DIRECTIONS)
  if (text === undefined || number === undefined || unit === undefined || direction === undefined) return undefined
  return { text, number, unit, direction }
}

// A text only the page shows is bounded here, since no row of the picker bounds it.
const PLAN_MOST = 600
const PAGE_LINE_MOST = 160
const EXPLAINED_KEYS = ['plan', 'breaks', 'noticedBy', 'change'] as const

// What a version of an offer of two is explained by, read from the fields of that version.
const readExplained = (r: Reading, v: Fields, key: 'asked' | 'bigger'): Explained | undefined => {
  const change = v.change === undefined ? undefined : r.text(v, 'change', `${key}.change`)
  const plan = r.upTo(v, 'plan', `${key}.plan`, PLAN_MOST)
  const breaks = r.upTo(v, 'breaks', `${key}.breaks`, PAGE_LINE_MOST)
  const noticedBy = r.upTo(v, 'noticedBy', `${key}.noticedBy`, PAGE_LINE_MOST)
  if (plan === undefined || breaks === undefined || noticedBy === undefined || (v.change !== undefined && change === undefined)) return undefined
  return { plan, breaks, noticedBy, ...(change !== undefined ? { change } : {}) }
}

const TOP_KEYS = ['kindOfWork', 'whatItIsFor', 'subject', 'now', 'asked', 'bigger', 'noBigger', 'reason', 'recommended'] as const

const read = (input: unknown, shown: Shown): { offer?: Offer; problems: string[] } => {
  const r = new Reading(shown)
  if (!isFields(input)) return { problems: [`it is ${show(input)}, and it must be the fields of an offer`] }
  r.only(input, '', TOP_KEYS)
  const kindOfWork = r.oneOf(input, 'kindOfWork', 'kindOfWork', KINDS_OF_WORK)
  const whatItIsFor = r.oneOf(input, 'whatItIsFor', 'whatItIsFor', WHAT_IT_IS_FOR)
  const hasBigger = input.bigger !== undefined
  const hasNone = input.noBigger !== undefined
  if (hasBigger === hasNone) {
    r.says(
      hasBigger
        ? 'it names both "bigger" and "noBigger": an offer carries a bigger version, or why there is none, never both'
        : 'it names neither "bigger" nor "noBigger": an offer carries a bigger version, or why the version asked for is already at its ceiling',
    )
    return { problems: r.problems }
  }
  if (hasNone) {
    const asked = readVersion(r, input, 'asked')
    const none = input.noBigger
    let basis: string | undefined
    if (!isFields(none)) r.wrong('noBigger', none, 'why there is no bigger version, as "basis"')
    else {
      r.only(none, 'noBigger.', ['basis'])
      basis = saysSomething(r, 'noBigger.basis', r.text(none, 'basis', 'noBigger.basis'), ['no bigger version', 'ceiling', 'as asked'])
    }
    for (const k of ['subject', 'now', 'reason', 'recommended'] as const)
      if (input[k] !== undefined) r.says(`"${k}" does not belong on an offer of no bigger version, where there is nothing to choose between`)
    if (r.problems.length || kindOfWork === undefined || whatItIsFor === undefined || asked === undefined || basis === undefined) return { problems: r.problems }
    return { offer: { kindOfWork, whatItIsFor, asked, noBigger: { basis } }, problems: [] }
  }
  const subject = r.upTo(input, 'subject', 'subject', PAGE_LINE_MOST)
  const now = input.now === undefined ? undefined : r.figure(input, 'now', 'now')
  const askedVersion = readVersion(r, input, 'asked', [...EXPLAINED_KEYS, 'gets'])
  const askedFields = isFields(input.asked) ? input.asked : undefined
  const gets = askedFields === undefined ? undefined : r.figure(askedFields, 'gets', 'asked.gets')
  const askedExplained = askedFields === undefined ? undefined : readExplained(r, askedFields, 'asked')
  const asked: AskedOfTwo | undefined = askedVersion === undefined || gets === undefined || askedExplained === undefined ? undefined : { ...askedVersion, ...askedExplained, gets }
  const version = readVersion(r, input, 'bigger', [...EXPLAINED_KEYS, 'ceilingBasis', 'ceilingLabel', 'promises'])
  const biggerExplained = isFields(input.bigger) ? readExplained(r, input.bigger, 'bigger') : undefined
  const more = isFields(input.bigger) ? input.bigger : {}
  const ceilingBasis = isFields(input.bigger) ? saysSomething(r, 'bigger.ceilingBasis', r.text(more, 'ceilingBasis', 'bigger.ceilingBasis'), [...CEILING_LABELS, 'ceiling']) : undefined
  const ceilingLabel = isFields(input.bigger) ? r.oneOf(more, 'ceilingLabel', 'bigger.ceilingLabel', CEILING_LABELS) : undefined
  const promises = isFields(input.bigger) ? readPromises(r, more) : undefined
  const reason = saysSomething(r, 'reason', r.text(input, 'reason', 'reason'), ['as asked', 'bigger', kindOfWork ?? '', whatItIsFor ?? ''])
  const recommended = r.oneOf(input, 'recommended', 'recommended', RECOMMENDED)
  // The figure now, what the version asked for gets and what the bigger one promises are drawn on
  // one scale, so the first two are numbers together, and only beside the promise's number.
  if (!r.problems.length && gets !== undefined && promises !== undefined) {
    const together = 'the figure now and what the version Dan asked for gets are numbers together, or neither is'
    if (gets.number !== undefined && now === undefined) r.says(`"asked.gets.number" is given and "now" is not: ${together}`)
    else if (gets.number !== undefined && now?.number === undefined) r.says(`"asked.gets.number" is given and "now.number" is not: ${together}`)
    else if (gets.number === undefined && now?.number !== undefined) r.says(`"now.number" is given and "asked.gets.number" is not: ${together}`)
    else if (gets.number !== undefined && promises.number === undefined)
      r.says('"now.number" and "asked.gets.number" are given and "bigger.promises.number" is not: they are in the unit of the number the bigger version promises')
  }
  if (
    r.problems.length ||
    kindOfWork === undefined ||
    whatItIsFor === undefined ||
    subject === undefined ||
    asked === undefined ||
    version === undefined ||
    biggerExplained === undefined ||
    ceilingBasis === undefined ||
    ceilingLabel === undefined ||
    promises === undefined ||
    reason === undefined ||
    recommended === undefined
  )
    return { problems: r.problems }
  return {
    offer: { kindOfWork, whatItIsFor, subject, ...(now !== undefined ? { now } : {}), asked, bigger: { ...version, ...biggerExplained, ceilingBasis, ceilingLabel, promises }, reason, recommended },
    problems: [],
  }
}

/**
 * The offer an input holds under format 4, its texts trimmed, or why it holds none: every fault in
 * words that name its field, the first of them where there are very many, with the rest counted.
 */
export const readOffer4 = (input: unknown, shown: Shown): { offer?: Offer; problems: string[] } => {
  const { offer, problems } = read(input, shown)
  if (offer !== undefined) return { offer, problems: [] }
  const more = problems.length - PROBLEMS_MAX
  if (more <= 0) return { problems: problems.length ? problems : ['it could not be read'] }
  return { problems: [...problems.slice(0, PROBLEMS_MAX), `${more} more ${more === 1 ? 'fault is' : 'faults are'} not named here`] }
}

// ---- A format 4 offer in the store ----

/** What an offer's id is made of. It names a store key and is said back in sentences, so it is held to the characters a call id has. */
export const OFFER_ID = /^[A-Za-z0-9_-]{1,80}$/

export const STATES = ['pending', 'picked', 'declined'] as const
/** A choice of Dan's that is a pick: one of the two versions, or that the one version goes ahead. */
export type StoredPick = 'asked' | 'bigger' | 'none-bigger-confirmed'
export type Recommended = 'asked' | 'bigger' | 'none-bigger'
/**
 * A dialog open on an offer or on a question: the session asking, its process by number (`pid`)
 * and by when that process started as ps words it in UTC (`started`), the folder the session
 * works in, and when the dialog opened. A process number is used again once its process has ended,
 * so the two together name the process.
 */
export type Asking = { session: string; pid: number; started: string; cwd: string; at: string }

const isWords = (v: unknown): v is string => typeof v === 'string' && v.trim() !== ''
/** A value read as the record of an open dialog again, all of it, or undefined where it is none. */
export const readAsking = (v: unknown): Asking | undefined => {
  const x: Fields = isFields(v) ? v : {}
  if (!isWords(x.session) || typeof x.pid !== 'number' || !Number.isInteger(x.pid) || x.pid < 1 || !isWords(x.started) || typeof x.cwd !== 'string') return undefined
  if (typeof x.at !== 'string' || !/^\d{4}-\d\d-\d\dT/.test(x.at) || Number.isNaN(Date.parse(x.at))) return undefined
  return { session: x.session, pid: x.pid, started: x.started, cwd: x.cwd, at: x.at }
}

/** An offer as the store holds it. `picked` is there once Dan chose a version, and `declined` once he refused that there is no bigger one, which is no pick. `asking` is there while a session has its dialog open on an offer that waits. */
export type Stored4 = {
  v: 4
  id: string
  state: (typeof STATES)[number]
  at: string
  session: string
  headless: boolean | null
  agent: string | null
  offer: Offer
  picked?: { picked: StoredPick; recommended: Recommended; at: string; session: string }
  declined?: { at: string; session: string }
  asking?: Asking
}

// The picks an offer has: a version of the two, or that the one version goes ahead.
const picksOf = (offer: Offer): readonly string[] => ('bigger' in offer ? ['asked', 'bigger'] : ['none-bigger-confirmed'])

// An offer in the store was checked for what Dan can read when it was taken. Asking that again
// with a later screen's check would unread an offer he already answered.
const asStored: Shown = () => undefined

/**
 * A value the store holds under an offer's id, read as a format 4 offer again, all of it, or the
 * reason it is none. What comes back carries the id it was asked for, a picked offer carries a pick
 * its own picker has, and a declined one is an offer of no bigger version with its record: a record
 * that lost its answer is never read as one that has an answer. A record of an open dialog is read
 * whole or the offer is not read.
 */
export const readStored4 = (id: string, kept: unknown): { stored: Stored4 } | { unread: string } => {
  const x: Fields = isFields(kept) ? kept : {}
  if (!STATES.some(s => s === x.state)) return { unread: 'its state is none an offer has' }
  const { offer } = readOffer4(x.offer, asStored)
  if (offer === undefined) return { unread: 'its fields are not those of an offer' }
  if (x.id !== id) return { unread: `it carries the id ${typeof x.id === 'string' && OFFER_ID.test(x.id) ? x.id : 'of no offer'}` }
  const pick: unknown = isFields(x.picked) ? x.picked.picked : undefined
  if (x.state === 'picked' && !picksOf(offer).some(p => p === pick)) return { unread: 'it is marked picked and holds no pick this offer has' }
  if (x.state === 'declined' && !isFields(x.declined)) return { unread: 'it is marked declined and holds no record of that' }
  if (x.state === 'declined' && 'bigger' in offer) return { unread: 'it is marked declined, which only an offer of no bigger version can be' }
  if (x.asking === undefined) return { stored: { ...(x as unknown as Stored4), offer } }
  const asking = readAsking(x.asking)
  if (asking === undefined) return { unread: 'it says a dialog on it is open and its record of that does not read' }
  return { stored: { ...(x as unknown as Stored4), offer, asking } }
}
