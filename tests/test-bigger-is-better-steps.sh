#!/bin/bash
# The bigger is better guard says a failed step of a hook through one helper (claude-config#4344):
# payload/mods/bigger-is-better/hooks/step.ts. `step` runs the step, keeps its failure in the
# errors file, says it as the guard's own and never throws, so a step after it still runs.
#   - The scan: no file under the mod's hooks/ but step.ts and records.ts calls records.ts's
#     `failed` or imports it, outside a comment, and none hands a failure it caught itself on to
#     the helper: `fault(` inside a catch block, or `step(` inside a catch on a line naming the
#     caught error. A failure said any of those ways fails here. Each is planted in a copy of a
#     hook file and seen to fail it in this same run, so a scan that matched nothing cannot pass
#     for one that found nothing (L1, L100).
#   - What the scan cannot see: a catch that says nothing at all. It holds the route a failure is
#     said by, not that every failure is said.
#   - Every .ts file directly under the mod's hooks/ is scanned but step.ts and records.ts, which
#     are the step itself: the one place a failure is kept and said.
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

HOOKS="$ROOT/payload/mods/bigger-is-better/hooks"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/test-bigger-is-better-steps.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT

# Each line outside a comment, as file:line, in every .ts file directly in the folder given,
# step.ts and records.ts apart, that calls `failed(` or imports `failed` from records.ts, or that
# inside a catch block calls step.ts's `fault(`, or its `step(` on a line naming the caught error.
# A step that throws is caught by `step` itself, so a catch handing its error on to the helper is a
# hand rolled step under another name. A catch may still run a step of its own, such as an undo.
direct(){   # $1 = the hooks folder
  find "$1" -maxdepth 1 -name '*.ts' -type f | sort | while IFS= read -r f; do
    case "${f##*/}" in step.ts|records.ts) continue ;; esac
    awk -v f="${f##*/}" '
      function braces(s,   o, c) { o = gsub(/\{/, "{", s); c = gsub(/\}/, "}", s); return o - c }
      function handed(s) {
        if (s ~ /(^|[^A-Za-z0-9_.$])fault\(/) return 1
        return caught != "" && s ~ /(^|[^A-Za-z0-9_.$])step\(/ && s ~ ("(^|[^A-Za-z0-9_$])" caught "([^A-Za-z0-9_$]|$)")
      }
      { line = $0; sub(/^[ \t]+/, "", line) }
      line ~ /^(\/\/|\*|\/\*)/ { next }
      /(^|[^A-Za-z0-9_.$])failed\(/ { print f ":" NR; next }
      /^import .*from .\.\/records\.ts./ && /[{ ,]failed[ ,}]/ { print f ":" NR; next }
      depth > 0 {
        if (handed(line)) print f ":" NR
        depth += braces(line)
        next
      }
      match(line, /(^|[^A-Za-z0-9_$])catch[^{]*\{/) {
        head = substr(line, RSTART, RLENGTH)
        rest = substr(line, RSTART + RLENGTH)
        caught = ""
        if (match(head, /catch[ \t]*\([ \t]*[A-Za-z_$][A-Za-z0-9_$]*/)) { caught = substr(head, RSTART, RLENGTH); sub(/catch[ \t]*\([ \t]*/, "", caught) }
        if (handed(rest)) print f ":" NR
        depth = 1 + braces(rest)
      }
    ' "$f"
  done
}

found="$(direct "$HOOKS")"
scanned="$(find "$HOOKS" -maxdepth 1 -name '*.ts' -type f ! -name step.ts ! -name records.ts | wc -l | tr -d ' ')"
[ "$scanned" -gt 0 ] && check "the scan has hook files to read" ok || check "the scan has hook files to read" "no .ts file found under $HOOKS"
[ -z "$found" ] && check "no hook file says a failure outside step.ts" ok || check "no hook file says a failure outside step.ts" "said directly at: $(printf '%s' "$found" | tr '\n' ' ')"

# The positive control: the same scan over a copy finds a call, an import, and two failures handed
# on from inside a catch, and neither the undo step in the catch nor the step after it.
mkdir -p "$TMP/hooks"
cp "$HOOKS"/*.ts "$TMP/hooks/"
printf '%s\n' "async function planted(\$: EngineInterface) { await failed(\$, 'read a planted thing', 'nothing', new Error('planted')) }" >>"$TMP/hooks/watcher.ts"
lines_in_watcher="$(wc -l <"$TMP/hooks/watcher.ts" | tr -d ' ')"
printf '%s\n' "import { failed } from './records.ts'" >>"$TMP/hooks/review.ts"
lines_in_review="$(wc -l <"$TMP/hooks/review.ts" | tr -d ' ')"
printf '%s\n' "async function planted(\$: EngineInterface) {" "  try {" "    await read()" "  } catch (err) {" "    if (err) {" "      await fault(\$, 'read a planted thing', 'nothing', err)" "    }" "    await step(\$, 'undo a planted thing', 'nothing', () => undo())" "    await step(\$, 'read a planted thing', 'nothing', () => Promise.reject(err))" "  }" "  await step(\$, 'read a planted thing', 'nothing', read)" "}" >>"$TMP/hooks/feature.ts"
end_of_feature="$(wc -l <"$TMP/hooks/feature.ts" | tr -d ' ')"
planted="$(comm -13 <(printf '%s\n' "$found" | sort) <(direct "$TMP/hooks" | sort) | tr '\n' ' ')"
[ "$planted" = "feature.ts:$((end_of_feature - 6)) feature.ts:$((end_of_feature - 3)) review.ts:$lines_in_review watcher.ts:$lines_in_watcher " ] && check "a failure said directly, an import of failed, and a failure handed on from inside a catch, each planted in a copy of a hook file, are found by the same scan, and an undo step in a catch and a step after it are not" ok || check "a failure said directly, an import of failed, and a failure handed on from inside a catch, each planted in a copy of a hook file, are found by the same scan, and an undo step in a catch and a step after it are not" "found beyond the real tree's: $planted"

echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
