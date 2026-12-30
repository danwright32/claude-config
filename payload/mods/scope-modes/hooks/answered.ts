import { decisionIn, sameText, type Decision } from './bedtime.ts'
import { asSettled, etDateOf, itemChoices, openQuestionsIn, questionWords } from './mod-kit/openquestions.ts'
import type { ItemState, Named } from './settled.ts'
import { repoKey, type NightQuestion } from './wake.ts'

const EDGE_MARKS = /^[`*_"'(\[]+|[`*_"')\].,;:!?]+$/g
const bare = (word: string) => word.replace(EDGE_MARKS, '') || word

export const questionKey = (text: string): string =>
  sameText(itemChoices(questionWords(text)).words)
    .toLowerCase()
    .replace(/[\u2018\u2019]/g, "'")
    .replace(/[\u201c\u201d]/g, '"')
    .split(' ')
    .map(bare)
    .join(' ')

export const sameQuestion = (a: string, b: string): boolean => {
  const key = questionKey(a)
  return key !== '' && key === questionKey(b)
}

const PLACE = /^([\w.-]+\/[\w.-]+)(?:\s?#(\d+)(?: and #\d+)*)?:\s*/
const ASIDE = /\s*\([^()]*\)$/
const placeKey = (repo: string, issue: number | string | null | undefined) => `${repoKey(repo)}#${issue ?? ''}`
const placed = (text: string): { place: string | null; words: string } => {
  const m = PLACE.exec(text)
  return m ? { place: placeKey(m[1] as string, m[2]), words: text.slice(m[0].length) } : { place: null, words: text }
}
const withoutAsides = (line: string): string[] => {
  const cut = line.replace(ASIDE, '')
  return cut === line ? [line] : [line, ...withoutAsides(cut)]
}

export type NumberedQuestion = { q: Pick<NightQuestion, 'text' | 'repo' | 'issue' | 'cwd' | 'unchecked'>; repo: string | null }

export const asksNumbered = (afterNumber: string, { q, repo }: NumberedQuestion): boolean => {
  const said = afterNumber.replace(/\p{Cf}/gu, '').replace(/^\s*[:.)]?\s*/, '')
  const folder = q.cwd ? `${q.cwd}: ` : ''
  const asked = placed(folder && said.startsWith(folder) ? said.slice(folder.length) : said)
  const own = placed(q.text)
  const places = [own.place, ...[q.repo, repo].flatMap(r => (r ? [placeKey(r, null), placeKey(r, q.issue)] : []))]
  if (asked.place !== null && !places.includes(asked.place)) return false
  const words = q.unchecked ? asked.words.replace(` (${q.unchecked})`, '') : asked.words
  return [words, ...withoutAsides((words.split('\n')[0] ?? '').trimEnd())].some(w => sameQuestion(w, own.words))
}

type Dated = Decision & { by: string }
type Doubted = { question: string; by: string }

const signedBy = (author: unknown): string => {
  const login = author && typeof author === 'object' ? (author as { login?: unknown }).login : undefined
  return typeof login === 'string' ? login : ''
}

export type IssueFacts = {
  state: ItemState
  closed: boolean
  labels: unknown
  body: string
  pull: boolean
  posted: Dated[]
  ticked: Dated[]
  doubted: Doubted[]
}

export type Accounts = { logins: readonly string[] } | { unread: string }

const TICKED = /^([ \t]*(?:[-*]|\d{1,3}[.)])[ \t]+)\[[xX]\]/gm
const ANSWERED = /^(.*?) \(answered (\d{4}-\d{2}-\d{2}) ET: (.*)\)$/
const SESSION_CHOICE = asSettled('')

export const tickedAnswers = (body: string): Decision[] => {
  const open = [...openQuestionsIn(body).open]
  const out: Decision[] = []
  for (const item of openQuestionsIn(body.replace(TICKED, '$1[ ]')).open) {
    const at = open.indexOf(item)
    if (at >= 0) {
      open.splice(at, 1)
      continue
    }
    const m = ANSWERED.exec(item)
    if (m && !(m[3] as string).endsWith(SESSION_CHOICE)) out.push({ question: sameText(m[1] as string), date: m[2] as string, answer: sameText(m[3] as string) })
  }
  return out
}

type GhAuthor = { author?: unknown; authorAssociation?: unknown; viewerDidAuthor?: unknown }

export const isDans = (repo: string, said: GhAuthor, logins: readonly string[]): boolean => {
  const by = signedBy(said.author).toLowerCase()
  if (said.viewerDidAuthor === true || said.authorAssociation === 'OWNER') return true
  return by !== '' && (by === repo.split('/')[0]?.toLowerCase() || logins.some(l => l.toLowerCase() === by))
}

const byDate = (a: Dated, b: Dated) => (a.date < b.date ? -1 : a.date > b.date ? 1 : 0)

export const issueFacts = async (repo: string, stdout: string, accounts: () => Promise<Accounts>): Promise<IssueFacts | { unread: string }> => {
  let j: Record<string, unknown>
  try {
    const parsed: unknown = JSON.parse(stdout)
    if (!parsed || typeof parsed !== 'object' || Array.isArray(parsed)) return { unread: "GitHub's answer held no issue" }
    j = parsed as Record<string, unknown>
  } catch {
    return { unread: "GitHub's answer was not JSON" }
  }
  const state = String(j.state ?? '').toUpperCase()
  const closed = state === 'CLOSED' || state === 'MERGED'
  const body = typeof j.body === 'string' ? j.body : ''
  const facts: IssueFacts = {
    state: state === 'OPEN' ? { state: 'open' } : closed ? { state: 'closed' } : { state: 'unchecked', why: `GitHub gave its state as "${state}"` },
    closed,
    labels: j.labels,
    body,
    pull: /\/pull\/\d+/.test(String(j.url ?? '')),
    posted: [],
    ticked: [],
    doubted: [],
  }
  const sort = async (said: GhAuthor, found: Decision[], into: Dated[]) => {
    if (!found.length) return
    const by = signedBy(said.author)
    if (isDans(repo, said, [])) return void into.push(...found.map(d => ({ ...d, by })))
    const read = await accounts()
    if ('unread' in read) facts.doubted.push(...found.map(d => ({ question: d.question, by })))
    else if (isDans(repo, said, read.logins)) into.push(...found.map(d => ({ ...d, by })))
  }
  for (const c of Array.isArray(j.comments) ? (j.comments as unknown[]) : []) {
    if (!c || typeof c !== 'object') continue
    const text = (c as { body?: unknown }).body
    const d = typeof text === 'string' ? decisionIn(text) : null
    if (d) await sort(c as GhAuthor, [d], facts.posted)
  }
  await sort({ author: j.author }, tickedAnswers(body), facts.ticked)
  return facts
}

export type SessionAnswer = { bySession: 'settled' | 'decided'; answer: string }
export type SavedAnswer = { repo: string | null; issue: number | null; text: string; answer: string; at: number | null; date: string | null }

export const COPIED = 'answered in a comment'

export const savedAnswer = (text: string): SavedAnswer | SessionAnswer => {
  const j = JSON.parse(text) as Record<string, unknown> | null
  if (!j || typeof j !== 'object' || typeof j.answer !== 'string') throw new Error('it holds no answer')
  if (j.how === 'settled') return { bySession: 'settled', answer: j.answer }
  if (j.settled === 'decided in its line') return { bySession: 'decided', answer: j.answer }
  const undated = j.settled === COPIED && j.date === undefined
  const at = !undated && typeof j.at === 'number' && Number.isFinite(j.at) ? j.at : null
  return {
    repo: typeof j.repo === 'string' && j.repo ? j.repo : null,
    issue: typeof j.issue === 'number' && j.issue > 0 ? j.issue : null,
    text: typeof j.text === 'string' ? j.text : '',
    answer: j.answer,
    at,
    date: typeof j.date === 'string' ? j.date : at === null ? null : etDateOf(at),
  }
}

export type Asked = { key: string; repo: string | null; issue: number | null; text: string; at: number | null; named: readonly Named[] }

const sameRepo = (a: string | null, b: string | null) => a !== null && b !== null && repoKey(a) === repoKey(b)

export const answersIt = (r: SavedAnswer, q: Asked): boolean => {
  if (!sameQuestion(r.text, q.text)) return false
  const since = q.at !== null && (r.at !== null ? r.at >= q.at : r.date !== null && r.date > etDateOf(q.at))
  if (r.issue !== null) {
    if (q.named.some(n => n.number === r.issue && sameRepo(n.repo, r.repo))) return true
    return q.named.length === 0 && since && sameRepo(r.repo, q.repo)
  }
  return sameRepo(r.repo, q.repo) && (q.issue === null || since)
}

export type DansAnswer = { answer: string; date: string | null; at?: number | null; how: 'saved' | 'posted' | 'ticked'; on: string | null; exact?: true }
export type Verdict = { his: DansAnswer } | SessionAnswer | { open: true; unchecked: string[]; unread: { on: string; why: string }[] }

export type AnswerIo = {
  names: () => Promise<string[]>
  has: (name: string) => Promise<boolean>
  read: (name: string) => Promise<string>
  view: (item: Named, fields: string) => Promise<{ stdout: string } | { unread: string }>
  accounts: () => Promise<Accounts>
}

const ISSUE_FIELDS = 'state,labels,body,url,comments,author'
export const STATE_FIELDS = 'state,labels'
const why = (err: unknown) => (err instanceof Error ? err.message : String(err))
const several = (n: number, one: string) => `${n} ${one}${n === 1 ? '' : 's'}`

export type AnswersReader = {
  issue: (item: Named) => Promise<IssueFacts | { unread: string }>
  state: (item: Named) => Promise<Pick<IssueFacts, 'state' | 'closed' | 'labels'> | { unread: string }>
  saved: (q: Asked) => Promise<Verdict>
  answered: (q: Asked) => Promise<Verdict>
  lookAgain: () => void
}

export const answersReader = (io: AnswerIo): AnswersReader => {
  type Facts = Promise<IssueFacts | { unread: string }>
  const issues = new Map<string, Facts>()
  const states = new Map<string, Facts>()
  let accounts: Promise<Accounts> | undefined
  const accountsOnce = () => (accounts ??= io.accounts().catch((err: unknown) => ({ unread: why(err) })))
  const itemKey = (item: Named) => `${repoKey(item.repo)}#${item.number}`
  const readOnce = (into: Map<string, Facts>, item: Named, fields: string): Facts => {
    const had = into.get(itemKey(item))
    if (had) return had
    const read = io
      .view(item, fields)
      .then(r => ('unread' in r ? r : issueFacts(item.repo, r.stdout, accountsOnce)))
      .catch((err: unknown) => ({ unread: why(err) }))
    into.set(itemKey(item), read)
    return read
  }
  const issue = (item: Named) => readOnce(issues, item, ISSUE_FIELDS)
  const state = (item: Named) => issues.get(itemKey(item)) ?? readOnce(states, item, STATE_FIELDS)
  type Read = SavedAnswer | SessionAnswer | { unread: string }
  type Kept = { records: Map<string, Read>; unlisted?: string }
  let kept: Promise<Kept> | undefined
  const his = new Map<string, SavedAnswer>()
  const readOne = async (name: string): Promise<Read> => {
    const had = his.get(name)
    if (had) return had
    try {
      const r = savedAnswer(await io.read(name))
      if ('text' in r) his.set(name, r)
      return r
    } catch (err) {
      return { unread: why(err) }
    }
  }
  const hisSaved = (r: SavedAnswer, on: string | null) => ({ answer: r.answer, date: r.date, at: r.at, how: 'saved' as const, on })
  const keptOnce = () =>
    (kept ??= (async (): Promise<Kept> => {
      const records: Kept['records'] = new Map()
      let names: string[]
      try {
        names = (await io.names()).filter(n => /^[^.].*\.json$/.test(n))
      } catch (err) {
        return { records, unlisted: why(err) }
      }
      await Promise.all(
        names.map(async name => {
          records.set(name, await readOne(name))
        }),
      )
      return { records }
    })())
  const saved = async (q: Asked): Promise<Verdict> => {
    const own = `${q.key}.json`
    const exact = (await io.has(own).catch(() => true)) ? await readOne(own) : undefined
    if (exact && 'text' in exact) return { his: { ...hisSaved(exact, null), exact: true } }
    const { records, unlisted } = await keptOnce()
    const match = [...records.values()].filter((r): r is SavedAnswer => 'text' in r && answersIt(r, q)).sort((a, b) => ((a.date ?? '') === (b.date ?? '') ? (b.at ?? 0) - (a.at ?? 0) : (a.date ?? '') < (b.date ?? '') ? 1 : -1))[0]
    if (match) return { his: hisSaved(match, match.repo && match.issue ? `${match.repo}#${match.issue}` : null) }
    if (exact && 'bySession' in exact) return exact
    const unread = [...records.values()].filter(r => 'unread' in r).length
    return {
      open: true,
      unread: [],
      unchecked: [
        ...(unlisted !== undefined ? [`whether Dan answered it already could not be checked in the saved answers (${unlisted})`] : []),
        ...(unread ? [`whether Dan answered it already could not be checked in ${several(unread, 'saved answer')} that could not be read`] : []),
      ],
    }
  }
  const answered = async (q: Asked): Promise<Verdict> => {
    const known = await saved(q)
    if (!('open' in known)) return known
    const unchecked = [...known.unchecked]
    const unread: { on: string; why: string }[] = []
    let his: (DansAnswer & { date: string }) | undefined
    for (const [item, read] of await Promise.all(q.named.map(async n => [n, await issue(n)] as const))) {
      const on = `${item.repo}#${item.number}`
      if ('unread' in read) {
        unread.push({ on, why: read.unread })
        continue
      }
      for (const how of ['posted', 'ticked'] as const) {
        const d = read[how].filter(x => sameQuestion(x.question, q.text)).sort(byDate).pop()
        if (d && (his === undefined || d.date > his.date)) his = { answer: d.answer, date: d.date, how, on }
      }
      const doubt = read.doubted.find(x => sameQuestion(x.question, q.text))
      if (doubt) {
        const accountsRead = await accountsOnce()
        unchecked.push(`${on} holds an answer to it by ${doubt.by || 'an account GitHub did not name'}, and whether that is one of Dan's accounts could not be checked${'unread' in accountsRead ? ` (${accountsRead.unread})` : ''}`)
      }
    }
    return his === undefined ? { open: true, unchecked, unread } : { his }
  }
  return { issue, state, saved, answered, lookAgain: () => void (kept = undefined) }
}

export const unreadSaid = (u: { on: string; why: string }): string => `whether ${u.on} holds Dan's answer already could not be checked with GitHub: ${u.why}`

export const sessionSaid = (a: SessionAnswer): string => (a.bySession === 'settled' ? `a session settled it for Dan already: "${a.answer}"` : 'the issue records the decision already')

export const answeredSaid = (his: DansAnswer): string =>
  `Dan already answered it${his.date === null ? '' : ` on ${his.date} (ET)`}: "${his.answer}"${his.on ? ` (${his.how === 'saved' ? 'about' : his.how === 'posted' ? 'posted on' : 'ticked on'} ${his.on})` : ''}`
