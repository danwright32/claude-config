#!/usr/bin/env bash
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../../hooks/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PAYLOAD="$(cd "$DIR/../.." && pwd)"
LEVELS="$DIR/priority-levels.tsv"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

pass=0
fail=0
ok() { pass=$((pass + 1)); }
bad() { fail=$((fail + 1)); echo "FAIL: $1"; }
has() { if [[ "$3" == *"$2"* ]]; then ok; else bad "$1 (expected to contain: $2)"; fi; }
hasnt() { if [[ "$3" != *"$2"* ]]; then ok; else bad "$1 (should not contain: $2)"; fi; }
same() { if [[ "$3" == "$2" ]]; then ok; else bad "$1 (expected '$2', got '$3')"; fi; }

rows="$(cat "$LEVELS" 2>/dev/null)"
same "the levels file holds the five levels in order" "priority-p0 priority-p1 priority-p2 priority-p3 priority-p4" \
  "$(printf '%s\n' "$rows" | cut -f1 | tr '\n' ' ' | sed 's/ $//')"

naming="$(cat "$DIR/NAMING.md")"
review="$(cat "$PAYLOAD/hooks/review/issue-review.md")"
next="$(cat "$PAYLOAD/skills/next-issue/SKILL.md")"
CREATE='{"tool_name":"Bash","tool_input":{"command":"gh issue create --title T --milestone Ungrouped --label bug --body \"## Open questions\\nNone\""}}'
refusal() { printf '%s' "$CREATE" | env -u CLAUDE_CODE_SESSION_ID -u CLAUDE_CODE_BRIDGE_SESSION_ID bash "$1/hooks/require-issue-fields.sh" 2>&1; }
gate="$(refusal "$PAYLOAD")"
has "an issue with no level is refused" '"deny"' "$gate"
echo '{"title":"T","issues":[{"title":"One","body":"b","labels":["bug"]}]}' >"$TMP/plan.json"
mkdir -p "$TMP/bin"
printf '#!/bin/sh\necho "[]"\n' >"$TMP/bin/gh"
chmod +x "$TMP/bin/gh"
milestone="$(PATH="$TMP/bin:$PATH" bash "$DIR/create-milestone.sh" acme/widgets "$TMP/plan.json" 2>&1)"

: >"$TMP/former"
while IFS=$'\t' read -r name color meaning short former; do
  [ -n "$name" ] || continue
  if [ -n "$meaning" ] && [ "${#meaning}" -le 100 ]; then ok; else bad "$name's meaning fits a GitHub label description, 1 to 100 characters (it has ${#meaning})"; fi
  if [[ "$color" =~ ^[0-9a-f]{6}$ ]]; then ok; else bad "$name has a color"; fi
  has "NAMING.md's table states $name as the levels file does" "| \`$name\` | $meaning |" "$naming"
  has "the issue gate's refusal states $name" "$meaning" "$gate"
  has "a plan with no level is told what $name means" "$name $meaning" "$milestone"
  has "the end of turn review states ${name#priority-}" "${name#priority-} $short" "$review"
  has "next-issue states ${name#priority-}" "\`${name#priority-}\` $short" "$next"
  printf '%s\n' "$former" | tr '|' '\n' >>"$TMP/former"
done <<<"$rows"

grep -v '^$' "$TMP/former" >"$TMP/former.txt"
if [ -s "$TMP/former.txt" ]; then ok; else bad "the former wordings are listed, so the search below looks for something"; fi
stale="$(grep -rniF -f "$TMP/former.txt" "$PAYLOAD" --include='*.md' --include='*.sh' --include='*.py' --include='*.ts' --include='*.js' \
  | grep -vE '/(test[-_][^/:]*|tests/[^:]*):' | cut -c1-200)"
same "no file still states a level in its former words" "" "$stale"

mkdir -p "$TMP/copy/hooks" "$TMP/copy/skills/milestone"
cp -R "$PAYLOAD/hooks/." "$TMP/copy/hooks/"
broken="$(refusal "$TMP/copy")"
has "with no levels file an issue with no level is still refused" '"deny"' "$broken"
has "and the refusal still names the labels" "priority-p0" "$broken"
has "and says the levels file could not be read" "priority-levels.tsv could not be read" "$broken"
hasnt "and the gate did run" "DID NOT RUN" "$broken"

echo
echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[[ "$fail" -eq 0 ]]
