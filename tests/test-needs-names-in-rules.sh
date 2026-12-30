#!/usr/bin/env bash
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$DIR/.." && pwd)"
. "$ROOT/payload/hooks/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?
if ! command -v node >/dev/null 2>&1; then
  echo "SUITE-UNMEASURED node is not installed, so the rule's names could not be compared with the guard's"
  exit 0
fi

RULES="$ROOT/payload/CLAUDE.md"
CHECK="$ROOT/tools/check-needs-names.ts"
TITLE='- **Ask Dan only what needs him**'

pass=0
fail=0
check() { if [[ "$2" == "ok" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 ($2)"; fi; }

WORK="$(mktemp -d "${TMPDIR:-/tmp}/needs-names.XXXXXXXX")" || exit 1
trap 'rm -rf "$WORK"' EXIT

ran() { node "$CHECK" "$1" > "$WORK/out.txt" 2>&1; echo $?; }
passes() { [ "$(ran "$1")" = 0 ] && echo ok || echo "exit was not 0: $(tr '\n' ' ' < "$WORK/out.txt" | cut -c1-400)"; }
caught() {
  local rc
  rc="$(ran "$1")"
  [ "$rc" = "$2" ] || { echo "exit $rc, wanted $2: $(tr '\n' ' ' < "$WORK/out.txt" | cut -c1-300)"; return 0; }
  grep -qF -- "$3" "$WORK/out.txt" && echo ok || echo "the output lacks '$3': $(tr '\n' ' ' < "$WORK/out.txt" | cut -c1-300)"
}

grep -F -m 1 -- "$TITLE" "$RULES" > "$WORK/rule.md" 2>/dev/null
check "the global rules hold the rule" "$([ -s "$WORK/rule.md" ] && echo ok || echo "no line of $RULES starts '$TITLE'")"

check "the rule's names and the guard's are the same, each read from the rule's own words" "$(passes "$RULES")"
check "the rule alone, as the global rules hold it, passes" "$(passes "$WORK/rule.md")"

sed 's/ (`spending`)//' "$WORK/rule.md" > "$WORK/missing.md"
check "a rule that leaves a name of the guard's out is caught" "$(caught "$WORK/missing.md" 1 'the guard takes "spending" and the rule does not list it')"

sed 's/(`design`)/(`designs`)/' "$WORK/rule.md" > "$WORK/unknown.md"
check "a rule that lists a name the guard does not take is caught" "$(caught "$WORK/unknown.md" 1 'the rule lists "designs" and the guard does not take it')"

sed 's/(`spending`)/(`design`)/' "$WORK/rule.md" > "$WORK/crossed.md"
check "words that stand beside another kind's name are caught" "$(caught "$WORK/crossed.md" 1 'the guard reads them as "spending"')"
check "a name listed twice is caught" "$(caught "$WORK/crossed.md" 1 'the rule lists "design" twice')"

sed 's/new spending (`spending`)/a new bill each month (`spending`)/' "$WORK/rule.md" > "$WORK/reworded.md"
check "words of the rule the guard does not read as their kind are caught" "$(caught "$WORK/reworded.md" 1 'stand beside "spending", and the guard reads them as no kind')"

printf '%s\n' "$TITLE (x). Still his: anything that cannot be put back, and designs." > "$WORK/bare.md"
check "a rule that lists no name is caught, never passed on nothing" "$(caught "$WORK/bare.md" 1 'the rule lists no name')"

printf '%s\n' '## Rules' '- **Another rule** (x).' > "$WORK/none.md"
check "a file without the rule is caught" "$(caught "$WORK/none.md" 1 'has no rule that starts')"
check "a file that cannot be read is told apart from one that differs" "$(caught "$WORK/absent.md" 2 'could not be read')"

for changed in missing unknown crossed reworded; do
  check "the $changed fixture differs from the rule it was made from" "$(cmp -s "$WORK/rule.md" "$WORK/$changed.md" && echo "the edit matched nothing, so the case tested the real rule" || echo ok)"
done

echo ""
echo "passed: $pass, failed: $fail"
echo "SUITE-RESULT passed=$pass failed=$fail"
[ "$fail" -eq 0 ]
