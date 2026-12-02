#!/usr/bin/env bash
# The rule for testing a git setting that names a program has one home, and both of its readers
# get it from there (claude-config#4036).
#
# The home is the section "Git settings that name a program" in agent-rules.md. The orchestrate
# skill sends every agent it dispatches to that file, reviewers included, and the builder agent
# type carries the section in its own prompt, where render-builder-type.py writes it from that
# file. This holds:
#   1. the agent rules hold the section once, with the words only that rule has;
#   2. the orchestrate skill carries the rule, or points every brief at the file that does;
#   3. the builder prompt rendered from the files beside this suite carries it, and so does the
#      prompt a Mac has written, when this runs from an installed copy that has one;
#   4. no second copy of the sentence is kept in the skill, the type's head or the global rules.
# Each judgment is first seen to fail on a fixture that lacks what it looks for (L1).
#
# It reads text files and renders the prompt. It never runs git with any setting.
set -uo pipefail

# Its own wall clock, and whatever it starts stopped with it however it ends (claude-config#465).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../../hooks/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# The checkout, found by the one shared test, lib/checkout-root.sh (claude-config#1567, #1663).
# Empty for an installed copy, where the prompt this Mac wrote is judged as well.
REPO="$(bash "$DIR/../../hooks/lib/checkout-root.sh" "$DIR/../.." 2>/dev/null || true)"
GLOBAL_RULES="${PROGRAM_SETTING_GLOBAL_RULES:-$DIR/../../CLAUDE.md}"
WRITTEN="$DIR/../../agents/builder.md"
RULES="${PROGRAM_SETTING_AGENT_RULES:-$DIR/agent-rules.md}"
SKILL="${PROGRAM_SETTING_SKILL:-$DIR/SKILL.md}"
RENDER="$DIR/render-builder-type.py"
HEADING="## Git settings that name a program"
POINTER='1. `Read ~/.claude/skills/orchestrate/agent-rules.md before anything else and follow it.`'
# Words only this rule produces, so a file that merely talks about git or fsmonitor does not pass.
WORDS=(
  "a small script that calls no git and ends by itself"
  "starts itself again without end and fills the process table"
  '`--config-env`'
  '`GIT_CONFIG_*`'
  "a stand in for git"
  "claude-config#4036"
)

pass=0
fail=0
check() { if [[ "$2" == "ok" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 ($2)"; fi; }

WORK="$(mktemp -d "${TMPDIR:-/tmp}/program-setting-rule.XXXXXXXX")"
trap 'rm -rf "$WORK"' EXIT

# $1 = a file -> ok, or which of the rule's words it lacks.
carries() {
  local w missing=""
  [ -s "$1" ] || { echo "$(basename "$1") is missing or empty"; return 0; }
  for w in "${WORDS[@]}"; do
    grep -qF -- "$w" "$1" || missing="$missing '$w'"
  done
  [ -z "$missing" ] && echo ok || echo "$(basename "$1") lacks$missing"
}

# $1 = an agent rules file -> ok when it holds the heading once and the rule's words under it.
judge_rules() {
  local n
  n="$(grep -c -x -F -- "$HEADING" "$1" 2>/dev/null || true)"
  [ "${n:-0}" -eq 1 ] || { echo "'$HEADING' is a heading ${n:-0} times in $(basename "$1")"; return 0; }
  awk -v h="$HEADING" '$0 == h { on = 1; next } on && /^#/ { exit } on { print }' "$1" > "$WORK/section.txt"
  carries "$WORK/section.txt"
}

# $1 = a skill, $2 = the agent rules it would point at -> ok when the skill carries the rule, or
# points every brief at agent rules that hold it.
judge_skill() {
  [ -s "$1" ] || { echo "$(basename "$1") is missing or empty"; return 0; }
  [ "$(carries "$1")" = ok ] && { echo ok; return 0; }
  grep -qF -- "$POINTER" "$1" || { echo "$(basename "$1") neither carries the rule nor points every brief at agent-rules.md"; return 0; }
  local r
  r="$(judge_rules "$2")"
  [ "$r" = ok ] && echo ok || echo "$(basename "$1") points at agent rules that do not hold the rule: $r"
}

# $1 = a rendered builder prompt -> ok when it holds the section with the rule's words.
judge_prompt() {
  [ -s "$1" ] || { echo "$(basename "$1") is missing or empty"; return 0; }
  grep -qx -F -- "$HEADING" "$1" || { echo "$(basename "$1") has no '$HEADING'"; return 0; }
  carries "$1"
}

# ---- each judgment seen to fail first ----
printf '# Rules\n\n## Building\n\n- Test first.\n' > "$WORK/rules-without.md"
check "agent rules without the section are caught" "$([ "$(judge_rules "$WORK/rules-without.md")" != ok ] && echo ok || echo "they passed")"
{ printf '# Rules\n\n%s\n\nA test that hands git core.fsmonitor uses a script.\n' "$HEADING"; } > "$WORK/rules-thin.md"
check "a section that names fsmonitor but lacks the rule's words is caught" "$([ "$(judge_rules "$WORK/rules-thin.md")" != ok ] && echo ok || echo "it passed")"
{ printf '# Rules\n\n%s\n\n' "$HEADING"; printf '%s.\n' "${WORDS[@]}"; printf '\n%s\n\nagain\n' "$HEADING"; } > "$WORK/rules-twice.md"
check "agent rules holding the section twice are caught" "$([ "$(judge_rules "$WORK/rules-twice.md")" != ok ] && echo ok || echo "they passed")"
{ printf '# Rules\n\n%s\n\n' "$HEADING"; printf '%s.\n' "${WORDS[@]}"; printf '\n## Tools\n\n- tabs\n'; } > "$WORK/rules-with.md"
check "agent rules holding the section pass" "$(judge_rules "$WORK/rules-with.md")"
printf '# orchestrate\n\n## 3. Briefs\n\n1. Something else.\n' > "$WORK/skill-without.md"
check "a skill that neither carries the rule nor points at the agent rules is caught" \
  "$([ "$(judge_skill "$WORK/skill-without.md" "$WORK/rules-with.md")" != ok ] && echo ok || echo "it passed")"
printf '# orchestrate\n\n## 3. Briefs\n\n%s\n' "$POINTER" > "$WORK/skill-pointing.md"
check "a skill pointing at agent rules that lack the rule is caught" \
  "$([ "$(judge_skill "$WORK/skill-pointing.md" "$WORK/rules-without.md")" != ok ] && echo ok || echo "it passed")"
check "a skill pointing at agent rules that hold the rule passes" "$(judge_skill "$WORK/skill-pointing.md" "$WORK/rules-with.md")"
printf -- '---\nname: builder\n---\n\nopening words\n' > "$WORK/prompt-without.md"
check "a builder prompt without the section is caught" "$([ "$(judge_prompt "$WORK/prompt-without.md")" != ok ] && echo ok || echo "it passed")"

# ---- the real files ----
check "the agent rules hold the section once, with the rule's words" "$(judge_rules "$RULES")"
check "the orchestrate skill carries the rule or points every brief at the file that does" "$(judge_skill "$SKILL" "$RULES")"

python3 -I "$RENDER" > "$WORK/rendered.md" 2> "$WORK/render-err.txt"
rc=$?
check "the builder prompt renders from the files beside this suite" "$([ "$rc" -eq 0 ] && echo ok || echo "exit $rc: $(head -2 "$WORK/render-err.txt" | tr '\n' ' ' | cut -c1-300)")"
check "the rendered builder prompt carries the rule" "$(judge_prompt "$WORK/rendered.md")"
# The section sits above the generated rules mark, whose words say everything below it comes from
# the global rules, so the mark stays true.
above="$(awk -v h="$HEADING" '$0 == h { seen = 1 } /^# Global rules and lessons for a builder/ { print (seen ? "above" : "below"); exit }' "$WORK/rendered.md")"
check "the section is above the mark that says the rest comes from the global rules" "$([ "$above" = above ] && echo ok || echo "it is ${above:-not found}")"

# Installed, the config root has no checkout above it, and the prompt the sync wrote is the one
# builders run with.
if [ -n "$REPO" ]; then
  :
elif [ -f "$WRITTEN" ]; then
  check "the builder prompt this Mac wrote carries the rule" "$(judge_prompt "$WRITTEN")"
else
  echo "test-git-program-setting-rule: no written builder prompt at $WRITTEN, so only the rendered one was judged."
fi

# ---- one home ----
for f in "$SKILL" "$DIR/builder-type-head.md" "$GLOBAL_RULES"; do
  [ -f "$f" ] || continue
  check "$(basename "$f") keeps no second copy of the rule" \
    "$(grep -qF -- "${WORDS[0]}" "$f" && echo "it holds '${WORDS[0]}'" || echo ok)"
done

echo ""
echo "passed: $pass, failed: $fail"
echo "SUITE-RESULT passed=$pass failed=$fail"
[ "$fail" -eq 0 ]
