#!/bin/bash
# The bigger is better guard's design tool against the design rounds skill it reads (claude-config#4183).
# The mod's own tests answer for the skill's reader with a fake (tests/world.ts), and the skill's own
# tests never run the mod. This suite holds the two to each other with the REAL make-settled.py, the
# REAL design_file.py and a REAL /bin/sh, the mod's reading imported from
# payload/mods/bigger-is-better/hooks/design.ts itself, never a copy.
#   - A settled design written with each how far record (the ambitious direction, the expected one,
#     a reason it had no such round) is read by the mod's own call as the line the mod's fixtures
#     hold for that record, byte for byte, and the mod reads that line as the record that was given.
#   - A path holding no file, a settled design edited after it was sealed, a page kept from before
#     the how far round existed and a reader that is not installed are each read as the mod's tests
#     assume: no file, not sealed, no record, and a failure.
#   - An offer id means the same to the skill and to the mod: the two patterns are one.
#   - The design rounds skill names the design tool as the mod registers it.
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

for tool in node python3; do
  if ! command -v "$tool" >/dev/null 2>&1; then
    echo "FAIL: $tool is not installed, so the design tool could not be run against the design rounds skill"
    printf 'SUITE-RESULT passed=0 failed=1\n'
    exit 1
  fi
done

SKILL="$ROOT/payload/skills/design-rounds"
MOD="$ROOT/payload/mods/bigger-is-better"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/test-bigger-is-better-design-rounds.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
EXPECTED=14
# Whether the skill's folder held a bytecode folder before this run, which it then must not leave behind.
cached_before=no; [ -e "$SKILL/__pycache__" ] && cached_before=yes

# An invented design: one page of late orders in a made up shop's admin.
mkdir -p "$TMP/design" "$TMP/home/.claude/skills/design-rounds" "$TMP/bare/.claude/skills/design-rounds"
cp "$SKILL/design_file.py" "$TMP/home/.claude/skills/design-rounds/design_file.py"
cat >"$TMP/design/chrome.html" <<'HTML'
<!doctype html>
<html lang="en"><head><meta charset="utf-8"><title>Orders</title>
<style>header { height: 48px; background: #14213d; color: #fff; } main { padding: 16px; }</style>
</head><body><header>Orders</header><main id="main"><p>the old page</p></main></body></html>
HTML
cat >"$TMP/design/builder.js" <<'JS'
function buildScreen(variant) {
  var h = document.createElement("h1");
  h.textContent = "Late orders";
  var p = document.createElement("p");
  p.textContent = variant.day + ": " + window.DESIGN_FIXTURE.late[variant.day] + " late";
  var box = document.createElement("div");
  box.append(h, p);
  return box;
}
JS
printf '{"late": {"Tue": 4}}\n' >"$TMP/design/fixture.json"
spec(){   # $1 = the spec's name  $2 = the "howFar" member with its leading comma, or nothing
  cat >"$TMP/design/$1.json" <<JSON
{
  "title": "Late orders",
  "chrome": {"captured": "chrome.html", "from": "http://localhost:3000/orders, an invented shop, 2026-12-02", "slot": "#main", "width": 1280},
  "builder": "builder.js",
  "fixture": "fixture.json",
  "frames": [{"id": "f1", "title": "Tuesday", "width": 1280, "variant": {"day": "Tue"}}],
  "decisions": [{"id": "D1", "decision": "The page is called Late orders", "requirement": "1", "frames": ["f1"], "check": "main h1 reads Late orders"}]$2
}
JSON
}
spec ambitious ', "howFar": {"offer": "o1", "chose": "ambitious"}'
spec expected ', "howFar": {"offer": "o1", "chose": "expected"}'
spec none ', "howFar": {"none": "One confirmation line, with no further direction to take it in"}'
spec plain ''
written=ok
for name in ambitious expected none; do
  out="$(python3 -I -B "$SKILL/make-settled.py" "$TMP/design/$name.json" "$TMP/design/$name.html" 2>&1)" || written="make-settled.py refused the $name spec: $out"
done
check "make-settled.py writes a settled design for each how far record, and for none" "$written"
# A spec that gives no how far record is refused, so the design the guard reads as holding none is
# one settled before the round existed: the page the skill's own suite keeps from that time.
refused=ok
if out="$(python3 -I -B "$SKILL/make-settled.py" "$TMP/design/plain.json" "$TMP/design/plain.html" 2>&1)"; then
  refused="make-settled.py wrote a design from a spec with no how far record: $out"
elif [ -e "$TMP/design/plain.html" ]; then
  refused="make-settled.py left a file behind for a spec it refused"
else
  case "$out" in *'"howFar"'*) ;; *) refused="its refusal does not name the field to give: $out" ;; esac
fi
check "make-settled.py refuses a spec with no how far record, writing nothing, and names the field to give" "$refused"
before=ok
cp "$SKILL/tests/settled-before-how-far.html" "$TMP/design/plain.html" 2>/dev/null || before="tests/settled-before-how-far.html of the design rounds skill could not be copied"
check "the page settled before the how far round existed is there to read" "$before"
# One settled design edited after it was sealed.
sed 's/Late orders/Late parcels/' "$TMP/design/ambitious.html" >"$TMP/design/edited.html"

cat >"$TMP/run.mjs" <<'JS'
import { spawnSync } from 'node:child_process'
import { readFileSync } from 'node:fs'
const [designPath, fixturesPath, formatPath, skillPath, tmp] = process.argv.slice(2)
const D = await import(designPath)
const F = await import(fixturesPath)
const O = await import(formatPath)
const say = (name, ok, evidence) => console.log(ok ? `PASS\t${name}` : `FAIL\t${name}\t${evidence}`)
let n = 0
// The engine the mod's reader asks, standing on a real shell: HOME from the caller, and the call run as given.
const engine = home => ({
  env: { get: async name => (name === 'HOME' ? home : undefined) },
  process: {
    run: async argv => {
      const r = spawnSync(argv[0], argv.slice(1), { encoding: 'utf8' })
      return { exitCode: r.status, stdout: r.stdout, stderr: r.stderr, isStdoutTruncated: false, isStderrTruncated: false }
    },
  },
})
const home = `${tmp}/home`
const read = async (file, at = home) => {
  try {
    return await D.recordIn(engine(at), `${tmp}/design/${file}`)
  } catch (err) {
    return { threw: String(err?.message ?? err) }
  }
}
const printed = file => {
  const argv = D.howFarArgv(home, `${tmp}/design/${file}`)
  return spawnSync(argv[0], argv.slice(1), { encoding: 'utf8' })
}
for (const [file, fixture, record] of [
  ['ambitious.html', 'HOW_FAR_AMBITIOUS', { offer: 'o1', chose: 'ambitious' }],
  ['expected.html', 'HOW_FAR_EXPECTED', { offer: 'o1', chose: 'expected' }],
  ['none.html', 'HOW_FAR_NONE', { none: 'One confirmation line, with no further direction to take it in' }],
]) {
  n++
  const r = printed(file)
  const got = await read(file)
  say(
    `the real reader prints for ${file} the line the mod's tests hold as ${fixture}, and the mod reads it as the record given`,
    r.status === 0 && typeof F[fixture] === 'string' && r.stdout === F[fixture] && 'record' in got && JSON.stringify(D.readHowFar(got.record)) === JSON.stringify(record),
    `exit ${r.status}, printed ${JSON.stringify(r.stdout)} against ${JSON.stringify(F[fixture])}; the mod read ${JSON.stringify(got)}`,
  )
}
{
  n++
  const got = await read('gone.html')
  say('a path holding no file is read as no file', JSON.stringify(got) === JSON.stringify({ noFile: true }), JSON.stringify(got))
}
{
  n++
  const got = await read('edited.html')
  say('a settled design edited after it was sealed is read as not sealed, with the reader\'s reason', typeof got.notSealed === 'string' && got.notSealed.length > 0, JSON.stringify(got))
}
{
  n++
  const got = await read('plain.html')
  say('a design settled before the how far round existed is read as holding none, with the reader\'s reason', typeof got.noRecord === 'string' && got.noRecord.includes('no how far to go round'), JSON.stringify(got))
}
{
  n++
  const got = await read('ambitious.html', `${tmp}/bare`)
  say('a reader that is not installed is a failure, never a design with no record', typeof got.threw === 'string' && got.threw.includes('the reader exited'), JSON.stringify(got))
}
{
  n++
  const py = spawnSync('python3', ['-I', '-B', '-c', 'import sys; sys.path.insert(0, sys.argv[1]); import design_file; print(design_file.OFFER_ID.pattern)', skillPath], { encoding: 'utf8' })
  say('an offer id is one pattern in the skill and in the mod', py.status === 0 && py.stdout.trim() === O.OFFER_ID.source, `the skill holds ${JSON.stringify(py.stdout.trim() || py.stderr)}, the mod ${JSON.stringify(O.OFFER_ID.source)}`)
}
{
  n++
  const skill = readFileSync(`${tmp}/whole.md`, 'utf8')
  const wants = ['`' + D.DESIGN_TOOL + '`', '`design`', '`path`', '"howFar"']
  const missing = wants.filter(w => !skill.includes(w))
  say('the design rounds skill names the design tool as the mod registers it, its two fields and the record', D.DESIGN_TOOL.startsWith('mcp__') && missing.length === 0, `the skill does not hold ${JSON.stringify(missing)}`)
}
console.log(`DONE\t${n}`)
JS

if ! python3 -I "$ROOT/payload/hooks/lib/skill-audit.py" whole "$SKILL" > "$TMP/whole.md" 2> "$TMP/whole.err"; then
  echo "FAIL: the design rounds skill could not be put back together with the parts beside it: $(cat "$TMP/whole.err" "$TMP/whole.md" | tail -1)"
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
fi
out="$(node --experimental-strip-types --no-warnings "$TMP/run.mjs" "$MOD/hooks/design.ts" "$MOD/tests/fixtures.ts" "$MOD/hooks/offer-format-1.ts" "$SKILL" "$TMP" 2>&1)"; rc=$?
# The checks node does not run are taken off: the designs written, the refused spec, the page
# settled before the round, the count under node itself and the bytecode folder.
RAN=$((EXPECTED - 5))
if [ "$rc" -ne 0 ]; then
  check "the design tool's reading was run against the real skill under node" "exit=$rc out=$out"
else
  seen=0
  while IFS=$'\t' read -r verdict name evidence; do
    case "$verdict" in
      PASS) seen=$((seen + 1)); check "$name" ok ;;
      FAIL) seen=$((seen + 1)); check "$name" "$evidence" ;;
    esac
  done <<<"$out"
  done_line="$(printf '%s\n' "$out" | grep -c "^DONE	$RAN\$")"
  # Judged by the count run against the count expected, so a check that never ran is a failure.
  [ "$seen" -eq "$RAN" ] && [ "$done_line" -eq 1 ] && check "all $RAN checks under node ran" ok || check "all $RAN checks under node ran" "$seen ran: $out"
fi

# Importing design_file from the skill's own folder writes no bytecode beside it, which the sync
# would carry to the other Mac. A folder that was there before the run cannot say who wrote it.
if [ "$cached_before" = yes ]; then
  echo "SUITE-PART-UNMEASURED the run leaves no bytecode folder in the design rounds skill: $SKILL/__pycache__ was there before this run, so whether the run writes one could not be seen"
  # Not counted as a pass: a check that measured nothing must not read as green (L411).
  EXPECTED=$((EXPECTED - 1))
else
  [ ! -e "$SKILL/__pycache__" ] && check "the run leaves no bytecode folder in the design rounds skill" ok || check "the run leaves no bytecode folder in the design rounds skill" "$SKILL/__pycache__ was written by this run: $(ls "$SKILL/__pycache__" | tr '\n' ' ')"
fi

echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ] && [ "$pass" -eq "$EXPECTED" ]
