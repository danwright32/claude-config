export const NEEDS = {
  'cannot-be-undone': 'it deletes, overwrites or changes something that cannot be put back',
  'message-to-people': 'it decides what other people are sent or shown',
  'customer-record': 'it changes the record of a real customer or lead',
  'loosens-access': 'it lets somebody or something in, past a check, or see data, that could not before',
  spending: 'it adds a new cost',
  design: 'it settles how something looks or reads to the people who use it',
  'only-dan-knows': 'it asks for a fact, a goal or a preference only he has',
  plan: 'it approves the plan of a piece of work before its first change',
  'he-asked': 'he asked in this session to choose this himself, with his own words in metadata "quote"',
} as const

export type NeedsKind = keyof typeof NEEDS
export const isNeedsKind = (v: unknown): v is NeedsKind => typeof v === 'string' && Object.hasOwn(NEEDS, v)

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

const BRANCH_GOES = /\b(?:delet|remov)\w*\s+(?:\S+\s+){0,4}branch(?:es)?\b|\bbranch(?:es)?\b[^.?!]*[.?!]\s+(?:delete|remove) (?:it|them)\b/i
const BRANCH_IS_ONLY_COPY = /\bunmerged\b|\bnot merged\b|\bnowhere else\b|\bonly copy\b|\b(?:never|not) pushed\b|\bdatabase\b/i
const RAN_OUT = /\btimed out\b|\bran out of time\b/i
const NO_VERDICT = /\bno verdict\b/i
const GUARD = /\b(?:guard|check|hook|gate)s?\b/i
const SENT_AGAIN = /\bagain\b|\bretry\b|\bresend\b/i

/** What a reason is checked against: the question alone, the answers offered, all of its words together, and what Dan typed in the session. */
export type Checked = { question: string; labels: readonly string[]; whole: string; quote: unknown; said: readonly string[] }

const UNTRUE: Partial<Record<NeedsKind, (c: Checked) => string | undefined>> = {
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
    !GUARD.test(c.whole) || !SENT_AGAIN.test(c.whole)
      ? undefined
      : NO_VERDICT.test(c.whole)
        ? "A call auto mode's check gave no verdict on gets one unchanged resend. Refused again, it stops there: record it and go on with work that does not need it."
        : RAN_OUT.test(c.whole)
          ? 'A guard that ran out of time let nobody in. Send the same call up to five times in all, waiting for the load to fall between tries.'
          : undefined,
  'message-to-people': c => (/\bsav(?:e|ing)\b[^.?!]*\bdraft\b/i.test(c.question) ? 'Saving a draft sends nothing: save it, and tell him where it is.' : undefined),
  plan: c => (/\bplans?\b/i.test(c.question) ? undefined : 'It names no plan he would be approving.'),
  'he-asked': c =>
    quotesHim(c.quote, c.said) ? undefined : `Put his own words in metadata "quote", ${QUOTE_WORDS_MIN} words or more, copied from one message he typed in this session. None there match.`,
}

export const untrueReason = (needs: NeedsKind, c: Checked): string | undefined => UNTRUE[needs]?.(c)
