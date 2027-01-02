#!/bin/bash
# The bigger-is-better skill against the bigger is better guard's own code (claude-config#4178). The
# skill tells a session what to send the offer tool, and the tool refuses whatever is outside its
# lists, so prose that drifts from the code sends every session into a refusal. Each side is read
# from where it lives: the fixed lists, the tool's name and the check of an offer are imported
# from payload/mods/bigger-is-better/hooks/offer.ts, never copied here.
#   - The skill lists the kinds of work, and what the work is for, exactly as the tool takes them:
#     every entry word for word, none missing, none the tool would refuse.
#   - The skill names the offer tool as the mod registers it.
#   - The skill's example is an offer the guard accepts, with a picker the dialog shows whole.
#   - "Making an offer" names every field of the tool's schema, and writes as code no word that is
#     not a field, a listed value or a tool, so it cannot tell a session to send a field the tool
#     refuses.
#   - The limits it gives for the picker (columns, rows, characters) are the code's own numbers,
#     read from the mod and its copy of the shared check: it gives the rows every picker is held to
#     and the rows more this one may take, and no count of rows the code does not hold. The numbers
#     are held, never the sentence they stand in.
#   - "Before the first change" names the claim, cover and exempt tools as the mod registers them,
#     every field each takes and both reasons for an exemption word for word, writes as code
#     nothing else, and gives the small edit bar as hooks/passes.ts holds it.
#   - "When an agent builds" names the dispatch and claim tools as the mod registers them and every
#     field the dispatch tool takes, writes as code nothing else, and spells a reviewer's branch as
#     hooks/agents.ts holds it. Its "Nobody at the prompt" bullet sends a session nobody can answer
#     through the release route the dispatch tool takes, never on with no dispatch recorded.
#   - "A visual design settled in design rounds" names the design tool as the mod registers it and
#     every field it takes, and writes as code nothing else but the skill and the script it names.
#   - "An urgent patch" names the urgent tool as the mod registers it and every field it takes, and
#     "While Dan is away" the release tool and its fields; each writes as code nothing else but the
#     offer tool and, for the urgent patch, the source the guard's own question is asked under,
#     read from hooks/owed.ts. Wherever either hands the session a question the guard owes, it says
#     the question is asked once the session has recommended an answer.
#   - "The result" names the result tool as the mod registers it, every field and every label it
#     takes, read from hooks/results.ts, the recommend tool and its fields, read from
#     hooks/owed.ts, and the offer's field a deleted file is checked against; it writes as code
#     nothing else.
#   - "A better idea found mid-build" sends a session to the offer tool, and writes as code
#     nothing else.
#   - "A session with no offer tool" still has the two versions offered in a picker, the pick
#     recorded in the plan and the pull request description, and the guard's other tools said to
#     be missing too. It names a new session or a resume in a new process, and names
#     /reload-plugins only in a sentence that rules it out. It writes as code nothing else but the
#     offer tool, the picker's tool and those two commands (#4517).
#   - Every sentence in a Markdown file under payload/skills, or in payload/CLAUDE.md, that names a
#     tool of the mod not in hooks/feature.ts's UP_FRONT says to load it with ToolSearch (#4411).
set -u
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$DIR/.." && pwd)"
. "$ROOT/payload/hooks/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?
pass=0; fail=0
check(){   # $1 = name  $2 = "ok" or the evidence of failure
  if [ "$2" = ok ]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1: $2"; fi
}

if ! command -v node >/dev/null 2>&1; then
  echo "FAIL: node is not installed, so the skill could not be read against the bigger is better guard's code"
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
fi

TMP="$(mktemp -d "${TMPDIR:-/tmp}/test-bigger-is-better-skill.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
EXPECTED=21

cat >"$TMP/run.mjs" <<'JS'
import { existsSync, readFileSync } from 'node:fs'
const [offerPath, skillPath, shownPath, passesPath, agentsPath, wholePath] = process.argv.slice(2)
const O = await import(offerPath)
const K = await import(shownPath)
const skill = readFileSync(wholePath, 'utf8')
const say = (name, ok, evidence) => console.log(ok ? `PASS\t${name}` : `FAIL\t${name}\t${evidence}`)
let n = 0
// The entries the skill lists under a field of the tool: the list items straight after its line,
// at the indent of the first of them, so the next field's own line ends the list.
const listed = (field) => {
  const lines = skill.split('\n')
  const at = lines.findIndex(l => l.includes('`' + field + '`, one of:'))
  if (at === -1) return null
  const out = []
  let indent
  for (const l of lines.slice(at + 1)) {
    const m = /^(\s+)- (.*)$/.exec(l)
    if (!m || (indent !== undefined && m[1] !== indent)) break
    indent = m[1]
    out.push(m[2])
  }
  return out
}
for (const [field, list, what] of [['kindOfWork', O.KINDS_OF_WORK, 'the kinds of work'], ['whatItIsFor', O.WHAT_IT_IS_FOR, 'what the work is for']]) {
  n++
  const got = listed(field)
  say(`the skill lists ${what} exactly as the tool takes them, every entry word for word`, got !== null && JSON.stringify(got) === JSON.stringify([...list]), `the tool takes ${JSON.stringify([...list])}; the skill lists ${JSON.stringify(got)}`)
}
{
  n++
  say('the skill names the offer tool as the mod registers it', skill.includes('`' + O.OFFER_TOOL + '`'), `the tool is ${O.OFFER_TOOL}, and the skill does not name it`)
}
{
  n++
  const blocks = [...skill.matchAll(/```json\n([\s\S]*?)\n```/g)].map(m => m[1])
  let verdict = `the skill holds ${blocks.length} json examples, and one is expected`
  if (blocks.length === 1) {
    try {
      const input = JSON.parse(blocks[0])
      const problem = O.offerProblem(input)
      const fault = problem === undefined ? O.pickerFault(O.readOffer(input)) : undefined
      verdict = problem ?? fault ?? 'ok'
    } catch (err) {
      verdict = `it could not be read: ${err instanceof Error ? err.message : String(err)}`
    }
  }
  say("the skill's example is an offer the guard accepts, with a picker the dialog shows whole", verdict === 'ok', String(verdict).replace(/\s+/g, ' '))
}
// "Making an offer" up to its example: the part that says what to send.
const from = skill.indexOf('\n## Making an offer\n')
const to = from === -1 ? -1 : skill.indexOf('\n### An example', from)
const making = to === -1 ? '' : skill.slice(from, to)
{
  n++
  const fields = new Set()
  const walk = (schema) => {
    for (const [name, inner] of Object.entries(schema?.properties ?? {})) {
      fields.add(name)
      walk(inner)
    }
  }
  walk(O.OFFER_SCHEMA)
  const ticked = [...making.matchAll(/`([^`\n]+)`/g)].map(m => m[1])
  const taken = new Set([...fields, ...O.CEILING_LABELS, ...O.RECOMMENDED, ...O.DIRECTIONS, O.OFFER_TOOL, 'AskUserQuestion'])
  const refused = [...new Set(ticked.filter(t => !taken.has(t)))]
  const unnamed = [...fields].filter(f => !ticked.includes(f))
  say(
    'the skill names every field the tool takes, and writes as code nothing the tool would refuse',
    making !== '' && fields.size > 0 && refused.length === 0 && unnamed.length === 0,
    making === '' ? 'the skill has no "Making an offer" section ending at its example' : `written as code and not a field, a listed value or a tool: ${JSON.stringify(refused)}; fields the skill never names: ${JSON.stringify(unnamed)}`,
  )
}
{
  n++
  // The rows are held as numbers, in whatever sentence gives them: every count of rows the section
  // writes in figures is one the code holds, and the two that bound a picker are both there.
  const held = { 'every picker': K.MAX_QUESTION_ROWS, 'more for this picker': K.MAX_SPARE_ROWS, 'the window': O.WINDOW_ROWS, 'the picker of two versions': O.TWO_VERSION_ROWS }
  const numbers = Object.values(held)
  const given = [...making.matchAll(/\b(\d+) (?:more )?rows?\b/g)].map(m => Number(m[1]))
  const wants = [`${K.QUESTION_COLUMNS} columns`, `${K.MAX_QUESTION.toLocaleString('en-US')} characters`]
  const missing = wants.filter(w => !making.includes(w))
  const ungiven = [K.MAX_QUESTION_ROWS, K.MAX_SPARE_ROWS].filter(x => !given.includes(x))
  const unheld = [...new Set(given.filter(x => !numbers.includes(x)))]
  say(
    "the skill gives the picker's limits as the code holds them",
    making !== '' && numbers.every(x => Number.isInteger(x) && x > 0) && missing.length === 0 && ungiven.length === 0 && unheld.length === 0,
    `the code holds, in rows, ${JSON.stringify(held)}, with ${K.QUESTION_COLUMNS} columns and ${K.MAX_QUESTION} characters; the skill lacks ${JSON.stringify(missing)}, gives no count of ${JSON.stringify(ungiven)} rows in figures, and gives ${JSON.stringify(unheld)} rows, which the code holds as no limit`,
  )
}
// "Before the first change" up to the next section: the part that says how a pick or an exemption
// is put on record for the branch about to change.
const P = await import(passesPath)
const start = skill.indexOf('\n## Before the first change\n')
const end = start === -1 ? -1 : skill.indexOf('\n## ', start + 1)
const before = start === -1 ? '' : skill.slice(start, end === -1 ? undefined : end)
{
  n++
  const tools = [P.CLAIM_TOOL, P.COVER_TOOL, P.EXEMPT_TOOL]
  const unnamed = tools.filter(t => !before.includes('`' + t + '`'))
  say(
    'the skill names the claim, cover and exempt tools as the mod registers them',
    before !== '' && tools.every(t => typeof t === 'string' && t.startsWith('mcp__')) && unnamed.length === 0,
    before === '' ? 'the skill has no "Before the first change" section' : `the skill does not name ${JSON.stringify(unnamed)}`,
  )
}
{
  n++
  const fields = new Set([P.CLAIM_SCHEMA, P.COVER_SCHEMA, P.EXEMPT_SCHEMA].flatMap(s => Object.keys(s?.properties ?? {})))
  const ticked = [...before.matchAll(/`([^`\n]+)`/g)].map(m => m[1])
  const taken = new Set([...fields, ...P.EXEMPT_REASONS, P.CLAIM_TOOL, P.COVER_TOOL, P.EXEMPT_TOOL, O.OFFER_TOOL])
  const refused = [...new Set(ticked.filter(t => !taken.has(t)))]
  const unnamed = [...fields, ...P.EXEMPT_REASONS].filter(f => !ticked.includes(f))
  const bar = P.SMALL_EDIT_TEST_BAR
  const counts = [...before.matchAll(/\b(\d+) (files|changed lines)\b/g)].map(m => `${m[1]} ${m[2]}`)
  const wants = [`${bar?.files} files`, `${bar?.lines} changed lines`]
  const wrong = counts.filter(c => !wants.includes(c))
  const missing = wants.filter(c => !counts.includes(c))
  say(
    'the skill names every field of the three tools and both reasons for an exemption as the tools take them, and gives the small edit bar as the code holds it',
    before !== '' && fields.size > 0 && P.EXEMPT_REASONS.length > 0 && refused.length === 0 && unnamed.length === 0 && wrong.length === 0 && missing.length === 0,
    before === ''
      ? 'the skill has no "Before the first change" section'
      : `written as code and not a field, a reason or a tool: ${JSON.stringify(refused)}; never named: ${JSON.stringify(unnamed)}; counts the code does not hold: ${JSON.stringify(wrong)}; the bar's counts not given: ${JSON.stringify(missing)}`,
  )
}
// "When an agent builds" up to the next section: the part that says how a job handed to an agent is
// put under Dan's pick.
const A = await import(agentsPath)
const agentsStart = skill.indexOf('\n## When an agent builds\n')
const agentsEnd = agentsStart === -1 ? -1 : skill.indexOf('\n## ', agentsStart + 1)
const building = agentsStart === -1 ? '' : skill.slice(agentsStart, agentsEnd === -1 ? undefined : agentsEnd)
{
  n++
  const fields = new Set()
  const walk = (schema) => {
    for (const [name, inner] of Object.entries(schema?.properties ?? {})) {
      fields.add(name)
      walk(inner)
    }
  }
  walk(A.DISPATCH_SCHEMA)
  const tools = [A.DISPATCH_TOOL, P.CLAIM_TOOL]
  const ticked = [...building.matchAll(/`([^`\n]+)`/g)].map(m => m[1])
  const taken = new Set([...fields, ...P.EXEMPT_REASONS, ...tools, P.COVER_TOOL, O.OFFER_TOOL, A.REVIEWER_BRANCH_SHAPE])
  const refused = [...new Set(ticked.filter(t => !taken.has(t)))]
  const unnamed = [...fields, ...tools, A.REVIEWER_BRANCH_SHAPE].filter(f => !ticked.includes(f))
  say(
    'the skill names the dispatch and claim tools, every field the dispatch tool takes, and a reviewer branch as the guard holds it',
    building !== '' && fields.size > 0 && tools.every(t => typeof t === 'string' && t.startsWith('mcp__')) && typeof A.REVIEWER_BRANCH_SHAPE === 'string' && refused.length === 0 && unnamed.length === 0,
    building === '' ? 'the skill has no "When an agent builds" section' : `written as code and not a field, a reason, a tool or the branch shape: ${JSON.stringify(refused)}; never named: ${JSON.stringify(unnamed)}`,
  )
}
// The "Nobody at the prompt" bullet, up to the next bullet: a session nobody can answer dispatches
// through the release route the dispatch tool takes, never on with nothing recorded.
{
  n++
  const at = building.indexOf('- **Nobody at the prompt.**')
  const next = at === -1 ? -1 : building.indexOf('\n- **', at + 1)
  const bullet = at === -1 ? '' : building.slice(at, next === -1 ? undefined : next)
  const routed = A.DISPATCH_ROUTES.some(r => r.field === 'released') && bullet.includes('`released`')
  const unrecorded = /no dispatch recorded|no claim made/.test(bullet)
  say(
    'the skill sends a session with nobody at the prompt through the release route, never on with no dispatch recorded',
    bullet !== '' && routed && !unrecorded,
    bullet === '' ? 'the skill has no "Nobody at the prompt" bullet under "When an agent builds"' : `names the release route: ${routed}; says nothing is recorded: ${unrecorded}`,
  )
}
// "A visual design settled in design rounds" up to the next section, or the end: the part that
// says how the pick a settled design records is bound.
const D = await import(passesPath.replace(/passes\.ts$/, 'design.ts'))
{
  n++
  const at = skill.indexOf('\n## A visual design settled in design rounds\n')
  const to = at === -1 ? -1 : skill.indexOf('\n## ', at + 1)
  const settled = at === -1 ? '' : skill.slice(at, to === -1 ? undefined : to)
  const fields = Object.keys(D.DESIGN_SCHEMA?.properties ?? {})
  const ticked = [...settled.matchAll(/`([^`\n]+)`/g)].map(m => m[1])
  const taken = new Set([...fields, D.DESIGN_TOOL, 'design-rounds', 'make-settled.py'])
  const refused = [...new Set(ticked.filter(t => !taken.has(t)))]
  const unnamed = [D.DESIGN_TOOL, ...fields].filter(f => !ticked.includes(f))
  say(
    'the skill names the design tool as the mod registers it and every field it takes, and writes as code nothing else',
    settled !== '' && typeof D.DESIGN_TOOL === 'string' && D.DESIGN_TOOL.startsWith('mcp__') && fields.length > 0 && refused.length === 0 && unnamed.length === 0,
    settled === '' ? 'the skill has no "A visual design settled in design rounds" section' : `written as code and not a field, the tool or a named file: ${JSON.stringify(refused)}; never named: ${JSON.stringify(unnamed)}`,
  )
}
// The two sections on a job that goes ahead with no pick of Dan's: each up to the next section.
const W = await import(passesPath.replace(/passes\.ts$/, 'owed.ts'))
const section = (title) => {
  const at = skill.indexOf(`\n## ${title}\n`)
  if (at === -1) return ''
  const next = skill.indexOf('\n## ', at + 1)
  return skill.slice(at, next === -1 ? undefined : next)
}
for (const [title, toolName, schema, more] of [
  ['An urgent patch', W.URGENT_TOOL, W.URGENT_SCHEMA, ['metadata', `{"source": "${W.OWED_SOURCE}:"}`]],
  ['While Dan is away', W.RELEASE_TOOL, W.RELEASE_SCHEMA, []],
]) {
  n++
  const body = section(title)
  const fields = Object.keys(schema?.properties ?? {})
  const ticked = [...body.matchAll(/`([^`\n]+)`/g)].map(m => m[1])
  const taken = new Set([...fields, toolName, O.OFFER_TOOL, ...more])
  const refused = [...new Set(ticked.filter(t => !taken.has(t)))]
  const unnamed = [toolName, ...fields, ...more].filter(f => !ticked.includes(f))
  say(
    `"${title}" names its tool as the mod registers it and every field it takes, and writes as code nothing else`,
    body !== '' && typeof toolName === 'string' && toolName.startsWith('mcp__') && fields.length > 0 && typeof W.OWED_SOURCE === 'string' && refused.length === 0 && unnamed.length === 0,
    body === '' ? `the skill has no "${title}" section` : `written as code and not a field, the tool or the offer tool: ${JSON.stringify(refused)}; never named: ${JSON.stringify(unnamed)}`,
  )
}
// The guard holds a question it owes (the deeper fix, the on return question) until the session has
// recommended an answer, so a step or paragraph of the two sections that hands the session such a
// question to ask says it waits for that first. Each section is read in its numbered steps and its
// paragraphs, and each that names AskUserQuestion or a question handed over is held.
{
  n++
  const handing = /AskUserQuestion|question to ask|hands? (you|back)\b[^.]*question/
  const blocks = (body) => body.split(/\n(?=\d+\. )|\n\s*\n/).map(b => b.replace(/\s+/g, ' ').trim()).filter(b => b !== '')
  const seen = {}
  const missing = []
  for (const title of ['An urgent patch', 'While Dan is away']) {
    const held = blocks(section(title)).filter(b => handing.test(b))
    seen[title] = held.length
    missing.push(...held.filter(b => !/recommend/.test(b)).map(b => `${title}: ${b.slice(0, 90)}`))
  }
  say(
    '"An urgent patch" and "While Dan is away" say, wherever they hand the session a question the guard owes, that it is asked once the session has recommended an answer',
    Object.values(seen).every(c => c > 0) && missing.length === 0,
    `steps or paragraphs that hand over a question seen in each section: ${JSON.stringify(seen)}; those that never say it waits for the recommendation: ${JSON.stringify(missing)}`,
  )
}
// "The result": how what a job came to is put on record beside what its bigger version promised.
const Z = await import(passesPath.replace(/passes\.ts$/, 'results.ts'))
{
  n++
  const body = section('The result')
  const fields = Object.keys(Z.RESULT_SCHEMA?.properties ?? {})
  const labels = Z.RESULT_SCHEMA?.properties?.label?.enum ?? []
  // What one part of a promise in words holds, and the marks a part takes.
  const part = Z.RESULT_SCHEMA?.properties?.parts?.items?.properties ?? {}
  const partFields = Object.keys(part)
  const marks = part.mark?.enum ?? []
  // The offer's field a deleted file is checked against, named as the offer tool takes it.
  const removes = 'removesPaths' in (O.OFFER_SCHEMA?.properties?.bigger?.properties ?? {}) ? ['removesPaths'] : []
  // The tool that gives the session's recommendation on a result's question, and its fields.
  const advising = Object.keys(W.RECOMMEND_SCHEMA?.properties ?? {})
  const ticked = [...body.matchAll(/`([^`\n]+)`/g)].map(m => m[1])
  const taken = new Set([...fields, ...labels, ...partFields, ...marks, ...removes, Z.RESULT_TOOL, W.RECOMMEND_TOOL, ...advising])
  const refused = [...new Set(ticked.filter(t => !taken.has(t)))]
  const unnamed = [Z.RESULT_TOOL, ...fields, ...labels, ...partFields, ...marks, 'removesPaths', W.RECOMMEND_TOOL, ...advising].filter(f => !ticked.includes(f))
  say(
    '"The result" names the result tool and the recommend tool as the mod registers them, every field and label they take, what a part of a promise in words holds and the marks it takes, and the offer\'s removesPaths, and writes as code nothing else',
    body !== '' &&
      partFields.length > 0 &&
      marks.length > 0 &&
      typeof Z.RESULT_TOOL === 'string' &&
      Z.RESULT_TOOL.startsWith('mcp__') &&
      typeof W.RECOMMEND_TOOL === 'string' &&
      W.RECOMMEND_TOOL.startsWith('mcp__') &&
      fields.length > 0 &&
      labels.length > 0 &&
      advising.length > 0 &&
      removes.length === 1 &&
      refused.length === 0 &&
      unnamed.length === 0,
    body === '' ? 'the skill has no "The result" section' : `written as code and not a field, a label, a tool or the offer's removesPaths: ${JSON.stringify(refused)}; never named: ${JSON.stringify(unnamed)}; the offer tool takes removesPaths for its bigger version: ${removes.length === 1}`,
  )
}
// "An exempt pairing": the tool that builds under one or has Dan asked, the list, and the review.
const G = await import(passesPath.replace(/passes\.ts$/, 'pairings.ts'))
const V = await import(passesPath.replace(/passes\.ts$/, 'review.ts'))
{
  n++
  const body = section('An exempt pairing')
  const fields = Object.keys(G.PAIRING_SCHEMA?.properties ?? {})
  const asks = G.PAIRING_SCHEMA?.properties?.asking?.enum ?? []
  const scriptPath = passesPath.replace(/mods\/bigger-is-better\/hooks\/passes\.ts$/, 'hooks/lib/bigger-is-better-review.mjs')
  const script = existsSync(scriptPath) ? readFileSync(scriptPath, 'utf8') : ''
  // The command is the one the weekly line hands Dan, and it names the script where it is installed.
  const command = typeof V.REVIEW_COMMAND === 'string' && V.REVIEW_COMMAND.endsWith(' ~/.claude/hooks/lib/bigger-is-better-review.mjs') ? [V.REVIEW_COMMAND] : []
  const since = script.includes("'--since'") ? ['--since'] : []
  const named = [V.PAIRING_TOOL, ...fields, ...asks, G.PAIRINGS_IN_REPO, ...command, ...since]
  const ticked = [...body.matchAll(/`([^`\n]+)`/g)].map(m => m[1])
  const taken = new Set([...named, O.OFFER_TOOL])
  const refused = [...new Set(ticked.filter(t => !taken.has(t)))]
  const unnamed = named.filter(f => !ticked.includes(f))
  say(
    '"An exempt pairing" names the pairing tool as the mod registers it, every field and ask it takes, the committed list and the review command, and writes as code nothing else',
    body !== '' && typeof V.PAIRING_TOOL === 'string' && V.PAIRING_TOOL.startsWith('mcp__') && fields.length > 0 && asks.length > 0 && typeof G.PAIRINGS_IN_REPO === 'string' && command.length === 1 && since.length === 1 && refused.length === 0 && unnamed.length === 0,
    body === '' ? 'the skill has no "An exempt pairing" section' : `written as code and not a field, an ask, the tool, the list or the review command: ${JSON.stringify(refused)}; never named: ${JSON.stringify(unnamed)}; the review command reads from the mod: ${command.length === 1}; the script takes --since: ${since.length === 1}`,
  )
}
{
  n++
  const body = section('A better idea found mid-build')
  const ticked = [...body.matchAll(/`([^`\n]+)`/g)].map(m => m[1])
  const refused = [...new Set(ticked.filter(t => t !== O.OFFER_TOOL))]
  say(
    '"A better idea found mid-build" sends a session to the offer tool, and writes as code nothing else',
    body !== '' && ticked.includes(O.OFFER_TOOL) && refused.length === 0,
    body === '' ? 'the skill has no "A better idea found mid-build" section' : `written as code and not the offer tool: ${JSON.stringify(refused)}; names the offer tool: ${ticked.includes(O.OFFER_TOOL)}`,
  )
}
// "A session with no offer tool": a session whose process started before the mod was installed
// runs none of the guard, so the skill is the only thing that tells it what to do (#4517). It still
// offers the two versions, records the pick where no guard stores it, and names the step that
// brings the guard back, with /reload-plugins named only to rule it out.
{
  n++
  const body = section('A session with no offer tool')
  const ticked = [...body.matchAll(/`([^`\n]+)`/g)].map(m => m[1])
  const taken = new Set([O.OFFER_TOOL, 'AskUserQuestion', 'claude --resume', '/reload-plugins'])
  const refused = [...new Set(ticked.filter(t => !taken.has(t)))]
  const unnamed = [...taken].filter(t => !ticked.includes(t))
  const flat = body.replace(/\s+/g, ' ')
  const lacks = ['tool search', 'two versions', 'in his words', 'the plan', 'pull request description', "guard's other tools are missing", 'new session', 'new process'].filter(w => !flat.includes(w))
  // Every sentence that names the reload command rules it out: none sends a session to it.
  const sent = flat.split(/(?<=[.!?])\s+/).filter(s => s.includes('/reload-plugins') && !/\bnever\b/.test(s))
  say(
    '"A session with no offer tool" still offers the two versions in a picker, records the pick in the plan and the pull request description, and names a new session or a resume, never /reload-plugins',
    body !== '' && refused.length === 0 && unnamed.length === 0 && lacks.length === 0 && sent.length === 0,
    body === '' ? 'the skill has no "A session with no offer tool" section' : `written as code and not expected: ${JSON.stringify(refused)}; never named: ${JSON.stringify(unnamed)}; lacks: ${JSON.stringify(lacks)}; sends a session to /reload-plugins: ${JSON.stringify(sent)}`,
  )
}
// Every skill or rule file in the payload that names a tool of the mod that loads on demand says,
// in the same sentence, to load it with ToolSearch: a session told to call a tool it has not
// loaded spends a failed call finding out (#4411). The tools shown up front are read from the mod.
{
  n++
  const F = await import(passesPath.replace(/passes\.ts$/, 'feature.ts'))
  const { readdirSync } = await import('node:fs')
  const { join } = await import('node:path')
  const payload = skillPath.replace(/\/skills\/bigger-is-better\/SKILL\.md$/, '')
  const files = [join(payload, 'CLAUDE.md')]
  const walk = (dir) => {
    for (const e of readdirSync(dir, { withFileTypes: true })) {
      if (e.isDirectory()) walk(join(dir, e.name))
      else if (e.name.endsWith('.md')) files.push(join(dir, e.name))
    }
  }
  walk(join(payload, 'skills'))
  const upFront = F.UP_FRONT instanceof Set ? F.UP_FRONT : undefined
  const bare = []
  let named = 0
  for (const file of files) {
    if (upFront === undefined) break
    const text = readFileSync(file, 'utf8')
    for (const sentence of text.split(/(?<=[.!?])\s+|\n\s*\n|\n\s*(?=- |\d+\. )/)) {
      const tools = [...sentence.matchAll(/mcp__bigger-is-better__(\w+)/g)].map(m => m[1]).filter(t => !upFront.has(t))
      if (tools.length === 0) continue
      named++
      if (!sentence.includes('ToolSearch')) bare.push(`${file.slice(payload.length + 1)}: ${sentence.replace(/\s+/g, ' ').slice(0, 160)}`)
    }
  }
  say(
    'every sentence in the payload that names a tool of the mod loading on demand says to load it with ToolSearch',
    upFront !== undefined && named > 0 && bare.length === 0,
    upFront === undefined ? 'hooks/feature.ts exports no UP_FRONT set of the tools shown up front' : named === 0 ? 'no sentence names a tool that loads on demand, so the check saw nothing' : `named without ToolSearch: ${JSON.stringify(bare)}`,
  )
}
{
  const S = await import(offerPath.replace(/offer\.ts$/, 'standing-answers.ts'))
  const code = (S.MACHINE_TIME_GROUPS ?? []).map(([says, phrases]) => [says, [...phrases].sort()])
  const lines = skill.split('\n')
  const at = lines.indexOf('### Wording a cost of machine time')
  const end = lines.findIndex((l, i) => i > at && /^#{2,3} /.test(l))
  const items = at === -1 ? [] : lines.slice(at + 1, end === -1 ? undefined : end).join('\n').split(/\n(?=- )/).filter(item => item.startsWith('- ')).map(item => item.split('\n\n')[0].replace(/\s+/g, ' '))
  const listed = items.map(item => [item.replace(/^- ([^:]*): .*$/, '$1'), item.replace(/^- [^:]*: /, '').split(', ')])
  const faultsOf = groups => {
    const faults = []
    for (const [says, phrases] of code) {
      const group = groups.find(([label]) => label === says)
      if (group === undefined) {
        faults.push(`it has no group "${says}"`)
        continue
      }
      const missing = phrases.filter(phrase => !group[1].includes(phrase))
      const extra = group[1].filter((phrase, i) => !phrases.includes(phrase) || group[1].indexOf(phrase) !== i)
      if (missing.length > 0 || extra.length > 0) faults.push(`under "${says}" it leaves out ${JSON.stringify(missing)} and lists ${JSON.stringify(extra)}, which the guard does not read there`)
    }
    for (const [label] of groups) if (!code.some(([says]) => says === label)) faults.push(`it has a group "${label}" the guard does not have`)
    return faults
  }
  n++
  const faults = faultsOf(listed)
  say(
    'the skill lists the words a cost of machine time may hold exactly as the guard reads them, each phrase under its own group, none missing and none more',
    code.length > 10 && faults.length === 0,
    code.length > 10 ? faults.join('; ') : `the guard gives ${code.length} groups of words, so the check saw nothing`,
  )
  n++
  const singly = groups => [...new Set(groups.flatMap(([, phrases]) => phrases).flatMap(phrase => phrase.split(' ')))].sort().join(' ')
  const from = listed.findIndex(([, phrases], i) => phrases.some(phrase => listed.some(([, others], j) => j !== i && !others.includes(phrase))))
  const word = from === -1 ? undefined : listed[from][1].find(phrase => listed.some(([, others], j) => j !== from && !others.includes(phrase)))
  const to = listed.findIndex(([, others], j) => j !== from && !others.includes(word))
  const moved = listed.map(([label, phrases], i) => [label, i === from ? phrases.filter(phrase => phrase !== word) : i === to ? [...phrases, word] : phrases])
  const two = listed.flatMap(([, phrases]) => phrases).find(phrase => phrase.split(' ').length === 2 && phrase.split(' ')[0] !== phrase.split(' ')[1])
  const swapped = listed.map(([label, phrases]) => [label, phrases.map(phrase => (phrase === two ? phrase.split(' ').reverse().join(' ') : phrase))])
  const twice = listed.flatMap(([, phrases]) => phrases).find(phrase => listed.filter(([, others]) => others.includes(phrase)).length > 1)
  const first = listed.findIndex(([, phrases]) => phrases.includes(twice))
  const dropped = listed.map(([label, phrases], i) => [label, i === first ? phrases.filter(phrase => phrase !== twice) : phrases])
  const controls = [
    [`"${word}" moved to another group`, moved],
    [`"${two}" with its words swapped`, swapped],
    [`"${twice}" dropped from one of the groups that hold it`, dropped],
  ]
  const passed = controls.filter(([, groups]) => faultsOf(groups).length === 0).map(([what]) => what)
  const unlike = controls.filter(([, groups]) => singly(groups) !== singly(listed)).map(([what]) => what)
  say(
    'that check refuses a word moved to another group, a phrase with its words swapped and a word dropped from one of the groups that hold it, each of which leaves the set of single words as it was',
    faults.length === 0 && word !== undefined && two !== undefined && twice !== undefined && passed.length === 0 && unlike.length === 0,
    faults.length > 0 ? 'the skill and the guard differ before any change is made, so this check saw nothing' : word === undefined || two === undefined || twice === undefined ? 'the skill lists no word to move, no phrase of two words or no word held by two groups, so the check saw nothing' : `passed with ${JSON.stringify(passed)}; changed the set of single words: ${JSON.stringify(unlike)}`,
  )
}
console.log(`DONE\t${n}`)
JS

if ! python3 "$ROOT/payload/hooks/lib/skill-audit.py" whole "$ROOT/payload/skills/bigger-is-better" >"$TMP/whole.md" 2>"$TMP/whole.err"; then
  echo "FAIL: the skill could not be put back together with the parts beside it: $(cat "$TMP/whole.err" "$TMP/whole.md" | tail -3)"
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
fi
out="$(node --experimental-strip-types --no-warnings "$TMP/run.mjs" "$ROOT/payload/mods/bigger-is-better/hooks/offer.ts" "$ROOT/payload/skills/bigger-is-better/SKILL.md" "$ROOT/payload/mods/bigger-is-better/hooks/mod-kit/shown.ts" "$ROOT/payload/mods/bigger-is-better/hooks/passes.ts" "$ROOT/payload/mods/bigger-is-better/hooks/agents.ts" "$TMP/whole.md" 2>&1)"; rc=$?
if [ "$rc" -ne 0 ]; then
  check "the skill was read against the guard's code under node" "exit=$rc out=$out"
else
  seen=0
  while IFS=$'\t' read -r verdict name evidence; do
    case "$verdict" in
      PASS) seen=$((seen + 1)); check "$name" ok ;;
      FAIL) seen=$((seen + 1)); check "$name" "$evidence" ;;
    esac
  done <<<"$out"
  done_line="$(printf '%s\n' "$out" | grep -c "^DONE	$EXPECTED\$")"
  # Judged by the count run against the count expected, so a check that never ran is a failure.
  [ "$seen" -eq "$EXPECTED" ] && [ "$done_line" -eq 1 ] && check "all $EXPECTED checks ran" ok || check "all $EXPECTED checks ran" "$seen ran: $out"
fi

echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
