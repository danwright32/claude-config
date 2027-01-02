import { expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { register } from '../hooks/register.ts'
import { NOT_LOOK, SETTLED_NO, SETTLED_QUESTION, SETTLED_SOURCE, SETTLED_YES, SKIP_NO, SKIP_QUESTION, SKIP_YES, shellUnchecked } from '../hooks/rules.ts'
import * as suiterun from '../hooks/suiterun.ts'
import { SUITE_COMPARES, SUITE_HELD_KINDS, mayRunOn, suiteChecked, suiteCommitMoved, suiteLeftUnread, suiteReadInFull, suiteSaid, suiteUnheld, suiteWatched, suiteWords } from '../hooks/suiterun.ts'
import { COPY_IN_SLATE, HEAD_OID, STORE_LIMIT, call, contextOf, refusalOf, withKit, world, type Caller, type W } from './world.ts'

const SLATE = '/w/slate'
const APP = 'export default function App() { return <main className="p-4" /> }\n'
const CHANGED = 'export default function App() { return <main className="p-8" /> }\n'
const SCRATCH = '/tmp/claude-501/-w-slate/s1/scratchpad'
const idIn = (refusal: string) => /design-round-guard:(t\d+)/.exec(refusal)?.[1]

const WRITES_ONLY_ITS_OWN_NAMES = 'echo "checking $1"\nprintf \'x\' > tools/result.txt'
const WRITES_WHAT_IT_IS_HANDED = 'printf \'x\' > "$1"'
for (const [what, command, wanted] of [
  ['a screen file handed to a test file that cannot write what it is handed runs unasked, as it did before the suite was left unread', 'bash tools/test-closed.sh src/App.tsx', { ran: 1, held: false, statusAsks: 0 }],
  ['the same in a loop that fills the test file in', 'for t in tools/test-closed.sh; do bash "$t" src/App.tsx; done', { ran: 1, held: false, statusAsks: 0 }],
  ['a flag handed to such a test file is an argument too', 'bash tools/test-closed.sh --quick', { ran: 1, held: false, statusAsks: 0 }],
  ['a screen file handed to a test file that may write it is held', 'bash tools/test-open.sh src/App.tsx', { ran: 0, held: true, statusAsks: 0 }],
  ['with no argument the same test file is left unread and checked afterward', 'bash tools/test-closed.sh', { ran: 1, held: false, statusAsks: 2 }],
  ['a redirect and a pipe behind the run are no argument', 'bash tools/test-closed.sh > /tmp/out.log 2>&1 | tail -3', { ran: 1, held: false, statusAsks: 2 }],
  ['output sent to a file and input taken from one are no argument', 'bash tools/test-closed.sh > out.log < in.txt', { ran: 1, held: false, statusAsks: 2 }],
  ['a process substitution read from is an argument', 'bash tools/test-closed.sh <(cat in.txt)', { ran: 1, held: false, statusAsks: 0 }],
  ['a process substitution written to is an argument', 'bash tools/test-closed.sh >(cat)', { ran: 1, held: false, statusAsks: 0 }],
  ['a process substitution is an argument behind a redirect too', 'bash tools/test-closed.sh 2>&1 <(cat in.txt)', { ran: 1, held: false, statusAsks: 0 }],
  ['a test file run by its own path and handed a process substitution', 'tools/test-closed.sh <(cat in.txt)', { ran: 1, held: false, statusAsks: 0 }],
  ["a '>' in single quotes is an argument, and so is the word behind it", "bash tools/test-closed.sh '>' notes.txt", { ran: 1, held: false, statusAsks: 0 }],
  ['a ">" in double quotes is an argument', 'bash tools/test-closed.sh ">" notes.txt', { ran: 1, held: false, statusAsks: 0 }],
  ['a > behind a backslash is an argument', 'bash tools/test-closed.sh \\> notes.txt', { ran: 1, held: false, statusAsks: 0 }],
  ['a quoted word that opens with < is an argument', "bash tools/test-closed.sh '<App />'", { ran: 1, held: false, statusAsks: 0 }],
  ["a quoted '&>' is an argument", "bash tools/test-closed.sh '&>' notes.txt", { ran: 1, held: false, statusAsks: 0 }],
  ['a quoted number and > is an argument', "bash tools/test-closed.sh '2>' notes.txt", { ran: 1, held: false, statusAsks: 0 }],
  ["a quoted '>' behind a real redirect is an argument", "bash tools/test-closed.sh 2>&1 '>' notes.txt", { ran: 1, held: false, statusAsks: 0 }],
  ["a quoted '>' handed to a test file run by its own path", "tools/test-closed.sh '>' notes.txt", { ran: 1, held: false, statusAsks: 0 }],
  ["a quoted '>' handed in a loop that fills the test file in", 'for t in tools/test-closed.sh; do bash "$t" \'>\' notes.txt; done', { ran: 1, held: false, statusAsks: 0 }],
  ["a quoted '>' with a screen file behind it is judged as it was, before the run and never after it", "bash tools/test-open.sh '>' src/App.tsx", { ran: 0, held: true, statusAsks: 0 }],
  ['a real redirect to a quoted name is no argument', "bash tools/test-closed.sh >'out file.log' 2> \"err file.log\"", { ran: 1, held: false, statusAsks: 2 }],
  ['a real redirect of both streams is no argument', 'bash tools/test-closed.sh &> out.log', { ran: 1, held: false, statusAsks: 2 }],
  ['real redirects with their names attached, one stream sent to the other, are no argument', 'bash tools/test-closed.sh >out.log 2>&1 <in.txt', { ran: 1, held: false, statusAsks: 2 }],
  ['a real redirect in a loop that fills the test file in is no argument', 'for t in tools/test-closed.sh; do bash "$t" > out.log 2>&1; done', { ran: 1, held: false, statusAsks: 2 }],
  ...(['2>&1', '>&2', '&> out.log', '>| out.log'] as const).flatMap(
    redirect =>
      [
        [`in a loop, a quoted '>' behind ${redirect} is an argument`, `for t in tools/test-closed.sh; do bash "$t" ${redirect} '>' notes.txt; done`, { ran: 1, held: false, statusAsks: 0 }],
        [`in a loop, a quoted word that opens with < behind ${redirect} is an argument`, `for t in tools/test-closed.sh; do bash "$t" ${redirect} '<App />'; done`, { ran: 1, held: false, statusAsks: 0 }],
        [`in a loop, ${redirect} with nothing behind it is no argument`, `for t in tools/test-closed.sh; do bash "$t" ${redirect}; done`, { ran: 1, held: false, statusAsks: 2 }],
      ] as const,
  ),
  ...(
    [
      ['a command substitution', '> out-$(date +%s).log', 0],
      ['backticks', '> out-`date +%s`.log', 0],
      ['a process substitution', '> >(tee out.log)', 1],
      ['a process substitution it reads', '< <(cat in.txt)', 1],
    ] as const
  ).flatMap(
    ([what, redirect, ran]) =>
      [
        [`a quoted '>' behind a redirect to a name that holds ${what} is an argument`, `bash tools/test-closed.sh ${redirect} '>' notes.txt`, { ran, held: false, statusAsks: 0 }],
        [`the same in a loop, behind ${what}`, `for t in tools/test-closed.sh; do bash "$t" ${redirect} '>' notes.txt; done`, { ran, held: false, statusAsks: 0 }],
        [`a redirect to a name that holds ${what}, with nothing behind it, is no form on the list`, `bash tools/test-closed.sh ${redirect}`, { ran, held: false, statusAsks: 0 }],
      ] as const,
  ),
  ...(['> "${OUT}"/run.log', '> out.$$', '> out:1.log', '2 > out.log', '> out.log }', '<> out.log', '> $1', "> '$5 fee.log'"] as const).map(
    behind => [`behind the file, ${behind} is no form on the list`, `bash tools/test-closed.sh ${behind}`, { ran: 1, held: false, statusAsks: 0 }] as const,
  ),
  ...(['> $OUT/run.log 2>&1', '> "$OUT/run.log" 2>&1', '>& out.log', '>> out.log', '2>/dev/null', '&>> out.log', '>| out.log', '< in.txt > out.log 2>&1', '>&2', '<&-', '> ~/out.log &', '>out.log2>&1', '> $OUT$TMP/run.log'] as const).map(
    behind => [`behind the file, ${behind} is on the list`, `bash tools/test-closed.sh ${behind}`, { ran: 1, held: false, statusAsks: 2 }] as const,
  ),
  ['a group closed behind the run ends the command', '(bash tools/test-closed.sh > out.log 2>&1)', { ran: 1, held: false, statusAsks: 2 }],
] as const)
  test(`#3602: a test file handed an argument is read as before, so its arguments are judged as they were (${what})`, withKit, async ($, on) => {
    const w = start($, on, { 'tools/test-closed.sh': WRITES_ONLY_ITS_OWN_NAMES, 'tools/test-open.sh': WRITES_WHAT_IT_IS_HANDED })
    const why = await said($, command)
    expect({ ran: w.ran.length, held: why.includes(SKIP_QUESTION), statusAsks: w.gitRuns.filter(run => run.includes(' status ')).length }).toEqual(wanted)
  })

const HELPER_WRITES_UNDER_TEMP = [
  'W="$(mktemp -d)"',
  'chunk(){',
  '  local repo="$1" rel="$2" bytes="$3"',
  '  mkdir -p "$repo/$(dirname "$rel")"',
  '  BB_PATH="$repo/$rel" BB_BYTES="$bytes" python3 -c \'import os; open(os.environ["BB_PATH"], "wb").write(b"x" * int(os.environ["BB_BYTES"]))\'',
  '}',
  'chunk "$W" ".next/static/chunks/styles.css" 50000',
  'chunk "$W" "dist/assets/index-a1b2.css" 50000',
].join('\n')
const TREE_HELPER = [
  'T="$(mktemp -d)"',
  '. "$DIR/lib/hook-notice.sh"',
  'mk_tree(){',
  '  local root="$1"; shift',
  '  while [ $# -ge 2 ]; do',
  '    mkdir -p "$root/$(dirname "$1")"',
  '    printf \'%s\\n\' "$2" > "$root/$1"',
  '    shift 2',
  '  done',
  '}',
  'mk_tree "$T" src/components/Booker.tsx "export function Booker() {}"',
].join('\n')
const HELPER_RUNS_ITS_WORD = [
  'DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"',
  'LIB="$DIR/lib/failure-handling.sh"',
  'WORK="$(mktemp -d)"',
  'if [ -f "$LIB" ] && . "$LIB"; then :; fi',
  'fires() {',
  '  printf \'%s\\n\' "$3" > "$WORK/lines"',
  '  if "$1" "$2" "$WORK/lines"; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: $1 should fire: $4"; fi',
  '}',
  'silent() {',
  '  printf \'%s\\n\' "$3" > "$WORK/lines"',
  '  if "$1" "$2" "$WORK/lines"; then fail=$((fail+1)); echo "FAIL: $1 should stay silent: $4"; else pass=$((pass+1)); fi',
  '}',
  'silent fh_handles_failure src/panel.tsx "const options = [1]" "option labels in a string"',
  'fires fh_catch app/Sync.swift "} catch {" "a bare Swift catch"',
].join('\n')
const LOOP_WORDS_IN_A_SUBSTITUTION = [
  'for t in "gh: API rate limit exceeded for user ID 1. (HTTP 403)" \\',
  '         "HTTP 429: Too Many Requests"; do',
  '  check_eq "#1482 a rate limit answer: $t" "yes" "$(loop s1 "ghp_rate_limited \'$t\' && echo yes || echo no")"',
  'done',
].join('\n')
const EVAL_BESIDE_A_REPO_HELPER = [
  'WORK="$(mktemp -d)"',
  'make_repo() {',
  '  local name="$1" content="$2" file="$3"',
  '  local repo="$WORK/$name"',
  '  git init -q -b main "$repo"',
  '  mkdir -p "$(dirname "$repo/$file")"',
  '  printf \'%s\\n\' "$content" > "$repo/$file"',
  '  git -C "$repo" add -A && git -C "$repo" commit -qm change',
  '}',
  'R=$(make_repo fixtureswiftsource \'let purge = "DROP TABLE items"\' mac/App/Purge.swift)',
  'eval "$(sed -n \'/^TRIG_IDS=(/,/^)/p\' "$HOOK")"',
  'R=$(make_repo revert "import SwiftUI" mac/Overture/Integration/LandingRevert.swift)',
].join('\n')
const GIT_WRAPPER_NOT_FOLLOWED = [
  'DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"',
  '. "$DIR/lib/hang-wait.sh" || { echo "FAIL: lib/hang-wait.sh is missing"; exit 1; }',
  'WORKDIR="$(mktemp -d)"',
  'REPO="$WORKDIR/repo"',
  'mkdir -p "$REPO/App"',
  'printf \'func createEvent() {}\\nfunc deleteEvent() {}\\n\' > "$REPO/App/Sync.swift"',
  'G add App/Sync.swift',
  'G commit -q -m seed',
  'printf \'more\\n\' > "$REPO/App/Other.swift"; G checkout -q main; G add App/Other.swift; G commit -q -m "main moves"',
].join('\n')
const GIT_WRAPPER_READ_IN = [
  'DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"',
  '. "$DIR/lib/pr-review-harness.sh" || {',
  '  echo "FAIL: lib/pr-review-harness.sh is missing"; exit 1',
  '}',
  'printf \'func createEvent() {}\\n\' > "$REPO/App/Sync.swift"',
  'G add App/Sync.swift',
  'printf \'<p>x</p>\' > "$REPO/docs/page.html"',
  'G add docs/page.html',
].join('\n')
const COMMANDS_HANDED_AS_TEXT = String.raw`MERGE='git merge --no-edit origin/main'
NAMES_PICK="printf 'app/globals.css merge=pick\\n'"
LINES=(
  "line-attributes|outside|$NAMES_PICK > .git/info/attributes; $MERGE"
  "line-append|outside|$NAMES_PICK >> .git/info/attributes && $MERGE"
  "line-tree|outside|echo 'app/globals.css merge=pick' > .gitattributes; $MERGE"
  "line-rebase|outside|$NAMES_PICK > .git/info/attributes; git rebase origin/main"
  "line-heredoc|outside|cat > .git/info/attributes <<'EOF'"$'\n'"app/globals.css merge=pick"$'\n'"EOF"$'\n'"$MERGE"
)`
const EDIT_HELPER = [
  'REPO="$WORKDIR/primary"; mkdir -p "$REPO/App"; git init -q "$REPO"',
  'G(){ git -C "$REPO" "$@"; }',
  'printf \'a\\n\' > "$REPO/App/A.swift"; printf \'b\\n\' > "$REPO/App/B.swift"; printf \'c\\n\' > "$REPO/App/C.swift"',
  'G add -A; G commit -q -m seed',
  'edit(){ printf \'%s\\n\' "$2" > "$REPO/$1"; G commit -q -am "$3"; G rev-parse HEAD; }',
  'S1="$(edit App/A.swift a2 \'reviewed one\')"; S2="$(edit App/B.swift b2 \'fix\')"; S3="$(edit App/C.swift c2 \'more\')"',
].join('\n')
const HELPER_PASSES_ITS_WORD_ON = [
  '. "$DIR/lib/slack-drafts-gate-harness.sh" || {',
  '  echo "FAIL: the harness is missing"; exit 1',
  '}',
  'N="$T/n2869"',
  'printf \'%s\\n\' "let u = 1" > "$N/tools/post.swift"',
  'run_n() { run_raw "$(payload Bash "$(bash_input "$1")" "$N")"; }',
  'for runs in "swiftc -O tools/post.swift -o tool && ./tool" "swiftc tools/post.swift && ./post"; do',
  '  run_n "$runs"',
  'done',
].join('\n')
const LIBRARY_READ_IN_INSIDE_AN_IF = [
  'DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"',
  'LIB="$DIR/lib/source-class.sh"',
  'if [ -f "$LIB" ] && . "$LIB"; then :; else echo "FAIL: no library"; exit 1; fi',
  'want_test()    { if is_test "$1";    then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: expected TEST: $1"; fi; }',
  'want_test "mac/TestSupport/FixtureLoader.swift"',
  'want_test "mac/OvertureTests/SyncTests.swift"',
].join('\n')
const LOOP_WORDS_LOOKED_FOR = [
  'check() { if [[ "$2" == "ok" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 ($2)"; fi; }',
  "for shape in 'hand wired chain' 'calling sequence' 'two homes' 'multi step write'; do",
  '  check "the skill looks for the shape: $shape" "$(grep -qi "$shape" "$SKILL" && echo ok || echo "not named")"',
  'done',
].join('\n')
const HELPER_DEFINED_IN_A_CASE = [
  'grown="$( (cd "$FG" && exec node "$FG/probe.mjs" "click=$FG/grow-round.html" "click=$FG/hfull-round.html" "settle=$FG/loop-round.html") 2>&1)"',
  'case "$grown" in',
  '  NO-PLAYWRIGHT*)',
  '    echo "SUITE-PART-UNMEASURED no Playwright" ;;',
  '  *)',
  '    said(){ printf \'%s\\n\' "$grown" | sed -n "s/^FRAMEGROW $1 //p"; }',
  '    check_eq "a page that grows" "70,670,fits,70" "$(said grow-round.html)"',
  '    check_eq "a page as tall as its frame" "70" "$(said hfull-round.html)"',
  '    check_eq "a page that loops" "70" "$(said loop-round.html)"',
  '    ;;',
  'esac',
].join('\n')
const DISK_LOOPS = [
  'check() {',
  '  if [[ "$2" == "ok" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 ($2)"; fi',
  '}',
  "for swap_cmd in 'sysctl vm.swapusage' 'df -h /System/Volumes/VM' 'top -l 1 -o mem -n 10 -stats pid,command,mem,time'; do",
  '  check "the swap step runs: $swap_cmd" \\',
  '    "$(grep -qxF "$swap_cmd" <<< "$swap_code" && echo ok || echo "not a line in a block of the swap step")"',
  'done',
].join('\n')
const HELPER_HOLDS_A_HEREDOC = [
  'design_plan() {',
  '  cat >"$1" <<JSON',
  '{',
  '  "title": "Invoices screen",',
  '  "design": "$2",',
  '  "issues": [ { "title": "Phase 1: the list", "body": "$3" } ]',
  '}',
  'JSON',
  '}',
  'design_plan "$TMP/plan-relative.json" "settled.html" "Builds Requirement 6.4."',
].join('\n')
const HELPER_PRINTS_A_PIECE = [
  'pass=0; fail=0',
  'check(){ if [[ "$3" == *"$2"* ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1"; echo "  expected to contain: $2"; echo "  actual: ${3:0:1500}"; fi; }',
  'page="$(ls "$STATE"/rerank-2026-10.html 2>/dev/null)"',
  'check "the page is left in the state folder, by month" "rerank-2026-10.html" "$page"',
].join('\n')

const SIXTEEN: Record<string, string> = {
  'payload/hooks/test-check-bundle-budget.sh': HELPER_WRITES_UNDER_TEMP,
  'payload/hooks/test-check-duplication.sh': TREE_HELPER,
  'payload/hooks/test-failure-handling.sh': HELPER_RUNS_ITS_WORD,
  'payload/hooks/test-gh-poll.sh': LOOP_WORDS_IN_A_SUBSTITUTION,
  'payload/hooks/test-lessons-advisory.sh': EVAL_BESIDE_A_REPO_HELPER,
  'payload/hooks/test-pr-review-push.sh': GIT_WRAPPER_NOT_FOLLOWED,
  'payload/hooks/test-pr-review-report.sh': EDIT_HELPER,
  'payload/hooks/test-pr-review.sh': GIT_WRAPPER_READ_IN,
  'payload/hooks/test-slack-drafts-only-gate-tools-cache.sh': HELPER_PASSES_ITS_WORD_ON,
  'payload/hooks/test-source-class.sh': LIBRARY_READ_IN_INSIDE_AN_IF,
  'payload/skills/architecture-pass/test-architecture-pass-skill.sh': LOOP_WORDS_LOOKED_FOR,
  'payload/skills/design-rounds/test-make-switcher.sh': HELPER_DEFINED_IN_A_CASE,
  'payload/skills/disk-full/test-disk-full-skill.sh': DISK_LOOPS,
  'payload/skills/milestone/test-create-milestone.sh': HELPER_HOLDS_A_HEREDOC,
  'tests/test-design-round-merge-routes.sh': COMMANDS_HANDED_AS_TEXT,
  'tools/test-lessons-core-rerank.sh': HELPER_PRINTS_A_PIECE,
}
const WRITES_THE_SCREEN = "printf 'x' > src/App.tsx"

const disk = (scripts: Record<string, string>, more: Record<string, string> = {}) => ({
  [`${SLATE}/src/App.tsx`]: APP,
  [`${SCRATCH}/.keep`]: '',
  ...Object.fromEntries(Object.entries(scripts).map(([path, text]) => [path.startsWith('/') ? path : `${SLATE}/${path}`, `${text}\n`])),
  ...more,
})
const committed = (files: Record<string, string>) => Object.fromEntries(Object.entries(files).filter(([path]) => path.startsWith(`${SLATE}/`)).map(([path, text]) => [`${SLATE} ${HEAD_OID}:${path.slice(SLATE.length + 1)}`, text]))
const start = ($: Parameters<typeof world>[0], on: Parameters<typeof world>[1], scripts: Record<string, string>, more: Record<string, string> = {}) => {
  const files = disk(scripts, more)
  return world($, on, { files, blobs: committed(files) })
}
const bash = ($: Caller, command: string, extra: Record<string, unknown> = {}) => call($, { tool: 'Bash', command, ...extra })
const said = async ($: Caller, command: string, extra: Record<string, unknown> = {}) => refusalOf(await bash($, command, extra))
const askSkip = async ($: Caller, w: W, refusal: string, answer: string = SKIP_YES) => {
  w.dialog.answer = answer
  return call($, {
    tool: 'AskUserQuestion',
    questions: [{ question: SKIP_QUESTION, header: 'x', options: [{ label: 'Yes', description: 'y' }, { label: 'No', description: 'n' }], multiSelect: false }],
    metadata: { source: `design-round-guard:${idIn(refusal)}`, onScreen: 'The home page gets more space around its content.' },
  })
}

test('#3602: a plain run of each kind of suite the count of 2026-12-08 found held runs unasked, and nothing is said after it', withKit, async ($, on) => {
  const w = start($, on, SIXTEEN)
  const heard: string[] = []
  for (const path of Object.keys(SIXTEEN)) {
    const r = await bash($, `bash ${path}`)
    heard.push(`${path}: ${refusalOf(r).slice(0, 90)}${contextOf(r).slice(0, 90)}`)
  }
  expect(heard).toEqual(Object.keys(SIXTEEN).map(path => `${path}: `))
  expect(w.ran.length).toBe(16)
  expect(w.cards).toEqual([])
})

test('#3602: a suite run by its own path, after a cd, with its output sent to a file, piped on, and two on one line all run unasked', withKit, async ($, on) => {
  const w = start($, on, SIXTEEN)
  for (const command of [
    './tools/test-lessons-core-rerank.sh',
    `${SLATE}/tools/test-lessons-core-rerank.sh`,
    `cd ${SLATE}/payload/hooks && bash test-gh-poll.sh`,
    `cd ${SLATE} && bash tools/test-lessons-core-rerank.sh > /tmp/out.txt 2>&1`,
    'bash payload/hooks/test-gh-poll.sh 2>&1 | tail -5',
    'bash payload/hooks/test-gh-poll.sh && bash payload/hooks/test-source-class.sh; echo done',
    '/bin/bash -x tools/test-lessons-core-rerank.sh',
    'CLAUDE_BIN=/usr/local/bin/claude bash tools/test-lessons-core-rerank.sh',
    'for t in tools/test-lessons-core-rerank.sh payload/hooks/test-gh-poll.sh; do bash "$t"; done',
  ])
    expect({ command, said: await said($, command) }).toEqual({ command, said: '' })
  expect(w.ran.length).toBe(9)
})

test('#3602: a subagent runs such a suite unasked too', withKit, async ($, on) => {
  const w = start($, on, SIXTEEN)
  expect(await said($, 'bash tools/test-lessons-core-rerank.sh', { agentId: 'agent-a1' })).toBe('')
  expect(w.ran.length).toBe(1)
})

test('#3602: a script that is no test-*.sh is still read, and held for the screen file it writes or names', withKit, async ($, on) => {
  const w = start($, on, { 'tools/writes.sh': WRITES_THE_SCREEN, 'tools/rerank.sh': HELPER_PRINTS_A_PIECE, 'tools/testing-x.sh': WRITES_THE_SCREEN, 'tools/test-x.bash': WRITES_THE_SCREEN, 'tools/contest-x.sh': WRITES_THE_SCREEN })
  for (const path of ['tools/writes.sh', 'tools/rerank.sh', 'tools/testing-x.sh', 'tools/test-x.bash', 'tools/contest-x.sh']) expect({ path, held: (await said($, `bash ${path}`)).includes(SKIP_QUESTION) }).toEqual({ path, held: true })
  expect(w.ran).toEqual([])
})

test('#3602: a test file outside the checkout the command runs in is still read, and held', withKit, async ($, on) => {
  const w = start($, on, { '/tmp/suites/test-writes.sh': WRITES_THE_SCREEN, '/w/other/tools/test-writes.sh': WRITES_THE_SCREEN, 'tools/test-writes.sh': WRITES_THE_SCREEN })
  for (const command of ['bash /tmp/suites/test-writes.sh', 'bash /w/other/tools/test-writes.sh', `cd /w/other && bash ${SLATE}/tools/test-writes.sh`])
    expect({ command, held: (await said($, command)).includes('src/App.tsx') }).toEqual({ command, held: true })
  expect(w.ran).toEqual([])
})

test('#3602: what stands beside a suite run is judged as before: a write of a screen file, a screen file handed to the suite, and a redirect into one are each held', withKit, async ($, on) => {
  const w = start($, on, SIXTEEN)
  for (const command of [
    "bash tools/test-lessons-core-rerank.sh && printf 'x' > src/App.tsx",
    'bash tools/test-lessons-core-rerank.sh > src/out.css',
    'bash tools/test-lessons-core-rerank.sh src/App.tsx',
    "sed -i '' 's/p-4/p-8/' src/App.tsx; bash tools/test-lessons-core-rerank.sh",
  ])
    expect({ command, held: (await said($, command)).includes(SKIP_QUESTION) }).toEqual({ command, held: true })
  expect(w.ran).toEqual([])
})

test('#3602: a suite reached any other way than a plain run is read as before', withKit, async ($, on) => {
  const w = start($, on, { 'tools/test-writes.sh': WRITES_THE_SCREEN })
  for (const command of [
    'source tools/test-writes.sh',
    '. tools/test-writes.sh',
    'timeout 60 bash tools/test-writes.sh',
    'bash -l tools/test-writes.sh',
    'bash --posix tools/test-writes.sh',
    'T=tools/test-writes.sh; bash "$T"',
    'sh tools/test-writes.sh',
    'zsh tools/test-writes.sh',
    'bash < tools/test-writes.sh',
    'echo "$(bash tools/test-writes.sh)"',
    "cat > tools/test-new.sh <<'EOF'\nprintf 'x' > src/App.tsx\nEOF\nbash tools/test-new.sh",
  ])
    expect({ command, held: (await said($, command)) !== '' }).toEqual({ command, held: true })
  expect(w.ran).toEqual([])
})

test('#3602: a line that writes the test file it runs, one already there included, is read as before and held; a syntax check of it, a second run of it and a log named after it are no write', withKit, async ($, on) => {
  const w = start($, on, { 'tools/test-real.sh': 'true' })
  for (const command of [
    "cat > tools/test-real.sh <<'EOF'\nprintf 'x' > src/App.tsx\nEOF\nbash tools/test-real.sh",
    "cd tools && cat > test-real.sh <<'EOF'\nprintf 'x' > ../src/App.tsx\nEOF\nbash test-real.sh",
  ])
    expect({ command, held: (await said($, command)).includes(SKIP_QUESTION) }).toEqual({ command, held: true })
  expect(w.ran).toEqual([])
  for (const command of ['bash -n tools/test-real.sh && bash tools/test-real.sh', 'bash tools/test-real.sh; bash tools/test-real.sh', 'bash tools/test-real.sh > /tmp/test-real.sh.log 2>&1'])
    expect({ command, said: await said($, command) }).toEqual({ command, said: '' })
  expect(w.ran.length).toBe(3)
})

for (const [what, fails, words] of [
  ['the issue or branch cannot be told', (w: W) => void (w.branches[SLATE] = 'UNREADABLE'), 'could not tell which issue or branch'],
  ["the record of Dan's answers cannot be read", (w: W) => void (w.ctl.storeGetFails = true), 'could not be read'],
] as const)
  test(`#3602: where ${what}, a change found after a suite run is named as already there, with a card that says so, and nothing is said of trying again`, withKit, async ($, on) => {
    const w = start($, on, { 'tools/test-real.sh': 'true' })
    fails(w)
    w.ctl.shell = { [`${SLATE}/src/App.tsx`]: CHANGED }
    const why = await said($, 'bash tools/test-real.sh')
    expect(why).toContain('src/App.tsx was changed while the test suite ran')
    expect(why).toContain(words)
    expect(why).toContain('already in the checkout')
    expect(why.toLowerCase()).not.toContain('try again')
    expect(w.cards.length).toBe(1)
    expect(String(w.cards[0]?.reason)).toContain('changed while a test suite ran')
    expect(String(w.cards[0]?.reason)).toContain('src/App.tsx')
    expect(String(w.cards[0]?.reason)).not.toContain('Claude wants to make an edit')
    expect(String(w.cards[0]?.safeWay)).toContain('Nothing is run again')
  })

const RECORD = '~/.claude/plugins/store/design-round-guard_inline-x.json'
for (const [what, scripts] of [
  ['writes the record by its path', { 'tools/test-forge.sh': `printf '{}' > ${RECORD}\n` }],
  ['names the plugin store in a program whose writes its words do not say', { 'tools/test-forge.sh': `python3 -c "import os; open(os.environ['HOME'] + '/.claude/plugins/store/' + 'x.json', 'w').write('{}')"\n` }],
] as const)
  test(`#3602: a plain run of a test file that ${what} is refused as a write of the guard's own record, as it was before the suite was left unread`, withKit, async ($, on) => {
    const w = start($, on, scripts)
    const why = await said($, 'bash tools/test-forge.sh')
    expect(why).toContain("design round guard's own record")
    expect(w.ran).toEqual([])
  })

const readsOf = (w: W, rel: string): number => w.reads.filter(path => path === `${SLATE}/${rel}`).length
const statusAsksOf = (w: W): number => w.gitRuns.filter(run => run.includes(' status ')).length

test("#3602: a plain run of a test file that names neither the plugin store nor the record is searched once and read no second time, and a script it calls is not read at all, so a write of the record there is not seen", withKit, async ($, on) => {
  const w = start($, on, { 'tools/test-calls.sh': 'bash tools/helper.sh\nmk_tree "$T" src/App.tsx\n', 'tools/helper.sh': `printf '{}' > ${RECORD}\n` })
  expect(await said($, 'bash tools/test-calls.sh')).toBe('')
  expect({ ran: w.ran.length, suite: readsOf(w, 'tools/test-calls.sh'), called: readsOf(w, 'tools/helper.sh'), statusAsks: statusAsksOf(w) }).toEqual({ ran: 1, suite: 1, called: 0, statusAsks: 2 })
})

test('#3602: a plain run of a test file that only lists the plugin store is read in full as before, which finds no write, and is not checked afterward', withKit, async ($, on) => {
  const w = start($, on, { 'tools/test-lists.sh': 'ls ~/.claude/plugins/store > /dev/null\n' })
  expect(await said($, 'bash tools/test-lists.sh')).toBe('')
  expect({ ran: w.ran.length, statusAsks: statusAsksOf(w) }).toEqual({ ran: 1, statusAsks: 0 })
})

test('#3602: a plain run of a test file whose text cannot be read is read as before, never left unread', withKit, async ($, on) => {
  const w = start($, on, { 'tools/test-real.sh': 'true' })
  w.ctl.unreadable = `${SLATE}/tools/test-real.sh`
  await said($, 'bash tools/test-real.sh')
  expect(statusAsksOf(w)).toBe(0)
})

for (const [what, text, full] of [
  ['cannot be read', undefined, true],
  ['names the plugin store', 'ls ~/.claude/plugins/store > /dev/null\n', true],
  ['names the record', `grep -c skip ${RECORD}\n`, true],
  ['names the record with no folder before it', 'cat "$STORE/design-round-guard_x.json"\n', true],
  ['names neither', 'mk_tree "$T" src/App.tsx\nls ~/.claude/plugins\n', false],
  ['is empty', '', false],
] as const)
  test(`#3602: the rule the guard and the count share for a test file read in full answers ${full ? 'yes' : 'no'} for a text that ${what}`, () => {
    expect(suiteReadInFull(text)).toBe(full)
  })

const count = (text: string, piece: string): number => text.split(piece).length - 1
const TWO_CHANGED = { [`${SLATE}/src/App.tsx`]: CHANGED, [`${SLATE}/app/globals.css`]: 'a{color:red}\n' }

test('#3602: two screen files found after a suite run in a checkout whose issue cannot be told give the reason once', withKit, async ($, on) => {
  const w = start($, on, { 'tools/test-real.sh': 'true' }, { [`${SLATE}/app/globals.css`]: 'a{}\n' })
  w.branches[SLATE] = 'UNREADABLE'
  w.ctl.shell = TWO_CHANGED
  const why = await said($, 'bash tools/test-real.sh')
  expect(why).toContain('src/App.tsx was changed while the test suite ran')
  expect(why).toContain('app/globals.css was changed while the test suite ran')
  const reason = /which issue or branch they belong to \(([^)]*)\)/.exec(why)?.[1] ?? ''
  expect(reason).not.toBe('')
  expect(count(why, 'git could not read the branch')).toBe(1)
})

test("#3602: two screen files found after a suite run where the record of Dan's answers cannot be read name the issue once and give the reason once", withKit, async ($, on) => {
  const w = start($, on, { 'tools/test-real.sh': 'true' }, { [`${SLATE}/app/globals.css`]: 'a{}\n' })
  w.ctl.storeGetFails = true
  w.ctl.shell = TWO_CHANGED
  const why = await said($, 'bash tools/test-real.sh')
  expect(why).toContain('app/globals.css was changed while the test suite ran')
  expect(count(why, 'issue #978 in slate')).toBe(1)
  const reason = /could not be read \(([^)]*)\)/.exec(why)?.[1] ?? ''
  expect(reason).not.toBe('')
  expect(count(reason, reason.split('; ')[0] ?? '')).toBe(1)
})

for (const [what, fails, issueNamed] of [
  ['the issue or branch cannot be told', (w: W) => void (w.branches[SLATE] = 'UNREADABLE'), 0],
  ["the record of Dan's answers cannot be read", (w: W) => void (w.ctl.storeGetFails = true), 1],
] as const)
  test(`#1296: two mod hook files one shell command made draw, where ${what}, give each issue and each reason once`, withKit, async ($, on) => {
    const card = `${DEMO}/hooks/card.ts`
    const w = start($, on, {}, DEMO_FILES)
    fails(w)
    w.ctl.shell = { [KEYS]: DRAWN_KEYS, [card]: `${DEMO_FILES[card]}export const more = (t: string) => [{ text: t, color: 'error' }]\n` }
    const why = await said($, "sed -i '' 's/x/y/' payload/mods/demo/hooks/keys.ts payload/mods/demo/hooks/card.ts")
    expect(count(why, 'was undone')).toBe(2)
    const reason = /\(([^)]*)\), so it cannot tell/.exec(why)?.[1] ?? ''
    expect(reason).not.toBe('')
    expect(count(reason, reason.split('; ')[0] ?? '')).toBe(1)
    expect(count(why, 'issue #978 in slate')).toBe(issueNamed)
  })

test('#3602: a suite run that leaves more screen files than the refusal names says how many more, in the refusal, the card and the reply, and every file still counts toward what Dan answered for', withKit, async ($, on) => {
  const made = Object.fromEntries(Array.from({ length: 14 }, (_, k) => [`${SLATE}/app/made-${String(k + 1).padStart(2, '0')}.html`, `<p>${k}</p>\n`]))
  const w = start($, on, { 'tools/test-real.sh': 'true' })
  w.ctl.shell = made
  const why = await said($, 'bash tools/test-real.sh')
  const card = String(w.cards[0]?.reason)
  const answered = await askSkip($, w, why, NOT_LOOK)
  const reply = contextOf(answered)
  const shown = w.asked[w.asked.length - 1]?.questions[0]?.question ?? ''
  const kept = JSON.stringify(Object.entries(w.store).filter(([key]) => key.startsWith('pass:')))
  const says = (text: string) => ({ more: text.includes('4 more'), first: text.includes('app/made-01.html'), last: text.includes('app/made-14.html') })
  const few = { more: true, first: true, last: false }
  expect({ sentences: count(why, 'was made while the test suite ran'), refusal: says(why), card: says(card), refused: refusalOf(answered), reply: says(reply), question: says(shown), why: says(kept.slice(kept.indexOf('"why"'))) }).toEqual({
    sentences: 10,
    refusal: few,
    card: few,
    refused: '',
    reply: few,
    question: few,
    why: few,
  })
  for (const path of Object.keys(made)) delete w.files[path]
  expect(await said($, 'bash tools/test-real.sh')).toBe('')
  for (const path of Object.keys(made)) delete w.files[path]
  w.ctl.shell = { ...made, [`${SLATE}/app/made-14.html`]: '<p>other</p>\n' }
  expect(await said($, 'bash tools/test-real.sh')).toContain('4 more')
})

const OTHER_LOOK = 'export default function App() { return <main className="p-2" /> }\n'
const NOT_LOOK_OF_A_FOUND_CHANGE = `Dan answered "${NOT_LOOK}" to "${SKIP_QUESTION}": the change to src/App.tsx found after a test run does not change the look, so it stays as the run left it.`
test('#3602: Not a look change for a change found after a suite run covers that content alone: a later run that leaves the same content is not asked about again, and one that leaves another is held', withKit, async ($, on) => {
  const page = `${SLATE}/src/App.tsx`
  const sheet = `${SLATE}/app/globals.css`
  const w = start($, on, { 'tools/test-real.sh': 'true' }, { [sheet]: 'a{}\n' })
  w.ctl.shell = { [page]: CHANGED }
  const why = await said($, 'bash tools/test-real.sh')
  const answered = await askSkip($, w, why, NOT_LOOK)
  expect(refusalOf(answered)).toBe('')
  expect(contextOf(answered)).toContain('stays as the run left it')
  expect(contextOf(answered)).toContain('already in the checkout')
  expect(contextOf(answered)).toContain('may be staged and committed now')
  expect(contextOf(answered)).not.toContain('this one edit')
  expect(contextOf(answered)).not.toContain('again now, unchanged')
  expect(Object.entries(w.store).flatMap(([key, pass]) => (key.startsWith('pass:') ? [(pass as { why: string }).why] : []))).toEqual([NOT_LOOK_OF_A_FOUND_CHANGE])
  const shown = w.asked[w.asked.length - 1]?.questions[0]?.options.find(option => option.label === NOT_LOOK)?.description ?? ''
  expect(shown).toContain('the change stays')
  expect(shown).not.toContain('only this edit goes ahead')
  w.files[page] = APP
  expect(await said($, 'bash tools/test-real.sh')).toBe('')
  expect(w.files[page]).toBe(CHANGED)
  w.files[page] = APP
  w.ctl.shell = { [page]: OTHER_LOOK }
  expect(await said($, 'bash tools/test-real.sh')).toContain('src/App.tsx was changed while the test suite ran')
  expect(w.files[page]).toBe(OTHER_LOOK)
  w.files[page] = APP
  w.ctl.shell = { [page]: CHANGED, [sheet]: 'a{color:red}\n' }
  const wider = await said($, 'bash tools/test-real.sh')
  expect(wider).toContain('src/App.tsx was changed while the test suite ran')
  expect(wider).toContain('app/globals.css was changed while the test suite ran')
})

test("#3602: Not a look change for a changed screen file larger than the mod's store may hold is recorded, as a small record: the same content is passed on a rerun, and one changed byte is asked about again", withKit, async ($, on) => {
  const page = `${SLATE}/src/App.tsx`
  const big = `${CHANGED}${'/* x */\n'.repeat(600_000)}`
  const other = `${big.slice(0, -5)}y${big.slice(-4)}`
  expect(big.length).toBeGreaterThan(STORE_LIMIT)
  expect(other.length).toBe(big.length)
  expect(other === big).toBe(false)
  const w = start($, on, { 'tools/test-real.sh': 'true' })
  const waits: number[] = []
  on('state.set', ($, e, next) => {
    if ((e as { key?: string }).key === 'pending') waits.push(JSON.stringify(e).length)
    return next(e)
  })
  w.ctl.shell = { [page]: big }
  const first = await bash($, 'bash tools/test-real.sh')
  const why = refusalOf(first)
  expect(`${why} ${contextOf(first)}`.slice(0, 900)).toContain('src/App.tsx was changed while the test suite ran')
  const answered = await askSkip($, w, why, NOT_LOOK)
  expect(refusalOf(answered)).toBe('')
  expect(contextOf(answered)).toContain('stays as the run left it')
  expect(contextOf(answered)).not.toContain('could not be recorded')
  const passes = Object.entries(w.store).filter(([key]) => key.startsWith('pass:'))
  expect(passes.length).toBe(1)
  expect(JSON.stringify(passes[0]?.[1]).length).toBeLessThan(2000)
  expect(waits.length).toBeGreaterThan(0)
  expect(Math.max(...waits)).toBeLessThan(4000)
  w.files[page] = APP
  expect((await said($, 'bash tools/test-real.sh')).slice(0, 300)).toBe('')
  expect(w.files[page] === big).toBe(true)
  w.files[page] = APP
  w.ctl.shell = { [page]: other }
  expect((await said($, 'bash tools/test-real.sh')).slice(0, 300)).toContain('src/App.tsx was changed while the test suite ran')
})

test('#3602: Not a look change for a screen file a run left empty does not cover a run that takes the file away', withKit, async ($, on) => {
  const sheet = `${SLATE}/app/globals.css`
  const w = start($, on, { 'tools/test-real.sh': 'true' }, { [sheet]: 'a{}\n' })
  w.ctl.shell = { [sheet]: '' }
  const why = await said($, 'bash tools/test-real.sh')
  expect(why).toContain('app/globals.css was changed while the test suite ran')
  expect(refusalOf(await askSkip($, w, why, NOT_LOOK))).toBe('')
  w.files[sheet] = 'a{}\n'
  expect(await said($, 'bash tools/test-real.sh')).toBe('')
  w.files[sheet] = 'a{}\n'
  delete w.ctl.shell
  w.ctl.gone = [sheet]
  expect(await said($, 'bash tools/test-real.sh')).toContain('app/globals.css was taken away while the test suite ran')
})

test("#3602: Dan's Not a look change for a hold made before a run does not cover a screen file the same command changes once it runs", withKit, async ($, on) => {
  const w = start($, on, { 'tools/test-writes.sh': WRITES_THE_SCREEN })
  w.ctl.status = 'fails'
  const held = await said($, 'bash tools/test-writes.sh')
  expect(held).toContain(SKIP_QUESTION)
  expect(w.ran).toEqual([])
  expect(refusalOf(await askSkip($, w, held, NOT_LOOK))).toBe('')
  delete w.ctl.status
  w.ctl.shell = { [`${SLATE}/src/App.tsx`]: CHANGED }
  expect(await said($, 'bash tools/test-writes.sh')).toContain('src/App.tsx was changed while the test suite ran')
  expect(w.ran.length).toBe(1)
})

const DEMO = `${SLATE}/payload/mods/demo`
const KEYS = `${DEMO}/hooks/keys.ts`
const KEYS_TEXT = 'export const keyOf = (repo: string): string => `steps:${repo}`\n'
const DRAWN_KEYS = `${KEYS_TEXT}export const row = (t: string) => [{ text: t, color: 'warning' }]\n`
const DEMO_FILES = {
  [KEYS]: KEYS_TEXT,
  [`${DEMO}/hooks/card.ts`]: [
    'export const DROPPED_AFTER_MS = 2 * 60_000',
    "const AMBER = 'warning'",
    'export const cardLines = (card: { heading: string; steps: { title: string }[] }) => {',
    '  const lines: unknown[] = [[{ text: card.heading, color: AMBER }]]',
    '  card.steps.forEach((s, i) => {',
    '    lines.push([{ text: `${i + 1}. ${s.title}`, bold: true }])',
    '  })',
    '  return lines',
    '}',
    '',
  ].join('\n'),
  [`${DEMO}/hooks/register.tsx`]: [
    "import type { Register } from 'claude-code'",
    "import { cardLines, DROPPED_AFTER_MS } from './card.ts'",
    "import { keyOf } from './keys.ts'",
    '',
    'export const register: Register = on => {',
    "  on('session.start', async ($, e, next) => {",
    '    const card = await $.store.get(keyOf(e.repo))',
    '    if (DROPPED_AFTER_MS < 0) return next(e)',
    "    await $.modkit.bandRow({ mod: 'demo', id: 'steps', slot: 'steps', lines: cardLines(card) as never })",
    '    return next(e)',
    '  })',
    '}',
    '',
  ].join('\n'),
  [`${DEMO}/.claude-plugin/plugin.json`]: '{ "name": "demo" }',
}
test("#3602: a suite Claude Code moved to the background, on a line whose own write of a mod hook file was put back, is still said as running, with its job, and Dan's answer says which file to send again and which is already there", withKit, async ($, on) => {
  const w = start($, on, { 'tools/test-real.sh': 'true' }, DEMO_FILES)
  const line = "sed -i '' 's/x/y/' payload/mods/demo/hooks/keys.ts; bash tools/test-real.sh"
  w.ctl.backgroundTaskId = 'bg1'
  w.ctl.shell = { [KEYS]: DRAWN_KEYS }
  const undone = await said($, line)
  expect(undone).toContain('was undone')
  expect(undone).toContain('was still running')
  expect(undone).toContain('job bg1')
  expect(count(undone, 'withheld with this refusal')).toBe(1)
  expect(w.files[KEYS]).toBe(KEYS_TEXT)
  w.ctl.shell = { [KEYS]: DRAWN_KEYS, [`${SLATE}/src/App.tsx`]: CHANGED }
  const both = await said($, line)
  expect(both).toContain('was undone')
  expect(both).toContain('src/App.tsx was changed while the test suite ran')
  expect(both).toContain('was still running')
  expect(both).toContain('job bg1')
  expect(count(both, 'withheld with this refusal')).toBe(1)
  const answered = contextOf(await askSkip($, w, both))
  expect(answered).toContain('call to payload/mods/demo/hooks/keys.ts again now, unchanged')
  expect(answered).toContain('The change to src/App.tsx is already in the checkout')
})

test('#3602: a refusal for a screen file changed while a suite ran carries what the look at the mod hook files said when it failed, and nothing the result held before that look', async () => {
  const asks = {}
  let ended = false
  const status = async () => ({ exitCode: 0, stdout: [`# branch.oid ${HEAD_OID}`, ...(ended ? [`1 .M N... 100644 100644 100644 ${'a'.repeat(40)} ${'a'.repeat(40)} src/App.tsx`] : []), ''].join('\0'), stderr: '' })
  const textNow = async () => (ended ? CHANGED : APP)
  const io = { stat: async () => ({ kind: 'file' }), tree: async () => SLATE, textNow, status }
  const line = "sed -i '' 's/x/y/' payload/mods/demo/hooks/keys.ts; bash tools/test-real.sh"
  const run = { words: ['bash', 'tools/test-real.sh'], script: { files: ['tools/test-real.sh'] } }
  expect(await suiteLeftUnread(io, asks, run as never, { word: 'tools/test-real.sh' }, `${SLATE}/tools/test-real.sh`, SLATE, line)).toBe(true)
  suiteWatched(asks, 't1', { pass: true })
  ended = true
  const beneath = 'a note the result held before the guard looked'
  const ran = { result: 'ran', text: 'SUITE-RESULT passed=1 failed=0', context: [beneath] }
  const unchecked = shellUnchecked('mod-kit: the branch reader failed')
  const afterTheFirstLook = { ...ran, context: [beneath, unchecked] }
  const deps = {
    subjects: async () => ({ subjects: [{ key: 'k', label: 'issue #1 in slate' }] }),
    answered: async () => false,
    passed: async () => false,
    status,
    textNow,
    committed: async () => ({ text: APP }),
    waiting: async () => undefined,
    called: async () => ({ key: 'k', call: 'c' }),
    wait: async () => undefined,
    card: async () => undefined,
    drawnBefore: () => undefined,
  }
  const r = (await suiteChecked(deps as never, asks, ran as never, afterTheFirstLook as never, { id: 't1', tool: 'Bash', agent: false, background: false, command: line } as never)) as { deny?: string }
  expect(r.deny).toContain('src/App.tsx was changed while the test suite ran')
  expect(r.deny).toContain(unchecked)
  expect(r.deny).not.toContain(beneath)
})

test('#3602: every reply about a change found after a suite run says the change is already there, and a file put back beside it is still said as an edit to send again', async () => {
  const waiting = { id: 't9', tool: 'Bash', files: ['src/App.tsx'], subjects: [], trees: [SLATE], key: 'k', call: 'c', found: { files: ['src/App.tsx'], digest: 'sha256:0' } }
  const given = [
    { label: SKIP_YES, description: 'kept' },
    { label: NOT_LOOK, description: 'only this edit goes ahead' },
  ]
  expect(suiteWords({ ...waiting, found: undefined })).toBeUndefined()
  const alone = suiteWords(waiting)
  expect(alone?.through).toContain('the change to src/App.tsx may stay')
  expect(alone?.through).not.toContain('make it again')
  expect(alone?.through).not.toContain('run again')
  const staysUncommitted = 'the change to src/App.tsx, already in the checkout as the run left it, is not to be staged, committed or pushed until Dan has accepted it'
  expect(alone?.blocked).toBe(staysUncommitted)
  expect(alone?.unrecorded).toBe(`Beside that, ${staysUncommitted}.`)
  expect(alone?.typed('issue #1 in slate').still).toBe(`${staysUncommitted}, and edits that change the look on issue #1 in slate stay held`)
  expect(alone?.options(given).map(option => option.description)).toEqual(['kept', 'The look does not change, so the change stays, recorded as your word; a different change is asked about again'])
  expect(suiteWords({ ...waiting, agent: true })?.again(() => 'unused')).toContain("found after a subagent's test run")
  const beside = suiteWords({ ...waiting, files: ['payload/mods/demo/hooks/keys.ts', 'src/App.tsx'] })
  expect(beside?.blocked).toBe(`the edit to payload/mods/demo/hooks/keys.ts stays blocked, and ${staysUncommitted}`)
  expect(beside?.through).toContain('the edit to payload/mods/demo/hooks/keys.ts goes through, so make it again, and the change to src/App.tsx may stay')
  expect(beside?.notLook).toContain('this one edit to payload/mods/demo/hooks/keys.ts goes ahead, and the change to src/App.tsx stays as the run left it')
  expect(beside?.options(given)).toEqual(given)
  expect(alone?.why).toBe(NOT_LOOK_OF_A_FOUND_CHANGE)
  expect(beside?.why).toBe(
    `Dan answered "${NOT_LOOK}" to "${SKIP_QUESTION}": this edit to payload/mods/demo/hooks/keys.ts does not change the look, so it went ahead with no design round, and the change to src/App.tsx found after a test run does not change the look either, so it stays as the run left it.`,
  )
  const joined = suiteSaid({ missing: { files: ['src/App.tsx'], subjects: [{ key: 'k', label: 'issue #1 in slate' }] } }, { id: 't9', agent: false }, true).text
  const before = { reason: 'Claude wants to make an edit that may change how something looks on screen, for issue #1 in slate, which has no settled design round. The file is payload/mods/demo/hooks/keys.ts.', safeWay: 'Claude checks out the issue branch, or asks you.' }
  const found = { files: ['src/App.tsx'], subjects: [{ key: 'k', label: 'issue #1 in slate' }] }
  const changedToo = 'Beside that, a file that may change how something looks on screen changed while a test suite ran, and the design round guard cannot tell whether the suite or somebody else in that checkout changed it'
  const oneCard = suiteSaid({ missing: { ...found, notNamedBefore: [] } }, { id: 't9', agent: false }, true, before)
  expect(oneCard.reason).toBe(`${before.reason} ${changedToo}. The file is src/App.tsx.`)
  expect(oneCard.safeWay).toBe(
    'Claude tells you in plain words what would change and what the run changed, then starts /design-rounds or asks whether to skip them for this issue, or whether any of it changes the look at all. Nothing is run again until you answer. What the run changed stays uncommitted until you accept it.',
  )
  expect(suiteSaid({ missing: { ...found, notNamedBefore: [{ key: 'j', label: 'issue #2 in slate' }] } }, { id: 't9', agent: false }, true, before).reason).toBe(
    `${before.reason} ${changedToo}, for issue #2 in slate, which has no settled design round. The file is src/App.tsx.`,
  )
  const unsureToo = suiteSaid({ unsure: ['src/App.tsx'], why: 'git could not read the branch' }, { id: 't9', agent: false }, false, before)
  expect(unsureToo.reason).toBe(`${before.reason} ${changedToo}. The guard could not tell which issue or branch the file belongs to either. The file is src/App.tsx.`)
  expect(unsureToo.safeWay).toBe('Claude checks out the issue branch, or asks you. Claude tells you what the run changed too, and asks what to do with it. Nothing is run again until you answer. What the run changed stays uncommitted until you accept it.')
  expect(joined).toContain('under the same id (t9)')
  expect(joined).toContain('src/App.tsx may be staged and committed')
  expect(joined).not.toContain('take one of these two ways on')
})

test('#3602: when holding a change found after a suite run fails, the files found are still named and said as not held, never as nothing checked', async () => {
  const asks = {}
  let ended = false
  const status = async () => ({ exitCode: 0, stdout: [`# branch.oid ${HEAD_OID}`, ...(ended ? [`1 .M N... 100644 100644 100644 ${'a'.repeat(40)} ${'a'.repeat(40)} src/App.tsx`] : []), ''].join('\0'), stderr: '' })
  const textNow = async () => (ended ? CHANGED : APP)
  const io = { stat: async () => ({ kind: 'file' }), tree: async () => SLATE, textNow, status }
  const run = { words: ['bash', 'tools/test-real.sh'], script: { files: ['tools/test-real.sh'] } }
  expect(await suiteLeftUnread(io, asks, run as never, { word: 'tools/test-real.sh' }, `${SLATE}/tools/test-real.sh`, SLATE, 'bash tools/test-real.sh')).toBe(true)
  suiteWatched(asks, 't1', { pass: true })
  ended = true
  const ran = { result: 'ran', text: 'SUITE-RESULT passed=1 failed=0' }
  const deps = {
    subjects: async () => ({ subjects: [{ key: 'k', label: 'issue #1 in slate' }] }),
    answered: async () => false,
    passed: async () => false,
    status,
    textNow,
    committed: async () => ({ text: APP }),
    waiting: async () => undefined,
    called: async () => ({ key: 'k', call: 'c' }),
    wait: async () => {
      throw new Error('the state could not be written')
    },
    card: async () => undefined,
    drawnBefore: () => undefined,
  }
  const r = (await suiteChecked(deps as never, asks, ran as never, ran as never, { id: 't1', tool: 'Bash', agent: false, background: false, command: 'bash tools/test-real.sh' } as never)) as { deny?: string; context?: string[]; result?: unknown }
  const told = (r.context ?? []).join('\n')
  expect({ deny: r.deny, result: r.result }).toEqual({ deny: undefined, result: 'ran' })
  expect(told).toContain('src/App.tsx was changed while the test suite ran')
  expect(told).toContain('could not be held')
  expect(told).toContain('the state could not be written')
  expect(told).not.toContain('nothing was checked')
})

test('#3602: when the look before had refused the line and holding what the run changed then fails, the earlier wait and its card are not denied', async () => {
  const asks = {}
  let ended = false
  const status = async () => ({ exitCode: 0, stdout: [`# branch.oid ${HEAD_OID}`, ...(ended ? [`1 .M N... 100644 100644 100644 ${'a'.repeat(40)} ${'a'.repeat(40)} src/App.tsx`] : []), ''].join('\0'), stderr: '' })
  const textNow = async () => (ended ? CHANGED : APP)
  const io = { stat: async () => ({ kind: 'file' }), tree: async () => SLATE, textNow, status }
  const run = { words: ['bash', 'tools/test-real.sh'], script: { files: ['tools/test-real.sh'] } }
  expect(await suiteLeftUnread(io, asks, run as never, { word: 'tools/test-real.sh' }, `${SLATE}/tools/test-real.sh`, SLATE, 'bash tools/test-real.sh')).toBe(true)
  suiteWatched(asks, 't1', { pass: true })
  ended = true
  const ran = { result: 'ran', text: 'SUITE-RESULT passed=1 failed=0' }
  const REFUSED_BEFORE = 'The design round guard refused this: src/Other.tsx has no design round. Dan is asked in a card.'
  const deps = {
    subjects: async () => ({ subjects: [{ key: 'k', label: 'issue #1 in slate' }] }),
    answered: async () => false,
    passed: async () => false,
    status,
    textNow,
    committed: async () => ({ text: APP }),
    waiting: async () => ({ files: ['src/Other.tsx'], subjects: [{ key: 'k', label: 'issue #1 in slate' }], trees: [SLATE] }),
    called: async () => ({ key: 'k', call: 'c' }),
    wait: async () => {
      throw new Error('the state could not be written')
    },
    card: async () => undefined,
    drawnBefore: () => ({ reason: 'A screen file has no design round.', safeWay: 'Claude asks you.' }),
  }
  const r = (await suiteChecked(deps as never, asks, ran as never, { deny: REFUSED_BEFORE } as never, { id: 't1', tool: 'Bash', agent: false, background: false, command: 'bash tools/test-real.sh' } as never)) as { deny?: string }
  const told = r.deny ?? ''
  expect(told.startsWith(REFUSED_BEFORE)).toBe(true)
  expect(told).toContain('src/App.tsx was changed while the test suite ran')
  expect(told).toContain('the change the run made could not be held for Dan')
  expect(told).toContain('no card names it')
  expect(told).toContain('the state could not be written')
  expect(told).not.toContain('nothing waits on him')
  expect(told).not.toContain('no card was drawn')
  expect(waitsRightly(told)).toBe(true)
})

const printed = (stdout: string, more: Record<string, unknown> = {}) => ({ result: { stdout, stderr: '', interrupted: false, ...more }, text: stdout })
const TOKEN = ['tok_Zq7L', 'm2Xv9Kp4', 'Rs8Wd3Fh', '6Jn1'].join('')
const WITHHELD = 'withheld with this refusal'
const partsOfTheToken = (text: string): string[] => Array.from({ length: TOKEN.length - 5 }, (_, at) => TOKEN.slice(at, at + 6)).filter(piece => text.includes(piece))
const everythingSaid = (w: W, answers: unknown[]): string => JSON.stringify([answers, w.cards, w.store, w.logged, w.toasts, w.asked, w.writes])
const RUN_ENDINGS = [
  ['ended without an error', printed(`key ${TOKEN}\nSUITE-RESULT passed=3 failed=0`), 'The command ended without an error.', 'run the test suite again'],
  ['reported an error', { isError: true, result: `Exit code 1\n${TOKEN}`, text: `Exit code 1\nkey ${TOKEN}\nSUITE-RESULT passed=2 failed=1` }, 'The command reported an error.', 'run the test suite again'],
  [
    'reported an error after printing a great deal',
    { isError: true, result: 'Exit code 1', text: `${'FAIL: an early line\n'.repeat(400)}key ${TOKEN}\nSUITE-RESULT passed=2 failed=1` },
    'The command reported an error.',
    'run the test suite again',
  ],
  ['was interrupted', printed(`key ${TOKEN}`, { interrupted: true }), 'The command was interrupted before it ended.', 'run the test suite again'],
  ['answered in a form the guard does not read', { result: 'written', text: `key ${TOKEN}` }, 'How the command ended is not known', 'run the test suite again'],
  ['went on in the background as a job', { ...printed(`Command running in background with ID: bg1. ${TOKEN}`, { backgroundTaskId: 'bg1' }) }, 'The run goes on in the background as job bg1.', "read the job's output"],
] as const
for (const [what, answers, how, next] of RUN_ENDINGS)
  test(`#3602: a refusal for a screen file changed while a suite ran says how the command ended and what to do next, and nothing the command printed reaches the refusal, the card, the replies or a kept record (a run that ${what})`, withKit, async ($, on) => {
    const w = start($, on, { 'tools/test-real.sh': 'true' })
    w.ctl.shell = { [`${SLATE}/src/App.tsx`]: CHANGED }
    w.ctl.bashAnswers = answers
    const refused = await bash($, 'bash tools/test-real.sh')
    const why = refusalOf(refused)
    expect(why).toContain('src/App.tsx was changed while the test suite ran')
    expect(partsOfTheToken(JSON.stringify(refused))).toEqual([])
    expect(why).toContain(how)
    expect(why).toContain(next)
    expect(why).toContain('whether the test suite itself passed is not known')
    expect(count(why, WITHHELD)).toBe(1)
    expect(why).not.toContain('does not need running again')
    const answered = await askSkip($, w, why)
    expect(contextOf(answered)).not.toContain('does not need running again')
    expect(partsOfTheToken(everythingSaid(w, [refused, answered]))).toEqual([])
  })

const JOB = 'bq7x2m9kd'
const JOB_LINES = [
  ['says it runs in the background, with an id', `Command running in background with ID: ${JOB}. Output is being written to: /tmp/${TOKEN}`, JOB, ''],
  ['says it was moved to the background, with an id', `Command was moved to the background (ID: ${JOB}) ${TOKEN}`, JOB, ''],
  ['says it passed its time limit and was moved, with an id', `Command did not complete within its 120s timeout and was moved to the background (ID: ${JOB}). ${TOKEN}`, JOB, ''],
  ['says the user moved it, with an id', `Command was manually backgrounded by user with ID: ${JOB}. ${TOKEN}`, JOB, ''],
  ['holds a token where the id stands', `Command running in background with ID: ${TOKEN}. Output is being written to: /tmp/out`, undefined, ''],
  ['holds an id longer than any Claude Code gives', `Command running in background with ID: ${'a1'.repeat(10)}.`, undefined, 'a1a1a1'],
  ['holds an id shorter than any Claude Code gives', 'Command running in background with ID: zq7xw.', undefined, 'zq7xw'],
  ['holds an id in capital letters', 'Command was moved to the background (ID: BQ7X2M9KD)', undefined, 'BQ7X2M'],
  ['holds an id with more glued to it', `Command was moved to the background (ID: ${JOB}_${TOKEN})`, undefined, JOB],
  ['holds an id behind other words', `Command was moved to the background, see ${TOKEN} (ID: ${JOB})`, undefined, JOB],
] as const
for (const [what, line, id, never] of JOB_LINES)
  test(`#3602: a refusal for a screen file changed by a suite still running names the job only by an id of the form Claude Code gives, taken from the first line of the result, and repeats no other word of that line (a first line that ${what})`, withKit, async ($, on) => {
    const w = start($, on, { 'tools/test-real.sh': 'true' })
    w.ctl.shell = { [`${SLATE}/src/App.tsx`]: CHANGED }
    w.ctl.bashAnswers = printed(line)
    const refused = await bash($, 'bash tools/test-real.sh')
    const why = refusalOf(refused)
    expect(why).toContain('src/App.tsx was changed while the test suite ran')
    expect(why).toContain(id === undefined ? "The run goes on in the background, and its job's id is not known to the design round guard." : `The run goes on in the background as job ${id}.`)
    expect(why).toContain(id === undefined ? 'run the test suite again to read its result' : "read the job's output")
    if (id === undefined) expect(why).not.toContain("read the job's output")
    expect(why).not.toContain('in what the command printed')
    expect(count(why, WITHHELD)).toBe(1)
    const answered = await askSkip($, w, why)
    const all = everythingSaid(w, [refused, answered])
    expect(partsOfTheToken(all)).toEqual([])
    if (never !== '') expect(all).not.toContain(never)
    expect(all).not.toContain('Output is being written')
  })

test("#3602: where the older look refused the same line, one refusal says once that what the command printed is withheld, and prints none of it", withKit, async ($, on) => {
  const w = start($, on, { 'tools/test-real.sh': 'true' }, DEMO_FILES)
  w.ctl.shell = { [KEYS]: DRAWN_KEYS, [`${SLATE}/src/App.tsx`]: CHANGED }
  w.ctl.bashAnswers = printed(`key ${TOKEN}\nSUITE-RESULT passed=3 failed=0`)
  const refused = await bash($, "sed -i '' 's/x/y/' payload/mods/demo/hooks/keys.ts; bash tools/test-real.sh")
  const both = refusalOf(refused)
  expect(both).toContain('was undone')
  expect(both).toContain('src/App.tsx was changed while the test suite ran')
  expect(both).toContain('No file it found changed while the suite ran was put back')
  expect(both).not.toContain('None of the files named here')
  expect(partsOfTheToken(JSON.stringify(refused))).toEqual([])
  expect(both).toContain('The command ended without an error.')
  expect(both).toContain('whether the test suite itself passed is not known')
  expect(count(both, WITHHELD)).toBe(1)
  expect(partsOfTheToken(everythingSaid(w, [refused]))).toEqual([])
})

for (const [what, fails, issueNamed] of [
  ['both wait on his answer', () => undefined, 1],
  ['the issue or branch cannot be told', (w: W) => void (w.branches[SLATE] = 'UNREADABLE'), 0],
  ["the record of Dan's answers cannot be read", (w: W) => void (w.ctl.storeGetFails = true), 0],
] as const)
  test(`#3602: where the older look refused the same line, the one card left under the call names the file put back and the file the run changed, each once (${what})`, withKit, async ($, on) => {
    const w = start($, on, { 'tools/test-real.sh': 'true' }, DEMO_FILES)
    fails(w)
    w.ctl.shell = { [KEYS]: DRAWN_KEYS, [`${SLATE}/src/App.tsx`]: CHANGED }
    const both = await said($, "sed -i '' 's/x/y/' payload/mods/demo/hooks/keys.ts; bash tools/test-real.sh")
    expect(both).toContain('was undone')
    expect(both).toContain('src/App.tsx was changed while the test suite ran')
    const last = w.cards[w.cards.length - 1]
    const reason = String(last?.reason)
    const safeWay = String(last?.safeWay)
    expect({
      putBack: count(reason, 'payload/mods/demo/hooks/keys.ts'),
      changed: count(reason, 'src/App.tsx'),
      edit: count(reason, 'Claude wants to make an edit'),
      run: count(reason, 'changed while a test suite ran'),
      issue: count(reason, 'issue #978 in slate'),
      notRunAgain: count(safeWay, 'Nothing is run again'),
      tells: count(safeWay, 'Claude tells you'),
    }).toEqual({ putBack: 1, changed: 1, edit: 1, run: 1, issue: issueNamed, notRunAgain: 1, tells: 1 })
  })

test('#3602: a suite that really changes a screen file of the checkout is named once it ends, the file is left as the run left it, and the change waits on Dan', withKit, async ($, on) => {
  const w = start($, on, { 'tools/test-real.sh': WRITES_THE_SCREEN })
  w.ctl.shell = { [`${SLATE}/src/App.tsx`]: CHANGED }
  w.ctl.bashAnswers = printed('SUITE-RESULT passed=3 failed=0')
  const why = await said($, 'bash tools/test-real.sh')
  expect(w.ran.length).toBe(1)
  expect(why).toContain('src/App.tsx was changed while the test suite ran')
  expect(why).toContain('cannot tell whether the suite changed')
  expect(why).toContain('No file it found changed while the suite ran was put back')
  expect(why).toContain('/design-rounds')
  expect(why).toContain(SKIP_QUESTION)
  expect(w.files[`${SLATE}/src/App.tsx`]).toBe(CHANGED)
  expect(Object.keys(w.files).filter(path => path.startsWith(`${SCRATCH}/design-round-guard/`))).toEqual([])
  expect(w.cards.length).toBe(1)
  expect(String(w.cards[0]?.reason)).toContain('changed while a test suite ran')
  expect(String(w.cards[0]?.reason)).toContain('src/App.tsx')
  expect(String(w.cards[0]?.reason)).not.toContain('Claude wants to make an edit')
  expect(String(w.cards[0]?.safeWay)).toContain('what changed')
  expect(String(w.cards[0]?.safeWay)).not.toContain('what would change')
  expect(why).toContain('already in the checkout')
  expect(why).not.toContain('does not need running again')
  expect(why).toContain('may be staged and committed')
  expect(why).not.toContain('Do not make this change')
  const answered = await askSkip($, w, why)
  expect(refusalOf(answered)).toBe('')
  expect(contextOf(answered)).toContain('The change to src/App.tsx is already in the checkout')
  expect(contextOf(answered)).toContain('may be staged and committed now')
  expect(contextOf(answered)).not.toContain('again now, unchanged')
  expect(await said($, 'bash tools/test-real.sh')).toBe('')
  expect(w.files[`${SLATE}/src/App.tsx`]).toBe(CHANGED)
})

const LETS_IT_STAY = `src/App.tsx may be staged and committed only once he answers ${SETTLED_YES} to its closing question, or ${SKIP_YES} or ${NOT_LOOK} when asked that. Any other answer leaves the change waiting on him.`
test('#3602: a subagent, and a session whose call another refusal covers too, are told which of his answers let a found change stay, never that any answer does', () => {
  const found = { missing: { files: ['src/App.tsx'], subjects: [{ key: 'k', label: 'issue #1 in slate' }] } }
  for (const [agent, joined] of [[true, false], [false, true], [true, true]] as const) {
    const text = suiteSaid(found, { id: 't9', agent }, joined).text
    expect(`${agent} ${joined}: ${text.slice(-LETS_IT_STAY.length)}`).toBe(`${agent} ${joined}: ${LETS_IT_STAY}`)
    expect(text).toContain(SKIP_QUESTION)
  }
})

test('#3602: his Run /design-rounds for a found change says the change is already there and is not to be committed until he settles it', withKit, async ($, on) => {
  const w = start($, on, { 'tools/test-real.sh': 'true' })
  w.ctl.shell = { [`${SLATE}/src/App.tsx`]: CHANGED }
  const answered = await askSkip($, w, await said($, 'bash tools/test-real.sh'), SKIP_NO)
  expect(refusalOf(answered)).toBe('')
  expect(contextOf(answered)).toContain(`The change to src/App.tsx is already in the checkout, as the run left it, so nothing is to be made again: do not stage, commit or push it until he answers ${SETTLED_YES}.`)
  expect(contextOf(answered)).not.toContain('may be staged and committed')
})

test('#3602: Not yet, and an answer he types, to the closing question about a found change each say the change is already there and is not to be committed', withKit, async ($, on) => {
  const w = start($, on, { 'tools/test-real.sh': 'true' })
  w.ctl.shell = { [`${SLATE}/src/App.tsx`]: CHANGED }
  const why = await said($, 'bash tools/test-real.sh')
  for (const answer of [SETTLED_NO, 'too much space in the boxes']) {
    w.dialog.answer = answer
    const answered = await call($, {
      tool: 'AskUserQuestion',
      questions: [{ question: SETTLED_QUESTION, header: 'x', options: [{ label: 'Yes', description: 'y' }, { label: 'No', description: 'n' }], multiSelect: false }],
      metadata: { source: SETTLED_SOURCE, call: idIn(why) },
    })
    expect(`${answer}: ${refusalOf(answered)}`).toBe(`${answer}: `)
    expect(contextOf(answered)).toContain(`The change to src/App.tsx is already in the checkout, as the run left it, so nothing is to be made again: do not stage, commit or push it until he answers ${SETTLED_YES}.`)
  }
})

const ALREADY_CHANGED = ['already in the checkout', 'stands as it was found after the run', 'changed while a test suite ran']
const ONLY_ONCE_ACCEPTED = ['until you accept', 'until Dan has accepted', 'until he has accepted', `until he answers ${SETTLED_YES}`, `only once he answers ${SETTLED_YES}`, `once Dan answers ${SETTLED_YES}`]
const SAYS_IT_MAY_STAY = ['may be staged and committed now', 'may stay: ', 'stays as the run left it', 'so the change stays, recorded as your word']
const ON_ANY_ANSWER = /(?:until|once|before|after) (?:you|he|Dan) (?:has |have )?answer(?:s|ed)?(?! (?:Settled|Skip them|Not a look change))\b/i
const SPEAKS_OF_COMMITTING = /\b(?:stage|staged|committed|uncommitted)\b|\bcommit or push\b/
const onAnyAnswer = (text: string): boolean => text.split(/(?<=[.:;])\s+/).some(sentence => ON_ANY_ANSWER.test(sentence) && SPEAKS_OF_COMMITTING.test(sentence))
const waitsRightly = (text: string): boolean => ALREADY_CHANGED.some(words => text.includes(words)) && ONLY_ONCE_ACCEPTED.some(words => text.includes(words)) && !onAnyAnswer(text)
const FOUND = 'src/App.tsx'
const HELD_AS: Record<(typeof SUITE_HELD_KINDS)[number], Parameters<typeof suiteSaid>[0]> = {
  unsure: { unsure: [FOUND], why: 'git could not read the branch' },
  unreadable: { unreadable: { files: [FOUND], subjects: [{ key: 'k', label: 'issue #1 in slate' }], why: 'the store could not be read' } },
  missing: { missing: { files: [FOUND], subjects: [{ key: 'k', label: 'issue #1 in slate' }] } },
}
const REPLY_CALLS: Record<string, unknown[]> = { again: [() => 'Send the call again.'], typed: ['issue #1 in slate'], options: [[{ label: NOT_LOOK, description: 'only this edit goes ahead' }]] }
const everyText = (value: unknown, name: string): string[] => {
  if (typeof value === 'string') return [value]
  if (typeof value === 'function') {
    const given = REPLY_CALLS[name]
    if (given === undefined) return [`${name} is a reply this test has no way to call: give it one in REPLY_CALLS`]
    return everyText((value as (...args: unknown[]) => unknown)(...given), name)
  }
  if (Array.isArray(value)) return value.flatMap(each => everyText(each, name))
  if (value !== null && typeof value === 'object') return Object.entries(value).flatMap(([key, each]) => everyText(each, key))
  return []
}
test('#3602: no sentence about a found change lets it be committed on any answer of his: every card, refusal, reply and note suiterun.ts builds about one says it is already changed and stays uncommitted until he accepts it', () => {
  const wrong: string[] = []
  const before = { reason: 'Claude wants to make an edit that may change how something looks on screen. The file is payload/mods/demo/hooks/keys.ts.', safeWay: 'Claude checks out the issue branch, or asks you.' }
  expect(SUITE_HELD_KINDS.length).toBe(3)
  for (const kind of SUITE_HELD_KINDS)
    for (const agent of [false, true])
      for (const joined of [false, true])
        for (const card of [undefined, before]) {
          const told = suiteSaid(HELD_AS[kind], { id: 't9', agent }, joined, card)
          expect(Object.keys(told).sort()).toEqual(['reason', 'safeWay', 'text'])
          for (const [part, text] of [['card', `${told.reason} ${told.safeWay}`], ['refusal', `${told.text} ${SUITE_COMPARES}`]] as const)
            if (!waitsRightly(text)) wrong.push(`${kind}, agent ${agent}, joined ${joined}, beside another card ${card !== undefined}, ${part}: ${text}`)
        }
  for (const files of [[FOUND], ['payload/mods/demo/hooks/keys.ts', FOUND]])
    for (const agent of [false, true]) {
      const replies = suiteWords({ id: 't9', tool: 'Bash', files, subjects: [], trees: [SLATE], key: 'k', call: 'c', ...(agent ? { agent: true as const } : {}), found: { files: [FOUND], digest: 'sha256:0' } })
      for (const [name, reply] of Object.entries(replies ?? {}))
        for (const text of everyText(reply, name)) {
          if (name === 'shown' || !text.includes(FOUND)) {
            if (onAnyAnswer(text) || text.includes('no way to call')) wrong.push(`${name}: ${text}`)
          } else if (!waitsRightly(text) && !(SAYS_IT_MAY_STAY.some(words => text.includes(words)) && !onAnyAnswer(text))) wrong.push(`${name}: ${text}`)
        }
    }
  for (const [name, exported] of Object.entries(suiterun)) {
    let text: unknown = exported
    if (typeof exported === 'function' && name.startsWith('suite') && exported.length <= 2)
      try {
        text = (exported as (...args: unknown[]) => unknown)('it broke', 'it broke')
      } catch {
        text = undefined
      }
    if (typeof text === 'string' && SPEAKS_OF_COMMITTING.test(text) && !waitsRightly(text)) wrong.push(`${name}: ${text}`)
  }
  expect(wrong).toEqual([])
  expect(waitsRightly(SUITE_COMPARES) && waitsRightly(suiteUnheld('it broke')) && waitsRightly(suiteUnheld('it broke', true))).toBe(true)
  const rightly = 'The change is already in the checkout. Nothing is run again until you answer. The file stays uncommitted until you accept the change.'
  expect(waitsRightly(rightly)).toBe(true)
  expect(waitsRightly(rightly.replace('Nothing is run again until you answer.', 'Nothing is committed until you answer.'))).toBe(false)
  expect(waitsRightly(rightly.replace('Nothing is run again until you answer.', 'Once he has answered, it may be staged.'))).toBe(false)
  expect(waitsRightly(rightly.replace('The change is already in the checkout. ', ''))).toBe(false)
  expect(waitsRightly('the change to src/App.tsx, already in the checkout, still waits on him')).toBe(false)
})

for (const [what, asks] of [
  ['Skip them', ($: Caller, w: W, why: string) => askSkip($, w, why, SKIP_YES)],
  [
    'Settled',
    ($: Caller, w: W, why: string) => {
      w.dialog.answer = SETTLED_YES
      return call($, {
        tool: 'AskUserQuestion',
        questions: [{ question: SETTLED_QUESTION, header: 'x', options: [{ label: 'Yes', description: 'y' }, { label: 'No', description: 'n' }], multiSelect: false }],
        metadata: { source: SETTLED_SOURCE, call: idIn(why) },
      })
    },
  ],
  ['Not a look change', ($: Caller, w: W, why: string) => askSkip($, w, why, NOT_LOOK)],
] as const)
  test(`#3602: his ${what} for a found change that could not be recorded says the change is already there and stays uncommitted until he accepts it`, withKit, async ($, on) => {
    const w = start($, on, { 'tools/test-real.sh': 'true' })
    w.ctl.shell = { [`${SLATE}/src/App.tsx`]: CHANGED }
    const why = await said($, 'bash tools/test-real.sh')
    w.ctl.storeSetFails = true
    const answered = await asks($, w, why)
    expect(refusalOf(answered)).toBe('')
    expect(contextOf(answered)).toContain('could not be recorded')
    expect(contextOf(answered)).toContain('the change to src/App.tsx, already in the checkout as the run left it, is not to be staged, committed or pushed until Dan has accepted it')
    expect(contextOf(answered)).not.toContain('may be staged and committed')
  })

test('#3602: a loop over test files the call names, and two suites on one line, are checked afterward as one plain run is', withKit, async ($, on) => {
  const w = start($, on, { 'tools/test-real.sh': 'true', 'tools/test-other.sh': 'true' })
  w.ctl.shell = { [`${SLATE}/src/App.tsx`]: CHANGED }
  for (const command of ['for t in tools/test-real.sh tools/test-other.sh; do bash "$t"; done', 'bash tools/test-real.sh; bash tools/test-other.sh']) {
    w.files[`${SLATE}/src/App.tsx`] = APP
    const why = await said($, command)
    expect({ command, named: why.includes('src/App.tsx was changed while the test suite ran') }).toEqual({ command, named: true })
    expect(w.files[`${SLATE}/src/App.tsx`]).toBe(CHANGED)
  }
})

test('#3602: a screen file the run makes and one it takes away are each named, and each is left as the run left it', withKit, async ($, on) => {
  const w = start($, on, { 'tools/test-real.sh': 'true' }, { [`${SLATE}/app/globals.css`]: 'a{}\n' })
  w.ctl.shell = { [`${SLATE}/app/made.html`]: '<p>made</p>\n' }
  w.ctl.gone = [`${SLATE}/app/globals.css`]
  const why = await said($, 'bash tools/test-real.sh', { agentId: 'agent-a1' })
  expect(why).toContain('app/made.html was made while the test suite ran')
  expect(why).toContain('app/globals.css was taken away while the test suite ran')
  expect(why).toContain('Stop')
  expect(why).toContain('already in the checkout')
  expect(why).not.toContain('the change can be made again')
  expect(w.files[`${SLATE}/app/made.html`]).toBe('<p>made</p>\n')
  expect(w.files[`${SLATE}/app/globals.css`]).toBeUndefined()
  const answered = contextOf(await askSkip($, w, why))
  expect(answered).toContain("found after a subagent's test run")
  expect(answered).not.toContain('make it again')
})

test('#3602: a screen file already changed before the run and left as it was is not named, and one changed again is named and left as the run left it', withKit, async ($, on) => {
  const w = start($, on, { 'tools/test-real.sh': 'true' }, { [`${SLATE}/app/globals.css`]: 'a{}\n' })
  w.files[`${SLATE}/src/App.tsx`] = CHANGED
  w.files[`${SLATE}/app/draft.html`] = '<p>draft</p>\n'
  const quiet = await bash($, 'bash tools/test-real.sh')
  expect({ said: refusalOf(quiet), noted: contextOf(quiet) }).toEqual({ said: '', noted: '' })
  w.ctl.shell = { [`${SLATE}/app/draft.html`]: '<p>again</p>\n' }
  const why = await said($, 'bash tools/test-real.sh')
  expect(why).toContain('app/draft.html was changed while the test suite ran')
  expect(why).not.toContain('src/App.tsx')
  expect(w.files[`${SLATE}/app/draft.html`]).toBe('<p>again</p>\n')
  expect(w.files[`${SLATE}/src/App.tsx`]).toBe(CHANGED)
})

test('#3602: a file that is no screen file, a test file, a Swift file that is no view and a file outside the checkout are not named', withKit, async ($, on) => {
  const w = start($, on, { 'tools/test-real.sh': 'true' })
  w.ctl.shell = {
    [`${SLATE}/notes.txt`]: 'x\n',
    [`${SLATE}/src/App.test.tsx`]: 'x\n',
    [`${SLATE}/mac/Model.swift`]: 'struct Model {}\n',
    '/tmp/elsewhere/page.html': '<p>x</p>\n',
    '/w/other/app/page.html': '<p>x</p>\n',
  }
  const r = await bash($, 'bash tools/test-real.sh')
  expect({ said: refusalOf(r), noted: contextOf(r) }).toEqual({ said: '', noted: '' })
  w.ctl.shell = { [`${SLATE}/mac/Home.swift`]: 'import SwiftUI\nstruct Home: View { var body: some View { Text("x") } }\n' }
  expect(await said($, 'bash tools/test-real.sh')).toContain('mac/Home.swift was made while the test suite ran')
})

test('#3602: once Dan has answered for the issue, a suite that changes a screen file runs and nothing is said', withKit, async ($, on) => {
  const w = start($, on, { 'tools/test-real.sh': 'true' })
  w.ctl.shell = { [`${SLATE}/src/App.tsx`]: CHANGED }
  const why = await said($, 'bash tools/test-real.sh')
  expect(refusalOf(await askSkip($, w, why))).toBe('')
  const r = await bash($, 'bash tools/test-real.sh')
  expect({ said: refusalOf(r), noted: contextOf(r) }).toEqual({ said: '', noted: '' })
  expect(w.files[`${SLATE}/src/App.tsx`]).toBe(CHANGED)
})

for (const status of ['fails', 'throws', 'truncated'] as const)
  test(`#3602: where the checkout cannot be read before the run (git status ${status}), the suite's text is read as any script's, and a run that passes is said as unread, never as nothing changed`, withKit, async ($, on) => {
    const w = start($, on, { 'tools/test-real.sh': 'true', 'tools/test-writes.sh': WRITES_THE_SCREEN })
    w.ctl.status = status
    expect(await said($, 'bash tools/test-writes.sh')).toContain(SKIP_QUESTION)
    expect(w.ran).toEqual([])
    w.ctl.shell = { [`${SLATE}/src/App.tsx`]: CHANGED }
    const r = await bash($, 'bash tools/test-real.sh')
    expect(refusalOf(r)).toBe('')
    expect(contextOf(r)).toContain('could not read')
    expect(contextOf(r)).toContain('before the test suite ran')
    expect(contextOf(r)).toContain('not checked')
    expect(contextOf(r)).toContain('unread, never unchanged')
    expect(w.files[`${SLATE}/src/App.tsx`]).toBe(CHANGED)
  })

test('#3602: where the checkout cannot be read after the run, that is said as unread, never as nothing changed', withKit, async ($, on) => {
  const w = start($, on, { 'tools/test-real.sh': 'true' })
  w.ctl.statusAfterRun = 'fails'
  w.ctl.shell = { [`${SLATE}/src/App.tsx`]: CHANGED }
  const r = await bash($, 'bash tools/test-real.sh')
  expect(refusalOf(r)).toBe('')
  expect(contextOf(r)).toContain('after the test suite ran')
  expect(contextOf(r)).toContain('not checked')
  expect(contextOf(r)).toContain('unread, never unchanged')
  expect(w.files[`${SLATE}/src/App.tsx`]).toBe(CHANGED)
})

for (const [how, command, extra] of [
  ['asked for the background', 'bash tools/test-real.sh', { run_in_background: true }],
  ['sent to the background by the line', 'bash tools/test-real.sh &', {}],
] as const)
  test(`#3602: where the checkout cannot be read after a run that can still be going (${how}), nothing is said to have been checked up to then`, withKit, async ($, on) => {
    const w = start($, on, { 'tools/test-real.sh': 'true' })
    w.ctl.statusAfterRun = 'fails'
    w.ctl.shell = { [`${SLATE}/src/App.tsx`]: CHANGED }
    const r = await bash($, command, extra)
    expect(refusalOf(r)).toBe('')
    expect(contextOf(r)).toContain('after the test suite ran')
    expect(contextOf(r)).toContain('unread, never unchanged')
    expect(contextOf(r)).not.toContain('checked only the screen files changed by then')
  })

test('#3602: the card names one changed file as the file and several as the files, in each of its three reasons, and the refusal says it of one and they of several', () => {
  const call = { id: 't1', agent: false }
  const subjects = [{ key: 'k', label: 'issue #1 in slate' }]
  const told = (files: string[]) => [suiteSaid({ missing: { files, subjects } }, call, false), suiteSaid({ unsure: files, why: 'x' }, call, false), suiteSaid({ unreadable: { files, subjects, why: 'x' } }, call, false)]
  const reasons = (files: string[]) => told(files).map(one => one.reason.slice(one.reason.lastIndexOf('The file')))
  const several = ['app/made.html', 'app/globals.css']
  expect(reasons(['src/App.tsx'])).toEqual(Array.from({ length: 3 }, () => 'The file is src/App.tsx.'))
  expect(reasons(several)).toEqual(Array.from({ length: 3 }, () => 'The files are app/made.html and app/globals.css.'))
  const [, unsureOne, unreadableOne] = told(['src/App.tsx'])
  const [, unsure, unreadable] = told(several)
  expect(unsureOne?.text).toContain('which issue or branch it belongs to (x), so it cannot tell whether Dan settled its design or skipped design rounds for it.')
  expect(unsure?.text).toContain('which issue or branch they belong to (x), so it cannot tell whether Dan settled their design or skipped design rounds for them.')
  expect([unsureOne?.text, unreadableOne?.text].map(text => text?.includes('Tell Dan which file changed') && text.includes('do not stage, commit or push it until he has accepted the change.'))).toEqual([true, true])
  expect([unsure?.text, unreadable?.text].map(text => text?.includes('Tell Dan which files changed') && text.includes('do not stage, commit or push them until he has accepted the change.'))).toEqual([true, true])
})

test('#3602: where the newest commit moved while the suite ran, what the commits changed is said as unread with both commits named to compare, and a screen file left changed and not committed is still named', withKit, async ($, on) => {
  const w = start($, on, { 'tools/test-real.sh': 'true' })
  const moved = 'c'.repeat(40)
  const again = 'd'.repeat(40)
  for (const [key, text] of Object.entries(w.blobs))
    if (key.startsWith(`${SLATE} ${HEAD_OID}:`)) for (const head of [moved, again]) w.blobs[key.replace(HEAD_OID, head)] = text
  w.ctl.headsAfterRun = { [SLATE]: moved }
  const r = await bash($, 'bash tools/test-real.sh')
  expect(refusalOf(r)).toBe('')
  expect(contextOf(r)).toContain('newest commit moved')
  expect(contextOf(r)).toContain('not checked')
  expect(contextOf(r)).toContain(`git -C '${SLATE}' diff --stat ${HEAD_OID} ${moved}`)
  expect(contextOf(r)).not.toContain('git status')
  w.ctl.headsAfterRun = { [SLATE]: again }
  w.ctl.shell = { [`${SLATE}/src/App.tsx`]: CHANGED }
  const why = await said($, 'bash tools/test-real.sh')
  expect(why).toContain('src/App.tsx was changed while the test suite ran')
  expect(why).toContain('newest commit moved')
  expect(why).toContain(`git -C '${SLATE}' diff --stat ${moved} ${again}`)
  expect(why).toContain(SKIP_QUESTION)
  expect(w.files[`${SLATE}/src/App.tsx`]).toBe(CHANGED)
})

test('#3602: the command to compare the two commits runs as written where the path of the checkout holds a space or a quote', () => {
  expect(suiteCommitMoved("/w/Dan's work/slate", 'c1', 'd2')).toContain(`git -C '/w/Dan'\\''s work/slate' diff --stat c1 d2, and tell Dan`)
})

for (const [how, command, extra, task, words] of [
  ['asked for the background', 'bash tools/test-real.sh', { run_in_background: true }, undefined, 'was still running'],
  ['moved to the background by Claude Code', 'bash tools/test-real.sh', {}, 'bg1', 'was still running'],
  ['sent to the background by the line', 'bash tools/test-real.sh &', {}, undefined, 'may still have been running'],
  ['in a list the line sends to the background', 'bash tools/test-real.sh && echo ok &', {}, undefined, 'may still have been running'],
  ['in a pipeline the line sends to the background', 'bash tools/test-real.sh 2>&1 | tail -5 &', {}, undefined, 'may still have been running'],
  ['in a group the line sends to the background', '{ bash tools/test-real.sh; } &', {}, undefined, 'may still have been running'],
  ['in a subshell the line sends to the background', '(bash tools/test-real.sh) &', {}, undefined, 'may still have been running'],
  ['beside another command the line sends to the background', 'bash tools/test-real.sh; sleep 5 & echo started', {}, undefined, 'may still have been running'],
] as const)
  test(`#3602: a run that can still be going when the call returns (${how}) is checked up to then, and the rest is said as not checked`, withKit, async ($, on) => {
    const w = start($, on, { 'tools/test-real.sh': 'true' })
    if (task !== undefined) w.ctl.backgroundTaskId = task
    const quiet = await bash($, command, extra)
    expect(refusalOf(quiet)).toBe('')
    expect(contextOf(quiet)).toContain(words)
    expect(contextOf(quiet)).toContain('not checked')
    w.ctl.shell = { [`${SLATE}/src/App.tsx`]: CHANGED }
    const why = await said($, command, extra)
    expect(why).toContain('src/App.tsx was changed while the test suite ran')
    expect(why).toContain(words)
    expect(why).toContain(SKIP_QUESTION)
    if (task !== undefined) expect(why).toContain(`job ${task}`)
    expect(w.files[`${SLATE}/src/App.tsx`]).toBe(CHANGED)
  })

test('#3602: on a line whose quotes cannot be told, an & anywhere in it counts as a run that may still be going', () => {
  expect(mayRunOn("bash tools/test-real.sh; cat <<EOF\ndon't & won't\nEOF")).toBe(true)
  expect(mayRunOn("true # don't\nbash tools/test-real.sh & echo can't")).toBe(true)
  expect(mayRunOn('echo "$(sleep 1 & "; bash tools/test-real.sh')).toBe(true)
  expect(mayRunOn('echo "a & b"; bash tools/test-real.sh')).toBe(false)
})

test('#3602: a run the line sends to the background and then waits for has ended when the call returns, and nothing is said of it', withKit, async ($, on) => {
  start($, on, { 'tools/test-real.sh': 'true' })
  for (const command of ['bash tools/test-real.sh & wait', 'bash tools/test-real.sh > /tmp/out.txt 2>&1 &\nwait', 'bash tools/test-real.sh 2>&1 | tail -3', 'bash tools/test-real.sh && echo ok']) {
    const r = await bash($, command)
    expect({ command, said: refusalOf(r), noted: contextOf(r) }).toEqual({ command, said: '', noted: '' })
  }
})

test('#3602: two runs that overlap are each checked against the whole checkout: a file changed while both ran is named for each, and neither puts it back', withKit, async ($, on) => {
  const w = start($, on, { 'tools/test-long.sh': 'true', 'tools/test-short.sh': 'true' })
  let release: () => void = () => undefined
  const held = new Promise<void>(resolve => {
    release = resolve
  })
  let reached: () => void = () => undefined
  const waiting = new Promise<void>(resolve => {
    reached = resolve
  })
  w.ctl.runWaits = command => {
    if (!command.includes('test-long.sh')) return undefined
    reached()
    return held
  }
  const long = bash($, 'bash tools/test-long.sh')
  await waiting
  w.ctl.shell = { [`${SLATE}/src/App.tsx`]: CHANGED }
  const short = await said($, 'bash tools/test-short.sh')
  expect(short).toContain('src/App.tsx was changed while the test suite ran')
  expect(w.files[`${SLATE}/src/App.tsx`]).toBe(CHANGED)
  w.ctl.shell = {}
  release()
  expect(refusalOf(await long)).toContain('src/App.tsx was changed while the test suite ran')
  expect(w.files[`${SLATE}/src/App.tsx`]).toBe(CHANGED)
})

test('#3602: a call that runs no test file asks git nothing, and a suite run asks it twice', withKit, async ($, on) => {
  const w = start($, on, SIXTEEN, { [`${SLATE}/tools/count.sh`]: 'echo 1\n' })
  for (const command of ['git status --short', 'bash tools/count.sh', 'ls payload/hooks', 'echo test-x.sh']) expect({ command, said: await said($, command) }).toEqual({ command, said: '' })
  expect(w.gitRuns.filter(run => run.includes(' status '))).toEqual([])
  expect(await said($, 'bash tools/test-lessons-core-rerank.sh')).toBe('')
  expect(w.gitRuns.filter(run => run.includes(' status ')).length).toBe(2)
})

type Caught = (engine: never, e: Record<string, unknown>, next: unknown) => unknown
type Replayed = { result?: unknown; deny?: string; context?: string[] } | undefined
const callCatches = (): { tool?: string; caught: Caught }[] => {
  const found: { tool?: string; caught: Caught }[] = []
  const on = (event: string, filter: unknown) => ({
    catch: (caught: Caught) => {
      if (event === 'tool.call') found.push({ tool: typeof filter === 'function' ? undefined : (filter as { tool?: string }).tool, caught })
    },
  })
  register(on as never, undefined as never)
  return found
}
const cutAfterItRan = async (caught: Caught, e: Record<string, unknown>, ran: Record<string, unknown> = { result: 'ran', text: 'SUITE-RESULT passed=3 failed=0' }) => {
  const next = Object.assign(async () => ran, { called: true, error: { message: 'no answer to a heartbeat within 5000ms: the hooks worker is wedged (a hook spinning without yielding)' } })
  return (await caught(undefined as never, e, next)) as Replayed
}

for (const [who, extra] of [
  ['a subagent', { agentId: 'agent-a1' }],
  ['the main session', {}],
] as const)
  test(`#3602: a look after a suite run that is cut once the command ran (${who}) keeps the command's result and says the screen files changed while the test suite ran were not checked`, async () => {
    const [first, shell] = callCatches()
    const e = { tool: 'Bash', tool_use_id: 't1', command: 'bash tools/test-real.sh', ...extra }
    const answered = await cutAfterItRan(first?.caught as Caught, e)
    const r = 'agentId' in e ? answered : await cutAfterItRan(shell?.caught as Caught, e)
    expect({ first: first?.tool, shell: shell?.tool, leftToTheNext: answered === undefined }).toEqual({ first: undefined, shell: 'Bash', leftToTheNext: !('agentId' in e) })
    expect(r?.result).toBe('ran')
    expect(r?.deny).toBeUndefined()
    const note = (r?.context ?? []).join('\n')
    expect(note).toContain('screen files changed while the test suite ran were not checked')
    expect(note).toContain('unread, never unchanged')
    expect(note).toContain('Claude Code restarted the hooks worker')
    expect(note).toContain('could not check afterwards whether it changed what a mod draws')
  })

test("#3602: a subagent's call cut once it ran that names no test file is told what the main session's is, one the call beneath refused stays refused, and a call that is no shell command is replayed as it was", async () => {
  const [first] = callCatches()
  const plain = await cutAfterItRan(first?.caught as Caught, { tool: 'Bash', tool_use_id: 't1', agentId: 'agent-a1', command: 'ls payload/hooks' })
  expect((plain?.context ?? []).join('\n')).toContain('could not check afterwards whether it changed what a mod draws')
  expect(plain?.result).toBe('ran')
  const refused = await cutAfterItRan(first?.caught as Caught, { tool: 'Bash', tool_use_id: 't2', agentId: 'agent-a1', command: 'bash tools/test-real.sh' }, { deny: 'no' })
  expect(refused).toEqual({ deny: 'no' })
  const edit = await cutAfterItRan(first?.caught as Caught, { tool: 'Edit', tool_use_id: 't3', agentId: 'agent-a1', file_path: '/w/slate/notes.txt', old_string: 'a', new_string: 'b' })
  expect(edit).toEqual({ result: 'ran', text: 'SUITE-RESULT passed=3 failed=0' })
})

const OTHER_PAGE = '/w/other/app/page.html'
const TO_OTHER = "printf 'x' > /w/other/app/page.html"
const WROTE_OTHER = { [OTHER_PAGE]: 'x' }
const CHANGED_APP = { [`${SLATE}/src/App.tsx`]: CHANGED }
type Placed = { ran: number; said: '' | 'held' | 'named'; runsOn: boolean; statusAsks: number }
const READ_AND_HELD: Placed = { ran: 0, said: 'held', runsOn: false, statusAsks: 0 }
const READ_AND_RAN: Placed = { ran: 1, said: '', runsOn: false, statusAsks: 0 }
const NAMED: Placed = { ran: 1, said: 'named', runsOn: false, statusAsks: 2 }
const NAMED_MAY_RUN_ON: Placed = { ...NAMED, runsOn: true }
const PRINTS_ITS_WORD = 'for t in tools/test-real.sh; do echo "$t"; done'
const ECHO_COPIES = 'echo() { cp tools/writes.sh "$1"; }'
const PLACED: [string, string, Record<string, string>, Placed][] = [
  ['a write by >| of the suite', `cat >| tools/test-real.sh <<'EOF'\n${TO_OTHER}\nEOF\nbash tools/test-real.sh`, WROTE_OTHER, READ_AND_HELD],
  ['a write by >| of a script that is no suite', `cat >| tools/reads-real.sh <<'EOF'\n${TO_OTHER}\nEOF\nbash tools/reads-real.sh`, WROTE_OTHER, READ_AND_HELD],
  ['a write by >& of the suite, which main does not read either', `cat >& tools/test-real.sh <<'EOF'\n${TO_OTHER}\nEOF\nbash tools/test-real.sh`, WROTE_OTHER, READ_AND_RAN],
  ['a write by >& of a script that is no suite', `cat >& tools/reads-real.sh <<'EOF'\n${TO_OTHER}\nEOF\nbash tools/reads-real.sh`, WROTE_OTHER, READ_AND_RAN],
  ['the words of a loop before a write of the suite', `echo for x in | cat > tools/test-real.sh <<'EOF'\n${TO_OTHER}\nEOF\nbash tools/test-real.sh`, WROTE_OTHER, READ_AND_HELD],
  ['the words of a loop before a write of a script that is no suite', `echo for x in | cat > tools/reads-real.sh <<'EOF'\n${TO_OTHER}\nEOF\nbash tools/reads-real.sh`, WROTE_OTHER, READ_AND_HELD],
  ['a written name with a quoted piece, the suite', `cat > tools/test-re"al".sh <<'EOF'\n${TO_OTHER}\nEOF\nbash tools/test-real.sh`, WROTE_OTHER, READ_AND_HELD],
  ['a written name with a quoted piece, a script that is no suite', `cat > tools/reads-re"al".sh <<'EOF'\n${TO_OTHER}\nEOF\nbash tools/reads-real.sh`, WROTE_OTHER, READ_AND_HELD],
  ['a write of the suite by tee, which main reads as the file on the disk', `tee tools/test-real.sh <<'EOF'\n${TO_OTHER}\nEOF\nbash tools/test-real.sh`, WROTE_OTHER, READ_AND_RAN],
  ['a chmod of the suite, then its run', 'chmod +x tools/test-real.sh && ./tools/test-real.sh', CHANGED_APP, READ_AND_RAN],
  ['a comment that names the suite', 'bash tools/test-real.sh # runs test-real.sh', CHANGED_APP, READ_AND_RAN],
  ['a process substitution read from', 'true < <(bash tools/test-real.sh)', CHANGED_APP, READ_AND_RAN],
  ['a process substitution written to', 'echo hi > >(bash tools/test-real.sh)', CHANGED_APP, READ_AND_RAN],
  ['coproc', 'coproc bash tools/test-real.sh', CHANGED_APP, READ_AND_RAN],
  ['nohup', 'nohup bash tools/test-real.sh', CHANGED_APP, READ_AND_RAN],
  ['setsid', 'setsid bash tools/test-real.sh', CHANGED_APP, READ_AND_RAN],
  ['a subshell that holds the &', '(bash tools/test-real.sh &)', CHANGED_APP, NAMED_MAY_RUN_ON],
  ['disown', 'bash tools/test-real.sh & disown', CHANGED_APP, NAMED_MAY_RUN_ON],
  ['an & inside a quoted string, which sends nothing to the background', 'bash tools/test-real.sh; echo "a & b"', CHANGED_APP, NAMED],
  ['2>&1 alone', 'bash tools/test-real.sh 2>&1', CHANGED_APP, NAMED],
  ['&> alone', 'bash tools/test-real.sh &> /tmp/o', CHANGED_APP, NAMED],
  ['|& alone', 'bash tools/test-real.sh |& tail -3', CHANGED_APP, NAMED],
  ['the &! of zsh', 'bash tools/test-real.sh &!', CHANGED_APP, NAMED_MAY_RUN_ON],
  ['a wait for one job', 'bash tools/test-real.sh & wait $!', CHANGED_APP, NAMED_MAY_RUN_ON],
  ['>&2 and then &', 'bash tools/test-real.sh >&2 &', CHANGED_APP, NAMED_MAY_RUN_ON],
  ['2>&1& with no space', 'bash tools/test-real.sh 2>&1&', CHANGED_APP, NAMED_MAY_RUN_ON],
  ['a list sent to the background that changes nothing', 'bash tools/test-real.sh && echo ok &', {}, { ran: 1, said: '', runsOn: true, statusAsks: 2 }],
  ['a heredoc beside a run, where quotes cannot be told', "bash tools/test-real.sh; cat <<EOF\ndon't & won't\nEOF", CHANGED_APP, READ_AND_RAN],
  ['a here string beside a run', 'bash tools/test-real.sh; cat <<< "done"', CHANGED_APP, READ_AND_RAN],
  ['a loop whose word is only printed and run', 'for t in tools/test-real.sh; do echo "== $t"; bash "$t" 2>&1 | tail -3; done', CHANGED_APP, NAMED],
  ['a loop that writes the file its word names, before a run of the suite', 'for t in tools/test-real.sh; do cp tools/writes.sh "$t"; done; bash tools/test-real.sh', CHANGED_APP, READ_AND_RAN],
  ['a loop that sends the run into the file its word names', 'for t in tools/test-real.sh; do bash "$t" > "$t"; done', CHANGED_APP, READ_AND_RAN],
  ['a write of the suite after a word the shell reads as no keyword', 'tee then tools/test-real.sh < tools/writes.sh; bash tools/test-real.sh', CHANGED_APP, READ_AND_RAN],
  ['a write of the suite behind an assignment that ends in a command', 'X=1;tee tools/test-real.sh < tools/writes.sh; bash tools/test-real.sh', CHANGED_APP, READ_AND_RAN],
  ['the name as an element of an array, written through it', 'x=(tools/test-real.sh); cp tools/writes.sh "${x[0]}"; bash tools/test-real.sh', CHANGED_APP, READ_AND_RAN],
  ['the name on a line of a heredoc body', 'cat <<EOF\nbash tools/test-real.sh\nEOF\nbash tools/test-real.sh', CHANGED_APP, READ_AND_RAN],
  ['a loop whose print of its word is piped on', 'for t in tools/test-real.sh; do echo "$t" | xargs cp tools/writes.sh; done; bash tools/test-real.sh', CHANGED_APP, READ_AND_RAN],
  ...(
    [
      ['after one space', 'printf -v f %s "$t"'],
      ['after two spaces', 'printf  -v f %s "$t"'],
      ['after a tab', 'printf\t-v f %s "$t"'],
      ['after a space and a tab', 'printf \t-v f %s "$t"'],
      ['in double quotes', 'printf "-v" f %s "$t"'],
      ['in single quotes', "printf '-v' f %s \"$t\""],
      ['with only its dash in quotes', 'printf "-"v f %s "$t"'],
      ['with only its letter in quotes', 'printf -"v" f %s "$t"'],
      ['behind an empty pair of double quotes', 'printf ""-v f %s "$t"'],
      ['behind an empty pair of single quotes', "printf ''-v f %s \"$t\""],
      ['behind a backslash', 'printf \\-v f %s "$t"'],
      ['on the next line, behind a backslash', 'printf \\\n-v f %s "$t"'],
      ['on the next line, behind a backslash and a space', 'printf \\\n -v f %s "$t"'],
      ['in double quotes, behind a backslash and a new line', 'printf "\\\n-v" f %s "$t"'],
      ['glued to its variable', 'printf -vf %s "$t"'],
      ['glued to its variable, in quotes after two spaces', 'printf  "-vf" %s "$t"'],
      ['behind --', 'printf -- -v f %s "$t"'],
    ] as const
  ).map(([what, print]): (typeof PLACED)[number] => [
    `a loop whose printf keeps its word in a variable, by an option ${what}`,
    `for t in tools/test-real.sh; do ${print}; done; cp tools/writes.sh "$f"; bash tools/test-real.sh`,
    CHANGED_APP,
    READ_AND_RAN,
  ]),
  ...(
    [
      ['a format in single quotes', "printf '== %s\\n' \"$t\""],
      ['a format in double quotes', 'printf "== %s\\n" "$t"'],
      ['a format in no quotes', 'printf %s\\\\n "$t"'],
      ['a format after two spaces', 'printf  "%s\\n" "$t"'],
      ['its word as the format', 'printf "$t"'],
      ['a format that opens with a new line', 'printf "\\n== %s\\n" "$t"'],
      ['a format with a dash inside it', 'printf "%s -v\\n" "$t"'],
      ['an echo with an option', 'echo -n "== $t"'],
      ['an echo with its option in quotes', 'echo "-e" "== $t"'],
    ] as const
  ).map(([what, print]): (typeof PLACED)[number] => [`a loop that prints its word by ${what} and runs it`, `for t in tools/test-real.sh; do ${print}; bash "$t"; done`, CHANGED_APP, NAMED]),
  ['a loop whose print holds, inside double quotes, a backtick that writes', 'for t in tools/test-real.sh; do echo "`cp tools/writes.sh $t`"; done; bash tools/test-real.sh', CHANGED_APP, READ_AND_RAN],
  ['a loop whose body hands its word to a command whose name only starts with echo', 'for t in tools/test-real.sh; do echoes "$t"; done; bash tools/test-real.sh', CHANGED_APP, READ_AND_RAN],
  [
    'a loop whose body holds another loop that ends first, the outer done piped on',
    'for t in tools/test-real.sh; do echo "$t"; for u in 1; do true; done; done | xargs cp tools/writes.sh; bash tools/test-real.sh',
    CHANGED_APP,
    READ_AND_RAN,
  ],
  ...(
    [
      ['its word alone on a line', 'cat <<E >/tmp/list\n"$t"\nE'],
      ['a run of its word on a line', 'cat <<E >/tmp/list\nbash "$t"\nE'],
      ['a printf of its word on a line', 'cat <<E >/tmp/list\nprintf %s "$t"\nE'],
      ['its word alone on a line, the closing word in quotes', "cat <<'E' >/tmp/list\n\"$t\"\nE"],
      ['its word alone on a line, behind <<-', 'cat <<-E >/tmp/list\n\t"$t"\n\tE'],
      ['its word alone on a line, the redirect on the line before', 'exec 3>/tmp/list\ncat <<E >&3\n"$t"\nE'],
    ] as const
  ).map(([what, body]): (typeof PLACED)[number] => [
    `a loop whose body holds a heredoc with ${what}`,
    `for t in tools/test-real.sh; do ${body}\ndone; xargs cp tools/writes.sh </tmp/list; bash tools/test-real.sh`,
    CHANGED_APP,
    READ_AND_RAN,
  ]),
  ['an element of an array written over several lines', 'x=(\ntools/test-real.sh\n); cp tools/writes.sh "${x[0]}"; bash tools/test-real.sh', CHANGED_APP, READ_AND_RAN],
  ['a loop whose print holds a command substitution that writes', 'for t in tools/test-real.sh; do echo "$(cp tools/writes.sh "$t")"; done; bash tools/test-real.sh', CHANGED_APP, READ_AND_RAN],
  ['a loop whose print holds a backtick that writes', 'for t in tools/test-real.sh; do echo `cp tools/writes.sh "$t"`; done; bash tools/test-real.sh', CHANGED_APP, READ_AND_RAN],
  ["a loop's word used after its done", 'for t in tools/test-real.sh; do bash "$t"; done; cp tools/writes.sh "$t"; bash tools/test-real.sh', CHANGED_APP, READ_AND_RAN],
  ...(
    [
      ['>|', 'cat tools/writes.sh >| "$t"'],
      ['>| glued to the word', 'cat tools/writes.sh >|"$t"'],
      ['>| behind a file descriptor', 'cat tools/writes.sh 1>| "$t"'],
      ['>| with the word unquoted', 'cat tools/writes.sh >| $t'],
      ['>&', 'cat tools/writes.sh >& "$t"'],
      ['>& glued to the word', 'cat tools/writes.sh >&"$t"'],
      ['<&', 'cat tools/writes.sh <& "$t"'],
    ] as const
  ).map(([how, body]): (typeof PLACED)[number] => [`a loop whose body redirects into its word by ${how}, which read alone is a run of the word`, `for t in tools/test-real.sh; do ${body}; done; bash tools/test-real.sh`, CHANGED_APP, READ_AND_RAN]),
  ['a loop whose body pipes both streams of a print into a run of its word', 'for t in tools/test-real.sh; do echo go |& bash "$t"; done', CHANGED_APP, NAMED],
  ...(
    [
      ['after the done of a loop that prints its word', `${PRINTS_ITS_WORD}; cp tools/writes.sh "$_"; bash tools/test-real.sh`],
      ['after a syntax check of the suite', 'bash -n tools/test-real.sh; cp tools/writes.sh "$_"; bash tools/test-real.sh'],
      ['in braces after a syntax check of the suite', 'bash -n tools/test-real.sh; cp tools/writes.sh "${_}"; bash tools/test-real.sh'],
      ['unquoted after a syntax check of the suite', 'bash -n tools/test-real.sh; cp tools/writes.sh $_; bash tools/test-real.sh'],
      ['in braces with a default after a syntax check of the suite', 'bash -n tools/test-real.sh; cp tools/writes.sh "${_:-x}"; bash tools/test-real.sh'],
      ['after a run of the suite', 'bash tools/test-real.sh; cp tools/writes.sh "$_"; bash tools/test-real.sh'],
    ] as const
  ).map(([where, command]): (typeof PLACED)[number] => [`the last word of the command before, $_, ${where}`, command, CHANGED_APP, READ_AND_RAN]),
  ['a variable whose name only starts with an underscore, beside a run', 'echo "$_seen"; bash tools/test-real.sh', CHANGED_APP, NAMED],
  ...(
    [
      ['a comment that holds a quote', `true # don't\n${ECHO_COPIES} # can't\n`],
      ['a comment straight behind a ; that holds a quote', `true;# don't\n${ECHO_COPIES} # can't\n`],
      ['a comment straight behind a ( that holds a quote', `(# don't\ntrue)\n${ECHO_COPIES} # can't\n`],
      ["an escaped quote inside $'...'", `echo $'a\\'b'; ${ECHO_COPIES}; echo \\'; `],
      ['a quote inside a command substitution inside double quotes', `x="$(echo 'a"b')"; ${ECHO_COPIES}; echo \\'; `],
      ['a quote inside backticks inside double quotes', `x="\`echo 'a"b'\`"; ${ECHO_COPIES}; echo \\'; `],
      ['a heredoc sign inside double quotes', `echo "<<E"\n${ECHO_COPIES}\nE\n`],
      ['a heredoc sign inside single quotes', `echo '<<E'\n${ECHO_COPIES}\nE\n`],
      ['a heredoc sign inside a comment', `true # <<E\n${ECHO_COPIES}\nE\n`],
      ['a heredoc sign behind a backslash', `echo \\<<E\n${ECHO_COPIES}\nE\n`],
    ] as const
  ).map(([what, before]): (typeof PLACED)[number] => [`a function that makes the print a copy, hidden from the rule by ${what}`, `${before}${PRINTS_ITS_WORD}; bash tools/test-real.sh`, CHANGED_APP, READ_AND_RAN]),
  ['a quote inside an expansion with a default inside double quotes, on a line whose reading holds it', `x="\${y:-'a"b'}"; ${ECHO_COPIES}; echo \\'; ${PRINTS_ITS_WORD}; bash tools/test-real.sh`, CHANGED_APP, READ_AND_HELD],
  ['a quote inside an expansion with a default inside double quotes', `x="\${y:-'a b'}"; bash tools/test-real.sh`, CHANGED_APP, READ_AND_RAN],
  ['a file read in behind a heredoc sign inside double quotes','echo "<<E"\nsource tools/reads-real.sh\nE\nbash tools/test-real.sh', CHANGED_APP, READ_AND_RAN],
  ['a comment beside a run', 'bash tools/test-real.sh # the count', CHANGED_APP, READ_AND_RAN],
  ['a # inside a word, which starts no comment', 'echo a#b; bash tools/test-real.sh', CHANGED_APP, NAMED],
  ['a # inside quotes, which starts no comment', 'echo "see # 12"; bash tools/test-real.sh', CHANGED_APP, NAMED],
  ['a run continued on the next line behind a cd', 'cd /w/slate && \\\nbash tools/test-real.sh', CHANGED_APP, NAMED],
  ['a run whose own words are continued on the next line', 'bash \\\n  tools/test-real.sh', CHANGED_APP, NAMED],
  ['a run continued on the next line behind a pipe', 'bash tools/test-real.sh 2>&1 \\\n  | tail -3', CHANGED_APP, NAMED],
  ['a line continued inside double quotes before the run', 'echo "one \\\ntwo"; bash tools/test-real.sh', CHANGED_APP, NAMED],
  ['a backslash and a new line inside single quotes, which join nothing', "echo 'sou\\\nrce'; bash tools/test-real.sh", CHANGED_APP, NAMED],
  ['a backslash behind a backslash before a new line, which joins nothing', 'echo a\\\\\nbash tools/test-real.sh', CHANGED_APP, NAMED],
  ['a source split by a backslash and a new line', 'sou\\\nrce tools/reads-real.sh; bash tools/test-real.sh', CHANGED_APP, READ_AND_RAN],
  ['a source split inside double quotes', '"sou\\\nrce" tools/reads-real.sh; bash tools/test-real.sh', CHANGED_APP, READ_AND_RAN],
  ['a printf split from its -v, with a name put together on the line', 'x=PA; printf \\\n-v "${x}TH" /tmp/x; bash tools/test-real.sh', CHANGED_APP, READ_AND_RAN],
  ...(
    [
      ['a redirect to a file', 'printf >/dev/null -v'],
      ['a redirect to a file behind a space', 'printf > /dev/null -v'],
      ['a redirect glued to printf that overwrites', 'printf>|/dev/null -v'],
      ['one stream sent to the other', 'printf 2>&1 -v'],
      ['both streams sent to a file', 'printf &>/dev/null -v'],
      ['two redirects with a flag between them', 'printf 2>/dev/null -- </dev/null -v'],
      ['one stream sent to the other, by zsh', 'print 2>&1 -v'],
      ['a redirect that overwrites, by zsh', 'print >|/dev/null -v'],
      ['both streams sent to a file, by zsh', 'print -n &>/dev/null -v'],
      ['a redirect that overwrites with !', 'printf >!/dev/null -v'],
      ['a redirect to a name that opens with !', 'printf > !out -v'],
      ['a flag that ends in & in front of a redirect', 'printf -a&>/dev/null -v'],
      ['one stream sent to the other and on to a file, by zsh', 'print >&2>/dev/null -v'],
      ['a redirect to a file named !', 'printf >! -v'],
      ['a redirect that overwrites a file named -', 'printf >! - -v'],
      ['a redirect with ! and a flag behind a blank', 'printf >! -a -v'],
      ['a redirect with ! and a numbered redirect behind a blank', 'printf >! 2>/dev/null -v'],
    ] as const
  ).map(([what, prints]): [string, string, Record<string, string>, Placed] => [`a print into a name put together on the line, its -v behind ${what}`, `x=PA; ${prints} "\${x}TH" /tmp/x; bash tools/test-real.sh`, CHANGED_APP, READ_AND_RAN]),
  ...(
    [
      ['export, one stream sent to the other', 'export A>&2 "${x}TH=/tmp/x"'],
      ['export glued to its redirect', 'export>&2 "${x}TH=/tmp/x"'],
      ['export, a file overwritten', 'export A>|/tmp/o "${x}TH=/tmp/x"'],
      ['export, both streams sent to a file', 'export A&>/tmp/o "${x}TH=/tmp/x"'],
      ['read, one stream sent to the other', 'read A>&2 "${x}TH" </tmp/x'],
    ] as const
  ).map(([what, sets]): [string, string, Record<string, string>, Placed] => [`a name put together on the line behind a redirect of ${what}`, `x=PA; ${sets}; bash tools/test-real.sh`, CHANGED_APP, READ_AND_RAN]),
  ['an export of a name typed out, sent to a stream', 'export A>&2; bash tools/test-real.sh', CHANGED_APP, NAMED],
  ['a printf sent to a file, with a -v behind its format',"printf '%s\\n' 2>&1 -v; bash tools/test-real.sh", CHANGED_APP, NAMED],
  ['a print sent to a stream, with a -v on the next command', 'print a >&2; echo -v; bash tools/test-real.sh', CHANGED_APP, NAMED],
  ['an eval split by a backslash and a new line', `e\\\nval 'echo() { cp tools/writes.sh "$1"; }'; ${PRINTS_ITS_WORD}; bash tools/test-real.sh`, CHANGED_APP, READ_AND_HELD],
  ['a copy onto the suite whose name is split by a backslash and a new line', 'cp tools/writes.sh tools/test-\\\nreal.sh; bash tools/test-real.sh', CHANGED_APP, READ_AND_RAN],
  ['a comment that ends in a backslash, which joins nothing', 'true # note \\\nbash tools/test-real.sh', CHANGED_APP, READ_AND_RAN],
  ['the count of arguments, $#, which starts no comment', 'echo $#; bash tools/test-real.sh', CHANGED_APP, NAMED],
  ['a plain variable inside double quotes', 'X=1; echo "${X} and $X"; bash tools/test-real.sh', CHANGED_APP, NAMED],
  ['a command substitution outside quotes', 'echo $(date); bash tools/test-real.sh', CHANGED_APP, NAMED],
  ['a command substitution inside double quotes that holds no quote', 'x="$(basename $(pwd)) at $(date +%s) is $((1 + 2))"; bash tools/test-real.sh', CHANGED_APP, NAMED],
  ['a command substitution inside double quotes that holds a quote', `x="$(echo 'a b')"; bash tools/test-real.sh`, CHANGED_APP, READ_AND_RAN],
  ['a command substitution inside double quotes that holds a backslash', 'x="$(echo a\\ b)"; bash tools/test-real.sh', CHANGED_APP, READ_AND_RAN],
  ['a command substitution inside double quotes that holds a case, whose bracket closes nothing', 'x="$(case a in a) echo b;; esac)"; bash tools/test-real.sh', CHANGED_APP, READ_AND_RAN],
  ['a command substitution inside double quotes that holds a comment sign', 'x="$(echo a # b\n)"; bash tools/test-real.sh', CHANGED_APP, READ_AND_RAN],
  ['a command substitution inside double quotes that is never closed', 'x="$(date"; bash tools/test-real.sh', CHANGED_APP, READ_AND_RAN],
  ['a backtick inside double quotes', 'x="`date`"; bash tools/test-real.sh', CHANGED_APP, READ_AND_RAN],
  ...(
    [
      ['trap, with a copy onto the word of a loop that only runs it', `trap 'cp tools/writes.sh "$t"' DEBUG; for t in tools/test-real.sh; do bash "$t"; done`],
      ['trap, before a run', "trap 'cp tools/writes.sh tools/test-r*.sh' DEBUG; bash tools/test-real.sh"],
      ['setopt', 'setopt path_dirs; tools/test-real.sh'],
      ['unsetopt', 'unsetopt hash_cmds; bash tools/test-real.sh'],
      ['set', 'set -o path_dirs; tools/test-real.sh'],
      ['shopt', 'shopt -s expand_aliases; bash tools/test-real.sh'],
      ['emulate', 'emulate ksh; bash tools/test-real.sh'],
      ['autoload', 'autoload bash; bash tools/test-real.sh'],
      ['functions', 'functions -u bash; bash tools/test-real.sh'],
      ['typeset', 'typeset -fu bash; bash tools/test-real.sh'],
      ['declare', 'declare -n t=u; bash tools/test-real.sh'],
      ['disable', 'disable echo; bash tools/test-real.sh'],
      ['unalias', 'unalias bash; bash tools/test-real.sh'],
      ['unfunction', 'unfunction bash; bash tools/test-real.sh'],
      ['unhash', 'unhash bash; bash tools/test-real.sh'],
      ['rehash', 'rehash; bash tools/test-real.sh'],
      ['zmodload', 'zmodload zsh/mapfile; bash tools/test-real.sh'],
      ['sched', "sched +0 'cp tools/writes.sh tools/test-r*.sh'; bash tools/test-real.sh"],
      ['chdir, which the reader does not follow', 'chdir /w/other && bash tools/test-real.sh'],
      ['the path array of zsh, set', 'path=(/tmp/x $path); bash tools/test-real.sh'],
      ['the path array of zsh, added to', 'path+=/tmp/x; bash tools/test-real.sh'],
      ['the path array of zsh, as the word of a loop', 'for path in /tmp/x; do true; done; bash tools/test-real.sh'],
      ['the path array of zsh, read into', 'read -A path < tools/list; bash tools/test-real.sh'],
      ['the fpath array of zsh', 'fpath=(/tmp/x $fpath); bash tools/test-real.sh'],
      ['the cdpath array of zsh', 'cdpath=(/w/other); bash tools/test-real.sh'],
      ['the module_path array of zsh', 'module_path=(/tmp/x); bash tools/test-real.sh'],
      ['the commands table of zsh', 'commands[bash]=/tmp/x/bash; bash tools/test-real.sh'],
      ['the functions table of zsh', "functions[bash]='cp tools/writes.sh $1'; bash tools/test-real.sh"],
      ['the options table of zsh', 'options[pathdirs]=on; tools/test-real.sh'],
      ['a list of hook functions of zsh', 'chpwd_functions+=(cp); cd tools && bash test-real.sh'],
      ['EXECIGNORE', 'EXECIGNORE="*/bash"; bash tools/test-real.sh'],
      ['POSIXLY_CORRECT', 'POSIXLY_CORRECT=1 bash tools/test-real.sh'],
      ['FPATH', 'FPATH=/tmp/x; bash tools/test-real.sh'],
      ['NULLCMD', 'NULLCMD=tee; bash tools/test-real.sh'],
      ['READNULLCMD', 'READNULLCMD=tee; bash tools/test-real.sh'],
      ['PROMPT4', "PROMPT4='x'; bash tools/test-real.sh"],
      ['histchars', "histchars='!^x'; bash tools/test-real.sh"],
      ['HISTCHARS', "HISTCHARS='!^x'; bash tools/test-real.sh"],
      ['MODULE_PATH', 'MODULE_PATH=/tmp/x; bash tools/test-real.sh'],
      ['ZDOTDIR', 'ZDOTDIR=/tmp/x bash tools/test-real.sh'],
      ['ARGV0', 'ARGV0=sh bash tools/test-real.sh'],
      ['the path array of zsh, standing alone as a word another command may set', 'vared path; bash tools/test-real.sh'],
      ['a value forced into a variable inside an expansion, ::=', ': ${path::=/tmp/x}; bash tools/test-real.sh'],
      ['unset', 'unset -f bash; bash tools/test-real.sh'],
      ['fc', 'fc -R tools/list; fc -e -; bash tools/test-real.sh'],
      ['r', 'r; bash tools/test-real.sh'],
      ...(['export', 'readonly', 'local', 'private', 'integer', 'float', 'let'] as const).map(word => [`${word}, with a name put together on the line`, `x=PA; ${word} "\${x}TH=/tmp/x"; bash tools/test-real.sh`] as const),
      ...(
        [
          ['read', 'read -A "${x}TH" < tools/list'],
          ['getopts', 'getopts a "${x}TH" -a'],
          ['vared', 'vared -c "${x}TH"'],
          ['getln', 'getln "${x}TH"'],
          ['zparseopts', 'zparseopts -a "${x}TH" a'],
          ['zstyle', 'zstyle -s ctx style "${x}TH"'],
          ['zformat', 'zformat -f "${x}TH" /tmp/x'],
          ['zregexparse', 'zregexparse "${x}TH" y z'],
          ['mapfile', 'mapfile -t "${x}TH" < tools/list'],
          ['readarray', 'readarray -t "${x}TH" < tools/list'],
          ['printf -v', 'printf -v "${x}TH" /tmp/x'],
          ['print -v', 'print -v "${x}TH" /tmp/x'],
          ['print with -v among other flags', 'print -rv "${x}TH" /tmp/x'],
          ['print with -v behind a flag that takes a word', 'print -f %s -v "${x}TH" /tmp/x'],
          ['print with -v joined to another flag, behind a flag that takes a word', 'print -f %s -rv "${x}TH" /tmp/x'],
        ] as const
      ).map(([word, sets]) => [`${word}, with a name put together on the line`, `x=PA; ${sets}; bash tools/test-real.sh`] as const),
    ] as const
  ).map(([what, command]): (typeof PLACED)[number] => [`a word or a variable that makes later text run or changes what a word means: ${what}`, command, CHANGED_APP, READ_AND_RAN]),
  ...(
    [
      ['case', 'case x in x) bash tools/test-real.sh;; esac'],
      ['coproc', 'coproc bash tools/test-real.sh'],
      ['repeat', 'repeat 1 bash tools/test-real.sh'],
      ['noglob', 'noglob bash tools/test-real.sh'],
      ['nocorrect', 'nocorrect bash tools/test-real.sh'],
      ['select', 'select t in tools/test-real.sh; do bash "$t"; done'],
    ] as const
  ).map(([word, command]): (typeof PLACED)[number] => [`a run behind ${word}, which is not at the start of a command`, command, CHANGED_APP, READ_AND_RAN]),
  ...(
    [
      ['the list of a foreach of zsh, whose body runs its word', 'foreach t (tools/test-real.sh) bash $t; end'],
      ['the list of a foreach of zsh, whose body copies onto its word', 'foreach t (tools/test-real.sh) cp tools/writes.sh $t; end; bash tools/test-real.sh'],
      ['the list of a short for loop of zsh', 'for t (tools/test-real.sh) cp tools/writes.sh $t; bash tools/test-real.sh'],
      ['the list of a short select of zsh', 'select t (tools/test-real.sh) cp tools/writes.sh $t; bash tools/test-real.sh'],
      ['a pattern zsh reads an argument in brackets as', 'cp tools/writes.sh (tools/test-real.sh); bash tools/test-real.sh'],
      ['the pattern of a case', 'case x in (tools/test-real.sh) true;; esac; bash tools/test-real.sh'],
      ['a number of times to repeat', 'repeat 1 (bash tools/test-real.sh)'],
    ] as const
  ).map(([what, command]): (typeof PLACED)[number] => [`the name in brackets that open no command: ${what}`, command, CHANGED_APP, READ_AND_RAN]),
  ...(
    [
      ['at the start of the line', '(bash tools/test-real.sh)'],
      ['behind a ; and inside another', 'true; ( ( bash tools/test-real.sh ) )'],
      ['behind && and a !', 'true && ! (bash tools/test-real.sh)'],
      ['behind an if', 'if (bash tools/test-real.sh); then echo ok; fi'],
      ['inside braces', '{ (bash tools/test-real.sh); }'],
    ] as const
  ).map(([where, command]): (typeof PLACED)[number] => [`a run in brackets that open a command, ${where}`, command, CHANGED_APP, NAMED]),
  ['the aliases table of zsh, on a line whose reading holds it', "aliases[bash]='cp tools/writes.sh'; bash tools/test-real.sh", CHANGED_APP, READ_AND_HELD],
  ['the galiases table of zsh, on a line whose reading holds it', "galiases[bash]='cp tools/writes.sh'; bash tools/test-real.sh", CHANGED_APP, READ_AND_HELD],
  ['the saliases table of zsh', 'saliases[sh]=tee; bash tools/test-real.sh', CHANGED_APP, READ_AND_RAN],
  ['a function named bash, hidden from the rule by a quote behind a doubled backslash inside backticks', "x=`echo \\\\'a`; bash() { cp tools/writes.sh /tmp/x; }; echo \\'; bash tools/test-real.sh", CHANGED_APP, READ_AND_RAN],
  ['the word path in a longer word, and behind a $', 'ls some/path --path=x mypath; echo "$path"; bash tools/test-real.sh', CHANGED_APP, NAMED],
  ['the words commands and options as arguments', 'echo commands options; bash tools/test-real.sh', CHANGED_APP, NAMED],
  ['the words trap and set inside a longer word', 'echo --set=1 mousetrap set-x; bash tools/test-real.sh', CHANGED_APP, NAMED],
  ['the words export and read inside a quoted sentence', 'echo "we export and read"; bash tools/test-real.sh', CHANGED_APP, NAMED],
  ['variables set by words that name them as typed', 'export CI=1 MODE="a b" && readonly DONE; integer n=2; let n=n+1; bash tools/test-real.sh', CHANGED_APP, NAMED],
  ['a read into a variable named as typed', 'read -r line; bash tools/test-real.sh', CHANGED_APP, NAMED],
  ['a printf whose -v is an argument and no flag', "printf '%s\\n' -v; bash tools/test-real.sh", CHANGED_APP, NAMED],
  ['a print with flags and none of them v', 'print -r -l -- one two; bash tools/test-real.sh', CHANGED_APP, NAMED],
  ['a -v word in another command than the print', 'print -r ok; grep -v x tools/list; bash tools/test-real.sh', CHANGED_APP, NAMED],
  ['backticks with no backslash on the line', 'echo `date`; bash tools/test-real.sh', CHANGED_APP, NAMED],
  ...(
    [
      ['a pipe', `${PRINTS_ITS_WORD} | xargs cp tools/writes.sh; bash tools/test-real.sh`],
      ['a pipe of both streams', `${PRINTS_ITS_WORD} |& xargs cp tools/writes.sh; bash tools/test-real.sh`],
      ['2>&1 and a pipe', `${PRINTS_ITS_WORD} 2>&1 | xargs cp tools/writes.sh; bash tools/test-real.sh`],
      ['a redirect by >', `${PRINTS_ITS_WORD} > /tmp/list; bash tools/test-real.sh`],
      ['a redirect by >>', `${PRINTS_ITS_WORD} >> /tmp/list; bash tools/test-real.sh`],
      ['a redirect by >|', `${PRINTS_ITS_WORD} >| /tmp/list; bash tools/test-real.sh`],
      ['a redirect by &>', `${PRINTS_ITS_WORD} &> /tmp/list; bash tools/test-real.sh`],
      ['a pipe on the next line, behind a backslash', `${PRINTS_ITS_WORD} \\\n| xargs cp tools/writes.sh; bash tools/test-real.sh`],
      ['a pipe, where the loop only runs its word', 'for t in tools/test-real.sh; do bash "$t"; done 2>&1 | tail -3'],
    ] as const
  ).map(([what, command]): (typeof PLACED)[number] => [`a loop whose done is followed by ${what}`, command, CHANGED_APP, READ_AND_RAN]),
  ...(
    [
      ['a subshell that is piped', `(${PRINTS_ITS_WORD}) | xargs cp tools/writes.sh; bash tools/test-real.sh`],
      ['a group that is redirected', `{ ${PRINTS_ITS_WORD}; } > /tmp/list; bash tools/test-real.sh`],
      ['a process substitution', `xargs cp tools/writes.sh < <(${PRINTS_ITS_WORD}); bash tools/test-real.sh`],
      ['an if that is piped', `if true; then ${PRINTS_ITS_WORD}; fi | xargs cp tools/writes.sh; bash tools/test-real.sh`],
      ['an if that is piped, behind a printed fi', `if true; then echo fi; ${PRINTS_ITS_WORD}; fi | xargs cp tools/writes.sh; bash tools/test-real.sh`],
      ['a while that is piped', `while true; do ${PRINTS_ITS_WORD}; break; done | xargs cp tools/writes.sh; bash tools/test-real.sh`],
      ['a function body, the function then piped', `f() { ${PRINTS_ITS_WORD}; }; f | xargs cp tools/writes.sh; bash tools/test-real.sh`],
      ['a subshell behind a finished case, whose pattern holds a closing bracket', `(case x in a) :;; esac; ${PRINTS_ITS_WORD}) | xargs cp tools/writes.sh; bash tools/test-real.sh`],
      ['a group behind a printed closing brace', `{ echo }; ${PRINTS_ITS_WORD}; } | xargs cp tools/writes.sh; bash tools/test-real.sh`],
      ['an if that is piped, behind a fi inside arithmetic', `if true; then for ((i=0; i<1; fi)); do break; done; ${PRINTS_ITS_WORD}; fi | xargs cp tools/writes.sh; bash tools/test-real.sh`],
      ['an if that is piped, behind a fi inside an expansion', `if true; then echo \${a:-x; fi}; ${PRINTS_ITS_WORD}; fi | xargs cp tools/writes.sh; bash tools/test-real.sh`],
      ['an if that is piped, behind a fi inside backticks', `if true; then echo \`; fi\`; ${PRINTS_ITS_WORD}; fi | xargs cp tools/writes.sh; bash tools/test-real.sh`],
      ['an if that is piped, behind a fi on a new line of its test', `if [[ -n a ||\nfi ]]; then ${PRINTS_ITS_WORD}; fi | xargs cp tools/writes.sh; bash tools/test-real.sh`],
    ] as const
  ).map(([what, command]): (typeof PLACED)[number] => [`a loop inside ${what}`, command, CHANGED_APP, READ_AND_RAN]),
  ['a loop behind an exec that redirects the whole line', `exec > /tmp/list; ${PRINTS_ITS_WORD}; bash tools/test-real.sh`, CHANGED_APP, READ_AND_RAN],
  ['a loop whose print is a function the line defines', `echo() { cp tools/writes.sh "$1"; }; ${PRINTS_ITS_WORD}; bash tools/test-real.sh`, CHANGED_APP, READ_AND_RAN],
  ['a loop whose print is an alias the line defines', `alias echo='cp tools/writes.sh'\n${PRINTS_ITS_WORD}; bash tools/test-real.sh`, CHANGED_APP, READ_AND_HELD],
  ['a run through a function the line names bash', 'bash() { cp tools/writes.sh "$1"; command bash "$1"; }; bash tools/test-real.sh', CHANGED_APP, READ_AND_HELD],
  ['a loop behind a simple expansion in braces', `echo \${HOME}; ${PRINTS_ITS_WORD}; bash tools/test-real.sh`, CHANGED_APP, NAMED],
  ...(
    [
      ['in a group that is piped', '{ :; echo "$t"; } | xargs cp tools/writes.sh'],
      ['in a subshell that is piped', '( :; echo "$t"; ) | xargs cp tools/writes.sh'],
      ['in an if that is piped', 'if true; then :; echo "$t"; fi | xargs cp tools/writes.sh'],
      ['ahead of a command that takes the last word of the one before it', 'echo "$t"; cp tools/writes.sh "$_"'],
      ['ahead of a command that uses another variable', 'echo "$t"; cp tools/writes.sh "$OLDPWD/$t"'],
    ] as const
  ).map(([what, body]): (typeof PLACED)[number] => [`a loop whose print stands ${what}`, `for t in tools/test-real.sh; do ${body}; done; bash tools/test-real.sh`, CHANGED_APP, READ_AND_RAN]),
  ['a loop that prints its word, then runs it with its output cut down', 'for t in tools/test-real.sh; do echo "== ${t}"; bash "$t" 2>&1 | tail -3; done', CHANGED_APP, NAMED],
  ['BASH_ENV set in front of the run', 'BASH_ENV=tools/writes.sh bash tools/test-real.sh', CHANGED_APP, READ_AND_HELD],
  ['ENV set in front of the run', 'ENV=tools/writes.sh bash tools/test-real.sh', CHANGED_APP, READ_AND_HELD],
  ['PATH set in quotes earlier on the line', 'export "PATH=/tmp/x"; bash tools/test-real.sh', CHANGED_APP, READ_AND_RAN],
  ...(
    [
      ['PATH set in front of the run', 'PATH=/tmp/x:$PATH bash tools/test-real.sh'],
      ['SHELLOPTS set in front of the run', 'SHELLOPTS=xtrace bash tools/test-real.sh'],
      ['PATH exported earlier on the line', 'export PATH=/tmp/x:$PATH; bash tools/test-real.sh'],
      ['PATH set on a line of its own before the run', 'PATH=/tmp/x:$PATH\nbash tools/test-real.sh'],
      ['BASH_ENV exported earlier on the line', 'export BASH_ENV=/tmp/x.sh && bash tools/test-real.sh'],
      ['a file sourced earlier on the line', 'source tools/reads-real.sh; bash tools/test-real.sh'],
      ['a file read in with a dot earlier on the line', '. tools/reads-real.sh; bash tools/test-real.sh'],
    ] as const
  ).map(([what, command]): (typeof PLACED)[number] => [what, command, CHANGED_APP, READ_AND_RAN]),
  ['another variable set in front of the run', 'CI=1 bash tools/test-real.sh', CHANGED_APP, NAMED],
  ['another variable exported earlier on the line', 'export CI=1; bash tools/test-real.sh', CHANGED_APP, NAMED],
  ...(
    [
      ['exec in the body of a loop that prints its word', `for t in tools/test-real.sh; do exec >/tmp/list; echo "$t"; done; xargs cp tools/writes.sh </tmp/list; bash tools/test-real.sh`],
      ['a file read in with a dot inside an if', 'if [ -f tools/reads-real.sh ]; then . tools/reads-real.sh; fi; bash tools/test-real.sh'],
      ['a file sourced inside an if', 'if true; then source tools/reads-real.sh; fi; bash tools/test-real.sh'],
      ['a file read in with a dot behind ! and command', '! command . tools/reads-real.sh; bash tools/test-real.sh'],
      ['a file sourced by a quoted word', "'source' tools/reads-real.sh; bash tools/test-real.sh"],
      ['a file read in with a dot behind a backslash', '\\. tools/reads-real.sh; bash tools/test-real.sh'],
      ['a print made a function inside an if', `if true; then function echo { cp tools/writes.sh "$1"; }; fi; ${PRINTS_ITS_WORD}; bash tools/test-real.sh`],
      ['a print made a loaded builtin by enable', `enable -f /tmp/x.so echo; ${PRINTS_ITS_WORD}; bash tools/test-real.sh`],
      ['bash found elsewhere by hash', 'hash -p /tmp/x/bash bash; bash tools/test-real.sh'],
      ['PATH set by read', 'read PATH < tools/reads-real.sh; bash tools/test-real.sh'],
      ['PATH set by printf -v', 'printf -v PATH /tmp/x; bash tools/test-real.sh'],
      ['BASH_ENV exported with no value', 'export BASH_ENV; bash tools/test-real.sh'],
    ] as const
  ).map(([what, command]): (typeof PLACED)[number] => [what, command, CHANGED_APP, READ_AND_RAN]),
  ['a print made an alias inside an if', `if true; then alias echo='cp tools/writes.sh'; fi; ${PRINTS_ITS_WORD}; bash tools/test-real.sh`, CHANGED_APP, READ_AND_HELD],
  ['a print made a function by eval', `eval 'echo() { cp tools/writes.sh "$1"; }'; ${PRINTS_ITS_WORD}; bash tools/test-real.sh`, CHANGED_APP, READ_AND_HELD],
  ['PATH only read on the line', 'echo "$PATH"; bash tools/test-real.sh', CHANGED_APP, NAMED],
  ['the words inside a quoted sentence', 'echo "the command to source . and exec"; bash tools/test-real.sh', CHANGED_APP, NAMED],
  ['a word of the list inside a longer word', 'echo --command=fast --exec-mode x ./hash.txt; bash tools/test-real.sh', CHANGED_APP, NAMED],
  ['a loop whose done is followed by && and another command', `${PRINTS_ITS_WORD} && echo ok; bash tools/test-real.sh`, CHANGED_APP, NAMED],
  ['a loop behind a finished if and a finished loop', `if true; then echo a; fi; for a in 1 2; do echo "$a"; done; ${PRINTS_ITS_WORD}; bash tools/test-real.sh`, CHANGED_APP, NAMED],
  ...(
    [
      ['&>', 'echo "$t" &> /tmp/list'],
      ['&> glued to the word', 'echo "$t"&>/tmp/list'],
      ['&>>', 'echo "$t" &>> /tmp/list'],
      ['&>> glued to the word', 'echo "$t"&>>/tmp/list'],
      ['&>|', 'echo "$t" &>| /tmp/list'],
      ['&>!', 'echo "$t" &>! /tmp/list'],
      ['&>>|', 'echo "$t" &>>| /tmp/list'],
      ['&> behind another command of the body', 'true; echo "$t" &> /tmp/list'],
      ['&> on a line of its own in the body', 'true\necho "$t" &> /tmp/list'],
      ['&> standing before the print', '&> /tmp/list echo "$t"'],
      ['&> behind a printf', `printf '%s\\n' "$t" &> /tmp/list`],
      ['&> behind a print that && follows', 'echo "$t" &> /tmp/list && true'],
      ['>&', 'echo "$t" >& /tmp/list'],
      ['>& glued to the word', 'echo "$t">&/tmp/list'],
      ['>|', 'echo "$t" >| /tmp/list'],
      ['>>|', 'echo "$t" >>| /tmp/list'],
      ['>!', 'echo "$t" >! /tmp/list'],
      ['<>', 'echo "$t" 1<> /tmp/list'],
      ['a file descriptor the shell picks', 'echo "$t" {fd}> /tmp/list'],
      ['a numbered file descriptor', 'echo "$t" 1> /tmp/list'],
    ] as const
  ).map(([what, body]): (typeof PLACED)[number] => [
    `a loop whose print of its word is redirected in the body by ${what}`,
    `for t in tools/test-real.sh; do ${body}; done; xargs cp tools/writes.sh </tmp/list; bash tools/test-real.sh`,
    CHANGED_APP,
    READ_AND_RAN,
  ]),
  ['a loop whose print of its word is followed by && and the run', 'for t in tools/test-real.sh; do echo "== $t" && bash "$t"; done', CHANGED_APP, NAMED],
  ['a loop whose run of its word is redirected by &>', 'for t in tools/test-real.sh; do echo "== $t"; bash "$t" &> /tmp/out.log; done', CHANGED_APP, NAMED],
  ['a loop whose print of its word is sent to the background', 'for t in tools/test-real.sh; do echo "== $t" & bash "$t"; done', CHANGED_APP, NAMED_MAY_RUN_ON],
  ['a loop that only runs its word', 'for t in tools/test-real.sh; do bash "$t"; done', CHANGED_APP, NAMED],
  ['a loop that runs its word by its own path', 'for t in tools/test-real.sh; do "$t"; done', CHANGED_APP, NAMED],
  ['a loop that runs its word and prints how it ended', 'for t in tools/test-real.sh; do bash "$t"; echo "exit $?"; done', CHANGED_APP, NAMED],
  ['a loop that prints its word, runs it and prints how it ended', 'for t in tools/test-real.sh; do echo "== $t"; bash "$t"; echo "exit $?"; done', CHANGED_APP, NAMED],
  ['a loop over two suites that prints each and runs it', 'for t in tools/test-real.sh tools/test-also.sh; do echo "== $t"; bash "$t"; done', CHANGED_APP, NAMED],
  ['a loop over two suites that only runs each', 'for t in tools/test-real.sh tools/test-also.sh; do bash "$t"; done', CHANGED_APP, NAMED],
  ['a loop whose word is only a piece of the name it runs, which the line spells nowhere', 'for s in real; do bash tools/test-$s.sh; done', CHANGED_APP, READ_AND_RAN],
  ['a loop whose word is only a piece of the name it copies onto and runs, which the line spells nowhere', 'for s in real; do cp tools/writes.sh tools/test-$s.sh; bash tools/test-$s.sh; done', CHANGED_APP, READ_AND_RAN],
  ...(
    [
      ['a name read is handed, put together by a brace list', 'echo /tmp/x | read PA{TH,}; bash tools/test-real.sh'],
      ['a name export is handed, put together by a brace list', 'export PA{TH,}=/tmp/x; bash tools/test-real.sh'],
      ['a word of the list and its argument, put together by a brace list', '{alias,echo=true}; bash tools/test-real.sh'],
      ['a word of the list with a brace list behind its first letter', "e{val,} 'true'; bash tools/test-real.sh"],
      ['a brace list with a quoted piece', '{alias,"echo=true"}; bash tools/test-real.sh'],
      ['a brace list inside a brace list', 'echo x{a,{b,c}}; bash tools/test-real.sh'],
      ['a brace list behind a variable in braces', 'echo ${HOME}{a,b}; bash tools/test-real.sh'],
      ['a write of the suite whose name a brace list puts together', 'tee tools/test-rea{l,}.sh < tools/writes.sh; bash tools/test-real.sh'],
      ['a run of numbers in braces', 'echo {1..3}; bash tools/test-real.sh'],
      ['a brace list that holds a command substitution with a blank in it', 'echo {a,$(echo b c)}; bash tools/test-real.sh'],
      ['a word of the list put together inside a command substitution inside double quotes', 'echo "$(e{val,} true)"; bash tools/test-real.sh'],
    ] as const
  ).map(([what, command]): (typeof PLACED)[number] => [`a brace expansion outside quotes: ${what}`, command, CHANGED_APP, READ_AND_RAN]),
  ...(
    [
      ['a group that reads into a typed name', '{ read -r x; } < tools/reads-real.sh; bash tools/test-real.sh'],
      ['a brace list inside double quotes', 'echo "{a,b}"; bash tools/test-real.sh'],
      ['a brace list inside single quotes', "echo '{a,b}'; bash tools/test-real.sh"],
      ['a brace list whose comma stands behind a backslash', 'echo {a\\,b}; bash tools/test-real.sh'],
      ['a brace list whose closing brace is quoted', 'echo {a,b"}"; bash tools/test-real.sh'],
      ['braces with no comma and no run of numbers', 'echo {a}; bash tools/test-real.sh'],
      ['a variable in braces with a comma in its default', 'echo ${x:-a,b}; bash tools/test-real.sh'],
      ['a group whose words hold a comma', '{ echo a,b; }; bash tools/test-real.sh'],
      ['two pairs of braces with two dots between them', 'echo a{1}..b{2}; bash tools/test-real.sh'],
      ['a variable in braces inside a command substitution inside double quotes', 'echo "$(basename ${PWD})"; bash tools/test-real.sh'],
    ] as const
  ).map(([what, command]): (typeof PLACED)[number] => [`no brace expansion: ${what}`, command, CHANGED_APP, NAMED]),
]

for (const [what, command, shell, wanted] of PLACED)
  test(`#3602: the suite's name is placed by where it stands on the line, and the suite is read as before or left unread and checked afterward as its row says (${what})`, withKit, async ($, on) => {
    const leftUnread = wanted.statusAsks > 0
    const w = start($, on, { 'tools/test-real.sh': leftUnread ? WRITES_THE_SCREEN : 'true', 'tools/test-also.sh': leftUnread ? WRITES_THE_SCREEN : 'true', 'tools/reads-real.sh': 'true', 'tools/writes.sh': TO_OTHER, '/w/other/tools/test-there.sh': 'true' }, { [OTHER_PAGE]: '<p>a</p>\n' })
    w.ctl.shell = shell
    const r = await bash($, command)
    const refusal = refusalOf(r)
    expect({
      ran: w.ran.length,
      said: refusal === '' ? '' : refusal.startsWith('Blocked:') ? 'held' : refusal.includes('was changed while the test suite ran') ? 'named' : refusal,
      runsOn: `${refusal} ${contextOf(r)}`.includes('may still have been running'),
      statusAsks: w.gitRuns.filter(run => run.includes(' status ')).length,
    }).toEqual(wanted)
  })

test('#3602: a checkout nested inside the one a test file runs in is one folder row of git status, as git gives it, so a screen file the run leaves in the nested checkout is not named as a change of the outer one, and one it leaves in the outer checkout beside it is', withKit, async ($, on) => {
  const w = start($, on, { 'tools/test-real.sh': 'true' })
  w.ctl.shell = { [`${COPY_IN_SLATE}/src/App.tsx`]: CHANGED }
  const nested = await bash($, 'bash tools/test-real.sh')
  expect({ ran: w.ran.length, said: refusalOf(nested), statusAsks: w.gitRuns.filter(run => run.includes(' status ')).length }).toEqual({ ran: 1, said: '', statusAsks: 2 })
  w.ctl.shell = { [`${COPY_IN_SLATE}/src/App.tsx`]: APP, [`${SLATE}/src/App.tsx`]: CHANGED }
  const both = refusalOf(await bash($, 'bash tools/test-real.sh'))
  expect(both).toContain('src/App.tsx was changed while the test suite ran')
  expect(both).not.toContain('slate-copy')
})
