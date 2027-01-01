import type { StepsStep } from '../types/index.d.ts'
import { NEEDS_LISTED, isNeedsKind, isRisk, named, needsRead, servedBy, stems, unreadReason, untrueReason, withoutToolWords, type Heard, type NeedsKind, type Served } from './mod-kit/needsdan.ts'
import { namesMore, putPlainly, sameChoice, wordsOf } from './mod-kit/samequestion.ts'

const clicksOf = (step: StepsStep): readonly string[] => (step.clicks === undefined ? [] : typeof step.clicks === 'string' ? [step.clicks] : step.clicks)

const ANSWERED_HERE = /\bthis (?:claude(?: code)? )?(?:session|card|chat|conversation|window)\b|\bmessages to me\b|^(?:in |right )?(?:here|claude(?: code)?|the chat|(?:your|a) reply)\W*$/i
const DONE_ELSEWHERE = /\b(?:dialog|prompt for|permission prompt|pop ?up|another|other|new(?! (?:message|line|reply)\b)|then(?! press (?:return|enter)\b))\b|\bnamed\b/i

const WE = '(?:i|we|(?:the|both|these|those|all) (?:\\w+ ){0,3}(?:agents?|sessions?|builders?))'
const MAY = '(?:may|should|shall|can|could)'
const NOT_A_FACT = '(?! (?:have|get|see|know)\\b)'
const LEAVE_LEADS = [
  `(?:decide|choose|say|tell me|confirm|answer|let me know) (?:whether|if) ${WE} ${MAY}${NOT_A_FACT}`,
  `${MAY} ${WE}${NOT_A_FACT}`,
  '(?:do you )?want me to',
  'would you like me to',
  '(?:is it |are you )?(?:ok|okay|fine|all right|happy) (?:to|for me to|if i|with me)',
  `press done (?:to say|for) yes\\W+${WE} ${MAY}`,
  'give me (?:your |the |a )?(?:ok|okay|yes|permission|leave|go ahead|approval) (?:to|for)',
]
const DECISION_LEADS = [
  '(?:decide|choose|pick) (?:whether|if|which|between|how|what)',
  '(?:say|tell me|answer|let me know|confirm) (?:whether|if) to',
  '(?:say|tell me|let me know) (?:whether|if) (?!you\\b|he\\b)(?:[\\w#]+ ){1,6}?(?:should|may)',
  'say yes (?:to|that)',
]
const startsWith = (leads: readonly string[]): RegExp => new RegExp(`^(?:${leads.join('|')}) `, 'i')
const ASKS_LEAVE = startsWith(LEAVE_LEADS)
const ASKS_DECISION = startsWith(DECISION_LEADS)
const TELLS_A_FACT = /^(?:tell me|say|confirm|check|look|see|test|try|listen|watch|read|press|did|does|do|is|are|was|were|has|have)\b/i
const ABOUT_HIMSELF = /\b(?:your|you(?:['\u2019]re| are| were| have| use))\b/i
const THEN_DOES = /,? then /i

const OFFERS_YES = /\b(?:to say yes|for yes|(?:type|say) yes)\b/i
const OFFERS_NO = /\b(?:to say no|for no|(?:type|say) no)\b/i
const ONLY_REPLIES = /^(?:(?:then )?(?:paste|type|say|answer|reply|tell me|read|look at)\b|press (?:return|enter|done)\b|send (?:it|the message)\b|(?:to|for|if|or) |(?:yes|no)\b)/i
const ACTS =
  'add approve archive attach authorize cancel change click connect copy create delete disable download edit enable fill install log make merge move publish quit remove rename restart run save select set sign start stop submit switch tick toggle turn update upload'.split(' ')
const CHANGES = new RegExp(`^(?:then )?(?:${ACTS.join('|')}|paste the command|press (?!return\\b|enter\\b|done\\b)|send (?!it\\b|the message\\b))\\b`, 'i')

const APPROVES_A_DATABASE_CHANGE = /^(?:i (?:approve|authorize)|approved|yes\b)[\s\S]*\b(?:migrations?|db push)\b/i

const TO_TYPE = /^\s*[/!](?!\s*(?:yes|no|ok|okay|approved?|go ahead)\b)/i
const ways = (title: string): string[] => [title, ...title.split(/(?<=[.!?:;]) /)].map(part => `${part.replace(/^[^\p{L}\p{N}]+/u, '')} `)

export const onlyAsks = (step: StepsStep): boolean => {
  const { url, location = '', value = '' } = step
  const title = step.title.replace(/\s+/g, ' ').trim()
  const clicks = clicksOf(step)
  if (TO_TYPE.test(value) || APPROVES_A_DATABASE_CHANGE.test(value.trim())) return false
  const asksLeave = ways(title).some(part => ASKS_LEAVE.test(part))
  if (DONE_ELSEWHERE.test(location) || (THEN_DOES.test(title) && !(asksLeave && title.endsWith('?')))) return false
  const isHere = ANSWERED_HERE.test(location)
  if (asksLeave) return (isHere || (url !== undefined && location === '')) && !clicks.some(click => CHANGES.test(click))
  if (!isHere || !clicks.every(click => ONLY_REPLIES.test(click))) return false
  if (ways(title).some(part => ASKS_DECISION.test(part))) return !ABOUT_HIMSELF.test(title)
  const offered = [location, ...clicks].join('\n')
  return OFFERS_NO.test(offered) && (OFFERS_YES.test(offered) || /^yes\b/i.test(value)) && !TELLS_A_FACT.test(title)
}

const questionOf = (step: StepsStep): string => [step.title, ...clicksOf(step)].join('\n')
const wholeOf = (step: StepsStep): string => [step.title, ...clicksOf(step), step.value ?? '', step.location ?? ''].join('\n')

const RECOMMENDS = /^\W*(?:yes|ok|okay|approved?|i approve|go ahead)\b/i
const RECOMMENDS_IN_WORDS = /\bI(?:['\u2019]d| would)? recommend\b|\(recommended\)/i

export type Given = { needs?: unknown; quote?: unknown }
export type Judging = { heard: Heard; served: readonly Served[]; toolSaid: readonly string[] }
type Judged = { fault?: string; serves?: Served; spends?: { quote: unknown; whole: string } }

const stepFault = (step: StepsStep, given: Given, { heard, served, toolSaid }: Judging): Judged => {
  const { quote } = given
  const needs = needsRead(given.needs).kind
  if (needs === undefined) return { fault: `${unreadReason(given.needs, 'step')}it does not say why it needs him.` }
  const question = questionOf(step)
  const whole = wholeOf(step)
  const untrue = untrueReason(needs, {
    question,
    labels: [],
    whole,
    quote,
    ...heard,
    served,
    toolSaid,
    recommends: RECOMMENDS.test(step.value ?? '') || RECOMMENDS_IN_WORDS.test(whole),
    ...(isRisk(needs) ? { does: { text: step.value ?? step.title, taken: true } } : {}),
  })
  if (untrue !== undefined) return { fault: `"${needs}" is not true of this step. ${untrue}` }
  return takenOn(step, needs, quote)
}

const sameFields = (one: StepsStep, other: StepsStep): boolean => one.url === other.url && wholeOf(one) === wholeOf(other)
export const passedAs = (step: StepsStep, prior: readonly StepsStep[]): StepsStep | undefined =>
  prior.find(was => was.isAskPassed === true && was.finished === undefined && sameFields(was, step))

const QUOTES: readonly unknown[] = ['he-asked', 'tool-asked']
export const passedOn = ({ needs, quote }: Given): StepsStep['passedOn'] => {
  const { kind } = needsRead(needs)
  return kind !== undefined && QUOTES.includes(kind) && typeof quote === 'string' ? { needs: kind, quote } : undefined
}
const takenOn = (step: StepsStep, kind: NeedsKind | undefined, quote: unknown): Judged => {
  const question = questionOf(step)
  return kind === 'he-asked' ? { serves: servedBy(quote, question) } : kind === 'tool-asked' ? { spends: { quote, whole: wholeOf(step) } } : {}
}

export const askingFault = (steps: readonly StepsStep[], given: readonly Given[], judging: Judging, prior: readonly StepsStep[] = []): string | undefined => {
  const judged: (Judged & { n: number; title: string })[] = []
  for (const [i, step] of steps.entries()) {
    const was = passedAs(step, prior)
    if (was !== undefined) judged.push({ n: i + 1, title: step.title, ...takenOn(step, was.passedOn?.needs, was.passedOn?.quote) })
  }
  for (const [i, step] of steps.entries()) {
    if (step.finished !== undefined || !onlyAsks(step) || passedAs(step, prior) !== undefined) continue
    const taken = judged.flatMap(j => j.serves ?? [])
    const left = judged.reduce((kept, j) => (j.spends === undefined ? kept : withoutToolWords(kept, j.spends.quote, j.spends.whole)), judging.toolSaid)
    judged.push({ n: i + 1, title: step.title, ...stepFault(step, given[i] ?? {}, { ...judging, served: [...judging.served, ...taken], toolSaid: left }) })
  }
  const failed = judged.filter(j => j.fault !== undefined)
  if (failed.length === 0) return undefined
  const others = steps.length - failed.length
  const [it, asks] = failed.length === 1 ? ['it', 'asks'] : ['them', 'each ask']
  return [
    `Nothing was pinned: ${failed.map(j => `step ${j.n} ("${named(j.title)}")`).join(' and ')} only ${asks} Dan for a yes or a decision, and this card is for what he does himself.`,
    ...failed.map(j => `Step ${j.n}: ${j.fault}`),
    `Unless one of the kinds below is true of ${it}, do what you recommend, go on, and list it under "Decided for you" in your reply with how to reverse it. What a guard or a permission check refused stays refused.`,
    ...(others === 0 ? [] : [`Then pin the other ${others === 1 ? 'step' : `${others} steps`} without ${it}.`]),
    `Where ${it === 'it' ? 'it needs' : 'they need'} him, ask with AskUserQuestion, or pin ${it} again with "needs" set to one of ${NEEDS_LISTED}. Pick the kind that is true: never one that only gets the step through. The same question in other words, or as another step, is not a way past this.`,
  ].join('\n')
}

export const withoutKind = (step: StepsStep): StepsStep => {
  if (!isNeedsKind(step.needs) && !(onlyAsks(step) && needsRead(step.needs).kind !== undefined)) return step
  const { needs: _kind, ...rest } = step
  return rest
}

const PUTS_AN_APPROVAL = /^(?:approve|authorize|allow|tell me to|let me)\b/i
const LEADS_IN = startsWith([...LEAVE_LEADS, ...DECISION_LEADS, 'tell me to', 'let me'])
const TO_THE_VERB = new RegExp(`^(?:to|${WE} ${MAY}) `, 'i')
const NAMES_BEFORE_THE_ACT = /(?:whether|if|which|between|how|what) $/i
const ENDS_ON_A_NOUN = /(?:for|with me|yes to) $/i
const NOT_THE_ACT = /^(?:please|just|now|also|then|be|go ahead and|(?:actual|automatic|direct|final|ful|immediate|manual|on|permanent|quick|quiet|real|safe|separate|silent|simp|temporari)ly) /i
const LY_VERB = /^(?:re)?(?:apply|supply|reply|comply|rely|multiply)$/i
const VERBS_WITHIN = new RegExp(`(?<![^ ])(?:to|${WE} ${MAY}|${MAY}) (?:be )?(\\p{L}+)`, 'giu')
const SAYS_NO_ACT = new Set(stems('run start begin continue proceed perform carry try approve authorize allow'))
const SENDS = /^(?:send|run|try|make)\b/i

const actIn = (word: string | undefined): string | undefined => {
  if (word === undefined || (/ly$/i.test(word) && !LY_VERB.test(word))) return undefined
  const [act] = stems(word)
  return act === undefined || SAYS_NO_ACT.has(act) ? undefined : act.replace(/([^aeiou])\1$/, '$1')
}
const askedOf = (text: string): { act?: string; rest: string } => {
  const lead = LEADS_IN.exec(text.trim())?.[0]
  let rest = text.trim().slice(lead?.length ?? 0)
  const isNamedFirst = lead !== undefined && NAMES_BEFORE_THE_ACT.test(lead) && !TO_THE_VERB.test(rest)
  if (isNamedFirst) {
    const acts = [...rest.matchAll(VERBS_WITHIN)].map(found => actIn(found[1]) ?? '?')
    return { rest, ...(acts.length === 0 || acts.includes('?') ? {} : { act: acts.join(' ') }) }
  }
  rest = rest.replace(TO_THE_VERB, '')
  while (NOT_THE_ACT.test(rest)) rest = rest.replace(NOT_THE_ACT, '')
  if (/^(?:retry|resend|rerun)/i.test(rest) || (SENDS.test(rest) && /\bagain\b/i.test(rest))) return { act: 'retry', rest }
  const [word] = /^\p{L}+/u.exec(rest) ?? []
  const isVerb = lead === undefined ? CHANGES.test(rest) : !ENDS_ON_A_NOUN.test(lead) || /ing$/i.test(word ?? '')
  const act = isVerb ? actIn(word) : undefined
  return { rest, ...(act === undefined ? {} : { act }) }
}
const OPPOSITES = [['on', 'off'], ['up', 'down'], ['in', 'out'], ['before', 'after']] as const
const NEGATES = /\b(?:not|no|never|without|except|unless|(?:do|does|is|are|ca|wo|should|must)n['\u2019]?t)\b/i
const isOpposite = (one: string, other: string): boolean => {
  const [a, b] = [one, other].map(text => new Set(wordsOf(text.replace(/\b(?:timed|ran) out\b/gi, ' '))))
  const only = (words: Set<string> | undefined, has: string, lacks: string): boolean => words?.has(has) === true && !words.has(lacks)
  return NEGATES.test(one) !== NEGATES.test(other) || OPPOSITES.some(([x, y]) => (only(a, x, y) && only(b, y, x)) || (only(a, y, x) && only(b, x, y)))
}
const ACT_STEMS = stems([...ACTS, 'deploy drop erase purge reset revert wipe'].join(' '))
const SHARE_ASKED_BY_STEP = 0.8
const asksMore = (question: string, whole: string): boolean => {
  const [asked, there] = [[...stems(question)], stems(whole)]
  const missing = asked.filter(word => !there.has(word))
  return namesMore(question, whole) || missing.some(word => ACT_STEMS.has(word)) || missing.length > (1 - SHARE_ASKED_BY_STEP) * asked.length
}
const isSameAsk = (step: StepsStep, question: string): boolean => {
  const [a, b] = [askedOf(step.title), askedOf(question)]
  if (wordsOf(a.rest).join(' ') === wordsOf(b.rest).join(' ')) return putPlainly(question, step.title, wholeOf(step)) || sameChoice(a.rest, b.rest)
  if (a.act === undefined || a.act !== b.act || isOpposite(a.rest, b.rest) || asksMore(b.rest, wholeOf(step))) return false
  return putPlainly(question, step.title, wholeOf(step)) || sameChoice(a.rest, b.rest)
}

export const asksTheSame = (step: StepsStep, question: string): boolean =>
  step.finished === undefined &&
  (onlyAsks(step) || (ANSWERED_HERE.test(step.location ?? '') && PUTS_AN_APPROVAL.test(step.title))) &&
  isSameAsk(step, question)
