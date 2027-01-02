#!/usr/bin/env bash
# send-gate: scans CLAUDE.md skills/slack-alerts/ skills/design-rounds/ skills/bigger-is-better/ skills/orchestrate/
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$DIR/.." && pwd)"
. "$ROOT/payload/hooks/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

RULES="$ROOT/payload/CLAUDE.md"
ALERTS="$ROOT/payload/skills/slack-alerts/SKILL.md"
ROUNDS="$ROOT/payload/skills/design-rounds/SKILL.md"
BIGGER="$ROOT/payload/skills/bigger-is-better/SKILL.md"
ORCHESTRATE="$ROOT/payload/skills/orchestrate/SKILL.md"
TABLE="$ROOT/payload/skills/orchestrate/builder-type-rules.tsv"
RENDER="$ROOT/payload/skills/orchestrate/render-builder-type.py"
README="$ROOT/README.md"

TITLE='- **A message code posts only to our own Slack is worded without asking Dan**'
OLD_TITLE='Dan sees every message code posts to Slack drawn before its wording merges'
RULE_OF_2026_11_30=(
  "$OLD_TITLE"
  'chooses the wording by picker'
  'Show Dan the message before its wording merges'
  'before a change that adds or rewords such a message merges'
  'before a change that adds or rewords a message code posts to Slack merges'
  "since he sees a Slack message's wording in a design round"
  'because Dan sees its wording before it merges'
)

pass=0
fail=0
check() { if [[ "$2" == "ok" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 ($2)"; fi; }

WORK="$(mktemp -d "${TMPDIR:-/tmp}/own-slack-wording.XXXXXXXX")"
trap 'rm -rf "$WORK"' EXIT

whole() {
  local skill
  skill="$(dirname "$1")"
  mkdir -p "$WORK/whole/$(basename "$skill")"
  local to="$WORK/whole/$(basename "$skill")/SKILL.md"
  rm -f "$to.why"
  if ! python3 -I "$ROOT/payload/hooks/lib/skill-audit.py" whole "$skill" > "$to" 2> "$to.err"; then
    cat "$to.err" "$to" | tail -1 > "$to.why"
    : > "$to"
  fi
  echo "$to"
}
named() { echo "$(basename "$(dirname "$1")")/$(basename "$1")"; }
flat() { tr '\n' ' ' < "$1" | tr -s ' ' > "$WORK/flat"; }
says() {
  [ -s "$1" ] || { echo "$(named "$1") is missing or empty"; return 0; }
  flat "$1" || { echo "$(named "$1") could not be read"; return 0; }
  grep -qF -- "$2" "$WORK/flat" && echo ok || echo "$(named "$1") lacks '$2'"
}
old_rule_gone() {
  [ -s "$1.why" ] && { echo "$(named "$1") could not be put back together with the parts beside it: $(cat "$1.why")"; return 0; }
  [ -s "$1" ] || { echo "$(named "$1") is missing or empty"; return 0; }
  flat "$1" || { echo "$(named "$1") could not be read"; return 0; }
  local words
  for words in "${RULE_OF_2026_11_30[@]}"; do
    grep -qF -- "$words" "$WORK/flat" && { echo "$(named "$1") still says '$words'"; return 0; }
  done
  echo ok
}
rule_placed() {
  local alert_at rule_at
  alert_at="$(grep -n -m 1 '^- \*\*An alert posts only when Dan has something to look into\*\*' "$1" | cut -d: -f1)"
  rule_at="$(grep -n -F -m 1 -- "$TITLE" "$1" | cut -d: -f1)"
  [ -n "$alert_at" ] && [ "${rule_at:-0}" -eq $((alert_at + 1)) ] && echo ok || echo "the alert rule is on line ${alert_at:-none} and this rule on line ${rule_at:-none}"
}
caught() { [ "$1" != ok ] && echo ok || echo "it passed"; }

printf '%s\n' '## Rules' '' '- **An alert posts only when Dan has something to look into** (x).' \
  "- **$OLD_TITLE** (his words). Show him every message, and he chooses the wording by picker once the page is open." > "$WORK/old-rules.md"
check "a rules file still holding the rule of 2026-11-30 is caught" "$(caught "$(old_rule_gone "$WORK/old-rules.md")")"
{ cat "$WORK/old-rules.md"; awk 'BEGIN { for (i = 0; i < 100000; i++) print "a line of a long file" }'; } > "$WORK/long-old-rules.md"
check "the rule of 2026-11-30 at the top of a long file is caught" "$(caught "$(old_rule_gone "$WORK/long-old-rules.md")")"
check "words at the top of a long file are read" "$(says "$WORK/long-old-rules.md" 'An alert posts only when Dan has something to look into')"
check "a rules file without the new rule is caught" "$(caught "$(rule_placed "$WORK/old-rules.md")")"
check "a file lacking the words asked of it is caught" "$(caught "$(says "$WORK/old-rules.md" 'check_alert.py')")"
printf '%s\n' '## Rules' '' "$TITLE (x). Choose the wording." '' '- **An alert posts only when Dan has something to look into** (x).' > "$WORK/misplaced-rules.md"
check "the rule put anywhere but under the alert rule is caught" "$(caught "$(rule_placed "$WORK/misplaced-rules.md")")"
printf '%s\n' '- **An alert posts only when Dan has something to look into** (x).' "$TITLE (x). Choose the wording," 'run `check_alert.py`.' > "$WORK/new-rules.md"
check "a rules file holding the new rule under the alert rule passes" "$(rule_placed "$WORK/new-rules.md")"
check "words broken over two lines are still read" "$(says "$WORK/new-rules.md" 'Choose the wording, run `check_alert.py`')"
check "a rules file with no sentence of the rule of 2026-11-30 passes" "$(old_rule_gone "$WORK/new-rules.md")"
check "a missing file is never read as saying the words" "$(caught "$(says "$WORK/none.md" 'x')")"
check "a missing file is never read as free of the old rule" "$(caught "$(old_rule_gone "$WORK/none.md")")"
mkdir -p "$WORK/parts"
printf '%s\n' '## Rules' '' '**Read [part.md](part.md) before you start.**' '' 'The end.' > "$WORK/parts/SKILL.md"
no_part="$(old_rule_gone "$(whole "$WORK/parts/SKILL.md")")"
check "a skill pointing at a part that is not there is never read as free of the old rule" "$(caught "$no_part")"
check "it is said in the words of what refused it, never as a missing SKILL.md" "$([[ "$no_part" == *"part.md: SKILL.md points at it and it could not be read"* ]] && echo ok || echo "$no_part")"
printf '%s\n' '# Part' '' 'Part of [SKILL.md](SKILL.md).' '' "$OLD_TITLE" > "$WORK/parts/part.md"
in_part="$(old_rule_gone "$(whole "$WORK/parts/SKILL.md")")"
check "the rule of 2026-11-30 in a part moved beside a skill is caught, by its own words" "$([[ "$in_part" == *"still says '$OLD_TITLE'"* ]] && echo ok || echo "$in_part")"

check "the global rules carry the rule as the item under the alert rule" "$(rule_placed "$RULES")"
grep -F -m 1 -- "$TITLE" "$RULES" > "$WORK/rule.md" 2>/dev/null
for words in \
  'claude-config#5957' \
  'code posts only to our own Slack' \
  'choose the wording' \
  'run `check_alert.py`' \
  'list the message under "Decided for you"' \
  'a customer, an email, a text, a screen' \
  'a Slack message he sends himself or one to a named person' \
  'everything about a posted message that is not its wording' \
  'a drawing he asks to see' \
  '`design-rounds`, `"screen": "slack"`' \
  'built from the values the code produces and never retyped' \
  'the `slack-alerts` skill, "The wording is yours to choose"'; do
  check "the rule says: $words" "$(says "$WORK/rule.md" "$words")"
done
grep -F -m 1 -- '- **Ask Dan only what needs him**' "$RULES" > "$WORK/ask.md" 2>/dev/null
check "the list of what Dan is never asked about names it" "$(says "$WORK/ask.md" 'the wording of a message code posts only to our own Slack')"
check "the global rules hold no sentence of the rule of 2026-11-30" "$(old_rule_gone "$RULES")"

for words in \
  '## The wording is yours to choose' \
  'claude-config#5957' \
  'a message code posts only to our own Slack' \
  'run `check_alert.py`' \
  'list the message under "Decided for you"' \
  'a customer, an email, a text, a screen' \
  'A Slack message he sends himself, and one to a named person' \
  'A changelog announcement is such a draft' \
  'nobody approves its wording before the merge (claude-config#6204)' \
  'Everything about a message code posts that is not its wording' \
  'No guard refuses such a picker' \
  'Dan asks to see' \
  '`"screen": "slack"`' \
  'from the values the code produces' \
  'then "Is this design settled?"' \
  'with nothing brought back to Dan to approve'; do
  check "the slack-alerts skill says: $words" "$(says "$ALERTS" "$words")"
done
check "the slack-alerts skill holds no sentence of the rule of 2026-11-30 (claude-config#5015)" "$(old_rule_gone "$ALERTS")"

for words in \
  'claude-config#5957' \
  'A message code posts only to our own Slack has no round' \
  'Dan asks to see' \
  'reaches people outside our own Slack' \
  'A Slack round that is run ends like any other'; do
  check "the design-rounds skill says: $words" "$(says "$ROUNDS" "$words")"
done
check "the design-rounds skill holds no sentence of the rule of 2026-11-30" "$(old_rule_gone "$(whole "$ROUNDS")")"

for words in \
  'is settled only where its `sentTo` is our own Slack' \
  'claude-config#5957' \
  'the wording of a message code posts only to our own Slack is the session'; do
  check "the bigger-is-better skill says: $words" "$(says "$BIGGER" "$words")"
done
check "the bigger-is-better skill's standing answer rests on no review that is gone" "$(old_rule_gone "$(whole "$BIGGER")")"

for words in \
  'a message code posts only to our own Slack is worded by the builder' \
  'claude-config#5957' \
  'a customer, an email, a text, a screen or anybody outside our own Slack'; do
  check "the orchestrate skill says: $words" "$(says "$ORCHESTRATE" "$words")"
done
check "the orchestrate skill holds no sentence of the rule of 2026-11-30" "$(old_rule_gone "$ORCHESTRATE")"
check "the README holds no sentence of the rule of 2026-11-30" "$(old_rule_gone "$README")"

check "the builder's table names the rule by the title it has now" "$(says "$TABLE" 'A message code posts only to our own Slack is worded without asking Dan')"
check "the builder's table holds no sentence of the rule of 2026-11-30" "$(old_rule_gone "$TABLE")"
python3 -I "$RENDER" --strict > "$WORK/builder.md" 2> "$WORK/render-err.txt"
rc=$?
check "the builder prompt renders from a table that matches the rules" "$([ "$rc" -eq 0 ] && echo ok || echo "exit $rc: $(head -2 "$WORK/render-err.txt" | tr '\n' ' ' | cut -c1-300)")"
check "the builder prompt sends a builder to the slack-alerts skill for the wording" "$(says "$WORK/builder.md" 'follows the `slack-alerts` skill')"
check "the builder prompt names the checker" "$(says "$WORK/builder.md" 'passes that skill'"'"'s `check_alert.py`')"
check "the builder prompt holds no sentence of the rule of 2026-11-30" "$(old_rule_gone "$WORK/builder.md")"

echo ""
echo "passed: $pass, failed: $fail"
echo "SUITE-RESULT passed=$pass failed=$fail"
[ "$fail" -eq 0 ]
