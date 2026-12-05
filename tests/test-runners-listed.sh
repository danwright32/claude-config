#!/bin/bash
# The one list of runners in mod-kit's write reader (claude-config#4332): RUNNERS in
# payload/mods/mod-kit/hooks/writes.ts names every program, shell word and wrapper the reader knows
# that starts code whose writes it cannot see, and the reader reads each as a run whose writes are
# not known. The reader also names runners in other places, each read its own way: the interpreters
# and shells program.ts recognizes, the wrappers and the words that run text commands.ts looks past,
# and the words that run text, npx and the test runners writes.ts reads. This suite:
#   - Scans those places from the files' own text, and fails on any runner named there and missing
#     from RUNNERS (L96: a list nobody checks covers only what someone remembered). A scan finding
#     fewer names than it did when it was written, or a place it cannot find, is a failure (L100).
#   - Runs each RUNNERS entry's examples, handed a file and handed nothing, through the real reader,
#     and fails on one read as only reading, and on a command that only reads being read as anything
#     else. A tool whose own flags say when it edits (TOOL_EDITS) must have an example with each edit
#     flag and nothing after it, so the same two checks read it.
#   - Runs the scan on sources changed on purpose, a runner added in each place and not to the list,
#     and must fail there (L1).
#
# What this cannot catch, said so it is never claimed (L460): a runner the reader handles by a rule
# that names it in no table or comparison scanned here, and one the reader does not know at all (read
# as a program it does not know, #3323, which is already read as able to write what it is handed).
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
  echo "FAIL: node is not installed, so the write reader's list could not be read"
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
fi

TMP="$(mktemp -d "${TMPDIR:-/tmp}/test-runners-listed.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
EXPECTED=16

cat >"$TMP/read.mjs" <<'JS'
import { readFileSync } from 'node:fs'
const [hooks, controlHooks] = process.argv.slice(2)
const { RUNNERS, commandWrites } = await import(`${hooks}/writes.ts`)
const { pipeline } = await import(`${hooks}/commands.ts`)
const { kindOf } = await import(`${hooks}/program.ts`)
const text = name => readFileSync(`${hooks}/${name}`, 'utf8')
let n = 0
const say = (name, ok, evidence) => {
  n++
  console.log(ok ? `PASS\t${name}` : `FAIL\t${name}\t${evidence}`)
}
const list = RUNNERS ?? {}
const own = (o, k) => Object.prototype.hasOwnProperty.call(o, k)
// A versioned interpreter (python3.12, node20) is the runner its name starts with.
const listed = name => own(list, name) || own(list, name.replace(/\d+(?:\.\d+)*$/, ''))

// The words of a `new Set([...])` named `id`, or null where no such line is found.
const setIn = (src, id) => {
  const m = new RegExp(`^(?:export )?const ${id}\\b[^=]*= new Set\\(\\[(.*)\\]\\)`, 'm').exec(src)
  return m ? [...m[1].matchAll(/'([^']+)'/g)].map(x => x[1]) : null
}
// The keys of commands.ts's map of the words that only run the command after them.
const wrappersIn = src => {
  const at = src.indexOf('const RUNNERS = new Map<string, Runner>([')
  if (at < 0) return null
  const body = src.slice(at, src.indexOf('\n])', at))
  return [...body.matchAll(/^\s*\['([^']+)',/gm)].map(x => x[1])
}
// Every name a pattern of program.ts's NAMES table matches, with its version left off: each
// `(?:a|b)` group read as each of its choices, and a letter followed by ? as with and without it.
const expand = p => {
  const g = /\(\?:([^()]*)\)/.exec(p)
  if (g) return g[1].split('|').flatMap(alt => expand(p.slice(0, g.index) + alt + p.slice(g.index + g[0].length)))
  const q = /([A-Za-z])\?/.exec(p)
  if (q) return [...expand(p.slice(0, q.index) + p.slice(q.index + 2)), ...expand(p.slice(0, q.index) + q[1] + p.slice(q.index + 2))]
  return [p]
}
const interpretersIn = src => {
  const at = src.indexOf('const NAMES: [RegExp, Kind][] = [')
  if (at < 0) return null
  const body = src.slice(at, src.indexOf('\n]', at))
  const out = []
  for (const m of body.matchAll(/^\s*\[(?:new RegExp\(`\^(.+?)\$\{VERSION\}\$`\)|\/\^(.+?)\$\/), '\w+'\]/gm)) out.push(...expand(m[1] ?? m[2]))
  return out
}
// The names writes.ts runs a tool or a test runner by: in the bodies of toolRunOf (the runners of
// tools: npx, bunx and pnpm) and testRunner, both the program each checks for and the name it gives
// the run (`bun test`), which is the key a test runner's flags are found by on the list.
const toolsIn = src => {
  const bodies = ['toolRunOf', 'testRunner'].map(f => {
    const at = src.indexOf(`const ${f} = `)
    return at < 0 ? null : src.slice(at, src.indexOf('\n}\n', at))
  })
  if (bodies.some(b => b === null)) return null
  return [...bodies.join('\n').matchAll(/\bname(?: ===|:) '([^']+)'/g)].map(x => x[1])
}

const placesOf = ({ writes, commands, program }) => ({
  "program.ts's SHELLS": setIn(program, 'SHELLS'),
  "program.ts's NAMES": interpretersIn(program),
  "commands.ts's wrappers (RUNNERS)": wrappersIn(commands),
  "commands.ts's RUNS_TEXT": setIn(commands, 'RUNS_TEXT'),
  "writes.ts's RUNS_TEXT": setIn(writes, 'RUNS_TEXT'),
  "writes.ts's RUNS_TEXT_LATER": setIn(writes, 'RUNS_TEXT_LATER'),
  "writes.ts's npx and test runners": toolsIn(writes),
})
const missingFrom = sources => {
  const places = placesOf(sources)
  const lost = Object.entries(places).filter(([, v]) => v === null || v.length === 0).map(([k]) => k)
  const names = [...new Set(Object.values(places).flatMap(v => v ?? []))]
  return { lost, names, missing: names.filter(x => !listed(x)) }
}
const real = { writes: text('writes.ts'), commands: text('commands.ts'), program: text('program.ts') }
const found = missingFrom(real)

say('the one list of runners is in writes.ts, each entry with what it starts, an example and a reason', Object.keys(list).length > 0 && Object.values(list).every(r => r.starts?.length > 0 && typeof r.example === 'string' && typeof r.why === 'string' && r.why.trim().length >= 10), `${Object.keys(list).length} entries`)
say('every place the reader names runners in is found and read', found.lost.length === 0, `not found or empty: ${found.lost.join(', ')}`)
// 48 names were read out of the three files on 2026-12-04, once bunx and pnpm were read as runners of
// tools; fewer is a broken scan.
say('the scan finds the runners the reader names', found.names.length >= 48 && ['bash', 'python', 'nodejs', 'gsed', 'mawk', 'deno', 'sudo', 'xargs', 'eval', 'source', '.', 'builtin', 'npx', 'bunx', 'pnpm', 'bun', 'bun test', 'node --test'].every(x => found.names.includes(x)), `${found.names.length} names found: ${found.names.join(' ')}`)
// Each name the scan reads out of a pattern is one program.ts itself takes for an interpreter.
const notKind = (interpretersIn(real.program) ?? []).filter(x => kindOf(x) === undefined)
say("each name read out of program.ts's patterns is one it recognizes", notKind.length === 0, `not recognized: ${notKind.join(', ')}`)
say('every runner the reader names elsewhere is on the one list', found.missing.length === 0, `missing from RUNNERS in writes.ts: ${found.missing.join(', ')}`)

// Against the real reader. A run marked unknown is a program the reader does not know: a wrapper it
// stopped looking past, or a runner it no longer reads as one, which the area check leaves unjudged.
const read = c => commandWrites(c, '/w/app', '/Users/dan')
// Each entry once per example it gives: its own, and each further one (`more`).
const examples = Object.entries(list).flatMap(([k, r]) => [r.example, ...(r.more ?? [])].map(example => [k, { ...r, example }]))
const quietIn = (reader, after = ' src/a.txt') => examples.filter(([, r]) => {
  const c = `${r.example}${after}`
  const w = reader(c)
  return !(w.runs ?? []).length && !w.unnamed.length && !pipeline(c).some(x => x.unread !== undefined)
})
const misreadIn = reader => examples.filter(([, r]) => {
  const runs = reader(`${r.example} src/a.txt`).runs ?? []
  return runs.some(x => x.unknown) || (r.starts.includes('a test runner') && !runs.some(x => x.tests !== undefined))
})
const quiet = quietIn(read)
say("every runner's example, handed a file, is read as a run whose writes are not known", Object.keys(list).length > 0 && quiet.length === 0, `read as only reading: ${quiet.map(([k, r]) => `${k} (${r.example})`).join(', ')}`)
// Dan, #4332, 2026-12-04: "1.2 Fix it in #4332". Handed nothing after it, a runner starts the same code.
const bare = quietIn(read, '')
say("every runner's example, handed nothing, is read as a run whose writes are not known", Object.keys(list).length > 0 && bare.length === 0, `read as only reading: ${bare.map(([k, r]) => `${k} (${r.example})`).join(', ')}`)
// A tool whose own flags say when it edits (TOOL_EDITS) only prints without one, so it is on the list
// only by an example: each of its edit flags with nothing after it, read by the two checks above.
const editFlagsIn = src => {
  const at = src.indexOf('const TOOL_EDITS: ReadonlyMap<string, Flags> = new Map(Object.entries({')
  if (at < 0) return null
  const body = src.slice(at, src.indexOf('\n}))', at))
  return [...body.matchAll(/^\s*(\w+): \{ edits: new Set\(\[([^\]]*)\]\)/gm)].flatMap(m => [...m[2].matchAll(/'([^']+)'/g)].map(f => `${m[1]} ${f[1]}`))
}
const unshownIn = src => (editFlagsIn(src) ?? []).filter(tool => !examples.some(([, r]) => r.example.endsWith(` ${tool}`)))
const editFlags = editFlagsIn(real.writes)
say('every tool whose flags say when it edits has an example with each edit flag and nothing after it', editFlags !== null && editFlags.length >= 4 && unshownIn(real.writes).length === 0, editFlags === null ? 'TOOL_EDITS was not found in writes.ts' : `${editFlags.length} edit flags found, with no example: ${unshownIn(real.writes).join(', ') || 'none'}`)
const misread = misreadIn(read)
say("every runner's example is read as the runner it is: never a program the reader does not know, and a test runner's run carries tests", misread.length === 0, `misread: ${misread.map(([k, r]) => `${k} (${r.example})`).join(', ')}`)
const busy = ['ls src', 'cat app.txt | grep one', 'git status', "awk '{print $1}' app.txt", 'sed -n 1p app.txt', 'node --version', 'python3 --version', 'bash -c "ls src"'].filter(c => {
  const w = read(c)
  return (w.runs ?? []).length || w.files.length || w.changes.length || w.unnamed.length
})
say('a command that only reads is still read as only reading', busy.length === 0, `read as changing something: ${busy.join(' | ')}`)

// The controls: a runner added in each place, and not to the list, is caught.
const control = (name, place, changed, word) => {
  const r = missingFrom({ ...real, [place]: changed })
  say(name, changed !== real[place] && r.missing.includes(word), changed === real[place] ? 'the source was not changed, so nothing was tried' : `the check passed: missing ${r.missing.join(', ') || 'nothing'}`)
}
control('control: a wrapper added to commands.ts alone is caught', 'commands', real.commands.replace("  ['nohup', {}],\n", "  ['nohup', {}],\n  ['fakewrap', {}],\n"), 'fakewrap')
control("control: an interpreter added to program.ts's patterns alone is caught", 'program', real.program.replace("  [/^deno$/, 'deno'],\n", "  [/^deno$/, 'deno'],\n  [/^(?:fakelang|fakelang2)$/, 'node'],\n"), 'fakelang2')
control("control: a word that runs text added to writes.ts alone is caught", 'writes', real.writes.replace("const RUNS_TEXT = new Set(['eval', 'source', '.'])", "const RUNS_TEXT = new Set(['eval', 'source', '.', 'fakeword'])"), 'fakeword')
control("control: a test runner's run named in testRunner and not on the list is caught", 'writes', real.writes.replace("{ name: 'bun test', args:", "{ name: 'bun faketest', args:"), 'bun faketest')
{
  const changed = real.writes.replace("  prettier: { edits: new Set(['--write', '-w']),", "  faketool: { edits: new Set(['--fake']), outputs: new Set([]) },\n  prettier: { edits: new Set(['--write', '-w']),")
  say('control: a tool with an edit flag added to TOOL_EDITS with no example is caught', changed !== real.writes && unshownIn(changed).includes('faketool --fake'), changed === real.writes ? 'the source was not changed, so nothing was tried' : `the check passed: with no example ${unshownIn(changed).join(', ') || 'nothing'}`)
}
// The reader itself, with commands.ts no longer looking past nohup: its example is then a program the
// reader does not know, which the check above must see.
if (controlHooks) {
  const changed = (await import(`${controlHooks}/writes.ts`)).commandWrites
  const caught = misreadIn(c => changed(c, '/w/app', '/Users/dan')).map(([k]) => k)
  say('control: a wrapper the reader stops looking past is caught as misread', caught.includes('nohup'), `misread under the changed reader: ${caught.join(', ') || 'nothing'}`)
} else say('control: a wrapper the reader stops looking past is caught as misread', false, 'no changed copy of the reader was given')
console.log(`DONE\t${n}`)
JS

# A copy of the reader whose commands.ts no longer names nohup as a wrapper, for the last control.
cp -R "$ROOT/payload/mods/mod-kit/hooks" "$TMP/control-hooks"
grep -v "^  \['nohup', {}\],\$" "$ROOT/payload/mods/mod-kit/hooks/commands.ts" >"$TMP/control-hooks/commands.ts"
out="$(node --experimental-strip-types --no-warnings "$TMP/read.mjs" "$ROOT/payload/mods/mod-kit/hooks" "$TMP/control-hooks" 2>&1)"; rc=$?
if [ "$rc" -ne 0 ]; then
  check "the real reader was read under node" "exit=$rc out=$out"
else
  seen=0
  while IFS=$'\t' read -r verdict name evidence; do
    case "$verdict" in
      PASS) seen=$((seen + 1)); check "$name" ok ;;
      FAIL) seen=$((seen + 1)); check "$name" "$evidence" ;;
    esac
  done <<<"$out"
  done_line="$(printf '%s\n' "$out" | grep -c "^DONE	$EXPECTED\$")"
  # Judged by the count run against the count expected, so a check that never ran is a failure (L288).
  [ "$seen" -eq "$EXPECTED" ] && [ "$done_line" -eq 1 ] && check "all $EXPECTED checks ran" ok || check "all $EXPECTED checks ran" "$seen ran: $out"
fi

echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
