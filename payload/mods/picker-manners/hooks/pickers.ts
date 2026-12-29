// Picker manners' pure parts (#615): what is refused before Claude Code's own dialog asks
// (docs/mods-design.md, "Picker manners (#615)").
import { bareIssuesIn, issueRefsIn } from './mod-kit/openquestions.ts'
import { guardAsks, guardIgnores } from './mod-kit/designquestions.ts'
import { biggerOwed } from './mod-kit/biggerisbetter.ts'
import { NEEDS, isNeedsKind, isRisk, untrueReason } from './mod-kit/needsdan.ts'

/**
 * The issues a question names, as a log line says them, without asking GitHub or the session's
 * repository: owner/name#N as written, and a bare #N as issue #N.
 */
export const issuesNamedIn = (question: string): string[] => [...issueRefsIn(question, null).map(x => `${x.repo}#${x.issue}`), ...bareIssuesIn(question).map(n => `issue #${n}`)]

/**
 * Whether Dan's answer to a picker is one this mod writes onto an issue's Open questions (#1279):
 * its first question names an issue, and it is neither the design round guard's own picker, which
 * the guard records (#2261), nor a question in the guard's words asked without its source, which
 * is written nowhere (#2253), nor a question the bigger is better guard owes him, which that guard
 * records alone (#4375). The rule the count of past pickers reads
 * (tools/picker-check-count.ts), so that number is this code's own (L107). The hook refuses by
 * heldToReadable, which also holds an owed question that names an issue, so the count leaves
 * those out.
 */
export const writtenOnIssue = (question: string, source: unknown): boolean =>
  question !== '' && !guardAsks(source) && !guardIgnores(question, source) && biggerOwed(source) === undefined && issuesNamedIn(question).length > 0

/**
 * Whether a picker is refused where Dan could not read it as written (#3321): one whose answer is
 * written onto an issue, and a question the bigger is better guard owes him that names one. The
 * second is written nowhere by this mod, and is held all the same: the guard records his answer
 * against the words he read, and a session can send any words under that source while the guard
 * is not loaded.
 */
export const heldToReadable = (question: string, source: unknown): boolean => writtenOnIssue(question, source) || (biggerOwed(source) !== undefined && issuesNamedIn(question).length > 0)

/** What Dan and the session are told when a question the bigger is better guard owes him names issues: it goes onto none of them, answered or not (#4375). */
export const owedLeftOff = (named: readonly string[]): string =>
  `Picker manners did not add this question to ${named.map(x => `${x}'s`).join(', ')} Open questions: a question the bigger is better guard asks is recorded by the guard alone, and nothing of it is written onto an issue.`

/**
 * Which of the issues the bigger is better guard's picker names it is written onto, and which it is
 * left off (#4178): only an issue in the session's own repository is written, named as
 * owner/name#N in any case or as issue #N, and with that repository not known (null) none is.
 * `left` says each one as issuesNamedIn does.
 */
export const ownRepoIssues = (question: string, sessionRepo: string | null): { write: { repo: string; issue: number }[]; left: string[] } => {
  if (sessionRepo === null) return { write: [], left: issuesNamedIn(question) }
  const refs = issueRefsIn(question, sessionRepo)
  const own = (ref: { repo: string }) => ref.repo.toLowerCase() === sessionRepo.toLowerCase()
  return { write: refs.filter(own), left: refs.filter(ref => !own(ref)).map(ref => `${ref.repo}#${ref.issue}`) }
}

/** What Dan and the session are told when the bigger is better guard's picker is left off issues it names. `here` is the session's repository, or why it is not known. */
export const leftOffIssues = (left: readonly string[], here: { repo: string } | { why: string }): string =>
  `Picker manners did not add this picker to ${left.map(x => `${x}'s`).join(', ')} Open questions: the bigger is better guard's picker is written only onto an issue in this session's own repository, ${'repo' in here ? `which is ${here.repo}` : `and that repository is not known (${here.why})`}.`

/**
 * The refusal of a picker Dan could not read as written whose answer would be written onto an
 * issue (#3321; Dan, 2026-11-21: "Refuse outright"), in words that say what to change. `unread` is
 * what mod-kit's askFault found. A question under the bigger is better guard's owed source is
 * written onto no issue, so its refusal claims no write and says whose wording is asked there.
 */
export const unreadRefusal = (unread: { what: string; fault: string }, question: string, source?: unknown): string => {
  if (biggerOwed(source) !== undefined)
    return `${unread.what} would not reach Dan as written: ${unread.fault}. The bigger is better guard records his answer to a question it owes him against the words he read, and that covers only words he could read whole, so nothing was asked and nothing is recorded. Under this source only the guard's own wording is asked: send the call the guard handed you, and where this was that call, tell Dan in one line that the guard's question could not be shown as written.`
  const where = `${issuesNamedIn(question).map(x => `${x}'s`).join(', ')} Open questions`
  const how = /UTF-16 code units|rows in a window/.test(unread.fault)
    ? 'Ask it again shorter: put the background in your message above the picker, and ask one decision at a time.'
    : 'Ask it again in plain words without what is at fault.'
  return `${unread.what} would not reach Dan as written: ${unread.fault}. His answer to a question naming an issue is written onto ${where} as settled by him, and it covers only words he could read whole, so nothing was asked and nothing is recorded. ${how}`
}

export const PREFILLED = 'Ask Dan without answers already filled in: only his choice in the dialog is his answer.'

export const prefilled = (answers: unknown): boolean =>
  answers !== undefined && (typeof answers !== 'object' || answers === null || Object.keys(answers).length > 0)

export const MORNING_CHANGED =
  'This is not the morning picker scope modes built, to the letter, or that picker was already answered, so nothing was asked and its rows are still owed to Dan. Call mcp__scope-modes__morning_picker with nothing in it and ask with exactly the input it hands back.'
export const morningUnread = (why: string): string =>
  `Whether this is the morning picker scope modes built could not be read (${why}), so nothing was asked and its rows are still owed to Dan. Send the same call once more, and if this is said again call mcp__scope-modes__morning_picker with nothing in it and ask with exactly the input it hands back.`

export const refusal = (questions: readonly unknown[], ctx: { quiet: boolean; source: string | undefined }): string | undefined => {
  if (questions.length !== 1) return 'Ask one question per call: Dan answers pickers one at a time.'
  if (ctx.quiet && ctx.source === 'next-issue') return 'Dan turned off next issue pickers for this session (/pickers on brings them back). Give the suggestions as a plain list instead.'
  return undefined
}

const HELD_CALL_SOURCES = ['area-check', 'ask-before-saving', 'bigger-is-better', 'bigger-is-better-owed', 'design-round-guard']

const WORDED_SOURCES = [
  'announce-discovery',
  'changelog-announce',
  'check-edit-merge',
  'db-apply',
  'db-test-project',
  'design-rounds',
  'design-settled',
  'durable-lesson',
  'lesson-merge',
  'merge-quiz',
  'next-issue',
]

const wordedElsewhere = (source: string): boolean => WORDED_SOURCES.includes(source) || HELD_CALL_SOURCES.some(guard => source.startsWith(`${guard}:`) && source.length > guard.length + 1)

const REASON_SENTENCE = /^Needs you: +(\S.*?[.?!](?<!\b(?:e\.g|i\.e|approx|incl|est|vs|Dr|Mrs?|Ms)\.)(?=\s+[^\s\p{Ll}]|\s*$)|\S.*$)[ \t]*/mu
const NEEDS_WORDS_MIN = 4

export const withoutNeeds = (question: string): string => question.replace(REASON_SENTENCE, '').trim()

const GRILLS = /\bgrill|\bstress[ -]?test/i
const INTERVIEWS: Readonly<Record<string, RegExp>> = {
  'feature-discovery': /\bfeature[ -]discovery\b/i,
  'grill-me': GRILLS,
  'grill-with-docs': GRILLS,
  grilling: GRILLS,
  'plan-council': /\bplan[ -]council\b/i,
  'plan-lite': /\bplan[ -]lite\b/i,
  'reel-plan': /\breel[ -]plan\b/i,
  'writing-prds': /\bprds?\b/i,
}
const INTERVIEW_ME = /\binterview me\b/i
const ASKED_LATELY = 3
const JOB_STARTS = ['claim', 'cover', 'dispatch', 'exempt', 'pairing', 'release', 'urgent'].map(tool => `mcp__bigger-is-better__${tool}`)
const DOCS_ONLY = 'notes or docs only'

const interviewNamed = (skill: unknown): RegExp | undefined => {
  const name = typeof skill === 'string' ? skill.replace(/^\/|^.*:/, '') : ''
  return Object.hasOwn(INTERVIEWS, name) ? INTERVIEWS[name] : undefined
}
export const isInterview = (skill: unknown): boolean => interviewNamed(skill) !== undefined
export const asksToBeInterviewed = (skill: unknown, said: readonly string[]): boolean => {
  const named = interviewNamed(skill)
  return named !== undefined && said.slice(-ASKED_LATELY).some(words => named.test(words) || INTERVIEW_ME.test(words))
}
export const startsJob = (call: { tool?: unknown; reason?: unknown; exempt?: unknown; asking?: unknown }): boolean => {
  const nested = (call.exempt as { reason?: unknown } | null | undefined)?.reason
  return typeof call.tool === 'string' && JOB_STARTS.includes(call.tool) && ![call.reason, nested].includes(DOCS_ONLY) && call.asking === undefined
}

const SAID_KEPT = 200
const SAID_LONGEST = 4000

export const withSaid = (said: readonly string[], text: string): readonly string[] => {
  const his = text.replace(/<pasted_content\b[^>]*>[\s\S]*?<\/pasted_content\b[^>]*>/g, '\n').trim().slice(0, SAID_LONGEST)
  return his === '' ? said : [...said, his].slice(-SAID_KEPT)
}

const withoutLabels = (given: string, labels: readonly string[]): string =>
  [...labels]
    .sort((a, b) => b.length - a.length)
    .reduce((rest, label) => (label === '' ? rest : rest.split(`, ${label}, `).join(', ')), `, ${given}, `)
    .replace(/^[,\s]+|[,\s]+$/g, '')

export const typedIn = (given: unknown, labels: readonly string[]): string[] =>
  (Array.isArray(given) ? given : [given])
    .filter((answer): answer is string => typeof answer === 'string')
    .map(answer => withoutLabels(answer, labels))
    .filter(words => words !== '')

const optionsOf = (question: unknown): { label: string; description: string }[] => {
  const options = (question as { options?: unknown } | undefined)?.options
  return Array.isArray(options) ? options.map((o: { label?: unknown; description?: unknown } | null) => ({ label: String(o?.label ?? ''), description: String(o?.description ?? '') })) : []
}

const RECOMMENDED = /\(recommended\)/i
const RECOMMENDS_IN_WORDS = /\bI(?:['\u2019]d| would)? recommend\b/i
const isRecommended = (o: { label: string; description: string }): boolean => RECOMMENDED.test(o.label) || /^\W*recommended\b/i.test(o.description)
const bareLabel = (label: unknown): string => (typeof label === 'string' ? label.replace(RECOMMENDED, '').trim().toLowerCase() : '')

export const needsFault = (questions: readonly unknown[], metadata: unknown, said: readonly string[] = []): string | undefined => {
  const { source, needs, quote, does } = (typeof metadata === 'object' && metadata !== null ? metadata : {}) as { source?: unknown; needs?: unknown; quote?: unknown; does?: unknown }
  if (typeof source === 'string' && wordedElsewhere(source)) return undefined
  const question = String((questions[0] as { question?: unknown } | undefined)?.question ?? '')
  const reason = REASON_SENTENCE.exec(question)?.[1]?.trim() ?? ''
  if (isNeedsKind(needs) && reason.split(/\s+/).length >= NEEDS_WORDS_MIN) {
    const options = optionsOf(questions[0])
    const asked = withoutNeeds(question)
    if (!asked) return 'Nothing was asked: the whole question is on its "Needs you:" line. Keep only the reason there, and put the question itself outside that sentence.'
    const marked = options.some(isRecommended)
    const doer = bareLabel(does) === '' ? undefined : options.find(o => bareLabel(o.label) === bareLabel(does))
    const untrue = untrueReason(needs, {
      recommends: marked || RECOMMENDS_IN_WORDS.test(asked),
      ...(doer === undefined ? {} : { does: { text: `${doer.label}\n${doer.description}`, taken: !marked || isRecommended(doer) } }),
      question: asked,
      labels: options.map(o => o.label), whole: [asked, ...options.flatMap(o => [o.label, o.description])].join('\n'), reason, others: questions.length - 1, quote, said,
    })
    if (untrue === undefined && isRisk(needs) && doer === undefined)
      return `Nothing was asked: "${needs}" needs the answer that does it, given as "does" beside "needs", its label word for word. Where the answer you recommend does not do it, take that answer and list it under "Decided for you" in your reply.`
    if (untrue === undefined) return undefined
    return `Nothing was asked: "${needs}" is not true of this question. ${untrue} List what you settle under "Decided for you" in your reply, with how to reverse it. Asking the same thing under another kind, or with the recommendation left off, is not a way past this.`
  }
  const kinds = Object.entries(NEEDS).map(([kind, means]) => `"${kind}" (${means})`)
  return (
    'Nothing was asked: this question does not say why it needs Dan. Unless it is one of the kinds below, take the one you recommend, go on, and list it under "Decided for you" in your reply with how to reverse it. ' +
    `Where it needs him, ask again with metadata "needs" set to one of ${kinds.join(', ')}, with "does" beside it naming the answer that does it where the kind is a risk (${Object.keys(NEEDS).filter(k => isNeedsKind(k) && isRisk(k)).join(', ')}), and with a line of its own in the question that starts "Needs you: " and says why in ${NEEDS_WORDS_MIN} words or more. Pick the kind that is true: never one that only gets the question through.`
  )
}

/** Dan asking for next issue offers to stop for the session (the spec's two phrases). */
export const asksQuiet = (text: string): boolean => /\bno next issue\b|\bjust give me the list\b/i.test(text)
