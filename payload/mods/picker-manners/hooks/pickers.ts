// Picker manners' pure parts (#615): what is refused before Claude Code's own dialog asks
// (docs/mods-design.md, "Picker manners (#615)").
import { bareIssuesIn, issueRefsIn } from './mod-kit/openquestions.ts'
import { guardAsks, guardIgnores } from './mod-kit/designquestions.ts'
import { biggerOwed } from './mod-kit/biggerisbetter.ts'
import { NEEDS, isNeedsKind, isRisk, needsRead, ownWordsOf, pastedAsks, servedBy, textsFrom, untrueReason, withoutToolWords, yesNeededIn, type NeedsKind, type Served } from './mod-kit/needsdan.ts'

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
  'design-rounds-slack',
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

const PASTED = /<pasted_content\b[^>]*>([\s\S]*?)<\/pasted_content\b[^>]*>/g
export const withoutPasted = (text: string): string => text.replace(PASTED, '\n').trim()

export const withSaid = (said: readonly string[], text: string): readonly string[] => {
  const his = withoutPasted(text).slice(0, SAID_LONGEST)
  return his === '' ? said : [...said, his].slice(-SAID_KEPT)
}

const PASTED_KEPT = 100
export const withPasted = (kept: readonly string[], text: string): readonly string[] => {
  const more = [...text.matchAll(PASTED)].flatMap(found => pastedAsks(found[1] ?? ''))
  return more.length === 0 ? kept : [...kept, ...more].slice(-PASTED_KEPT)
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

const UNDER_ANOTHER_KIND =
  'Where he never asked, and another kind is true of it, ask it under that kind with that kind\'s own reason. Where none is, take the answer you recommend and list it under "Decided for you" in your reply, with how to reverse it.'
const SETTLE_IT = 'List what you settle under "Decided for you" in your reply, with how to reverse it. Asking the same thing under another kind, or with the recommendation left off, is not a way past this.'
const NAMED_MAX = 60
const named = (asked: string): string => {
  const line = asked.replace(/\s+/g, ' ').trim()
  return line.length > NAMED_MAX ? `${line.slice(0, NAMED_MAX - 3).trimEnd()}...` : line
}
const listed = (items: readonly string[]): string => (items.length <= 1 ? items.join('') : `${items.slice(0, -1).join(', ')} and ${items.at(-1)}`)

const NO_TOOL_ASKED =
  'Where another kind is true of it, ask it under that kind with that kind\'s own reason. Where none is, take the answer you recommend and list it under "Decided for you" in your reply, with how to reverse it.'
const meant = (kinds: readonly NeedsKind[], joined: string): string => kinds.map(kind => `"${kind}" (${NEEDS[kind]})`).join(joined)

const notRead = (needs: unknown): string => {
  const read = needsRead(needs)
  if (read.kind !== undefined) return ''
  if (read.either.length > 1) return `"${named(read.given)}" could mean ${meant(read.either, ' or ')}, and the guard does not guess. Give the one that is true of this question by its own name. Until then `
  return read.closest.length === 0 ? '' : `"${named(read.given)}" is no reason the guard knows. The closest ${read.closest.length === 1 ? 'is' : 'are'} ${meant(read.closest, ' and ')}. Until it is given by a name the guard knows, `
}

export const wholeOf = (one: unknown): { asked: string; whole: string } => {
  const asked = withoutNeeds(String((one as { question?: unknown } | undefined)?.question ?? ''))
  return { asked, whole: [asked, ...optionsOf(one).flatMap(o => [o.label, o.description])].join('\n') }
}

type Beyond = { pasted?: readonly string[]; unheard?: string }
type Judged = { asked: string; fault?: string; serves?: Served; spends?: { quote: unknown; whole: string } }

const questionFault = (one: unknown, metadata: { needs?: unknown; quote?: unknown; does?: unknown }, said: readonly string[], served: readonly Served[], toolSaid: readonly string[], more: Beyond): Judged => {
  const { quote, does } = metadata
  const needs = needsRead(metadata.needs).kind
  const question = String((one as { question?: unknown } | undefined)?.question ?? '')
  const reason = REASON_SENTENCE.exec(question)?.[1]?.trim() ?? ''
  const { asked, whole } = wholeOf(one)
  if (needs !== undefined && reason.split(/\s+/).length >= NEEDS_WORDS_MIN) {
    const options = optionsOf(one)
    if (!asked) return { asked: question, fault: 'the whole question is on its "Needs you:" line. Keep only the reason there, and put the question itself outside that sentence.' }
    const marked = options.some(isRecommended)
    const doer = bareLabel(does) === '' ? undefined : options.find(o => bareLabel(o.label) === bareLabel(does))
    const untrue = untrueReason(needs, {
      recommends: marked || RECOMMENDS_IN_WORDS.test(asked),
      ...(doer === undefined ? {} : { does: { text: `${doer.label}\n${doer.description}`, taken: !marked || isRecommended(doer) } }),
      question: asked,
      labels: options.map(o => o.label), whole, reason, quote, said, served, toolSaid, ...more,
    })
    if (untrue === undefined && isRisk(needs) && doer === undefined)
      return { asked, fault: `"${needs}" needs the answer that does it, given as "does" beside "needs", its label word for word. Where the answer you recommend does not do it, take that answer and list it under "Decided for you" in your reply.` }
    if (untrue === undefined) return { asked, ...(needs === 'he-asked' ? { serves: servedBy(quote, asked) } : {}), ...(needs === 'tool-asked' ? { spends: { quote, whole } } : {}) }
    return { asked, fault: `"${needs}" is not true of this question. ${untrue} ${needs === 'he-asked' ? UNDER_ANOTHER_KIND : needs === 'tool-asked' ? NO_TOOL_ASKED : SETTLE_IT}` }
  }
  const kinds = Object.entries(NEEDS).map(([kind, means]) => `"${kind}" (${means})`)
  return {
    asked: asked || question,
    fault:
      `${notRead(metadata.needs)}this question does not say why it needs Dan. Unless it is one of the kinds below, take the one you recommend, go on, and list it under "Decided for you" in your reply with how to reverse it. ` +
      `Where it needs him, ask again with metadata "needs" set to one of ${kinds.join(', ')}, with "does" beside it naming the answer that does it where the kind is a risk (${Object.keys(NEEDS).filter(k => isNeedsKind(k) && isRisk(k)).join(', ')}), and with a line of its own in the question that starts "Needs you: " and says why in ${NEEDS_WORDS_MIN} words or more. Pick the kind that is true: never one that only gets the question through.`,
  }
}

const judgedEach = (questions: readonly unknown[], metadata: unknown, said: readonly string[], served: readonly Served[], toolSaid: readonly string[], more: Beyond): Judged[] => {
  const given = (typeof metadata === 'object' && metadata !== null ? metadata : {}) as { source?: unknown; needs?: unknown; quote?: unknown; does?: unknown }
  if (typeof given.source === 'string' && wordedElsewhere(given.source)) return []
  const judged: Judged[] = []
  for (const one of questions.length ? questions : [undefined]) {
    const taken = judged.flatMap(j => (j.serves === undefined ? [] : [j.serves]))
    const left = judged.reduce((kept, j) => (j.spends === undefined ? kept : withoutToolWords(kept, j.spends.quote, j.spends.whole)), toolSaid)
    judged.push(questionFault(one, given, said, [...served, ...taken], left, more))
  }
  return judged
}

export const eachFault = (questions: readonly unknown[], metadata: unknown, said: readonly string[] = [], served: readonly Served[] = [], toolSaid: readonly string[] = [], more: Beyond = {}): string | undefined => {
  const judged = judgedEach(questions, metadata, said, served, toolSaid, more)
  const failed = judged.flatMap((j, i) => (j.fault === undefined ? [] : [{ n: i + 1, asked: j.asked, fault: j.fault }]))
  if (failed.length === 0) return undefined
  const faults = [...new Set(failed.map(f => f.fault))]
  const lines = faults.map(fault => {
    const these = failed.filter(f => f.fault === fault)
    return `${these.length === 1 ? 'Question' : 'Questions'} ${listed(these.map(f => `${f.n} ("${named(f.asked)}")`))}: ${fault}`
  })
  const passed = judged.length - failed.length
  const count = passed === 0 ? `None of the ${judged.length} questions here is one to ask as written.` : `Of the ${judged.length} questions here, ${failed.length} ${failed.length === 1 ? 'is' : 'are'} not to be asked as written, and the other ${passed === 1 ? 'one' : passed} passed this check.`
  return `${count}\n${lines.join('\n')}`
}

export const needsFault = (questions: readonly unknown[], metadata: unknown, said: readonly string[] = [], served: readonly Served[] = [], toolSaid: readonly string[] = [], more: Beyond = {}): string | undefined => {
  if (questions.length > 1) {
    const faults = eachFault(questions, metadata, said, served, toolSaid, more)
    return faults === undefined ? undefined : `Nothing was asked. ${faults}`
  }
  const fault = judgedEach(questions, metadata, said, served, toolSaid, more)[0]?.fault
  return fault === undefined ? undefined : `Nothing was asked: ${fault}`
}

const SERVED_KEPT = 100

export const servedFrom = (kept: unknown): Served[] =>
  Array.isArray(kept) ? kept.filter((s): s is Served => typeof s === 'object' && s !== null && typeof (s as Served).quote === 'string' && typeof (s as Served).question === 'string') : []

export const choseOf = (questions: readonly unknown[], result: unknown, askedAs: readonly unknown[] = questions): unknown[] => {
  const { answers, afkTimeoutMs } = (typeof result === 'object' && result !== null ? result : {}) as { answers?: Record<string, unknown>; afkTimeoutMs?: unknown }
  if (afkTimeoutMs !== undefined) return []
  return questions.filter((one, i) => {
    const labels = optionsOf(one).map(o => o.label).filter(label => label !== '')
    const given = answers?.[String((askedAs[i] as { question?: unknown } | undefined)?.question ?? '')]
    return (Array.isArray(given) ? given : [given]).some(answer => typeof answer === 'string' && labels.some(label => ((one as { multiSelect?: unknown }).multiSelect === true ? `, ${answer}, `.includes(`, ${label}, `) : answer === label)))
  })
}

const choseUnder = (kind: NeedsKind, questions: readonly unknown[], metadata: unknown, result: unknown, askedAs: readonly unknown[]): { one: unknown; quote: unknown }[] => {
  const { needs, quote } = (typeof metadata === 'object' && metadata !== null ? metadata : {}) as { needs?: unknown; quote?: unknown }
  return needsRead(needs).kind === kind ? choseOf(questions, result, askedAs).map(one => ({ one, quote })) : []
}

export const quoteServed = (questions: readonly unknown[], metadata: unknown, result: unknown, askedAs: readonly unknown[] = questions): Served[] =>
  choseUnder('he-asked', questions, metadata, result, askedAs).flatMap(({ one, quote }) => {
    const serves = servedBy(quote, wholeOf(one).asked)
    return serves === undefined ? [] : [serves]
  })

export const toolWordsSpent = (toolSaid: readonly string[], questions: readonly unknown[], metadata: unknown, result: unknown, askedAs: readonly unknown[] = questions): readonly string[] =>
  choseUnder('tool-asked', questions, metadata, result, askedAs).reduce((kept, { one, quote }) => withoutToolWords(kept, quote, wholeOf(one).whole), toolSaid)

const READS_ONLY = new Set(['Read', 'Grep', 'Glob', 'LS', 'NotebookRead', 'WebFetch', 'WebSearch', 'ToolSearch', 'Skill', 'Agent', 'Task', 'SendMessage', 'AskUserQuestion', 'TodoWrite', 'TaskOutput', 'TaskGet', 'TaskList', 'BashOutput', 'ReadMcpResourceTool', 'ReadMcpResourceDirTool', 'ListMcpResourcesTool', 'ReadNotifications', 'ListAgents'])
const READ_VERBS = new Set(['get', 'list', 'fetch', 'read', 'search', 'find', 'lookup', 'describe', 'query', 'view', 'download'])
const CHANGE_VERBS = new Set(
  'create update upsert insert add delete remove set reset send write edit save run execute invoke upload share publish deploy apply merge cancel pause claim rotate replace archive move rename assign post put patch restore trash purge clear close start stop approve reject import register grant revoke enable disable submit trigger mark drop copy invite resolve'.split(' '),
)
const JOINS = new Set(['and', 'or', 'then'])
const onlyReads = (tool: string): boolean => {
  if (READS_ONLY.has(tool)) return true
  if (!tool.startsWith('mcp__')) return false
  const said = (tool.split('__').at(-1) ?? '').replace(/([a-z\d])([A-Z])/g, '$1 $2').toLowerCase().split(/[^a-z\d]+/).filter(Boolean)
  const verb = said.find(word => READ_VERBS.has(word) || CHANGE_VERBS.has(word))
  return verb !== undefined && READ_VERBS.has(verb) && !said.some((word, at) => CHANGE_VERBS.has(word) && JOINS.has(said[at - 1] ?? ''))
}
const OWN_WORDS_LONGEST = 20_000
const OWN_CALLS_WAITING = 200
const TOOL_SAID_KEPT = 40
const PRINTS = new Set(
  'cat head tail sed grep egrep fgrep rg awk less more bat jq cut sort uniq wc tr nl tac strings echo printf ls find diff cmp column fold fmt date uptime ps sysctl lsof pwd which whoami du df stat file basename dirname env printenv uname hostname id seq'.split(' '),
)
const SHELL_WORDS = new Set(
  'cd pushd popd dirs for do done if then else elif fi while until case esac [ [[ test true false : sleep export set unset shopt setopt unsetopt read exit return shift local declare typeset readonly let trap wait break continue umask ulimit { } ( )'.split(' '),
)
type Interpreter = { code: RegExp; takesValue: ReadonlySet<string>; runsNamed?: string }
const PYTHON: Interpreter = { code: /^-[A-Za-z]*c$/, takesValue: new Set(['-W', '-X']), runsNamed: '-m' }
const PERL: Interpreter = { code: /^-[A-LN-Za-ln-z0-9]*[eE]$/, takesValue: new Set(['-I']) }
const SHELL: Interpreter = { code: /^-[a-z]*c$/, takesValue: new Set(['-o', '+o', '-O', '+O']) }
const INTERPRETERS: ReadonlyMap<string, Interpreter> = new Map([
  ['python', PYTHON],
  ['node', { code: /^(?:-e|-p|-pe|--eval(?:=.*)?|--print(?:=.*)?)$/s, takesValue: new Set(['-r', '--require', '--import', '--loader', '--experimental-loader', '-C', '--conditions']) }],
  ['perl', PERL],
  ['ruby', PERL],
  ['bash', SHELL],
  ['sh', SHELL],
  ['zsh', SHELL],
])
const runsOwnCode = ({ code, takesValue, runsNamed }: Interpreter, words: readonly string[]): boolean => {
  for (let i = 0; i < words.length; i++) {
    const word = words[i] as string
    if (word === '-') return words.slice(i + 1).some(fed => fed.startsWith('<<'))
    if (word === '--version' || word.startsWith('<<') || code.test(word)) return true
    if (/^&?\d*(?:<(?!<)|>)/.test(word)) {
      if (/[<>&|]$/.test(word)) i++
      continue
    }
    if (word === runsNamed || !/^[-+]/.test(word)) return false
    if (takesValue.has(word)) i++
  }
  return false
}

const GIT_READS = new Set('show log diff status cat-file blame grep ls-files ls-tree ls-remote rev-parse rev-list merge-base describe shortlog diff-tree diff-index name-rev for-each-ref show-ref check-ignore count-objects fetch help version var'.split(' '))
const GIT_LISTS: ReadonlyMap<string, { bare: boolean; lists: RegExp; changes?: RegExp }> = new Map([
  ['branch', { bare: true, lists: /^(?:-[avrl]+|--(?:show-current|list|all|remotes|verbose|contains|no-contains|merged|no-merged)(?:=.*)?)$/, changes: /^(?:-[a-zA-Z]*[dDmMcCfu]|--(?:delete|move|copy|force|edit|set|unset))/ }],
  ['tag', { bare: true, lists: /^(?:-l|-n\d*|--(?:list|contains|merged|points-at)(?:=.*)?)$/, changes: /^(?:-[adsuf]|--(?:delete|annotate|sign|force))/ }],
  ['worktree', { bare: false, lists: /^list$/ }],
  ['stash', { bare: false, lists: /^(?:list|show)$/ }],
  ['remote', { bare: true, lists: /^(?:-v|--verbose|show|get-url)$/, changes: /^(?:add|remove|rm|rename|set-)/ }],
  ['config', { bare: false, lists: /^(?:-l|--list|--get.*|get|list)$/ }],
  ['reflog', { bare: true, lists: /^show$/ }],
])
const GH_READS = new Set(['view', 'list', 'status', 'diff', 'checks', 'watch'])

export type RanCommand = {
  words: readonly string[]
  git?: { sub: string | undefined; args: readonly string[] } | undefined
  gh?: { sub: string; act: string; unreadable: boolean; api?: { method: string; endpoint?: string | undefined; query: string | null } } | undefined
}
export const programOf = (words: readonly string[]): string => (words[0] ?? '').split('/').at(-1) ?? ''

const gitReads = ({ sub = '', args }: NonNullable<RanCommand['git']>): boolean => {
  if (GIT_READS.has(sub)) return true
  const list = GIT_LISTS.get(sub)
  if (list === undefined) return false
  return args[0] === undefined ? list.bare : list.lists.test(args[0]) && !args.some(arg => list.changes?.test(arg) === true)
}
const ghReads = ({ sub, act, unreadable, api }: NonNullable<RanCommand['gh']>): boolean => {
  if (unreadable) return false
  if (sub !== 'api') return sub === 'search' || GH_READS.has(act)
  if (api === undefined) return false
  return api.method === 'GET' || api.method === 'HEAD' || (api.endpoint === 'graphql' && api.query !== null && !/\bmutation\b/i.test(api.query))
}

export type OwnCall = { tool: string; words: string; whole: boolean; command?: string }

export const ownCall = (tool: unknown, input: unknown): OwnCall => {
  const words = ownWordsOf(input)
  const command = tool === 'Bash' ? (input as { command?: unknown } | null | undefined)?.command : undefined
  const whole = words.length <= OWN_WORDS_LONGEST && (typeof command !== 'string' || command.length <= 2 * OWN_WORDS_LONGEST)
  return { tool: String(tool ?? ''), words: words.slice(0, OWN_WORDS_LONGEST), whole, ...(whole && typeof command === 'string' ? { command } : {}) }
}

export const onlyPrints = (commands: readonly RanCommand[]): boolean =>
  commands.every(({ words, git, gh }) => {
    const name = programOf(words)
    if (name === 'git') return git !== undefined && gitReads(git)
    if (name === 'gh') return gh !== undefined && ghReads(gh)
    const interpreter = INTERPRETERS.get(name.replace(/[\d.]+$/, ''))
    return PRINTS.has(name) || SHELL_WORDS.has(name) || (interpreter !== undefined && runsOwnCode(interpreter, words.slice(1)))
  })

export const withOwnCall = (calls: Map<string, OwnCall>, id: string, call: OwnCall): void => {
  calls.set(id, call)
  for (const oldest of calls.keys()) {
    if (calls.size <= OWN_CALLS_WAITING) break
    calls.delete(oldest)
  }
}

const textOf = (content: unknown): string =>
  typeof content === 'string' ? content : Array.isArray(content) ? content.map(block => (typeof (block as { text?: unknown } | null)?.text === 'string' ? (block as { text: string }).text : '')).join('\n') : ''

export const toolWordsFrom = (call: OwnCall | undefined, content: unknown): string[] =>
  call === undefined || !call.whole || onlyReads(call.tool) ? [] : yesNeededIn(textOf(content), call.words)

export const withToolSaid = (toolSaid: readonly string[], more: readonly string[]): readonly string[] => (more.length === 0 ? toolSaid : [...toolSaid, ...more].slice(-TOOL_SAID_KEPT))

export const toolSaidFrom = textsFrom

export const withServed = (served: readonly Served[], more: readonly Served[]): readonly Served[] => {
  const fresh = more.filter(m => !served.some(s => s.quote === m.quote && s.question === m.question))
  return fresh.length === 0 ? served : [...served, ...fresh].slice(-SERVED_KEPT)
}

/** Dan asking for next issue offers to stop for the session (the spec's two phrases). */
export const asksQuiet = (text: string): boolean => /\bno next issue\b|\bjust give me the list\b/i.test(text)
