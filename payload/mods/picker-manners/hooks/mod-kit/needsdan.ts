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
  'he-asked': 'he asked, in this session or the one that handed over to it, to choose this himself or to be asked about it, with his own words given as "quote" beside "needs"',
  'tool-asked': 'a tool or a check answered in this session that it will not go on without a person\'s own yes, with its words that say so given as "quote" beside "needs"',
} as const

export type NeedsKind = keyof typeof NEEDS
export const isNeedsKind = (v: unknown): v is NeedsKind => typeof v === 'string' && Object.hasOwn(NEEDS, v)
const KINDS = Object.keys(NEEDS) as NeedsKind[]
export const ROW_NEEDS: readonly NeedsKind[] = KINDS.filter(kind => kind !== 'tool-asked')

const READ_AS: readonly (readonly [words: string, ...kinds: NeedsKind[]])[] = [
  ['anything that cannot be put back', 'cannot-be-undone'],
  ['cannot be put back', 'cannot-be-undone'],
  ['what other people are sent', 'message-to-people'],
  ['sent to others', 'message-to-people'],
  ['messages', 'message-to-people'],
  ['the record of a real customer or lead', 'customer-record'],
  ['letting somebody or something in that could not get in before', 'loosens-access'],
  ['lets something in', 'loosens-access'],
  ['letting something past a check', 'loosens-access'],
  ['access', 'loosens-access'],
  ['new spending', 'spending'],
  ['designs', 'design'],
  ['facts only he has', 'only-dan-knows'],
  ['facts only Dan has', 'only-dan-knows'],
  ['facts', 'only-dan-knows'],
  ['the plan approval above', 'plan'],
  ['plan approval', 'plan'],
  ['anything he asked in this session to choose himself', 'he-asked'],
  ["a step a tool or check will not take without a person's own yes", 'tool-asked'],
  ['asked', 'he-asked', 'tool-asked'],
  ['approval', 'plan', 'tool-asked'],
]

const INTERVIEW_LASTS_MS = 3 * 60 * 60_000
export const interviewRunning = (started: unknown, lastAnswerAt: unknown, now: number): boolean =>
  started === true && (typeof lastAnswerAt !== 'number' || now - lastAnswerAt < INTERVIEW_LASTS_MS)

const QUOTE_WORDS_MIN = 3

export const plainWords = (text: string): string =>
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
const stem = (word: string): string => (word.length > 3 ? word.replace(/(?:ing|ed|es|e|s)$/, '') : word)
export const stems = (text: string): Set<string> => new Set([...substance(text)].map(stem))
const sharedStems = (said: string, text: string): number => {
  const asked = stems(text)
  return [...stems(said)].filter(word => asked.has(word)).length
}

const READS: ReadonlyMap<string, readonly NeedsKind[]> = new Map<string, readonly NeedsKind[]>([
  ...READ_AS.map(([words, ...kinds]) => [plainWords(words), kinds] as const),
  ...KINDS.map(kind => [plainWords(kind), [kind]] as const),
])
const KNOWN_BY = KINDS.map(kind => ({ kind, stems: stems([kind, NEEDS[kind], ...READ_AS.filter(([, ...kinds]) => kinds.length === 1 && kinds[0] === kind).map(([words]) => words)].join(' ')) }))
const TYPO_EDITS_MAX = 2
const TYPO_LENGTH_MIN = 4
const CLOSEST_MAX = 2

const edits = (a: string, b: string): number => {
  let row = Array.from({ length: b.length + 1 }, (_, j) => j)
  for (let i = 1; i <= a.length; i++) {
    const next = [i]
    for (let j = 1; j <= b.length; j++) next.push(Math.min((row[j] as number) + 1, (next[j - 1] as number) + 1, (row[j - 1] as number) + (a[i - 1] === b[j - 1] ? 0 : 1)))
    row = next
  }
  return row[b.length] as number
}

const closestTo = (words: string): NeedsKind[] => {
  const given = [...stems(words)]
  const scored = KNOWN_BY.map(known => ({ kind: known.kind, shared: given.filter(word => known.stems.has(word)).length })).filter(s => s.shared > 0 && s.shared * 2 >= given.length)
  const most = Math.max(0, ...scored.map(s => s.shared))
  const byWords = scored.filter(s => s.shared === most).map(s => s.kind)
  if (byWords.length > 0) return byWords.length <= CLOSEST_MAX ? byWords : []
  if (words.length < TYPO_LENGTH_MIN) return []
  const byTypo = new Set([...READS].flatMap(([known, kinds]) => (kinds.length === 1 && edits(words, known) <= TYPO_EDITS_MAX ? kinds : [])))
  return byTypo.size <= CLOSEST_MAX ? [...byTypo] : []
}

export type NeedsRead = { kind: NeedsKind } | { kind?: undefined; given: string; either: readonly NeedsKind[]; closest: readonly NeedsKind[] }
export const needsRead = (given: unknown): NeedsRead => {
  const words = typeof given === 'string' ? plainWords(given) : ''
  const read = READS.get(words) ?? []
  if (read.length === 1 && read[0] !== undefined) return { kind: read[0] }
  return { given: typeof given === 'string' ? given.trim() : '', either: read, closest: read.length > 0 || words === '' ? [] : closestTo(words) }
}

const NAMED_MAX = 60
export const named = (text: string, longest = NAMED_MAX): string => {
  const line = text.replace(/\s+/g, ' ').trim()
  return line.length > longest ? `${line.slice(0, longest - 3).trimEnd()}...` : line
}
const meant = (kinds: readonly NeedsKind[], joined: string): string => kinds.map(kind => `"${kind}" (${NEEDS[kind]})`).join(joined)
export const NEEDS_LISTED = meant(KINDS, ', ')
export const unreadReason = (needs: unknown, judged: 'question' | 'step'): string => {
  const read = needsRead(needs)
  if (read.kind !== undefined) return ''
  if (read.either.length > 1) return `"${named(read.given)}" could mean ${meant(read.either, ' or ')}, and the guard does not guess. Give the one that is true of this ${judged} by its own name. Until then `
  return read.closest.length === 0 ? '' : `"${named(read.given)}" is no reason the guard knows. The closest ${read.closest.length === 1 ? 'is' : 'are'} ${meant(read.closest, ' and ')}. Until it is given by a name the guard knows, `
}

const WHO = '(?:persons?|people|humans?|someone|somebody|users?|owners?|operators?|reviewers?|approvers?|admins?|administrators?|maintainers?|dan)'
const WHOSE = '(?:persons|humans|someones|somebodys|users|owners|operators|reviewers|approvers|admins|administrators|maintainers|dans|his|her|their)'
const BY_HAND = '(?:own|explicit|manual|human|written)'
const A_YES = '(?:yes|approval|confirmation|consent|permission|sign off|signoff|go ahead|authorization|say so)'
const SAYS_YES = '(?:says? yes|approves?|confirms?|consents?|signs? off|overrides?|authorizes?|agrees?)'
const SAID_YES = '(?:said yes|approved|confirmed|consented|signed off|overridden|authorized|agreed)'
const HAS_TO = '(?:has to|have to|must|needs to|need to|is required to|are required to|will have to)'
const WAITS_ON = '(?:needs?|requires?|required|without|until|unless|awaiting|waiting (?:for|on)|waits (?:for|on)|wait for|pending|only on|only with|only after)'
const few = (most: number): string => `(?:\\w+ ){0,${most}}`
const YES_NEEDED = new RegExp(
  `\\b(?:${[
    `${WHO} ${few(1)}${HAS_TO} ${few(2)}${SAYS_YES}`,
    `only ${few(3)}${WHO} ${few(1)}(?:may|can|could|is allowed to|are allowed to|is able to) ${SAYS_YES}`,
    `${WAITS_ON} ${few(3)}(?:${WHOSE}|${BY_HAND}) ${few(1)}${A_YES}`,
    `${WAITS_ON} ${few(2)}${A_YES} (?:from|of|by) ${few(2)}${WHO}`,
    `(?:until|unless) ${few(2)}${WHO} ${few(1)}(?:${SAYS_YES}|ha(?:s|ve) ${SAID_YES})`,
    `words of ${few(1)}${WHO} who said yes`,
    `${HAS_TO} be ${SAID_YES} by ${few(2)}${WHO}`,
    'approving reviews? (?:is|are) required',
  ].join('|')})\\b`,
  'g',
)
const AROUND = 20
const WINDOW_WORDS_MAX = 70
const WINDOW_LONGEST = 600
const WINDOWS_A_RESULT = 4
const PLACES_READ = 200
const SCANNED_EACH_END = 200_000

const NO = '(?:not|never|no longer|cannot|doesnt|dont|didnt|isnt|arent|wont|neednt)'
const NEGATED_BEFORE = new RegExp(`\\b${NO} (?:(?:currently|actually|really|normally|usually|always|strictly|even|yet) )?$`)
const ASKS_FOR = /^(?:needs?|requires?|required|must|has to|have to|needs to|need to|is required to|are required to)\b/
const NEGATED_WITHIN = new RegExp(`\\b${NO} (?:${HAS_TO}|required to)\\b`)
const saysNoneNeeded = (before: string, says: string): boolean => NEGATED_WITHIN.test(says) || (ASKS_FOR.test(says) && NEGATED_BEFORE.test(before))

const yesNeededAt = (plain: string): { at: number; says: string }[] => {
  const places: { at: number; says: string }[] = []
  for (const found of plain.matchAll(YES_NEEDED)) {
    if (saysNoneNeeded(plain.slice(Math.max(0, found.index - 40), found.index), found[0])) continue
    places.push({ at: found.index, says: found[0] })
    if (places.length === PLACES_READ) break
  }
  return places
}

const OUR_OWN_WORDS = [NEEDS['tool-asked'], ...READ_AS.filter(([, ...kinds]) => kinds.includes('tool-asked')).map(([words]) => words)].flatMap(text => {
  const plain = plainWords(text)
  const [asks] = yesNeededAt(plain)
  if (asks === undefined) return []
  const read = (words: string): string => words.trim().replace(/\bpersons\b/g, 'person ?s')
  const [before, says, after] = [read(plain.slice(0, asks.at)), read(asks.says), read(plain.slice(asks.at + asks.says.length))]
  return [`${before} ${says}(?: ${after})?`, ...(after === '' ? [] : [`${says} ${after}`])]
})
const OURS = new RegExp(`(?<![^ ])(?:${OUR_OWN_WORDS.join('|')})(?![^ ])`, 'g')
const withoutOurs = (plain: string): string => plain.replace(OURS, '/')

const HIM = '(?:me|dan)'
const HIS_OWN = '(?:my|dans)'
const HIS_YES = '(?:yes|ok|okay|approval|confirmation|consent|permission|sign off|signoff|go ahead|say so)'
const HE_SAYS_YES = '(?:says? (?:yes|so|go|ok|okay)|approves?|confirms?|ok|okay|agrees?|signs? off|have approved|have confirmed|have said yes)'
const NOT_ASKED_WITHOUT = `(?:without (?:first )?(?:asking|checking with|confirming with) ${HIM}|(?:without|before|unless you have|unless it has) ${few(2)}${HIS_OWN} ${few(1)}${HIS_YES}|(?:before|unless) (?:i|dan) ${few(1)}${HE_SAYS_YES})`
const TELLS_TO_ASK = new RegExp(
  `\\b(?:${[
    `ask ${HIM}(?! (?:nothing|no questions))`,
    'ask (?:first|before)',
    '(?:stop|wait|pause) (?:and|then) ask(?= (?:first|before|if|whether|which|/)|$)',
    `check ${few(5)}with ${HIM}`,
    `(?:confirm|verify|agree|clear|run|review) ${few(5)}(?:with|by|past) ${HIM}`,
    `(?:stop|wait|hold|pause) ${few(2)}for (?:${HIM}|${HIS_OWN})`,
    `(?:needs?|requires?|get|until|after|only with|only on) ${few(2)}${HIS_OWN} ${few(1)}${HIS_YES}`,
    `until (?:i|dan) ${few(1)}${HE_SAYS_YES}`,
    `(?:dont|do not|never|nothing|nobody|none|not|no|cannot|cant|wont) (?:\\w+ )*?${NOT_ASKED_WITHOUT}`,
  ].join('|')})(?= |$)`,
  'g',
)
const TOLD_NOT_TO = /(?:^| )(?:dont|do not|never|no need|no reason|no point|not|no longer|without|avoid|rather than|instead of|cannot|cant|wont|(?:is|are|does|did|need|should|must|would|could)nt)(?: (?:required|necessary|expected|stop|stopping|wait|waiting|hold|pause|pausing|and|to|then|or|just|ever|even|come|coming|go|going|back|have|having|need|needing|bother|worry|about|always|first|keep|in|for|you))* $/
const SOMEBODY_ELSE_DOES = /(?:^| )(?:i|he|she|we|they|who|people|folks|everyone|everybody|someone|somebody|nobody|customers?|users?|clients?|readers?|friends?|managers?|teammates?|leads?|advisors?|agents?|reviewers?|(?:if|when|did|do|does) you)(?: (?:often|always|sometimes|usually|will|would|might|may|can|could|did|do|have|had|to|still|just|never|also|then))* $/
const CLAUSE_ENDS = /[.,;:!?()\[\]\n\u2013\u2014]+/g
const HEADING_OR_RULE = /^\s*(?:#{1,6} |[-=*_`~]{3,})/
const LIST_ITEM = /^\s*(?:[-*+\u2022>|]|\(?\d{1,3}[.)]) /
const unwrapped = (text: string): string => {
  const lines = text.split(/\r\n?|\n/)
  const follows = (line: string, above: string | undefined): boolean => above !== undefined && ![line, above].some(one => one.trim() === '' || HEADING_OR_RULE.test(one)) && !LIST_ITEM.test(line)
  return lines.map((line, i) => (i === 0 ? '' : follows(line, lines[i - 1]) ? ' ' : '\n') + line).join('')
}
const clausesOf = (text: string): string => unwrapped(text).split(CLAUSE_ENDS).map(plainWords).filter(words => words !== '').join(' / ')

const asksHimAt = (clauses: string): { from: number; to: number }[] =>
  [...clauses.matchAll(TELLS_TO_ASK)].flatMap(found => {
    const before = clauses.slice(clauses.lastIndexOf('/', found.index) + 1, found.index).replace(/^ /, '')
    return TOLD_NOT_TO.test(before) || SOMEBODY_ELSE_DOES.test(before) ? [] : [{ from: found.index, to: found.index + found[0].length }]
  })

const heldAt = (words: string, clauses: string): { from: number; to: number }[] => {
  if (words === '') return []
  const places = clauses.matchAll(new RegExp(`(?<![^ ])${words.split(' ').join(' (?:/ )?')}(?![^ ])`, 'g'))
  return [...places].map(found => ({ from: found.index, to: found.index + found[0].length }))
}

const asksInPasted = (quote: unknown, pasted: readonly string[]): 'asks' | 'held' | 'none' => {
  const words = typeof quote === 'string' ? plainWords(quote) : ''
  if (words.split(' ').length < QUOTE_WORDS_MIN) return 'none'
  const holding = pasted.map(clausesOf).flatMap(clauses => heldAt(words, clauses).map(at => ({ at, clauses })))
  if (holding.length === 0) return 'none'
  return holding.some(({ at, clauses }) => asksHimAt(clauses).some(ask => at.from <= ask.from && ask.to <= at.to)) ? 'asks' : 'held'
}

const SENTENCE_ENDS = /(?<=[.!?])\s+|\n+/
const PIECE_OF_LONG = /[\s\S]{1,1000}(?:\s|$)|[\s\S]{1,1000}/g
export const pastedAsks = (pasted: string): string[] => {
  const sentences = unwrapped(pasted).split(SENTENCE_ENDS).flatMap(sentence => sentence.match(PIECE_OF_LONG) ?? []).map(sentence => sentence.trim()).filter(sentence => sentence !== '')
  const spans: { from: number; to: number }[] = []
  for (const [i, sentence] of sentences.entries()) {
    if (asksHimAt(clausesOf(sentence)).length === 0) continue
    const last = spans.at(-1)
    if (last !== undefined && i - 1 <= last.to) last.to = i + 1
    else spans.push({ from: Math.max(0, i - 1), to: i + 1 })
  }
  return spans.map(({ from, to }) => sentences.slice(from, to + 1).join('\n\n'))
}

const areTexts = (value: unknown): value is string[] => Array.isArray(value) && value.every(text => typeof text === 'string')
export const textsFrom = (kept: unknown): readonly string[] => (Array.isArray(kept) ? kept.filter((text): text is string => typeof text === 'string') : [])

export type Heard = { said: readonly string[]; pasted: readonly string[]; unheard?: string }
export const carriedFrom = (kept: unknown): Heard => {
  if (kept === undefined) return { said: [], pasted: [] }
  const all = (Array.isArray(kept) ? kept : [kept]).map((one): Heard => {
    const { said, pasted, missing } = (typeof one === 'object' && one !== null ? one : {}) as { said?: unknown; pasted?: unknown; missing?: unknown }
    if (areTexts(said) && areTexts(pasted)) return { said, pasted }
    return { said: [], pasted: [], unheard: typeof missing === 'string' && missing.trim() !== '' ? missing : 'what the handoff left of them is damaged' }
  })
  const unheard = [...new Set(all.flatMap(one => one.unheard ?? []))].join('; ')
  return { said: all.flatMap(one => one.said), pasted: all.flatMap(one => one.pasted), ...(unheard === '' ? {} : { unheard }) }
}
export const heardOf = (said: unknown, pasted: unknown, carried: unknown): Heard => {
  const before = carriedFrom(carried)
  return { ...before, said: [...before.said, ...textsFrom(said)], pasted: [...before.pasted, ...textsFrom(pasted)] }
}

const textsIn = (value: unknown): string[] =>
  typeof value === 'string' ? [value] : Array.isArray(value) ? value.flatMap(textsIn) : typeof value === 'object' && value !== null ? Object.entries(value).flatMap(([key, held]) => [key, ...textsIn(held)]) : [String(value)]
export const ownWordsOf = (input: unknown): string => plainWords(textsIn(input).join('\n'))

export const yesNeededIn = (text: string, ...own: readonly string[]): string[] => {
  const scanned = text.length > 2 * SCANNED_EACH_END ? `${text.slice(0, SCANNED_EACH_END)}\n${text.slice(-SCANNED_EACH_END)}` : text
  const plain = withoutOurs(plainWords(scanned))
  const words = plain.split(' ')
  const kept: { from: number; to: number; saysFrom: number; saysTo: number }[] = []
  let [read, wordsBefore] = [0, 0]
  for (const { at, says } of yesNeededAt(plain)) {
    for (; read < at; read++) if (plain[read] === ' ') wordsBefore++
    if (own.some(sent => ` ${sent} `.includes(` ${says} `))) continue
    const [from, to] = [wordsBefore, wordsBefore + says.split(' ').length - 1]
    const last = kept.at(-1)
    if (last !== undefined && to < last.from + WINDOW_WORDS_MAX && from - AROUND <= last.to) {
      last.to = Math.min(Math.max(last.to, to + AROUND), last.from + WINDOW_WORDS_MAX - 1)
      last.saysTo = to
    } else if (kept.length < WINDOWS_A_RESULT) kept.push({ from: Math.max(0, from - AROUND), to: to + AROUND, saysFrom: from, saysTo: to })
  }
  return kept.map(({ from, to, saysFrom, saysTo }) => {
    const [before, says, after] = [words.slice(from, saysFrom), words.slice(saysFrom, saysTo + 1), words.slice(saysTo + 1, to + 1)]
    let size = [...before, ...says, ...after].join(' ').length
    while (size > WINDOW_LONGEST && before.length + after.length > 0) {
      const [first, last] = [before[0]?.length ?? -1, after.at(-1)?.length ?? -1]
      const dropped = first > last || (first === last && before.length >= after.length) ? before.shift() : after.pop()
      size -= (dropped?.length ?? 0) + 1
    }
    return [...before, ...says, ...after].join(' ').slice(0, WINDOW_LONGEST).trim()
  })
}

const heldIn = (toolSaid: readonly string[], quote: unknown): string[] => {
  const words = typeof quote === 'string' ? plainWords(quote) : ''
  return words === '' ? [] : toolSaid.filter(kept => ` ${kept} `.includes(` ${words} `))
}
const TOOL_ABOUT_WORDS_MIN = 4
const aboutIt = (kept: string, whole: string): boolean => sharedStems(kept, whole.replace(NAMED_IN_QUOTES, ' ')) >= TOOL_ABOUT_WORDS_MIN
export const withoutToolWords = (toolSaid: readonly string[], quote: unknown, whole?: string): readonly string[] => {
  const spent = heldIn(toolSaid, quote).find(kept => whole === undefined || aboutIt(kept, whole))
  const at = spent === undefined ? -1 : toolSaid.indexOf(spent)
  return at === -1 ? toolSaid : toolSaid.filter((_, i) => i !== at)
}

export type Served = { quote: string; question: string }
export const servedFrom = (kept: unknown): Served[] =>
  Array.isArray(kept) ? kept.filter((s): s is Served => typeof s === 'object' && s !== null && typeof (s as Served).quote === 'string' && typeof (s as Served).question === 'string') : []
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
const EACH_ONE = /\b(?:each|every\w*|all|any\w*|always|whenever|both|from now on)\b/
const takenBy = (c: Checked): Served | undefined => {
  const now = servedBy(c.quote, c.question)
  return now === undefined || EACH_ONE.test(now.quote) ? undefined : (c.served ?? []).find(s => s.question !== now.question && !EACH_ONE.test(s.quote) && sameQuote(s.quote, now.quote, [...c.said, ...(c.pasted ?? [])]))
}
const QUESTION_SHOWN = 80
const shown = (text: string): string => (text.length > QUESTION_SHOWN ? `${text.slice(0, QUESTION_SHOWN - 3).trimEnd()}...` : text)

const NAMED_IN_QUOTES = /"[^"\n]+"|\u201c[^\u201d\n]+\u201d/g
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

export type Checked = { question: string; labels: readonly string[]; whole: string; reason?: string; quote: unknown; said: readonly string[]; pasted?: readonly string[]; unheard?: string; served?: readonly Served[]; toolSaid?: readonly string[]; recommends: boolean; does?: { text: string; taken: boolean } }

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

const heAskedFault = (c: Checked): string | undefined => {
  const pasted = quotesHim(c.quote, c.said) ? 'asks' : asksInPasted(c.quote, c.pasted ?? [])
  const unheard = c.unheard === undefined ? '' : ` What he typed in the session that handed over to this one could not be read (${c.unheard}), so only the words of this session were judged.`
  if (pasted === 'none')
    return `Give his own words as "quote" beside "needs", ${QUOTE_WORDS_MIN} words or more, copied from one message he typed in this session or in the one that handed over to it, or from text he pasted that itself tells you to ask him. None there match.${unheard}`
  if (pasted === 'held') return `The words given as "quote" are from text he pasted, and they do not themselves tell you to ask him, check with him or stop for him. Quote the words that do, or words he typed.${unheard}`
  if (sharedWords(String(c.quote), c.whole.replace(NAMED_IN_QUOTES, ' ')) < ABOUT_WORDS_MIN)
    return `His words given as "quote" are not about this choice: they share fewer than ${ABOUT_WORDS_MIN} words that are not common ones with the question and its answers. Quote the words where he asked to choose this himself.`
  const taken = takenBy(c)
  return taken === undefined ? undefined : `One quote serves one question, and his words given as "quote" are taken by another one ("${shown(taken.question)}"). Quote the words where he asked to choose this one himself, or, where he asked to choose each one, the words that say so.`
}

const toolAskedFault = (c: Checked): string | undefined => {
  const words = typeof c.quote === 'string' ? plainWords(c.quote) : ''
  if (words.split(' ').length < QUOTE_WORDS_MIN) return `Give the words of the tool or check as "quote" beside "needs", ${QUOTE_WORDS_MIN} words or more, copied from what it returned in this session: the ones that say a person's yes is needed.`
  if (yesNeededAt(words).length === 0) return `The words given as "quote" do not say that a person's yes is needed. Quote the ones that do: who has to say yes, and that the step is not taken without it.`
  const held = heldIn(c.toolSaid ?? [], c.quote)
  if (held.length === 0)
    return "No tool or check returned those words in this session, or a question he answered has used them up: one answer of a tool serves one question. Words from your own call, a file you read, an agent's report or your own question are no proof."
  return held.some(kept => aboutIt(kept, c.whole))
    ? undefined
    : `The words given as "quote" are not about this choice: what the tool said around them shares fewer than ${TOOL_ABOUT_WORDS_MIN} words that are not common ones with the question and its answers. Ask only about the step that tool or check would not take.`
}

const UNTRUE: Partial<Record<NeedsKind, (c: Checked) => string | undefined>> = {
  'only-dan-knows': c =>
    c.recommends ? 'It recommends an answer, so it is no fact only he has: take that answer.' : undefined,
  'cannot-be-undone': branchFault,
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
  'tool-asked': toolAskedFault,
}

export const untrueReason = (needs: NeedsKind, c: Checked): string | undefined =>
  isRisk(needs) && c.does?.taken === false ? 'The answer you recommend does not do that, so take it.' : UNTRUE[needs]?.(c)
