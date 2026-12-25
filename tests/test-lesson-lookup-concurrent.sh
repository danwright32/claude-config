#!/usr/bin/env bash
# `claude-sync lesson <id>` returns promptly when several copies run at once (claude-config#4612).
#
# A lookup by id has to hash every entry to find the one it names, which is what the sweep issues
# cite. Eight such lookups run together here against a fixture lessons file several times the size
# of the repository's own, so the cost at the size the file grows to is measured too.
#
# The ids are worked out here from the rule words the fixture was written with, never read from the
# tool, so the check cannot agree with a scan that hashes the wrong bytes. Everything runs against a
# throwaway HOME, config home, clone and temp folder; nothing reads or writes the real ~/.claude.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPT="$HERE/../claude-sync"
. "$HERE/../payload/hooks/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

pass=0; fail=0
check(){   # $1 = name  $2.. = a command that succeeds when the check holds
  local name="$1"; shift
  if "$@"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $name"; fi
}
has(){ grep -qF -- "$2" <<< "$1"; }

WORK="$(mktemp -d "${TMPDIR:-/tmp}/lesson-lookup-concurrent.XXXXXX")"
LOOKUP_PIDS=()
stop_lookups(){ local p; for p in "${LOOKUP_PIDS[@]:-}"; do [ -n "$p" ] && kill "$p" 2>/dev/null; done; return 0; }
trap 'stop_lookups; rm -rf "$WORK"' EXIT
WORK="$(cd "$WORK" && pwd -P)"
FHOME="$WORK/home"; CHOME="$FHOME/.claude"; FREPO="$WORK/repo"; FTMP="$WORK/tmp"; OUT="$WORK/out"
mkdir -p "$CHOME" "$FREPO" "$FTMP" "$OUT"

DEADLINE=60

id_of(){ printf '%s' "$1" | { shasum -a 256 2>/dev/null || sha256sum; } | awk '{ print substr($1, 1, 10) }'; }

# ---- the fixture: as many lines to an entry as the real file, rules wrapped with mixed whitespace ----
. "$HERE/../payload/hooks/lib/wall-yardstick.sh" || { echo "FAIL: $HERE/../payload/hooks/lib/wall-yardstick.sh could not be read, so the timed rows have no yardstick"; printf 'SUITE-RESULT passed=0 failed=1\n'; exit 1; }
. "$HERE/../payload/hooks/lib/hang-wait.sh" || { echo "FAIL: $HERE/../payload/hooks/lib/hang-wait.sh could not be read, so its waits have no ceiling"; printf 'SUITE-RESULT passed=0 failed=1\n'; exit 1; }
. "$HERE/../payload/hooks/lib/whole-number.sh" && declare -F whole_above_zero >/dev/null || {
  echo "FAIL: $(basename "$0"): lib/whole-number.sh is missing, so the size of the real lessons file cannot be read."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
real_count=1000
_counted="$(grep -cE '^- \*\*L[0-9]+\.' "$HERE/../payload/LESSONS.md" 2>/dev/null || true)"
if _wn_got="$(whole_above_zero "$_counted")"; then real_count="$_wn_got"; fi
N=$((real_count * 3))
# Rule n reads "Rule n keeps its words when re wrapped", written across two lines with a tab and a
# double space, which the id must ignore. The last number is shared by a second entry, so a lookup
# can be asked for the second lesson under one number. L1's bold never closes, so its rule runs on
# into L2's first line, which is how ids already handed out were derived and must stay.
awk -v n="$N" 'BEGIN {
  print "# Build-time lessons"; print ""; print "## Proof over green"; print ""
  printf "- **L1. Rule one never closes its bold\n  body line\n"
  for (i = 2; i <= n; i++) {
    printf "- **L%d. Rule %d keeps its  words\n  when\tre wrapped.** Body of lesson %d.\n", i, i, i
    for (j = 1; j <= 9; j++) printf "  Filler line %d of lesson %d, so the file is as long as the real one.\n", j, i
    printf "  (someproject#%d)\n", i
  }
  printf "- **L%d. A second rule shares number %d.** Body.\n  (someproject#0)\n", n, n
}' > "$CHOME/LESSONS.md"
written="$(grep -cE '^- \*\*L[0-9]+\.' "$CHOME/LESSONS.md")"
check "fixture: every entry was written ($written of $((N + 1)))" [ "$written" -eq $((N + 1)) ]

lookup(){   # $1.. = arguments to claude-sync
  env HOME="$FHOME" CLAUDE_HOME="$CHOME" SYNC_REPO="$FREPO" TMPDIR="$FTMP" SYNC_NO_NOTIFY=1 \
    bash "$SCRIPT" "$@" < /dev/null
}

# ---- what each of the eight asks for, and the words it must answer with ----
# The highest numbers, which a scan in number order reaches last, and the second entry under the
# shared number.
WANT_TEXT=(); WANT_ID=()
k=6
while [ "$k" -ge 0 ]; do
  t="Rule $((N - 1 - k)) keeps its words when re wrapped."
  WANT_TEXT+=("$t"); WANT_ID+=("$(id_of "$t")")
  k=$((k - 1))
done
t="A second rule shares number $N."
WANT_TEXT+=("$t"); WANT_ID+=("$(id_of "$t")")

# Control: the tool's own id for one entry, read by number, is the id worked out here, so a lookup
# by that id is asking for something the tool can name.
by_num="$(lookup lesson "L$((N - 1))" 2>&1)"
check "control: lesson L$((N - 1)) by number prints the id worked out from its words (${WANT_ID[6]})" has "$by_num" "id: ${WANT_ID[6]} "

wall_begin eight-lookups
i=0
while [ "$i" -lt 8 ]; do
  lookup lesson "${WANT_ID[$i]}" > "$OUT/$i.out" 2> "$OUT/$i.err" &
  LOOKUP_PIDS+=("$!")
  i=$((i + 1))
done
lookups_running(){ local p; for p in "${LOOKUP_PIDS[@]}"; do kill -0 "$p" 2>/dev/null && return 0; done; return 1; }
hang_wait '! lookups_running' 0.2
wall_within "$DEADLINE"; within_rc=$?; took="$WALL_TOOK"
check "the 8 lookups started together all returned within ${DEADLINE} s of a quiet Mac's work ($WALL_SAID)" [ "$within_rc" -eq 0 ]

i=0
while [ "$i" -lt 8 ]; do
  p="${LOOKUP_PIDS[$i]}"
  if kill -0 "$p" 2>/dev/null; then
    check "lookup $((i + 1)) of 8 (lesson ${WANT_ID[$i]}) returned before the hang ceiling, started with seven others" false
    kill "$p" 2>/dev/null; wait "$p" 2>/dev/null
  else
    wait "$p"; rc=$?
    out="$(cat "$OUT/$i.out")"
    check "lookup $((i + 1)) of 8 exited 0 (got $rc: $(head -c 300 "$OUT/$i.err"))" [ "$rc" -eq 0 ]
    check "lookup $((i + 1)) of 8 printed the id it was asked for" has "$out" "id: ${WANT_ID[$i]} "
    check "lookup $((i + 1)) of 8 printed the lesson that id names" has "$(tr -s '[:space:]' ' ' <<< "$out")" "${WANT_TEXT[$i]}"
    if ! has "$out" "id: ${WANT_ID[$i]} "; then
      err="$(cat "$OUT/$i.err")"
      again="$(lookup lesson "${WANT_ID[$i]}" 2>&1)"
      out="${out:0:600}"; err="${err:0:300}"; again="${again:0:300}"
      echo "  lookup $((i + 1)) asked for ${WANT_ID[$i]} (${WANT_TEXT[$i]}) and printed: ${out//$'\n'/|}"
      echo "  its error output: ${err//$'\n'/|}"
      echo "  the same id looked up again alone: ${again//$'\n'/|}"
    fi
  fi
  i=$((i + 1))
done
LOOKUP_PIDS=()
echo "eight lookups by id against $((N + 1)) entries: ${took}s"

# ---- one at a time: the unclosed rule, and an id nothing has ----
unclosed_id="$(id_of "Rule one never closes its bold body line-")"
out="$(lookup lesson L1 2>&1)"
check "unclosed bold: lesson L1 by number prints the id of its rule run on into L2's first line ($unclosed_id)" has "$out" "id: $unclosed_id "
rc=0; out="$(lookup lesson "$unclosed_id" 2>&1)" || rc=$?
check "unclosed bold: looking up that id exits 0 (got $rc)" [ "$rc" -eq 0 ]
check "unclosed bold: looking up that id answers with L1" has "$out" "- **L1. Rule one never closes its bold"
rc=0; out="$(lookup lesson 0123456789 2>&1)" || rc=$?
check "absent id: refused, not exit 0" [ "$rc" -ne 0 ]
check "absent id: says no lesson has it, rather than that the lookup failed" has "$out" "has the id '0123456789'"

# With no hasher that works, the answer is that the lookup failed, never that no lesson has the id.
mkdir -p "$WORK/nohash"
printf '#!/bin/sh\nexit 1\n' > "$WORK/nohash/shasum"; printf '#!/bin/sh\nexit 1\n' > "$WORK/nohash/sha256sum"
chmod +x "$WORK/nohash/shasum" "$WORK/nohash/sha256sum"
rc=0; out="$(PATH="$WORK/nohash:$PATH" lookup lesson "${WANT_ID[0]}" 2>&1)" || rc=$?
check "no hasher: refused, not exit 0" [ "$rc" -ne 0 ]
check "no hasher: says the lookup failed" has "$out" "could not be looked up"
check "no hasher: does not say no lesson has the id" bash -c '! grep -qF -- "has the id" <<< "$1"' _ "$out"

num_home="$WORK/numeric-home"
mkdir -p "$num_home"
printf '# Build-time lessons\n\n## Proof over green\n\n- **L1. Rule 106 keeps its words when re wrapped.** Body.\n  (someproject#1)\n- **L2. Rule 2940 keeps its words when re wrapped.** Body.\n  (someproject#2)\n' > "$num_home/LESSONS.md"
first_id="$(id_of "Rule 106 keeps its words when re wrapped.")"
second_id="$(id_of "Rule 2940 keeps its words when re wrapped.")"
check "control: both ids read as a number too large to hold ($first_id, $second_id)" \
  bash -c '[[ "$1" =~ ^[0-9]+e[0-9]+$ && "$2" =~ ^[0-9]+e[0-9]+$ ]]' _ "$first_id" "$second_id"
kept_home="$CHOME"; CHOME="$num_home"
out="$(lookup lesson "$second_id" 2>&1)"
CHOME="$kept_home"
check "numeric looking ids: the second lesson is found by its own id ($second_id)" has "$out" "id: $second_id "
check "numeric looking ids: and it is the second lesson's words, not the first's" has "$out" "Rule 2940 keeps its words"

echo
echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
