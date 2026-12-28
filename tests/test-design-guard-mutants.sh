#!/bin/bash
# The design round guard's settled page hold tests, each seen failing against a broken COPY of the
# guard (#1588, L1).
#
# PR #1584 (#1524) let a settled design page under docs/design through unasked while it is exactly as
# make-settled.py sealed it, and tested that an edited page is held and that a sealed page outside
# docs/design is held. Neither was seen failing: the second passed before the code existed, since
# nothing passed then, and the safety classifier refused, correctly, a mutation run against the real
# guard file. So each is run here against a copy of the repository that tools/prove-it-fails.sh makes
# and breaks, never the tree being worked in:
#   - a guard whose rules.ts isDesignRecord takes every path for docs/design, so a sealed page passes
#     anywhere: the outside docs/design test must fail;
#   - a guard whose register.ts settledRecord passes without asking the seal check: the edited page
#     test must fail;
#   - and, as the control that proves the harness can say NOT PROVED, a copy whose only change is the
#     words of a comment: both tests must still run and pass.
# Each copy runs only the two named tests (#5097): its test wrapper registers no other test, and
# its other test files are removed, so a run takes about a second rather than the guard's whole
# suite. The whole suite runs in the mods' real tree parts (tests/mods-real-tree.sh), not here.
# Before any break, a copy narrowed the same way must show both tests passing, so a test renamed,
# moved out of the file kept, or no longer run reads as a failure here rather than as nothing to
# prove. A filter that ran no test never reads as passing: a break is PROVED only by a (fail) line
# naming its test, and the narrowed copy and the control each need a (pass) line for both.
#
# Needs Claude Code's `claude plugin test`; without a claude command (CI's Linux runner) the suite
# says UNMEASURED and why (L411).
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

MOD=payload/mods/design-round-guard
EDITED='#1524: the same path with an edited frame is held, by any tool, and the refusal says why'
OUTSIDE='#1524: a file carrying the blocks and the seal but not under docs/design is held, the check never asked'
# The one test file both named tests are in; every other test file is removed from each copy.
KEPT="$MOD/tests/register.test.ts"
WRAPPER="$MOD/tests/mod-kit/tests/hang-ceiling.ts"

CLAUDE_BIN="${CLAUDE_BIN:-$(command -v claude || true)}"
if [ -z "$CLAUDE_BIN" ]; then
  echo "SUITE-PART-UNMEASURED the design round guard's settled page hold tests against broken copies: there is no claude command on PATH to run claude plugin test with"
  printf 'SUITE-RESULT passed=0 failed=0\n'
  exit 0
fi
export CLAUDE_BIN

# The names go into the copy's wrapper as TypeScript strings and into a sed replacement, so a name
# holding a character either reads specially is refused rather than written wrong.
for name in "$EDITED" "$OUTSIDE"; do
  case "$name" in *[\"\\\|\&]*) check "a named test can be written into the narrowing" "'$name' holds a quote, a backslash, a bar or an ampersand"; printf 'SUITE-RESULT passed=%d failed=%d\n' "$pass" "$fail"; exit 1 ;; esac
done
# Added to the first line of the copy's `test`, so every other test returns before it registers.
# Applied through prove-it-fails --sed, which refuses when this matches nothing, so a reworded
# wrapper turns the suite red rather than running every test.
NARROW='s|^export function test(name: string, first: TestBody \| TestOptions, body?: TestBody): void {$|& if (!["'"$EDITED"'", "'"$OUTSIDE"'"].includes(name)) return|'

# The start of every --run: in the copy, remove every test file but the one kept, then run.
narrowed_run(){
  printf 'find %q \\( -name %q -o -name %q \\) ! -path %q -delete; out="$("$CLAUDE_BIN" plugin test %q 2>&1)"' \
    "$MOD" '*.test.ts' '*.test.tsx' "$KEPT" "$MOD"
}
# Fails only where the named test FAILED, so a run that did not run the test at all reads as NOT
# PROVED, never as proof. The output is held whole before it is read: prove-it-fails runs with
# pipefail, under which the suite's own failing exit would decide a pipe into grep. Where it passes,
# the run's last lines (its counts) are printed, so a NOT PROVED says what ran.
fails_on(){ # <test name> -> the --run command for prove-it-fails
  printf '%s; grep -qF %q <<<"$out" && exit 1; printf "%%s\\n" "$out" | tail -3' "$(narrowed_run)" "(fail) $1"
}
# Passes only where both named tests ran and passed, so a filter that ran nothing fails it, and
# prints the run's last lines where it does not.
passes_both(){ # -> the --run command for prove-it-fails
  printf '%s; grep -qF %q <<<"$out" && grep -qF %q <<<"$out" && exit 0; printf "%%s\\n" "$out" | tail -3; exit 1' \
    "$(narrowed_run)" "(pass) $EDITED" "(pass) $OUTSIDE"
}

# proof <label> <run command> <expected PROVED or NOT PROVED> [<file> <sed expression>]
# The copy is always narrowed; the file and expression, when given, are the break.
proof(){
  local label="$1" run="$2" want="$3" out rc
  local edits=(--sed "$WRAPPER" "$NARROW")
  [ "$#" -lt 5 ] || edits+=(--sed "$4" "$5")
  out="$(bash "$ROOT/tools/prove-it-fails.sh" --repo "$ROOT" --no-baseline --run "$run" "${edits[@]}" 2>&1)"; rc=$?
  case "$want:$rc:$out" in
    "PROVED:0:"*"PROVED: the check noticed"*) check "$label" ok; return ;;
    "NOT PROVED:1:"*"NOT PROVED: the check still passed"*) check "$label" ok; return ;;
  esac
  check "$label" "wanted $want, prove-it-fails exited $rc: $(printf '%s\n' "$out" | tail -4 | tr '\n' ' ')"
}

# Narrowed and otherwise unchanged, both tests run and pass: the check still passes with the only
# change being the narrowing, which prove-it-fails reports as NOT PROVED.
proof "both named tests run and pass on the guard as it is, narrowed to them" "$(passes_both)" 'NOT PROVED'
proof "a sealed page outside docs/design is held: fails against a guard passing a sealed page anywhere" "$(fails_on "$OUTSIDE")" PROVED \
  "$MOD/hooks/rules.ts" 's#^export const isDesignRecord = (rel: string): boolean => .*$#export const isDesignRecord = (rel: string): boolean => rel.length > 0#'
proof "an edited settled page is held: fails against a guard skipping the seal check" "$(fails_on "$EDITED")" PROVED \
  "$MOD/hooks/register.ts" 's#^  const file = relTo(t.path, tree)$#  return true#'
proof "the control: a comment's words changed, both named tests still run and pass" "$(passes_both)" 'NOT PROVED' \
  "$MOD/hooks/rules.ts" "s#check of a settled design's seal (\#1524)#check of the seal a settled design carries (\#1524)#"

printf 'SUITE-RESULT passed=%d failed=%d\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
