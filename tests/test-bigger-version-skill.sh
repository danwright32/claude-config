#!/bin/bash
# The bigger-version skill against the bigger version guard's own code (claude-config#4178). The
# skill tells a session what to send the offer tool, and the tool refuses whatever is outside its
# lists, so prose that drifts from the code sends every session into a refusal. Each side is read
# from where it lives: the two fixed lists, the tool's name and the check of an offer are imported
# from payload/mods/bigger-version/hooks/offer.ts, never copied here.
#   - The skill lists the kinds of work, and what the work is for, exactly as the tool takes them:
#     every entry word for word, none missing, none the tool would refuse.
#   - The skill names the offer tool as the mod registers it.
#   - The skill's example is an offer the guard accepts, with a picker the dialog shows whole.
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
  echo "FAIL: node is not installed, so the skill could not be read against the bigger version guard's code"
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
fi

TMP="$(mktemp -d "${TMPDIR:-/tmp}/test-bigger-version-skill.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
EXPECTED=4

cat >"$TMP/run.mjs" <<'JS'
import { readFileSync } from 'node:fs'
const [offerPath, skillPath] = process.argv.slice(2)
const O = await import(offerPath)
const skill = readFileSync(skillPath, 'utf8')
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
  const missing = list.filter(entry => !skill.includes(entry))
  say(`the skill lists ${what} exactly as the tool takes them, every entry word for word`, got !== null && JSON.stringify(got) === JSON.stringify([...list]) && missing.length === 0, `the tool takes ${JSON.stringify([...list])}; the skill lists ${JSON.stringify(got)}; nowhere in the skill: ${JSON.stringify(missing)}`)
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
console.log(`DONE\t${n}`)
JS

out="$(node --experimental-strip-types --no-warnings "$TMP/run.mjs" "$ROOT/payload/mods/bigger-version/hooks/offer.ts" "$ROOT/payload/skills/bigger-version/SKILL.md" 2>&1)"; rc=$?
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
