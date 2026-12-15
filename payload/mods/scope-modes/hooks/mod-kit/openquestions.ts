// An issue's "Open questions" section (#1279, Dan 2026-10-17): what only Dan can decide about the
// issue, one item a question, or None. The filing gate (hooks/issue_field_gate.py) refuses a new
// issue without the section; /sleep asks the open items in its goal issues' sections before the
// night begins and checks each off as it is answered, or as it is written when the item records a
// decision already made (#5177); picker-manners adds a question Dan is asked about an issue. The
// one reader and the one writer of the section, pure, kept here and copied byte
// for byte into each mod that uses it (hooks/mod-kit/openquestions.ts, which
// tools/check-mod-shared-parts.sh holds to this one), since a mod cannot import another's files.
//
// The shape:
//   ## Open questions
//
//   - [ ] Keep the old flag? (choices: Keep it on / Turn it off) Recommended: Keep it on, since nothing reads the new one.
//   1. Which copy? (choices: The short copy / The long copy)
//   - [ ] Which ceiling should the guard use?
//   - [x] Rename it? (answered 2026-10-16 ET: Yes)
// An item is a line opening with a bullet or a number (#4757). An unchecked box or none is open; a
// checked box is answered; None means none. An item may end with the answers Dan can pick (#1771),
// which /sleep offers as its dialog's choices, and after them the one recommended and why (#4757),
// which the filing gate asks of a new issue's question. The gate reads items by the same rule
// (open_items in hooks/issue_field_gate.py), both held to tests/openquestions-item-fixtures.ts.

// The whole heading, so "## Open questions about the API" is another section (lessons review); the
// filing gate reads a markdown body by the same whole line (HEADING_LINE), and create-milestone.sh
// asks the gate's reader (issue_field_gate.py --holds-open-questions) rather than matching it itself.
const HEADING = /^#{1,6}[ \t]*Open questions[ \t]*$/i
const ANY_HEADING = /^#{1,6}[ \t]/
// An item's line: a bullet or a number of up to three digits (a longer one is a year opening a
// sentence), then an optional box.
const BULLET = /^[ \t]*(?:[-*]|\d{1,3}[.)])[ \t]+(?:\[([ xX])\][ \t]+)?(.*)$/
const SESSION = /^Claude-Session:/

// A fenced code block (#1320), by CommonMark's rule as GitHub renders it: a line of three or more
// backticks or tildes, after any indentation, opens one, unless a backtick line has another backtick
// after its fence (inline code); a line of the same character, at least as long, with nothing but
// spaces after it, closes it; one never closed runs to the end. A line inside, the fences included,
// is code: never the heading, never a heading or session line that ends the section, never an item.
// The filing gate (hooks/issue_field_gate.py, fenced_lines) follows the same rule, and both are held
// to one set of cases (tests/openquestions-fixtures.ts).
const FENCE = /^[ \t]*(`{3,}|~{3,})(.*)$/

// For each line, whether it sits in a fenced code block, its fences included; and the fence still
// open at the end of the body (null when none is), so a section added after a block never closed is
// not written inside it.
const fencesOf = (lines: readonly string[]): { code: boolean[]; open: string | null } => {
  const out: boolean[] = []
  let open: string | null = null
  for (const l of lines) {
    const m = FENCE.exec(l)
    const fence = m?.[1] ?? ''
    const rest = m?.[2] ?? ''
    if (open === null) {
      const opens = m !== null && !(fence[0] === '`' && rest.includes('`'))
      if (opens) open = fence
      out.push(opens)
      continue
    }
    out.push(true)
    if (m !== null && fence[0] === open[0] && fence.length >= open.length && rest.trim() === '') open = null
  }
  return { code: out, open }
}

/** The section's lines, as indices into `lines`: the heading and the end (exclusive); null when absent. */
const sectionOf = (lines: string[], code: readonly boolean[]): { head: number; end: number } | null => {
  const head = lines.findIndex((l, i) => !code[i] && HEADING.test(l.trim()))
  if (head < 0) return null
  let end = head + 1
  while (end < lines.length && (code[end] || (!ANY_HEADING.test(lines[end] as string) && !SESSION.test(lines[end] as string)))) end++
  return { head, end }
}

// An answered item's own words, without what was added when it was answered.
const oneLine = (q: string) => q.split(/\s+/).filter(Boolean).join(' ')
// An item's own words, without what was added when it was answered, its spacing collapsed so an item
// written by hand with other spacing is still the same question (lessons review).
// The suffix is matched from its dated start, so an answer with brackets of its own ("Keep it
// (recommended)") is taken off whole (lessons review).
const wordsOf = (text: string) => itemChoices(text.replace(/ \(answered \d{4}-\d{2}-\d{2} ET: .*\)$/, '')).words

// The answers an item offers Dan (#1771), named at its end: "- [ ] Keep the old flag? (choices: Keep
// it / Drop it)". /sleep's dialog offers them as its choices. They are not the question's words, so
// the same question with or without them is one item, checked off by its words alone.
const CHOICES = /\s*\(choices:\s*(.*)\)\s*$/i

// The answer an item recommends and why (#4757), named after its choices: "... (choices: Keep it /
// Drop it) Recommended: Keep it, since nothing reads the new one." Read only after the choices or a
// sentence's end, in this spelling, so the word inside a question stays the question's.
const RECOMMENDED_AT = /[?.!)]\s+Recommended:\s*/g
const SINCE = ', since '

// Whether a text ends with a choices list whose parentheses pair up, so the parenthesis that ends
// the text is the list's own and not one inside a choice.
const endsWithChoices = (text: string): boolean => {
  const m = CHOICES.exec(text)
  if (!m) return false
  const list = text.slice(m.index).trim()
  let depth = 0
  for (let i = 0; i < list.length; i++) {
    if (list[i] === '(') depth++
    else if (list[i] === ')' && --depth === 0) return i === list.length - 1
  }
  return false
}

// An item split at its "Recommended:": what stands before it and what it says; null when the item
// names none. An item ending in a closing parenthesis may end with its choices or with a reason
// such as "since it fits (see #5)", so there the split is the first one that leaves a whole choices
// list before it, and with none the item ends with its choices.
const recommendedTail = (item: string): { rest: string; said: string } | null => {
  const closed = CHOICES.test(item)
  for (const m of item.matchAll(RECOMMENDED_AT)) {
    const at = m.index ?? 0
    const rest = item.slice(0, at + 1)
    if (!closed || endsWithChoices(rest)) return { rest, said: item.slice(at + m[0].length) }
  }
  return null
}

// The recommended answer and its reason in what follows "Recommended:". The answer is the choice
// those words open with, the longest first, since a choice may hold a ", since" of its own; else
// the words before ", since"; without one it is all of them, less a closing period.
const adviceIn = (said: string, choices: readonly string[]): { recommended: string; reason: string } => {
  const own = [...choices].sort((a, b) => b.length - a.length).find(c => said === c || said.startsWith(`${c}${SINCE}`))
  if (own !== undefined) return { recommended: own, reason: said.slice(own.length + SINCE.length).trim() }
  const at = said.indexOf(SINCE)
  if (at < 0) return { recommended: said.replace(/[.!]+$/, '').trim(), reason: '' }
  return { recommended: said.slice(0, at).trim(), reason: said.slice(at + SINCE.length).trim() }
}

/**
 * An item's question and the answers it names, each once, none when it names none; and, where it
 * names one after them, the answer it recommends with its reason ('' when it gives none). An item
 * that ends with its choices is read as before it could name one.
 */
export const itemChoices = (item: string): { words: string; choices: string[]; recommended?: string; reason?: string } => {
  const tail = recommendedTail(item)
  const rest = tail ? tail.rest : item
  const m = CHOICES.exec(rest)
  const choices = m ? [...new Set((m[1] ?? '').split(' / ').map(oneLine).filter(Boolean))] : []
  const words = oneLine(m ? rest.slice(0, m.index) : rest)
  const advice = tail ? adviceIn(oneLine(tail.said), choices) : null
  return advice?.recommended ? { words, choices, ...advice } : { words, choices }
}

// The two ways /sleep's before bed dialog leaves a question unanswered (#1771, Dan 2026-10-19: "just
// skip and go to sleep now which are basically the same thing"): skip leaves this one and goes on to
// the next; going to sleep asks nothing more. Claude Code's dialog draws a label and no description
// from a mod, so the label carries the difference. Named here, once, since scope-modes shows them
// (hooks/bedtime.ts) and picker manners, which sees the same dialog, must never record either as
// Dan's answer (#1774): a skipped question stays open, to be asked another night.
export const GO_TO_SLEEP = 'Go to sleep, no more questions'
export const SKIP_QUESTION = 'Skip this one'
/** Whether an answer to the before bed dialog is one of its ways of leaving the question unanswered. */
export const leavesUnanswered = (answer: string): boolean => answer === GO_TO_SLEEP || answer === SKIP_QUESTION

// The suffix an open item is written with (#1775), the inverse of itemChoices: each choice once, on
// one line, leaving out the dialog's ways of not answering and any choice holding the " / " between
// choices, which would read back as two; none at all when fewer than two are left.
const choicesSuffix = (choices: readonly string[]): string => {
  const kept = [...new Set(choices.map(oneLine))].filter(c => c && !leavesUnanswered(c) && !c.includes(' / '))
  return kept.length >= 2 ? ` (choices: ${kept.join(' / ')})` : ''
}

const REPO = /^[A-Za-z0-9_.-]+\/[A-Za-z0-9_.-]+$/

/**
 * The issues a question to Dan is about: `owner/name#N` anywhere, or `issue #N` in the session's
 * repository. A bare `#N` names nothing, since it may as well be a pull request.
 */
const REFS = /\b([A-Za-z0-9_.-]+\/[A-Za-z0-9_.-]+)#(\d+)\b|\bissue\s+#(\d+)\b/gi
export const issueRefsIn = (question: string, sessionRepo: string | null): { repo: string; issue: number }[] => {
  const out: { repo: string; issue: number }[] = []
  for (const m of question.matchAll(REFS)) {
    const repo = m[1] ?? (m[3] !== undefined ? sessionRepo : null)
    const issue = Number(m[2] ?? m[3])
    if (!repo || !REPO.test(repo) || !Number.isInteger(issue) || issue <= 0) continue
    if (!out.some(x => x.repo.toLowerCase() === repo.toLowerCase() && x.issue === issue)) out.push({ repo, issue })
  }
  return out
}

/**
 * The `issue #N` numbers a question names whatever the repository, read by the same rule as
 * issueRefsIn, so a caller that cannot tell the session's repository says exactly the ones dropped.
 */
export const bareIssuesIn = (question: string): number[] => {
  const out: number[] = []
  for (const m of question.matchAll(REFS)) {
    const issue = m[3] !== undefined ? Number(m[3]) : 0
    if (issue > 0 && !out.includes(issue)) out.push(issue)
  }
  return out
}

// The line /sleep's before bed dialog puts under a question (#4734): which answer it recommends and
// why, or that it has none. Named here, since /sleep writes it and picker manners must read past it.
// A question with no answers to pick is never asked (#5177), so no line says none were given.
export const RECOMMENDED_LEAD = 'Recommended: '
export const NO_RECOMMENDATION_LEAD = 'No recommendation: '
const SLEEP_ISSUES = /^[A-Za-z0-9_.-]+\/[A-Za-z0-9_.-]+#\d+(?: and #\d+)*:\s*/
const RECOMMENDATION_LINE = new RegExp(`\\n(?:${RECOMMENDED_LEAD}|${NO_RECOMMENDATION_LEAD})[^\\n]*$`)

/**
 * A question's own words, without the issues /sleep puts in front of them ("o/r#12 and #14: ") or
 * the line it puts under them saying what it recommends. Only a question naming its issues first
 * is /sleep's, so only there is that line taken off.
 */
export const questionWords = (question: string): string => {
  const issues = SLEEP_ISSUES.exec(question)
  return (issues ? question.slice(issues[0].length).replace(RECOMMENDATION_LINE, '') : question).trim()
}

const ET_DATE = new Intl.DateTimeFormat('en-CA', { timeZone: 'America/New_York', year: 'numeric', month: '2-digit', day: '2-digit' })
/** A moment's calendar date in ET, as an answer is dated in the section. */
export const etDateOf = (ms: number): string => ET_DATE.format(ms)

/** Whether the body has the section, and its open items' words, in order. */
export const openQuestionsIn = (body: string): { found: boolean; open: string[] } => {
  const lines = body.split(/\r?\n/)
  const code = fencesOf(lines).code
  const s = sectionOf(lines, code)
  if (!s) return { found: false, open: [] }
  const open: string[] = []
  for (let i = s.head + 1; i < s.end; i++) {
    if (code[i]) continue
    const m = BULLET.exec(lines[i] as string)
    if (!m) continue
    const box = m[1]
    if (box === 'x' || box === 'X') continue
    const words = (m[2] ?? '').trim()
    if (words) open.push(words)
  }
  return { found: true, open }
}

/**
 * The body with the question in its section: added as an open item, or checked off with its answer
 * and date (ET) when one is given. A question already there, open or answered, is left as it is
 * unless this answers an open one, so asking twice adds nothing twice. A body with no section gets
 * one, before its session line when it ends with one. An item added open carries the `choices` the
 * question was asked with (#1775), as itemChoices reads them, so /sleep offers the same answers.
 */
export const withQuestion = (body: string, question: string, answered?: { answer: string; date: string }, choices: readonly string[] = []): string => {
  const q = oneLine(question)
  const item = answered ? `- [x] ${q} (answered ${answered.date} ET: ${oneLine(answered.answer)})` : `- [ ] ${q}${choicesSuffix(choices)}`
  // A body edited on GitHub's web page has CRLF endings: read either, and written back with its own.
  const eol = body.includes('\r\n') ? '\r\n' : '\n'
  const lines = body.split(/\r?\n/)
  const { code, open } = fencesOf(lines)
  const s = sectionOf(lines, code)
  if (!s) {
    const at = lines.findIndex((l, i) => !code[i] && SESSION.test(l))
    const block = ['## Open questions', '', item]
    // A body ending inside a block never closed has it closed first, or the section added would be
    // code, never read back, and added again at every question (#1320).
    if (at < 0) return [...lines, ...(open === null ? [] : [open]), '', ...block].join(eol).replace(/^(?:\r?\n)+/, '')
    const before = lines.slice(0, at)
    while (before.length && (before[before.length - 1] as string).trim() === '') before.pop()
    return [...before, '', ...block, '', ...lines.slice(at)].join(eol)
  }
  for (let i = s.head + 1; i < s.end; i++) {
    const m = code[i] ? null : BULLET.exec(lines[i] as string)
    if (!m || wordsOf(m[2] ?? '') !== q) continue
    const isOpen = m[1] !== 'x' && m[1] !== 'X'
    if (answered && isOpen) lines[i] = item
    return lines.join(eol)
  }
  // Placed after the section's last item, or in place of None, or right under the heading.
  const none = lines.findIndex((l, i) => i > s.head && i < s.end && !code[i] && /^none\.?$/i.test(l.trim()))
  if (none >= 0) {
    lines[none] = item
    return lines.join(eol)
  }
  let last = -1
  for (let i = s.head + 1; i < s.end; i++) if (!code[i] && BULLET.test(lines[i] as string)) last = i
  if (last >= 0) lines.splice(last + 1, 0, item)
  else lines.splice(s.head + 1, 0, '', item)
  return lines.join(eol)
}

/**
 * The body with the open item of these words checked off as it is written (#5177): its box ticked,
 * its line kept word for word and nothing added, for a line that already says what was decided and
 * when. The item is found as withQuestion finds one, by its words. A body with no such open item
 * comes back unchanged, so nothing is ever added and running it twice changes nothing more.
 */
export const withItemChecked = (body: string, question: string): string => {
  const q = oneLine(question)
  const eol = body.includes('\r\n') ? '\r\n' : '\n'
  const lines = body.split(/\r?\n/)
  const code = fencesOf(lines).code
  const s = sectionOf(lines, code)
  if (!s) return body
  for (let i = s.head + 1; i < s.end; i++) {
    const m = code[i] ? null : BULLET.exec(lines[i] as string)
    if (!m || m[1] === 'x' || m[1] === 'X' || wordsOf(m[2] ?? '') !== q) continue
    lines[i] = `- [x] ${(m[2] ?? '').trim()}`
    return lines.join(eol)
  }
  return body
}
