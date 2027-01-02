#!/bin/bash
# Tests for tools/check-mod-question-layout.sh (claude-config#4501): no mod lays a question out in
# columns of spaces or draws a rule across it, since the Claude phone app shows a question in a
# proportional font about 30 letters wide, where padded columns drift apart and a rule 76
# characters wide wraps into six rows.
#
# Each way a mod's code can pad text or draw a rule is built as a fixture mod and seen to fail
# (L1), by what the code does and never one spelling of it (L247), and each thing that looks like
# one and is not is seen to pass. The fixture mods of a kind share one folder, so the scan runs
# once for all of them (L298). The table the bigger is better guard drew before this check
# existed is kept whole as tests/fixtures/mod-question-layout/table-before-4501.ts.txt, the file
# as it stood on main, and must fail by its two lines. Then the real payload is checked, and must
# be seen to have read files at all, so a reader that reads nothing cannot pass as nothing to name
# (L98); and the real bigger is better guard with that table put back must fail.
#
# No case writes anywhere but its own scratch folder.
set -u
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$DIR/.." && pwd)"
. "$ROOT/payload/hooks/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?
OPENING_CHECK_WHEN_CHANGED="payload/mods/"
CHECK="$ROOT/tools/check-mod-question-layout.sh"
MODS="$ROOT/payload/mods"
LAYOUT="$MODS/mod-kit/hooks/questionlayout.ts"
SHOWN="$MODS/mod-kit/hooks/shown.ts"
OLD_TABLE="$DIR/fixtures/mod-question-layout/table-before-4501.ts.txt"
pass=0; fail=0
check(){   # $1 = name  $2 = "ok" or the evidence of failure
  if [ "$2" = ok ]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1: $2"; fi
}
TMP="$(mktemp -d "${TMPDIR:-/tmp}/test-mod-question-layout.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT

mkmod(){   # $1 = mods dir  $2 = name  $3 = file under the mod (default hooks/register.ts); its source on standard input
  local file="${3:-hooks/register.ts}"
  mkdir -p "$1/$2/.claude-plugin" "$(dirname "$1/$2/$file")"
  printf '{ "name": "%s", "version": "0.1.0", "description": "t" }\n' "$2" > "$1/$2/.claude-plugin/plugin.json"
  cat > "$1/$2/$file"
}
mkkit(){   # $1 = mods dir: a mod-kit holding the real layout and the real reading of a column and a rule, with the limit a rule is held to
  mkdir -p "$1/mod-kit/.claude-plugin" "$1/mod-kit/hooks"
  printf '{ "name": "mod-kit", "version": "0.1.0", "description": "t" }\n' > "$1/mod-kit/.claude-plugin/plugin.json"
  cp "$LAYOUT" "$1/mod-kit/hooks/questionlayout.ts"
  cp "$SHOWN" "$1/mod-kit/hooks/shown.ts"
}
run(){ out="$(bash "$CHECK" "$1" 2>&1)"; code=$?; }
named(){ printf '%s\n' "$out" | grep -F "check-mod-question-layout: $1's "; }
fails_with(){   # $1 = mod  $2 = words its line must carry  $3 = the case's name
  named "$1" | grep -qF -- "$2" && check "$3" ok || check "$3" "wanted '$2' on $1's line, got: $(named "$1") | whole run: $out"
}

[ -f "$LAYOUT" ] && check "mod-kit's hooks/questionlayout.ts is where the fixtures copy the layout from" ok || check "mod-kit's hooks/questionlayout.ts is where the fixtures copy the layout from" "no $LAYOUT"
[ -f "$OLD_TABLE" ] && check "the table as it stood before this check is kept as a fixture" ok || check "the table as it stood before this check is kept as a fixture" "no $OLD_TABLE"
limit="$(sed -n 's/^export const NARROW_RULE = \([0-9][0-9]*\)$/\1/p' "$SHOWN")"
[ "$limit" = 12 ] && check "mod-kit holds a rule to 12 characters, the number the fixtures below are written to" ok || check "mod-kit holds a rule to 12 characters, the number the fixtures below are written to" "NARROW_RULE reads '$limit' in $SHOWN"

# 1. What is no column and no rule passes, and the files are counted.
OK="$TMP/ok"; mkkit "$OK"
mkmod "$OK" clean <<'TS'
import { comparedFact, questionText } from './mod-kit/questionlayout.ts'
export const text = (a: string, b: string) => questionText({ facts: [comparedFact('Risk', { name: 'As asked', value: a }, { name: 'Bigger', value: b })], recommend: { label: 'Bigger', why: 'It is faster.' } })
TS
mkmod "$OK" zero-fill <<'TS'
export const two = (n: number) => String(n).padStart(2, '0')
const ZERO = '0'
export const four = (n: number) => String(n).padStart(4, ZERO)
TS
mkmod "$OK" masks <<'TS'
export const masked = (s: string) => 'x'.repeat(s.length)
export const deep = `/run-from${'/in'.repeat(48)}`
TS
mkmod "$OK" short-rule <<'TS'
export const mark = '─'.repeat(12)
const DASHES = 3
export const quote = (ch: string) => ch.repeat(3) + '-'.repeat(DASHES) + '────────────'
TS
mkmod "$OK" in-comment <<'TS'
// A table would pad with ' '.repeat(16) and draw '─'.repeat(76), and this draws neither.
/* `${label.padEnd(16)}` is how the old table set its columns */
export const said = "the words ' '.repeat(n) inside a text are no call"
TS
# A mod's copy of a mod-kit hooks file is mod-kit's file, read in mod-kit and not again in the mod.
mkmod "$OK" keeps-copy 'hooks/mod-kit/code.ts' <<'TS'
export const blank = (n: number) => ' '.repeat(n)
TS
# A mod's tests are not its own code: a test may build the padded text it proves the layout flattens.
mkmod "$OK" in-tests 'tests/layout.test.ts' <<'TS'
export const padded = `${'Risk'.padEnd(16)}${' '.repeat(4)}`
TS
# Text written out as labeled lines, or set in from the left, places nothing by a run of spaces.
mkmod "$OK" labeled-lines <<'TS'
export const facts = 'Which should I build?\n\n  Size: 2 files\n  Risk: low'
export const lines = (a: string) => `Keep it
  Cost: ${a}
  Risk: stale data`
TS
run "$OK"
[ "$code" -eq 0 ] && check "mods that pad nothing and draw no long rule pass" ok || check "mods that pad nothing and draw no long rule pass" "exit=$code out=$out"
case "$out" in *"9 mods and 8 files read, a rule held to 12 characters, 0 lines excused by the list: none lays text out"*) check "and the mods and files read are counted, a mod's copies of mod-kit and its tests left out" ok ;; *) check "and the mods and files read are counted, a mod's copies of mod-kit and its tests left out" "$out" ;; esac

# 2. Each way of padding text or drawing a rule fails, named by its mod, file and line.
BAD="$TMP/bad"; mkkit "$BAD"
mkmod "$BAD" pads-spaces <<'TS'
const pad = (s: string, columns: number) => `${s}${' '.repeat(Math.max(0, columns - s.length))}`
TS
mkmod "$BAD" pads-double-quoted <<'TS'
export const pad = (n: number) => " ".repeat(n)
TS
mkmod "$BAD" pads-by-const <<'TS'
const GAP = '  '
export const pad = (n: number) => GAP.repeat(n)
TS
mkmod "$BAD" pads-end <<'TS'

export const row = (label: string, value: string) => `${label.padEnd(16)}${value}`
TS
mkmod "$BAD" pads-start-space <<'TS'
export const right = (n: number) => String(n).padStart(6, ' ')
TS
mkmod "$BAD" pads-start-unknown <<'TS'
export const right = (n: number, fill: string) => String(n).padStart(6, fill)
TS
mkmod "$BAD" rule-long <<'TS'
export const RULE = '─'.repeat(76)
TS
mkmod "$BAD" rule-thirteen <<'TS'
export const RULE = '-'.repeat(13)
TS
mkmod "$BAD" rule-by-const <<'TS'
const BOX = '─'
const WIDTH = 76
export const RULE = BOX.repeat(WIDTH)
TS
mkmod "$BAD" rule-unknown-length <<'TS'
import { QUESTION_COLUMNS } from './mod-kit/shown.ts'
export const RULE = '='.repeat(QUESTION_COLUMNS)
TS
mkmod "$BAD" rule-written-out <<'TS'
export const text = ['Risk', '_____________', 'Recurring cost'].join('\n')
TS
mkmod "$BAD" rule-in-template <<'TS'
export const text = (a: string) => `${a}
=============
Recommended`
TS
mkmod "$BAD" columns-written-out <<'TS'
export const text = 'Size        2 files\nRisk        low'
TS
mkmod "$BAD" columns-in-template <<'TS'
export const text = (a: string) => `Which option?
Option     Cost      Risk
Keep it    ${a}`
TS
mkmod "$BAD" repeats-unread <<'TS'
export const draw = (piece: string, n: number) => piece.repeat(n)
TS
mkmod "$BAD" beside-hooks 'lib/table.ts' <<'TS'
export const pad = (n: number) => ' '.repeat(n)
TS
mkmod "$BAD" old-table 'hooks/table.ts' < "$OLD_TABLE"
run "$BAD"
[ "$code" -eq 1 ] && check "mods that pad text or draw a long rule fail the run" ok || check "mods that pad text or draw a long rule fail the run" "exit=$code out=$out"
fails_with pads-spaces "hooks/register.ts:1 pads text with spaces" "a text of spaces repeated is named, inside a template too"
fails_with pads-double-quoted "hooks/register.ts:1 pads text with spaces" "and in double quotes"
fails_with pads-by-const "hooks/register.ts:2 pads text with spaces" "and through a const of the same file that holds only spaces"
fails_with pads-end "hooks/register.ts:2 pads text to a width with padEnd" "padEnd with no fill is named, by its own line"
fails_with pads-start-space "hooks/register.ts:1 pads text to a width with padStart" "padStart with a fill of spaces is named"
fails_with pads-start-unknown "a fill that is not a text written in this file" "and with a fill that cannot be read"
fails_with rule-long "hooks/register.ts:1 draws a rule of 76 characters, and a rule is at most 12" "a rule of 76 box drawing characters is named with its length"
fails_with rule-thirteen "draws a rule of 13 characters" "a rule one character past the limit is named"
fails_with rule-by-const "hooks/register.ts:3 draws a rule of 76 characters" "a rule built from consts of the same file is read through them, an escaped character included"
fails_with rule-unknown-length "draws a rule whose length is not a number written in this file" "a rule as long as a number from another file is named, never passed over"
fails_with rule-written-out "hooks/register.ts:1 holds a rule of 13 characters written out" "a rule written out in a text is named"
fails_with rule-in-template "holds a rule of 13 characters written out" "and one on a line of a template"
fails_with columns-written-out "hooks/register.ts:1 holds text set apart by a run of spaces written out, which lines up only in a fixed width font" "text set in columns by spaces typed out is named"
fails_with columns-in-template "hooks/register.ts:1 holds text set apart by a run of spaces written out" "and in the lines of a template"
fails_with repeats-unread "so what it draws cannot be read" "a repeat of something that is no text of the file, an unread number of times, is named"
fails_with beside-hooks "lib/table.ts:1 pads text with spaces" "a mod's code outside hooks/ is read"
fails_with old-table "hooks/table.ts:26 draws a rule whose length is not a number written in this file" "the table as it stood on main fails by its rule"
fails_with old-table "hooks/table.ts:43 pads text with spaces" "and by its padded columns"
[ "$(named old-table | wc -l | tr -d ' ')" = 2 ] && check "and by those two lines alone" ok || check "and by those two lines alone" "$(named old-table)"
case "$out" in *"questionText, labeledFact and comparedFact from a copy of mod-kit's hooks/questionlayout.ts"*) check "a line named says what to lay a question out with" ok ;; *) check "a line named says what to lay a question out with" "$out" ;; esac
case "$out" in *"one or more lay text out in columns or draw a rule, named above."*) check "and the last line says the run found some" ok ;; *) check "and the last line says the run found some" "$out" ;; esac

# 3. The list excuses a line that draws no question, by its mod, file and words, and nothing else.
#    An entry is owed a line wherever its mod has a hooks module, as every real mod does.
EX="$TMP/excused"; mkkit "$EX"
mkdir -p "$EX/scope-modes/hooks"; printf '{ "modules": ["./register.ts"] }\n' > "$EX/scope-modes/hooks/hooks.json"
mkmod "$EX" scope-modes 'hooks/sql.ts' <<'TS'
const blank = (from: number, to: number) => `x${' '.repeat(Math.max(0, to - from))}`
export const cut = (out: string, i: number, start: number) => out + ' '.repeat(i - start + 1)
TS
run "$EX"
[ "$code" -eq 0 ] && check "a line the list names passes" ok || check "a line the list names passes" "exit=$code out=$out"
case "$out" in *"2 lines excused by the list"*) check "and is counted as excused" ok ;; *) check "and is counted as excused" "$out" ;; esac
mkmod "$EX" scope-modes 'hooks/sql.ts' <<'TS'
const blank = (from: number, to: number) => `x${' '.repeat(Math.max(0, to - from))}`
export const cut = (out: string, i: number, start: number) => out + ' '.repeat(i - start + 1)
export const column = (label: string) => label + ' '.repeat(16 - label.length)
TS
run "$EX"
fails_with scope-modes "hooks/sql.ts:3 pads text with spaces" "another line of an excused file is still named"
mkmod "$EX" scope-modes 'hooks/sql.ts' <<'TS'
const blank = (from: number, to: number) => `x${' '.repeat(Math.max(0, to - from))}`
TS
run "$EX"
[ "$code" -eq 1 ] && check "an entry of the list that excuses no line fails the run" ok || check "an entry of the list that excuses no line fails the run" "exit=$code out=$out"
case "$out" in *"the list excuses scope-modes's hooks/sql.ts for a line holding \"' '.repeat(i - start + 1)\", and no line this scan names there holds it"*) check "and it is named, with what to delete" ok ;; *) check "and it is named, with what to delete" "$out" ;; esac
rm "$EX/scope-modes/hooks/sql.ts"
run "$EX"
case "$out" in *"the list excuses scope-modes's hooks/sql.ts for a line holding \"' '.repeat(Math.max(0, to - from))\""*) check "an entry whose file is gone is named too" ok ;; *) check "an entry whose file is gone is named too" "exit=$code out=$out" ;; esac

# 4. What cannot be read is never a pass.
NOKIT="$TMP/nokit"
mkmod "$NOKIT" clean <<'TS'
export const a = 1
TS
run "$NOKIT"
[ "$code" -eq 1 ] && check "with no mod-kit to read a text with, the run fails" ok || check "with no mod-kit to read a text with, the run fails" "exit=$code out=$out"
case "$out" in *"so the widest rule a question may hold is not known and nothing was checked"*) check "and says nothing was checked" ok ;; *) check "and says nothing was checked" "$out" ;; esac
NOLIMIT="$TMP/nolimit"
mkmod "$NOLIMIT" mod-kit 'hooks/shown.ts' <<'TS'
export const NARROW_RULE = 'twelve'
export const laidOut = () => undefined
TS
run "$NOLIMIT"
[ "$code" -eq 1 ] && check "a limit that is no whole number fails the run" ok || check "a limit that is no whole number fails the run" "exit=$code out=$out"
case "$out" in *"exports no NARROW_RULE that is a whole number above zero"*"nothing was checked"*) check "and says which export is at fault" ok ;; *) check "and says which export is at fault" "$out" ;; esac
NOREADER="$TMP/noreader"
mkmod "$NOREADER" mod-kit 'hooks/shown.ts' <<'TS'
export const NARROW_RULE = 12
TS
run "$NOREADER"
[ "$code" -eq 1 ] && check "a mod-kit with no reading of a column and a rule fails the run" ok || check "a mod-kit with no reading of a column and a rule fails the run" "exit=$code out=$out"
case "$out" in *"exports no laidOut"*"nothing was checked"*) check "and says the reading is missing" ok ;; *) check "and says the reading is missing" "$out" ;; esac
EMPTY="$TMP/empty"; mkdir -p "$EMPTY/mod-kit/hooks"; cp "$LAYOUT" "$EMPTY/mod-kit/hooks/questionlayout.ts"; cp "$SHOWN" "$EMPTY/mod-kit/hooks/shown.ts"
run "$EMPTY"
[ "$code" -eq 1 ] && check "a folder holding no mod fails the run" ok || check "a folder holding no mod fails the run" "exit=$code out=$out"
case "$out" in *"no mod's source was found"*) check "and says no source was found" ok ;; *) check "and says no source was found" "$out" ;; esac
run "$TMP/no-such-folder"
[ "$code" -eq 2 ] && check "a folder that does not exist is exit 2" ok || check "a folder that does not exist is exit 2" "exit=$code out=$out"

# 5. The real payload: nothing named, and seen to have read every mod.
run "$MODS"
[ "$code" -eq 0 ] && check "the real mods lay no question out in columns and draw no long rule" ok || check "the real mods lay no question out in columns and draw no long rule" "exit=$code out=$out"
real_mods="$(find "$MODS" -mindepth 3 -maxdepth 3 -name plugin.json -path '*/.claude-plugin/*' | wc -l | tr -d ' ')"
read_mods="$(printf '%s\n' "$out" | sed -n 's/^check-mod-question-layout: \([0-9][0-9]*\) mods and \([0-9][0-9]*\) files read.*/\1/p')"
read_files="$(printf '%s\n' "$out" | sed -n 's/^check-mod-question-layout: \([0-9][0-9]*\) mods and \([0-9][0-9]*\) files read.*/\2/p')"
[ -n "$read_mods" ] && [ "$read_mods" = "$real_mods" ] && check "and every mod in payload/mods was read ($real_mods)" ok || check "and every mod in payload/mods was read ($real_mods)" "read '$read_mods' | $out"
[ "${read_files:-0}" -ge 100 ] && check "and their files, over a hundred of them" ok || check "and their files, over a hundred of them" "read '$read_files' files"
case "$out" in *" 0 lines excused"*) check "and the list excused real lines, so it is read against the real tree" "no line was excused: $out" ;; *) check "and the list excused real lines, so it is read against the real tree" ok ;; esac
# A .tsx file is read: the list excuses the band's rule in mod-kit's hooks module, and an entry
# that excused no line there would have failed the run above.
grep -qE '^ +\("mod-kit", "hooks/[a-z]+\.tsx", ' "$ROOT/tools/lib/question_layout.py" && check "and the list names a line of a .tsx file, which the run above found" ok || check "and the list names a line of a .tsx file, which the run above found" "no entry for a .tsx file is left in the list, so nothing here shows one is read"

# 6. The real guard with its old table put back fails: the scan reads the real mod, not only fixtures.
BACK="$TMP/back"; mkdir -p "$BACK"
cp -R "$MODS/mod-kit" "$BACK/mod-kit"; rm -rf "$BACK/mod-kit/tests"
mkdir -p "$BACK/bigger-is-better"
cp -R "$MODS/bigger-is-better/.claude-plugin" "$MODS/bigger-is-better/hooks" "$BACK/bigger-is-better/"
run "$BACK"
[ "$code" -eq 0 ] && check "the real guard and mod-kit, copied aside, pass as they stand" ok || check "the real guard and mod-kit, copied aside, pass as they stand" "exit=$code out=$out"
cp "$OLD_TABLE" "$BACK/bigger-is-better/hooks/table.ts"
run "$BACK"
[ "$code" -eq 1 ] && check "and fail with the old table put back" ok || check "and fail with the old table put back" "exit=$code out=$out"
fails_with bigger-is-better "hooks/table.ts:43 pads text with spaces" "naming the table's padded columns"

[ -x "$CHECK" ] && check "tools/check-mod-question-layout.sh is executable" ok || check "tools/check-mod-question-layout.sh is executable" "not executable"

# 7. The two settled designs of the picker show what ships: the facts as labeled lines, no table,
# and a closing line on the page that names no terminal. Each is still as make-settled.py sealed
# it, and each says whose answer let it change, since a settled design changes on Dan's word only.
OFFER="$ROOT/docs/design/bigger-is-better-offer.html"
EXPLAINER="$ROOT/docs/design/bigger-is-better-explainer.html"
SEALED="$ROOT/payload/skills/design-rounds/design_file.py"
has(){ grep -qF -- "$2" "$1"; }   # $1 = file  $2 = the text it must hold, as written
for page in "$OFFER" "$EXPLAINER"; do
  name="$(basename "$page")"
  sealed="$(python3 "$SEALED" --sealed < "$page" 2>&1)" && check "$name is as make-settled.py sealed it" ok || check "$name is as make-settled.py sealed it" "$sealed"
  has "$page" '1.1 Update the design pages' && check "$name quotes the answer of Dan's that let it change" ok || check "$name quotes the answer of Dan's that let it change" "it does not name his answer"
  has "$page" '2026-12-05' && check "$name gives that answer's day" ok || check "$name gives that answer's day" "it names no 2026-12-05"
done
has "$OFFER" '\"layout\": \"labeled\"' && check "the picker's settled frame is drawn as labeled lines" ok || check "the picker's settled frame is drawn as labeled lines" "its frame's variant names another layout"
has "$OFFER" '"decision": "The facts are labeled lines' && check "and its decisions say the facts are labeled lines" ok || check "and its decisions say the facts are labeled lines" "no decision says so"
still="$(grep -cE '"decision": "[^"]*([Tt]able|[Cc]olumn names|label column|both columns|Columns: label )' "$OFFER")"
[ "$still" -eq 0 ] && check "and no decision of it still speaks of a table or its columns" ok || check "and no decision of it still speaks of a table or its columns" "$still decisions do"
has "$EXPLAINER" 'The question is waiting in the Claude session that asked it.' && check "the page's settled closing line names the Claude session that asked" ok || check "the page's settled closing line names the Claude session that asked" "the line is not there"
has "$EXPLAINER" 'waiting: \"The question is waiting in the terminal.' && check "and its builder no longer says the question waits in the terminal" "the builder still holds the old line" || check "and its builder no longer says the question waits in the terminal" ok

# 8. The settled design of the result pickers shows what ships too (claude-config#4545): each fact
# one line that starts with its label, a blank line between parts, no column and no rule. The mod's
# tests hold the fixture's questions to the code's drawing and tests/test-mods-fixtures.sh holds the
# mod's copy to docs/design's, so here the page is held to that fixture: its frames carry it whole,
# and its builder draws no frame whose question differs from it.
RESULTS="$ROOT/docs/design/bigger-is-better-results.html"
RESULTS_FIXTURE="$ROOT/docs/design/bigger-is-better-results.fixture.json"
name="$(basename "$RESULTS")"
sealed="$(python3 "$SEALED" --sealed < "$RESULTS" 2>&1)" && check "$name is as make-settled.py sealed it" ok || check "$name is as make-settled.py sealed it" "$sealed"
has "$RESULTS" 'Redraw it (Recommended)' && check "$name quotes the answer of Dan's that let it change" ok || check "$name quotes the answer of Dan's that let it change" "it does not name his answer"
has "$RESULTS" '2026-12-06' && check "$name gives that answer's day" ok || check "$name gives that answer's day" "it names no 2026-12-06"
has "$RESULTS" 'claude-config#4545' && check "$name names the issue that records the answer" ok || check "$name names the issue that records the answer" "it names no claude-config#4545"
still="$(grep -cE '"decision": "[^"]*([Tt]able|box drawing|label column|sentence.s rule|then a rule|rule counted)' "$RESULTS")"
[ "$still" -eq 0 ] && check "no decision of $name still speaks of a table, a label column or a rule across the question" ok || check "no decision of $name still speaks of a table, a label column or a rule across the question" "$still decisions do"
has "$RESULTS" '"decision": "Promised and Measured are one line each' && check "and its decisions say Promised and Measured are one line each" ok || check "and its decisions say Promised and Measured are one line each" "no decision says so"
ruled="$(grep -c "$(printf '\342\224\200')" "$RESULTS_FIXTURE")"
[ "$ruled" -eq 0 ] && check "no line of the result pickers' fixture holds a rule of box drawing" ok || check "no line of the result pickers' fixture holds a rule of box drawing" "$ruled lines do"
padded="$(grep -cE '[^ ]  +[^ ]' "$RESULTS_FIXTURE")"
[ "$padded" -eq 0 ] && check "and none pads a label out to a column with spaces" ok || check "and none pads a label out to a column with spaces" "$padded lines do"
cat > "$TMP/carried-fixture.py" <<'PY'
import json
import sys

page = open(sys.argv[1], encoding="utf-8").read()
lead = "var DR_TEMPLATE = "
templates = [line for line in page.split("\n") if line.startswith(lead)]
if len(templates) != 1:
    sys.exit("the page holds %d frame templates, wanted 1" % len(templates))
template, _ = json.JSONDecoder().raw_decode(templates[0][len(lead):])
mark = "window.DESIGN_FIXTURE = "
if template.count(mark) != 1:
    sys.exit("the frame template sets its fixture %d times, wanted once" % template.count(mark))
carried, _ = json.JSONDecoder().raw_decode(template[template.index(mark) + len(mark):])
if carried != json.load(open(sys.argv[2], encoding="utf-8")):
    sys.exit("the fixture the page's frames carry is not docs/design's")
PY
drawn="$(python3 -I "$TMP/carried-fixture.py" "$RESULTS" "$RESULTS_FIXTURE" 2>&1)" && check "the fixture $name's frames carry is docs/design's, value for value" ok || check "the fixture $name's frames carry is docs/design's, value for value" "$drawn"
has "$RESULTS" 'What he typed, the reply and the recommendation take one row each' && check "$name says what he typed, the reply and the recommendation take one row each" ok || check "$name says what he typed, the reply and the recommendation take one row each" "its idioms do not say so"
has "$RESULTS" 'Change it to one row (Recommended)' && check "and quotes the answer of Dan's that let that sentence change" ok || check "and quotes the answer of Dan's that let that sentence change" "it does not name his answer"
has "$RESULTS" 'is not the one this frame draws' && check "and its builder draws no frame whose question is not the fixture's" ok || check "and its builder draws no frame whose question is not the fixture's" "the builder's refusal is not in the page"

# 9. The settled design of the guard's other questions (claude-config#4402 and #4403) is in
# docs/design as labeled lines too, held the way section 8 holds the result pickers' page. The mod's
# tests hold the deleted file sample and both pairing samples to what the guard itself draws.
QUESTIONS="$ROOT/docs/design/bigger-is-better-questions.html"
QUESTIONS_FIXTURE="$ROOT/docs/design/bigger-is-better-questions.fixture.json"
name="$(basename "$QUESTIONS")"
if [ -f "$QUESTIONS" ] && [ -f "$QUESTIONS_FIXTURE" ]; then
  check "$name and its fixture are in docs/design" ok
  sealed="$(python3 "$SEALED" --sealed < "$QUESTIONS" 2>&1)" && check "$name is as make-settled.py sealed it" ok || check "$name is as make-settled.py sealed it" "$sealed"
  has "$QUESTIONS" 'Redraw and add it (Recommended)' && check "$name quotes the answer of Dan's that let it change" ok || check "$name quotes the answer of Dan's that let it change" "it does not name his answer"
  has "$QUESTIONS" '2026-12-06' && check "$name gives that answer's day" ok || check "$name gives that answer's day" "it names no 2026-12-06"
  has "$QUESTIONS" 'claude-config#4402' && check "$name names the issue that records the answer" ok || check "$name names the issue that records the answer" "it names no claude-config#4402"
  still="$(grep -cE '"decision": "[^"]*([Tt]able|box drawing|label column|16 spaces|two columns|first rule|then a rule|rule counted)' "$QUESTIONS")"
  [ "$still" -eq 0 ] && check "no decision of $name still speaks of a table, a label column or a rule across the question" ok || check "no decision of $name still speaks of a table, a label column or a rule across the question" "$still decisions do"
  has "$QUESTIONS" '"decision": "One blank line stands under the opening sentence' && check "and its decisions say a blank line stands between the parts" ok || check "and its decisions say a blank line stands between the parts" "no decision says so"
  ruled="$(grep -c "$(printf '\342\224\200')" "$QUESTIONS_FIXTURE")"
  [ "$ruled" -eq 0 ] && check "no line of the other questions' fixture holds a rule of box drawing" ok || check "no line of the other questions' fixture holds a rule of box drawing" "$ruled lines do"
  padded="$(grep -cE '[^ ]  +[^ ]' "$QUESTIONS_FIXTURE")"
  [ "$padded" -eq 0 ] && check "and none pads a label out to a column with spaces" ok || check "and none pads a label out to a column with spaces" "$padded lines do"
  drawn="$(python3 -I "$TMP/carried-fixture.py" "$QUESTIONS" "$QUESTIONS_FIXTURE" 2>&1)" && check "the fixture $name's frames carry is docs/design's, value for value" ok || check "the fixture $name's frames carry is docs/design's, value for value" "$drawn"
  has "$QUESTIONS" 'is not the one this frame draws' && check "and its builder draws no frame whose question is not the fixture's" ok || check "and its builder draws no frame whose question is not the fixture's" "the builder's refusal is not in the page"
  has "$QUESTIONS_FIXTURE" 'The bigger version of making the report page faster: let it delete 2 files it never said it would remove?' && check "the deleted file sample opens as the guard words it, the job named first" ok || check "the deleted file sample opens as the guard words it, the job named first" "the fixture holds another sentence"
else
  check "$name and its fixture are in docs/design" "one of them is missing, so the settled design of #4402 and #4403 is not in the repository"
fi

# 10. The scan and mod-kit give the same verdict on the same text (#4512). Each text is written out
# in a mod's source, where the scan names it or does not, and handed to mod-kit as a question,
# where it is redrawn or refused, or asked as it stands. The two read a text through one function
# (laidOut in mod-kit's hooks/shown.ts), so a text the scan names is one mod-kit will not ask as
# written, and a text the scan passes is asked unchanged. Both verdicts must be seen, each way.
SAME="$TMP/same"; mkkit "$SAME"
KIT_SAYS="$TMP/kit-says.mjs"
cat > "$KIT_SAYS" <<'JS'
import { pathToFileURL } from 'node:url'
const { relaid, askFault } = await import(pathToFileURL(process.argv[2]).href)
const text = JSON.parse(process.argv[3])
const drawn = relaid(text)
const refused = askFault({ questions: [{ question: text, header: 'T', options: [{ label: 'Yes', description: '' }, { label: 'No', description: '' }], multiSelect: false }] }) !== undefined
process.stdout.write('fault' in drawn ? (refused ? 'refused' : 'unrefused') : drawn.text === text ? 'as written' : 'redrawn')
JS
same_names=0; same_passes=0
same(){   # $1 = a name for the text  $2 = the text as a JSON string, which is a TypeScript text too  $3 = what mod-kit must do with it
  local kit scan
  kit="$(node --experimental-strip-types --no-warnings "$KIT_SAYS" "$SHOWN" "$2" 2>&1)"
  rm -rf "$SAME/one"; printf 'export const text = %s\n' "$2" | mkmod "$SAME" one
  run "$SAME"
  if named one >/dev/null; then scan=named; same_names=$((same_names + 1)); else scan=passed; same_passes=$((same_passes + 1)); fi
  [ "$kit" = "$3" ] && check "mod-kit, asked $1: $3" ok || check "mod-kit, asked $1: $3" "it answered '$kit'"
  case "$scan/$kit" in
    named/redrawn|named/refused|"passed/as written") check "and the scan gives the same verdict on $1 ($scan)" ok ;;
    *) check "and the scan gives the same verdict on $1" "the scan $scan it and mod-kit answered '$kit' | $out" ;;
  esac
}
same "rows of a label and a value set in columns" '"Which should I build?\nSize        2 files\nRisk        low"' redrawn
same "a table under a line naming its columns" '"Option     Cost      Risk\nKeep it    $0        stale data\nRebuild    2 days    new bugs"' redrawn
same "a rule of 13 characters on a line of its own" '"One.\n-------------\nTwo."' redrawn
same "rows that do not hold as many texts as the line naming them" '"Option     Cost      Risk\nKeep it    $0\nRebuild    2 days    new bugs"' refused
same "a rule of 16 characters beside words" '"Risk ================ low"' refused
same "the same facts as labeled lines" '"Which should I build?\n\nSize: 2 files\nRisk: low"' "as written"
same "facts set in from the left" '"Facts:\n  Size: 2 files\n  Risk: low"' "as written"
same "a rule of 12 characters, the limit" '"One.\n------------\nTwo."' "as written"
[ "$same_names" -eq 5 ] && [ "$same_passes" -eq 3 ] && check "the scan named five of those texts and passed three, so each verdict was seen" ok || check "the scan named five of those texts and passed three, so each verdict was seen" "named $same_names, passed $same_passes"

echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
