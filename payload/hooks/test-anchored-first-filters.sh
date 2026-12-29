#!/usr/bin/env bash
# The first filters claude-config#4570 rewrote from a glob with two working stars to one regular
# expression anchored by ^.*: review-after-pr-nudge.sh, scratchpad-subagent-gate.sh and
# server-skill-ask.sh. Each answers every payload as the glob it replaced did, under C and under
# UTF-8, with one difference: scratchpad-subagent-gate.sh's filter also takes a payload whose
# folder name has quotes, a backslash or a $ between its letters, which the glob sent away
# (claude-config#5319, rows in test-scratchpad-subagent-gate.sh). The nudge and the scratchpad gate, whose old globs took time in the square of the payload's
# size, read a large payload naming the first part many times once; server-skill-ask.sh's old glob
# was never slow, so it has no timing row (said where its rows are). Each hook's other
# behavior is in its own suite (the nudge's in test-review-before-pr-gate-order.sh, R24).
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$DIR/lib/hang-wait.sh" || { echo "FAIL: lib/hang-wait.sh is missing"; printf 'SUITE-RESULT passed=0 failed=1\n'; exit 1; }
WORKDIR="$(mktemp -d "${TMPDIR:-/tmp}/anchored-first-filters.XXXXXXXX")" || WORKDIR=""
case "${WORKDIR%/}" in
  ''|/|"${HOME%/}")
    printf 'SUITE-NOT-RUN %s\n' "mktemp gave no throwaway folder ('$WORKDIR'), so there was nowhere safe to write the payloads"
    exit 2 ;;
esac
[ -d "$WORKDIR" ] || { printf 'SUITE-NOT-RUN %s\n' "mktemp gave '$WORKDIR', which is not a folder"; exit 2; }
trap 'rm -rf "$WORKDIR"' EXIT

pass=0; fail=0
ok(){ pass=$((pass + 1)); }
bad(){ fail=$((fail + 1)); echo "FAIL: $1"; }
check_eq(){ if [[ "$3" == "$2" ]]; then ok; else bad "$1 (expected '$2', got '$3')"; fi; }

# The UTF-8 locale this machine has, from the shared helper, and only where bash's =~ is measured to
# stop at a byte that is not UTF-8 under it: elsewhere it falls back to C and those rows would pass
# with or without the filters' LC_ALL=C.
. "$DIR/lib/test_bad_byte_locale.sh" || bad "lib/test_bad_byte_locale.sh is missing, so the rows have no UTF-8 locale to run under"
UTF8_LOCALE=""
if declare -F bad_byte_measured >/dev/null && bad_byte_measured regex "the anchored first filters under a UTF-8 locale"; then
  UTF8_LOCALE="$(bad_byte_locale)"
fi

# sentinel <hook>: a copy of the hook whose lib/hook-notice.sh, the first library each loads once
# its filter has let a payload through, only marks that it was reached. A payload the filter let
# through leaves the mark, one it sent away does not.
sentinel(){
  local s="$WORKDIR/sentinel-${1%.sh}"
  mkdir -p "$s/lib"; cp "$DIR/$1" "$s/"
  printf ': > "%s"\nreturn 1\n' "$WORKDIR/loaded" > "$s/lib/hook-notice.sh"
  SENT="$s/$1"
}

# same_answers <hook> <the old filter, a script printing pass or exit> <rows...>: each row is what
# the filter must answer, a bar, then the payload as printf %b writes it (\0377 a byte that is no
# UTF-8, \0303\0251 an e with an accent, \n a line break). The old filter's answer is asked too, on
# the same bytes, so a row that expects the wrong answer fails rather than agreeing with a change.
same_answers(){
  local hook="$1" old="$2" loc row want was got
  shift 2
  sentinel "$hook"
  for loc in C $UTF8_LOCALE; do
    for row in "$@"; do
      want="${row%%|*}"
      printf '%b' "${row#*|}" > "$WORKDIR/row"
      was="$(LC_ALL="$loc" bash "$old" < "$WORKDIR/row")"
      rm -f "$WORKDIR/loaded"
      LC_ALL="$loc" bash "$SENT" < "$WORKDIR/row" > /dev/null 2>&1
      if [ -e "$WORKDIR/loaded" ]; then got=pass; else got=exit; fi
      check_eq "$hook: the old glob answers $want under $loc on: ${row#*|}" "$want" "$was"
      check_eq "$hook: its filter answers $want under $loc on: ${row#*|}" "$want" "$got"
    done
  done
}

now(){ python3 -c 'import time; print("%.4f" % time.time())'; }
# least_of_three <payload file>: the least of three runs of $SENT on it -> least (seconds), ended
# (1 once a run reached the hang ceiling, when the rest are not run).
least_of_three(){
  least=""; ended=0
  for _ in 1 2 3; do
    t0="$(now)"
    bash "$SENT" < "$1" > /dev/null 2>&1 &
    npid=$!
    if ! hang_wait '! kill -0 "$npid" 2>/dev/null' 0.01; then
      kill -9 "$npid" 2>/dev/null; wait "$npid" 2>/dev/null; ended=1; return
    fi
    wait "$npid" 2>/dev/null
    least="$(python3 -c 'import sys
t = float(sys.argv[2]) - float(sys.argv[1])
print("%.3f" % (t if not sys.argv[3] or t < float(sys.argv[3]) else float(sys.argv[3])))' "$t0" "$(now)" "$least")"
  done
}

# read_once <hook> <tool name> <word> <yardstick word>: a payload of about 6 MB naming <word>
# 220,000 times, and none of the filter's other parts, timed against a yardstick of the same size
# naming <yardstick word> instead, which the old glob also read once. A filter whose cost grows with
# the square of the size does not end on the first inside the hang ceiling (measured 2026-12-11 on
# the Mac's bash 3.2: 28 s for the nudge's old glob at 140 KB), so the ratio of the two is the
# measure, each the least of three runs.
read_once(){
  local hook="$1" yard yard_ended big big_ended ratio_ok
  sentinel "$hook"
  python3 - "$WORKDIR/big.json" "$WORKDIR/yard.json" "$2" "$3" "$4" <<'PY'
import json, sys
for path, word in ((sys.argv[1], sys.argv[4]), (sys.argv[2], sys.argv[5])):
    json.dump({"session_id": "s1", "hook_event_name": "PreToolUse", "tool_name": sys.argv[3], "tool_use_id": "toolu_big",
               "tool_input": {"description": "x", "prompt": ("please %s this and that " % word) * 220000}}, open(path, "w"))
PY
  least_of_three "$WORKDIR/yard.json"; yard="$least"; yard_ended="$ended"
  least_of_three "$WORKDIR/big.json"; big="$least"; big_ended="$ended"
  check_eq "$hook: the yardstick of 6 MB ends inside the hang ceiling" "0" "$yard_ended"
  check_eq "$hook: a payload of 6 MB naming $3 220,000 times ends inside the hang ceiling" "0" "$big_ended"
  if [ "$yard_ended$big_ended" = 00 ]; then
    echo "timing: $hook, 6 MB naming $3 ${big}s, the yardstick ${yard}s (least of three each)"
    ratio_ok="$(python3 -c 'import sys; print("yes" if float(sys.argv[1]) < 3 * float(sys.argv[2]) else "no")' "$big" "$yard")"
    check_eq "$hook: and takes under three times the yardstick (${big}s against ${yard}s), so it reads the payload once" "yes" "$ratio_ok"
  fi
}

# ---------------------------------------------------------------------------------------------
# review-after-pr-nudge.sh: a payload holding review and then branch, in any letter case.
# ---------------------------------------------------------------------------------------------
cat > "$WORKDIR/old-nudge.sh" <<'EOF'
p="$(cat)"
case "$p" in
  *[Rr][Ee][Vv][Ii][Ee][Ww]*[Bb][Rr][Aa][Nn][Cc][Hh]*) echo pass ;;
  *) echo exit ;;
esac
EOF
same_answers review-after-pr-nudge.sh "$WORKDIR/old-nudge.sh" \
  'pass|{"tool_input":{"prompt":"Read the rules.\\nREVIEWS BRANCH: feat/sync"}}' \
  'pass|review the branch' \
  'pass|ReViEw then bRaNcH' \
  'pass|reviewbranch' \
  'pass|review\nbranch' \
  'pass|review caf\0303\0251 branch' \
  'pass|review \0377 branch' \
  'pass|\0377\0376 previewing the branches' \
  'pass|branch review branch' \
  'exit|branch then review' \
  'exit|review only' \
  'exit|branch only' \
  'exit|' \
  'exit|revie w branch' \
  'exit|review bran ch' \
  'exit|rev\0377iew branch' \
  'exit|review bra\nnch' \
  'exit|review \0377\0376 bran'
read_once review-after-pr-nudge.sh Agent review revisit

# ---------------------------------------------------------------------------------------------
# scratchpad-subagent-gate.sh: a payload holding the agent_id key and a scratchpad or session-notes
# folder, in either order, goes on; any other naming tool_name leaves.
# ---------------------------------------------------------------------------------------------
cat > "$WORKDIR/old-scratchpad.sh" <<'EOF'
p="$(cat 2>/dev/null || true)"
case "$p" in
  *'"agent_id"'*scratchpad*|*scratchpad*'"agent_id"'*) ;;
  *'"agent_id"'*session-notes*|*session-notes*'"agent_id"'*) ;;
  *'"tool_name"'*) echo exit; exit 0 ;;
esac
echo pass
EOF
same_answers scratchpad-subagent-gate.sh "$WORKDIR/old-scratchpad.sh" \
  'pass|{"agent_id":"a1","tool_name":"Write","tool_input":{"file_path":"/tmp/claude-501/s/scratchpad/f"}}' \
  'pass|{"tool_name":"Bash","tool_input":{"command":"echo > /tmp/scratchpad/x"},"agent_id":"a1"}' \
  'pass|{"agent_id":"a1","tool_name":"Write","x":"state/session-notes/p/s/f"}' \
  'pass|{"tool_name":"Write","x":"session-notes/f","agent_id":"a1"}' \
  'pass|"agent_id"scratchpad "tool_name"' \
  'pass|"agent_id"\nscratchpad "tool_name"' \
  'pass|"agent_id" \0377 scratchpad "tool_name"' \
  'pass|"agent_id" caf\0303\0251 session-notes "tool_name"' \
  'pass|no key here at all' \
  'pass|' \
  'exit|{"tool_name":"Bash","tool_input":{"command":"ls /tmp/scratchpad"}}' \
  'exit|{"agent_id":"a1","tool_name":"Write","tool_input":{"file_path":"/repo/f"}}' \
  'exit|"agent_id" scratch pad "tool_name"' \
  'exit|"AGENT_ID" scratchpad "tool_name"' \
  'exit|"agent_id" SCRATCHPAD "tool_name"' \
  'exit|"agent_id" session_notes "tool_name"' \
  'exit|agent_id scratchpad "tool_name"' \
  'exit|"agent_id" scratch\0377pad "tool_name"'
read_once scratchpad-subagent-gate.sh Bash scratchpad notebook

# ---------------------------------------------------------------------------------------------
# server-skill-ask.sh: a payload naming the tool_name key twice is left to python3; one naming it
# once, for a tool other than Skill, leaves. Its old glob is no square in the size (a second key
# found is a match, so the first part never fails after a long scan more than once), so it has no
# timing row: it was rewritten so the scan finds no first filter of this shape at all.
# ---------------------------------------------------------------------------------------------
cat > "$WORKDIR/old-skill.sh" <<'EOF'
p="$(cat 2>/dev/null || true)"
[ -n "$p" ] || { echo exit; exit 0; }
payload_match() { [[ $1 =~ $2 ]] && return 0; local LC_ALL=C; [[ $1 =~ $2 ]]; }
tool=""
case "$p" in
  *'"tool_name"'*'"tool_name"'*) ;;
  *)
    if payload_match "$p" '"tool_name"[[:space:]]*:[[:space:]]*"([^"\]*)"'; then tool="${BASH_REMATCH[1]}"; fi ;;
esac
if [ -n "$tool" ] && [ "$tool" != "Skill" ]; then echo exit; else echo pass; fi
EOF
same_answers server-skill-ask.sh "$WORKDIR/old-skill.sh" \
  'pass|{"tool_name":"Bash","tool_input":{"tool_name":"x"}}' \
  'pass|{"tool_name":"Bash"} \0377 "tool_name"' \
  'pass|"tool_name":"Read"\n"tool_name"' \
  'pass|"tool_name""tool_name":"Read"' \
  'pass|{"tool_name":"Read","d":"caf\0303\0251","x":"tool_name" "tool_name"}' \
  'pass|no key here at all' \
  'exit|{"tool_name":"Bash","tool_input":{"command":"ls"}}' \
  'exit|{"tool_name" : "Read"}' \
  'exit|{"tool_name":"Bash","TOOL_NAME":"x"}' \
  'exit|{"tool_name":"Bash","x":"the tool_name key"}' \
  'exit|{"tool_name":"Bash","x":"caf\0303\0251 \0377"}' \
  'exit|'

echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
