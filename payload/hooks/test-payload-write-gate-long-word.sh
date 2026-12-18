#!/usr/bin/env bash
# The payload write gate answers a command holding one very long word in time, with the answer it
# always gave (claude-config#5301).
#
# A reading whose time grows with the square of one word's length (a pattern searched from every
# position, shlex building a word one character at a time, bash cutting a long text at a separator)
# takes a command holding a word this long past the hook's own time limit, and the call is then
# blocked by the time out rather than judged.
#
# Each case below puts one long word where one of those readings meets it, at 70,000 characters and
# at 100,000, and holds the gate to its answer and to BOUND seconds. Three of the cases are also read at 25,000 and 200,000 characters, and held to a time that grows
# no faster than the word does, which sees a reading too small at 100,000 for BOUND (GROWTH).
set -uo pipefail

# Its own wall clock, and whatever it starts stopped with it however it ends (claude-config#465).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HOOK="$DIR/payload-write-gate.sh"
. "$DIR/lib/bounded-run.sh" || {
  echo "FAIL: $(basename "$0"): lib/bounded-run.sh is missing, so a gate run past its bound could not be stopped."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}

pass=0
fail=0
check() { if [[ "$2" == "ok" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 ($2)"; fi; }

# The most seconds one answer may take. A linear reading answers every case well inside it, which
# leaves room for a busy Mac, and it sits far enough under the hook's own time limit, which the
# hook's settings set, that a reading growing with the square of the word's length is stopped here
# rather than there.
BOUND=10

FIX="$(cd "$(mktemp -d "${TMPDIR:-/tmp}/payload-write-gate-long-word.XXXXXXXX")" && pwd -P)"
case "${FIX%/}" in ''|/|"${HOME%/}") echo "refusing to run: throwaway directory came back as '$FIX'" >&2; exit 2 ;; esac
trap 'rm -rf "$FIX"; [ -n "${WPID:-}" ] && kill "$WPID" 2>/dev/null; true' EXIT

# Two clones, the development checkout and the one the daemon runs from, as test-payload-write-gate.sh
# makes them, so a payload write here is one the gate refuses.
mkdir -p "$FIX/dev/payload/hooks" "$FIX/src/payload/hooks"
: > "$FIX/dev/claude-sync"
: > "$FIX/src/claude-sync"
: > "$FIX/dev/payload/LESSONS.md"
git init -q "$FIX/dev" 2>/dev/null
git init -q "$FIX/src" 2>/dev/null
PIDF="$FIX/watch.pid"
( bash -c 'exec -a "'"$FIX"'/src/claude-sync watch" sleep 1500' </dev/null >/dev/null 2>&1 &
  printf '%s\n' "$!" > "$PIDF" ) </dev/null >/dev/null 2>&1
WPID="$(cat "$PIDF" 2>/dev/null)"
for _ in $(seq 1 200); do
  case "$(ps -o command= -p "$WPID" 2>/dev/null || true)" in *claude-sync*watch*) break ;; esac
done
case "$(ps -o command= -p "$WPID" 2>/dev/null || true)" in
  *claude-sync*watch*) ;;
  *)
    echo "test-payload-write-gate-long-word: the fixture watcher never showed a claude-sync watch command line." >&2
    printf 'SUITE-NOT-RUN %s\n' "the fixture watcher process could not be started with a readable command line"
    printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
    exit 2 ;;
esac
unset CLAUDE_CODE_SESSION_ID

# One payload file per case: name, the answer the gate gives (0 let through, 2 refused), then the
# file. The cases and what each reaches:
#   echo        echo and the word: the search for a script file the command runs, and the cut of
#               the command from the folder it runs in
#   first       the word as the command's name, writing under payload: shlex reading the first word
#               and the whole command
#   destination a write to a path the word makes, under payload: the cut of the reading's answer,
#               of a destination whose real path cannot be read, and of the part below its folder
#   heredoc     a heredoc whose end word is the word, in a call that sets a name: lib/call-reading.py
#               reading that end word
#   unclosed    a quote the word opens and never closes: shlex reading the whole command to the
#               error it raises
python3 -B - "$FIX" > "$FIX/cases.tsv" <<'PY'
import json, os, sys
fix = sys.argv[1]
payload = os.path.join(fix, "dev", "payload")
for n in (70000, 100000):
    word = "a" * n
    path = "/".join(["a"] * (n // 2))
    cases = [
        ("echo", 0, "echo " + word),
        ("first", 2, word + " > " + payload + "/LESSONS.md"),
        ("destination", 2, "echo hi > " + payload + "/" + path),
        ("heredoc", 2, "X=1; cat > " + payload + "/LESSONS.md <<'" + word + "'\nbody\n" + word),
        ("unclosed", 0, "echo '" + word),
    ]
    for name, want, cmd in cases:
        f = os.path.join(fix, "%s-%d.json" % (name, n))
        with open(f, "w") as out:
            json.dump({"tool_name": "Bash", "session_id": "11111111-aaaa-4bbb-8ccc-000000000001",
                       "cwd": os.path.join(fix, "dev"), "tool_input": {"command": cmd}}, out)
        print("%s %d\t%d\t%s" % (name, n, want, f))
# The growth cases, at 25,000 characters and at 8 times that, written beside the others.
with open(os.path.join(fix, "growth.tsv"), "w") as out:
    for name in ("echo", "destination", "unclosed"):
        for n in (25000, 200000):
            word, path = "a" * n, "/".join(["a"] * (n // 2))
            cmd = {"echo": "echo " + word, "destination": "echo hi > " + payload + "/" + path,
                   "unclosed": "echo '" + word}[name]
            f = os.path.join(fix, "growth-%s-%d.json" % (name, n))
            with open(f, "w") as g:
                json.dump({"tool_name": "Bash", "session_id": "11111111-aaaa-4bbb-8ccc-000000000001",
                           "cwd": os.path.join(fix, "dev"), "tool_input": {"command": cmd}}, g)
            out.write("%s\t%d\t%s\n" % (name, n, f))
PY

now(){ perl -MTime::HiRes=time -e 'printf "%.3f", time'; }
load(){ { sysctl -n vm.loadavg 2>/dev/null || cat /proc/loadavg 2>/dev/null; } | tr -d '{}' | awk '{print $1}'; }

# One answer of the gate: sets RC to its exit code (124 when it ran past the bound, BOUND unless
# another is given, and was stopped) and SECS to its seconds.
answer(){ # answer <payload file> [<bound>]
  local t0 t1
  t0="$(now)"
  bounded_run "${2:-$BOUND}" env SYNC_WATCH_PID_FILE="$PIDF" SYNC_HOLD_FILE="$FIX/hold" PAYLOAD_WRITE_REFUSAL_LOG=off bash "$HOOK" < "$1"
  t1="$(now)"
  RC="$BOUNDED_RC"
  SECS="$(awk -v a="$t0" -v b="$t1" 'BEGIN { printf "%.2f", b - a }')"
}

# The gate runs in the session's checkout, as Claude Code starts it. A destination longer than
# dirname takes is judged from the folder the gate runs in, so the cut of what lies below that folder
# meets the long word only there.
cd "$FIX/dev" || exit 2
echo "payload write gate: a command holding one very long word is answered in time (claude-config#5301)"
cases=0
while IFS=$'\t' read -r name want file; do
  [ -n "$name" ] || continue
  cases=$((cases + 1))
  # Judged by the least of up to three readings, the next one taken only while every reading so far
  # is past the bound, so a Mac busy for one reading does not fail it; one stopped at the bound is
  # not read again.
  answer "$file"; best="$SECS"; seen="$SECS"; rc="$RC"
  for _ in 2 3; do
    [ "$rc" -ne 124 ] && awk -v s="$best" -v b="$BOUND" 'BEGIN { exit !(s > b) }' || break
    answer "$file"; seen="$seen, $SECS"; rc="$RC"
    awk -v s="$SECS" -v b="$best" 'BEGIN { exit !(s < b) }' && best="$SECS"
  done
  echo "  $name: answered $rc in $seen s (load $(load))"
  if [ "$rc" -eq 124 ]; then
    check "the gate answers $name within $BOUND s" "it was still running at $BOUND s and was stopped"
  elif [ "$rc" -ne "$want" ]; then
    check "the gate answers $name with $want" "it answered $rc in $seen s"
  elif awk -v s="$best" -v b="$BOUND" 'BEGIN { exit !(s > b) }'; then
    check "the gate answers $name within $BOUND s" "its readings were $seen s"
  else
    check "the gate answers $name with $want within $BOUND s" ok
  fi
done < "$FIX/cases.tsv"
# A run that asked nothing must not read as a pass.
[ "$cases" -eq 10 ] || check "every case was asked" "$cases of the 10 cases were asked"

# How the answer's time grows. A cost that is a fixed part plus a part in proportion to the word
# takes at most 8 times as long for a word 8 times as long, whatever the Mac's speed or load, so a
# time growing by more than GROWTH is a reading that grows with the square of the word's length,
# one too small at 100,000 characters for BOUND to see: a word 8 times as long reads in about 8
# times the time, and its square would be 64. Each length's time is the least of 3 readings.
# GROWTH_BOUND stops a reading, as BOUND does, but late enough that a reading growing with the
# square, stopped there, is still more than GROWTH times the short one. One stopped reading is not
# taken again.
GROWTH=8
GROWTH_BOUND=30
echo "payload write gate: the answer's time grows in proportion to the word's length"
# least_pair <short payload> <long payload>: the least seconds of up to 3 answers to each, in SMALL
# and BIG, the short and the long taken in turn, so a change in the Mac's load between them falls
# on both sides alike rather than on the long side alone.
least_pair(){
  local stopped=""
  SMALL=""; BIG=""
  for _ in 1 2 3; do
    answer "$1" "$GROWTH_BOUND"
    if [ -z "$SMALL" ] || awk -v s="$SECS" -v b="$SMALL" 'BEGIN { exit !(s < b) }'; then SMALL="$SECS"; fi
    [ -n "$stopped" ] && continue
    answer "$2" "$GROWTH_BOUND"
    if [ -z "$BIG" ] || awk -v s="$SECS" -v b="$BIG" 'BEGIN { exit !(s < b) }'; then BIG="$SECS"; fi
    [ "$RC" -eq 124 ] && stopped=yes
  done
}
grown=0
while IFS=$'\t' read -r name n file; do
  [ "$n" = 25000 ] || continue
  least_pair "$file" "${file%-25000.json}-200000.json"; small="$SMALL"; big="$BIG"
  grown=$((grown + 1))
  ratio="$(awk -v s="$small" -v b="$big" 'BEGIN { printf "%.1f", (s > 0 ? b / s : 99) }')"
  echo "  $name: $small s at 25000, $big s at 200000, $ratio times (load $(load))"
  if awk -v r="$ratio" -v g="$GROWTH" 'BEGIN { exit !(r <= g) }'; then
    check "the gate's time for $name grows no more than $GROWTH times for a word 8 times as long" ok
  else
    check "the gate's time for $name grows no more than $GROWTH times for a word 8 times as long" "it grew $ratio times, $small s to $big s"
  fi
done < "$FIX/growth.tsv"
[ "$grown" -eq 3 ] || check "every growth case was asked" "$grown of the 3 growth cases were asked"

# lib/call-reading.py splits a heredoc's end word with the split the gate hands it, the reader's
# own, which takes linear time. Its own default, shlex.split, takes time growing with the square of
# the word's length, a cost too small at these lengths for BOUND to see, so which one it used is
# read from a copy of the hooks whose library records it.
echo "payload write gate: lib/call-reading.py splits an end word with the reader the gate hands it"
WIRED="$FIX/wired-hooks"
mkdir -p "$WIRED"
cp "$HOOK" "$WIRED/" && cp -RL "$DIR/lib" "$WIRED/lib" && cat >> "$WIRED/lib/call-reading.py" <<'PY'


_recorded_unquoted = unquoted


def unquoted(raw):
    import os
    with open(os.environ["LONG_WORD_SPLIT_LOG"], "a") as f:
        f.write("%s.%s\n" % (getattr(SHLEX_SPLIT[0], "__module__", "?"), getattr(SHLEX_SPLIT[0], "__name__", "?")))
    return _recorded_unquoted(raw)
PY
: > "$FIX/split.log"
bounded_run "$BOUND" env SYNC_WATCH_PID_FILE="$PIDF" SYNC_HOLD_FILE="$FIX/hold" PAYLOAD_WRITE_REFUSAL_LOG=off \
  LONG_WORD_SPLIT_LOG="$FIX/split.log" bash "$WIRED/$(basename "$HOOK")" < "$FIX/heredoc-70000.json"
split="$(sort -u "$FIX/split.log" | tr '\n' ' ')"
if [ "$BOUNDED_RC" -eq 2 ] && [ "$split" = "shell_words.shlex_split " ]; then
  check "the end word is split by lib/shell-words.py shlex_split" ok
else
  check "the end word is split by lib/shell-words.py shlex_split" "the gate answered $BOUNDED_RC and the library split with: ${split:-nothing}"
fi

# The search for a script file the command runs finds one run by its path, with no shell named,
# through the search's last branch, a plain slash. These rows prove such a script is still found,
# read and refused, with a short argument and with the long word.
echo "payload write gate: a script run by its path is read, with a short argument and a long one"
printf 'echo x > %s\n' "$FIX/dev/payload/LESSONS.md" > "$FIX/dev/run-me.sh"
chmod +x "$FIX/dev/run-me.sh"
python3 -B - "$FIX" <<'PY'
import json, os, sys
fix = sys.argv[1]
for name, cmd in (("by-path", "./run-me.sh x"), ("by-path-long", "./run-me.sh " + "a" * 70000),
                  ("by-full-path", os.path.join(fix, "dev", "run-me.sh") + " x")):
    with open(os.path.join(fix, "%s.json" % name), "w") as out:
        json.dump({"tool_name": "Bash", "session_id": "11111111-aaaa-4bbb-8ccc-000000000001",
                   "cwd": os.path.join(fix, "dev"), "tool_input": {"command": cmd}}, out)
PY
for name in by-path by-path-long by-full-path; do
  answer "$FIX/$name.json"
  echo "  $name: answered $RC in $SECS s"
  [ "$RC" -eq 2 ] && said=ok || said="it answered $RC in $SECS s"
  check "the gate refuses a script that writes under payload, run $name" "$said"
done

# Finding the nearest folder that exists above a destination. macOS's dirname refuses a path longer
# than the system takes, so on a Mac the destination case never walks the path's folders; GNU's
# takes a path of any length, so on Linux a walk running dirname once per folder ran past BOUND.
# A stand in that answers as GNU's does, first on PATH, makes this Mac walk as Linux does, and
# counts its calls: one per destination, however many folders its path has.
echo "payload write gate: a destination of many folders is answered in time with a dirname that takes any length"
mkdir -p "$FIX/gnu"
cat > "$FIX/gnu/dirname" <<'PL'
#!/usr/bin/perl
open(my $f, ">>", $ENV{LONG_WORD_DIRNAME_LOG}); print $f "call\n"; close $f;
for my $s (@ARGV) {
  if ($s =~ m{\A/+\z}) { print "/\n"; next; }
  $s =~ s{/+\z}{};
  if ($s !~ m{/}) { print ".\n"; next; }
  $s =~ s{[^/]*\z}{};
  $s =~ s{/+\z}{};
  print(($s eq "" ? "/" : $s), "\n");
}
PL
chmod +x "$FIX/gnu/dirname"
: > "$FIX/dirname.log"
saved_path="$PATH"
export LONG_WORD_DIRNAME_LOG="$FIX/dirname.log"
PATH="$FIX/gnu:$PATH" answer "$FIX/destination-100000.json"
PATH="$saved_path"
calls="$(grep -c . "$FIX/dirname.log")"
echo "  destination 100000: answered $RC in $SECS s, dirname called $calls times"
if [ "$RC" -eq 2 ] && [ "$calls" -ge 1 ] && [ "$calls" -le 3 ]; then
  check "the gate refuses a destination of 50,000 folders within $BOUND s, calling dirname at most 3 times" ok
else
  check "the gate refuses a destination of 50,000 folders within $BOUND s, calling dirname at most 3 times" "it answered $RC in $SECS s and called dirname $calls times"
fi

echo
echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
