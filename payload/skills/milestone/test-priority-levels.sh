#!/usr/bin/env bash
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../../hooks/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(bash "$DIR/../../hooks/lib/checkout-root.sh" "$DIR/../.." 2>/dev/null || true)"
if [ -z "$REPO" ]; then
  printf 'SUITE-NOT-RUN %s\n' "needs the repository to read every page that names a level, and $DIR/../.. is not the payload of a claude-config checkout"
  exit 2
fi
PAYLOAD="$REPO/payload"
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
printf '#!/usr/bin/env bash\necho "[]"\n' >"$TMP/bin/gh"
chmod +x "$TMP/bin/gh"
printf '{"repos": []}\n' >"$TMP/registry-none.json"
export CHANGELOG_REGISTRY="$TMP/registry-none.json" GH_ALLOWANCE_STATE_DIR="$TMP/allowance"
mkdir -p "$GH_ALLOWANCE_STATE_DIR"
milestone="$(PATH="$TMP/bin:$PATH" bash "$DIR/create-milestone.sh" acme/widgets "$TMP/plan.json" 2>&1)"

: >"$TMP/former"
has "the end of turn review sends the session to the levels file" "read priority-levels.tsv" "$review"
while IFS=$'\t' read -r name color meaning short former; do
  [ -n "$name" ] || continue
  if [ -n "$meaning" ] && [ "${#meaning}" -le 100 ]; then ok; else bad "$name's meaning fits a GitHub label description, 1 to 100 characters (it has ${#meaning})"; fi
  if [[ "$color" =~ ^[0-9a-f]{6}$ ]]; then ok; else bad "$name has a color"; fi
  has "NAMING.md's table states $name as the levels file does" "| \`$name\` | $meaning |" "$naming"
  has "the issue gate's refusal states $name" "$meaning" "$gate"
  has "a plan with no level is told what $name means" "$name $meaning" "$milestone"
  has "next-issue states ${name#priority-}" "\`${name#priority-}\` $short" "$next"
  printf '%s\n' "$former" | tr '|' '\n' >>"$TMP/former"
done <<<"$rows"

grep -v '^$' "$TMP/former" >"$TMP/former.txt"
if [ -s "$TMP/former.txt" ]; then ok; else bad "the former wordings are listed, so the search below looks for something"; fi
grep -rlE 'priority-p[0-4]' "$PAYLOAD" --include='*.md' --include='*.sh' --include='*.py' --include='*.ts' --include='*.js' \
  | grep -vE '/(test[-_][^/]*|tests/.*)$' >"$TMP/states-a-level.txt"
if [ -s "$TMP/states-a-level.txt" ]; then ok; else bad "some file names a level, so the search below has something to read"; fi
stale="$(while IFS= read -r file; do grep -niHF -f "$TMP/former.txt" "$file"; done <"$TMP/states-a-level.txt" | cut -c1-200)"
same "no file still states a level in its former words" "" "$stale"

mkdir -p "$TMP/copy/hooks" "$TMP/copy/skills/milestone"
cp -RL "$PAYLOAD/hooks/." "$TMP/copy/hooks/"
cp -RL "$DIR/." "$TMP/copy/skills/milestone/"
rm -f "$TMP/copy/skills/milestone/priority-levels.tsv"
plan_refusal() { PATH="$TMP/bin:$PATH" bash "$TMP/copy/skills/milestone/create-milestone.sh" acme/widgets "$TMP/plan.json" 2>&1; }
has "with no levels file a plan with no level is told the meanings cannot be shown" "priority-levels.tsv is missing or does not hold the five levels" "$(plan_refusal)"
broken="$(refusal "$TMP/copy")"
has "with no levels file an issue with no level is still refused" '"deny"' "$broken"
has "and the refusal still names the labels" "priority-p0" "$broken"
has "and says the levels file could not be read" "priority-levels.tsv could not be read" "$broken"
hasnt "and the gate did run" "DID NOT RUN" "$broken"
awk 'NR <= 3' <<<"$rows" >"$TMP/copy/skills/milestone/priority-levels.tsv"
has "a levels file cut short is said by the gate, never shown as the scale" "priority-levels.tsv could not be read" "$(refusal "$TMP/copy")"
has "and by the milestone script" "priority-levels.tsv is missing or does not hold the five levels" "$(plan_refusal)"
printf 'priority-p0\tb60205\tbad byte \377\tshort\tformer\n' >"$TMP/copy/skills/milestone/priority-levels.tsv"
unreadable="$(refusal "$TMP/copy")"
has "a levels file that is not UTF-8 still leaves the issue refused" '"deny"' "$unreadable"
has "and is said by name" "could not be read: UnicodeDecodeError" "$unreadable"

echo
echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[[ "$fail" -eq 0 ]]
