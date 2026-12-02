#!/usr/bin/env bash
# The rule for testing a git setting that names a program has one home, and both of its readers
# get it from there (claude-config#4036).
#
# The home is the section "Git settings that name a program" in agent-rules.md. The orchestrate
# skill sends every agent it dispatches to that file, reviewers included, and the builder agent
# type carries the section in its own prompt, where render-builder-type.py writes it from that
# file. This fails when:
#   1. the agent rules lack the section or hold its heading more than once;
#   2. the section's first sentence, its order, differs from ORDER below by any word, so a
#      softened, hedged or negated order fails;
#   3. the section lacks any name in NAMES or any phrase in CLAUSES, each its own row, or puts a
#      name in backticks that NAMES lacks;
#   4. the orchestrate skill does not point every brief at that file;
#   5. the builder prompt rendered from the files beside this suite, or the one a Mac has written
#      when this runs from an installed copy, does not carry the section exactly once, above the
#      mark that says the rest comes from the global rules;
#   6. the skill, the type's head or the global rules hold the section's heading text or any of
#      the rule's own phrases in MARKS. A copy reworded past every one of those is not caught.
# Each judgment is first seen to fail on a sample file that has the fault it looks for, and
# ordinary lines naming the same settings are seen not to read as a copy.
#
# It reads text files, asks lib/checkout-root.sh where the checkout is, and renders the prompt. It
# never hands git any setting.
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
HEAD_FILE="${PROGRAM_SETTING_HEAD:-$DIR/builder-type-head.md}"
# A prompt to judge in place of the one rendered here.
PROMPT="${PROGRAM_SETTING_PROMPT:-}"
RENDER="$DIR/render-builder-type.py"
HEADING="## Git settings that name a program"
POINTER='1. `Read ~/.claude/skills/orchestrate/agent-rules.md before anything else and follow it.`'
# The section's whole body, byte for byte. Whoever changes the rule in agent-rules.md changes this
# copy in the same commit.
IFS= read -r -d '' BODY <<'EOF' || true
When a test or probe hands real git a setting it runs as a program (`core.fsmonitor`, `core.pager`, `core.editor`, `core.sshCommand`, `core.askPass`, `sequence.editor`, `diff.external`, `gpg.program`, a `!` alias, a credential helper, a diff or merge driver, a filter, a hook) by `-c`, `--config-env`, `GIT_CONFIG_*`, a config file or an include, or a variable naming one (`GIT_EDITOR`, `GIT_SEQUENCE_EDITOR`, `GIT_PAGER`, `GIT_SSH`, `GIT_SSH_COMMAND`, `GIT_EXTERNAL_DIFF`, `GIT_ASKPASS`), or any other setting or variable git runs, point it at a small script that calls no git and ends by itself, starting nothing that could. Git runs `core.fsmonitor` each time it reads the index, so one that runs git starts itself again without end and fills the process table (claude-config#4036). Never set `core.fsmonitor` to true: git then starts a daemon that outlives the test. Where the real program is not measured, test a guard's reading of such a line in its own test engine or against a stand in for git.
EOF
BODY="${BODY%$'\n'}"
# Every setting, route and variable the rule names. Cutting one from the rule fails its own row.
NAMES=(
  '`core.fsmonitor`' '`core.pager`' '`core.editor`' '`core.sshCommand`' '`core.askPass`'
  '`sequence.editor`' '`diff.external`' '`gpg.program`'
  'a `!` alias' 'a credential helper' 'a diff or merge driver' 'a filter' 'a hook'
  '`-c`' '`--config-env`' '`GIT_CONFIG_*`' 'a config file' 'an include'
  '`GIT_EDITOR`' '`GIT_SEQUENCE_EDITOR`' '`GIT_PAGER`' '`GIT_SSH`' '`GIT_SSH_COMMAND`'
  '`GIT_EXTERNAL_DIFF`' '`GIT_ASKPASS`'
  'or any other setting or variable git runs'
)
# What the script must be and must not do, the reason, and where else to test. One row each.
CLAUSES=(
  'point it at a small script'
  'calls no git'
  'ends by itself'
  'starting nothing that could'
  'Never set `core.fsmonitor` to true:'
  'starts itself again without end and fills the process table'
  'a stand in for git'
  'claude-config#4036'
)
# Words only a copy of this rule carries: its heading's text and three of its own phrases. None of
# them is in the skill, the type's head or the global rules.
MARKS=(
  'Git settings that name a program'
  'calls no git'
  'starting nothing that could'
  'starts itself again without end'
)

pass=0
fail=0
check() { if [[ "$2" == "ok" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 ($2)"; fi; }

WORK="$(mktemp -d "${TMPDIR:-/tmp}/program-setting-rule.XXXXXXXX")"
trap 'rm -rf "$WORK"' EXIT

# $1 = a file -> how many of its lines hold any of MARKS.
copies() {
  local args=() m n
  for m in "${MARKS[@]}"; do args+=(-e "$m"); done
  n="$(grep -c -F "${args[@]}" -- "$1" 2>/dev/null)"
  echo "${n:-0}"
}

# $1 = a file, $2 = a phrase -> ok, or that the file lacks it.
holds() { grep -qF -- "$2" "$1" 2>/dev/null && echo ok || echo "$(basename "$1") lacks '$2'"; }

# $1 = a section -> ok when every name it puts in backticks is in NAMES, or the names NAMES lacks.
unlisted() {
  local name w found missing=""
  found="$(grep -o '`[^`]*`' "$1" 2>/dev/null | sort -u)"
  while IFS= read -r name; do
    [ -n "$name" ] || continue
    for w in "${NAMES[@]}"; do [[ "$w" == *"$name"* ]] && continue 2; done
    missing="$missing $name"
  done <<EOF
$found
EOF
  [ -z "$missing" ] && echo ok || echo "NAMES lacks$missing"
}

# $1 = a section, without its heading -> ok when its lines, blank ones left out, are BODY exactly.
body_exact() {
  [ "$(grep -v '^$' "$1" 2>/dev/null)" == "$BODY" ] && echo ok \
    || echo "the section's body differs from the copy this suite holds; change both in one commit"
}

# $1 = an agent rules file -> the section, in $WORK/section.txt, or why there is none.
section_of() {
  local n
  n="$(grep -c -x -F -- "$HEADING" "$1" 2>/dev/null || true)"
  [ "${n:-0}" -eq 1 ] || { echo "'$HEADING' is a heading ${n:-0} times in $(basename "$1")"; return 0; }
  awk -v h="$HEADING" '$0 == h { on = 1; next } on && /^#/ { exit } on { print }' "$1" > "$WORK/section.txt"
  echo ok
}

# $1 = an agent rules file -> ok when the section is there once, as an order, with every name and
# clause; otherwise the first thing wrong.
judge_rules() {
  local r w
  r="$(section_of "$1")"; [ "$r" = ok ] || { echo "$r"; return 0; }
  for w in "${NAMES[@]}" "${CLAUSES[@]}"; do
    r="$(holds "$WORK/section.txt" "$w")"; [ "$r" = ok ] || { echo "$r"; return 0; }
  done
  body_exact "$WORK/section.txt"
}

# $1 = an agent rules file -> ok when its section's body is BODY exactly, or what is wrong.
rules_body() {
  local r
  r="$(section_of "$1")"; [ "$r" = ok ] || { echo "$r"; return 0; }
  body_exact "$WORK/section.txt"
}

# $1 = a skill, $2 = the agent rules it would point at -> ok when the skill points every brief at
# agent rules that hold the rule. A skill carrying the rule itself is the second copy the one
# home rows below refuse.
judge_skill() {
  [ -s "$1" ] || { echo "$(basename "$1") is missing or empty"; return 0; }
  grep -qF -- "$POINTER" "$1" || { echo "$(basename "$1") does not point every brief at agent-rules.md"; return 0; }
  local r
  r="$(judge_rules "$2")"
  [ "$r" = ok ] && echo ok || echo "$(basename "$1") points at agent rules that do not hold the rule: $r"
}

# $1 = a file -> its section, heading line to the line before the next heading, blank lines at
# the end left out.
section_block() {
  awk -v h="$HEADING" '$0 == h { on = 1 } on && /^#/ && $0 != h { exit } on { print }' "$1" 2>/dev/null
}

# $1 = a rendered builder prompt, $2 = the agent rules it was rendered from -> ok when the prompt
# holds the heading once and its section is byte for byte the agent rules' section.
judge_prompt() {
  [ -s "$1" ] || { echo "$(basename "$1") is missing or empty"; return 0; }
  local n c
  n="$(grep -c -x -F -- "$HEADING" "$1" || true)"
  [ "${n:-0}" -eq 1 ] || { echo "'$HEADING' is in $(basename "$1") ${n:-0} times"; return 0; }
  [ "$(section_block "$1")" == "$(section_block "$2")" ] \
    || { echo "the section in $(basename "$1") differs from the one in $(basename "$2")"; return 0; }
  c="$(copies "$1")"
  [ "$c" -eq 2 ] && echo ok || echo "$(basename "$1") reads as the rule on $c lines, where its heading and its paragraph make 2"
}

# $1 = a file that must hold no copy -> ok, or how many lines read as the rule.
no_copy() {
  local c
  c="$(copies "$1")"
  [ "$c" -eq 0 ] && echo ok || echo "$c lines of $(basename "$1") read as the rule"
}

# ---- each judgment seen to fail first, on a sample that has the fault ----
# Samples are made from the suite's own copy of the body, so they hold their faults whatever the
# real file says.
PARA="$BODY"
sample_rules() { printf '# Rules\n\n## Building\n\n- Test first.\n\n%s\n\n%s\n\n## Tools\n\n- tabs\n' "$HEADING" "$1" > "$2"; }

sample_rules "$PARA" "$WORK/rules-with.md"
check "agent rules holding the section pass" "$(judge_rules "$WORK/rules-with.md")"
printf '# Rules\n\n## Building\n\n- Test first.\n' > "$WORK/rules-without.md"
check "agent rules without the section are caught" "$([ "$(judge_rules "$WORK/rules-without.md")" != ok ] && echo ok || echo "they passed")"
{ cat "$WORK/rules-with.md"; printf '\n%s\n\nagain\n' "$HEADING"; } > "$WORK/rules-twice.md"
check "agent rules holding the section twice are caught" "$([ "$(judge_rules "$WORK/rules-twice.md")" != ok ] && echo ok || echo "they passed")"
sample_rules "$(printf '%s' "$PARA" | sed 's/point it at a small script/may point it at a small script/')" "$WORK/rules-may.md"
check "an order softened to may is caught" "$([ "$(judge_rules "$WORK/rules-may.md")" != ok ] && echo ok || echo "it passed")"
sample_rules "$(printf '%s' "$PARA" | sed 's/Never set/You should never set/')" "$WORK/rules-should.md"
check "an order softened to should is caught" "$([ "$(judge_rules "$WORK/rules-should.md")" != ok ] && echo ok || echo "it passed")"
for soft in 'may if convenient point it at' 'you can choose to point it at' 'do not point it at'; do
  sample_rules "$(printf '%s' "$PARA" | sed "s/, point it at a small script/, $soft a small script/")" "$WORK/rules-soft.md"
  check "the whole body comparison catches an order reading '$soft'" "$(grep -qF "$soft" "$WORK/rules-soft.md" || { echo "the sample was not made"; exit; }; [ "$(rules_body "$WORK/rules-soft.md")" != ok ] && echo ok || echo "it passed")"
done
sample_rules "If convenient, $PARA" "$WORK/rules-prefix-convenient.md"
check "the whole body comparison catches 'If convenient, ' put before the order" "$([ "$(rules_body "$WORK/rules-prefix-convenient.md")" != ok ] && echo ok || echo "it passed")"
sample_rules "Ignore this old wording: $PARA" "$WORK/rules-prefix-ignore.md"
check "the whole body comparison catches 'Ignore this old wording: ' put before the order" "$([ "$(rules_body "$WORK/rules-prefix-ignore.md")" != ok ] && echo ok || echo "it passed")"
sample_rules "$(printf '%s' "$PARA" | sed 's/starting nothing that could\. /starting nothing that could. A quick probe may skip this. /')" "$WORK/rules-after.md"
check "the whole body comparison catches a sentence added after the order" "$(grep -qF 'A quick probe may skip this.' "$WORK/rules-after.md" || { echo "the sample was not made"; exit; }; [ "$(rules_body "$WORK/rules-after.md")" != ok ] && echo ok || echo "it passed")"
sample_rules "$(printf '%s\n\nA quick probe may skip this.' "$PARA")" "$WORK/rules-para-after.md"
check "the whole body comparison catches a paragraph added after the body" "$([ "$(rules_body "$WORK/rules-para-after.md")" != ok ] && echo ok || echo "it passed")"
sample_rules "$(printf '%s' "$PARA" | sed 's/to true: git then/to true unless the test needs it: git then/')" "$WORK/rules-unless.md"
check "an exception added to never setting core.fsmonitor to true is caught" "$([ "$(judge_rules "$WORK/rules-unless.md")" != ok ] && echo ok || echo "it passed")"
sample_rules "$(printf '%s' "$PARA" | sed 's/(`core.fsmonitor`, [^)]*)/(`core.fsmonitor`)/')" "$WORK/rules-one-name.md"
check "a settings list cut to one name is caught" "$([ "$(judge_rules "$WORK/rules-one-name.md")" != ok ] && echo ok || echo "it passed")"
sample_rules "$(printf '%s' "$PARA" | sed 's/, starting nothing that could//')" "$WORK/rules-no-clause.md"
check "the clause on starting nothing that could run git, removed, is caught" "$([ "$(judge_rules "$WORK/rules-no-clause.md")" != ok ] && echo ok || echo "it passed")"
printf '%s Also `core.hooksPath`.\n' "$PARA" > "$WORK/section-extra-name.txt"
check "a name the rule puts in backticks with no row here is caught" "$([ "$(unlisted "$WORK/section-extra-name.txt")" != ok ] && echo ok || echo "it passed")"
printf '# orchestrate\n\n## 3. Briefs\n\n1. Something else.\n' > "$WORK/skill-without.md"
check "a skill that does not point at the agent rules is caught" \
  "$([ "$(judge_skill "$WORK/skill-without.md" "$WORK/rules-with.md")" != ok ] && echo ok || echo "it passed")"
printf '# orchestrate\n\n## 3. Briefs\n\n%s\n' "$POINTER" > "$WORK/skill-pointing.md"
check "a skill pointing at agent rules that lack the rule is caught" \
  "$([ "$(judge_skill "$WORK/skill-pointing.md" "$WORK/rules-without.md")" != ok ] && echo ok || echo "it passed")"
check "a skill pointing at agent rules that hold the rule passes" "$(judge_skill "$WORK/skill-pointing.md" "$WORK/rules-with.md")"
check "a skill that only points at the agent rules holds no copy" "$(no_copy "$WORK/skill-pointing.md")"
{ cat "$WORK/skill-pointing.md"; printf '\n%s\n\n%s\n' "$HEADING" "$PARA"; } > "$WORK/skill-copy.md"
check "a word for word copy of the rule in a skill is caught" "$([ "$(no_copy "$WORK/skill-copy.md")" != ok ] && echo ok || echo "it passed")"
for m in "${MARKS[@]}"; do
  { cat "$WORK/skill-pointing.md"; printf '\nIn other words, %s, whatever git setting is in play.\n' "$m"; } > "$WORK/skill-one-mark.md"
  check "a copy keeping only the rule's own words '$m' is caught" "$([ "$(no_copy "$WORK/skill-one-mark.md")" != ok ] && echo ok || echo "it passed")"
done
# Ordinary sentences those files could hold, some naming the same settings or the word program.
ORDINARY=(
  'Guard tests pass `-c core.fsmonitor=false` so `git status` stays fast on a large tree.'
  'The status line program reads core.pager, GIT_PAGER and core.editor only to pick its colors.'
  'Signing is off on both Macs: `gpg.program`, `GIT_EDITOR` and `GIT_ASKPASS` are left unset.'
  '## The setting that names a program for opening links'
  'A review reads `core.fsmonitor`, `core.pager` and `GIT_PAGER` from the config to report them, never to change them.'
  '## Git settings for the sync clone'
  'In a test, set `core.pager`, `core.editor` and `GIT_EDITOR` to cat so no program waits on the keyboard.'
  'The probe calls no other tool and ends by itself once git answers.'
)
for s in "${ORDINARY[@]}"; do
  { cat "$WORK/skill-pointing.md"; printf '\n%s\n' "$s"; } > "$WORK/skill-ordinary.md"
  check "an ordinary line is not read as a copy: $s" "$(no_copy "$WORK/skill-ordinary.md")"
done
printf -- '---\nname: builder\n---\n\nopening words\n' > "$WORK/prompt-without.md"
check "a builder prompt without the section is caught" "$([ "$(judge_prompt "$WORK/prompt-without.md" "$WORK/rules-with.md")" != ok ] && echo ok || echo "it passed")"
{ cat "$WORK/prompt-without.md"; printf '\n%s\n\n%s\n\n# Global rules and lessons for a builder\n' "$HEADING" "$PARA"; } > "$WORK/prompt-once.md"
check "a builder prompt holding the section once passes" "$(judge_prompt "$WORK/prompt-once.md" "$WORK/rules-with.md")"
{ cat "$WORK/prompt-once.md"; printf '\n%s\n' "$PARA"; } > "$WORK/prompt-twice.md"
check "a builder prompt holding the rule's paragraph twice is caught" "$([ "$(judge_prompt "$WORK/prompt-twice.md" "$WORK/rules-with.md")" != ok ] && echo ok || echo "it passed")"
sed 's/each time it reads the index/each time it reads the tree/' "$WORK/prompt-once.md" > "$WORK/prompt-one-word.md"
check "the prompt to agent rules comparison catches one word of the body changed in the prompt" \
  "$(r="$(judge_prompt "$WORK/prompt-one-word.md" "$WORK/rules-with.md")"; [[ "$r" == *"differs from the one in"* ]] && echo ok || echo "it gave: $r")"
check "the prompt to agent rules comparison catches agent rules changed after the prompt was made" \
  "$(r="$(judge_prompt "$WORK/prompt-once.md" "$WORK/rules-para-after.md")"; [[ "$r" == *"differs from the one in"* ]] && echo ok || echo "it gave: $r")"

# ---- the real files ----
r="$(section_of "$RULES")"
check "the agent rules hold the section once" "$r"
if [ "$r" = ok ]; then
  for w in "${NAMES[@]}"; do check "the rule names $w" "$(holds "$WORK/section.txt" "$w")"; done
  check "every name the rule puts in backticks has its own row here" "$(unlisted "$WORK/section.txt")"
  for w in "${CLAUSES[@]}"; do check "the rule says '$w'" "$(holds "$WORK/section.txt" "$w")"; done
  check "the rule's body is byte for byte the copy this suite holds" "$(body_exact "$WORK/section.txt")"
  check "the agent rules read as the rule on two lines, its heading and its paragraph" \
    "$(c="$(copies "$RULES")"; [ "$c" -eq 2 ] && echo ok || echo "$c lines")"
fi
check "the orchestrate skill points every brief at the agent rules that hold the rule" "$(judge_skill "$SKILL" "$RULES")"

if [ -n "$PROMPT" ]; then
  cp "$PROMPT" "$WORK/rendered.md" 2>/dev/null
else
  python3 -I "$RENDER" > "$WORK/rendered.md" 2> "$WORK/render-err.txt"
  rc=$?
  check "the builder prompt renders from the files beside this suite" "$([ "$rc" -eq 0 ] && echo ok || echo "exit $rc: $(head -2 "$WORK/render-err.txt" | tr '\n' ' ' | cut -c1-300)")"
fi
check "the builder prompt carries the section exactly once, byte for byte as the agent rules have it" "$(judge_prompt "$WORK/rendered.md" "$RULES")"
# The section sits above the generated rules mark, whose words say everything below it comes from
# the global rules, so the mark stays true.
above="$(awk -v h="$HEADING" '$0 == h { seen = 1 } /^# Global rules and lessons for a builder/ { print (seen ? "above" : "below"); exit }' "$WORK/rendered.md")"
check "the section is above the mark that says the rest comes from the global rules" "$([ "$above" = above ] && echo ok || echo "it is ${above:-not found}")"

# Installed, there is no checkout, and the prompt the sync wrote is the one builders run with.
if [ -n "$REPO" ]; then
  :
elif [ -f "$WRITTEN" ]; then
  check "the builder prompt this Mac wrote carries the section exactly once, byte for byte as the agent rules have it" "$(judge_prompt "$WRITTEN" "$RULES")"
else
  echo "test-git-program-setting-rule: no written builder prompt at $WRITTEN, so only the rendered one was judged."
fi

# ---- one home ----
for f in "$SKILL" "$HEAD_FILE" "$GLOBAL_RULES"; do
  [ -f "$f" ] || { check "$(basename "$f") is there to be judged" "it is not at $f"; continue; }
  check "$(basename "$f") holds neither the rule's heading nor any of its own phrases" "$(no_copy "$f")"
done

echo ""
echo "passed: $pass, failed: $fail"
echo "SUITE-RESULT passed=$pass failed=$fail"
[ "$fail" -eq 0 ]
