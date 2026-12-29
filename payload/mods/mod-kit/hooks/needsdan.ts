const BUT_OWN_SLACK = ', other than the wording of a message only our own Slack gets'

export const NEEDS = {
  'cannot-be-undone': 'it deletes, overwrites or changes something that cannot be put back',
  'message-to-people': `it decides what other people are sent or shown${BUT_OWN_SLACK}`,
  'customer-record': 'it changes the record of a real customer or lead',
  'loosens-access': 'it lets somebody or something in, past a check, or see data, that could not before',
  spending: 'it adds a new cost',
  design: `it settles how something looks or reads to the people who use it${BUT_OWN_SLACK}`,
  'only-dan-knows': 'it asks for a fact, a goal or a preference only he has',
  plan: 'it approves the plan of a piece of work before its first change',
  'he-asked': 'he asked in this session to choose this himself, with his own words given as "quote" beside "needs"',
} as const

export type NeedsKind = keyof typeof NEEDS
export const isNeedsKind = (v: unknown): v is NeedsKind => typeof v === 'string' && Object.hasOwn(NEEDS, v)

const INTERVIEW_LASTS_MS = 3 * 60 * 60_000
export const interviewRunning = (started: unknown, lastAnswerAt: unknown, now: number): boolean =>
  started === true && (typeof lastAnswerAt !== 'number' || now - lastAnswerAt < INTERVIEW_LASTS_MS)

const QUOTE_WORDS_MIN = 3

const plainWords = (text: string): string =>
  text
    .toLowerCase()
    .replace(/['\u2018\u2019]/g, '')
    .replace(/[^\p{L}\p{N}]+/gu, ' ')
    .trim()

const quotesHim = (quote: unknown, said: readonly string[]): boolean => {
  const words = typeof quote === 'string' ? plainWords(quote) : ''
  return words.split(' ').length >= QUOTE_WORDS_MIN && said.some(message => ` ${plainWords(message)} `.includes(` ${words} `))
}

const BRANCH_GOES = /\b(?:delet|remov)\w*\s+(?:(?!(?:from|on|for|in|to|off|of)\b)[^\s.?!]+\s+){0,4}branch(?:es)?\b(?!\s+(?:protections?|rules?|rulesets?)\b)|\bbranch(?:es)?\b(?:\s+(?!(?:protections?|rules?|rulesets?)\b)\S+)?\s+(?:is|are|was|were|has|have)\b[^.?!]*[.?!]\s+(?:delete|remove) (?:it|them)\b/i
const TREE_AND_BRANCH_GO = /\b(?:delet|remov)\w*\b[^.?!]*\b(?:worktree|working copy|checkout)(?:\s+of\s+[^\s.?!]+)?\s+and\s+(?:its|the|their)\s+branch(?:es)?\b/i
const WORK_IS_SAFE = /\balready in (?:#\d+|main\b)|\bno work (?:is|would be|gets) lost\b|\bmerged\b|\bshipped\b|\brestor\w+|\bthrowaway\b|\bpull request is closed\b|\bclosed pull request\b/i
const WORK_MAY_BE_LOST = /\bun(?:merged|pushed|committed|saved)\b|\b(?:never|not|no|none|nobody|nothing|nor|neither|cannot|impossible|unable|without|\w+n['\u2019]t)\b[^.?!:;,\n]{0,60}\b(?:merg(?:e|ed|ing)|push(?:ed|ing)?|commit(?:ted|ting)?|ship(?:ped|ping)?|sav(?:e|ed|ing)|restor\w+)\b|\b(?:nowhere else|only copy)\b|\b(?:database|tables?|rows?|supabase|snowflake|neon|planetscale)\b/i
const RAN_OUT = /\btimed out\b|\bran out of time\b|\bdid(?: not|n['\u2019]t) answer (?:with)?in\b/i
const NO_VERDICT = /\bno verdict\b/i
const GUARD = /\b(?:guard|check|hook|gate)s?\b/i
const SENT_AGAIN = /\b(?:send|sent|run|try|make|go)\b[^.?!]*\bagain\b|\bretry\b|\bresend\b/i
const GETS_PAST_GUARD = /\b(?:turn|switch)\w*\b[^.?!]*\boff\b|\b(?:skip|bypass|overrid|disabl|loosen|remov|exempt|allowlist)\w*\b|\bALLOW_\w+|\w_OFF\b|--no-verify\b|\b(?:guard|check|hook|gate)s? off\b|\b(?:without|around|past)\b/i
const STAYS_STRICT = /\b(?:stays?|remains?|is|are)\s+(?:just\s+|exactly\s+)?as strict\b/i
const ONLY_READS = /\b(?:command|query|listing|lookup)\b[\s\S]*\b(?:only reads|changes nothing)\b/i
const SESSION_RUNS = /\brefused\b|\b(?:should|may|can|shall) I (?:run|send)\b/i
const GIVES_ACCESS = /\b(?:giv(?:e|es|ing)|grant\w*|let|lets|letting|allow\w*|shar(?:e|es|ing)|invit\w*|add\w*|open\w*|public\w*)\b/i
const SENDS_IT = /\b(?:sen(?:ds?|t|ding)|post(?:ing)?|publish(?:ing)?|shar(?:e|ing)|email(?:ing)?)\b/i
const THE_DRAFT_ITSELF = /\b(?:an?|the|this|that|these|those|my|our|your|their)\s+(?:\w+\s+)?(?:email|post)\b/gi
const NOTHING_SENT = /\b(?:nothing|not|never|without)\b[^.?!:;,\n]*\b(?:sen(?:ds?|t|ding)|posting|publishing)\b/gi
const SAVES_A_DRAFT = /\bsav(?:e|ing)\b[^.?!]*\bdraft\b/i
const CHOOSES_WORDING = /^\W*which\b/i

const DATABASE = String.raw`(?:(?:the|our|live|production|staging)\s+){0,2}(?:supabase|snowflake)\b`
const NEAR = String.raw`\s+(?:(?!(?:with|from|using|by|as|match\w*|based|depending|relying)\b)[^\s.?!]+\s+){0,4}?`
const ON_STANDING = new RegExp(
  [
    String.raw`\b(?:supabase|snowflake)(?:'s)?\s+(?:sql|statements?|migrations?|quer(?:y|ies)|updates?|inserts?|backfills?)\b`,
    String.raw`\b(?:sql|statements?|migrations?|quer(?:y|ies)|backfills?)${NEAR}(?:to|on|in|into|against|for)\s+${DATABASE}`,
    String.raw`\b(?:updat|insert)\w*${NEAR}(?:in|into|on)\s+${DATABASE}`,
    String.raw`\bbackfill\w*\s+${DATABASE}`,
  ].join('|'),
  'i',
)
const RECORDS = String.raw`(?:values?|accounts?|contacts?|duplicates?|rows?|records?|leads?|customers?|emails?|phones?|numbers?|names?|address(?:es)?)`
const PAST_STANDING = new RegExp(
  [
    String.raw`\b(?:reset|down|rollback|truncat\w*|drop\w*|delet\w*|remov\w*|eras\w*|empt(?:y|ies|ied)|wip(?:e|es|ed|ing)|purg\w*|clear\w*|paus\w*|unpaus\w*|restor\w*)\b`,
    String.raw`\b(?:overwr\w*|blank(?:s|ed|ing)?|redact\w*|anonymi[sz]\w*|(?<!\bnot )null(?:s|ed|ing)?|irreversibl\w*|unrecoverabl\w*|permanent\w*|for good)\b`,
    String.raw`\b(?:cannot|can['\u2019]t|not|never|no way to)\b[^.?!,\n]{0,30}\b(?:put back|undone|undo|reversed?|recover(?:ed)?|kept)\b`,
    String.raw`\b(?:no|without(?: an?| any)?) (?:undo|backups?|cop(?:y|ies))\b`,
    String.raw`\b(?:replac|merg)\w*\b[^.?!]*\b${RECORDS}\b`,
    String.raw`\b${RECORDS}\s+(?:are|is|gets?|(?:will |to )?be|being)\s+(?:merged|replaced)\b`,
    String.raw`\broll\w* back\b|--db-url`,
    String.raw`\b(?:creat\w*|new)\b[^.?!]*\b(?:projects?|branch(?:es)?)\b`,
  ].join('|'),
  'i',
)
const OTHER_SYSTEM = /\b(?:salesforce|regal|hubspot)\b/i

const POSTED = String.raw`(?:alert|message|post|notice|digest|reminder|report)s?|summar(?:y|ies)`
const SLACK_MESSAGE = new RegExp(
  [
    String.raw`\bslack\s+(?:${POSTED}|wording|words)\b`,
    String.raw`\b(?:${POSTED}|word(?:s|ed|ing)|reads?|posted|posting)\b[^.?!\n]{0,40}\b(?:in|to|on)\s+(?:our\s+(?:own\s+)?)?slack\b`,
  ].join('|'),
  'i',
)
const ASKS_WORDING = /\bword(?:s|ed|ing)\b|\breads?\s+(?:right|well|wrong|badly|clearly)\b|\b(?:how|what)\b[^.?!\n]{0,60}\b(?:reads?|says?)\b|\bas drawn\b|\bphras(?:e|ed|ing)\b/i
const READER = String.raw`(?:leads?|vendors?|partners?|lenders?)`
const NOT_ONLY_OUR_SLACK = new RegExp(
  [
    String.raw`\b(?:customers?|clients?|borrowers?|applicants?)\b`,
    String.raw`\b(?:e-?mail\w*|sms|voicemails?|letters?|push notifications?|phone calls?|text messages?|websites?|banners?)\b`,
    String.raw`\b(?:an?|the|this|that|these|those|each|every|its|their|our|her|his|your)\s+(?:\w+\s+)?texts?\b`,
    String.raw`\b${READER}\s+(?:sees?|reads?|receives?|hears?|(?:is|are|was|were|will be|would be)\s+(?:sent|shown|told|texted))\b`,
    String.raw`\b(?:sen[dt]s?|sending|shown|shows?|goes|going|visible)\s+(?:\w+\s+){0,3}?to\s+(?:(?:an?|the|each|every|our|those|these|all|any)\s+)?${READER}\b`,
    String.raw`\b(?:page|screen|panel|window|form|site)\s+(?:says?|shows?|reads?|lists?|displays?)\b`,
    String.raw`\b(?:shows?|shown|appears?|displayed)\s+(?:\w+\s+){0,3}?on\s+(?:the|an?|its|their|every|each)\b`,
    String.raw`\bon\s+(?:the|an?|every|each)\s+(?:\w+\s+){0,3}?screen\b`,
    String.raw`\bshared\s+(?:channel|with)\b|\b(?:slack connect|outside|external\w*|public|another (?:company|workspace|app))\b`,
    String.raw`\b(?:drafts?|dms?|direct messages?)\b`,
    String.raw`\b(?:exceptions?|exempt\w*)\b`,
  ].join('|'),
  'i',
)
const OWN_SLACK_WORDING =
  "The wording of a message only our own Slack gets is yours to choose, and it can be changed again at any time: choose it, run the slack-alerts skill's check_alert.py on the message as the code renders it, and go on. Where any of it reaches a customer, an email, a text, a screen or anybody outside our own Slack, say where it goes and ask again."

export type Checked = { question: string; labels: readonly string[]; whole: string; reason?: string; quote: unknown; said: readonly string[]; recommends: boolean; does?: { text: string; taken: boolean } }

const RISKS: readonly NeedsKind[] = ['cannot-be-undone', 'customer-record', 'loosens-access', 'spending']
export const isRisk = (needs: NeedsKind): boolean => RISKS.includes(needs)

const KINDS_OWN_WORDS = /\bpast a check\b|\b(?:is|are) sent\b/gi
const withReason = (c: Checked, text = c.whole): string => `${(c.reason ?? '').replace(KINDS_OWN_WORDS, '')}\n${text}`

const sentAgainFault = (c: Checked): string | undefined =>
  !GUARD.test(withReason(c)) || !SENT_AGAIN.test(withReason(c)) || GETS_PAST_GUARD.test(withReason(c))
    ? undefined
    : NO_VERDICT.test(withReason(c))
      ? "A call auto mode's check gave no verdict on gets one unchanged resend. Refused again, it stops there: record it and go on with work that does not need it."
      : RAN_OUT.test(withReason(c))
        ? 'A guard that ran out of time let nobody in. Send the same call up to five times in all, waiting for the load to fall between tries.'
        : undefined

const ownSlackWording = (c: Checked): string | undefined => {
  const asked = `${c.reason ?? ''}\n${c.question}`
  return SLACK_MESSAGE.test(asked) && ASKS_WORDING.test(asked) && !NOT_ONLY_OUR_SLACK.test(`${c.reason ?? ''}\n${c.whole}`) ? OWN_SLACK_WORDING : undefined
}

const UNTRUE: Partial<Record<NeedsKind, (c: Checked) => string | undefined>> = {
  'only-dan-knows': c =>
    c.recommends ? 'It recommends an answer, so it is no fact only he has: take that answer.' : ownSlackWording(c),
  design: ownSlackWording,
  'cannot-be-undone': c =>
    (BRANCH_GOES.test(withReason(c)) || TREE_AND_BRANCH_GO.test(withReason(c))) && WORK_IS_SAFE.test(withReason(c)) && !WORK_MAY_BE_LOST.test(withReason(c))
      ? 'GitHub can restore a branch whose work was merged or pushed, so settle that part yourself. Ask on its own about anything else here that cannot be put back, and say so where the branch holds the only copy of its work.'
      : undefined,
  'customer-record': c =>
    ON_STANDING.test(c.whole) && !PAST_STANDING.test(withReason(c)) && !OTHER_SYSTEM.test(withReason(c))
      ? 'He gave a standing answer for Supabase and Snowflake statements and migrations: run it the /db-apply way, which asks him where that answer is missing, and say how many rows it changed.'
      : undefined,
  'loosens-access': c => {
    const act = withReason(c, `${c.question}\n${c.does?.text ?? ''}`)
    if (GETS_PAST_GUARD.test(act)) return sentAgainFault(c)
    if (STAYS_STRICT.test(c.does?.text ?? '')) return 'It leaves the check as strict as it was, so it lets nothing in: do it.'
    if (ONLY_READS.test(act) && SESSION_RUNS.test(act) && !GIVES_ACCESS.test(act)) return 'It only reads, and he is never asked about a read: run it. A guard that still refuses it is final.'
    return sentAgainFault(c)
  },
  'message-to-people': c =>
    SAVES_A_DRAFT.test(c.question) && !CHOOSES_WORDING.test(c.question) && !SENDS_IT.test(withReason(c, [c.question, ...c.labels].join('\n')).replace(NOTHING_SENT, '').replace(THE_DRAFT_ITSELF, ''))
      ? 'Saving a draft sends nothing: save it, and tell him where it is.'
      : ownSlackWording(c),
  plan: c => (/\bplans?\b/i.test(c.question) ? undefined : 'It names no plan he would be approving.'),
  'he-asked': c =>
    quotesHim(c.quote, c.said) ? undefined : `Give his own words as "quote" beside "needs", ${QUOTE_WORDS_MIN} words or more, copied from one message he typed in this session. None there match.`,
}

export const untrueReason = (needs: NeedsKind, c: Checked): string | undefined =>
  isRisk(needs) && c.does?.taken === false ? 'The answer you recommend does not do that, so take it.' : UNTRUE[needs]?.(c)
