#!/usr/bin/env bash
set -uo pipefail

# Its own wall clock, and whatever it starts stopped with it however it ends (claude-config#465).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../../hooks/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SKILL="${CHECK_LATER_SKILL:-$DIR/SKILL.md}"

pass=0
fail=0
check() { # check <description> <result>   ("ok" passes, anything else is the failure text)
  if [[ "$2" == "ok" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 ($2)"; fi
}

check "the skill is there to read" "$([ -f "$SKILL" ] && echo ok || echo "no $SKILL")"
front="$(awk 'NR==1 && $0=="---" {on=1; next} on && $0=="---" {exit} on {print}' "$SKILL" 2>/dev/null)"

check "its name is check-later" "$(grep -qx 'name: check-later' <<< "$front" && echo ok || echo "frontmatter: $front")"
check "a session can start it through the Skill tool" \
  "$(grep -q '^disable-model-invocation:' <<< "$front" && echo "frontmatter still sets disable-model-invocation" || echo ok)"
check "the description says a session starts it itself when work is due at a later time" \
  "$(grep -qi 'session needs work done at a later' <<< "$front" && echo ok || echo "the description does not say a session may start it")"
self_section="$(awk '/^## Started by the session itself/{on=1; next} /^## /{on=0} on' "$SKILL" 2>/dev/null | tr '\n' ' ' | tr -s ' ')"
check "the skill has a section on a session starting it itself" \
  "$([ -n "$self_section" ] && echo ok || echo "no '## Started by the session itself' section")"
check "that section says what a session may schedule" \
  "$(grep -qi 'A session may schedule' <<< "$self_section" && echo ok || echo "no 'A session may schedule'")"
check "that section says what a session may not schedule" \
  "$(grep -qi 'A session may not' <<< "$self_section" && echo ok || echo "no 'A session may not'")"
check "that section writes a row under Dan's standing answer and tells him of it" \
  "$(grep -qi 'standing answer' <<< "$self_section" && grep -qF 'Decided for you' <<< "$self_section" && echo ok || echo "no standing answer, or no telling him, in the section")"
check "the description says the end of turn hook starts it too" \
  "$(grep -qi 'end of turn' <<< "$front" && echo ok || echo "the description says nothing of the end of turn hook")"
check "its trigger is /check-later" "$(grep -qx 'trigger: /check-later' <<< "$front" && echo ok || echo "no trigger line")"

# The list and every column key the skill writes, as read from the list's schema on 2026-10-22.
for want in F0CB5JMEM2P '`name`' '`people`' Col07QBFU85SB Col0CAWEL5RFH Col0CBFHLQX44 Col0CBDTLART3; do
  check "the skill names $want" "$(grep -qF "$want" "$SKILL" && echo ok || echo "missing")"
done

check "it never ticks Reminder Saved itself" \
  "$(grep -qi 'never set it to true' "$SKILL" && echo ok || echo "no rule keeping Reminder Saved for Dan")"
check "it pins the reminder card" "$(grep -qF 'mcp__manual-steps__steps' "$SKILL" && echo ok || echo "no card tool")"
check "the description is one line" "$(grep -qi 'ONE line with no line breaks' "$SKILL" && echo ok || echo "no one line rule")"
check "it reads the list back after writing" "$(grep -qi 'read the list back' "$SKILL" && echo ok || echo "no read back")"
step6="$(awk '/^### 6\. /{on=1; next} /^### /{on=0} on' "$SKILL" 2>/dev/null | tr '\n' ' ' | tr -s ' ')"
check "step 6 adds each row under the standing answer it names, with no question" \
  "$(grep -qF 'standing-answers.json' <<< "$step6" && grep -qF '`reminders`' <<< "$step6" && grep -qi 'with no question' <<< "$step6" && echo ok || echo "no standing answer in step 6")"
check "with no standing answer to read, step 6 shows Dan each draft and writes nothing he did not pick" \
  "$(grep -qi 'does not read' <<< "$step6" && grep -qi 'show him each draft first' <<< "$step6" && grep -qi 'write nothing he did not pick' <<< "$step6" && echo ok || echo "no approval where the standing answer is missing")"
check "it counts a wait from going live, not the merge" \
  "$(grep -qi 'A merge time is not a live time' "$SKILL" && echo ok || echo "no live time rule")"
# #1487, Dan's decision of 2026-10-22 (picker answer "Keep the exact time"): a wait that ends on a
# weekend or in the evening keeps the exact time it ends, said in so many words, never moved to the
# next working morning.
check "a weekend or evening end keeps the exact time" \
  "$(grep -qi 'weekend or in the evening keeps the exact ET time' "$SKILL" && echo ok || echo "no weekend and evening rule")"
check "it is never moved to the next working morning" \
  "$(grep -qi 'never moved to the next working morning' "$SKILL" && echo ok || echo "no rule against moving it")"
# #1487: the Description has a length limit, read back after writing, and what does not fit goes into
# a comment on the issue the row names.
check "the description has a length limit" \
  "$(grep -qi 'at most 600 characters' "$SKILL" && echo ok || echo "no length limit")"
check "what runs long moves into a comment on the issue" \
  "$(grep -qi 'moves into a comment on the issue' "$SKILL" && echo ok || echo "no rule for where the rest goes")"
check "the read back measures the length too" \
  "$(grep -qi 'and at most 600 characters' "$SKILL" && echo ok || echo "no length check on read back")"
step4="$(awk '/^### 4\. /{on=1; next} /^### /{on=0} on' "$SKILL" 2>/dev/null | tr '\n' ' ' | tr -s ' ')"
step7="$(awk '/^### 7\. /{on=1; next} /^### /{on=0} on' "$SKILL" 2>/dev/null | tr '\n' ' ' | tr -s ' ')"
list_section="$(awk '/^## The list/{on=1; next} /^## /{on=0} on' "$SKILL" 2>/dev/null | tr '\n' ' ' | tr -s ' ')"
check "step 4 is there to read" "$([ -n "$step4" ] && echo ok || echo "no ### 4. section")"
check "step 7 is there to read" "$([ -n "$step7" ] && echo ok || echo "no ### 7. section")"
check "the Description template has a closing part for the row" \
  "$(grep -qi 'Close the row' <<< "$step4" && echo ok || echo "no closing part in step 4")"
check "the closing part sets the row with slack_update_list_record" \
  "$(grep -qF 'slack_update_list_record' <<< "$step4" && echo ok || echo "no slack_update_list_record in step 4")"
check "the closing part moves Status to In progress on reporting" \
  "$(grep -qF 'Status to `In progress`' <<< "$step4" && echo ok || echo "no In progress step")"
check "the closing part moves Status to Done" \
  "$(grep -qF 'to `Done`' <<< "$step4" && echo ok || echo "no Done step")"
step5="$(awk '/^### 5\. /{on=1; next} /^### /{on=0} on' "$SKILL" 2>/dev/null | tr '\n' ' ' | tr -s ' ')"
check "step 5 sets a row whose date it moves back to Waiting, its reminder unticked, as part 7 says" \
  "$(grep -qF 'An update that changes Start Date moves the row as step 4, part 7 says, so it also sets Status to `Waiting` and Reminder Saved to false' <<< "$step5" && echo ok || echo "step 5 does not say all three")"
row_text="$(grep -oE '[^`]*slack_update_list_record (set|on) row <record id>[^`]*' <<< "$step4")"
row_text="${row_text%%$'\n'*}"
in_step4() {
  check "$1" "$(grep -qF -- "$2" <<< "$step4" && echo ok || echo "no '$2' in step 4")"
}
in_row() {
  check "$1" "$(grep -qF -- "$2" <<< "$row_text" && echo ok || echo "no '$2' in the sentence written into the row: ${row_text:-none found}")"
}
in_step4 "a finished row with no follow on goes to Done with no question" \
  'With no follow on proposed, it sets Status to `Done` right after the report, with no picker'
in_step4 "a follow on Dan approved holds the row out of Done until it is finished" \
  'to `Done` only once every follow on Dan approved in it is finished'
in_step4 "a picker is asked only for a change Dan must approve" \
  'A picker is asked only when the answer proposes a change Dan must approve'
in_step4 "a row that needs another look keeps its record id and gets a new date" \
  'keeps its record id and gets a new Start Date, Status `Waiting` and Reminder Saved unticked'
in_step4 "a check whose data was too thin to call counts as needing another look" \
  'data too thin to call'
in_row "the row itself names the tool, the row, the list and the column" \
  'slack_update_list_record on row <record id>, list F0CB5JMEM2P, column people:'
in_row "the row itself says In progress on reporting" 'In progress on report;'
in_row "the row itself says Done needs no question" "else Done, don't ask,"
in_row "the row itself holds Done while a follow on is open" \
  'once no follow on is open'
in_row "the row itself says no call means Waiting with a new date, never Done" \
  'another look or no call: Waiting, new date (check-later part 7), never Done;'
in_step4 "whoever moves the date tells Dan and pins the reminder card" \
  'tells Dan the new date and pins the reminder card as step 8 says'
short_facts='Due 9 AM ET. Pass: 0 failures in 7 days.'
long_draft="Check #2220 and #2231 in lightroom-mcp-intonation: read both and #2220's comment headed Check later, 2026-10-23. $short_facts Tell me in plain words whether it passed, and comment it on #2220. Ask me with a picker before closing, deleting, rolling back or changing a setting; propose a short numbered plan for my approval before building. ${row_text/<record id>/Rec0123456789}"
check "a draft with a long repository name, two issues and ${#short_facts} characters of parts 3 and 4 fits in 600 with the closing sentence" \
  "$([ -n "$row_text" ] && [ "${#long_draft}" -le 600 ] && echo ok || echo "${#long_draft} characters, closing sentence: ${row_text:-none found}")"
check "the row no longer leaves a check with no call at In progress" \
  "$(grep -qi 'no call means it stays In progress' <<< "$step4" && echo "step 4 still says it" || echo ok)"
mistakes="$(awk '/^## Common mistakes/{on=1; next} /^## /{on=0} on' "$SKILL" 2>/dev/null)"
check "the mistakes table names asking which finished rows to mark Done" \
  "$(grep -qF 'Asking Dan which finished rows to mark Done' <<< "$mistakes" && echo ok || echo "no such row in the table")"
check "the closing part names the row by its record id" \
  "$(grep -qi 'names the row by its record id and the list id, never by its Task' <<< "$step4" && echo ok || echo "the closing part does not name the row by its record id")"
check "a long draft keeps the closing part whole" \
  "$(grep -qi 'keeps parts 1, 5, 6 and 7 whole' <<< "$step4" && echo ok || echo "closing part not kept whole on overflow")"
check "step 7 writes the record id back into the Description" \
  "$(grep -qF 'replace `<record id>` in its Description with the record id the add returned and write that Description again with `slack_update_list_record`' <<< "$step7" && echo ok || echo "no write back of the record id")"
check "the read back confirms the Description names its own record id" \
  "$(grep -qi 'names its own record id' <<< "$step7" && echo ok || echo "no read back of the record id")"
# The stop rule itself, not just the option names: the Status row of the table names them too, so a
# check for the words alone passes with the stop rule deleted.
check "the schema check stops when a Status option the row moves through is missing" \
  "$(grep -qF 'Status has no `Waiting`, `In progress` or `Done` option' <<< "$list_section" && echo ok || echo "no stop rule for missing Status options")"
# #2079: the section a session reaches from check-later-nudge.sh's CHECK LATER pointer. Read from
# inside that section and joined into one line, as step 4 and step 7 are above.
hook_section="$(awk '/^## Started by the end of turn hook/{on=1; next} /^## /{on=0} on' "$SKILL" 2>/dev/null | tr '\n' ' ' | tr -s ' ')"
check "the end of turn hook section is there to read" "$([ -n "$hook_section" ] && echo ok || echo "no ## Started by the end of turn hook section")"
check "the section names the hook that sends a session here" \
  "$(grep -qF 'check-later-nudge.sh' <<< "$hook_section" && echo ok || echo "no check-later-nudge.sh in the section")"
check "the section runs it before the reflection and the issue review" \
  "$(grep -qF 'before any SESSION REFLECTION or ISSUE REVIEW' <<< "$hook_section" && echo ok || echo "no ordering before the reflection and review")"
check "an item step 5 matches is left out with no question" \
  "$(grep -qi 'step 5 matches is already on the list' <<< "$hook_section" && grep -qi 'no question and no line' <<< "$hook_section" && echo ok || echo "no rule leaving a step 5 match out silently")"
check "every other item goes through the same steps as when Dan types it" \
  "$(grep -qi 'Everything else runs as when Dan types it' <<< "$hook_section" && echo ok || echo "the section does not send the rest through the steps")"
check "the skill holds no long dash" \
  "$(perl -CSD -ne '$f = 1 if /[\x{2013}\x{2014}]/; END { exit($f ? 1 : 0) }' "$SKILL" && echo ok || echo "found one")"

echo ""
echo "passed: $pass, failed: $fail"
echo "SUITE-RESULT passed=$pass failed=$fail"
[ "$fail" -eq 0 ]
