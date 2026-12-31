#!/usr/bin/env bash
# Tests for answering each orchestrated item where it came from (claude-config#2199).
#
# On 2026-11-04 Dan asked that every item handed to an orchestrator gets, when done, a reply saved
# as a draft at the alert or post it came from, and that the config makes it mandatory. The same
# day he ruled that a Slack list row gets no reply ("ok ignore slack lists then. just update the
# waiting/in progress/done indicator instead. and make sure the claude config makes that mandatory
# as well"), because a list record's thread refuses a draft with channel_not_found (measured
# 2026-11-04). Two thread drafts in one channel were both accepted, so the one draft per channel
# limit does not stand in the way of one draft per thread.
#
# What this holds the skill to, each a fixed phrase it must carry:
#   1. intake records each item's source in a form a reply can be aimed at;
#   2. the board has a Source column;
#   3. a Slack message item gets a draft reply in its thread, through /no-ai-tells, never sent;
#   4. a Slack list row gets no reply and has its Status moved through the three values;
#   5. an issue is answered where it came from;
#   6. Finish lists every saved draft with its link;
#   7. both halves are stated as mandatory.
#
# ORCHESTRATE_SKILL points the suite at another copy, which is how a broken copy is shown to fail.
set -uo pipefail

# Its own wall clock, and whatever it starts stopped with it however it ends (claude-config#465).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../../hooks/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SKILL="${ORCHESTRATE_SKILL:-$DIR/SKILL.md}"

pass=0
fail=0
check() { # check <description> <result>   ("ok" passes, anything else is the failure text)
  if [[ "$2" == "ok" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 ($2)"; fi
}

# A section runs from its heading to the next heading of the same or a higher level.
section() { # section <exact heading line>
  awk -v h="$1" '
    BEGIN { n = index(h, " ") - 1 }
    $0 == h { on = 1; next }
    on && /^#+ / { m = index($0, " ") - 1; if (m <= n) exit }
    on { print }
  ' "$SKILL" 2>/dev/null
}
has() { # has <description> <section text> <fixed text>   case insensitive
  check "$1" "$(grep -q -i -F -- "$3" <<< "$2" && echo ok || echo "no '$3' where expected in $SKILL")"
}

[ -r "$SKILL" ] || { check "the orchestrate skill is readable" "cannot read $SKILL"; }

intake="$(section "## 1. Intake")"
board="$(section "## 2. Dispatch board")"
reply="$(section "### Answering each item at its source")"
finish="$(section "## 6. Finish")"

# ---- 1. intake records the source ----
has "intake records a Slack message's channel id and ts" "$intake" "channel id and message ts"
has "intake records a list row's list id and record id" "$intake" "list id and record id"
has "intake records an issue's number" "$intake" "issue number"

# ---- 2. the board has a Source column ----
check "the dispatch board has a Source column" \
  "$(grep -q -E '^\| # \| Item \| Source \|' <<< "$board" && echo ok || echo "no Source column in the board")"

# ---- 3. a Slack message item gets a draft thread reply, never sent ----
check "the skill holds the source reply section exactly once" \
  "$([ "$(grep -c -x -F '### Answering each item at its source' "$SKILL" 2>/dev/null)" = "1" ] && echo ok || echo "the section is missing or repeated")"
has "a Slack message item's reply is saved as a draft" "$reply" "slack_send_message_draft"
has "the draft goes in the message's thread" "$reply" "thread_ts"
has "the draft goes through /no-ai-tells first" "$reply" "/no-ai-tells"
has "the draft is never sent" "$reply" "Nothing is sent"
has "one draft per thread is allowed in one channel" "$reply" "one draft per thread"

has "a list row gets no reply" "$reply" "gets no reply"
has "the reason a list row cannot take a draft is recorded" "$reply" "channel_not_found"
has "a list row's Status moves to In progress when its agent reports" "$reply" "In progress when its agent reports"
has "a list row's Status moves to Done once approved follow ons finish" "$reply" "Done only once every follow on Dan approved is finished"
has "a list row stays at In progress while Dan's answer is open" "$reply" "In progress while Dan's answer to a proposed follow on is open"
has "a list row with no follow on moves to Done with no question" "$reply" "Done with no question once the item is finished (its answer is in for a \`check\` or \`investigate\`, its change is live for a \`build\`) and no follow on is proposed"
has "whoever moves a list row's date tells Dan and pins the reminder card" "$reply" "tells Dan the new date and pins the reminder card as step 8 of the \`check-later\` skill says"
has "a list row that needs another look keeps its record id and gets a new date" "$reply" "A row that needs another look, or is parked until a later date, keeps its record id and gets a new Start Date, Status Waiting and Reminder Saved unticked"
has "a picker about a list row is only for a change Dan must approve" "$reply" "A picker is asked only when the answer proposes a change Dan must approve"
has "a list row's Status moves to Waiting when parked" "$reply" "Waiting when it is parked until a later date or event"
has "the Status is moved with the list record tool" "$reply" "slack_update_list_record"

# ---- 5. an issue is answered where it came from ----
has "an issue item is answered on the issue" "$reply" "comment on the issue"

# ---- 6. Finish lists every saved draft ----
has "Finish lists each saved draft with its link" "$finish" "each draft reply saved, with its link"
has "Finish lists each list row whose Status was moved" "$finish" "each list row whose Status moved"

# ---- 7. both halves are mandatory, with Dan's ruling and date ----
has "both halves are stated as mandatory" "$reply" "Both halves are mandatory"
has "the section carries Dan's ruling date" "$reply" "2026-11-04"

# ---- 8. the style rule: no em or en dash in the skill ----
# One -e per character, never a \| alternation, which basic regex grep honours on some systems only.
dashes="$(grep -n -e $'\xe2\x80\x94' -e $'\xe2\x80\x93' "$SKILL" 2>/dev/null)"
check "the orchestrate skill holds no em or en dash" "$([ -z "$dashes" ] && echo ok || echo "$dashes")"

# claude-config#2490: on 2026-11-09 a restart of the work MacBook emptied /private/tmp, taking a
# session's handoff note and a background agent's working tree with an uncommitted fix. Briefs give
# each agent a working folder in the session's notes folder and a worktree inside the repo, never
# anything under the temp folder, and the rules every agent reads say the same.
RULES="${ORCHESTRATE_RULES:-$DIR/agent-rules.md}"
has(){ grep -F -q -- "$2" "$1" && echo ok || echo "missing: $2"; }
check "#2490 a brief's working folder is under the notes folder" "$(has "$SKILL" '5. The working folder: `<notes folder>/')"
check "#2490 a brief's worktree is inside the repo, never the temp folder" "$(has "$SKILL" 'never under `/tmp`, `/private/tmp` or the scratchpad')"
check "#2490 the orchestrator's handoff note is in the notes folder" "$(has "$SKILL" '`handoff.md` at the root of this session'"'"'s notes folder')"
check "#2490 no brief part still names the scratchpad as the working folder" "$(grep -n 'The scratchpad folder:' "$SKILL" >/dev/null && echo 'still names the scratchpad folder' || echo ok)"
check "#2490 agents write working files in the notes folder" "$(has "$RULES" 'never in the scratchpad under `/private/tmp`')"
check "#2490 agents never put a worktree in the temp folder" "$(has "$RULES" 'Never put a worktree under `/tmp`')"

# claude-config#3028: on 2026-11-14 a gate refused an independent reviewer's comparison, and the
# reviewer reran it in pieces and then as a temporary test file, which the auto mode check refused
# as going round a guard. The rules every dispatched agent reads say once that a refusal is final.
# They reach a reviewer through the first part of every brief, so that pointer is held here too.
check "#3028 agent rules say a refused command is final" "$(has "$RULES" 'A refused command is final.')"
check "#3028 agent rules name every other way a refusal is never retried" "$(has "$RULES" 'never retried in pieces, as a test file, through another tool or by another agent')"
check "#3028 agent rules say to stop and report the refusal" "$(has "$RULES" 'stop and report the refusal')"
check "#6116 the fourth exception is a refusal sleep mode itself words, told by how it starts, and followed as often as it says" "$(has "$RULES" 'The fourth: a refusal sleep mode itself words, one that starts "Refused: sleep mode is on", "Blocked overnight:" or "Refused (scope modes, at the permission prompt): Dan is asleep", is followed in two cases: told to send the same command again, send it each time it says so, after the wait it names; told what to do first or how to write the command, do that once, and if refused again report it under item 6 (claude-config#5964, #6116).')"
check "#6116 the fourth exception reaches no other refusal, and an override or a skip flag is never a way to send the call again" "$(has "$RULES" 'This exception reaches no other refusal, and an override or a skip flag is never a way to send the call again.')"
check "#6116 a hold of the gate that has a builder read the project's rules is followed as its own text says, a repeated hold's stop included" "$(has "$RULES" 'A `HELD (builder-project-rules-gate.sh)` message needs no decision: do as it says, its stop on a repeated hold included.')"
check "#6116 that gate still words its holds under the name the agent rules give, and still says when to stop" "$(gate="$DIR/../../hooks/builder-project-rules-gate.sh"; [[ "$(grep -c -F -- 'echo "HELD (builder-project-rules-gate.sh): ' "$gate" 2>/dev/null)" -ge 5 ]] && grep -q -F -- 'if it is held again with these same words, stop editing and say so in your hand back' "$gate" && echo ok || echo "the gate's holds are no longer worded that way")"
check "#6116 no exception covers every refusal that says how to send the call again" "$(grep -F -q -- 'a refusal that itself says how to send the call again' "$RULES" && echo 'the exception for any gate is still there' || echo ok)"
SLEEP_HOOKS="$DIR/../../mods/scope-modes/hooks"
SLEEP_HELPER="$DIR/../../hooks/lib/merge-sleep-mode.sh"
MERGE_HELPER="$DIR/../../hooks/lib/merge-when-ready.sh"
SEND_AGAIN_CASES="$DIR/../../mods/scope-modes/tests/sendagain.test.ts"
SAYS_AGAIN='[Ss]end it again|[Ss]end (the|that|the same) (command|call) again|[Rr]un the same command again|[Tt]ry it again|refusal is not final|Send it in one of those two forms|do as it says|name it, as the first argument'
HELPER_CASES="  { at: 'merge-sleep-mode.sh', words: 'is not known. Nothing was merged. Run the same command again once that can be read or sleep mode is off.', worded: 'sleep' },
  { at: 'merge-sleep-mode.sh', words: 'Run the same command again once that can be asked or sleep mode is off.', worded: 'sleep' },
  { at: 'merge-sleep-mode.sh', words: 'or sleep mode is off, or have it approved first.', worded: 'bypass' },
  { at: 'merge-sleep-mode.sh', words: 'or run the same command again once sleep mode is off.', worded: 'bypass' },"
sleep_openings() {
  sed -n '/^export const SLEEP_OPENINGS = \[$/,/^\]/p' "$SLEEP_HOOKS/sendagain.ts" 2>/dev/null | sed -n "s/^  '\(.*\)',\$/\1/p"
}
openings_quoted() {
  local n=0 missing='' opening openings
  openings="$(sleep_openings)"
  while IFS= read -r opening; do
    [[ -n "$opening" ]] || continue
    n=$((n + 1))
    grep -F -q -- "\"$opening\"" "$RULES" || missing="$missing [$opening]"
  done <<< "$openings"
  if [[ $n -lt 3 ]]; then echo "only $n openings were read from the mod's sendagain.ts"
  elif [[ -n "$missing" ]]; then echo "not quoted in the agent rules:$missing"
  else echo ok; fi
}
CASE_FIELDS="s/^  { at: '\([^']*\)', words: '\([^']*\)'.*/\1|\2/p"
says_again_uncovered() {
  local n=0 helped=0 hit file line at words found hits cases
  hits="$(cd "$SLEEP_HOOKS" && grep -E -- "$SAYS_AGAIN" *.ts | grep -v -E '^[^:]+:[[:space:]]*(//|\*|/\*)' | grep -v -F 'never send it again' | grep -v '^sendagain\.ts:')
$(grep -E -- "$SAYS_AGAIN" "$SLEEP_HELPER" 2>/dev/null | grep -v -E '^[[:space:]]*#' | sed 's/^/merge-sleep-mode.sh:/')"
  cases="$(sed -n "$CASE_FIELDS" "$1")
$(sed -n "$CASE_FIELDS" <<< "$2")"
  while IFS= read -r hit; do
    [[ -n "$hit" ]] || continue
    file="${hit%%:*}"
    line="${hit#*:}"
    n=$((n + 1))
    [[ "$file" != merge-sleep-mode.sh ]] || helped=$((helped + 1))
    found=''
    while IFS='|' read -r at words; do
      [[ -n "$at" && -n "$words" ]] || continue
      if [[ "$at" == "$file" && "$line" == *"$words"* ]]; then found=1; break; fi
    done <<< "$cases"
    [[ -n "$found" ]] || echo "$file: ${line:0:140}"
  done <<< "$hits"
  [[ $((n - helped)) -ge 10 ]] || echo "only $((n - helped)) hook lines that say to send a call again were found"
  [[ $helped -ge 4 ]] || echo "only $helped lines of the merge helper's sleep mode file that say to run the command again were found"
}
helper_cases_worded() {
  local n=0 at words worded line opening openings opens stops
  openings="$(sleep_openings)"
  stops="$(grep -F -- 'stop 1 "' "$SLEEP_HELPER" 2>/dev/null)"
  while IFS= read -r line; do
    [[ -n "$line" ]] || continue
    n=$((n + 1))
    opens=''
    while IFS= read -r opening; do
      [[ -n "$opening" && "${line#*stop 1 \"}" == "$opening"* ]] && opens=1
    done <<< "$openings"
    [[ -n "$opens" ]] || echo "a stop of the merge helper's sleep mode file opens with none of sleep mode's openings: ${line:0:120}"
  done <<< "$stops"
  [[ $n -ge 3 ]] || echo "only $n stops were read from the merge helper's sleep mode file"
  while IFS='|' read -r at words worded; do
    [[ -n "$words" ]] || continue
    line="$(grep -F -- "$words" "$SLEEP_HELPER" 2>/dev/null)"
    case "$worded" in
      sleep) [[ "$line" == *'stop 1 "'* ]] || echo "not one of the file's own stops: $words" ;;
      bypass) [[ "$line" != *'stop 1 "'* && ( "$line" == BY_SLEEP_AGAIN=* || "$line" == *'bypass_refuse "'* ) ]] || echo "not handed to the helper's bypass refusal: $words" ;;
      *) echo "a case names neither kind of wording: $words" ;;
    esac
  done <<< "$(sed -n "s/^  { at: '[^']*', words: '\([^']*\)', worded: '\([^']*\)'.*/merge-sleep-mode.sh|\1|\2/p" <<< "$HELPER_CASES")"
  grep -q -F -- 'bypass_refuse(){ stop 1 "Stopped: GitHub refused the merge of ' "$MERGE_HELPER" 2>/dev/null || echo "the helper's bypass refusal no longer opens as the helper's own, so whether a sleeping session may follow it has to be decided again"
}
check "#6116 the agent rules quote every opening the mod takes as sleep mode's own" "$(openings_quoted)"
check "#6116 every sleep mode line that says to send a call again has its case, in the mod's sendagain test or beside this check" "$(uncovered="$(says_again_uncovered "$SEND_AGAIN_CASES" "$HELPER_CASES")"; [[ -z "$uncovered" ]] && echo ok || echo "no case for: $uncovered")"
check "#6116 a line that says to send a call again and has no case is found, in the mod's hooks and in the merge helper's sleep mode file" "$(uncovered="$(says_again_uncovered /dev/null '')"; [[ "$uncovered" == *'deploynight.ts: '* && "$uncovered" == *'nightdatabase.ts: '* && "$uncovered" == *'merge-sleep-mode.sh: '* ]] && echo ok || echo 'a line with no case was not reported')"
check "#6116 each stop the merge helper's sleep mode file words itself opens as sleep mode's own, and what it hands to the bypass refusal stays the helper's" "$(said="$(helper_cases_worded)"; [[ -z "$said" ]] && echo ok || echo "$said")"
# claude-config#3173: the Slack drafts gate names one route in some of its refusals, the no network
# wrapper, and Dan decided on 2026-11-18 that a command run under it passes. The rules say a
# refusal that names that route may be run again that way, and only then.
check "#3173 agent rules let a refused command be run again under the no network wrapper when the refusal says so" "$(has "$RULES" 'when the refusal itself says the command may be run again under the no network wrapper')"
check "#3173 agent rules keep a refusal that names no such route final" "$(has "$RULES" 'A refusal that names no such route stays final')"
# The gate passes the wrapper only as the whole of a call, after nothing but a cd and with nothing
# after its command, so the rules say how the second run is made and where a filter goes.
check "#3173 agent rules say the run under the wrapper is a call of its own, after only a cd" "$(has "$RULES" 'in a call of its own, with the path it names as the first word of that command and nothing before it but a cd')"
check "#3173 agent rules say nothing follows the wrapped command in that call" "$(has "$RULES" 'nothing after that command but its output sent to a file (no pipe, no second command, no second line)')"
check "#3173 agent rules say a filter or a second step goes inside the wrapped command" "$(has "$RULES" 'A filter or a second step goes inside the wrapped command')"
# A call is resent only after a hold the agent may decide; any other hold is reported like a refusal.
check "#3028 only a hold that is the agent's to decide is resent" "$(has "$RULES" 'A hold that is yours to decide, you decide')"
check "#3028 a hold the brief does not cover is reported, not decided" "$(has "$RULES" 'is not yours to decide: stop and report it like any other refusal')"
# An agent that reads a hold as a refusal hands back with its work unfinished, and the area check can
# hold a resent command again under a new id, so the rules say whose a hold is and that both are its own.
check "#4339 agent rules say a hold is not a refusal" "$(has "$RULES" 'The first is a hold, which is not a refusal')"
check "#4339 agent rules make an area check hold on a command the agent's own to answer" "$(has "$RULES" 'An area check hold, on an edit or a command, is yours to answer')"
check "#4339 agent rules answer a second hold of the resent call the same way" "$(has "$RULES" 'answer a new hold on the resent call, under a new id, the same way')"
check "#4339 agent rules hand back a hold that should be restructured, naming it" "$(has "$RULES" 'hand back naming the hold')"

# claude-config#3390: measured on 2026-11-21, of 1,102 builder runs that made a commit, 11 loaded
# the skill the test first rule named, while 509 wrote a test, ran it and saw it fail before the
# fix. The rule holds without the skill, so it asks for the behaviour itself, in the words of the
# check the orchestrator runs on a report ("its claim that the test failed first"), and names no
# skill a builder does not load.
check "#3390 agent rules ask for a test seen to fail before the code is edited" "$(has "$RULES" 'Test first: write the test, run it, and see it fail before you edit the code it covers.')"
check "#3390 agent rules name no skill for working test first" "$(grep -F -q -- 'superpowers:test-driven-development' "$RULES" && echo 'still names superpowers:test-driven-development' || echo ok)"
# Measured on 2026-11-23 on the personal MacBook: 74% of builds that changed a test and its code ran
# the test and saw it fail first, while the orchestrator checked that claim after about 1 hand back
# in 100. So the builder keeps the failing run as red.txt and the orchestrator reads it, rerunning
# only when it is missing or names no new test. Dan, 2026-11-24, by picker: "3.2.1 Make the change
# (Recommended)".
check "#3390 agent rules say to save the failing run as red.txt in the working folder" "$(has "$RULES" 'as `red.txt` in your working folder')"
check "#3390 agent rules say red.txt must name the new test or case" "$(has "$RULES" 'must name the new test or case')"
review_step="$(section "## 5. When an agent reports" | grep '^1\. ')"
before_put_back="${review_step%%git checkout origin/main*}"
text_has() { grep -F -q -- "$2" <<< "$1" && echo ok || echo "$3"; }
check "#3390 the review step reads the agent's red.txt" "$(text_has "$review_step" 'read its `red.txt`' 'step 1 does not read red.txt')"
check "#3390 the review step reruns only when red.txt is missing or names no new test" "$(text_has "$review_step" 'only when `red.txt` is missing or does not name the new test' 'no rerun condition on red.txt')"
check "#3390 the review step reads red.txt before it reruns" "$(text_has "$before_put_back" 'red.txt' 'red.txt is not read before the put back')"
check "#3028 every brief, a reviewer's included, starts with the agent rules" "$(has "$SKILL" '1. `Read ~/.claude/skills/orchestrate/agent-rules.md before anything else and follow it.`')"
check "#3028 the brief parts apply to a reviewer's brief too" "$(has "$SKILL" 'Every brief has exactly these parts')"

# claude-config#3095: measured on 2026-11-16, the Chrome navigate tool refuses about:blank, so a
# tab cannot be blanked before it is closed, and a clicked link can open a new tab inside the
# session's shared tab group, where the agent can act on it and has to close it. A brief written
# that day got both wrong, so the rules every browser agent reads say both.
check "#3095 agent rules say navigate refuses about:blank" "$(has "$RULES" '`navigate` refuses `about:blank`')"
check "#3095 agent rules say tabs_close_mcp alone finishes a tab" "$(has "$RULES" '`tabs_close_mcp` alone finishes a tab')"
check "#3095 agent rules say a clicked link can open a tab in the shared group" "$(has "$RULES" 'A link you click can open a new tab, and that tab lands in the shared tab group')"
check "#3095 agent rules say to list tabs before and after a click that may open one" "$(has "$RULES" 'call `tabs_context_mcp` just before any click that may open a tab and again just after it')"
check "#3095 agent rules say to close every tab the agent did not mean to open" "$(has "$RULES" 'close with `tabs_close_mcp` every tab that appeared between the two lists that you did not mean to open')"
check "#3095 agent rules say to finish by closing every tab the agent opened" "$(has "$RULES" 'close every tab you opened')"
check "#3095 the tabs_context_mcp prohibition carries the one exception" "$(has "$RULES" 'except to close a tab your own click opened')"

# claude-config#3542: on the night of 2026-11-23 the orchestrator restated these rules by hand in every
# brief, one brief left one out, and that agent pushed past a lessons review finding with the review's
# read key. Each now lives once in the agent rules, and a brief names only what is particular to its
# item. Each check matches a phrase only that rule writes, so a later trim cannot drop one in silence.
check "#3542 agent rules forbid the lessons review's read key" "$(has "$RULES" "Never use the lessons review's read key")"
check "#3542 agent rules say a finding judged not real is handed back and the push waits" "$(has "$RULES" 'hand it back, and the push waits')"
# The load is read by whoever pushes. The session pushes and a builder does not, so the rule lives
# in the skill's push step and not in the agent rules.
check "#3542 the skill reads the load before a push against the run's limit" "$(has "$SKILL" 'run `uptime` before each push')"
check "#4358 agent rules no longer tell a builder to read the load before a push it does not make" "$(grep -F -q -- 'run `uptime` before each push' "$RULES" && echo 'agent rules still read the load before a push' || echo ok)"
check "#3542 agent rules run only the brief's suites, one at a time, on a quiet Mac" "$(has "$RULES" 'unless your brief says the Mac must stay quiet')"
check "#3542 agent rules leave an hour long count to the main session" "$(has "$RULES" 'An hour long count')"
check "#3542 agent rules let an agent decide an area check hold, never by restructure" "$(has "$RULES" 'never `restructure`')"
check "#3542 agent rules stop for Dan before any allowlist or exemption entry" "$(has "$RULES" 'add an allowlist or exemption entry')"
check "#3542 agent rules forbid an amend or a force push" "$(has "$RULES" 'Never amend a commit or force push')"
check "#3542 agent rules point a no verdict refusal at its one home" "$(has "$RULES" 'One unchanged resend after no verdict')"
check "#3542 agent rules never count refusals their own way" "$(grep -i -F -q -- 'refused twice' "$RULES" && echo 'says refused twice, which the no verdict rule does not' || echo ok)"
briefs="$(section "## 3. Briefs")"
check "#3542 a brief names only what is particular to its item" "$(text_has "$briefs" 'a brief names only what is particular to its item' 'section 3 does not limit a brief to its item')"
check "#3542 a brief never restates a shared rule" "$(text_has "$briefs" 'never restates a shared rule' 'section 3 does not forbid restating a shared rule')"

# claude-config#3974: on 2026-11-30 a restart of the personal MacBook emptied the scratchpad about
# four and a half hours into a count whose finished results were held there, and it began again from
# nothing. The rule keeps those results under the notes folder and lives once, in the agent rules;
# the Scope rule and the brief's working folder part point at it. The keep rules' own numbers are
# read from keep_rules.py, so the rule cannot drift from what the daily clean up does.
check "#3974 agent rules keep a long count's finished results under the working folder, never the scratchpad" "$(has "$RULES" 'keeps the results it has finished, the part that costs hours to make again, in a folder under your working folder')"
check "#3974 agent rules send only what a count can rebuild in minutes to the scratchpad" "$(has "$RULES" 'Only what it can rebuild in minutes')"
check "#3974 agent rules have a count's usage text name its two folders apart" "$(has "$RULES" 'usage text names the two folders apart')"
KEEP="${ORCHESTRATE_KEEP_RULES:-$DIR/../../hooks/lib/keep_rules.py}"
quiet="$(sed -n 's/^QUIET_DAYS = \([0-9][0-9]*\).*/\1/p' "$KEEP" 2>/dev/null)"
said_days="$(sed -n 's/.*has been written within the last \([0-9][0-9]*\) days.*/\1/p' "$RULES" 2>/dev/null)"
said_days="${said_days%%$'\n'*}"
check "#3974 agent rules state the clean up's quiet days as keep_rules.py sets them" "$([ -n "$quiet" ] && [ -n "$said_days" ] && [ "$quiet" = "$said_days" ] && echo ok || echo "keep_rules.py says ${quiet:-nothing}, the agent rules say ${said_days:-nothing}")"
bulky="$(sed -n 's/^BULKY_BYTES = \([0-9][0-9 *]*\)$/\1/p' "$KEEP" 2>/dev/null)"
[ -n "$bulky" ] && bulky=$(( bulky ))
said_mb="$(sed -n 's/.*folder inside a working folder that takes \([0-9][0-9]*\) MB or more.*/\1/p' "$RULES" 2>/dev/null)"
said_mb="${said_mb%%$'\n'*}"
check "#3974 agent rules state the clean up's size floor as keep_rules.py sets it" "$([ -n "$bulky" ] && [ -n "$said_mb" ] && [ "$bulky" = "$(( said_mb * 1048576 ))" ] && echo ok || echo "keep_rules.py says ${bulky:-nothing} bytes, the agent rules say ${said_mb:-nothing} MB")"
rules_scope="$(awk '$0 == "## Scope" { on = 1; next } on && /^## / { exit } on { print }' "$RULES" 2>/dev/null)"
check "#3974 the Scope rule's scratchpad sentence points at the count exception" "$(text_has "$rules_scope" 'The one exception is the finished results of a long count' 'the Scope rule sends everything bulky to the scratchpad with no exception named')"
check "#3974 the brief's working folder part points at the agent rules for a count's results" "$(text_has "$briefs" 'stay under the working folder whoever runs the count, as `agent-rules.md` says under Building' 'section 3 does not point at the count rule')"
in_rules="$(grep -c -F -- 'Only what it can rebuild in minutes' "$RULES" 2>/dev/null)"
in_skill="$(grep -c -F -- 'Only what it can rebuild in minutes' "$SKILL" 2>/dev/null)"
check "#3974 the count rule lives once, in the agent rules" "$([ "$in_rules" = "1" ] && [ "$in_skill" = "0" ] && echo ok || echo "agent rules hold it ${in_rules:-no} times, the skill ${in_skill:-no} times")"

# claude-config#2563: the merge command written in the skill and in the global rules must carry
# every argument the helper's usage marks required, say it runs from inside a checkout, and say how
# the merge method is chosen. Required is read from the helper's own usage line: a token outside [].
HELPER="${MERGE_HELPER:-$DIR/../../hooks/lib/merge-when-ready.sh}"
GLOBAL_RULES="${GLOBAL_RULES_FILE:-$DIR/../../CLAUDE.md}"
usage_line="$(grep -m1 'echo "usage: ' "$HELPER")"
required="$(printf '%s' "$usage_line" | sed 's/.*\$SELF //; s/".*//; s/\[[^]]*\]//g')"
case "$required" in
  *[![:space:]]*) parsed=ok ;;
  *) parsed="none parsed from: $usage_line" ;;
esac
check "#2563 the helper's usage names a required argument" "$parsed"
# ok when the text holds the words, else the reason given. Matched with case, never a pipe into
# grep -q, which can stop reading early and fail the pipeline under pipefail.
holds() { case "$1" in *"$2"*) echo ok ;; *) echo "$3" ;; esac; }
for f in "$SKILL" "$GLOBAL_RULES"; do
  cmd_line="$(grep -m1 -F 'merge-when-ready.sh' "$f")"
  for tok in $required; do
    case "$tok" in
      "<pr>") want='merge-when-ready.sh <' ;;
      *) want="$tok" ;;
    esac
    check "#2563 $(basename "$(dirname "$f")")/$(basename "$f") command carries required $tok" "$(holds "$cmd_line" "$want" "missing $want")"
  done
  check "#2563 $(basename "$f") says it runs from inside a checkout" "$(holds "$cmd_line" 'inside a checkout' 'no checkout requirement')"
  method="$(holds "$cmd_line" '--squash' 'no merge method rule')"
  [ "$method" = ok ] && method="$(holds "$cmd_line" 'its history uses' 'no merge method rule')"
  check "#2563 $(basename "$f") names the merge method and how it is chosen" "$method"
done

# claude-config#3317: on 2026-11-19 two sessions, one on each Mac, built the same fix, because a
# branch in a local worktree is invisible to the other Mac and nothing on the issue said it was
# taken. A build item from an issue is claimed on the issue, by claim-issue.sh, before its builder
# is dispatched, and released when it ends without closing the issue.
claiming="$(section "### Claiming an issue before its builder starts")"
check "#3317 the skill holds the claiming section" "$(holds "$claiming" 'claim-issue.sh' 'no claiming section naming claim-issue.sh')"
check "#3317 the claim command is written out" "$(holds "$claiming" 'bash ~/.claude/skills/orchestrate/claim-issue.sh claim <owner/repo> <issue number> <branch>' 'no claim command')"
check "#3317 the claim goes up before the dispatch" "$(holds "$claiming" 'before its builder is dispatched' 'no before the dispatch')"
check "#3317 a builder is dispatched on exit 0 only" "$(holds "$claiming" 'Dispatch on exit 0 only' 'no exit 0 rule')"
check "#3317 a held item is not started and the board says who holds it" "$(holds "$claiming" '`held by <who>`' 'no held by board wording')"
check "#3317 a failed check is not read as free" "$(holds "$claiming" 'nothing was claimed' 'no could not check rule')"
check "#3317 the release command is written out" "$(holds "$claiming" 'bash ~/.claude/skills/orchestrate/claim-issue.sh release <owner/repo> <issue number> <branch>' 'no release command')"
check "#3317 a read only item needs no claim" "$(holds "$claiming" 'needs no claim' 'no read only exemption')"
# claude-config#3788: a pull request holds an issue only when it is built for it. The skill says
# which pull requests those are, and that a `mentioned, not held` line is no reason to hold back.
check "#3788 the skill says which pull requests hold an issue" "$(holds "$claiming" 'the open pull requests built for it' 'no built for wording')"
check "#3788 the skill says a mention is a note that holds nothing" "$(holds "$claiming" '`mentioned, not held`' 'no mentioned, not held wording')"
# claude-config#3804: two sessions on one Mac are two claimants. The skill says what a session is
# to the script and that it is the same one after a compaction, that ALREADY CLAIMED
# means this session's own claim, what makes a branch under the claimed name this session's, and
# how a claim that names no session is taken over on purpose.
check "#3804 the skill says what identifies the claiming session" "$(holds "$claiming" 'CLAUDE_CODE_SESSION_ID' 'no word of what identifies a session')"
check "#3804 the skill says a session is the same after a compaction" "$(holds "$claiming" 'it is the same after a compaction, and a new one after a `/clear`' 'no word of a compaction')"
# A restart is said as far as it was measured, and no further: the transcript went on under one
# id, and the variable the script reads was not read in a restarted session (the lessons review of
# the second round of review fixes).
check "#3804 the skill says what was measured after a restart, and what was not" "$(holds "$claiming" 'the variable itself was not read in a restarted session' 'no word that the variable was not read after a restart')"
check "#3804 the skill says what a restarted session meets if its id changed" "$(holds "$claiming" 'A restarted session that is told `HELD` by a claim it posted has been given a new id' 'no word of a restarted session held by its own claim')"
check "#3804 the skill says ALREADY CLAIMED is this session's own claim" "$(holds "$claiming" "\`ALREADY CLAIMED\` is this session's own claim" 'no word that ALREADY CLAIMED is this session alone')"
check "#3804 the skill says another session on the same Mac is held" "$(holds "$claiming" 'another session on the same Mac' 'no word of two sessions on one Mac')"
check "#3804 the skill says what makes a branch under the claimed name this session's" "$(holds "$claiming" 'accounts for it' 'no word of what makes a branch this session own')"
check "#3804 the skill says how a claim with no session recorded is taken over" "$(holds "$claiming" 'no session recorded' 'no word of a claim with no session recorded')"
check "#3804 the skill says a session id that cannot be read stops the claim" "$(holds "$claiming" 'cannot read its session' 'no word of an unreadable session id')"
# The review of that change: taking over a claim with no session recorded is a word of its own,
# never what a plain release does (Finish runs release for every claim, so a release that took
# claims over would do it by accident), and a session that is not the claimant is held by the
# claimant's pushed branch or open pull request for as long as either is up, not only until the
# claim goes stale.
check "#3804 the take over command is written out" "$(holds "$claiming" 'bash ~/.claude/skills/orchestrate/claim-issue.sh takeover <owner/repo> <issue number> <branch> "<reason>"' 'no take over command')"
check "#3804 the skill says a plain release never ends a claim with no session recorded" "$(holds "$claiming" '`release` never ends a claim with no session recorded' 'no word that release leaves such a claim alone')"
check "#3804 the skill says a release that ended nothing for that reason exits 1" "$(holds "$claiming" 'answers `NOT RELEASED`, exit 1' 'no word that NOT RELEASED is exit 1')"
# The second review of that change: that answer is the one a session with no claim of its own on
# the branch gets. With one, the release ends that claim alone and says the other still stands.
check "#3804 the skill says which session gets NOT RELEASED" "$(holds "$claiming" 'Under one from this Mac, where this session has no claim of its own on that branch, it posts nothing' 'no word of which session is answered NOT RELEASED, under which claim')"
check "#3804 the skill says the other Mac's claim changes nothing in what a release answers" "$(holds "$claiming" 'A claim from the other Mac changes nothing in what `release` answers' 'no word of a release under the other Mac claim')"
check "#3804 the skill says a release beside this session's own claim ends that claim alone" "$(holds "$claiming" 'Where it has one, it releases that claim alone, answers `RELEASED`, exit 0, and says the claim with no session recorded still stands' 'no word of a release beside the session own claim')"
check "#3804 the skill says a branch or pull request holds a session that is not the claimant for as long as it is up" "$(holds "$claiming" 'for as long as it is up' 'no word of how long a pushed branch holds')"
check "#3804 the skill says no command lets a session that is not the claimant through" "$(holds "$claiming" 'no command of this script lets it through' 'no word that nothing lets another session through')"
check "#3804 Finish says what a NOT RELEASED answer means" "$(holds "$finish" '`NOT RELEASED`' 'Finish does not say what a NOT RELEASED answer means')"
check "#3804 Finish never takes a claim over to clear it" "$(holds "$finish" '`takeover` is never part of finishing' 'Finish does not say takeover is never part of finishing')"
# claude-config#4515: a claim's short name matches nothing ListAgents prints, so a peer messaged the
# wrong session. The skill passes this session's ListAgents ref to the claim, says why a script
# cannot read it, and keeps the session's name and title off the public issue.
check "#4515 the claim command passes this session's ListAgents ref" "$(holds "$claiming" 'claim-issue.sh claim <owner/repo> <issue number> <branch> <ref>' 'no ref in the claim command')"
check "#4515 the skill says where the ref is read" "$(holds "$claiming" 'the hex digits in brackets on the first line `ListAgents` prints' 'no word of where the ref comes from')"
check "#4515 the skill says a script cannot read the ref for itself" "$(holds "$claiming" 'A script cannot read the ref for itself' 'no word of why the ref is passed in')"
check "#4515 the skill keeps the session's name and title off the issue" "$(holds "$claiming" "never the session's name or title" 'no word that the title stays off the public issue')"
check "#4515 the skill says what a claim with no ref tells a peer" "$(holds "$claiming" 'so a peer comments on the issue instead' 'no word of a claim with no ref')"
check "#3804 the skill says a take over ends this session's own claim on that branch with it" "$(holds "$claiming" "this session's own claim on that branch, if it has one, ends with it" 'no word that a take over ends the caller own claim on the branch too')"
# claude-config#4754: a session can build one issue on more than one branch. The skill says each
# branch is claimed before its builder starts, that only a claim call adds a branch, and that a
# release ends one branch's claim.
check "#4754 the skill says each branch of one issue is claimed before its builder" "$(holds "$claiming" 'claims each branch before that branch'"'"'s builder is dispatched' 'no word of claiming each branch of one issue')"
check "#4754 the skill says the second claim adds the branch to the session's claim" "$(holds "$claiming" 'answers `CLAIMED` and adds the branch to the session'"'"'s claim' 'no word that a second claim adds its branch')"
check "#4754 the skill says a branch joins only by its own claim call" "$(holds "$claiming" 'A branch joins only by its own `claim` call, never from its name' 'no word that a branch never joins from its name')"
check "#4754 the skill says a release ends one branch's claim" "$(holds "$claiming" '`release` names one branch and ends that branch'"'"'s claim alone' 'no word that a release ends one branch alone')"
check "#3317 the board states include held by" "$(holds "$(section "## 4. While agents run")" '`held by <who>`' 'no held by state')"
check "#3317 Finish releases claims left standing" "$(holds "$finish" 'claim-issue.sh release' 'Finish does not release claims')"
check "#3317 the script the skill names is there and executable" "$([ -x "$DIR/claim-issue.sh" ] && echo ok || echo "$DIR/claim-issue.sh missing or not executable")"

# claude-config#3932: a reviewer on a detached head cannot test a merge of main, which the design
# round guard holds there and lets through on a named branch, so a brief puts a reviewer's worktree
# on a throwaway named branch and says why.
check "#3932 a reviewer's worktree goes on a throwaway named branch, never a detached head" "$(holds "$briefs" 'on a throwaway named branch (`review/<pull request or issue number>-<round>-throwaway`), never a detached head' 'section 3 does not put a reviewer worktree on a throwaway named branch')"
check "#3932 the rule gives its reason: the guard holds a test merge of main on a detached head" "$(holds "$briefs" 'The design round guard holds a test merge of main (`git merge --no-ff --no-commit origin/main`) on a detached head' 'section 3 gives no reason for the named branch')"
check "#3932 the rule says the same merge goes through on a named branch" "$(holds "$briefs" 'lets the same merge through on a named branch' 'section 3 does not say the merge goes through on a named branch')"

# claude-config#4180: a dispatched agent cannot ask Dan which of two versions to build, so an item
# that builds something goes out twice, the builder's brief names the version he picked, and the
# builder claims under the dispatch the session recorded before it changes anything.
twice="$(section "### An item that builds something is dispatched twice")"
check "#4180 the first dispatch hands back both versions, each with its size, risk and ceiling" "$(holds "$twice" 'hand back both versions of the job, the one asked for and the deeper one, each with its size, its risk and its ceiling' 'no first dispatch that hands back both versions')"
check "#4180 the first dispatch builds nothing" "$(holds "$twice" 'It builds nothing' 'the first dispatch is not said to build nothing')"
check "#4180 the build waits for the pick" "$(holds "$twice" "after Dan's pick" 'the second dispatch is not said to follow his pick')"
check "#4180 the session records the dispatch before it sends the builder" "$(holds "$twice" 'Before sending the builder, record the dispatch with `mcp__bigger-is-better__dispatch`' 'no dispatch recorded before the builder is sent')"
check "#4180 the skill says what nobody at the prompt means, in the bigger is better skill's words" "$(holds "$twice" '"Build as asked, save the offer"' 'the two step dispatch does not say what happens with nobody at the prompt')"
check "#4180 with nobody at the prompt the item is dispatched once" "$(holds "$twice" 'is dispatched once, to build the version asked for' 'nobody at the prompt is not said to mean one dispatch')"
check "#4180 the skill names the rule an agent works under, in the bigger is better skill's words" "$(holds "$twice" '"Agents propose, you pick"' 'the agents case is not named')"
check "#4180 a brief has a named part for the picked version" "$(holds "$briefs" '8. For a `build` item only: the picked version, under the heading `PICKED VERSION`' 'section 3 has no part for the picked version')"
check "#4180 the picked version part names the claim the builder makes" "$(holds "$briefs" 'mcp__bigger-is-better__claim' 'the picked version part does not name the claim')"
check "#4180 agent rules: a builder claims before its first change" "$(has "$RULES" 'before your first change, call `mcp__bigger-is-better__claim`')"
# claude-config#4722: the guard places a claim by the checkout its path is in, so a claim made
# before the worktree's folder is on disk was kept for the main checkout. The builder claims once
# the worktree is made, names its folder, and sends the claim again after the one refusal that
# says the path is not on disk yet.
check "#4722 agent rules: a builder claims once its worktree is made" "$(has "$RULES" 'Once your worktree is made, and before your first change, call `mcp__bigger-is-better__claim`')"
check "#4722 agent rules: the claim's path is the worktree's folder" "$(has "$RULES" 'and `path`, your worktree'"'"'s folder')"
check "#4722 agent rules: a claim refused for a path not on disk is sent again once the worktree is made" "$(has "$RULES" 'A refusal that says the path is not on disk yet is not a refusal of the job: make the worktree, then send the claim again with its folder as the path')"
check "#4722 agent rules: any other refused claim still means hand back" "$(has "$RULES" 'If the claim is refused for any other reason, build nothing and hand back both versions')"
check "#4722 the skill says the builder claims once its worktree is made" "$(holds "$twice" 'the builder claims under that record once its worktree is made' 'the two step dispatch does not say the claim follows the worktree')"
check "#4722 the skill no longer calls the claim the builder's first call" "$(grep -q -F 'first call' <<< "$twice$briefs" && echo 'the skill still says first call' || echo ok)"
check "#4722 the picked version part hands the builder the claim in that order" "$(holds "$briefs" 'Once your worktree is made, and before your first change, call `mcp__bigger-is-better__claim` with issue <number> and your worktree'"'"'s folder as the path.' 'the picked version part does not put the worktree before the claim')"
check "#4180 agent rules: a refused claim means build nothing and hand back both versions" "$(has "$RULES" 'build nothing and hand back both versions')"
check "#4180 agent rules: a builder builds the picked version and no other" "$(has "$RULES" 'Build that version and no other')"
# claude-config#4185: the guard refuses a first change made with no pass, so the looser rule of
# #4180 (a brief with no picked version part meant no claim, and the builder built as briefed) is
# gone. Every builder claims, a brief with no picked version part stops its builder, a build item
# has an issue before its builder starts, and one investigating agent may hand back several items,
# each picked on its own.
HEAD_FILE="${ORCHESTRATE_BUILDER_HEAD:-$DIR/builder-type-head.md}"
check "#4185 agent rules: every builder claims, whatever its brief says" "$(has "$RULES" 'Every builder claims, whatever its brief says')"
check "#4185 agent rules: a brief with no picked version part means build nothing and hand back" "$(has "$RULES" 'Where your brief has no `PICKED VERSION` part, or the part names no issue to claim under, build nothing and hand back the same way')"
check "#4185 agent rules no longer tell a builder to make no claim" "$(grep -q -F 'make no claim' "$RULES" && echo 'agent rules still say to make no claim' || echo ok)"
check "#4185 agent rules say what a builder does where the guard is not loaded in its session" "$(has "$RULES" 'the guard is not loaded in your session and no claim can be made')"
check "#4185 the builder type's head carries the strict rule" "$(has "$HEAD_FILE" 'A brief with no `PICKED VERSION` part, or a claim refused for any reason but a path not on disk yet (make the worktree and claim again), means you change no file and hand back both versions of the job, whatever else the brief says')"
# The head and the agent rules say one thing of a claim refused for a path not on disk yet: it is
# no refusal of the job, and the claim is sent again once the worktree is made.
check "#4722 agent rules: a claim refused for a path not on disk yet is no refusal of the job" "$(has "$RULES" 'A refusal that says the path is not on disk yet is not a refusal of the job: make the worktree, then send the claim again')"
check "#4722 the builder type's head sends a claim refused for a path not on disk yet again, as the agent rules do" "$(has "$HEAD_FILE" 'a path not on disk yet (make the worktree and claim again)')"
check "#4722 the builder type's head no longer calls every refused claim a refused job" "$(grep -q -F 'or a claim the guard refuses, means you change no file' "$HEAD_FILE" && echo 'the head still stops a builder at any refused claim' || echo ok)"
check "#4185 the builder type's head points at the agent rules for the claim" "$(has "$HEAD_FILE" 'claim the version your brief'"'"'s `PICKED VERSION` part names with `mcp__bigger-is-better__claim`')"
check "#4185 the skill no longer sends a builder with no dispatch recorded" "$(grep -q -i -F 'no dispatch is recorded' <<< "$twice$briefs" && echo 'the skill still has a builder sent with no dispatch recorded' || echo ok)"
check "#4185 the skill no longer has a builder make no claim" "$(grep -q -i -e 'makes no claim' -e 'make no claim' <<< "$twice$briefs" && echo 'the skill still has a builder that makes no claim' || echo ok)"
check "#4185 the skill says no builder is sent without a dispatch record" "$(holds "$twice" 'no builder is sent without one' 'the two step dispatch does not say every builder has a dispatch record')"
check "#4185 a build item has an issue before its builder starts" "$(holds "$twice" 'A build item always has a GitHub issue before its builder starts' 'no step that files an issue first')"
# The words the dispatch tool refuses an item with no issue in have one home, the guard's own code.
file_first="file an issue for the item first"
check "#4185 the guard refuses a dispatch that names no issue in words that say to file one first" "$(grep -q -F -- "$file_first" "$DIR/../../mods/bigger-is-better/hooks/agents.ts" 2>/dev/null && echo ok || echo "no '$file_first' in the bigger is better mod's hooks/agents.ts")"
check "#4185 the skill says what the dispatch tool tells a session that names no issue" "$(holds "$twice" "$file_first" 'the skill does not give the words a dispatch with no issue is refused in')"
check "#4185 one investigating agent may hand back several small items of one repository" "$(holds "$twice" 'One investigating agent may hand back both versions for several small items of one repository' 'no word of one agent investigating several items')"
check "#4185 each of those items gets its own offer and its own picker" "$(holds "$twice" 'Each item then gets its own offer and its own picker' 'no one picker per item rule')"
check "#4185 a pick on one item passes no builder of another" "$(holds "$twice" 'a pick on one item passes no builder of another' 'no word that a pick on one item passes no builder of another')"
check "#4185 with nobody at the prompt the dispatch is recorded under the release" "$(holds "$twice" 'record the dispatch under `released`' 'nobody at the prompt is not dispatched under the release route')"
check "#4185 away mode at the prompt releases nothing until scope modes takes it from Dan alone" "$(holds "$twice" 'releases nothing until scope modes takes that switch from Dan alone (claude-config#5019)' 'no word of away mode at the prompt')"
check "#4185 every build brief carries the picked version part and its claim line" "$(holds "$briefs" 'Every `build` brief carries this part and its claim line' 'section 3 does not say every build brief carries the part')"
# The reviewer branch's shape has one home, the guard's own constant. The brief spells the same.
shape="$(sed -n "s/^export const REVIEWER_BRANCH_SHAPE = '\(.*\)'\$/\1/p" "$DIR/../../mods/bigger-is-better/hooks/agents.ts" 2>/dev/null)"
check "#4180 the guard holds the shape of a reviewer's branch" "$([ -n "$shape" ] && echo ok || echo "no REVIEWER_BRANCH_SHAPE in the bigger is better mod's hooks/agents.ts")"
check "#4180 the brief spells a reviewer's branch as the guard holds it" "$([ -n "$shape" ] && holds "$briefs" "on a throwaway named branch (\`$shape\`)" "section 3 does not spell the reviewer branch as the guard holds it: $shape")"

# claude-config#4011: one check on pull request 3728 failed on every head for four days while four
# fix rounds and four reviews passed over it, because the push gates on the Mac run only a share of
# the suites and nothing said to read the checks on GitHub. The session reads the pushed head's
# checks after every push, scoped to that head, and every reviewer reports them.
checks_heading='### Reading a pull request'"'"'s checks after every push'
checks_rule="$(section "$checks_heading")"
reports="$(section "## 5. When an agent reports")"
check "#4011 the skill holds the section on reading checks exactly once" "$([ "$(grep -c -x -F -- "$checks_heading" "$SKILL" 2>/dev/null)" = "1" ] && echo ok || echo "the section is missing or repeated")"
check "#4011 a step of section 5 reads the checks of the head the session pushed" "$(holds "$reports" 'Read the checks of the head you pushed' 'section 5 has no step reading the pushed head checks')"
check "#4011 the step reads them again after every later push, a fix round's included" "$(holds "$reports" "again after every later push to the pull request, each fix round's push included" 'section 5 does not read the checks after every push')"
# No pipeline: grep stops at its own first match, and the line number is cut off in the shell.
check_step="$(grep -n -m 1 -F 'Read the checks of the head you pushed' <<< "$reports")"
check_step="${check_step%%:*}"
review_step_n="$(grep -n -m 1 -F 'Review the full diff of the local branch' <<< "$reports")"
review_step_n="${review_step_n%%:*}"
open_step_n="$(grep -n -m 1 -F 'Open the pull request yourself' <<< "$reports")"
open_step_n="${open_step_n%%:*}"
# The review comes before the first push because a fix pushed after the opening starts every check
# again. The checks are still read once the pull request is open, and the two checks after this one
# hold that a failing check goes back as a must fix and that its fix is reviewed.
check "#4358 the diff is reviewed before the pull request opens, and the checks are read once it is open" "$([ -n "$check_step" ] && [ -n "$review_step_n" ] && [ -n "$open_step_n" ] && [ "$review_step_n" -lt "$open_step_n" ] && [ "$open_step_n" -lt "$check_step" ] && echo ok || echo "review step line '${review_step_n}', opening step line '${open_step_n}', checks step line '${check_step}'")"
check "#4011 a failing check goes back to the agent as a must fix" "$(holds "$reports" 'A failing check goes back to the same agent as a must fix' 'section 5 does not send a failing check back')"
check "#4358 the fix for a failing check is reviewed before it is pushed" "$(holds "$reports" 'its fix is reviewed as step 2 says before you push it' 'section 5 pushes the fix for a failing check unreviewed')"
check "#4358 the review step has the agent commit again without pushing" "$(holds "$reports" 'it commits again without pushing' 'the review step does not say the agent commits without pushing')"
check "#4011 the section says why: the push gates run only a share of the suites" "$(holds "$checks_rule" 'The push gates on the Mac run only a share of the suites' 'no reason given')"
check "#4011 the section says gh pr checks names no commit" "$(holds "$checks_rule" '`gh pr checks <n>` names no commit' 'no word that gh pr checks names no commit')"
check "#4011 the section reads the head and its checks in one answer" "$(holds "$checks_rule" 'gh pr view <n> --repo <owner/repo> --json headRefOid,mergeable,statusCheckRollup' 'no one call reading the head with its checks')"
check "#4011 an answer about another head says nothing about the pushed one" "$(holds "$checks_rule" 'When `headRefOid` is not the commit you pushed' 'no comparison of the head with the pushed commit')"
check "#4011 a check still running is not green" "$(holds "$checks_rule" 'A check still queued or running is not green' 'no word that a running check is not green')"
check "#4011 a head with no checks at all is not green" "$(holds "$checks_rule" 'a head with no checks at all is not green either' 'no word that no checks is not green')"
check "#4011 the wait never uses gh's own watch loop" "$(holds "$checks_rule" "never with gh's own \`--watch\`" 'no word against the watch loop')"
check "#4011 a failing check is a must fix in the next round" "$(holds "$checks_rule" 'A failing check is a must fix in the next round' 'no word that a failing check is a must fix')"
check "#4011 the findings name the check and the row it failed on" "$(holds "$checks_rule" 'name the check and the row it failed on' 'no word of naming the check and its row')"
check "#4011 the section says every reviewer reports the checks" "$(holds "$checks_rule" 'Every reviewer reports the checks at the head it reviewed' 'no word of the reviewers reporting checks')"
# Phase 3 of #5018: where a repository's drafts wait for their turn, the session opens each pull
# request as a draft, asking the one reading of the switch the merge helper and the old pull request
# sorter ask too, and the helper marks it ready at its turn.
check "#5018 the opening step asks the one reading of the drafts switch" "$(holds "$reports" 'python3 ~/.claude/hooks/lib/drafts_until_turn.py read --repo <owner>/<name>' 'section 5 opens no pull request as a draft by the switch')"
check "#5018 and opens with --draft where it prints on" "$(holds "$reports" 'where it prints `on`, open it with `--draft`' 'section 5 does not open a draft where the switch is on')"
check "#5018 the opening step says what to do when the switch stays unread or is broken" "$(holds "$reports" 'or prints `broken` (the file is there but says neither on nor off), open it with `--draft` and tell Dan' 'section 5 says nothing of a switch that stays unread or is broken')"
check "#5605 the opening step names the gate's refusal of an opening with no --draft where the switch is on" "$(holds "$reports" '`hooks/review-before-pr-gate.sh` refuses a `gh pr create` with no `--draft` there (OPENS READY)' 'section 5 does not name the refusal of an opening with no --draft')"
check "#5605 and its refusal where the switch cannot be read" "$(holds "$reports" 'where the switch is broken or could not be read (SWITCH NOT READ)' 'section 5 does not name the refusal for a switch that cannot be read')"
check "#5605 the opening step reads the switch as the gate does, by any account that can see the repository" "$(holds "$reports" 'python3 ~/.claude/hooks/lib/drafts_until_turn.py read --repo <owner>/<name> --any-account' 'section 5 reads the switch as the active account only, which reads another account'"'"'s repository as off')"
check "#5605 and that a draft there is left for the merge helper to mark ready" "$(holds "$reports" 'Never mark a draft ready yourself there (`gh pr ready`)' 'section 5 does not say a draft is left for the helper to mark ready')"
check "#5014 and that the gate refuses a marking made by hand there" "$(holds "$reports" '`hooks/review-before-pr-gate.sh` refuses a `gh pr ready` there (MARKED READY BY HAND)' 'section 5 does not name the refusal of a draft marked ready by hand')"
check "#5018 the opening step says a draft holds nothing where drafts wait, so a hold is said in words" "$(holds "$reports" 'being a draft holds nothing there' 'section 5 does not say how to hold a pull request where drafts wait')"
check "#5018 the merge step says the helper marks a draft ready at its turn" "$(holds "$reports" 'marks it ready for review at its turn' 'section 5 does not say the helper marks a draft ready')"
check "#5018 the checks section says a draft's skipped suites are not a pass" "$(holds "$checks_rule" "a draft's suites skip until the merge helper marks it ready at its turn" 'the checks section does not say how a draft reads')"
rules_report="$(awk '$0 == "## Your report" { on = 1; next } on && /^## / { exit } on { print }' "$RULES" 2>/dev/null)"
check "#4011 agent rules ask a reviewer for the checks at the head it reviewed" "$(holds "$rules_report" 'For a review of a pull request: the state of its checks on GitHub at the head you reviewed' 'the report rules ask a reviewer for no checks')"
check "#4011 agent rules ask for the head, the failing checks with their rows, or why none failed" "$(holds "$rules_report" 'that some were still running, or that it had none' 'the report rules name no state but red')"
pointed="$(sed -n 's/.*Read them as "\([^"]*\)" in `~\/.claude\/skills\/orchestrate\/SKILL.md`.*/\1/p' <<< "$rules_report")"
pointed="${pointed%%$'\n'*}"
check "#4011 agent rules point at the section on reading checks, which exists once" "$([ -n "$pointed" ] && [ "$(grep -c -x -F -- "### $pointed" "$SKILL" 2>/dev/null)" = "1" ] && echo ok || echo "pointer '${pointed}' names no single section of $SKILL")"

echo ""
echo "passed: $pass, failed: $fail"
echo "SUITE-RESULT passed=$pass failed=$fail"
[ "$fail" -eq 0 ]
