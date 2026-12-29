#!/usr/bin/env bash
# send-gate: scans hooks/lib/brace-pair.sh hooks/push-scope-notice.sh hooks/check-grep-quiet-invert.sh hooks/check-doc-issue-refs.sh hooks/scanners-before-push.sh hooks/no-verify-gate.sh hooks/block-red-merge.sh hooks/check-closing-merge.sh hooks/monitor-action-gate.sh hooks/require-changelog-tag.sh hooks/require-verification-run.sh hooks/check-closing-keyword.sh hooks/check-add-scope.sh hooks/check-screenshot-window.sh hooks/db-write-ask.sh hooks/check-zsh-words.sh hooks/check-command-rules.sh
export GIT_ALLOW_PROTOCOL=file
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$DIR/lib/quoted-words-harness.sh" || {
  echo "FAIL: $(basename "$0"): lib/quoted-words-harness.sh is missing, so there is no table of hooks and nothing to ask them by. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}

REGISTERED="$("$REAL_PY" -c '
import json, re, sys
d = json.load(open(sys.argv[1]))
seen = []
for ent in d.get("hooks", {}).get("PreToolUse", []):
    m = ent.get("matcher", "")
    if m and not re.fullmatch(m, "Bash"):
        continue
    for h in ent.get("hooks", []):
        name = h.get("command", "").split("/hooks/")[-1].split()[0]
        if name.endswith(".sh") and name not in seen:
            seen.append(name)
print("\n".join(seen))' "$SETTINGS" 2>/dev/null)"
[ -n "$REGISTERED" ] && check "the hooks registered before a Bash call were listed" ok \
  || check "the hooks registered before a Bash call were listed" "nothing was read from $SETTINGS, so no hook below was held to the table"
while IFS= read -r hook; do
  [ -n "$hook" ] || continue
  case "$ROWS$NO_ROW" in
    *$'\n'"$hook|"*) check "$hook is in the table or named as having no row" ok ;;
    *) check "$hook is in the table or named as having no row" "it is registered before a Bash call and is in neither list: give it a row, or say in NO_ROW why it has none" ;;
  esac
done <<< "$REGISTERED"
while IFS='|' read -r hook why; do
  [ -n "$hook" ] || continue
  [ -n "$why" ] && check "$hook has a reason for having no row" ok || check "$hook has a reason for having no row" "none is given"
done <<< "$NO_ROW"

echo "every share of the table is asked by one suite"
shares_asked="$(grep -h -E '^qw_ask_rows [0-9]+$' "$DIR"/test-quoted-words*.sh | sort | tr '\n' ' ')"
shares_due="$(seq 1 "$QW_SHARES" | sed 's/^/qw_ask_rows /' | tr '\n' ' ')"
check_eq "each of the $QW_SHARES shares of the table is asked by exactly one test-quoted-words suite" "$shares_due" "$shares_asked"

qw_ask_rows 1

qw_result
