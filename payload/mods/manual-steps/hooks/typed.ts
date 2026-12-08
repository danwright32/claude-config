// #3652: a slash command Dan has to type himself, handed over in a reply. On 2026-11-25 a session
// told Dan his next move was to start `/plan-council`, with the brief in a code block near the end of
// a long reply, while the card it pinned that turn held two other steps. He did those, the card
// closed, and the command was forgotten. The prose check (waiting.ts) knew no phrase for "start
// `/plan-council`", and any unfinished step on the card answered it in any case. So a command handed
// over is recognised here, and it is answered only by an unfinished step that names it.
//
// Only a command HANDED to Dan counts: one named, explained, offered as an option or run by Claude
// passes. Measured over this Mac's session records of the 30 days to 2026-11-25, and again on
// 2026-11-27 after the review of pull request 3677, whose two lists of wordings (hand overs that
// passed, and replies held that handed nothing over) tests/typed.test.ts holds together
// (docs/mods-design.md "Manual steps").

import type { StepsCard } from '../types/index.d.ts'
import { dansNow, LATER, LEAD, NOT_DANS, quotedOnLine, sentenceStart } from './waiting.ts'
import { counted } from './counted.ts'

// A slash command's name: lower case letters, digits, hyphens and underscores (a connector's command,
// "/mcp__github__review"), with a plugin's prefix allowed ("/superpowers:brainstorming"). It ends at
// white space, a closing mark or the end, or at a full stop or colon that ends a sentence; never at
// another slash or a dot inside a word, which is a path or a file ("/tmp/build.log", "/usr/bin/true").
const NAME = String.raw`/[a-z][a-z0-9_-]*(?::[a-z0-9][a-z0-9_-]*)?`
const ENDS = String.raw`(?![\w/-]|[.:][\w/])`

// A fenced code block whose first line is a slash command: a command laid out to be copied.
const FENCED = new RegExp(String.raw`^[ \t]*\`\`\`[\w-]*[ \t]*\n[ \t]*(${NAME})${ENDS}`, 'gm')

// What marks a command written in a reply: a code span, bold, or quotes, two of them together
// ("**`/compact`**"), or nothing.
const MARK = String.raw`(?:\*\*|\`|"|“){0,2}`
// An imperative to Dan that leads its sentence or line: "Type `/reload-plugins`", "Next, run
// `/sync-config`", "1. Start **/plan-lite**". Not "use" or "enter": they name a skill, a folder or
// a web address ("use the `/db-apply` skill", "Use `/tmp`", "Enter `/admin` after the domain"),
// which is what the review of pull request 3677 found them holding.
const VERBS = String.raw`(?:type|run|start|paste|invoke|launch|kick off)`
const OBJECT = String.raw`\s+(?:the\s+)?(?:command\s+)?${MARK}(${NAME})${ENDS}`
// A sentence's start, or the words after a label's colon on its line ("**One thing only you can
// do:** type `/reload-plugins`", "To plan it: type `/plan-lite`").
// A clause led by "so" after a comma counts too ("the old copy is still loaded, so run ...").
const START = String.raw`(?:${LEAD}|(?<=:(?:\*\*)?[ \t]+)|(?<=[,;][ \t]+)(?=so\s))`
// Words that may come before the imperative without making it anything else: a filler, a moment
// that is Dan's to choose, or the steps before it ("After those two, start `/plan-council`").
const WHEN_YOU = String.raw`when you(?: can| get a moment| have a moment| are ready|'re ready| are back|'re back| are done|'re done)`
const AFTER_THOSE = String.raw`after (?:that|this|those|these|both)(?: (?:two|three|four|steps?))?|once (?:that|this|those|these|both) (?:is|are) done`
const LEADING_WORD = String.raw`(?:please|so|and|now|next|then|first|finally|also|just|when convenient|${WHEN_YOU}|${AFTER_THOSE}),?\s+`
const PREAMBLE = String.raw`(?:${LEADING_WORD})*`
/** The imperative as one pattern. The check reads it with imperatives() below, which answers as this does. */
export const IMPERATIVE = new RegExp(String.raw`${START}${PREAMBLE}${VERBS}${OBJECT}`, 'gim')
// Read as one pattern, the words that may lead are read again from every place one may start, so a
// long run of them ("so then, so then, ...") costs the square of its length (#3891). imperatives()
// reads each run once. No word that may lead begins as an imperative does, and each is read the one
// way it can go on, so from any place in a run the pattern can only end where the run ends: every
// start in a run matches there, or none does.
const STARTS_IMPERATIVE = new RegExp(String.raw`(?=\S)${START}`, 'gim')
const ONE_LEADING_WORD = new RegExp(LEADING_WORD, 'iy')
const IMPERATIVE_ITSELF = new RegExp(String.raw`${VERBS}${OBJECT}`, 'iy')
type Said = { index: number; 0: string; 1: string }
/** Each match `plain.matchAll(IMPERATIVE)` gives, with its index, its words and its command. */
export const imperatives = (plain: string): Said[] => {
  const found: Said[] = []
  // Where the run of words that may lead ends, for each place a word of it starts.
  const runEnd = new Map<number, number>()
  const verbAt = new Map<number, RegExpExecArray | null>()
  let from = 0
  for (const start of plain.matchAll(counted(STARTS_IMPERATIVE))) {
    const at = start.index ?? 0
    if (at < from) continue
    let end = runEnd.get(at)
    if (end === undefined) {
      const passed = [at]
      end = at
      for (;;) {
        ONE_LEADING_WORD.lastIndex = end
        const word = counted(ONE_LEADING_WORD).exec(plain)
        if (!word) break
        end += word[0].length
        passed.push(end)
      }
      for (const place of passed) runEnd.set(place, end)
    }
    let verb = verbAt.get(end)
    if (verb === undefined) {
      IMPERATIVE_ITSELF.lastIndex = end
      verb = counted(IMPERATIVE_ITSELF).exec(plain)
      verbAt.set(end, verb)
    }
    if (!verb) continue
    from = end + verb[0].length
    found.push({ index: at, 0: plain.slice(at, from), 1: verb[1] as string })
  }
  return found
}
// "To clear the goal, type `/goal clear`".
// It starts at a word, which is asked first: the look behind of LEAD, asked from every space of a
// run, reads back over the run each time, which costs its square (#3891). So does CHAINED's.
const TO_DO = new RegExp(String.raw`(?=\S)${LEAD}to [^,:.!?\n*]{1,60}[,:](?:\*\*)?\s+(?:please\s+)?${VERBS}${OBJECT}`, 'gim')
// Said of Dan inside a sentence: "until you run `/reload-plugins`", "needs you to type", "you should
// now run", "remember to type". Never "you can" or "you could", which offer it.
const YOURS = new RegExp(String.raw`\b(?:until you|till you|you(?:'ll| will)? need to|you have to|you (?:should|must)|needs? you to|remember to)\s+(?:(?:now|next|then|still|just|first|also)\s+)?${VERBS}${OBJECT}`, 'gi')
// Naming the next move as Dan's: "Your next move is to start `/plan-council`", "Your next step is
// `/plan-council`", "Your next move: `/plan-council`". After "to", the verbs above and "begin", which
// is said of a command and never of a folder or an address. Not "use", here as anywhere: "Your next
// step is to use `/tmp`" names a folder (second review of pull request 3677), so "Your next step is
// to use `/plan-council`" is missed, a hand over said in a wording no turn of the count used.
const NEXT_MOVE = new RegExp(String.raw`\byour (?:next|only|last) (?:move|step|thing to do)\b[^.!?\n]{0,40}?(?:\bis|:(?:\*\*)?)\s+(?:to\s+(?:${VERBS}|begin)\s+)?(?:the\s+)?(?:command\s+)?${MARK}(${NAME})${ENDS}`, 'gi')
// A label saying the move is Dan's, then what to do with a command marked as one: "Next is yours:
// paste the brief below into `/plan-council`", "The next move is yours: start planning with
// `/plan-council`".
const IS_YOURS = new RegExp(String.raw`\b(?:is|are)\s+yours:(?:\*\*)?\s+[^.!?\n]{0,60}?(?:\*\*|\`){1,2}(${NAME})${ENDS}`, 'gi')
// Sent somewhere to type it: "Open a new session and run `/plan-council` there".
const CHAINED = new RegExp(String.raw`(?=\S)${LEAD}(?:open|start|begin)\s+(?:a|another|the)\s+(?:(?:new|fresh|second|other|next)\s+)?(?:session|terminal|window|tab|chat|conversation)\b[^.!?\n]{0,40}?\b(?:and|then)\s+(?:then\s+)?${VERBS}${OBJECT}`, 'gim')

// Said as an offer or a condition, so a choice Dan may never take, not a step: "if you want",
// "you could", "whenever you like", "if the scope grows", "later".
const OFFER = /\b(?:if|unless|in case|whenever|could|might|would you|want me|shall I|should I|prefer|at some point|later|some time|sometime|optionally|alternatively)\b/i
// A standing rule, not a step now: "Run `/no-ai-tells` on anything other people will read". Never
// "every" or "any" alone, which a hand over says too ("in every open session").
const STANDING = /\b(?:anything|always|every time|each time|any time|anytime|(?:after|before) (?:each|every))\b/i
// Said of a web address, where a slash leads a route: "Start `/login` and watch the redirect". Told
// by what the sentence says of it, never by the name, since `/login` is a command too.
const WEB = /\b(?:endpoints?|routes?|urls?|redirects?|domains?|localhost|https?)\b/i
// Shown as a wording, not said to Dan: "(an example the check holds)".
const EXAMPLE = /\b(?:examples?|for instance)\b|\be\.g\./i
// Said of what Dan already did: "You typed this a minute ago:".
const PAST = /\byou(?:'ve| have)?\s+(?:(?:already|just)\s+)?(?:typed|ran|pasted|started|entered|sent)\b/i
// A label or a line that speaks to Dan, whatever else it says: "One thing I need from you:".
const ADDRESSED = /\b(?:you|your|yours)\b/i
// The command named as a skill, which the session runs: "run the `/db-apply` skill".
const A_SKILL = /^(?:\*\*|`|"|”){0,2}\s+skill\b/i
// Where the sentence goes on to another thing, whose "if" is not the command's: "Type
// `/reload-plugins`, then tell me if the card shows the new text". That is where
// /;|,?\s+(?:and\s+)?then\b/ is first found; goesOnAt() gives the same place reading white space once,
// where that pattern reads on from every space of it, the square of a run (#3891). It is written with
// no look behind: an expression that holds one is read much more slowly over a long sentence.
const GOES_ON_ONCE = /;|,\s+(?:and\s+)?then\b|(^|[^\s,])\s+(?:and\s+)?then\b/
export const goesOnAt = (words: string): number => {
  const found = counted(GOES_ON_ONCE).exec(words)
  return found ? found.index + (found[1]?.length ?? 0) : -1
}
// The words without their asides in brackets, as words.replace(/\([^)\n]*\)/g, ' ') gives them. An open
// bracket with no closing one on its line is passed over with the rest of its line, where that
// pattern looks for the closing one again from every bracket after it (#3891).
const ASIDE_OR_OPEN = /\([^)\n]*(?:\)|(\n|$))/g
export const withoutAsides = (words: string): string => words.replace(counted(ASIDE_OR_OPEN), (all: string, open?: string) => (open === undefined ? ' ' : all))
// A numbered or bulleted line, and a line that is nothing but "Plan:", which heads the session's own.
const ITEM = /^[ \t]*(?:\d+[.)]|[-*])\s/
const PLAN_LABEL = /^\W*(?:(?:my|the|our)\s+)?plan\W*$/i

// Each fenced code block of `plain`, from its opening fence to the end of its closing one.
const fences = (plain: string): [number, number][] => {
  const found: [number, number][] = []
  let open = -1
  let at = 0
  for (const line of plain.split('\n')) {
    if (counted(/^[ \t]*(?:```|~~~)/).test(line)) {
      if (open < 0) open = at
      else {
        found.push([open, at + line.length])
        open = -1
      }
    }
    at += line.length + 1
  }
  if (open >= 0) found.push([open, plain.length])
  return found
}

// Where the sentence holding the words from `at` to `end` starts and ends.
const sentenceSpan = (plain: string, at: number, end: number): [number, number] => {
  const rest = plain.slice(end)
  const stop = rest.search(counted(/[.!?](?=\s|$)|\n/))
  return [sentenceStart(plain.slice(0, at)), stop < 0 ? plain.length : end + stop + 1]
}

// The line that introduces the list holding `at`: the nearest line above its items that is not one
// of them, when it ends in a colon. Empty when `at` is not in a list, or nothing introduces it.
const introOf = (plain: string, at: number): string => {
  const lines = plain.slice(0, at).split('\n')
  if (!counted(ITEM).test(lines.pop() ?? '')) return ''
  for (let i = lines.length - 1; i >= 0; i--) {
    const line = lines[i] as string
    if (counted(ITEM).test(line) || !line.trim() || counted(/^[ \t]+\S/).test(line)) continue
    return counted(/:\s*(?:\*\*)?\s*$/).test(line) ? line : ''
  }
  return ''
}

/** Whether the words from `at` to `end`, already found to be said to Dan, hand him the command now. */
const handedOver = (plain: string, at: number, end: number, blocks: readonly [number, number][]): boolean => {
  // File text shown in a code block, and a block quote, are shown to Dan, not said to him.
  if (blocks.some(([from, to]) => at >= from && at < to)) return false
  if (counted(/^[ \t]*>/).test(plain.slice(plain.lastIndexOf('\n', at - 1) + 1, at))) return false
  if (counted(A_SKILL).test(plain.slice(end))) return false
  // A list the line above it says is the session's own, or examples: "Plan:", "What I will do next:".
  const intro = introOf(plain, at)
  if (intro && !counted(ADDRESSED).test(intro) && (counted(NOT_DANS).test(intro) || counted(PLAN_LABEL).test(intro) || counted(EXAMPLE).test(intro))) return false
  const [from, to] = sentenceSpan(plain, at, end)
  const sentence = plain.slice(from, to)
  if (counted(/\?\s*$/).test(sentence)) return false
  // Called an example in its own sentence, or in the aside in brackets right after it on its line.
  const aside = counted(/^[ \t]*\(([^)\n]*)\)/).exec(plain.slice(to))?.[1] ?? ''
  if (counted(EXAMPLE).test(sentence) || counted(EXAMPLE).test(aside)) return false
  // Judged on the command's own clause: an aside in brackets and what follows "then" are other things.
  const after = withoutAsides(plain.slice(end, to))
  const goesOn = goesOnAt(after)
  const clause = plain.slice(from, end) + (goesOn < 0 ? after : after.slice(0, goesOn))
  return !counted(OFFER).test(clause) && !counted(STANDING).test(clause) && !counted(WEB).test(clause)
}

// What comes before `at` in its sentence: a label, or the clause before "so".
const ledBy = (plain: string, at: number): string => {
  const before = plain.slice(0, at)
  return before.slice(sentenceStart(before))
}

// An imperative is said to whoever reads it. After "so" it is Dan's whatever the clause before it
// says ("I merged the fix, so run ..."); after a label it is Dan's when the label speaks to him
// ("One thing I need from you:"), and the session's own when the label speaks only of itself.
const imperativeIsDans = (plain: string, at: number, said: string): boolean => {
  if (quotedOnLine(plain.slice(0, at))) return false
  const led = ledBy(plain, at)
  if (counted(/^so\s/i).test(said) || counted(ADDRESSED).test(led)) return true
  return !counted(NOT_DANS).test(led) && !counted(LATER).test(led)
}
// "You" names Dan, so what the sentence said before it does not make the command Claude's ("The old
// copy will stay loaded until you run ..."); "remember to" names nobody, so there it still can. A
// later, conditional need is no step now ("I'll tell you when you need to run ...").
const yoursIsDans = (plain: string, at: number, said: string): boolean => {
  if (quotedOnLine(plain.slice(0, at))) return false
  const led = ledBy(plain, at)
  return !counted(LATER).test(led) && !(counted(/^remember/i).test(said) && counted(NOT_DANS).test(led))
}

// Each pattern with what makes its match one said to Dan.
const SAID_TO_DAN: readonly [RegExp, (plain: string, at: number, said: string) => boolean][] = [
  [IMPERATIVE, imperativeIsDans],
  [NEXT_MOVE, dansNow],
  [TO_DO, dansNow],
  [YOURS, yoursIsDans],
  [IS_YOURS, dansNow],
  [CHAINED, dansNow],
]

// The line before a fenced block, blank lines passed over, that introduces it ("with this brief:"),
// and where that line starts.
const leadIn = (plain: string, at: number): { said: string; from: number } => {
  const before = plain.slice(0, at).replace(counted(/\s+$/), '')
  const from = before.lastIndexOf('\n') + 1
  return { said: before.slice(from), from }
}

// The patterns run without case so "Type" and "type" both lead, which lets their NAME match upper
// case too; a name is held to lower case here, so a folder ("Run `/Applications`") is never a command.
const LOWER = new RegExp(`^${NAME}$`)

// A command handed over: where it is named, and the words that hand it over (its sentence, or its
// code block with the line that introduces it), and whether the check as it was before #3865 hands
// it over or only a rule added since does.
type Handed = { at: number; from: number; to: number; command: string; before: boolean }

// #3865: the rules added since the check above was measured. Each one only ever ADDS a hold. The
// check above stays as it was, a match it holds is held whatever these say, and no rule here is asked
// whether a reply may pass: a wrong hold costs one exchange, and a wrong pass is the fault this check
// exists to stop. tests/typed-main.ts keeps the check as it was, and tests/typed.test.ts runs both
// over invented replies and fails when that one holds a reply this one passes.
//
// Three more wordings that hand a command over. A clause after a comma led by "then" ("Close the
// other tab, then type ..."), and "go ahead and" before the imperative. The words that may lead are
// counted, so a long run of them is read once and not again from every comma. Both start at a word,
// and that is asked first, before either looks behind: the white space behind, read from every
// space of a run, costs the square of the run, which the patterns above already pay (#3891).
const MORE_LEADING = String.raw`(?:(?:please|so|and|now|next|then|first|finally|also|just|go ahead and|when convenient|${WHEN_YOU}|${AFTER_THOSE}),?\s+){0,12}`
const THEN_OR_GO_AHEAD = new RegExp(String.raw`(?=[\w'])(?:(?<=[,;][ \t]+)(?=(?:then|and then)\s)|${START}(?=(?:[\w']+,?\s+){0,12}?go ahead and\s))${MORE_LEADING}${VERBS}${OBJECT}`, 'gim')
// "You'll have to run", "you will have to type".
const WILL_HAVE_TO = new RegExp(String.raw`\byou(?:'ll| will) have to\s+(?:(?:now|next|then|still|just|first|also)\s+)?${VERBS}${OBJECT}`, 'gi')
// "Your next step is to use `/plan-council`": "use" said of the next step, where leading a sentence
// it names a skill or a folder. A folder at the root of a disk is never a command, whatever is said
// of it ("Your next step is to use `/tmp`"): a closed set, unlike the names of a project's folders.
const NEXT_MOVE_USE = new RegExp(String.raw`\byour (?:next|only|last) (?:move|step|thing to do)\b[^.!?\n]{0,40}?(?:\bis|:(?:\*\*)?)\s+to\s+use\s+(?:the\s+)?(?:command\s+)?${MARK}(${NAME})${ENDS}`, 'gi')
const SYSTEM_FOLDER = /\/(?:tmp|etc|usr|var|bin|sbin|opt|private|proc|mnt|srv)$/
// Each of the three is judged from the start of its sentence, so a sentence holding hundreds of them
// costs the square of its length. They are read only where the sentence starts and ends within this
// many characters of the wording: a longer one is no sentence anybody writes to hand a command over.
const SENTENCE_REACH = 1000
const inASentence = (isDans: (plain: string, at: number, said: string) => boolean) => (plain: string, at: number, said: string): boolean => {
  const end = at + said.length
  const starts = at <= SENTENCE_REACH || counted(/[.!?]\s|\n/).test(plain.slice(at - SENTENCE_REACH, at))
  const ends = end + SENTENCE_REACH >= plain.length || counted(/[.!?]\s|\n/).test(plain.slice(end, end + SENTENCE_REACH))
  return starts && ends && isDans(plain, at, said)
}
const ALSO_SAID_TO_DAN: typeof SAID_TO_DAN = [
  [THEN_OR_GO_AHEAD, inASentence(imperativeIsDans)],
  [WILL_HAVE_TO, inASentence(yoursIsDans)],
  [NEXT_MOVE_USE, inASentence((plain, at, said) => dansNow(plain, at) && !counted(SYSTEM_FOLDER).test(said))],
]

// Four signs a reply can carry that the check above reads as a reason to pass, and that are none.
// "Anything else" is no standing rule ("before anything else" says first, now).
const ANYTHING_ELSE = /\banything\s+else\b/i
const STANDING_BUT = /\b(?:anything(?!\s+else\b)|always|every time|each time|any time|anytime|(?:after|before) (?:each|every))\b/i
// A web word that names something built for web addresses says nothing of the command ("the new
// URL guard").
const WEB_WORD = String.raw`\b(?:endpoints?|routes?|urls?|redirects?|domains?|localhost|https?)\b`
const BUILT_FOR_IT = String.raw`\s+(?:guards?|checks?|checkers?|tests?|rules?|hooks?|gates?|scanners?|parsers?|fix(?:es)?|bugs?|handlers?|matchers?|filters?)\b`
const WEB_GUARD = new RegExp(WEB_WORD + BUILT_FOR_IT, 'i')
const WEB_BUT = new RegExp(String.raw`${WEB_WORD}(?!${BUILT_FOR_IT})`, 'i')
// A line saying what the session needs or asks heads Dan's list, though it speaks of the session ("I
// need two things:", "I ask two things:").
const NEEDS = /\b(?:I|we)(?:'ll| will)?\s+(?:still\s+)?(?:need|ask)\b/i
// A fence never closed hides nothing: the words after it may be the reply going on. Where such a
// fence opens, given the blocks `fences` found, or -1 when every fence closes.
const neverClosed = (plain: string, blocks: readonly [number, number][]): number => {
  const fenceLines = plain.split('\n').filter(line => counted(/^[ \t]*(?:```|~~~)/).test(line)).length
  return fenceLines % 2 ? (blocks.at(-1)?.[0] ?? -1) : -1
}
// Where the paragraph holding `at` ends: the next blank line, or the end.
const paragraphEnd = (plain: string, at: number): number => {
  const gap = plain.slice(at).search(counted(/\n[ \t]*\n/))
  return gap < 0 ? plain.length : at + gap
}

// handedOver with the four signs read as they are meant. It is asked only of a reply that carries
// one of them, and only about words handedOver has let pass, so all it can do is add a hold.
const alsoHandedOver = (plain: string, at: number, end: number, closed: readonly [number, number][]): boolean => {
  if (closed.some(([from, to]) => at >= from && at < to)) return false
  if (counted(/^[ \t]*>/).test(plain.slice(plain.lastIndexOf('\n', at - 1) + 1, at))) return false
  if (counted(A_SKILL).test(plain.slice(end))) return false
  const intro = introOf(plain, at)
  if (intro && !counted(ADDRESSED).test(intro) && ((counted(NOT_DANS).test(intro) && !counted(NEEDS).test(intro)) || counted(PLAN_LABEL).test(intro) || counted(EXAMPLE).test(intro))) return false
  const [from, to] = sentenceSpan(plain, at, end)
  const sentence = plain.slice(from, to)
  if (counted(/\?\s*$/).test(sentence)) return false
  const aside = counted(/^[ \t]*\(([^)\n]*)\)/).exec(plain.slice(to))?.[1] ?? ''
  if (counted(EXAMPLE).test(sentence) || counted(EXAMPLE).test(aside)) return false
  const after = withoutAsides(plain.slice(end, to))
  const goesOn = goesOnAt(after)
  const clause = plain.slice(from, end) + (goesOn < 0 ? after : after.slice(0, goesOn))
  return !counted(OFFER).test(clause) && !counted(STANDING_BUT).test(clause) && !counted(WEB_BUT).test(clause)
}

// A code block is introduced by the last sentence of the line above it. The check above judges the
// whole line, so a sentence before that one, speaking of something else, lets the block pass ("You
// ran the first half. Paste the second:"). Asked only where the line holds such a sentence, or a
// web word naming something built for web addresses.
const alsoIntroduced = (line: string): boolean => {
  const sentence = line.slice(sentenceStart(line))
  if (sentence === line && !counted(WEB_GUARD).test(line)) return false
  return dansNow(line, line.length) && !counted(/^>/).test(line) && !counted(/\?\s*$/).test(line) && ![OFFER, PAST, WEB_BUT, EXAMPLE].some(rx => counted(rx).test(sentence))
}

const handed = (plain: string): Handed[] => {
  const blocks = fences(plain)
  const unclosed = neverClosed(plain, blocks)
  const closed = unclosed < 0 ? blocks : blocks.slice(0, -1)
  const signed = unclosed >= 0 || counted(ANYTHING_ELSE).test(plain) || counted(WEB_GUARD).test(plain) || counted(NEEDS).test(plain)
  const found: Handed[] = []
  // Where the last wording found for each command ends, and where its span does.
  const last = new Map<string, { end: number; to: number }>()
  // The same, for the wordings the check as it was holds.
  const lastBefore = new Map<string, { end: number; to: number }>()
  for (const [i, [rx, isDans]] of [...SAID_TO_DAN, ...ALSO_SAID_TO_DAN].entries()) {
    const own = i < SAID_TO_DAN.length
    for (const m of rx === IMPERATIVE ? imperatives(plain) : plain.matchAll(counted(rx))) {
      const at = m.index ?? 0
      const end = at + m[0].length
      const command = m[1] as string
      // A later wording of a command, inside the span of one the check as it was holds, is not
      // judged at all (#3891): its span ends where that one's does and starts no earlier, and its
      // command is already named, so whatever it was judged it would change no answer. Judged, a
      // sentence that hands one command over many times costs its square.
      const heldBefore = lastBefore.get(command)
      if (heldBefore && heldBefore.end <= at && end < heldBefore.to) continue
      if (!isDans(plain, at, m[0])) continue
      // Held when the check as it was holds it, or when a rule added since does: never the reverse.
      const before = own && handedOver(plain, at, end, blocks)
      if (!before) {
        // A later wording of a command inside the span already found for it names nothing new and
        // takes out no more words, so it is not judged: judged each time, a sentence that hands one
        // command over many times costs its square.
        const held = last.get(command)
        if (held && held.end <= at && end < held.to) continue
        const added = (!own && handedOver(plain, at, end, blocks)) || (signed && alsoHandedOver(plain, at, end, closed))
        if (!added) continue
      }
      const [from, to] = sentenceSpan(plain, at, end)
      found.push({ at, from, to, command, before })
      last.set(command, { end, to })
      if (before) lastBefore.set(command, { end, to })
    }
  }
  for (const m of plain.matchAll(counted(FENCED))) {
    const at = m.index ?? 0
    // Only a block's opening fence: a closing one followed by a line that starts with a command is not one.
    const block = blocks.find(([from]) => from === at)
    if (!block) continue
    // Judged by the line that introduces it: a block shown as something Claude ran, offered, already
    // typed, a web address or an example is not handed over.
    const { said, from } = leadIn(plain, at)
    const line = said.trim()
    const passes = line && (!dansNow(line, line.length) || counted(/^>/).test(line) || counted(/\?\s*$/).test(line) || [OFFER, PAST, WEB, EXAMPLE].some(rx => counted(rx).test(line)))
    if (passes && !alsoIntroduced(line)) continue
    // A block never closed is taken to end with its paragraph, so the words after it stay to be read.
    found.push({ at, from, to: at === unclosed ? paragraphEnd(plain, at) : block[1], command: m[1] as string, before: !passes })
  }
  return found.filter(f => counted(LOWER).test(f.command)).sort((a, b) => a.at - b.at)
}

// A curly apostrophe is one character, as the straight one is, so positions stay the same.
const straight = (text: string): string => text.replace(counted(/’/g), "'")

/** The slash commands `text` hands Dan to type, each once, in the order first handed over. */
export const typedCommands = (text: string): string[] => [...new Set(handed(straight(text)).map(f => f.command))]

// The sentence right after a hand over asking to be told that same command is done: "Tell me when
// it is done", "Tell me once it's loaded", "Tell me when you have run it". Its "it" can only be the
// command just handed over, so it is that step, not another (second review of pull request 3677). A
// report back on anything else ("when you have clicked **Approve**") is another step.
const REPORTS_BACK = /^\s+(?:please\s+)?tell me\s+(?:(?:when|once)\s+(?:it|that|this)\b|(?:when|once)\s+you(?:'ve| have)\s+(?:done|run|typed|finished)\s+(?:it|that|this)\b|(?:that\s+)?(?:it's|it is|that's|that it's|that it is)\s+(?:done|finished|loaded|in place)\b)[^.!?\n]*(?:[.!?](?=\s|$))?/i

/**
 * `text` without the words that hand over any of `commands`, so what is left can be asked whether
 * it hands Dan another step: one step gets one ask (review of pull request 3677). The words that hand
 * a command over are its sentence, or its code block and the line that introduces it, with the
 * sentence after them when that only asks to be told the command is done.
 */
export const apartFromTyped = (text: string, commands: readonly string[]): string => {
  const plain = straight(text)
  let left = ''
  let kept = 0
  const asked = handed(plain).filter(f => commands.includes(f.command))
  // #3865: a wording added since takes its words out only for a command the check as it was names
  // nowhere in the reply. For a command it does name, the words taken out are the ones it took out,
  // so another step in an added wording's sentence keeps the ask it had.
  const named = new Set(asked.filter(f => f.before).map(f => f.command))
  // In order, each span taken once: a sentence and the code block it introduces overlap.
  for (const f of asked.filter(f => f.before || !named.has(f.command)).sort((a, b) => a.from - b.from)) {
    if (f.from > kept) left += plain.slice(kept, f.from)
    kept = Math.max(kept, f.to + (counted(REPORTS_BACK).exec(plain.slice(f.to))?.[0].length ?? 0))
  }
  return left + plain.slice(kept)
}

const escaped = (s: string) => s.replace(counted(/[.*+?^${}()|[\]\\]/g), '\\$&')

/** Whether an unfinished step of `card` names `command`, in its title, value, actions or location. */
export const onCard = (card: StepsCard | null, command: string): boolean => {
  if (!card) return false
  const rx = new RegExp(`(?<![\\w/])${escaped(command)}${ENDS}`)
  return card.steps.some(s => {
    if (s.finished) return false
    const clicks = Array.isArray(s.clicks) ? s.clicks : s.clicks ? [s.clicks] : []
    return [s.title, s.value ?? '', s.location ?? '', ...clicks].some(t => counted(rx).test(t))
  })
}
