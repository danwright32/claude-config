// Picker manners' pure parts (#615): what is refused before Claude Code's own dialog asks
// (docs/mods-design.md, "Picker manners (#615)").
import { bareIssuesIn, issueRefsIn } from './mod-kit/openquestions.ts'
import { guardAsks, guardIgnores } from './mod-kit/designquestions.ts'
import { biggerOwed } from './mod-kit/biggerisbetter.ts'
import { MORNING_QUESTIONS } from './mod-kit/morningpicker.ts'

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

/**
 * Why a question is not asked, or undefined when it is. Read by Claude as the call's refusal.
 * `morning` is whether the call is, to the letter, the morning picker scope modes built (#4561):
 * the one call that holds more than one question, up to what the dialog takes.
 */
export const refusal = (questions: readonly unknown[], ctx: { quiet: boolean; source: string | undefined; morning?: boolean }): string | undefined => {
  if (questions.length < 1 || questions.length > (ctx.morning === true ? MORNING_QUESTIONS : 1)) return 'Ask one question per call: Dan answers pickers one at a time.'
  if (ctx.quiet && ctx.source === 'next-issue') return 'Dan turned off next issue pickers for this session (/pickers on brings them back). Give the suggestions as a plain list instead.'
  return undefined
}

export const NEEDS = {
  'cannot-be-undone': 'it deletes, overwrites or changes something that cannot be put back',
  'message-to-people': 'it decides what other people are sent or shown',
  'customer-record': 'it changes the record of a real customer or lead',
  'loosens-access': 'it lets somebody or something in, or see data, that could not before',
  spending: 'it adds a new cost',
  design: 'it settles how something looks or reads to the people who use it',
  'only-dan-knows': 'it asks for a fact, a goal or a preference only he has',
  plan: 'it approves the plan of a piece of work before its first change',
  'he-asked': 'he asked in this session to choose this himself, with his own words in metadata "quote"',
} as const

const HELD_CALL_SOURCES = ['area-check', 'ask-before-saving', 'bigger-is-better', 'bigger-is-better-owed', 'design-round-guard']

const WORDED_SOURCES = [
  'announce-discovery',
  'changelog-announce',
  'db-apply',
  'db-test-project',
  'design-rounds',
  'design-rounds-slack',
  'design-settled',
  'durable-lesson',
  'lesson-merge',
  'merge-quiz',
  'next-issue',
]

const wordedElsewhere = (source: string): boolean => WORDED_SOURCES.includes(source) || HELD_CALL_SOURCES.some(guard => source.startsWith(`${guard}:`) && source.length > guard.length + 1)

const NEEDS_LINE =/^Needs you: +(\S.*)$/m
const NEEDS_WORDS_MIN = 4

export const withoutNeeds = (question: string): string => question.replace(new RegExp(`\\n*${NEEDS_LINE.source}`, 'm'), '').trim()

const INTERVIEWS = ['feature-discovery', 'grill-me', 'grill-with-docs', 'grilling', 'plan-council', 'plan-lite', 'reel-plan', 'writing-prds']
const JOB_STARTS = ['claim', 'dispatch', 'exempt', 'pairing', 'release', 'urgent'].map(tool => `mcp__bigger-is-better__${tool}`)

export const isInterview = (skill: unknown): boolean => typeof skill === 'string' && INTERVIEWS.includes(skill.replace(/^\/|^.*:/, ''))
export const startsJob = (tool: unknown): boolean => typeof tool === 'string' && JOB_STARTS.includes(tool)

const QUOTE_WORDS_MIN = 3
const SAID_KEPT = 200
const SAID_LONGEST = 4000

const plainWords = (text: string): string =>
  text
    .toLowerCase()
    .replace(/['\u2018\u2019]/g, '')
    .replace(/[^\p{L}\p{N}]+/gu, ' ')
    .trim()

export const withSaid = (said: readonly string[], text: string): readonly string[] => {
  const his = text.replace(/<pasted_content\b[^>]*>[\s\S]*?<\/pasted_content\b[^>]*>/g, '\n').trim().slice(0, SAID_LONGEST)
  return his === '' ? said : [...said, his].slice(-SAID_KEPT)
}

const quotesHim = (quote: unknown, said: readonly string[]): boolean => {
  const words = typeof quote === 'string' ? plainWords(quote) : ''
  return words.split(' ').length >= QUOTE_WORDS_MIN && said.some(message => ` ${plainWords(message)} `.includes(` ${words} `))
}

const BRANCH_GOES = /\b(?:delet|remov)\w*\s+(?:\S+\s+){0,4}branch(?:es)?\b|\bbranch(?:es)?\b[^.?!]*[.?!]\s+(?:delete|remove) (?:it|them)\b/i
const BRANCH_IS_ONLY_COPY = /\bunmerged\b|\bnot merged\b|\bnowhere else\b|\bonly copy\b|\b(?:never|not) pushed\b|\bdatabase\b/i
const RAN_OUT = /\btimed out\b|\bran out of time\b|\bno verdict\b/i
const GUARD = /\b(?:guard|check|hook|gate)s?\b/i
const SENT_AGAIN = /\bagain\b|\bretry\b|\bresend\b/i

type Checked = { question: string; labels: readonly string[]; whole: string; quote: unknown; said: readonly string[] }

const UNTRUE: Partial<Record<keyof typeof NEEDS, (c: Checked) => string | undefined>> = {
  'only-dan-knows': c =>
    c.labels.some(l => /\(recommended\)/i.test(l)) ? 'It recommends an answer, so it is no fact only he has: take that answer.' : undefined,
  'cannot-be-undone': c =>
    BRANCH_GOES.test(c.whole) && !BRANCH_IS_ONLY_COPY.test(c.whole)
      ? 'GitHub can restore a deleted branch, so settle that part yourself. Ask on its own about anything else here that cannot be put back, and say so where the branch holds the only copy of its work.'
      : undefined,
  'customer-record': c =>
    /\b(?:supabase|snowflake|migrations?)\b/i.test(c.whole) && !/\b(?:salesforce|regal)\b/i.test(c.whole)
      ? 'He gave a standing answer for Supabase and Snowflake statements: run it, and say how many rows it changed.'
      : undefined,
  'loosens-access': c =>
    RAN_OUT.test(c.whole) && GUARD.test(c.whole) && SENT_AGAIN.test(c.whole)
      ? 'A guard that ran out of time let nobody in. Send the same call up to five times in all, waiting for the load to fall between tries.'
      : undefined,
  'message-to-people': c => (/\bsav(?:e|ing)\b[^.?!]*\bdraft\b/i.test(c.question) ? 'Saving a draft sends nothing: save it, and tell him where it is.' : undefined),
  plan: c => (/\bplans?\b/i.test(c.question) ? undefined : 'It names no plan he would be approving.'),
  'he-asked': c =>
    quotesHim(c.quote, c.said) ? undefined : `Put his own words in metadata "quote", ${QUOTE_WORDS_MIN} words or more, copied from one message he typed in this session. None there match.`,
}

const optionsOf = (question: unknown): { label: string; description: string }[] => {
  const options = (question as { options?: unknown } | undefined)?.options
  return Array.isArray(options) ? options.map((o: { label?: unknown; description?: unknown } | null) => ({ label: String(o?.label ?? ''), description: String(o?.description ?? '') })) : []
}

export const needsFault = (questions: readonly unknown[], metadata: unknown, said: readonly string[] = []): string | undefined => {
  const { source, needs, quote } = (typeof metadata === 'object' && metadata !== null ? metadata : {}) as { source?: unknown; needs?: unknown; quote?: unknown }
  if (typeof source === 'string' && wordedElsewhere(source)) return undefined
  const question = String((questions[0] as { question?: unknown } | undefined)?.question ?? '')
  const reason = NEEDS_LINE.exec(question)?.[1]?.trim() ?? ''
  if (typeof needs === 'string' && Object.hasOwn(NEEDS, needs) && reason.split(/\s+/).length >= NEEDS_WORDS_MIN) {
    const options = optionsOf(questions[0])
    const asked = withoutNeeds(question)
    const untrue = UNTRUE[needs as keyof typeof NEEDS]?.({ question: asked, labels: options.map(o => o.label), whole: [asked, ...options.flatMap(o => [o.label, o.description])].join('\n'), quote, said })
    if (untrue === undefined) return undefined
    return `Nothing was asked: "${needs}" is not true of this question. ${untrue} List what you settle under "Decided for you" in your reply, with how to reverse it. Asking the same thing under another kind, or with the recommendation left off, is not a way past this.`
  }
  const kinds = Object.entries(NEEDS).map(([kind, means]) => `"${kind}" (${means})`)
  return (
    'Nothing was asked: this question does not say why it needs Dan. Unless it is one of the kinds below, take the one you recommend, go on, and list it under "Decided for you" in your reply with how to reverse it. ' +
    `Where it needs him, ask again with metadata "needs" set to one of ${kinds.join(', ')}, and with a line of its own in the question that starts "Needs you: " and says why in ${NEEDS_WORDS_MIN} words or more. Pick the kind that is true: never one that only gets the question through.`
  )
}

/** Dan asking for next issue offers to stop for the session (the spec's two phrases). */
export const asksQuiet = (text: string): boolean => /\bno next issue\b|\bjust give me the list\b/i.test(text)
