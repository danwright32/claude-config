#!/usr/bin/env bash
# Tests for time-push-gates.sh, which times every gate a `git push` waits on (claude-config#523).
#
# Four hooks declare timeouts of 30, 120, 180 and 300 seconds, which the settings SET and are not
# measurements of anything, and only one gate had ever been timed, so the real cost of pushing was
# a sum of guesses. A gate's own guards are an untimed
# pipeline (L300), and a declared timeout is evidence of what somebody feared, not of what it costs.
set -uo pipefail

# Its own wall clock, and whatever it starts stopped with it however it ends (claude-config#465).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../payload/hooks/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

# Every wait on a condition gives up at the one ceiling only a hang reaches (lib/hang-wait.sh,
# claude-config#1679), the two below included (claude-config#2179).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../payload/hooks/lib/hang-wait.sh" || {
  echo "FAIL: $(basename "$0"): lib/hang-wait.sh is missing, so this suite's waits have no ceiling."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HANG_LIB="$DIR/../payload/hooks/lib/hang-wait.sh"
T="$DIR/time-push-gates.sh"
pass=0; fail=0
check(){ if [[ "$2" == "ok" ]]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: $1 ($2)"; fi; }

TMPROOT="$(mktemp -d "${TMPDIR:-/tmp}/claude-config-time-gates.XXXXXXXX")" || TMPROOT=""
case "${TMPROOT%/}" in
  ''|/|"${HOME%/}") echo "test-time-push-gates: refusing to run: throwaway directory came back as '$TMPROOT'." >&2; exit 2 ;;
esac
trap 'rm -rf "$TMPROOT"' EXIT

# A fixture config: two quick gates, one that overruns its declared timeout, and one that is not
# run for Bash at all. Every hook is a stub, so this suite pays no real gate's cost (L143).
HOME_DIR="$TMPROOT/home"
mkdir -p "$HOME_DIR/hooks"
mk(){ printf '#!/usr/bin/env bash\ncat >/dev/null\n%s\n' "$2" > "$HOME_DIR/hooks/$1"; chmod +x "$HOME_DIR/hooks/$1"; }
mk quick.sh 'exit 0'
mk speaks.sh 'echo "a line"; exit 0'
mk slow.sh 'sleep 30; exit 0'
mk untimed.sh 'exit 0'   # no declared timeout: bash read drops a leading empty field on a tab
mk writes.sh 'exit 0'
cat > "$HOME_DIR/settings.json" <<'JSON'
{
  "hooks": {
    "PreToolUse": [
      {
        "matcher": "Bash",
        "hooks": [
          { "type": "command", "command": "__CLAUDE_HOME__/hooks/quick.sh", "timeout": 30 },
          { "type": "command", "command": "__CLAUDE_HOME__/hooks/speaks.sh", "timeout": 60 },
          { "type": "command", "command": "__CLAUDE_HOME__/hooks/slow.sh", "timeout": 1 },
          { "type": "command", "command": "__CLAUDE_HOME__/hooks/untimed.sh" }
        ]
      },
      {
        "matcher": "Write",
        "hooks": [ { "type": "command", "command": "__CLAUDE_HOME__/hooks/writes.sh" } ]
      }
    ]
  }
}
JSON

out="$(GATE_TIMING_HOME="$HOME_DIR" bash "$T" --repo "$TMPROOT" 2>&1)"; rc=$?
[ "$rc" -eq 0 ] && check "it runs and reports" ok || check "it runs and reports" "rc=$rc out=$out"
# untimed.sh is in this list deliberately: a gate declaring no timeout was dropped from the table
# entirely, because a tab is IFS whitespace and bash's read collapses the leading empty field, so
# the real rtk-rewrite.sh was never timed and nothing said so (L98).
for want in quick.sh speaks.sh slow.sh untimed.sh; do
  case "$out" in *"$want"*) check "it times $want" ok ;; *) check "it times $want" "out=$out" ;; esac
done
case "$out" in
  *writes.sh*) check "a hook that is not run for Bash is left out" "out=$out" ;;
  *) check "a hook that is not run for Bash is left out" ok ;;
esac
# The overrunning gate is KILLED at its declared timeout and said to have been, never reported as a
# duration somebody could mistake for a measurement (L11).
case "$out" in
  *"slow.sh"*"timed out"*|*"slow.sh"*"KILLED"*) check "a gate past its declared timeout is killed and named as such" ok ;;
  *) check "a gate past its declared timeout is killed and named as such" "out=$out" ;;
esac
# Claude Code runs every matching hook in PARALLEL ("All matching hooks run in parallel", the hooks
# reference), so a push waits for the slowest gate, not for their sum, and the table summed them
# while running them one after another (claude-config#1122). The closing line is the wall clock.
case "$out" in
  *"WALL CLOCK"*) check "it reports the wall clock a push waits, not a sum" ok ;;
  *) check "it reports the wall clock a push waits, not a sum" "out=$out" ;;
esac
_wall_s="$(printf '%s\n' "$out" | awk '/WALL CLOCK/ { print $1 + 0 }')"
_max_s="$(printf '%s\n' "$out" | awk '/[.]sh/ && $1 + 0 > m { m = $1 + 0 } END { print m + 0 }')"
awk -v w="${_wall_s:-0}" -v m="${_max_s:-0}" 'BEGIN { exit !(w >= m && w > 0) }' \
  && check "the wall clock is no shorter than the slowest gate" ok \
  || check "the wall clock is no shorter than the slowest gate" "wall=$_wall_s slowest=$_max_s out=$out"

# And it RUNS them in parallel, as Claude Code does, or the times it reports are of a push nobody
# makes: gates compete for the machine when they run together. Two fixture gates each wait for the
# other to have started, a rendezvous, so run one after another the first can only be killed at its
# declared bound, and run together both pass at once. Waited on as a condition, never a sleep (L290).
# Both the wait and the declared bound are the one hang ceiling (lib/hang-wait.sh), because each is
# a judgement of how soon a busy Mac starts the second gate, and nothing else (claude-config#2179):
# the bound was 3 seconds, a loaded Mac can start one python3 runner that much after the other, and
# a partner staged to start 5 seconds late failed it with nothing broken (2026-11-05). Run one
# after another, the first gate still waits out the ceiling and is killed, so a tool that serialises
# them still fails here.
PAR_HOME="$TMPROOT/par-home"; mkdir -p "$PAR_HOME/hooks" "$TMPROOT/rv"
mkpar(){ printf '#!/usr/bin/env bash\ncat >/dev/null\ntouch "%s/%s"\n. "%s" || exit 1\nhang_wait %s 0.05\n' \
  "$TMPROOT/rv" "$2" "$HANG_LIB" "'[ -e \"$TMPROOT/rv/$3\" ]'" > "$PAR_HOME/hooks/$1"; chmod +x "$PAR_HOME/hooks/$1"; }
mkpar ping.sh ping pong
mkpar pong.sh pong ping
cat > "$PAR_HOME/settings.json" <<JSON
{ "hooks": { "PreToolUse": [ { "matcher": "Bash", "hooks": [
  { "type": "command", "command": "__CLAUDE_HOME__/hooks/ping.sh", "timeout": $HANG_S },
  { "type": "command", "command": "__CLAUDE_HOME__/hooks/pong.sh", "timeout": $HANG_S }
] } ] } }
JSON
par="$(GATE_TIMING_HOME="$PAR_HOME" bash "$T" --repo "$TMPROOT" 2>&1)"
case "$par" in
  *KILLED*) check "the gates run in parallel, as Claude Code runs them" "one was killed waiting for the other: $par" ;;
  *) [ "$(printf '%s\n' "$par" | awk '/(ping|pong)[.]sh/ && $2 == "0"' | grep -c .)" = "2" ] \
       && check "the gates run in parallel, as Claude Code runs them" ok \
       || check "the gates run in parallel, as Claude Code runs them" "out=$par" ;;
esac
# Every duration is a real reading: the fixture's slow gate must be the slowest of the three.
_slow_s="$(printf '%s\n' "$out" | awk '/slow[.]sh/ { print $1 + 0 }')"
_quick_s="$(printf '%s\n' "$out" | awk '/quick[.]sh/ { print $1 + 0 }')"
awk -v a="${_slow_s:-0}" -v b="${_quick_s:-0}" 'BEGIN { exit !(a > b) }' \
  && check "the durations are measured, not printed from the config" ok \
  || check "the durations are measured, not printed from the config" "slow=$_slow_s quick=$_quick_s"

# A known duration is reported as that duration (#1870). Each start and end was taken with a python3
# start and a gate's end was noticed by a 0.2 second poll, so the tool printed tenths of a second
# while measuring to about 0.2 seconds: a 7 ms gate read 0.1 and a 125 ms gate read 0.4, measured
# 2026-10-28, as was everything below. A stub that
# sleeps 50 ms must read within 20 ms of what it really costs, which is its 50 ms plus starting bash
# and sleep. That start is not a constant: at load average 100 the stub cost 75 ms, so a test against
# a bare 50 ms failed a correct tool on a busy machine (L290). So the stub is also timed directly,
# in the same process that starts it, between the tool's readings, and the tool must agree with that
# reference to within 20 ms, and read no less than the 50 ms the stub sleeps. The least of each is
# judged, because a busy machine can only make a reading LONGER (L656). The old tool read 0.3 0.3
# 0.3 here.
#
# Three of each was a fixed sample, and so a judgement of the machine's load (L290): on 2026-11-03,
# at a load average of 150 to 245, the tool read 0.130 0.175 0.159 and the direct timing 0.111 0.123
# 0.093, so the least of three were 37 ms apart with nothing wrong in the tool, and the suite passed
# when run again (claude-config#2179). So pairs are taken until the two least readings agree, three
# at the fewest, and only the hang ceiling (lib/hang-wait.sh) ends the sampling without agreement.
# More readings can only bring each least down towards what the stub really costs, so a tool that
# adds its own 20 ms or more never agrees however long it is sampled, and still fails here, once
# the ceiling passes. SUITE_HANG_SECONDS=0 stops the sampling one pair after the first three.
ACC_HOME="$TMPROOT/acc-home"; mkdir -p "$ACC_HOME/hooks"
printf '#!/usr/bin/env bash\ncat >/dev/null\nsleep 0.05\nexit 0\n' > "$ACC_HOME/hooks/fifty-ms.sh"; chmod +x "$ACC_HOME/hooks/fifty-ms.sh"
cat > "$ACC_HOME/settings.json" <<'JSON'
{ "hooks": { "PreToolUse": [ { "matcher": "Bash", "hooks": [
  { "type": "command", "command": "__CLAUDE_HOME__/hooks/fifty-ms.sh", "timeout": 10 }
] } ] } }
JSON
acc=""; ref=""; acc_pairs=0; acc_unread=0
# One reading by the tool, then one direct timing. A pair where the tool printed no reading ends the
# sampling at once, because more of them cannot change that, and fails below.
acc_pair(){
  local _t
  _t="$(GATE_TIMING_HOME="$ACC_HOME" bash "$T" --repo "$TMPROOT" 2>&1 | awk '/fifty-ms[.]sh/ { print $1 }')"
  [ -n "$_t" ] || acc_unread=1
  acc="$acc $_t"
  ref="$ref $(python3 -c '
import subprocess, sys, time
t = time.monotonic()
subprocess.run(["bash", sys.argv[1]], input=b"{}", stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
print("%.3f" % (time.monotonic() - t))' "$ACC_HOME/hooks/fifty-ms.sh")"
  acc_pairs=$((acc_pairs + 1))
}
acc_least(){ printf '%s\n' "$1" | awk '{ for (i = 1; i <= NF; i++) if (m == "" || $i + 0 < m) m = $i + 0 } END { print (m == "" ? -1 : m) }'; }
acc_agree(){
  [ "$acc_unread" -eq 0 ] && [ "$acc_pairs" -ge 3 ] || return 1
  awk -v t="$(acc_least "$acc")" -v g="$(acc_least "$ref")" \
    'BEGIN { if (t < 0 || g < 0) exit 1; d = t - g; if (d < 0) d = -d; exit !(d <= 0.020 && t >= 0.050) }'
}
acc_more(){ acc_pair; [ "$acc_unread" -eq 1 ] || acc_agree; }
acc_pair; acc_pair; acc_pair
acc_agree || [ "$acc_unread" -eq 1 ] || hang_wait acc_more 0
acc_agree \
  && check "#1870 a gate that sleeps 50 ms is measured to within 20 ms of a direct timing of it" ok \
  || check "#1870 a gate that sleeps 50 ms is measured to within 20 ms of a direct timing of it" \
       "after $acc_pairs pairs, the least the tool read was $(acc_least "$acc") s and the least timed directly was $(acc_least "$ref") s; tool printed no reading in some pair: $acc_unread; first three of each:$(printf '%s\n' "$acc" | awk '{ print " " $1, $2, $3 }') /$(printf '%s\n' "$ref" | awk '{ print " " $1, $2, $3 }')"

# A gate whose runner left no reading (here, a --repo that does not exist, so no gate starts) is
# named as unmeasured and the tool exits non zero, never a row of zeros that reads as free (L98).
nores="$(GATE_TIMING_HOME="$ACC_HOME" bash "$T" --repo "$TMPROOT/no-such-checkout" 2>&1)"; rcn=$?
[ "$rcn" -ne 0 ] && case "$nores" in *"fifty-ms.sh (NOT MEASURED"*) true ;; *) false ;; esac \
  && check "#1870 a gate with no reading is named as unmeasured, and the tool fails" ok \
  || check "#1870 a gate with no reading is named as unmeasured, and the tool fails" "rc=$rcn out=$nores"

# --list names the gates a push waits on, with what each declares, and runs none of them: the one
# reading of the settings both the timing and the README's count come from (claude-config#1066).
mk marks.sh 'touch "$(dirname "$0")/../ran"'
python3 - "$HOME_DIR/settings.json" <<'PY'
import json, sys
p = sys.argv[1]; d = json.load(open(p))
d["hooks"]["PreToolUse"][0]["hooks"].append({"type": "command", "command": "__CLAUDE_HOME__/hooks/marks.sh", "timeout": 5})
json.dump(d, open(p, "w"))
PY
rm -f "$HOME_DIR/ran"
listed="$(GATE_TIMING_HOME="$HOME_DIR" bash "$T" --list 2>&1)"; rc=$?
[ "$rc" -eq 0 ] && check "--list runs" ok || check "--list runs" "rc=$rc out=$listed"
[ "$(printf '%s\n' "$listed" | awk -F '\t' '{ print $2 }' | tr '\n' ' ')" = "quick.sh speaks.sh slow.sh untimed.sh marks.sh " ] \
  && check "--list names every Bash gate in order, and nothing else" ok \
  || check "--list names every Bash gate in order, and nothing else" "out=$listed"
[ "$(printf '%s\n' "$listed" | awk -F '\t' '{ print $1 }' | tr '\n' ' ')" = "30 60 1 - 5 " ] \
  && check "--list gives each gate's declared timeout" ok || check "--list gives each gate's declared timeout" "out=$listed"
[ ! -e "$HOME_DIR/ran" ] && check "--list runs no gate" ok || check "--list runs no gate" "marks.sh ran"

# The README's count of the hooks a push waits on, derived from the settings the payload installs
# (claude-config#1066). The count was written by hand, "Seventeen" and then "Eighteen", and went on
# being believed while hooks were added beside it (L244), so the next hook added fails this suite
# until the sentence says how many there are now.
REPO_ROOT="$(cd "$DIR/.." && pwd)"
# Both files read below are the repository's own, as it lists them: one it does not carry would be
# read here and ship nowhere.
# Asking through lib/repo-files.sh is also what makes scanners-before-push.sh run this suite before
# a push: that gate picks a suite by a line of its code listing the repository's files, so taking
# this check out takes the suite out of the gate, and a README count gone stale is found by CI alone
# (claude-config#5161, timed then at 2.5 to 2.7 seconds alone, 7 runs at load 10 to 16 on 2026-12-15).
if own_files="$(bash "$REPO_ROOT/payload/hooks/lib/repo-files.sh" "$REPO_ROOT" '*.md' 'payload/*.json' 2>&1)" \
   && grep -q -x -F 'README.md' <<< "$own_files" && grep -q -x -F 'payload/settings.hooks.json' <<< "$own_files"; then
  check "the repository lists README.md and payload/settings.hooks.json as its own files" ok
else
  check "the repository lists README.md and payload/settings.hooks.json as its own files" "lib/repo-files.sh said: $(sed -n '1,3p' <<< "${own_files:-nothing}")"
fi
REAL_HOME="$TMPROOT/real-home"; mkdir -p "$REAL_HOME"
cp "$REPO_ROOT/payload/settings.hooks.json" "$REAL_HOME/settings.json"
real="$(GATE_TIMING_HOME="$REAL_HOME" bash "$T" --list --command "git push" 2>&1)"; rc=$?
n="$(printf '%s\n' "$real" | grep -c .)"
[ "$rc" -eq 0 ] && [ "$n" -gt 0 ] && check "the payload's push gates are listed" ok \
  || check "the payload's push gates are listed" "rc=$rc out=$real"
lo="$(printf '%s\n' "$real" | awk -F '\t' '$1 ~ /^[0-9]+$/ && (m == "" || $1 + 0 < m) { m = $1 + 0 } END { print m }')"
hi="$(printf '%s\n' "$real" | awk -F '\t' '$1 ~ /^[0-9]+$/ && $1 + 0 > m { m = $1 + 0 } END { print m }')"
word="$(python3 -c '
import sys
n = int(sys.argv[1])
ones = "zero one two three four five six seven eight nine ten eleven twelve thirteen fourteen fifteen sixteen seventeen eighteen nineteen".split()
tens = "_ _ twenty thirty forty fifty sixty seventy eighty ninety".split()
w = ones[n] if n < 20 else tens[n // 10] + ("" if n % 10 == 0 else "-" + ones[n % 10])
print(w[0].upper() + w[1:])' "$n")"
want="$word PreToolUse hooks fire on a \`git push\` here, declaring timeouts of $lo to $hi seconds"
if grep -qF "$want" "$REPO_ROOT/README.md"; then check "the README counts the hooks a push waits on" ok
else check "the README counts the hooks a push waits on" "wanted the README to say: $want. It says: $(grep -o '[A-Z][a-z-]* PreToolUse hooks fire on a .git push. here, declaring timeouts of [0-9]* to [0-9]* seconds' "$REPO_ROOT/README.md")"; fi

# And the README's table of what each gate costs, checked against the same list both ways
# (claude-config#1870). The count above was right while the table under it had no row for
# no-verify-gate.sh or no-session-link-in-comments.sh, because nothing compared the table's rows
# with the settings, so a gate added beside the table went unnoticed (L96). Every gate a push
# waits on must have a row, and every row must name a gate a push waits on, so a row left behind
# by a removed gate fails too.
table_diff="$(printf '%s\n' "$real" | python3 -c '
import re, sys
readme = open(sys.argv[1]).read()
gates = [l.split("\t", 1)[1] for l in sys.stdin.read().splitlines() if "\t" in l]
m = re.search(r"^### What a push actually waits on\n(.*?)(?=^### )", readme, re.S | re.M)
if not m:
    print("the README has no \"What a push actually waits on\" section"); sys.exit(0)
# The table is HTML since #2131 wrapped its long lines, each row a <tr><td> whose first cell, the
# markdown between it and the first </td>, names the gate. A row whose first cell never closes is
# reported rather than read into the next row, which would hide that row from the comparison.
head = "<tr><th>Gate</th>"
section = m.group(1)
start = section.find(head)
end = section.find("</table>", start)
if start < 0 or end < 0:
    print("the section has no table headed \"%s\" that closes with </table>" % head); sys.exit(0)
rows = []
for piece in section[start:end].split("<tr>")[2:]:
    cell = piece[len("<td>"):piece.find("</td>")] if piece.startswith("<td>") and "</td>" in piece else None
    if cell is None:
        rows.append("(a row that is not <tr><td>...</td>: %s)" % " ".join(piece.split())[:80]); continue
    name = re.search(r"`([^`]+[.]sh)`", cell)
    rows.append(name.group(1) if name else "(a row naming no gate: %s)" % " ".join(cell.split()))
if not rows:
    print("the table headed \"%s\" has no rows" % head); sys.exit(0)
out = []
missing = [g for g in gates if g not in rows]
extra = [r for r in rows if r not in gates]
twice = sorted({r for r in rows if rows.count(r) > 1})
if missing: out.append("no row for: " + ", ".join(missing))
if extra: out.append("a row for what no push waits on: " + ", ".join(extra))
if twice: out.append("more than one row for: " + ", ".join(twice))
print("; ".join(out) if out else "TABLE-OK")' "$REPO_ROOT/README.md" 2>&1)"
# Passes only on the reader's own word that it compared and found nothing: a reader that crashed, or
# a python3 that could not start, prints no difference either, and must not read as agreement (L98).
[ "$table_diff" = "TABLE-OK" ] && [ -n "$real" ] \
  && check "#1870 the README's cost table has one row for each gate a push waits on, and no other" ok \
  || check "#1870 the README's cost table has one row for each gate a push waits on, and no other" "$table_diff"

# --json was parsed and documented while nothing read it, so asking for JSON printed the table and
# exited 0, an answer in the wrong shape that reads as the right one (claude-config#1122). Nothing
# consumes JSON from this tool, so the flag is gone: asking for it is refused by name.
outj="$(GATE_TIMING_HOME="$HOME_DIR" bash "$T" --repo "$TMPROOT" --json 2>&1)"; rcj=$?
[ "$rcj" -eq 2 ] && case "$outj" in *'"--json" is not an argument'*) true ;; *) false ;; esac \
  && check "#1122 --json, which nothing ever produced, is refused by name" ok \
  || check "#1122 --json, which nothing ever produced, is refused by name" "rc=$rcj out=${outj:0:300}"
grep -q -- '--json' "$T" \
  && check "#1122 and the tool no longer documents it" "it still mentions --json: $(awk '/--json/ && n++ < 3 { print FNR ": " $0 }' "$T")" \
  || check "#1122 and the tool no longer documents it" ok

# A settings file it cannot read is a refusal, never an empty table that reads as no gates (L98).
out2="$(GATE_TIMING_HOME="$TMPROOT/nowhere" bash "$T" --repo "$TMPROOT" 2>&1)"; rc2=$?
[ "$rc2" -ne 0 ] && case "$out2" in *"could not read"*) true ;; *) false ;; esac \
  && check "a settings file it cannot read is refused by name" ok \
  || check "a settings file it cannot read is refused by name" "rc=$rc2 out=$out2"

echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
