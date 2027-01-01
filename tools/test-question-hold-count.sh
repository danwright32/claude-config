#!/usr/bin/env bash
set -uo pipefail
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../payload/hooks/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
for need in node perl python3; do
  if ! command -v "$need" >/dev/null 2>&1; then
    echo "SUITE-UNMEASURED $need is not installed, so the count could not be run"
    exit 0
  fi
done
pass=0; fail=0
check(){ if [ "$2" = ok ]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 ($2)"; fi; }
has(){ case "$2" in *"$3"*) check "$1" ok ;; *) check "$1" "wanted: $3 / got: $2" ;; esac; }
lacks(){ case "$2" in *"$3"*) check "$1" "must not hold: $3" ;; *) check "$1" ok ;; esac; }
TOOL="$DIR/question-hold-count.ts"
W="$(mktemp -d "${TMPDIR:-/tmp}/question-hold-count.XXXXXX")" || exit 1
trap 'rm -rf "$W"' EXIT
mkdir -p "$W/projects/one" "$W/projects/two" "$W/sleep" "$W/nosleep" "$W/empty"

DAY='2026-12-29T15:00:00.000Z'
NIGHT='2026-12-28T06:00:00.000Z'
prompt(){ printf '{"parentUuid":null,"isSidechain":false,"promptId":"%s","type":"user","entrypoint":"%s","message":{"role":"user","content":"do the work"},"uuid":"u"}\n' "$1" "${2:-cli}"; }
said(){ printf '{"parentUuid":"u","isSidechain":%s,"type":"assistant","timestamp":"%s","message":{"role":"assistant","content":[{"type":"text","text":"%s"}]}}\n' "${4:-false}" "${3:-$DAY}" "$2"; }
asked(){ printf '{"parentUuid":"u","isSidechain":false,"type":"assistant","message":{"role":"assistant","content":[{"type":"tool_use","id":"%s","name":"AskUserQuestion","input":{}}]}}\n' "$2"; }
answered(){ printf '{"parentUuid":"u","isSidechain":false,"promptId":"%s","type":"user","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"%s","content":"He chose the first."}]},"toolUseResult":{"questions":[],"answers":{"Shall I save the three rules now?":"Yes"}}}\n' "$1" "$2"; }
unanswered(){ printf '{"parentUuid":"u","isSidechain":false,"promptId":"%s","type":"user","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"%s","content":"No answer came back."}]},"toolUseResult":{"questions":[%s],"answers":{}%s}}\n' "$1" "$2" "${4:-}" "${3:-}"; }
refused(){ printf '{"parentUuid":"u","isSidechain":false,"promptId":"%s","type":"user","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"%s","is_error":true,"content":"The picker gives no reason that is true."}]},"toolDenialKind":"%s"}\n' "$1" "$2" "${3:-permission-rule}"; }
feedback(){ printf '{"parentUuid":"u","isSidechain":false,"promptId":"%s","type":"user","message":{"role":"user","content":"Stop hook feedback:\\nWrite the end of turn reflection."}}\n' "$1"; }
interrupt(){ printf '{"parentUuid":"u","isSidechain":false,"promptId":"%s","type":"user","message":{"role":"user","content":[{"type":"text","text":"[Request interrupted by user]"}]}}\n' "$1"; }

{
  prompt p1; said p1 'Both fixes are written up.\n\nDo you want me to file and build both fixes in the tools repository: the retry and the label?'
  prompt p2; asked p2 a2; refused p2 a2; said p2 'The picker was refused.\n\nCan I list the files in `reports-inbox` once, using the \"Harbor uploads\" connection?'
  prompt p3; said p3 'Shall I save the three rules now?'; asked p3 a3; answered p3 a3
  prompt p4; said p4 'All three rules are saved.'
  prompt p5; said p5 'Here is the draft for the vendor:\n\n> Could you confirm which paths the rule covers?'
  prompt p6; said p6 'Shall I go on with the second file?'; interrupt p6
  prompt p7; said p7 'Shall I send the second batch as well?'; feedback p7; said p7 'Reflection: nothing to add. Shall I send the second batch as well?'
  prompt p8; said p8 'The agent is still working.'; said p8 'Should I read the other folder too?' "$DAY" true
  prompt p9; said p9 'Shall I merge the night work now?' "$NIGHT"
  prompt p10; said p10 'Why did it fail? The token had expired, so I renewed it and ran it again.'
  prompt p11; said p11 'Shall I archive the old reports now?'; asked p11 a11; unanswered p11 a11 ',"afkTimeoutMs":60000'
  prompt p12; said p12 'Shall I rename the two folders now?'; asked p12 a12; unanswered p12 a12
  prompt p13; said p13 'Both are written up.\n\nWhich do you want, A or B? I recommend A.'
  prompt p14; said p14 'Both are written up.\n\nTell me which of the two you want.'
  prompt p15; said p15 'Shall I drop the old labels now?'; asked p15 a15; unanswered p15 a15 '' '{"question":"Which labels to drop?","multiSelect":true}'
  prompt p16; said p16 'Shall I move the two reports now?'; asked p16 a16; unanswered p16 a16 ',"response":"  "' '{"question":"Move the two reports?","multiSelect":false}'
  prompt p17; said p17 'Shall I close the old board now?'; asked p17 a17; unanswered p17 a17 '' '{"question":"Which lists to close?","multiSelect":true},{"question":"And when?","multiSelect":false}'
} > "$W/projects/one/11111111-1111-4111-8111-111111111111.jsonl"
{ prompt p1; said p1 'Both fixes are written up.'; } > "$W/projects/two/11111111-1111-4111-8111-111111111111.jsonl"
{ prompt h1 sdk-cli; said h1 'Shall I go on with the next file?'; } > "$W/projects/two/h1.jsonl"
printf '{"parentUuid":null,"isSidechain":false,"promptId":"n1","type":"user","message":{"role":"user","content":"do the work"}}\n' > "$W/projects/two/n1.jsonl"
said n1 'Shall I go on with the next file?' >> "$W/projects/two/n1.jsonl"
printf '{"since":%s}\n' "$(node -e 'console.log(Date.parse("2026-12-28T03:00:00.000Z"))')" > "$W/sleep/$(node -e 'console.log(Date.parse("2026-12-28T11:00:00.000Z"))')-woke-n1.json"

out="$(node "$TOOL" --projects "$W/projects" --sleep "$W/sleep" 2>&1)"; code=$?
[ "$code" -eq 0 ] && check "the count runs" ok || check "the count runs" "exit=$code: $out"
has "records at the prompt are read, a headless one and one naming no entrypoint are passed over" "$out" "2 session records of a session at the prompt, last written in 7 days, read in $W/projects; 1 headless and 1 naming no entrypoint passed over"
has "#5949 how far back each kind of record reaches is stated with the result" "$(grep "Dan's own sessions: " <<< "$out")" "; the oldest record was last written "
has "turns are counted once, a copy in a second record apart" "$out" "17 turns of the main conversation, 1 more kept in a second record; 17 turn ends, 1 turn interrupted"
has "a turn that ends on a question to Dan would be held, once however many of its ends ask" "$out" "would hold 8 turns, in 1 of them after a picker was refused"
has "a question asked in a night of sleep mode is not held" "$out" "1 turn end in sleep mode ends on a question and is left alone"
has "a question whose picker Dan answered after it is not held, and a tick box picker he sent with nothing ticked is an answer" "$out" "2 end on a question whose picker Dan answered"
has "a reply holding a question mark that is no question to Dan at its end passes" "$out" "2 more hold a question mark and pass"
has "the holds are counted by the kind of ask the reply ends on" "$out" "Of those, 7 end on the question and 1 on a question with a sentence after it."
has "the pickers the reader found are counted, so a reader that finds none is seen, and one that closed unanswered is no answer" "$out" "2 shown to Dan, 1 refused by a guard and 4 that closed while he was away or came back empty"
lacks "no word of a reply is printed" "$out" "Shall I"
lacks "and no word of a question either" "$out" "reports-inbox"

out="$(node "$TOOL" --projects "$W/projects" --sleep "$W/sleep" --where 2>&1)"
has "where names the record and the turn of a hold" "$out" "hold 11111111-1111-4111-8111-111111111111.jsonl turn 1 end 1"
has "and of the hold after a refused picker" "$out" "hold 11111111-1111-4111-8111-111111111111.jsonl turn 2 end 1 (ends)"
has "and of a hold for a picker that closed while he was away" "$out" "hold 11111111-1111-4111-8111-111111111111.jsonl turn 11 end 1 (ends)"
has "and of one that came back empty" "$out" "hold 11111111-1111-4111-8111-111111111111.jsonl turn 12 end 1 (ends)"
has "and of a question with a sentence after it" "$out" "hold 11111111-1111-4111-8111-111111111111.jsonl turn 13 end 1 (then-more)"
lacks "a tick box picker sent with nothing ticked is Dan's answer, so its question is not held" "$out" "turn 15 end"
has "an answer in his own words that is only spaces is no answer" "$out" "hold 11111111-1111-4111-8111-111111111111.jsonl turn 16 end 1 (ends)"
has "and a picker with a tick box question and one that is not, sent back empty, is no answer either" "$out" "hold 11111111-1111-4111-8111-111111111111.jsonl turn 17 end 1 (ends)"
lacks "a decision asked for with no question mark is not held, since 11 of 43 such holds were right when measured" "$out" "turn 14 end"
has "and the first end of a turn that asks twice" "$out" "hold 11111111-1111-4111-8111-111111111111.jsonl turn 7 end 1"
lacks "never its second end" "$out" "hold 11111111-1111-4111-8111-111111111111.jsonl turn 7 end 2"
has "and of a pass that holds a question mark" "$out" "pass 11111111-1111-4111-8111-111111111111.jsonl turn 5 end 1"
has "and of the other" "$out" "pass 11111111-1111-4111-8111-111111111111.jsonl turn 10 end 1"
lacks "where prints no word of a reply either" "$out" "Shall I"

out="$(node "$TOOL" --projects "$W/projects" --sleep "$W/nosleep" 2>&1)"
has "with no night recorded the same question would be held" "$out" "would hold 9 turns"
out="$(node "$TOOL" --projects "$W/projects" --sleep "$W/missing" 2>&1)"; code=$?
[ "$code" -eq 0 ] && check "a sleep folder that is not there is no night, and the count still runs" ok || check "a sleep folder that is not there is no night, and the count still runs" "exit=$code"
has "and it says no night was read" "$out" "no night of sleep mode was read"

out="$(node "$TOOL" --projects "$W/empty" --sleep "$W/sleep" 2>&1)"; code=$?
[ "$code" -eq 0 ] && check "a folder with no records is counted" ok || check "a folder with no records is counted" "exit=$code"
has "and says it read none" "$out" "0 session records of a session at the prompt"
out="$(node "$TOOL" --projects "$W/missing" 2>&1)"; code=$?
[ "$code" -eq 3 ] && check "a folder that cannot be read exits 3" ok || check "a folder that cannot be read exits 3" "exit=$code"
has "and says nothing was counted" "$out" "so nothing was counted"
mkdir -p "$W/limit/one" "$W/limitsleep" "$W/badsleep" "$W/linked/one"
{ prompt l1; said l1 'Shall I go on with the next file?' "$NIGHT"; } > "$W/limit/one/l1.jsonl"
printf '{"since":%s}\n' "$(node -e 'console.log(Date.parse("2026-12-28T03:00:00.000Z"))')" > "$W/limitsleep/$(node -e 'console.log(Date.parse("2026-12-28T11:00:00.000Z"))')-limit-l1.json"
out="$(node "$TOOL" --projects "$W/limit" --sleep "$W/limitsleep" 2>&1)"
has "a night that ended on a usage limit is a night of sleep mode too" "$out" "1 turn end in sleep mode ends on a question and is left alone"
printf '{"since":' > "$W/badsleep/$(node -e 'console.log(Date.parse("2026-12-28T11:00:00.000Z"))')-woke-l1.json"
out="$(node "$TOOL" --projects "$W/limit" --sleep "$W/badsleep" 2>&1)"; code=$?
[ "$code" -eq 0 ] && check "a night record that cannot be read does not stop the count" ok || check "a night record that cannot be read does not stop the count" "exit=$code"
has "and it is counted and said" "$out" "0 nights read, 1 night record could not be read"
{ prompt k1; said k1 'Both fixes are written up.'; } > "$W/linked/one/k1.jsonl"
ln -s "$W/linked/one/gone.jsonl" "$W/linked/one/k2.jsonl"
out="$(node "$TOOL" --projects "$W/linked" --sleep "$W/sleep" 2>&1)"; code=$?
[ "$code" -eq 0 ] && check "a record that is a link to nothing does not stop the count" ok || check "a record that is a link to nothing does not stop the count" "exit=$code: $out"
has "and it is counted as not read" "$out" "1 session record of a session at the prompt, last written in 7 days, read in $W/linked; 0 headless and 0 naming no entrypoint passed over, 1 more could not be read"
ln -s "$W/projects/one" "$W/linked/two"
out="$(node "$TOOL" --projects "$W/linked" --sleep "$W/sleep" 2>&1)"; code=$?
rm "$W/linked/two"
[ "$code" -eq 3 ] && check "#5949 a project folder that is a link stops the count" ok || check "#5949 a project folder that is a link stops the count" "exit=$code"
has "#5949 and the count says why" "$out" "1 folder of records could not be read (1 of them a link, which is never followed)"
mkdir -p "$W/no-python"; ln -s "$(command -v node)" "$W/no-python/node"
out="$(PATH="$W/no-python" node "$TOOL" --projects "$W/projects" --sleep "$W/sleep" 2>&1)"; code=$?
[ "$code" -eq 5 ] && check "#5949 a missing python3 has an exit code of its own" ok || check "#5949 a missing python3 has an exit code of its own" "exit=$code"
has "#5949 and is said to be what is missing" "$out" "question-hold-count: python3 could not be run, so no session record was read."
ln -s "$TOOL" "$W/count-by-another-name.ts"
out="$(node "$W/count-by-another-name.ts" --projects "$W/linked" --sleep "$W/sleep" 2>&1)"
has "run through a link of another name, it still counts" "$out" "1 session record of a session at the prompt"
out="$(node "$TOOL" --days nine 2>&1)"; code=$?
[ "$code" -eq 2 ] && check "an argument it does not understand exits 2" ok || check "an argument it does not understand exits 2" "exit=$code"

echo
echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
