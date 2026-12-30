#!/usr/bin/env bash
# Tests for tools/check-step-owner.py (#4593): every surface that asks a session to put a step on the
# manual steps card reads mod-kit's stepowner helper, the one reader of which open session's card
# holds each step, so no session is asked to pin a step another session's card holds.
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
. "$ROOT/payload/hooks/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

TOOL="$ROOT/tools/check-step-owner.py"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
pass=0
fail=0
ok() { pass=$((pass + 1)); }
bad() { fail=$((fail + 1)); echo "FAIL: $1"; [ -n "${2:-}" ] && printf '  output: %s\n' "$2"; return 0; }

# 1. The real tree: every surface asking for a card reads the helper, and the scan says how many it
# found, so a scan that matched nothing never reads as a pass (L98).
out="$(python3 "$TOOL" "$ROOT/payload" 2>&1)"; rc=$?
[ "$rc" -eq 0 ] && ok || bad "every surface in the real tree that asks for a card reads the helper (rc $rc)" "$out"
grep -Eq '[1-9][0-9]* (surface|surfaces) ask' <<< "$out" && ok || bad "and it names how many surfaces ask, more than none" "$out"

# A payload with one mod whose hooks hold `body`, and the helper's file when `helper` is set.
mk() {
  local d="$TMP/$1" body="$2" helper="${3:-}"
  mkdir -p "$d/mods/asker/hooks/mod-kit" "$d/hooks"
  printf '%s\n' "$body" > "$d/mods/asker/hooks/register.ts"
  [ -z "$helper" ] || printf 'export const holderOf = () => undefined\n' > "$d/mods/asker/hooks/mod-kit/stepowner.ts"
  printf '%s' "$d"
}
ASK="const ask = 'Put it on the card with the mcp__manual-steps__steps tool.'"

# 2. A mod asking for a card without the helper is refused, by name and line (the scan seen to fail, L1).
D="$(mk bare "$ASK")"
out="$(python3 "$TOOL" "$D" 2>&1)"; rc=$?
[ "$rc" -eq 1 ] && grep -q 'mods/asker/hooks/register.ts:1' <<< "$out" && grep -q 'stepowner' <<< "$out" && ok \
  || bad "a mod asking for a card with no helper is refused, naming the file, the line and the helper (rc $rc)" "$out"

# 3. The same mod importing the helper and calling it passes.
D="$(mk withhelper "import { holderOf } from './mod-kit/stepowner.ts'
const held = holderOf([], step)
$ASK" yes)"
out="$(python3 "$TOOL" "$D" 2>&1)"; rc=$?
[ "$rc" -eq 0 ] && ok || bad "a mod asking for a card that imports the helper passes (rc $rc)" "$out"

# 4. A copy of the helper kept but never imported reads nothing, so it does not pass.
D="$(mk unused "$ASK" yes)"
out="$(python3 "$TOOL" "$D" 2>&1)"; rc=$?
[ "$rc" -eq 1 ] && ok || bad "a helper copy no hooks file imports does not count (rc $rc)" "$out"

# 5. Words naming the tool only in a comment ask nothing.
D="$(mk commented "// Claude pins it with the mcp__manual-steps__steps tool.
/* the steps tool */
 * the manual steps tool")"
out="$(python3 "$TOOL" "$D" 2>&1)"; rc=$?
[ "$rc" -eq 0 ] && ok || bad "a comment naming the tool asks nothing (rc $rc)" "$out"

# 6. A shell hook asking for a card cannot read the record at all, so it is refused.
D="$(mk shell "const x = 1")"
printf '#!/bin/bash\n# a comment naming the steps tool asks nothing\necho "Pin it with the steps tool."\n' > "$D/hooks/asker.sh"
out="$(python3 "$TOOL" "$D" 2>&1)"; rc=$?
[ "$rc" -eq 1 ] && grep -q 'hooks/asker.sh:3' <<< "$out" && ok || bad "a shell hook asking for a card is refused at its line, and its comment is not (rc $rc)" "$out"

# 8. A type alone imported reads nothing, and with no helper file there is nothing to read.
D="$(mk typeonly "import type { Holder } from './mod-kit/stepowner.ts'
$ASK")"
out="$(python3 "$TOOL" "$D" 2>&1)"; rc=$?
[ "$rc" -eq 1 ] && ok || bad "a type alone imported from the helper, with no helper file, does not count (rc $rc)" "$out"

# 9. The helper imported but never called reads nothing either.
D="$(mk uncalled "import { holderOf } from './mod-kit/stepowner.ts'
$ASK" yes)"
out="$(python3 "$TOOL" "$D" 2>&1)"; rc=$?
[ "$rc" -eq 1 ] && ok || bad "the helper imported and never called does not count (rc $rc)" "$out"

# 10. Called, but with no copy of the helper beside it, the import cannot load, so it does not count.
D="$(mk nofile "import { holderOf } from './mod-kit/stepowner.ts'
const held = holderOf([], step)
$ASK")"
out="$(python3 "$TOOL" "$D" 2>&1)"; rc=$?
[ "$rc" -eq 1 ] && ok || bad "a call of the helper with no helper file does not count (rc $rc)" "$out"

# 11. A mod naming the tool through a constant asks too: the constant's own line names it in full.
D="$(mk byconst "const STEPS = 'mcp__manual-steps__steps'
const ask = \`Put it on the card with the \${STEPS} tool.\`")"
out="$(python3 "$TOOL" "$D" 2>&1)"; rc=$?
[ "$rc" -eq 1 ] && grep -q 'register.ts:1' <<< "$out" && ok || bad "a mod naming the tool through a constant is judged asking (rc $rc)" "$out"

# 12. A hooks file that cannot be read is a scan that could not run, never a surface found asking:
# its own code, 2, naming the file.
D="$(mk unreadable "$ASK")"
chmod 000 "$D/mods/asker/hooks/register.ts"
if [ -r "$D/mods/asker/hooks/register.ts" ]; then
  # Root reads a file whatever its mode, so the unreadable case cannot be set up here.
  chmod 644 "$D/mods/asker/hooks/register.ts"
  echo "SUITE-PART-UNMEASURED an unreadable hooks file, because this user can read a mode 000 file (as root can)"
else
  out="$(python3 "$TOOL" "$D" 2>&1)"; rc=$?
  chmod 644 "$D/mods/asker/hooks/register.ts"
  [ "$rc" -eq 2 ] && grep -q 'mods/asker/hooks/register.ts' <<< "$out" && grep -q 'could not be read' <<< "$out" && ok \
    || bad "a hooks file that cannot be read exits 2, naming it and saying it could not be read (rc $rc)" "$out"
fi

# 13. A hooks folder that cannot be listed is a scan that could not run too, never a pass over less.
D="$(mk unlistable "$ASK")"
mkdir -p "$D/mods/asker/hooks/deeper"
chmod 000 "$D/mods/asker/hooks/deeper"
if ls "$D/mods/asker/hooks/deeper" >/dev/null 2>&1; then
  chmod 755 "$D/mods/asker/hooks/deeper"
  echo "SUITE-PART-UNMEASURED an unlistable hooks folder, because this user can list a mode 000 folder (as root can)"
else
  out="$(python3 "$TOOL" "$D" 2>&1)"; rc=$?
  chmod 755 "$D/mods/asker/hooks/deeper"
  [ "$rc" -eq 2 ] && grep -q 'mods/asker/hooks/deeper' <<< "$out" && grep -q 'could not be listed' <<< "$out" && ok \
    || bad "a hooks folder that cannot be listed exits 2, naming it and saying it could not be listed (rc $rc)" "$out"
fi

# 14. The same for a folder under the payload's own shell and python hooks.
D="$(mk unlistable-shell "$ASK" helper)"
mkdir -p "$D/hooks/deeper"
chmod 000 "$D/hooks/deeper"
if ls "$D/hooks/deeper" >/dev/null 2>&1; then
  chmod 755 "$D/hooks/deeper"
  echo "SUITE-PART-UNMEASURED an unlistable shell hooks folder, because this user can list a mode 000 folder (as root can)"
else
  out="$(python3 "$TOOL" "$D" 2>&1)"; rc=$?
  chmod 755 "$D/hooks/deeper"
  [ "$rc" -eq 2 ] && grep -q 'hooks/deeper' <<< "$out" && grep -q 'could not be listed' <<< "$out" && ok \
    || bad "a shell hooks folder that cannot be listed exits 2, naming it (rc $rc)" "$out"
fi

judge() {
  local label="$1" dir="$2" want="$3" out rc needle missing=""
  shift 3
  out="$(python3 "$TOOL" "$dir" 2>&1)"; rc=$?
  for needle in "$@"; do
    case "$needle" in
      !*) [[ "$out" == *"${needle#!}"* ]] && missing="$missing, printed: ${needle#!}" ;;
      *) [[ "$out" == *"$needle"* ]] || missing="$missing, not printed: $needle" ;;
    esac
  done
  [ "$rc" -eq "$want" ] && [ -z "$missing" ] && ok || bad "$label (rc $rc, wanted $want$missing)" "$out"
}
beside() { mkdir -p "$(dirname "$1/mods/asker/$2")"; printf '%s\n' "$3" > "$1/mods/asker/$2"; }

for mode in 000 444; do
  D="$(mk "mods-$mode" "$ASK")"
  chmod "$mode" "$D/mods"
  if [ -e "$D/mods/asker" ]; then
    chmod 755 "$D/mods"
    echo "SUITE-PART-UNMEASURED a mods folder of mode $mode, because this user can read it (as root can)"
  else
    out="$(python3 "$TOOL" "$D" 2>&1)"; rc=$?
    chmod 755 "$D/mods"
    [ "$rc" -eq 2 ] && grep -q "$D/mods" <<< "$out" && grep -q 'could not be listed (Permission denied)' <<< "$out" && ! grep -q Traceback <<< "$out" && ok \
      || bad "a mods folder of mode $mode exits 2, naming the folder and the reason (rc $rc)" "$out"
  fi
done

D="$(mk pieces "const SERVER = 'manual-steps'
const ask = \`Pin it with mcp__\${SERVER}__steps.\`")"
judge "a name put together from a constant of the same file is seen at its line" "$D" 1 'hooks/register.ts:2: asks'

D="$(mk joined "const SERVER = 'manual-steps' as const
const TOOL: string = 'mcp__' +
  SERVER + '__steps'")"
judge "a name joined with + over two lines is seen" "$D" 1 'hooks/register.ts:2: asks'

D="$(mk imported "import { type Kind, WORD as CALLED } from './names.ts'
const ask = \`Pin it with the \${CALLED} tool.\`")"
beside "$D" hooks/names.ts "export const WORD = 'steps'"
judge "a name put together from a constant of another file of the mod is seen" "$D" 1 'hooks/register.ts:2: asks'

D="$(mk outside "import * as names from '../shared/index.ts'
const ask = 'Pin it with ' + names.STEPS + ' now.'")"
beside "$D" shared/index.ts "export * from './words.ts'"
beside "$D" shared/words.ts "const SERVER = 'manual-steps'
const FULL = \`mcp__\${SERVER}__steps\`
export { FULL as STEPS }"
judge "a constant handed on through a folder the scan does not judge is seen where it is used" "$D" 1 'hooks/register.ts:2: asks'

D="$(mk kitcopy "import { STEPS } from './mod-kit/names.ts'
const ask = \`Pin it with \${STEPS} now.\`")"
beside "$D" hooks/mod-kit/names.ts "export const STEPS = 'mcp__manual-steps__steps'"
judge "a constant of the mod's copy of mod-kit is seen where it is used" "$D" 1 'hooks/register.ts:2: asks'

D="$(mk drawn "const x = 1")"
beside "$D" hooks/pane.tsx "const WORD = 'steps'
export const Pane = () => (
  <Text>
    Pin it with the {WORD} tool.
  </Text>
)"
judge "a name put together in the text of an element is seen" "$D" 1 'hooks/pane.tsx:4: asks'

D="$(mk pieceshelped "import { holderOf } from './mod-kit/stepowner.ts'
const held = holderOf([], step)
const SERVER = 'manual-steps'
const ask = \`Pin it with mcp__\${SERVER}__steps.\`" yes)"
judge "a mod that reads the helper passes with its name put together from a constant" "$D" 0 '1 surface asks'

D="$(mk otherwise "const SERVER = 'manual-steps'
const MOD = 'asker'
const done = \`mcp__\${SERVER}__steps_done\`
const claim = \`mcp__\${MOD}__steps\`
const said = \`Use the \${MOD} tool.\`
// \`mcp__\${SERVER}__steps\`
const run = (name: string) => { const WORD = 'steps'; return WORD }
const other = (WORD: string) => 'Use the ' + MOD + ' tool ' + WORD")"
judge "another tool put together the same way, and a comment, ask nothing" "$D" 0 '0 surfaces ask' '!judged' '!cannot be told'

D="$(mk computed "const TOOL = pick()
const ask = \`Put it on the card with the \${TOOL} tool.\`")"
judge "a constant whose value cannot be read ends the scan with 2, naming it" "$D" 2 'hooks/register.ts:2:' 'what TOOL holds cannot be told' 'Nothing was passed'

D="$(mk halfcomputed "const SERVER = serverOf()
const TOOL = \`mcp__\${SERVER}__steps\`")"
judge "a full name with a constant that cannot be read in it ends the scan with 2" "$D" 2 'hooks/register.ts:2:' 'what SERVER holds cannot be told'

D="$(mk elsewhere "import { TOOL } from 'some-package'
import { WORD } from './gone.ts'
const ask = \`Put it on the card with the \${TOOL} tool.\`
const more = \`Put it on the card with the \${WORD} tool.\`")"
judge "a constant imported from a package or a file that is not there ends the scan with 2" "$D" 2 'register.ts:3: what TOOL holds' 'register.ts:4: what WORD holds'

D="$(mk circular "import { A } from './b.ts'
export const B = A
const ask = \`the \${B} tool\`")"
beside "$D" hooks/b.ts "import { B } from './register.ts'
export const A = B"
judge "two constants that name each other end the scan with 2, never without end" "$D" 2 'register.ts:3: what B holds cannot be told'

D="$(mk both "const TOOL = pick()
const ask = \`Put it on the card with the \${TOOL} tool.\`
$ASK")"
judge "a surface found asking is still named beside a constant that cannot be read" "$D" 1 'register.ts:3: asks' 'register.ts:2: what TOOL holds cannot be told'

D="$(mk running "const refuse = (name: string) => {
  return \`the \${name} tool has no place for it\`
}")"
judge "a tool named by a value set only as the code runs passes, and is said to be unjudged" "$D" 0 'register.ts:2: ' 'not judged' '0 surfaces ask'

while IFS= read -r operand; do
  D="$(mk "operand-$((pass + fail))" "const refuse = async (given: Kind) => 'the ' + $operand + ' tool has no place for it'")"
  judge "a tool named by $operand in a chain of + is said to be unjudged, by that whole text" "$D" 0 "register.ts:1: names a tool by a value set only as the code runs ($operand), so it was not judged." '0 surfaces ask'
  D="$(mk "past-$((pass + fail))" "const ask = async (given: Kind) => 'say ' + $operand + ' with mcp__manual-' + 'steps__steps'")"
  judge "a name put together past $operand in a chain of + is seen" "$D" 1 'register.ts:1: asks'
done <<'OPERANDS'
await nameOf(given)
await given.names.get('a + b')
!given
-1
- -given.count
~given.bits
typeof given
void given
new Name()
new Name<Map<string, Kind>>(given)
new given.Name('x').text
given.count * 2
given.count ** -2 / 3
given.#own
given?.name
given?.[0]?.name
nameOf<Kind>(given)
String.raw`${given}`
/a+b/g.source
[given, 'b'].join('')
{ a: given }.a
given.count++
OPERANDS

D="$(mk operandlines "const refuse = async (given: Kind) =>
  'the ' +
  // the name; and + more
  given.names
    .get('x')
    .text +
  ' tool has no place for it'")"
judge "an operand that goes on over lines is read whole" "$D" 0 "register.ts:4: names a tool by a value set only as the code runs (given.names .get('x') .text), so it was not judged."

D="$(mk operandends "const a = (given: Kind) => ('first ' + !given ? ' tool' : 'x')
const b = (given: Kind) => ['first ' + -1, ' tool']
const c = (given: Kind) => { const d = 'first ' + !given
  const e = 'one' + new Kind()
  ;[' tool'].map(say) }
const f = (given: Kind) => 'first ' + typeof given === ' tool'
const g = (given: Kind) => 'first ' + -given < 1 + ' tool'
const h = (given: Kind) => 'first ' + !given && ' tool'")"
judge "a chain ends where its expression does, and takes in nothing past it" "$D" 0 '0 surfaces ask' '!not judged'

D="$(mk operandunclosed "const a = 'the ' + !given(
const b = 'x'")"
judge "an operand that never closes ends the chain, and the scan still ends" "$D" 0 '0 surfaces ask'

D="$(mk scoped "const one = () => { const name = 'steps'; return name }
const refuse = (name: string) => {
  return \`the \${name} tool has no place for it\`
}")"
judge "a constant inside one function is not read as another function's value" "$D" 0 'register.ts:3: ' 'not judged'

D="$(mk kitunread "import { STEPS } from './mod-kit/names.ts'
const ask = \`Pin it with \${STEPS} now.\`")"
beside "$D" hooks/mod-kit/names.ts "export const STEPS = 'mcp__manual-steps__steps'"
chmod 000 "$D/mods/asker/hooks/mod-kit/names.ts"
if [ -r "$D/mods/asker/hooks/mod-kit/names.ts" ]; then
  echo "SUITE-PART-UNMEASURED an unreadable file a constant comes from, because this user can read a mode 000 file (as root can)"
else
  judge "a file a constant comes from that cannot be read exits 2, naming it" "$D" 2 'mod-kit/names.ts could not be read'
fi
chmod 644 "$D/mods/asker/hooks/mod-kit/names.ts"

for remark in "// the card" "// the card's own word" "/* the word; kept */"; do
  D="$(mk "remark-$((pass + fail))" "import {
  $remark
  WORD,
} from './names.ts'
const ask = () => \`Pin it with the \${WORD} tool.\`")"
  beside "$D" hooks/names.ts "export const WORD = 'steps'"
  judge "a constant imported in a list holding the comment $remark is seen" "$D" 1 'hooks/register.ts:5: asks'
done

D="$(mk remarkunread "import {
  // the card's word; kept
  WORD,
} from './names.ts'
const ask = () => \`Pin it with the \${WORD} tool.\`")"
beside "$D" hooks/names.ts "export const WORD = pick()"
judge "a constant that cannot be read, imported in a list holding a comment, ends the scan with 2" "$D" 2 'register.ts:5: what WORD holds cannot be told'

D="$(mk remarkexport "import { WORD } from './names.ts'
const ask = \`Pin it with the \${WORD} tool.\`")"
beside "$D" hooks/names.ts "const OWN = 'steps'
export {
  // the card's word; kept
  OWN as WORD,
}"
judge "a constant exported in a list holding a comment is seen" "$D" 1 'hooks/register.ts:2: asks'

D="$(mk quotedimport "const sample = \`an import of
the card\`
import { WORD } from './names.ts'
const ask = \`Pin it with the \${WORD} tool.\`")"
beside "$D" hooks/names.ts "export const WORD = 'steps'"
judge "an import after a text that holds the word import is read" "$D" 1 'hooks/register.ts:4: asks'

D="$(mk listed "const MOD = 'asker', WORD = 'steps'
const ask = () => \`Pin it with the \${WORD} tool.\`")"
judge "the second constant of one declaration is seen" "$D" 1 'hooks/register.ts:2: asks'

D="$(mk listedlong "const SEEN: Map<string, Kind> = new Map(),
  LIST = [1, 2],
  WORD: Extract<Kind, 'steps'> = 'steps'
const ask = \`Pin it with the \${WORD} tool.\`")"
judge "the last constant of a declaration over several lines is seen past the commas in its types and values" "$D" 1 'hooks/register.ts:4: asks'

D="$(mk asconst "import { WORD } from './words.ts'
const MOD = 'asker' as const
WORD.trim()
const ask = () => \`Pin it with the \${WORD} tool.\`")"
beside "$D" hooks/words.ts "export const WORD = 'steps'"
judge "a line after as const that starts with an imported name declares nothing" "$D" 1 'hooks/register.ts:4: asks' '!cannot be told'

D="$(mk listedunread "const MOD = 'asker', WORD = pick()
const ask = () => \`Pin it with the \${WORD} tool.\`")"
judge "the second constant of one declaration, where it cannot be read, ends the scan with 2" "$D" 2 'register.ts:2: what WORD holds cannot be told'

D="$(mk shadowed "const name = 'steps'
const a = (name: string) => \`the \${name} tool\`
const b = name => \`the \${name} tool\`
const c = ({ name }: Kind): string => \`the \${name} tool\`
const d = ([, name = 'x']: string[]) => \`the \${name} tool\`
const e = ({ is: { of: name }, ...rest }: Kind) => \`the \${name} tool\`
const f = (list: Map<string, Kind>, ...name: string[]) => \`the \${name} tool\`
function g(name: string): string { return \`the \${name} tool\` }
const h = { say(name: string): { text: string } { return { text: \`the \${name} tool\` } } }
const i = async (name: string): Promise<() => string> => () => \`the \${name} tool\`
const j = () => { try { run() } catch (name) { return \`the \${name} tool\` } }
const k = () => { const { name } = pick(); return \`the \${name} tool\` }
const l = () => { for (const name of list) say(\`the \${name} tool\`) }
const m = (name: Kind) => \`the \${name.text} tool\`
const n = (name: string) => \`first
the \${name} tool\`")"
judge "a parameter or an unpacked name is never read as the file's constant of the same name" "$D" 0 '0 surfaces ask' '!asks' '!cannot be told' \
  register.ts:{2,3,4,5,6,7,8,9,10,11,12,13,14,16}:' names a tool by a value set only as the code runs'

D="$(mk unshadowed "const name = 'steps'
const a = list.map(name => name.id, \`the \${name} tool\`)
const b = ok ? use(name) : other => \`the \${name} tool\`
const c = () => { if (name) { return \`the \${name} tool\` } }
const d = (name: string) => name
const e = \`the \${name} tool\`
for (const name of list) say(name)
const f = \`the \${name} tool\`")"
judge "the file's constant is still read where no parameter of its name is in reach" "$D" 1 register.ts:{2,3,4,6,8}:' asks' '!not judged'

D="$(mk unpacked "const { WORD } = names
const ask = () => \`Pin it with the \${WORD} tool.\`")"
judge "a constant of the file unpacked from another value ends the scan with 2" "$D" 2 'register.ts:2: what WORD holds cannot be told'

D="$(mk dangling "$ASK")"
ln -s "$D/gone" "$D/mods/dangling"
ln -s "$D/mods/loop" "$D/mods/loop"
judge "a link under mods that leads nowhere is passed over, and the rest is judged" "$D" 1 'mods/asker/hooks/register.ts:1: asks' '!could not be listed'

D="$(mk unentered "$ASK")"
mkdir -p "$D/closed/inner"
ln -s "$D/closed/inner" "$D/mods/linked"
chmod 000 "$D/closed"
if [ -e "$D/mods/linked" ]; then
  echo "SUITE-PART-UNMEASURED a link into a folder that cannot be entered, because this user can enter it (as root can)"
else
  judge "a link under mods into a folder that cannot be entered exits 2, naming the link" "$D" 2 'mods/linked could not be listed (Permission denied)'
fi
chmod 755 "$D/closed"

out="$(python3 -I -B - "$TOOL" 2>&1 <<'PY'
import importlib.util
import sys
import time

spec = importlib.util.spec_from_file_location("scan", sys.argv[1])
scan = importlib.util.module_from_spec(spec)
spec.loader.exec_module(scan)


def cost(text):
    took = []
    for _ in range(5):
        began = time.process_time()
        for _ in range(20):
            assert not list(scan.could_name_the_tool(text))
        took.append(time.process_time() - began)
    return min(took)


words = "abcdefg " * 500
print("ratio", round(cost("a" * len(words)) / cost(words), 1))
PY
)"; rc=$?
ratio="${out#ratio }"
[ "$rc" -eq 0 ] && [ "${ratio%.*}" -lt 25 ] 2>/dev/null && ok || bad "one long word costs about what the same length of short words does, never the square of it (rc $rc)" "$out"

# 7.A payload with no mods folder is a refusal, never a pass over nothing read.
out="$(python3 "$TOOL" "$TMP/nothing-here" 2>&1)"; rc=$?
[ "$rc" -eq 2 ] && ok || bad "a payload that is not there is refused with its own code (rc $rc)" "$out"

echo "check-step-owner: $pass passed, $fail failed"
printf 'SUITE-RESULT passed=%d failed=%d\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
