#!/usr/bin/env bash
# The rule for testing a git setting that names a program has one home, and both of its readers
# get it from there (claude-config#4036).
#
# The home is the section "Git settings that name a program" in agent-rules.md. The orchestrate
# skill sends every agent it dispatches to that file, reviewers included, and the builder agent
# type carries the section in its own prompt, where render-builder-type.py writes it from that
# file. This fails when:
#   1. the agent rules lack the section or hold its heading more than once;
#   2. the section's body differs in any byte from BODY below, so any word added, removed or
#      moved anywhere in it fails. Whoever changes the rule changes BODY in the same commit;
#   3. the section lacks any name in NAMES or any phrase in CLAUSES, each its own row naming what
#      went missing, or puts a name in backticks that NAMES lacks;
#   4. the orchestrate skill does not point every brief at that file;
#   5. the builder prompt rendered from the files beside this suite, or the one a Mac has written
#      when this runs from an installed copy, does not hold the heading once, holds a section
#      differing in any byte from the agent rules' section, holds more than one paragraph with two
#      of MARKS, or does not put the section above the mark that says the rest comes from the
#      global rules;
#   6. a paragraph in the skill, the type's head or the global rules holds two or more of MARKS,
#      the section's heading text and three of the rule's own phrases. The failure names the file,
#      the line and the marks. A paragraph holding one mark alone is not a copy, so a copy keeping
#      only one mark, or reworded past all four, is not caught.
# Each sample row fails through the judgment it is named for and no other, and ordinary lines
# naming the same settings, the heading or one mark are seen not to read as a copy.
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
# The rule's heading text and three of its own phrases. One can turn up in an ordinary sentence;
# a paragraph holding two or more reads as a copy.
MARKS=(
  'Git settings that name a program'
  'calls no git'
  'starting nothing that could'
  'starts itself again without end'
)

pass=0
fail=0
check() { if [[ "$2" == "ok" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 ($2)"; fi; }
# $1 = words only the judgment a sample row is named for says, $2 = what a judgment gave -> ok when
# it refused with those words, so the row fails through its own judgment and no other.
caught_by() { [[ "$2" == *"$1"* ]] && echo ok || echo "it gave: ${2:0:200}"; }

WORK="$(mktemp -d "${TMPDIR:-/tmp}/program-setting-rule.XXXXXXXX")"
trap 'rm -rf "$WORK"' EXIT

# $1 = a file -> one line per paragraph (lines between blank lines) holding two or more of MARKS:
# "line N holds 'a', 'b'", N being the paragraph's first line. Nothing when there is none.
copy_paragraphs() {
  local joined
  joined="$(printf '%s|' "${MARKS[@]}")"
  awk -v marks="${joined%|}" '
    BEGIN { n = split(marks, m, "|") }
    function flush(   i, k, s) {
      k = 0; s = ""
      for (i = 1; i <= n; i++) if (seen[i]) { k++; s = s (k > 1 ? ", " : "") "\047" m[i] "\047" }
      if (k >= 2) print "line " start " holds " s
      for (i = 1; i <= n; i++) seen[i] = 0
      start = 0
    }
    /^[ \t]*$/ { flush(); next }
    { if (!start) start = NR; for (i = 1; i <= n; i++) if (index($0, m[i])) seen[i] = 1 }
    END { flush() }' "$1" 2>/dev/null
}

# $1 = a file -> how many of its paragraphs read as a copy of the rule.
copies() {
  local found
  found="$(copy_paragraphs "$1")"
  [ -z "$found" ] && echo 0 || printf '%s\n' "$found" | wc -l | tr -d ' '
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
  [ "$c" -eq 1 ] && echo ok || echo "$(basename "$1") holds $c paragraphs with two or more of the rule's marks, where the section's body makes 1"
}

# $1 = a file that must hold no copy -> ok, or where each copy is, its marks and what to do.
no_copy() {
  local found
  found="$(copy_paragraphs "$1")"
  [ -z "$found" ] && { echo ok; return 0; }
  printf '%s\n' "$found" | sed "s/^/$(basename "$1") /; s/\$/: point at the section in agent-rules.md and delete the copy/" | paste -s -d ';' -
}

# ---- each judgment seen to fail first, on a sample that has the fault ----
# Samples are made from the suite's own copy of the body, so they hold their faults whatever the
# real file says.
PARA="$BODY"
sample_rules() { printf '# Rules\n\n## Building\n\n- Test first.\n\n%s\n\n%s\n\n## Tools\n\n- tabs\n' "$HEADING" "$1" > "$2"; }

sample_rules "$PARA" "$WORK/rules-with.md"
check "agent rules holding the section pass" "$(judge_rules "$WORK/rules-with.md")"
printf '# Rules\n\n## Building\n\n- Test first.\n' > "$WORK/rules-without.md"
check "the heading count catches agent rules without the section" "$(caught_by 'is a heading 0 times' "$(section_of "$WORK/rules-without.md")")"
{ cat "$WORK/rules-with.md"; printf '\n%s\n\nagain\n' "$HEADING"; } > "$WORK/rules-twice.md"
check "the heading count catches agent rules holding the section twice" "$(caught_by 'is a heading 2 times' "$(section_of "$WORK/rules-twice.md")")"
sample_rules "$(printf '%s' "$PARA" | sed 's/point it at a small script/may point it at a small script/')" "$WORK/rules-may.md"
check "the whole body comparison catches an order softened to may" "$(caught_by 'body differs' "$(rules_body "$WORK/rules-may.md")")"
sample_rules "$(printf '%s' "$PARA" | sed 's/Never set/You should never set/')" "$WORK/rules-should.md"
check "the whole body comparison catches an order softened to should" "$(caught_by 'body differs' "$(rules_body "$WORK/rules-should.md")")"
for soft in 'may if convenient point it at' 'you can choose to point it at' 'do not point it at'; do
  sample_rules "$(printf '%s' "$PARA" | sed "s/, point it at a small script/, $soft a small script/")" "$WORK/rules-soft.md"
  check "the whole body comparison catches an order reading '$soft'" "$(grep -qF "$soft" "$WORK/rules-soft.md" || { echo "the sample was not made"; exit; }; caught_by 'body differs' "$(rules_body "$WORK/rules-soft.md")")"
done
sample_rules "If convenient, $PARA" "$WORK/rules-prefix-convenient.md"
check "the whole body comparison catches 'If convenient, ' put before the order" "$(caught_by 'body differs' "$(rules_body "$WORK/rules-prefix-convenient.md")")"
sample_rules "Ignore this old wording: $PARA" "$WORK/rules-prefix-ignore.md"
check "the whole body comparison catches 'Ignore this old wording: ' put before the order" "$(caught_by 'body differs' "$(rules_body "$WORK/rules-prefix-ignore.md")")"
sample_rules "$(printf '%s' "$PARA" | sed 's/starting nothing that could\. /starting nothing that could. A quick probe may skip this. /')" "$WORK/rules-after.md"
check "the whole body comparison catches a sentence added after the order" "$(grep -qF 'A quick probe may skip this.' "$WORK/rules-after.md" || { echo "the sample was not made"; exit; }; caught_by 'body differs' "$(rules_body "$WORK/rules-after.md")")"
sample_rules "$(printf '%s\n\nA quick probe may skip this.' "$PARA")" "$WORK/rules-para-after.md"
check "the whole body comparison catches a paragraph added after the body" "$(caught_by 'body differs' "$(rules_body "$WORK/rules-para-after.md")")"
sample_rules "$(printf '%s' "$PARA" | sed 's/to true: git then/to true unless the test needs it: git then/')" "$WORK/rules-unless.md"
check "the phrase row for 'Never set \`core.fsmonitor\` to true:' catches an exception added to it" \
  "$(section_of "$WORK/rules-unless.md" >/dev/null; caught_by "lacks 'Never set" "$(holds "$WORK/section.txt" 'Never set `core.fsmonitor` to true:')")"
sample_rules "$(printf '%s' "$PARA" | sed 's/(`core.fsmonitor`, [^)]*)/(`core.fsmonitor`)/')" "$WORK/rules-one-name.md"
check "the name row for \`core.pager\` catches a settings list cut to one name" \
  "$(section_of "$WORK/rules-one-name.md" >/dev/null; caught_by 'lacks' "$(holds "$WORK/section.txt" '`core.pager`')")"
sample_rules "$(printf '%s' "$PARA" | sed 's/, starting nothing that could//')" "$WORK/rules-no-clause.md"
check "the phrase row for 'starting nothing that could' catches it removed" \
  "$(section_of "$WORK/rules-no-clause.md" >/dev/null; caught_by 'lacks' "$(holds "$WORK/section.txt" 'starting nothing that could')")"
printf '%s Also `core.hooksPath`.\n' "$PARA" > "$WORK/section-extra-name.txt"
check "the backticks row catches a name the rule puts in backticks with no row here" "$(caught_by 'NAMES lacks `core.hooksPath`' "$(unlisted "$WORK/section-extra-name.txt")")"
printf '# orchestrate\n\n## 3. Briefs\n\n1. Something else.\n' > "$WORK/skill-without.md"
check "the pointer check catches a skill that does not point at the agent rules" \
  "$(caught_by 'does not point every brief' "$(judge_skill "$WORK/skill-without.md" "$WORK/rules-with.md")")"
printf '# orchestrate\n\n## 3. Briefs\n\n%s\n' "$POINTER" > "$WORK/skill-pointing.md"
check "the pointer check catches a skill pointing at agent rules that lack the rule" \
  "$(caught_by 'points at agent rules that do not hold the rule' "$(judge_skill "$WORK/skill-pointing.md" "$WORK/rules-without.md")")"
check "a skill pointing at agent rules that hold the rule passes" "$(judge_skill "$WORK/skill-pointing.md" "$WORK/rules-with.md")"
check "a skill that only points at the agent rules holds no copy" "$(no_copy "$WORK/skill-pointing.md")"
{ cat "$WORK/skill-pointing.md"; printf '\n%s\n\n%s\n' "$HEADING" "$PARA"; } > "$WORK/skill-copy.md"
check "the copy check catches a word for word copy of the section in a skill" "$([ "$(no_copy "$WORK/skill-copy.md")" != ok ] && echo ok || echo "it passed")"
check "the copy check's failure names the file, the line, the marks and what to do" \
  "$(r="$(no_copy "$WORK/skill-copy.md")"; [[ "$r" == "skill-copy.md line 9 holds 'calls no git', 'starting nothing that could', 'starts itself again without end': point at the section in agent-rules.md and delete the copy" ]] && echo ok || echo "it gave: $r")"
{ cat "$WORK/skill-pointing.md"; printf '\n%s\n' "$PARA"; } > "$WORK/skill-body.md"
check "the copy check catches the body copied without its heading" "$([ "$(no_copy "$WORK/skill-body.md")" != ok ] && echo ok || echo "it passed")"
for ((i = 0; i < ${#MARKS[@]}; i++)); do
  for ((j = i + 1; j < ${#MARKS[@]}; j++)); do
    { cat "$WORK/skill-pointing.md"; printf '\nIn other words, %s, and %s, whatever the setting.\n' "${MARKS[i]}" "${MARKS[j]}"; } > "$WORK/skill-two-marks.md"
    check "the copy check catches a paragraph keeping two marks, '${MARKS[i]}' and '${MARKS[j]}'" "$([ "$(no_copy "$WORK/skill-two-marks.md")" != ok ] && echo ok || echo "it passed")"
  done
done
{ cat "$WORK/skill-pointing.md"; printf '\nGive git a script that calls no git\nand ends by itself, starting nothing that could.\n'; } > "$WORK/skill-split.md"
check "the copy check catches two marks split over two lines of one paragraph" "$([ "$(no_copy "$WORK/skill-split.md")" != ok ] && echo ok || echo "it passed")"
for m in "${MARKS[@]}"; do
  { cat "$WORK/skill-pointing.md"; printf '\nIn other words, %s, whatever the setting.\n' "$m"; } > "$WORK/skill-one-mark.md"
  check "a paragraph keeping one mark alone, '$m', is not read as a copy, so such a copy is not caught" "$(no_copy "$WORK/skill-one-mark.md")"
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
  'A brief for a test that hands git a program names the section "Git settings that name a program" in agent-rules.md.'
  'The fake editor in the sync tests calls no git, so a rebase test never waits.'
  'The marker program calls no git and prints one line.'
  "## Git settings that name a program's arguments"
)
for s in "${ORDINARY[@]}"; do
  { cat "$WORK/skill-pointing.md"; printf '\n%s\n' "$s"; } > "$WORK/skill-ordinary.md"
  check "an ordinary line is not read as a copy: $s" "$(no_copy "$WORK/skill-ordinary.md")"
done
printf -- '---\nname: builder\n---\n\nopening words\n' > "$WORK/prompt-without.md"
check "the prompt's heading count catches a builder prompt without the section" \
  "$(caught_by 'prompt-without.md 0 times' "$(judge_prompt "$WORK/prompt-without.md" "$WORK/rules-with.md")")"
{ cat "$WORK/prompt-without.md"; printf '\n%s\n\n%s\n\n# Global rules and lessons for a builder\n' "$HEADING" "$PARA"; } > "$WORK/prompt-once.md"
check "a builder prompt holding the section once passes" "$(judge_prompt "$WORK/prompt-once.md" "$WORK/rules-with.md")"
{ cat "$WORK/prompt-once.md"; printf '\n%s\n' "$PARA"; } > "$WORK/prompt-twice.md"
check "the prompt's copy count catches a builder prompt holding the rule's body twice" \
  "$(caught_by 'holds 2 paragraphs with two or more' "$(judge_prompt "$WORK/prompt-twice.md" "$WORK/rules-with.md")")"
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
  check "the agent rules hold one paragraph with two or more of the rule's marks, the section's body" \
    "$(c="$(copies "$RULES")"; [ "$c" -eq 1 ] && echo ok || echo "$c paragraphs")"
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
  check "$(basename "$f") holds no paragraph with two or more of the rule's marks" "$(no_copy "$f")"
done

echo ""
echo "passed: $pass, failed: $fail"
echo "SUITE-RESULT passed=$pass failed=$fail"
[ "$fail" -eq 0 ]
