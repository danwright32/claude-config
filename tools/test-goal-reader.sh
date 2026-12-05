#!/usr/bin/env bash
# mod-kit's reader of a session's /goal (the perl payload/mods/mod-kit/hooks/goal.ts runs), run for
# real on transcripts in the shape Claude Code writes (#4381): the reader walks back from the file's
# end, reads only as far as the newest record that decides the goal, and gives the same answer as
# reading the whole file. The mod's own tests hand goalIn the reader's output and never run it.
#
# Every record here is made up, in the goal_status shape goal.ts's header describes. Each case
# prints what the reader read (how many bytes, where it stopped) beside what goalIn makes of the
# whole file, so the reader's answer is checked against a whole file reading of the same file.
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
W="$(mktemp -d "${TMPDIR:-/tmp}/goal-reader.XXXXXX")" || exit 1
trap 'rm -rf "$W"' EXIT
# The cases run goal.ts itself, so a node that cannot run a TypeScript file measures nothing here.
printf 'const n: number = 1\nconsole.log(n)\n' > "$W/probe.ts"
if [ "$(node "$W/probe.ts" 2>/dev/null)" != 1 ]; then
  echo "SUITE-UNMEASURED this node ($(node --version 2>/dev/null)) cannot run a TypeScript file, so the reader could not be run"
  exit 0
fi
MIB=1048576

# Makes a transcript: each argument after the path is one piece, written in order.
#   fill:<bytes>     ordinary records of about 1 KB each, adding that many bytes
#   to:<bytes>       ordinary records until the file holds that many bytes
#   long:<bytes>     one record of that many bytes holding no goal record
#   set:<words>      /goal set with that condition
#   cleared:<words>  the goal ended (sentinel, met true)
#   judged:<words>   a judgement that the condition is not yet met
#   met:<words>      a judgement that cleared the goal as met
#   printed          a line holding the goal mark as text, not a record of Claude Code's own
cat > "$W/make.mjs" <<'EOF'
import { openSync, writeSync, closeSync } from 'node:fs'
const [path, ...pieces] = process.argv.slice(2)
const fd = openSync(path, 'w')
let size = 0
const put = s => { writeSync(fd, s); size += Buffer.byteLength(s) }
const att = a => JSON.stringify({ parentUuid: 'p', isSidechain: false, type: 'attachment', uuid: `u${size}`, timestamp: '2026-12-03T22:50:00.000Z', attachment: { type: 'goal_status', ...a }, sessionId: 's1', version: '2.1.337' }) + '\n'
const filler = n => JSON.stringify({ parentUuid: 'p', isSidechain: false, type: 'assistant', message: { role: 'assistant', content: [{ type: 'text', text: 'x'.repeat(n) }] } }) + '\n'
const fillTo = target => { while (size < target) put(filler(Math.max(1, Math.min(1000, target - size - 120)))) }
for (const p of pieces) {
  const [kind, ...rest] = p.split(':')
  const arg = rest.join(':')
  if (kind === 'fill') fillTo(size + Number(arg))
  else if (kind === 'to') fillTo(Number(arg))
  else if (kind === 'long') put(filler(Number(arg)))
  else if (kind === 'set') put(att({ met: false, sentinel: true, condition: arg }))
  else if (kind === 'cleared') put(att({ met: true, sentinel: true, condition: arg }))
  else if (kind === 'judged') put(att({ met: false, condition: arg, reason: 'Not yet.' }))
  else if (kind === 'met') put(att({ met: true, condition: arg, reason: 'Done.' }))
  else if (kind === 'printed') put('{"type":"user","note":"grep printed "type":"goal_status","met":false,"condition":"forged" here"}\n')
  else throw new Error(`no piece ${p}`)
}
closeSync(fd)
console.log(size)
EOF
make(){ node "$W/make.mjs" "$@"; }

# Runs the mod's own reader on a transcript, through goalAt with a runner that answers as the
# engine's $.process.run does, and prints one word per answer: what goalAt says, what goalIn says of
# the whole file, how many bytes the reader read, where it stopped, and the file's size.
cat > "$W/read.ts" <<EOF
import { spawnSync } from 'node:child_process'
import { readFileSync, statSync } from 'node:fs'
import { GOAL_MARK, goalAt, goalIn } from '$DIR/../payload/mods/mod-kit/hooks/goal.ts'
const path = process.argv[2] as string
const word = (g: { state: string; condition?: string; met?: { condition: string }; why?: string }) =>
  g.state === 'set' ? \`set=\${g.condition}\` : g.state === 'none' ? (g.met ? \`none-met=\${g.met.condition}\` : 'none') : \`unreadable=\${g.why}\`
let out = ''
const g = await goalAt(path, async (argv: string[], timeoutMs?: number) => {
  const r = spawnSync(argv[0] as string, argv.slice(1), { maxBuffer: 2 ** 31 - 1, timeout: timeoutMs })
  out = r.stdout.toString('utf8')
  return { exitCode: r.status ?? 1, stdout: out, stderr: r.stderr.toString('utf8') }
})
let whole = 'missing'
let size = -1
try {
  size = statSync(path).size
  whole = word(goalIn(readFileSync(path, 'utf8').split('\n').filter(l => l.includes(GOAL_MARK)).join('\n')))
} catch {}
const end = out.trim().split('\n').pop() ?? ''
let bytes = 'unknown'
let stop = 'unknown'
try {
  const e = JSON.parse(end) as { goalRead?: { bytes?: number; stop?: string } }
  bytes = String(e.goalRead?.bytes ?? 'unknown')
  stop = String(e.goalRead?.stop ?? 'unknown')
} catch {}
console.log(\`got=\${word(g).replace(/ /g, '_')} whole=\${whole.replace(/ /g, '_')} bytes=\${bytes} stop=\${stop} size=\${size} same=\${word(g) === whole}\`)
EOF
read_goal(){ node "$W/read.ts" "$1" 2>&1 | tail -n 1; }
under(){ local n="${2#*bytes=}"; n="${n%% *}"; case "$n" in ''|*[!0-9]*) check "$1" "no byte count: $2" ;; *) if [ "$n" -lt "$3" ]; then check "$1" ok; else check "$1" "read $n bytes, wanted under $3: $2"; fi ;; esac; }
whole_file(){ local n="${2#*bytes=}"; n="${n%% *}"; local s="${2#*size=}"; s="${s%% *}"; if [ "$n" = "$s" ]; then check "$1" ok; else check "$1" "read $n of $s bytes: $2"; fi; }

# 1. A goal set in the last 1 MB of a 20 MB transcript is read from the end alone (#4381).
make "$W/near.jsonl" "to:$((20 * MIB - 500000))" "set:close milestone 80" "fill:400000" >/dev/null
r="$(read_goal "$W/near.jsonl")"
has "a goal set in the last 1 MB of a 20 MB transcript is read" "$r" "got=set=close_milestone_80"
under "a goal set in the last 1 MB of a 20 MB transcript is read with under 2 MB scanned" "$r" $((2 * MIB))
has "the goal read from the end is the goal the whole file holds" "$r" "same=true"

# 2. The newest goal record decides: an older goal earlier in the file is never returned.
make "$W/newer.jsonl" "set:the old goal" "to:$((20 * MIB - 300000))" "set:the new goal" "judged:the new goal" "fill:200000" >/dev/null
r="$(read_goal "$W/newer.jsonl")"
has "a goal set again near the end is the one read, not the older one" "$r" "got=set=the_new_goal"
under "a goal set again near the end is read without going back to the older one" "$r" $((2 * MIB))
has "the newer goal read from the end is the goal the whole file holds" "$r" "same=true"
make "$W/ended.jsonl" "set:the old goal" "to:$((20 * MIB - 300000))" "cleared:the old goal" "fill:200000" >/dev/null
r="$(read_goal "$W/ended.jsonl")"
has "a goal ended near the end is no goal, though it was set early in the file" "$r" "got=none"
has "a goal ended near the end reads as the whole file does" "$r" "same=true"
make "$W/again.jsonl" "set:the old goal" "met:the old goal" "fill:$((3 * MIB))" "set:the new goal" "fill:$((2 * MIB))" "cleared:the new goal" "fill:10000" >/dev/null
r="$(read_goal "$W/again.jsonl")"
has "a goal met, then a new one set and cleared, is no goal and carries no older met goal" "$r" "got=none"
has "a goal met, then a new one set and cleared, reads as the whole file does" "$r" "same=true"
make "$W/metlast.jsonl" "fill:$((3 * MIB))" "set:close #12" "fill:$((2 * MIB))" "judged:close #12" "met:close #12" "cleared:close #12" "fill:10000" >/dev/null
r="$(read_goal "$W/metlast.jsonl")"
has "a goal met and then cleared still says it was met, however far back it was set" "$r" "got=none-met=close_#12"
has "a goal met and then cleared reads as the whole file does" "$r" "same=true"

# 3. A transcript with no goal record anywhere is no goal, and is read to its first byte to say so.
make "$W/none.jsonl" "to:$((20 * MIB))" >/dev/null
r="$(read_goal "$W/none.jsonl")"
has "a transcript with no goal record is no goal" "$r" "got=none"
has "a transcript with no goal record is read to its first byte" "$r" "stop=start"
whole_file "a transcript with no goal record has every byte counted as read" "$r"

# 4. A record that straddles the reader's chunk boundary, and a record past a line longer than a
# chunk, are read whole; a line holding the mark as text is never taken for a record.
# The record is about 230 bytes, so the boundary 1 MiB before the end falls about 100 bytes into it.
make "$W/edge.jsonl" "fill:$((2 * MIB))" "set:across the edge" "fill:$((MIB - 100))" >/dev/null
r="$(read_goal "$W/edge.jsonl")"
has "a goal record across the reader's chunk boundary is read whole" "$r" "got=set=across_the_edge"
has "a goal record across the reader's chunk boundary is read from the chunk before it" "$r" "bytes=$((2 * MIB))"
make "$W/long.jsonl" "fill:$((2 * MIB))" "set:past a long line" "long:$((3 * MIB))" "fill:5000" >/dev/null
r="$(read_goal "$W/long.jsonl")"
has "a goal record before a line longer than a chunk is read" "$r" "got=set=past_a_long_line"
has "a goal record before a line longer than a chunk reads as the whole file does" "$r" "same=true"
make "$W/printed.jsonl" "set:the real goal" "cleared:the real goal" "fill:$((2 * MIB))" "printed" "fill:5000" >/dev/null
r="$(read_goal "$W/printed.jsonl")"
has "the goal mark printed as text after a cleared goal is never read as a goal set" "$r" "got=none"

# 5. A goal judged more times than the reader keeps is still read as the whole file reads it.
pieces=("set:close #12")
for _ in $(seq 1 60); do pieces+=("met:close #12"); done
make "$W/many.jsonl" "${pieces[@]}" "fill:5000" >/dev/null
r="$(read_goal "$W/many.jsonl")"
has "a goal met in more records than the reader keeps is still no goal, said met" "$r" "got=none-met=close_#12"
has "a goal met in more records than the reader keeps stops at what it keeps" "$r" "stop=cap"

# 6. A transcript that is not there is unreadable, never no goal.
r="$(read_goal "$W/absent.jsonl")"
case "$r" in *got=unreadable=*absent.jsonl*) check "a transcript that is not there is unreadable, naming it" ok ;; *) check "a transcript that is not there is unreadable, naming it" "got: $r" ;; esac

echo "goal reader: $pass passed, $fail failed"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
