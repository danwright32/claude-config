#!/usr/bin/env bash
# Tests for bigger-is-better-nudge.sh (claude-config#4177).
#
# It adds one standing instruction to each session, the same shape as feature-discovery-nudge.sh:
# it does NOT try to detect a job that changes files, the line is conditional and the model filters
# itself. So it fails in one way, by printing nothing or by printing a line that has stopped being
# the instruction, in every session, with nothing to report it. The rest of the suite checks that
# what the line points at is really there: the skill, the paragraph in the global rules, and the one
# line in each planning skill that places the two versions before the draft.
set -uo pipefail

# Its own wall clock, and whatever it starts stopped with it however it ends (claude-config#465).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PAYLOAD="$(cd "$DIR/.." && pwd)"
H="$DIR/bigger-is-better-nudge.sh"
SIB="$DIR/feature-discovery-nudge.sh"
SKILL="$PAYLOAD/skills/bigger-is-better/SKILL.md"

pass=0
fail=0
check() { if [[ "$2" == "ok" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 ($2)"; fi; }

out="$(printf '{"source":"startup"}' | bash "$H" 2>/dev/null)"; code=$?
[ "$code" -eq 0 ] \
  && check "it exits cleanly" ok || check "it exits cleanly" "exit=$code"
[ -n "$out" ] \
  && check "it prints the reminder, which is the only thing it does" ok \
  || check "it prints the reminder, which is the only thing it does" "it printed nothing"
lines="$(grep -c . <<< "$out")"
[ "$lines" -eq 1 ] \
  && check "the reminder is one line" ok \
  || check "the reminder is one line" "$lines lines: $out"
grep -q '`bigger-is-better` skill' <<< "$out" \
  && check "it names the skill it points at" ok \
  || check "it names the skill it points at" "out=$out"
grep -qi 'two versions' <<< "$out" && grep -qi 'picker' <<< "$out" \
  && check "it says what the skill asks for: two versions, shown as a picker" ok \
  || check "it says what the skill asks for: two versions, shown as a picker" "out=$out"
grep -qi 'ceiling' <<< "$out" \
  && check "it says the bigger version comes from the ceiling, not a multiplier" ok \
  || check "it says the bigger version comes from the ceiling, not a multiplier" "out=$out"

# The conditional is what keeps it from firing on everything: a lookup or a draft message gets no
# picker. Each exempt kind is named, because the line is all a session reads before deciding.
for exempt in 'lookup' 'answer' 'draft message' 'small mechanical edit'; do
  grep -qi "$exempt" <<< "$out" \
    && check "it names '$exempt' as exempt" ok \
    || check "it names '$exempt' as exempt" "out=$out"
done

# It does not read the payload. A version that started looking at it would be a different hook, and
# the tell is that a different payload, or none, gets the same text.
out_other="$(printf '{"source":"compact"}' | bash "$H" 2>/dev/null)"
[ "$out_other" = "$out" ] \
  && check "the same text goes out whatever the payload says" ok \
  || check "the same text goes out whatever the payload says" "it varied by payload"
out_empty="$(printf '' | bash "$H" 2>/dev/null)"; code_empty=$?
[ "$out_empty" = "$out" ] && [ "$code_empty" -eq 0 ] \
  && check "and with no payload at all" ok \
  || check "and with no payload at all" "out=$out_empty exit=$code_empty"

# A detached headless run has nobody to pick between two versions.
out_detached="$(printf '{}' | CLAUDE_DETACHED_RUN=1 bash "$H" 2>/dev/null)"; code_detached=$?
[ -z "$out_detached" ] && [ "$code_detached" -eq 0 ] \
  && check "it says nothing in a detached headless run" ok \
  || check "it says nothing in a detached headless run" "out=$out_detached exit=$code_detached"

# It is the same pattern as feature-discovery-nudge.sh and must say something different from it.
if [ -f "$SIB" ]; then
  out_sib="$(printf '' | bash "$SIB" 2>/dev/null)"
  [ -n "$out_sib" ] && [ "$out_sib" != "$out" ] \
    && check "its sibling nudge still works and says something different" ok \
    || check "its sibling nudge still works and says something different" "feature-discovery-nudge said: [$out_sib]"
else
  check "its sibling nudge still works and says something different" "feature-discovery-nudge.sh is gone"
fi

# The skill it points at has to exist, or the reminder sends the session after nothing (L111).
if [ -f "$SKILL" ]; then
  check "the skill it points at is in the payload" ok
  grep -q '^name: bigger-is-better$' "$SKILL" \
    && check "the skill's name is the one the reminder uses" ok \
    || check "the skill's name is the one the reminder uses" "no 'name: bigger-is-better' line in $SKILL"
  for section in '## Classify the job' '## Find the ceiling' '## Write the two versions'; do
    grep -qx "$section" "$SKILL" \
      && check "the skill has its section '$section'" ok \
      || check "the skill has its section '$section'" "missing from $SKILL"
  done
  # The rule is live in every session from the day it merges, before any tool holds a job, so the
  # skill says what to do where the picker cannot or should not come first. Each case is checked by
  # the instruction it carries, read from the section itself.
  when_section="$(awk '/^## /{on=($0=="## When the picker cannot come first")} on' "$SKILL" | tr '\n' ' ')"
  [ -n "$when_section" ] \
    && check "the skill has its section '## When the picker cannot come first'" ok \
    || check "the skill has its section '## When the picker cannot come first'" "missing from $SKILL"
  when_case() { # when_case <name> <phrase> <phrase>: both phrases in the section
    grep -qiF "$2" <<< "$when_section" && grep -qiF "$3" <<< "$when_section" \
      && check "it covers $1" ok \
      || check "it covers $1" "the section lacks '$2' or '$3'"
  }
  when_case "an urgent job: the patch first, the two versions for the deeper fix once it is live" 'patch first' 'deeper fix'
  when_case "nobody at the prompt: build as asked, write the bigger version into the report" 'build the version asked for' 'report Dan reads'
  when_case "a session that is away, asleep or headless as nobody at the prompt" 'asleep' 'headless'
  when_case "never waiting on a picker nobody can answer" 'never wait' 'nobody can answer'
  when_case "a dispatched agent: no picker, the version its brief names, the bigger idea in its report" 'dispatched agent never shows a picker' 'version its brief names'
  # The labels are a fixed list that later phases refuse anything outside of, so the skill must
  # spell each one exactly as that list does. A kind starts a bullet, so only its case may differ.
  for kind in 'number goal' 'new feature' 'bug fix' 'visual design' 'upkeep'; do
    grep -qiF "**$kind**" "$SKILL" \
      && check "the skill names the kind '$kind' as the fixed list spells it" ok \
      || check "the skill names the kind '$kind' as the fixed list spells it" "no '**$kind**' in $SKILL"
  done
  # A label can wrap across a line break, so the skill is read as one line.
  skill_flat="$(tr '\n' ' ' < "$SKILL")"
  for purpose in 'customer screen' 'internal tool screen' 'alert or automated message' 'background job' 'config and tooling' 'integration or data'; do
    grep -qF "$purpose" <<< "$skill_flat" \
      && check "the skill names the purpose '$purpose' as the fixed list spells it" ok \
      || check "the skill names the purpose '$purpose' as the fixed list spells it" "no '$purpose' in $SKILL"
  done
  # The skill grows one section per phase so it never names a tool that does not exist yet (L703).
  # A tool of the guard's own named before its mod is in the payload sends a session after nothing.
  if grep -q 'mcp__bigger-is-better' "$SKILL" && [ ! -d "$PAYLOAD/mods/bigger-is-better" ]; then
    check "the skill names no tool of the guard while its mod is not in the payload" "it names mcp__bigger-is-better and payload/mods/bigger-is-better is absent"
  else
    check "the skill names no tool of the guard while its mod is not in the payload" ok
  fi
else
  check "the skill it points at is in the payload" "no SKILL.md at $SKILL"
fi

# The global rules carry one short paragraph pointing at the skill, so a session that never saw the
# reminder (one whose context was trimmed past it) still has the rule.
grep -q '`bigger-is-better` skill' "$PAYLOAD/CLAUDE.md" \
  && check "the global CLAUDE.md points at the skill" ok \
  || check "the global CLAUDE.md points at the skill" "no mention in $PAYLOAD/CLAUDE.md"

# Each planning skill places the two versions after its interview and before its draft, so a plan is
# written for the version Dan picked. Checked by the skill's name in each, since the line is the only
# thing connecting them.
for planner in feature-discovery plan-lite plan-council; do
  grep -q '`bigger-is-better` skill' "$PAYLOAD/skills/$planner/SKILL.md" \
    && check "the $planner skill places the two versions before its draft" ok \
    || check "the $planner skill places the two versions before its draft" "no mention in skills/$planner/SKILL.md"
done

# Once per session, never per prompt: a per prompt line is copied into the transcript on every
# prompt (the hook trim of 2026-10-15). Read from the settings this repository installs, through the
# one shared lookup that knows both spellings (claude-config#1237).
. "$DIR/lib/settings-file.sh"
SETTINGS_FILE="$(hook_settings_file "$PAYLOAD")"
[ -n "$SETTINGS_FILE" ] \
  && check "a settings file holding the hooks block is beside the hooks" ok \
  || check "a settings file holding the hooks block is beside the hooks" "neither settings.hooks.json nor settings.json in $PAYLOAD"
if [ -n "$SETTINGS_FILE" ]; then
  events="$(python3 -c '
import json, re, sys
d = json.load(open(sys.argv[1]))["hooks"]
pat = re.compile(r"/hooks/" + re.escape(sys.argv[2]) + r"(?![A-Za-z0-9_.-])")
print(" ".join(sorted({ev for ev, ms in d.items() for m in ms for h in m.get("hooks", []) if pat.search(h.get("command", ""))})))
' "$SETTINGS_FILE" "bigger-is-better-nudge.sh" 2>/dev/null)"
  [ "$events" = "SessionStart" ] \
    && check "it is registered under SessionStart only" ok \
    || check "it is registered under SessionStart only" "registered under: ${events:-nothing}"
fi

echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
