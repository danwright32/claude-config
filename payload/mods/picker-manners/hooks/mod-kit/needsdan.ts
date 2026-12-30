const BUT_OWN_SLACK = ', other than the wording of a message code posts only to our own Slack'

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

const ABOUT_WORDS_MIN = 2
const COMMON = new Set(
  'a about after again all also am an and any anything are as ask asked asking at be because been before being but by can cant could dan did didnt do does doesnt doing done dont for from get give go going good had has have he her here him his how i id if ill im in instead into is isnt it its ive just know let lets like make may me more my need needs no not now of off ok on one only or other our out over please put really right say see set she should so some something sure take than that thats the their them then there these they thing things this those to too up us use very want was way we were what whats when where which who why will with wont work would yes you your youre'.split(' '),
)
const substance = (text: string): Set<string> => new Set(plainWords(text).split(' ').filter(word => word.length > 1 && !COMMON.has(word)))
const sharedWords = (quote: string, text: string): number => {
  const asked = substance(text)
  return [...substance(quote)].filter(word => asked.has(word)).length
}

export type Served = { quote: string; question: string }
export const servedBy = (quote: unknown, question: string): Served | undefined => (typeof quote === 'string' ? { quote: plainWords(quote), question: plainWords(question) } : undefined)

const startsOf = (run: readonly string[], message: readonly string[]): number[] =>
  message.flatMap((_, at) => (run.every((word, i) => message[at + i] === word) ? [at] : []))
const sameQuote = (a: string, b: string, said: readonly string[]): boolean => {
  if (` ${a} `.includes(` ${b} `) || ` ${b} `.includes(` ${a} `)) return true
  const [one, other] = [a.split(' '), b.split(' ')]
  return said.some(message => {
    const words = plainWords(message).split(' ')
    return startsOf(one, words).some(i => startsOf(other, words).some(j => i < j + other.length && j < i + one.length))
  })
}
const takenBy = (c: Checked): Served | undefined => {
  const now = servedBy(c.quote, c.question)
  return now === undefined ? undefined : (c.served ?? []).find(s => s.question !== now.question && sameQuote(s.quote, now.quote, c.said))
}
const QUESTION_SHOWN = 80
const shown = (text: string): string => (text.length > QUESTION_SHOWN ? `${text.slice(0, QUESTION_SHOWN - 3).trimEnd()}...` : text)

const UNSURE = String.raw`if|unless|until|when|whether|while|once|after|before|provided|should|might|may|could|usually|normally|often|sometimes|probably|likely|hopefully|expect\w*|suppos\w*|assum\w*|believ\w*|think|hop(?:e|es|ed|ing)|mode|first|firstly|initially`
const NOT_SAID = String.raw`${UNSURE}|not|never|hardly|barely|nothing|none|no|neither|nor|few|\w+n['\u2019]t`
const earlierInSentence = (words: string): string => String.raw`(?<!\b(?:${words})\b[^.?!\n]*)`
const DONE = String.raw`(?:called|dialed|sent|texted|emailed|messaged|posted|notified|contacted|charged|billed|saved|stored|written|changed|deleted|removed|touched|published|queued|(?:switched|turned) on)`
const TO_ANYONE = String.raw`(?:\s+(?:at all|to (?:anyone|anybody)|anywhere))?`
const CLAUSE_ENDS = String.raw`(?=\s*(?:[.?!;,)\n]|$))`
const NOTHING_HAPPENS = [
  String.raw`\b(?:no one|nobody|nothing|none of (?:it|them))\s+(?:is|are|gets|will be|would be)\s+(?:(?:ever|actually|really)\s+)?${DONE}(?:(?:\s*,\s*|\s+(?:or|and|nor)\s+)${DONE})*`,
  String.raw`\b(?:sends|calls|posts|saves|changes|deletes|writes|charges|stores|touches|contacts|notifies|emails|texts)\s+(?:nothing|no one|nobody)`,
  String.raw`\b(?:they|these|those|we|runs|tests|steps|and|both|all)\s+(?:send|call|post|save|change|delete|write|charge|store|touch|contact|notify|email|text)\s+(?:nothing|no one|nobody)`,
].join('|')
const GOES_BACK = [
  String.raw`\bcan\s+(?:(?:all|each|both|always|easily|still|simply|later)\s+)?be\s+(?:undone|put back|restored|reverted|reversed|rolled back|brought back|(?:switched|turned|set|changed|moved) back)\b(?!\s+(?:only|unless|if|until|except|but|by hand|manually|partly|in part)\b)`,
  String.raw`\b(?:brings|puts|switches|turns|rolls|sets|changes|moves)\s+(?:it|them|that|this|each|both)\s+(?:(?:all|straight|right)\s+)?back\b`,
  String.raw`\b(?:is|are|stays?|remains?)\s+(?:(?:fully|easily|completely)\s+)?reversible\b`,
].join('|')
const SAYS_HARMLESS = new RegExp(`${earlierInSentence(UNSURE)}(?:${NOTHING_HAPPENS})${TO_ANYONE}${CLAUSE_ENDS}|${earlierInSentence(NOT_SAID)}(?:${GOES_BACK})`, 'gi')
const NAMED_IN_QUOTES = /"[^"\n]{1,120}"|\u201c[^\u201d\n]{1,120}\u201d/g
const PLAIN_REQUEST = /\bsen(?:ds?|t|ding)\s+(?:(?:an?|one|the|its|this|that|single|real|test|plain|empty|get|head|https?|\d+)\s+){0,4}requests?\b/gi
const REAL_ACT = new RegExp(
  [
    String.raw`\b(?:calls?|called|calling|dial\w*|phon(?:e|es|ed|ing)|voicemails?|texts?|texted|texting|sms|whatsapp|emails?|emailed|emailing|messag\w+|posts?|posted|posting|publish\w*|announc\w*|broadcast\w*|notif\w*|alerts?|invit\w*|mail(?:s|ed|ing|er|ers)?|sen(?:d|ds|t|ding|der|ders)|deliver\w*|forward(?:s|ed|ing)?|repl(?:y|ies|ied|ying)|dms?|pings?|pinged)\b`,
    String.raw`\b(?:leads?|customers?|clients?|people|persons?|prospects?|members?|users?|advisors?|agents?|teammates?|vendors?|partners?|recipients?|subscribers?|patients?|contacts?|borrowers?|applicants?|buyers?|sellers?|guests?|staff|employees?|managers?|everyone|everybody|anyone|anybody|someone|somebody)\b`,
    String.raw`\breal\s+(?!(?:tests?|requests?|runs?|starts?|time|check)\b)\w+`,
    String.raw`\b(?:charg\w*|pay(?:s|ing|ments?|outs?)?|paid|bill(?:s|ed|ing)?|invoic\w*|refund\w*|spend\w*|spent|costs?|purchas\w*|buys?|buying|bought|subscri\w*|fees?|credits?)\b|\$\s?\d`,
    String.raw`\b(?:delet\w*|remov\w*|drop(?:s|ped|ping)?|eras\w*|wip(?:e|es|ed|ing)|purg\w*|truncat\w*|overwr\w*|destroy\w*|clear(?:s|ed|ing)?|revok\w*|rotat\w*|reset\w*|uninstall\w*|terminat\w*|kill\w*|discard\w*|expir\w*|cancel\w*|replac\w*|archiv\w*)\b`,
    String.raw`\b(?:databases?|tables?|rows?|records?|columns?|migrations?|backups?|secrets?|tokens?|passwords?|credentials?|recordings?|supabase|snowflake|salesforce)\b`,
    String.raw`\b(?:submit\w*|sign(?:s|ed|ing)?|accept\w*|agree\w*|transfer\w*|wir(?:e|es|ed|ing)|withdraw\w*|deposit\w*|order(?:s|ed|ing)?|book(?:s|ed|ing)?|releas\w*|force[- ]?push\w*|rewrit\w*|clos(?:e|es|ed|ing)|shut(?:s|ting)? down|disabl\w*|suspend\w*|unsubscrib\w*|grant\w*|shar(?:e|es|ed|ing)|expos\w*)\b`,
  ].join('|'),
  'i',
)
const NO_WAY_BACK = /\b(?:cannot|can['\u2019]?t|can not|not|never|no way to|won['\u2019]?t|nobody can|impossible to)\b[^.?!\n]{0,40}\b(?:put back|undone|undo|revers\w*|recover\w*|restor\w*|taken back|unsent|recalled|brought back|rolled back|reverted)\b|\b(?:irreversibl\w*|unrecoverabl\w*|permanent\w*|for good|forever|for ever|no undo|no backups?|only copy|nowhere else|final)\b/i
const SEVERAL_STEPS = /(?:^|\s)\d{1,2}[.)]\s+\S|\b(?:first|firstly|then|afterwards?|after that|next|later|followed by|secondly?|third|step (?:\d|one|two|three)|phase \d|stage \d|as well as|and also)\b/im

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

export type Checked = { question: string; labels: readonly string[]; whole: string; reason?: string; quote: unknown; said: readonly string[]; served?: readonly Served[]; recommends: boolean; does?: { text: string; taken: boolean } }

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

const branchFault = (c: Checked): string | undefined =>
  (BRANCH_GOES.test(withReason(c)) || TREE_AND_BRANCH_GO.test(withReason(c))) && WORK_IS_SAFE.test(withReason(c)) && !WORK_MAY_BE_LOST.test(withReason(c))
    ? 'GitHub can restore a branch whose work was merged or pushed, so settle that part yourself. Ask on its own about anything else here that cannot be put back, and say so where the branch holds the only copy of its work.'
    : undefined

const harmlessFault = (c: Checked): string | undefined => {
  const says = `${c.question}\n${c.does?.text ?? ''}`.replace(NAMED_IN_QUOTES, ' ')
  const stated = says.match(SAYS_HARMLESS)?.[0]
  if (stated === undefined) return undefined
  const asked = c.whole.replace(NAMED_IN_QUOTES, ' ').replace(SAYS_HARMLESS, ' ')
  const named = withReason(c, c.whole).replace(NAMED_IN_QUOTES, ' ').replace(SAYS_HARMLESS, ' ').replace(PLAIN_REQUEST, ' ')
  return REAL_ACT.test(named) || NO_WAY_BACK.test(asked) || SEVERAL_STEPS.test(asked)
    ? undefined
    : `The question itself says "${stated.trim()}", and names no call, message, charge, delete or other act that cannot be put back. Do what those words are true of. Anything else here that cannot be put back is still his: ask about it on its own, in words that name it.`
}

const heAskedFault = (c: Checked): string | undefined => {
  if (!quotesHim(c.quote, c.said)) return `Give his own words as "quote" beside "needs", ${QUOTE_WORDS_MIN} words or more, copied from one message he typed in this session. None there match.`
  if (sharedWords(String(c.quote), c.whole.replace(NAMED_IN_QUOTES, ' ')) < ABOUT_WORDS_MIN)
    return `His words given as "quote" are not about this choice: they share fewer than ${ABOUT_WORDS_MIN} words that are not common ones with the question and its answers. Quote the words where he asked to choose this himself.`
  const taken = takenBy(c)
  return taken === undefined ? undefined : `One quote serves one question, and his words given as "quote" are taken by another one ("${shown(taken.question)}"). Quote the words where he asked to choose this one himself.`
}

const UNTRUE: Partial<Record<NeedsKind, (c: Checked) => string | undefined>> = {
  'only-dan-knows': c =>
    c.recommends ? 'It recommends an answer, so it is no fact only he has: take that answer.' : undefined,
  'cannot-be-undone': c => branchFault(c) ?? harmlessFault(c),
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
      : undefined,
  plan: c => (/\bplans?\b/i.test(c.question) ? undefined : 'It names no plan he would be approving.'),
  'he-asked': heAskedFault,
}

export const untrueReason = (needs: NeedsKind, c: Checked): string | undefined =>
  isRisk(needs) && c.does?.taken === false ? 'The answer you recommend does not do that, so take it.' : UNTRUE[needs]?.(c)
