// Sleep mode phase 6 (#836): the before bed questions about the queue's issues, the pure part.
//
// Dan's decision 8 (2026-10-06): turning sleep on gathers the open questions across the queue's
// issues and asks them one at a time in Claude Code's own dialog, the ones that unblock the most
// work first, each with "Go to sleep now" (worded GO_TO_SLEEP since #1771); answers are posted on the
// issue as dated decisions. Each offers its answers to pick (#1771, answerChoices below).
//
// Where the questions come from: the night's notes, and since #1279 the Open questions section of
// each issue a worker's goal names. An overnight session that meets a decision only Dan can make
// writes it with sleep_note as a `question` naming its repository, issue, text and options, and the
// answer it recommends with its reason or `preference` for a choice that is Dan's alone (the
// overnight rules tell it to), and the morning report lists it. Every issue's body also carries an Open
// questions section (the filing gate refuses one without it, and picker manners adds a question
// Dan is asked about an issue), whose open items are asked beside the notes, each once, and checked
// off there when answered (`inSection`). Not every open item is asked (#5177): one that records a
// decision already made is checked off as it is written, one whose answer a decision comment on the
// issue already holds is checked off with that answer (decisionsIn reads the comment this mod
// posts, the one marker a comment carries), one that says there are none is passed over, and one
// that asks nothing, or names fewer than two answers or more than the dialog can offer to pick, is
// left for the morning, never asked with an answer to type (lineKind, refusedWhy). A
// question stays open until an answer to it has been posted on its issue, which is recorded beside
// the notes (answerKey), so it is asked again each night until then.
//
// register.ts reads the notes, asks GitHub which issues are still open and how urgent, asks Dan,
// posts each answer and writes ~/.claude/state/sleep/unanswered/<generation>, which
// sleep-queue.sh reads to leave every issue whose question went unanswered out of the night's queue.

import { GO_TO_SLEEP, itemChoices, leavesUnanswered, NO_RECOMMENDATION_LEAD, RECOMMENDED_LEAD, SKIP_QUESTION } from './mod-kit/openquestions.ts'

// The two ways of leaving a question unanswered, each saying what it does (#1771): skip leaves this
// one and goes on to the next; going to sleep asks nothing more. Named in mod-kit's Open questions
// module (#1774), since picker manners sees this same dialog and must never record either as Dan's
// answer; shown from here.
export { GO_TO_SLEEP, SKIP_QUESTION }
/** The dialog's header: Claude Code keeps it to 12 characters. */
export const BEDTIME_HEADER = 'Before bed'

const REPO = /^[A-Za-z0-9_.-]+\/[A-Za-z0-9_.-]+$/
// The dialog carries four choices at most: the question's answers, then skip and go to sleep.
const DIALOG_MAX = 4

// A question its asker can answer yes or no to (#1771): its question sentence, the one its question
// mark ends, read after any lead in ("Slot shape: ...", "It merged. Run it now?"), neither offers
// alternatives (an "or") nor asks which, what, who, when, where, why or how in its first words.
// Measured on 2026-10-26 over all 42 Open questions items in claude-config's issues, open and
// answered: 17 read as yes or no, each rightly (13 the design rounds question picker manners
// writes, "Skip design rounds for this issue?"), and none of the other 25, every one of which offers
// alternatives or asks which, how or when.
const WH = /^(?:\S+\s+){0,2}?(?:what|which|who|whom|whose|when|where|why|how)\b/i
export const isYesNo = (text: string): boolean => {
  const end = text.indexOf('?')
  if (end < 0) return false
  const sentence = (text.slice(0, end).split(/[.!:;]\s+/).pop() ?? '').trim()
  return !!sentence && !/\bor\b/i.test(sentence) && !WH.test(sentence)
}

/**
 * The answers a question is offered with (#1771): the ones its asker gave, each once, when there are
 * at least two; else Yes and No for a yes or no question; else none, and it is not asked before bed
 * (#5177).
 */
export const answerChoices = (text: string, given: readonly string[]): string[] => {
  const own = [...new Set(given.map(plainAnswer).filter(o => o && !leavesUnanswered(o)))]
  if (own.length >= 2) return own
  return isYesNo(text) ? ['Yes', 'No'] : []
}

// ---- What a bedtime question needs (#4734) ----
// A question asked before bed carries the answer the session thinks best, listed first, labeled
// (Recommended), with one line of why, and it must be a real question with answers, so Dan can
// answer it without working it out. sleep_note's writer refuses a note without these
// (bedtime_question_faults in sleep-report.py), and this picker refuses to ask a noted one: the two
// are held to one set of cases, BEDTIME_QUESTION_FIXTURES in tests/night-question-fixtures.ts, so
// change both or neither. An issue's Open questions line is held to less (#4757): it is asked with
// the choices and the recommended answer it names (sectionQuestion), or with Yes and No, whatever
// it lacks of a recommendation, since the filing gate holds only a new issue's question to the
// writer's rule (hooks/issue_field_gate.py) and an older or edited line may not meet it. What it
// must have, as every question shown must (#5177): a question, and answers to pick, two at least
// and no more than the dialog has places for.

/** The label the dialog gives the recommended answer. */
export const RECOMMENDED = ' (Recommended)'
const LABELED = /\s*\(recommended\)$/i
/** An answer's own words: spacing collapsed and any (Recommended) label a writer gave it taken off. */
export const plainAnswer = (o: string) => sameText(o).replace(LABELED, '')
/** The answer an older note or an Open questions line labeled (Recommended) itself, or null. */
export const markedOf = (given: readonly unknown[]): string | null => {
  const marked = given.find((o): o is string => typeof o === 'string' && LABELED.test(sameText(o)))
  return marked !== undefined && plainAnswer(marked) ? plainAnswer(marked) : null
}

/**
 * What a question says of its recommendation. Present only on a note written with any of its
 * fields; a question without it was written before questions carried one.
 */
export type Advice = { recommended: string | null; reason: string | null; preference: boolean }
export const adviceOf = (n: Record<string, unknown>): Advice | undefined =>
  'recommended' in n || 'reason' in n || 'preference' in n
    ? { recommended: typeof n.recommended === 'string' ? n.recommended : null, reason: typeof n.reason === 'string' ? n.reason : null, preference: n.preference === true }
    : undefined

export type QuestionFault =
  | 'not-a-question'
  | 'too-few-answers'
  | 'answer-says-nothing'
  | 'recommendation-and-preference'
  | 'no-recommendation'
  | 'recommended-not-an-answer'
  | 'no-reason'
  | 'reason-not-one-line'

// A question mark ending a sentence: past any quote, bracket, bold, italic or code mark closing
// around it and one mark of punctuation after those ("Keep it?: two reports read it"), then a space
// or the end. One inside a web address ends nothing.
const QUESTION_END = /\?["'”’)\]*_~`]*[:,.;!]?(?:\s|$)/

/** Every fault a question has, by the fields a note writes, in the order the shared cases list them. */
export const questionFaults = (n: { text?: unknown; options?: unknown; recommended?: unknown; reason?: unknown; preference?: unknown }): QuestionFault[] => {
  const faults: QuestionFault[] = []
  if (!QUESTION_END.test(typeof n.text === 'string' ? sameText(n.text) : '')) faults.push('not-a-question')
  const answers = Array.isArray(n.options) ? [...new Set(n.options.filter((o): o is string => typeof o === 'string').map(plainAnswer).filter(Boolean))] : []
  if (answers.length < 2) faults.push('too-few-answers')
  // One word cannot say what picking it does: "Yes", "5".
  if (answers.some(a => a.split(' ').length < 2)) faults.push('answer-says-nothing')
  const recommended = typeof n.recommended === 'string' ? plainAnswer(n.recommended) : ''
  const preference = n.preference === true
  if (recommended && preference) faults.push('recommendation-and-preference')
  else if (!recommended && !preference) faults.push('no-recommendation')
  if (recommended) {
    if (!answers.includes(recommended)) faults.push('recommended-not-an-answer')
    const reason = typeof n.reason === 'string' ? n.reason.trim() : ''
    if (!reason) faults.push('no-reason')
    else if (/[\r\n]/.test(reason)) faults.push('reason-not-one-line')
  }
  return faults
}

// Each fault as Dan reads it in the morning, when the question was not asked.
const FAULT_SAID: Record<QuestionFault, string> = {
  'not-a-question': 'no sentence of it ends in a question mark',
  'too-few-answers': 'it has fewer than two answers to pick from',
  'answer-says-nothing': 'it has an answer that does not say what picking it does',
  'recommendation-and-preference': 'it both recommends an answer and calls the choice your preference',
  'no-recommendation': 'it names no recommended answer',
  'recommended-not-an-answer': 'it recommends an answer that is not one of its answers',
  'no-reason': 'it gives no reason for its recommended answer',
  'reason-not-one-line': 'it gives its reason on more than one line',
}

// The two faults no question is shown with, whatever wrote it (#5177): it asks nothing, or it has
// fewer than two answers to pick, which would leave Dan to type one.
const NEVER_SHOWN: readonly QuestionFault[] = ['not-a-question', 'too-few-answers']

const faultsOf = (q: OpenQuestion): QuestionFault[] => {
  const all = questionFaults({ text: q.text, options: q.options, ...(q.advice ?? {}) })
  // An issue's Open questions line is held to those two alone: a line left for the morning keeps
  // its issue out of the night, and no rule asked an older line for a recommendation.
  // A note written before questions carried a recommendation is asked as it is, saying it has none
  // (OLD_SHAPE_LINE): nothing asked its writer for one, nor for answers saying what each does.
  const faults = q.inSection?.length ? all.filter(f => NEVER_SHOWN.includes(f)) : q.advice ? all : all.filter(f => f !== 'no-recommendation' && f !== 'answer-says-nothing')
  // Judged again by the answers the dialog itself would show, which leave out skip and go to sleep.
  if (answersOf(q).length < 2 && !faults.includes('too-few-answers')) faults.splice(faults.includes('not-a-question') ? 1 : 0, 0, 'too-few-answers')
  return faults
}

/**
 * Why a question is not asked before bed, naming every fault, or null when it may be asked. One not
 * asked is left for the morning with this as its reason, like any question left, and the morning
 * asks it in a picker of its own.
 */
export const refusedWhy = (q: OpenQuestion): string | null => {
  const faults = faultsOf(q).map(f => FAULT_SAID[f])
  // The dialog has a place for three answers beside going to sleep. A question with more would
  // need the rest typed, and no answer is typed (#5177), so it waits for the morning too.
  const own = answersOf(q).length
  if (own > ANSWERS_SHOWN) faults.push(`it has ${own} answers to pick from and the dialog can offer ${ANSWERS_SHOWN}`)
  if (!faults.length) return null
  return `not asked before bed, since ${faults.length === 1 ? faults[0] : `${faults.slice(0, -1).join(', ')} and ${faults[faults.length - 1]}`}`
}

/** The line under a question whose choice is only Dan's preference. */
export const PREFERENCE_LINE = `${NO_RECOMMENDATION_LEAD}the choice is your preference.`
/** The line under a question written before questions carried a recommendation. */
export const OLD_SHAPE_LINE = `${NO_RECOMMENDATION_LEAD}it was written before bedtime questions carried one.`

// The recommended answer as one of the question's own: the one its note or its Open questions line
// names, else the one an older note or line labeled itself; null when it names none.
const recommendedOf = (q: OpenQuestion): string | null => {
  const r = q.advice?.recommended
  if (typeof r === 'string' && plainAnswer(r)) return plainAnswer(r)
  return q.advice ? null : (q.marked ?? null)
}

/**
 * A question one note asked about one issue, or one open item in the issue's Open questions section
 * (#1279), which `inSection` marks, so its answer is checked off there too. `marked` is the answer
 * one without `advice` labeled (Recommended) itself.
 */
export type IssueQuestion = { repo: string; issue: number; text: string; options: string[]; at: number; inSection?: number[]; advice?: Advice; marked?: string }
/** One question as Dan is asked it: every issue that is waiting on the same words, and those whose section holds it. */
export type OpenQuestion = { repo: string; text: string; issues: number[]; options: string[]; at: number; inSection?: number[]; advice?: Advice; marked?: string }

/**
 * The issues a goal names (#1279), so their Open questions are asked before the night: `#N` in the
 * worker's repository, or `owner/name#N` anywhere. A goal naming a milestone names no issue here.
 */
export const goalIssues = (goal: string, repo: string | null): { repo: string; issue: number }[] => {
  const out: { repo: string; issue: number }[] = []
  for (const m of goal.matchAll(/(?:\b([A-Za-z0-9_.-]+\/[A-Za-z0-9_.-]+))?#(\d+)\b/g)) {
    // A number named as a pull request is not an issue (lessons review): it has no section to read.
    // "PR #31", "PRs #31 and #32", "pull requests #3, #4": every number in such a list. The words
    // only save a read: one they miss ("PR #31 (and also #32)") is read through gh, whose link names
    // a pull, and register.ts's openQuestions skips it there, so no pull is ever asked from.
    if (/\b(?:PRs?|pull requests?|pulls?)(?:\s*(?:[A-Za-z0-9_.-]+\/[A-Za-z0-9_.-]+)?#\d+\s*(?:,|and)?)*\s*$/i.test(goal.slice(0, m.index))) continue
    const r = m[1] ?? repo
    const n = Number(m[2])
    if (!r || !REPO.test(r) || !Number.isInteger(n) || n <= 0) continue
    if (!out.some(x => x.repo.toLowerCase() === r.toLowerCase() && x.issue === n)) out.push({ repo: r, issue: n })
  }
  return out
}

/** Whitespace collapsed, so the same words noted on two nights are one question. */
export const sameText = (s: string) => s.split(/\s+/).filter(Boolean).join(' ')

const issueOf = (x: unknown): number | null => {
  const n = typeof x === 'number' ? x : typeof x === 'string' && /^\d+$/.test(x) ? Number(x) : NaN
  return Number.isInteger(n) && n > 0 ? n : null
}

/**
 * The questions about an issue in one night's notes file. A question names an owner/name
 * repository, an issue and its text; every other question (a refused AskUserQuestion, which names
 * only a folder, and a repository closed for the night, which phase 7 asks about itself) has no
 * issue to post an answer on and is left to the morning report. A line that is not JSON is counted.
 */
export const questionsIn = (text: string): { questions: IssueQuestion[]; bad: number } => {
  const questions: IssueQuestion[] = []
  let bad = 0
  for (const raw of text.split('\n')) {
    if (!raw.trim()) continue
    let n: Record<string, unknown>
    try {
      const j = JSON.parse(raw) as unknown
      if (!j || typeof j !== 'object' || Array.isArray(j)) {
        bad++
        continue
      }
      n = j as Record<string, unknown>
    } catch {
      bad++
      continue
    }
    if (n.kind !== 'question' || typeof n.repo !== 'string' || !REPO.test(n.repo)) continue
    const issue = issueOf(n.issue)
    const words = typeof n.text === 'string' ? sameText(n.text) : ''
    if (issue === null || !words) continue
    const given = Array.isArray(n.options) ? n.options.filter((o): o is string => typeof o === 'string' && !!o.trim()) : []
    const advice = adviceOf(n)
    const marked = advice ? null : markedOf(given)
    questions.push({ repo: n.repo, issue, text: words, options: answerChoices(words, given), at: typeof n.at === 'number' && Number.isFinite(n.at) ? n.at : 0, ...(advice ? { advice } : {}), ...(marked ? { marked } : {}) })
  }
  return { questions, bad }
}

/**
 * One open item of an issue's Open questions section as a question (#1279): its words without the
 * answers it names, which are offered to pick, or Yes and No for a yes or no question (#1771), and
 * the answer it recommends with its reason where it names one after them (#4757), as a note's
 * `advice`. Without one, a choice it labeled (Recommended) itself is `marked`.
 */
export const sectionQuestion = (repo: string, issue: number, item: string): IssueQuestion => {
  const { words, choices, recommended, reason } = itemChoices(item)
  const marked = recommended ? null : markedOf(choices)
  return {
    repo,
    issue,
    text: sameText(words),
    options: answerChoices(words, choices),
    at: 0,
    inSection: [issue],
    ...(recommended ? { advice: { recommended, reason: reason || null, preference: false } } : {}),
    ...(marked ? { marked } : {}),
  }
}

/** One question per repository and words, carrying every issue waiting on it and the oldest time it was noted. */
export const groupQuestions = (qs: IssueQuestion[]): OpenQuestion[] => {
  const out = new Map<string, OpenQuestion>()
  // Oldest first, so the spelling of the repository and the suggested choices are the first noted.
  for (const q of [...qs].sort((a, b) => a.at - b.at)) {
    const k = `${q.repo.toLowerCase()}\n${sameText(q.text)}`
    const had = out.get(k)
    if (!had) {
      out.set(k, { repo: q.repo, text: sameText(q.text), issues: [q.issue], options: [...q.options], at: q.at, ...(q.inSection ? { inSection: [...q.inSection] } : {}), ...(q.advice ? { advice: { ...q.advice } } : {}), ...(q.marked ? { marked: q.marked } : {}) })
      continue
    }
    if (!had.issues.includes(q.issue)) had.issues.push(q.issue)
    for (const n of q.inSection ?? []) if (!(had.inSection ??= []).includes(n)) had.inSection.push(n)
    // The first recommendation noted, with the answers it was written with, so it is one of them.
    if (!had.advice && q.advice) {
      had.advice = { ...q.advice }
      had.options = [...q.options]
    }
    if (!had.marked && q.marked) had.marked = q.marked
    if (!had.options.length && q.options.length) had.options = [...q.options]
  }
  for (const q of out.values()) q.issues.sort((a, b) => a - b)
  // First noted first, which orderQuestions keeps as its last tie break.
  return [...out.values()].sort((a, b) => a.at - b.at)
}

/** An issue's priority label as a rank, p0 first; no priority label ranks after p4. */
export const priorityRank = (labels: unknown): number => {
  const names = Array.isArray(labels) ? labels.map(l => (l && typeof l === 'object' ? (l as { name?: unknown }).name : l)) : []
  for (let p = 0; p <= 4; p++) if (names.includes(`priority-p${p}`)) return p
  return 5
}

/**
 * The questions that unblock the most work first. An issue is workable tonight only once every
 * question on it is answered, so: a question more issues are waiting on; then the one whose issue
 * has the fewest questions left (one answer frees it soonest); then the more urgent issue; then the
 * question noted first.
 */
export const orderQuestions = (qs: OpenQuestion[], rank: (repo: string, issue: number) => number): OpenQuestion[] => {
  const waiting = new Map<string, number>()
  const key = (repo: string, n: number) => `${repo.toLowerCase()}#${n}`
  for (const q of qs) for (const n of q.issues) waiting.set(key(q.repo, n), (waiting.get(key(q.repo, n)) ?? 0) + 1)
  const fewest = (q: OpenQuestion) => Math.min(...q.issues.map(n => waiting.get(key(q.repo, n)) ?? 1))
  const best = (q: OpenQuestion) => Math.min(...q.issues.map(n => rank(q.repo, n)))
  return [...qs].sort((a, b) => b.issues.length - a.issues.length || fewest(a) - fewest(b) || best(a) - best(b) || a.at - b.at)
}

// The question's own answers, each once, leaving out skip and go to sleep, the recommended one first
// (#4734), and how many of them the dialog has a place for: every place but going to sleep's (#1792).
const answersOf = (q: OpenQuestion) => {
  const answers = [...new Set(q.options.map(plainAnswer))].filter(o => o && !leavesUnanswered(o))
  const recommended = recommendedOf(q)
  return recommended && answers.includes(recommended) ? [recommended, ...answers.filter(a => a !== recommended)] : answers
}
// Each answer as the dialog labels it: the recommended one marked so.
const labelsOf = (q: OpenQuestion) => {
  const recommended = recommendedOf(q)
  return answersOf(q).map(a => (a === recommended ? `${a}${RECOMMENDED}` : a))
}
const ANSWERS_SHOWN = DIALOG_MAX - 1

// The line under the question: the recommended answer and why, that the choice is Dan's preference,
// or that it was written before questions carried a recommendation. Every question shown has answers
// to pick (refusedWhy), so no line says to type one.
const recommendationLine = (q: OpenQuestion) => {
  const recommended = recommendedOf(q)
  if (recommended) {
    const reason = (q.advice?.reason ?? '').trim()
    return `${RECOMMENDED_LEAD}${recommended.replace(/[.!]+$/, '')}. ${reason ? `Why: ${reason}` : 'No reason was written with it.'}`
  }
  return q.advice?.preference ? PREFERENCE_LINE : OLD_SHAPE_LINE
}

/**
 * The question as the dialog shows it: its issues first, so Dan knows what it is about, and under
 * it the line saying what it recommends and why (#4734). It names no answer to type (#5177): every
 * answer of a question that is asked is one of the dialog's choices (refusedWhy, askOptions).
 */
export const askText = (q: OpenQuestion) => `${q.repo}#${q.issues.join(' and #')}: ${q.text}\n${recommendationLine(q)}`

/** The answer Dan picked as the question's own words: the recommended one without its label. */
export const answerPicked = (q: OpenQuestion, picked: string) => {
  const recommended = recommendedOf(q)
  return recommended && picked === `${recommended}${RECOMMENDED}` ? recommended : picked
}

/**
 * The dialog's choices for a question refusedWhy passes, which has two answers or three: every one
 * of them, then skip and go to sleep. A question with three shows them and no skip (#1792): until
 * then it kept skip and showed two, so a third choice was hidden on every question but the last,
 * and nothing said so; a question's choices are what it asks, while skip only puts it off, which
 * going to sleep also does. On the `last` question skip is left off too (#1771), since there
 * nothing follows and it does what going to sleep does.
 */
export const askOptions = (q: OpenQuestion, last = false) => {
  const answers = labelsOf(q)
  return [...answers, ...(last || answers.length >= ANSWERS_SHOWN ? [] : [SKIP_QUESTION]), GO_TO_SLEEP]
}

/**
 * The decision as posted on the issue: dated in ET, the question quoted, the answer as given (L249),
 * and where he gave it: before bed, or in a morning picker after sleep ended (#4377). decisionIn
 * reads this shape back, so change both or neither.
 */
export const decisionComment = (question: string, answer: string, date: string, when: 'bedtime' | 'morning' = 'bedtime') =>
  [
    `**Decision from Dan, ${date} (ET)**, ${when === 'morning' ? 'answered in a morning picker after sleep mode ended' : 'answered before bed as sleep mode started'}.`,
    '',
    ...question.split('\n').map(l => `> ${l}`),
    '',
    `Answer: ${answer}`,
  ].join('\n')

const SETTLED_MARK = ', settled without asking Dan'
export const asSettled = (answer: string): string => `${answer}${SETTLED_MARK}`
export const reopenSettled = (body: string, question: string): string => {
  const checked = `- [x] ${question.replace(/\s+/g, ' ').trim()}`
  return body
    .split('\n')
    .map(line => (line.startsWith(`${checked} (answered `) && line.trimEnd().endsWith(`${SETTLED_MARK})`) ? `${checked.replace('[x]', '[ ]')}${line.endsWith('\r') ? '\r' : ''}` : line))
    .join('\n')
}

export const settledComment = (question: string, answer: string, date: string) =>
  [`**Settled without asking Dan, ${date} (ET)**, on the recommendation of the session that put the morning to him, since it can be undone.`, '', ...question.split('\n').map(l => `> ${l}`), '', `Settled on: ${answer}`].join('\n')

/** A decision read back from an issue's comment: the question it quotes, the answer, and the comment's own date (ET). */
export type Decision = { question: string; answer: string; date: string }

const DECISION_HEAD = /^\*\*Decision from Dan, (\d{4}-\d{2}-\d{2}) \(ET\)\*\*, answered /

/**
 * The decision a comment posts (#5177), as decisionComment writes one, or null: the comment opens
 * with the dated heading, quotes a question and gives an answer. A comment that only mentions a
 * decision, or holds a posted one after other words, is none, so nothing is read as his answer that
 * was not posted as one.
 */
export const decisionIn = (comment: string): Decision | null => {
  const lines = comment.split(/\r?\n/)
  const head = DECISION_HEAD.exec(lines[0] ?? '')
  if (!head) return null
  const at = lines.findIndex(l => l.startsWith('Answer: '))
  // The quoted lines above the answer are the question; a quote inside a typed answer is the answer's.
  const question = sameText(lines.slice(1, at < 0 ? lines.length : at).filter(l => l.startsWith('> ')).map(l => l.slice(2)).join(' '))
  const answer = at < 0 ? '' : sameText([(lines[at] as string).slice('Answer: '.length), ...lines.slice(at + 1)].join(' '))
  return question && answer ? { question, answer, date: head[1] as string } : null
}

// Who may post a decision of Dan's on an issue: the repository's owner, a member of its organization
// or a collaborator, as GitHub names a comment's author. Anybody may comment on a public repository
// in the same words, so any other author, and one GitHub does not name, settles nothing.
const MAY_DECIDE: readonly string[] = ['OWNER', 'MEMBER', 'COLLABORATOR']

/**
 * The decisions an issue's comments hold (#5177), as gh issue view gives the comments: one for each
 * question, the latest posted, in the order each question was first answered. This is how a line
 * answered in another Mac's round is known here, where no record of the answer was kept.
 */
export const decisionsIn = (comments: unknown): Decision[] => {
  const out = new Map<string, Decision>()
  for (const c of Array.isArray(comments) ? comments : []) {
    if (!c || typeof c !== 'object') continue
    const { body, authorAssociation } = c as { body?: unknown; authorAssociation?: unknown }
    if (typeof body !== 'string' || typeof authorAssociation !== 'string' || !MAY_DECIDE.includes(authorAssociation)) continue
    const d = decisionIn(body)
    if (d) out.set(d.question, d)
  }
  return [...out.values()]
}

// ---- What an Open questions line is (#5177) ----
// A section holds lines that are no questions: one recording a decision already made, one stating
// something, one saying there are none. Asked as written, each invites an answer to nothing, which
// is then posted as Dan's decision. So each open item is read for what it is before any is asked.
// The filing gate reads a new issue's items by the same rule (open_line_kind in
// hooks/lib/sleep-report.py) and refuses a decision or a statement; the two are held to one set of
// cases, OPEN_LINE_FIXTURES in tests/night-question-fixtures.ts, so change both or neither.

/**
 * What an open item is: `none`, a line saying there are no open questions; `decision`, a line
 * recording one already made, which is checked off and never asked; `question`, a line one of whose
 * sentences ends in a question mark; else `statement`, which asks nothing.
 */
export type LineKind = 'decision' | 'none' | 'question' | 'statement'

// A decision has a sentence that opens "Decided by" or "Decided:", past any bold or code mark or
// opening bracket: the line's first, or one after the question it settled ("Keep the old flag?
// Decided by Dan on 2026-12-14: yes"). It is a decision whatever else the line holds, a question
// included: asking it again invites a second answer to a settled thing. The words inside a
// sentence ("It was decided by the review") open none.
const DECIDED = /(?:^|[?.!]["'”’)\]*_~`]*\s)[*_~`([]*decided[*_~`]*(?:\s+by\b|\s*:)/i
// A line saying there are no open questions opens None, N/A or No open questions, past the same
// marks, and asks nothing: "None.", "None yet.", "None for this phase.", "None: the fix has one
// way to go.". "None of the three caps is measured." states something about the caps, and so does
// any other line that only opens No or Nothing.
const NONE_OPENS = /^[*_~`([]*(?:none(?!\s+of\b)|n\/a|no\s+(?:open\s+)?questions)(?![\w-])/i

/**
 * What an open item is, from its `words` (the item without the choices and the recommendation it
 * names) and the whole `item`, which a decision is looked for in, since one may be written after
 * the recommendation.
 */
export const lineKind = (words: string, item: string = words): LineKind => {
  const w = sameText(words)
  if (NONE_OPENS.test(w) && !QUESTION_END.test(w)) return 'none'
  if (DECIDED.test(sameText(item))) return 'decision'
  return QUESTION_END.test(w) ? 'question' : 'statement'
}

/**
 * An open item settled without asking: one recording a decision (`decided`), or one whose answer a
 * decision comment on its issue holds (`answered`, with that answer and the comment's date). `failed`
 * is why it could not be checked off in its issue's section, when it could not. `text` is the
 * item's words, which it is checked off and recorded by; `line` is the whole item where that says
 * more, so a decision written after the choices is shown with the line it was checked off for.
 */
export type Settled = { repo: string; issue: number; text: string; line?: string; how: 'decided' | 'answered'; answer?: string; date?: string; failed?: string }
/** A settled item's `line`: the whole item, spacing collapsed, where it says more than its words. */
export const lineBeyond = (words: string, item: string): string | undefined => (sameText(item) === sameText(words) ? undefined : sameText(item))

/**
 * The night summary's sentences about the lines settled without asking: which were checked off and
 * why, the decided ones first, and each that could not be, which is still not asked.
 */
export const settledSaid = (settled: readonly Settled[]): string[] => {
  const named = (s: Settled) => `${s.repo}#${s.issue}, "${s.line ?? s.text}"${s.how === 'answered' ? ` (answered ${s.date}: ${s.answer})` : ''}`
  const why = (how: Settled['how'], many: boolean) =>
    how === 'decided' ? `${many ? 'each records' : 'it records'} a decision already made` : `your answer${many ? ' to each' : ''} is already on its issue`
  const out: string[] = []
  for (const how of ['decided', 'answered'] as const) {
    const done = settled.filter(s => s.how === how && !s.failed)
    if (done.length) out.push(`Checked off without asking, since ${why(how, done.length > 1)}: ${done.map(named).join('; ')}.`)
  }
  for (const s of settled.filter(x => x.failed))
    out.push(`Not asked, since ${why(s.how, false)}, but it could not be checked off in its Open questions (${s.failed}), so the issue still shows it open: ${named(s)}. /sleep tries again when it next reads that issue.`)
  return out
}

// FNV-1a over the text, twice with different offsets: a file name that stands for the key.
const fnv = (s: string, seed: number) => {
  let h = seed >>> 0
  for (let i = 0; i < s.length; i++) {
    h ^= s.charCodeAt(i)
    h = Math.imul(h, 0x01000193) >>> 0
  }
  return h.toString(16).padStart(8, '0')
}

/** Names the record that a question's answer was posted on one issue: repository, issue and words. */
export const answerKey = (repo: string, issue: number, text: string) => {
  const k = `${repo.toLowerCase()}#${issue}\n${sameText(text)}`
  return fnv(k, 0x811c9dc5) + fnv(k, 0x050c5d1f)
}

// ---- Each worker's goal (#1242) ----
// Dan's decision of 2026-10-16: sleep mode works only toward the goal a session has set with Claude
// Code's own /goal, which may name a milestone, issues, or a task with no issue at all. A worker
// with none is asked for one before bed; left without one, it does no work that night. Its goal is
// read from its transcript by mod-kit's one reader of a /goal ($.modkit.goal, #1252, where how it
// was measured is written), which the goal tracker reads too.

export const NO_GOAL = 'No work for it tonight'

/** The before bed question for a worker with no goal set: who it is, and what having none means. */
export const goalQuestion = (who: string) =>
  `${who.charAt(0).toUpperCase()}${who.slice(1)} has no /goal set, so it does no work tonight unless you give it one. What should it work toward: a milestone, issues, or a task, in your words? Next time, run /goal-draft in it before /sleep, and it drafts one for you.`

/**
 * The before bed question for a worker whose /goal could not be read (#1636): never "has no /goal
 * set", which it may well have, but why it could not be read, so an answer is never taken as proof
 * there was none. `why` is a clause about the worker ("its transcript was not found").
 */
export const goalUnreadQuestion = (who: string, why: string) =>
  `The /goal of ${who} could not be read, because ${why}. It may have one set, but it does no work tonight unless you give it one here. What should it work toward: a milestone, issues, or a task, in your words? Next time, run /goal-draft in it before /sleep, and it drafts one for you.`

/** No work for it, or go to sleep; anything Dan types is the goal. */
export const goalOptions = () => [NO_GOAL, GO_TO_SLEEP]

/** What an answer to the goal question gives the worker. */
export const goalAnswer = (a: string): { goal: string | null; slept?: true } => {
  if (a === GO_TO_SLEEP) return { goal: null, slept: true }
  const t = a.trim()
  return { goal: t && t !== NO_GOAL ? t : null }
}

/** The night's unanswered list as sleep-queue.sh reads it: one owner/repo#N a line, each once. */
export const unansweredText = (left: { repo: string; issue: number }[]) => {
  const lines = [...new Set(left.map(l => `${l.repo.toLowerCase()}#${l.issue}`))].sort((a, b) => a.localeCompare(b, 'en', { numeric: true }))
  return lines.length ? `${lines.join('\n')}\n` : ''
}

/** What /sleep could read of a held question's issue (#2585): open, closed, or why it could not tell. */
export type HeldIssueState = { state: 'open' } | { state: 'closed' } | { state: 'unchecked'; why: string }

/**
 * The sentence naming the design round guard questions /sleep holds but never asks (#2261), read
 * against each issue's state here, where they are read (#2585, L559): one whose issue is closed asks
 * about finished work and is left out; one whose issue could not be read is still named, saying so,
 * never dropped (L215). The same words noted on two nights are named once. Null when none is left.
 */
export const heldGuardsSaid = (held: { repo: string; issue: number; text: string }[], stateOf: (repo: string, issue: number) => HeldIssueState): string | null => {
  const items: string[] = []
  for (const q of held) {
    const s = stateOf(q.repo, q.issue)
    if (s.state === 'closed') continue
    const item = `${q.repo}#${q.issue} "${q.text}"${s.state === 'unchecked' ? ` (whether its issue is still open could not be checked: ${s.why})` : ''}`
    if (!items.includes(item)) items.push(item)
  }
  if (!items.length) return null
  const list = items.length === 1 ? items[0] : `${items.slice(0, -1).join(', ')} and ${items[items.length - 1]}`
  return `Not asked, since only the design round guard's own question can settle ${items.length === 1 ? 'it' : 'them'}: ${list}.`
}
