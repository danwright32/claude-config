#!/usr/bin/env bash
# The manual steps mod's transcript reader (the perl payload/mods/manual-steps/hooks/turn.ts runs),
# run for real on session records in the shape Claude Code writes, for what claude-config#3860
# added: a refusal in a record too long to keep whole, a refusal further back than the window, the
# reader saying it stopped before the turn's first record (at its limit on bytes, on time or on
# what it prints), and a steps tool call's result. The mod's own tests hand turnIn the reader's
# output and never run it.
#
# Every record here is made up. Its shape is measured (2026-11-28, the main conversations' records
# of 30 days on the personal MacBook): a tool result is a user line carrying the turn's promptId
# and one tool_result block with its call's tool_use_id, and is_error when the call failed or was
# refused; a refused call's line also carries toolDenialKind at its top level; a call is an
# assistant line, one block a line, holding two ids: the message's first, then the block's own
# before its name (223 of 223 steps tool calls).
set -uo pipefail
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../payload/hooks/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
for need in node perl; do
  if ! command -v "$need" >/dev/null 2>&1; then
    echo "SUITE-UNMEASURED $need is not installed, so the reader could not be run"
    exit 0
  fi
done
pass=0; fail=0
check(){ if [ "$2" = ok ]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 ($2)"; fi; }
has(){ case " $2 " in *" $3 "*) check "$1" ok ;; *) check "$1" "wanted: $3 / got: $2" ;; esac; }
W="$(mktemp -d "${TMPDIR:-/tmp}/turn-reader-far.XXXXXX")" || exit 1
trap 'rm -rf "$W"' EXIT

# Runs the mod's own reader on a record and prints what turnIn makes of it, one word per answer.
cat > "$W/read.ts" <<EOF
import { spawnSync } from 'node:child_process'
import { turnIn, turnReadArgv } from '$DIR/../payload/mods/manual-steps/hooks/turn.ts'
const [path, ...limits] = process.argv.slice(2)
const [cmd, ...argv] = turnReadArgv(path as string, ...limits.map(Number))
const r = spawnSync(cmd as string, argv, { encoding: 'utf8', maxBuffer: 2 ** 31 - 1 })
const t = turnIn(r.stdout)
// How far what it printed passes the limit it was handed on that, or 0.
const over = limits[3] === undefined ? 0 : Math.max(0, Buffer.byteLength(r.stdout) - Number(limits[3]))
console.log(\`status=\${r.status} refused=\${t.refused} unasked=\${t.refusedUnasked} met=\${t.refusedMet} cut=\${t.isCutShort} at=\${t.stoppedAt} over=\${over} ours=\${t.isOurs} prompt=\${t.promptId} texts=\${t.texts.length} pinned=\${t.isPinned} outkb=\${Math.ceil(r.stdout.length / 1024)} \${r.stderr.trim()}\`)
EOF
# read_turn <record> [window bytes] [bytes back past the window] [the reader's own milliseconds] [bytes it may print]
read_turn(){ node "$W/read.ts" "$@" 2>/dev/null; }

# Reads a record as the mod does at a turn end, with its own limits, through a runner that keeps
# what the engine's types say $.process.run keeps: the first 4,194,304 bytes a process prints, and
# a word saying the rest was cut.
cat > "$W/at.ts" <<EOF
import { spawnSync } from 'node:child_process'
import { turnAt } from '$DIR/../payload/mods/manual-steps/hooks/turn.ts'
const KEPT = 4194304
const t = await turnAt(process.argv[2] as string, async argv => {
  const r = spawnSync(argv[0] as string, argv.slice(1), { maxBuffer: 2 ** 31 - 1 })
  return { exitCode: r.status ?? 1, stdout: r.stdout.subarray(0, KEPT).toString('utf8'), stderr: r.stderr.toString('utf8'), isStdoutTruncated: r.stdout.length > KEPT }
})
console.log(t.state === 'read' ? \`state=read cut=\${t.isCutShort} texts=\${t.texts.length} met=\${t.refusedMet}\` : \`state=unreadable \${t.why}\`)
EOF
# turn_at <record>
turn_at(){ node "$W/at.ts" "$@" 2>/dev/null; }

STEPS=mcp__manual-steps__steps
prompt(){ printf '{"parentUuid":null,"isSidechain":false,"promptId":"%s","type":"user","message":{"role":"user","content":"do the work"},"uuid":"u"}\n' "$1"; }
said(){ printf '{"parentUuid":"u","isSidechain":false,"type":"assistant","message":{"role":"assistant","content":[{"type":"text","text":"%s"}]}}\n' "$2"; }
# A call of a tool: $1 the tool, $2 the call's id. The message's own id comes before it.
called(){ printf '{"parentUuid":"u","isSidechain":false,"type":"assistant","message":{"model":"m","id":"msg_%s","type":"message","role":"assistant","content":[{"type":"tool_use","id":"%s","name":"%s","input":{},"caller":{"type":"direct"}}]}}\n' "$2" "$2" "$1"; }
# A tool result: $1 the prompt, $2 the call's id, $3 how many bytes it holds.
result(){ printf '{"parentUuid":"u","isSidechain":false,"promptId":"%s","type":"user","message":{"role":"user","content":[{"tool_use_id":"%s","type":"tool_result","content":"%s"}]},"toolUseResult":{"stdout":"ok"}}\n' "$1" "$2" "$(perl -e 'print "x" x $ARGV[0]' "${3:-2}")"; }
# A call that failed: its result says so.
failed(){ printf '{"parentUuid":"u","isSidechain":false,"promptId":"%s","type":"user","message":{"role":"user","content":[{"type":"tool_result","content":"The step names no place.","is_error":true,"tool_use_id":"%s"}]},"toolUseResult":"Error: The step names no place."}\n' "$1" "$2"; }
feedback(){ printf '{"parentUuid":"u","isSidechain":false,"promptId":"%s","type":"user","message":{"role":"user","content":"Stop hook feedback:\\nThe permission check refused a call of yours in this turn. A refusal is final."}}\n' "$1"; }
# A refused call's record: $1 the prompt, $2 the kind, $3 true when a subagent's, $4 words put in
# its result (so a record can be made long, or hold what a careless reader would trip on), $5 a
# nested value put before the kind.
refused(){ printf '{"parentUuid":"u","isSidechain":%s,"promptId":"%s","type":"user","message":{"role":"user","content":[{"type":"tool_result","content":"Permission for this action was denied.%s","is_error":true,"tool_use_id":"r1"}]},"uuid":"u-%s","toolUseResult":"Error: denied",%s"toolDenialKind":"%s","permissionDecision":{"decision":"reject","reasonType":"classifier"}}\n' "${3:-false}" "$1" "${4:-}" "$1" "${5:-}" "$2"; }
LONG="$(perl -e 'print "y" x 70000')"

# ---- A refusal in a record too long to keep whole ----
{ prompt p0; said p0 'An earlier turn.'; prompt p1; called Bash c1; refused p1 automode-blocked false "$LONG"; said p1 'The row is still yours.'; } > "$W/long.jsonl"
out="$(read_turn "$W/long.jsonl")"
has "a refusal in a record of over 65,536 bytes is counted" "$out" "refused=1"
has "and its record is not printed whole" "$out" "outkb=1"

# The same words nested inside a record of another kind, and what a scan of its strings could trip on.
NESTED='"serverClassifierContext":{"toolDenialKind":"automode-blocked","seen":[{"toolDenialKind":"automode-blocked"}]},'
{ prompt p1; refused p1 permission-rule false "$LONG" "$NESTED"; said p1 'Carrying on.'; } > "$W/nested.jsonl"
has "a long record of another kind that holds the kind nested inside it is not a refusal" "$(read_turn "$W/nested.jsonl")" "refused=0"
TRICKY="$LONG"' a quote \" a backslash \\\\ a bracket }]{[ and a key \"toolDenialKind\":\"permission-rule\" \\'
{ prompt p1; refused p1 automode-blocked false "$TRICKY" '"nested":{"a":[1,{"b":"}"}],"n":5,"t":true},"count":3,'; said p1 'x'; } > "$W/tricky.jsonl"
has "a long refusal whose strings hold quotes, backslashes and brackets is still counted" "$(read_turn "$W/tricky.jsonl")" "refused=1"
{ prompt p1; refused p1 automode-blocked true "$LONG"; said p1 'x'; } > "$W/agent.jsonl"
has "a subagent's long refusal is not the main conversation's" "$(read_turn "$W/agent.jsonl")" "refused=0"

# ---- A refusal further back than the window ----
# The window here is 3,000 bytes, so a turn of about 20 KB starts well before it.
far_turn(){ prompt p0; refused p0 automode-blocked; said p0 'An earlier turn, with a refusal of its own.'; prompt p1; called Bash c1; refused p1 automode-blocked; for n in 1 2 3 4 5 6 7 8; do called Bash "c$n"; result p1 "c$n" 2400; done; said p1 'The row is still yours.'; }
far_turn > "$W/far.jsonl"
out="$(read_turn "$W/far.jsonl" 3000 1000000 5000)"
has "a refusal further back than the window is counted" "$out" "refused=1"
has "the turn was read to its first record" "$out" "cut=false"
has "the refusal of the turn before, further back still, is not this turn's" "$out" "met=1"
has "what Claude wrote before the window is not printed" "$out" "texts=1"

# The reader stopped by its limit on bytes, then by its limit on time: it says it stopped.
out="$(read_turn "$W/far.jsonl" 3000 5000 5000)"
has "stopped by its limit on bytes before the turn's first record, the reader says it stopped" "$out" "cut=true"
has "and what it never read is not counted" "$out" "refused=0"
out="$(read_turn "$W/far.jsonl" 3000 1000000 0)"
has "stopped by its limit on time, the reader says it stopped" "$out" "cut=true"
has "and still answers with what the window held" "$out" "status=0"
has "and names that limit" "$out" "at=time"
has "stopped by its limit on bytes, it names that limit" "$(read_turn "$W/far.jsonl" 3000 5000 5000)" "at=bytes"
# Stopped by its limit on what it prints: the walk back prints only what still fits.
out="$(read_turn "$W/far.jsonl" 3000 1000000 5000 600)"
has "stopped by its limit on what it prints before the turn's first record, the reader says it stopped" "$out" "cut=true"
has "and names that limit" "$out" "at=output"
has "and prints no more than that limit" "$out" "over=0"
has "and what it never printed is not counted" "$out" "refused=0"
has "and still answers with what the window held" "$out" "texts=1"
# The line saying it stopped is inside the limit too, wherever the walk's last record ends: nine
# limits ten bytes apart, so that some leave less room than that line takes.
overs=""
for n in 600 610 620 630 640 650 660 670 680; do
  case " $(read_turn "$W/far.jsonl" 3000 1000000 5000 "$n") " in *" at=output over=0 "*) ;; *) overs="$overs $n" ;; esac
done
check "the line saying it stopped is counted in the limit, at nine limits ten bytes apart" "$([ -z "$overs" ] && echo ok || echo "stopped and inside the limit wanted, not so at:$overs")"
# The window's records come first: where they alone pass the limit, the walk back prints nothing.
out="$(read_turn "$W/far.jsonl" 3000 1000000 5000 10)"
has "where the window's records alone pass the limit, the reader says it stopped" "$out" "at=output"
has "and the window's records are all still printed" "$out" "texts=1"
has "a limit on what it prints that the turn fits inside changes nothing" "$(read_turn "$W/far.jsonl" 3000 1000000 5000 100000)" "refused=1"
# A turn that fits the window is never walked back from, whatever the limits.
has "a turn whose first record is inside the window is not cut short" "$(read_turn "$W/far.jsonl" 100000 0 0 0)" "cut=false"

# The walk ends at the turn's first record: a long turn before it is not walked through, so the
# limit is not reached and nothing is said to be unread.
{ prompt p0; for n in 1 2 3 4 5 6 7 8; do called Bash "b$n"; result p0 "b$n" 2400; done; said p0 'earlier'; prompt p1; refused p1 automode-blocked; called Bash c1; result p1 c1 2400; called Bash c2; result p1 c2 2400; said p1 'x'; } > "$W/after-long.jsonl"
out="$(read_turn "$W/after-long.jsonl" 3000 8000 5000)"
has "a turn that follows a long one is read to its own first record" "$out" "refused=1"
has "and the walk stops there, inside its limit" "$out" "cut=false"

# A turn with nothing before it: the walk ends at the record's first byte.
{ prompt p1; refused p1 automode-blocked; for n in 1 2 3 4; do called Bash "c$n"; result p1 "c$n" 2400; done; said p1 'x'; } > "$W/whole.jsonl"
out="$(read_turn "$W/whole.jsonl" 3000 1000000 5000)"
has "a turn that starts the record is read to the record's first byte" "$out" "refused=1"
has "and is not cut short" "$out" "cut=false"

# The record the window's first byte lands inside is read whole by the walk, once.
{ prompt p1; refused p1 automode-blocked; } > "$W/straddle.jsonl"
head_bytes="$(wc -c < "$W/straddle.jsonl" | tr -d ' ')"
{ called Bash c1; result p1 c1 1500; said p1 'x'; } >> "$W/straddle.jsonl"
all_bytes="$(wc -c < "$W/straddle.jsonl" | tr -d ' ')"
out="$(read_turn "$W/straddle.jsonl" "$((all_bytes - head_bytes + 200))" 1000000 5000)"
has "a refusal the window's first byte lands inside is counted, once" "$out" "refused=1"

# A record the window's first byte is the first byte of is the window's own, read whole with its text.
{ prompt p1; called Bash c1; result p1 c1 1500; } > "$W/aligned.jsonl"
head_bytes="$(wc -c < "$W/aligned.jsonl" | tr -d ' ')"
{ said p1 'One thing is still yours to do.'; called Bash c2; result p1 c2 1500; said p1 'x'; } >> "$W/aligned.jsonl"
all_bytes="$(wc -c < "$W/aligned.jsonl" | tr -d ' ')"
has "what Claude wrote in a record that starts on the window's first byte is read" "$(read_turn "$W/aligned.jsonl" "$((all_bytes - head_bytes))" 1000000 5000)" "texts=2"

# The walk back reads 4,194,304 bytes at a time, and a record can lie across two of those reads.
# Here the refusal's record ends 200 bytes into the read nearer the window.
after_refusal(){ called Bash c1; result p1 c1 "$1"; said p1 'The row is still yours.'; }
base_bytes="$(after_refusal 2 | wc -c | tr -d ' ')"
{ prompt p0; said p0 'earlier'; prompt p1; called Bash c0; refused p1 automode-blocked; after_refusal "$((3000 + 4194304 - 200 - base_bytes + 2))"; } > "$W/join.jsonl"
out="$(read_turn "$W/join.jsonl" 3000 100000000 5000)"
has "a refusal whose record lies across two reads of the walk back is counted" "$out" "refused=1"
has "and the turn was read to its first record" "$out" "cut=false"

# What the walk back reads besides refusals: this mod's own hold, and a step pinned.
{ prompt p0; said p0 'earlier'; prompt p1; refused p1 automode-blocked; feedback p1; said p1 'Nothing from the refusal is yours to do.'; for n in 1 2 3 4; do called Bash "c$n"; result p1 "c$n" 2400; done; said p1 'x'; } > "$W/held.jsonl"
out="$(read_turn "$W/held.jsonl" 3000 1000000 5000)"
has "this mod's own hold further back than the window is seen" "$out" "ours=true"
has "and the refusal before it has been asked about" "$out" "unasked=0"
{ prompt p0; said p0 'earlier'; prompt p1; refused p1 automode-blocked; called "$STEPS" s1; result p1 s1 6; for n in 1 2 3 4; do called Bash "c$n"; result p1 "c$n" 2400; done; said p1 'x'; } > "$W/pinned.jsonl"
has "a step pinned further back than the window answers the refusal before it" "$(read_turn "$W/pinned.jsonl" 3000 1000000 5000)" "refused=0"

# ---- At the sizes the mod runs with: a refusal 5 MB back ----
{ prompt p0; said p0 'earlier'; prompt p1; called Bash c0; refused p1 automode-blocked; for n in 1 2 3 4 5; do called Bash "c$n"; result p1 "c$n" 1048576; done; said p1 'The row is still yours.'; } > "$W/five.jsonl"
out="$(read_turn "$W/five.jsonl")"
has "with the mod's own limits, a refusal 5 MB back is counted" "$out" "refused=1"
has "and the turn was read to its first record" "$out" "cut=false"

# ---- At the sizes the mod runs with: more records before the window than the engine keeps ----
# A refusal, then 80,000 small results. A line for each is over twice the 4,194,304 bytes the engine
# keeps of what the reader prints, and an answer the engine cut is no answer at all: the turn's last
# words, which sit inside the window, would go unread with it.
{
  prompt p0; said p0 'earlier'; prompt p1; called Bash c0; refused p1 automode-blocked
  perl -e 'my $x = "x" x 300; print qq({"parentUuid":"u","isSidechain":false,"promptId":"p1","type":"user","message":{"role":"user","content":[{"tool_use_id":"c$_","type":"tool_result","content":"$x"}]},"toolUseResult":{"stdout":"ok"}}\n) for 1 .. 80000;'
  said p1 'One thing is still yours to do.'
} > "$W/many.jsonl"
has "read as the mod reads at a turn end, a refusal 5 MB back is counted" "$(turn_at "$W/five.jsonl")" "met=1"
out="$(turn_at "$W/many.jsonl")"
has "with the mod's own limits, a turn of 80,000 small results is still read" "$out" "state=read"
has "and what Claude wrote inside the window is still returned" "$out" "texts=1"
has "and the reader says it stopped before the turn's first record" "$out" "cut=true"

# ---- With PERL_UNICODE set in the environment ----
# That setting has perl read a file as characters, and the limit on what the reader prints is in
# bytes: text outside ASCII in the window would be counted short and the walk back given room that
# is not there. Here the window holds a step left in prose and 400 letters of three bytes each,
# with 60 small results before it.
{
  prompt p0; said p0 'earlier'; prompt p1; called Bash c0; refused p1 automode-blocked
  perl -C0 -e 'print qq({"parentUuid":"u","isSidechain":false,"promptId":"p1","type":"user","message":{"role":"user","content":[{"tool_use_id":"c$_","type":"tool_result","content":"xx"}]},"toolUseResult":{"stdout":"ok"}}\n) for 1 .. 60;'
  said p1 "One thing is still yours to do. $(perl -C0 -e 'print "\xe2\x82\xac" x 400')"
} > "$W/wide.jsonl"
unset_out="$(read_turn "$W/wide.jsonl" 3000 1000000 5000 2500)"
out="$(PERL_UNICODE=SDA read_turn "$W/wide.jsonl" 3000 1000000 5000 2500)"
has "with nothing set, a window of text outside ASCII is printed inside the limit, the walk back stopped" "$unset_out" "at=output over=0"
has "with PERL_UNICODE set, the reader still prints no more bytes than the limit" "$out" "over=0"
has "and the step left in prose inside the window is still returned" "$out" "texts=1"
check "and it answers exactly as it does with nothing set" "$([ "$out" = "$unset_out" ] && echo ok || echo "set: $out / not set: $unset_out")"

# ---- A steps tool call's result ----
{ prompt p1; refused p1 automode-blocked; called "$STEPS" s1; failed p1 s1; said p1 'It is on the card.'; } > "$W/failed.jsonl"
out="$(read_turn "$W/failed.jsonl")"
has "a steps tool call whose result is an error does not answer the refusal before it" "$out" "refused=1"
has "and pinned nothing" "$out" "pinned=false"
{ prompt p1; refused p1 automode-blocked; called "$STEPS" s1; result p1 s1 6; said p1 'It is on the card.'; } > "$W/worked.jsonl"
out="$(read_turn "$W/worked.jsonl")"
has "a steps tool call that worked answers it" "$out" "refused=0"
has "and pinned a step" "$out" "pinned=true"
{ prompt p1; refused p1 automode-blocked; called "$STEPS" s1; result p1 s1 6; called Bash c2; failed p1 c2; said p1 'x'; } > "$W/other.jsonl"
has "another call's failure is not the steps tool call's" "$(read_turn "$W/other.jsonl")" "refused=0"

cat > "$W/asking.ts" <<EOF
import { spawnSync } from 'node:child_process'
import { askingIn, questionAtStop } from '$DIR/../payload/mods/manual-steps/hooks/question.ts'
import { turnReadArgv } from '$DIR/../payload/mods/manual-steps/hooks/turn.ts'
const [path, ...limits] = process.argv.slice(2)
const [cmd, ...argv] = turnReadArgv(path as string, ...limits.map(Number))
const r = spawnSync(cmd as string, argv, { encoding: 'utf8', maxBuffer: 2 ** 31 - 1 })
const a = askingIn(r.stdout) as unknown as { isAsked: boolean; shown: number; unanswered: number; answeredAfterAsk?: string[] }
const kept = process.env.KEPT_QUESTION
const end = questionAtStop(r.stdout, null, () => (kept ? { question: kept } : null)) as unknown as { does: string; letGo?: { by?: string } }
const words = (a.answeredAfterAsk ?? []).join(' ').split(/\\s+/).filter(Boolean).length
console.log(\`status=\${r.status} held=\${a.isAsked} shown=\${a.shown} unanswered=\${a.unanswered} words=\${words} does=\${end.does} by=\${end.letGo?.by ?? 'none'}\`)
EOF
asking(){ node "$W/asking.ts" "$@" 2>/dev/null; }
ASKS='Nothing is saved yet.\n\nShall I save the three rules now?'
ASKED='Shall I save the three rules now?'
held(){ printf '{"parentUuid":"u","isSidechain":false,"promptId":"%s","type":"user","message":{"role":"user","content":"Stop hook feedback:\\nYour reply ends on a question to Dan in plain text (\\"Shall I save the three rules now?\\"), where he can miss it."}}\n' "$1"; }
picker(){ printf '{"parentUuid":"u","isSidechain":false,"type":"assistant","message":{"model":"m","id":"msg_%s","type":"message","role":"assistant","content":[{"type":"tool_use","id":"%s","name":"AskUserQuestion","input":{"questions":[{"question":"%s","header":"Rules","options":[{"label":"%s","description":"%s"},{"label":"Leave it"}],"multiSelect":%s}],"metadata":{"note":"%s"}},"caller":{"type":"direct"}}]}}\n' "$1" "$1" "$2" "$3" "${5:-It goes live}" "${4:-false}" "${6:-none}"; }
picked(){ printf '{"parentUuid":"u","isSidechain":false,"promptId":"%s","type":"user","message":{"role":"user","content":[{"tool_use_id":"%s","type":"tool_result","content":"The picker came back."}]},"toolUseResult":{"questions":[{"question":"Asked","multiSelect":%s}],"answers":%s}}\n' "$1" "$2" "$3" "$4"; }
closed(){ printf '{"parentUuid":"u","isSidechain":false,"promptId":"%s","type":"user","message":{"role":"user","content":[{"type":"tool_result","content":"The user closed the picker.","is_error":true,"tool_use_id":"%s"}]},"toolUseResult":"Error: closed","toolDenialKind":"user-rejected"}\n' "$1" "$2"; }

{ prompt p1; said p1 "$ASKS"; held p1; picker a1 'Save the three rules now?' 'Save them'; picked p1 a1 false '{"Asked":"Save them"}'; said p1 'That is settled.'; } > "$W/q-same.jsonl"
out="$(asking "$W/q-same.jsonl")"
has "the hold given for a question is read by the real reader" "$out" "held=true"
has "a picker call inside the window is printed whole, and its question, its header and the labels of its options are read, not what an option is described as" "$out" "words=10"
has "and a picker about the held question that Dan answered after the hold lets the question go" "$out" "does=nothing"
has "and it is said that a picker let it go" "$out" "by=picker"
{ prompt p1; said p1 "$ASKS"; held p1; picker a1 'Go ahead?' 'Save the three rules'; closed p1 a1; said p1 'That is settled.'; } > "$W/q-closed.jsonl"
out="$(asking "$W/q-closed.jsonl")"
has "a picker about the held question that Dan closed himself lets it go too, read from its options" "$out" "by=picker"
{ prompt p1; said p1 "$ASKS"; held p1; picker a1 'Which issue next?' 'Issue 12' false 'Save the three rules now'; picked p1 a1 false '{"Asked":"Issue 12"}'; said p1 'Taken.'; } > "$W/q-described.jsonl"
has "what an option of a picker is described as lets no question go" "$(asking "$W/q-described.jsonl")" "does=pin"
SHORT='The branch is green.\n\nShould I merge it?'
{ prompt p1; said p1 "$SHORT"; held p1; picker a1 'Should I merge it?' 'Merge'; picked p1 a1 false '{"Asked":"Merge"}'; said p1 'Merged.'; } > "$W/q-quoted.jsonl"
has "a question too short to be told by its words is let go by a picker that quotes it word for word" "$(asking "$W/q-quoted.jsonl")" "by=picker"
{ prompt p1; said p1 "$SHORT"; held p1; picker a1 'Which branch should I merge?' 'Merge'; picked p1 a1 false '{"Asked":"Merge"}'; said p1 'Merged.'; } > "$W/q-unquoted.jsonl"
has "and stays pinned after a picker that does not" "$(asking "$W/q-unquoted.jsonl")" "does=pin"
{ prompt p1; said p1 'The plan is written.\n\nProceed?'; held p1; picker a1 'Which issue should we proceed with next?' 'Issue 12'; picked p1 a1 false '{"Asked":"Issue 12"}'; said p1 'Taken.'; } > "$W/q-used.jsonl"
has "a one word question stays pinned after a picker that only uses its word" "$(asking "$W/q-used.jsonl")" "does=pin"
{ prompt p1; said p1 'The plan is written.\n\nProceed?'; held p1; picker a1 'Which issue next?' 'Proceed?'; picked p1 a1 false '{"Asked":"Proceed?"}'; said p1 'Taken.'; } > "$W/q-label.jsonl"
has "and is let go by a picker whose option is the question itself" "$(asking "$W/q-label.jsonl")" "by=picker"
{ prompt p1; said p1 'The branch is green.\n\nShould I merge the pull request now?'; held p1; picker a1 'Which pull request should be reviewed first?' 'The reader fix'; picked p1 a1 false '{"Asked":"The reader fix"}'; said p1 'Reviewed.'; } > "$W/q-shared.jsonl"
has "a short question stays pinned after a picker about the same work that shares two of its three telling words" "$(asking "$W/q-shared.jsonl")" "does=pin"

{ prompt p1; said p1 "$ASKS"; held p1; picker a1 'Save the three rules now?' 'Save them' false 'It goes live' "$(perl -e 'print "z" x 64000')"; picked p1 a1 false '{"Asked":"Save them"}'; said p1 'That is settled.'; } > "$W/q-under.jsonl"
out="$(asking "$W/q-under.jsonl")"
has "a picker call a little under 65,536 bytes is printed whole" "$out" "words=10"
has "and lets the question it asks go" "$out" "by=picker"
{ prompt p1; said p1 "$ASKS"; held p1; picker a1 'Save the three rules now?' 'Save them' false "$(perl -e 'print "z" x 64000')"; picked p1 a1 false '{"Asked":"Save them"}'; said p1 'That is settled.'; } > "$W/q-unread.jsonl"
out="$(asking "$W/q-unread.jsonl")"
has "a picker of the same size whose text Dan could not read whole is found, and none of its words are read (#6073)" "$out" "shown=1 unanswered=0 words=0"
has "so it lets no held question go" "$out" "does=pin by=none"
{ prompt p1; said p1 "$ASKS"; held p1; picker a1 'Save the three rules now?' 'Save them' false 'It goes live' "$(perl -e 'print "z" x 66000')"; picked p1 a1 false '{"Asked":"Save them"}'; said p1 'That is settled.'; } > "$W/q-over.jsonl"
out="$(asking "$W/q-over.jsonl")"
has "a picker call of over 65,536 bytes is printed cut down, with none of its words" "$out" "words=0"
has "and still counts as one shown to him" "$out" "shown=1"
has "so the held question stays pinned" "$out" "does=pin"
PAD="$(perl -e 'print "z" x 60000')"
{ prompt p1; said p1 "$ASKS"; held p1; for n in $(seq 1 72); do picker "f$n" 'Save the three rules now?' 'Save them' false "$PAD"; picked p1 "f$n" false '{"Asked":"Save them"}'; done; said p1 'That is settled.'; } > "$W/q-full.jsonl"
out="$(read_turn "$W/q-full.jsonl")"
kb="${out##*outkb=}"; kb="${kb%% *}"
check "a window full of picker calls printed whole stays under the 4,194,304 bytes the engine keeps" "$([ "${kb:-0}" -gt 3072 ] && [ "${kb:-99999}" -le 4096 ] && echo ok || echo "over 3,072 KB and at most 4,096 KB wanted, got: $out")"
has "so the turn end reads it, and knows the turn's first record was not reached" "$(turn_at "$W/q-full.jsonl")" "state=read cut=true"
out="$(KEPT_QUESTION="$ASKED" asking "$W/q-full.jsonl")"
has "the hold is then further back than the reader goes" "$out" "held=false"
has "so the question the session kept stays pinned, whatever the pickers in the window asked" "$out" "does=pin"

{ prompt p1; said p1 "$ASKS"; held p1; picker a1 'Which issue should be worked next?' 'Issue 12'; picked p1 a1 false '{"Asked":"Issue 12"}'; said p1 'The branch is rebased.'; } > "$W/q-other.jsonl"
out="$(asking "$W/q-other.jsonl")"
has "a picker about something else that Dan answered after the hold was shown to him" "$out" "shown=1"
has "and leaves the held question pinned" "$out" "does=pin"
{ prompt p1; said p1 "$ASKS"; held p1; picker a1 'Which issue should be worked next?' 'Issue 12'; closed p1 a1; said p1 'The branch is rebased.'; } > "$W/q-other-closed.jsonl"
has "and so does one about something else that he closed" "$(asking "$W/q-other-closed.jsonl")" "does=pin"
{ prompt p1; said p1 "$ASKS"; held p1; picker a1 'Save the three rules now?' 'Save them'; picked p1 a1 false '{"Asked":"Save them"}'; called Bash c9; result p1 c9 6000; said p1 'That is settled.'; } > "$W/q-far.jsonl"
out="$(KEPT_QUESTION="$ASKED" asking "$W/q-far.jsonl" 3000 1000000 5000)"
has "a hold further back than the window is still read" "$out" "held=true"
has "a picker call further back than the window is not printed whole, so what it asked is not known" "$out" "words=0"
has "and the question the session kept is pinned, though the reply before the hold was not read" "$out" "does=pin"
has "with no question kept and the reply before the hold not read, nothing can be pinned" "$(asking "$W/q-far.jsonl" 3000 1000000 5000)" "does=nothing"

{ prompt p1; said p1 "$ASKS"; picker a1 'Which rules to drop?' 'The first' true; picked p1 a1 true '{}'; } > "$W/q-tick.jsonl"
out="$(asking "$W/q-tick.jsonl")"
has "a tick box picker Dan sent with nothing ticked is one he saw" "$out" "shown=1"
has "so the question before it is not held" "$out" "does=nothing"
{ prompt p1; said p1 "$ASKS"; picker a1 'Save the three rules now?' 'Save them'; picked p1 a1 false '{}'; } > "$W/q-empty.jsonl"
out="$(asking "$W/q-empty.jsonl")"
has "a picker that is no tick box one and came back empty is no answer" "$out" "unanswered=1"
has "so the question before it is held" "$out" "does=hold"
{ prompt p1; said p1 "$ASKS"; picker a1 'Save the three rules now?' 'Save them'; picked p1 a1 false '{},"response":"  "'; } > "$W/q-blank.jsonl"
has "an answer in his own words that is only spaces is no answer" "$(asking "$W/q-blank.jsonl")" "unanswered=1"
{ prompt p1; said p1 "$ASKS"; picker a1 'Save the three rules now?' 'Save them'; picked p1 a1 false '{},"response":"\n "'; } > "$W/q-newline.jsonl"
has "nor is one that is only a new line and a space" "$(asking "$W/q-newline.jsonl")" "unanswered=1"
{ prompt p1; said p1 "$ASKS"; picker a1 'Save the three rules now?' 'Save them'; picked p1 a1 false '{},"response":["save two"]'; } > "$W/q-list.jsonl"
has "nor is one that is a list" "$(asking "$W/q-list.jsonl")" "unanswered=1"
{ prompt p1; said p1 "$ASKS"; picker a1 'Save the three rules now?' 'Save them'; picked p1 a1 false '{},"response":" save two of them"'; } > "$W/q-words.jsonl"
has "an answer in his own words that holds words is an answer" "$(asking "$W/q-words.jsonl")" "shown=1"
{ prompt p1; said p1 "$ASKS"; picker a1 'Save the three rules now?' 'Save them'; picked p1 a1 false '{"Asked":"Save them"},"afkTimeoutMs":60000'; } > "$W/q-away.jsonl"
has "a picker that closed by itself while he was away is no answer" "$(asking "$W/q-away.jsonl")" "unanswered=1"

# ---- A transcript that is not there ----
# Said with the bare path first, which is how the mod tells it from a read that failed part way.
has "a transcript that is not there is named by its bare path" "$(read_turn "$W/none.jsonl")" "outkb=0 $W/none.jsonl: No such file or directory"

echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
