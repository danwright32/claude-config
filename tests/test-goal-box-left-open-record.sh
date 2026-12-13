#!/usr/bin/env bash
# The Goal accomplished box's reading of a pull request Dan chose to leave open, held to scope
# modes' own code (claude-config#4197).
#
# scope modes' leave_pr_open keeps Dan's answer in scope modes' own state, and winding down counts
# the pull request settled by it. The goal box reads the same record to decide whether an open pull
# request still holds the box. A mod cannot import another mod's files, so the rule both ask lives
# once in mod-kit (hooks/leftasis.ts) and each keeps a copy, and the box's suite feeds it the record
# from a stand in. This suite runs scope modes' real writer and rule against the box's reading, and
# fails when:
#
#   either mod's copy of the rule is missing, empty or not mod-kit's own bytes, does not import it,
#     or writes the rule out again beside the import;
#   the state key the goal box reads is not the one scope modes writes its record under, or is not
#     under the name scope modes is loaded as;
#   the tool the box's refusal names is not the one scope modes registers;
#   the record scope modes makes for "Leave it open" is not one the box reads whole;
#   the box counts an open pull request left by Dan's choice where winding down's own rule does not,
#     or the other way round, over every pairing of repository spelling, number, commit and kind of
#     record below.
#
# A verdict that is not a plain yes or no from either side is a failure, and so is a table in which
# the two never both say yes or never both say no: two rules that answer nothing agree on everything.
# Seen to fail with each side changed in a scratch copy of the tree (L1).
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$HERE/.." && pwd)"
. "$ROOT/payload/hooks/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

if ! command -v node >/dev/null 2>&1; then
  echo "FAIL: node is not installed, so the mods' own code could not be run"
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
fi

node --experimental-strip-types --no-warnings --input-type=module - "$ROOT" <<'JS'
import { readFileSync } from 'node:fs'
import { join } from 'node:path'
import { pathToFileURL } from 'node:url'

const root = process.argv[2]
let passed = 0
let failed = 0
const check = (what, problem) => {
  if (problem) {
    failed += 1
    console.log(`FAIL: ${what} (${problem})`)
  } else {
    passed += 1
    console.log(`PASS: ${what}`)
  }
}
const done = () => {
  console.log(`SUITE-RESULT passed=${passed} failed=${failed}`)
  process.exit(failed ? 1 : 0)
}
const textOf = rel => {
  try {
    return readFileSync(join(root, rel), 'utf8')
  } catch {
    return ''
  }
}
const load = async rel => {
  try {
    return await import(pathToFileURL(join(root, rel)).href)
  } catch (err) {
    return { unloaded: String(err && err.message ? err.message : err).split('\n')[0] }
  }
}
const said = v => JSON.stringify(v)

const SCOPE_REGISTER = 'payload/mods/scope-modes/hooks/register.ts'
const BOX_REGISTER = 'payload/mods/goal-box/hooks/register.ts'
const scope = await load('payload/mods/scope-modes/hooks/winddown.ts')
const box = await load('payload/mods/goal-box/hooks/box.ts')
for (const [name, mod, needs] of [
  ["scope modes' winddown.ts", scope, ['choiceFor', 'leftByChoice']],
  ["the goal box's box.ts", box, ['leftAsIsOf', 'openPrSays']],
]) {
  const missing = mod.unloaded ? [] : needs.filter(n => typeof mod[n] !== 'function')
  check(`${name} loads and still has what this suite runs`, mod.unloaded ? `it did not load: ${mod.unloaded}` : missing.length ? `no ${missing.join(', ')}` : null)
}
if (failed) done()

// ---- One rule, kept once ----
const KIT = 'payload/mods/mod-kit/hooks/leftasis.ts'
const kitText = textOf(KIT)
check("mod-kit holds the rule for a pull request left as it is", /^export const choiceFor = /m.test(kitText) && /^export const leftByChoice = /m.test(kitText) ? null : `${KIT} is missing, or exports no choiceFor and leftByChoice`)
for (const [whose, copy, user] of [
  ['scope modes', 'payload/mods/scope-modes/hooks/mod-kit/leftasis.ts', 'payload/mods/scope-modes/hooks/winddown.ts'],
  ['the goal box', 'payload/mods/goal-box/hooks/mod-kit/leftasis.ts', 'payload/mods/goal-box/hooks/box.ts'],
]) {
  const copied = textOf(copy)
  check(`${whose} keeps mod-kit's rule byte for byte`, kitText && copied && copied === kitText ? null : !kitText ? `${KIT} could not be read` : !copied ? `${copy} is missing or empty` : `${copy} differs from ${KIT}`)
  const source = textOf(user)
  const imports = /^import \{[^}\n]*\bchoiceFor\b[^}\n]*\bleftByChoice\b[^}\n]*\} from '\.\/mod-kit\/leftasis\.ts'$/m.test(source)
  check(`${whose} asks that rule`, imports ? null : `${user} does not import choiceFor and leftByChoice from ./mod-kit/leftasis.ts`)
  const own = /\b(?:const|function) (?:choiceFor|leftByChoice)\b/.exec(source)
  check(`${whose} writes no rule of its own beside it`, source && !own ? null : !source ? `${user} could not be read` : `${user} defines "${own[0]}" itself`)
}

// ---- The state key, and the tool the refusal names ----
const refOf = (source, name) => {
  const m = new RegExp(`^const ${name} = \\{ plugin: '([^']+)', key: '([^']+)' \\} as const$`, 'm').exec(source)
  return m ? { plugin: m[1], key: m[2] } : null
}
const scopeSource = textOf(SCOPE_REGISTER)
const boxSource = textOf(BOX_REGISTER)
let scopeName = ''
try {
  scopeName = JSON.parse(textOf('payload/mods/scope-modes/.claude-plugin/plugin.json')).name
} catch {
  scopeName = ''
}
check('scope modes says what name it is loaded under', typeof scopeName === 'string' && scopeName ? null : 'its plugin.json names none')
const WRITES = 'setLeft: (all, ifVersion) => $.state.set(leftOpenRef, all, { ifVersion })'
const READS = 'leftAsIsOf((await $.state.get(leftOpenRef as never)).value'
const w = refOf(scopeSource, 'leftOpenRef')
const r = refOf(boxSource, 'leftOpenRef')
check('scope modes writes the pull requests Dan left as they are under a key this suite can read', w && scopeSource.includes(WRITES) ? null : `leftOpenRef, or its write ${said(WRITES)}, is not in ${SCOPE_REGISTER} as this suite reads it`)
check('the goal box reads them under a key this suite can read', r && boxSource.includes(READS) ? null : `leftOpenRef, or its read ${said(READS)}, is not in ${BOX_REGISTER} as this suite reads it`)
if (w && r) {
  check('the goal box reads them under the key scope modes writes them under', said(w) === said(r) ? null : `scope modes writes ${said(w)} and the goal box reads ${said(r)}`)
  check("and that key is scope modes' own", w.plugin === scopeName ? null : `the key is under ${said(w.plugin)} and scope modes is loaded as ${said(scopeName)}`)
}
const registers = /\$\.tool\.register\(\{\s*name: 'leave_pr_open',/.test(scopeSource)
check('scope modes registers the tool that asks Dan whether a pull request stays open', registers ? null : `no $.tool.register of leave_pr_open in ${SCOPE_REGISTER}`)
const tool = `mcp__${scopeName}__leave_pr_open`
check("the tool the box's refusal names is that tool, as a session calls it", box.LEAVE_TOOL === tool ? null : `the box names ${said(box.LEAVE_TOOL)} and scope modes' tool is ${said(tool)}`)

// ---- The record scope modes makes for "Leave it open" ----
// Its maker is not exported, so it is read out of the source as written and run: a plain function
// of the repository, the number, why and the commit.
const HEAD = 'a1b2c3d4e5f60718293a4b5c6d7e8f9012345678'
const PUSHED = 'ffeeddccbbaa99887766554433221100ffeeddcc'
const maker = /^ {4}record: (\(repo, number, why, head\) => \(\{[^}\n]*\}\)),$/m.exec(scopeSource)
let makeOpen = null
try {
  makeOpen = maker ? new Function(`return ${maker[1]}`)() : null
} catch {
  makeOpen = null
}
check('the record scope modes makes for an open pull request left open can be read out of its source', typeof makeOpen === 'function' ? null : `no "record: (repo, number, why, head) => ({ ... })," line in ${SCOPE_REGISTER}`)
if (typeof makeOpen !== 'function') done()
const through = value => JSON.parse(JSON.stringify(value))
const written = makeOpen('DanWright32/Overture', 4694, 'It waits on a deploy.', HEAD)
const read = box.leftAsIsOf(through([written]))
check(
  'the goal box reads that record whole: the same repository, number and commit',
  read.length === 1 && read[0].repo === written.repo && read[0].number === written.number && read[0].head === written.head && written.head === HEAD ? null : `leftAsIsOf answered ${said(read)} for ${said(written)}`,
)

// ---- One rule on both sides ----
// Winding down's own verdict on an open pull request at a commit, and the box's, over every pairing.
const REPO = 'danwright32/overture'
const RECORDS = [
  ['no record', []],
  ['left open at this commit', [makeOpen(REPO, 4694, 'w', HEAD)]],
  ['left open at this commit, the repository in its real capitals', [makeOpen('DanWright32/Overture', 4694, 'w', HEAD)]],
  ['left open at an earlier commit', [makeOpen(REPO, 4694, 'w', PUSHED)]],
  ['left open, the recorded commit only the start of this one', [makeOpen(REPO, 4694, 'w', HEAD.slice(0, 7))]],
  ['another pull request left open', [makeOpen(REPO, 4695, 'w', HEAD)]],
  ['the same number left open in another repository', [makeOpen('danwright32/overture-docs', 4694, 'w', HEAD)]],
  ['left closed', [{ repo: REPO, number: 4694, closed: true, why: 'w' }]],
  ['left closed by his own pick', [{ repo: REPO, number: 4694, closed: true, why: 'w', picked: true }]],
  ['another left open, then this one', [makeOpen(REPO, 4695, 'w', HEAD), makeOpen('DanWright32/Overture', 4694, 'w', HEAD)]],
]
const PRS = [
  ['on the commit', { number: 4694, head: HEAD }],
  ['with no commit read', { number: 4694 }],
]
let bothYes = 0
let bothNo = 0
for (const [which, records] of RECORDS) {
  for (const [how, pr] of PRS) {
    const all = through(records)
    const theirs = scope.leftByChoice({ state: 'OPEN', ...(pr.head ? { head: pr.head } : {}) }, scope.choiceFor(all, REPO, pr.number))
    const says = box.openPrSays(REPO, pr, box.leftAsIsOf(all))
    const ours = says && typeof says === 'object' ? (typeof says.left === 'string' && says.left ? true : typeof says.hold === 'string' && says.hold ? false : null) : null
    const what = `an open pull request ${how}, ${which}: the box and winding down agree`
    if (typeof theirs !== 'boolean') check(what, `winding down's rule answered ${said(theirs)}, which is no verdict`)
    else if (typeof ours !== 'boolean') check(what, `the box answered ${said(says)}, which is no verdict`)
    else {
      check(what, theirs === ours ? null : `winding down says ${theirs ? 'left by his choice' : 'not left by his choice'} and the box says ${said(says)}`)
      if (theirs && ours) bothYes += 1
      if (!theirs && !ours) bothNo += 1
    }
  }
}
check('the pairings include one both sides count as left by his choice and one neither does', bothYes > 0 && bothNo > 0 ? null : `both said yes ${bothYes} times and both said no ${bothNo} times`)
done()
JS
