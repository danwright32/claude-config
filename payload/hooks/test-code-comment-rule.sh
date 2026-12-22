#!/usr/bin/env bash
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CLAUDE_MD="${CODE_COMMENT_RULE_CLAUDE_MD:-$DIR/../CLAUDE.md}"
PROMPT="${CODE_COMMENT_RULE_PROMPT:-$DIR/lib/ai-review-prompt.txt}"

pass=0
fail=0
check() {
  if [[ "$2" == "ok" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 ($2)"; fi
}

has_dash() { grep -q -e $'\xe2\x80\x94' -e $'\xe2\x80\x93' <<< "$1"; }

entry_of() {
  awk '
    /^## / { inside = ($0 == "## Code Standards") }
    inside && /^- \*\*Code comments\*\*/ { open = 1; print; next }
    open && /^  - / { print; next }
    { open = 0 }
  ' "$1" 2>/dev/null
}

missing_from_rules() {
  local file="$1" homes entry what phrase
  homes="$(grep -c -e '^- \*\*Code comments\*\*' "$file" 2>/dev/null)"
  [ "$homes" = "1" ] || echo "the Code comments entry is in the file ${homes:-0} times, not once"
  entry="$(entry_of "$file")"
  if [ -z "$entry" ]; then
    echo "no Code comments entry inside the Code Standards section"
    return 0
  fi
  while IFS='|' read -r what phrase; do
    grep -q -F -- "$phrase" <<< "$entry" || echo "the entry does not say $what: no '$phrase'"
  done <<'PHRASES'
whose decision it is and when|Dan, 2026-12-21
that it is the same rule as the shared core|the shared rules every work repository receives
that a change to one is made to both|a change to one is made to both
that code comments are not written|Do not write code comments
what carries intent instead|Names, types, structure, tests, and commit messages carry intent
that a blocker note links its source|External blocker or dependency note with a link
when that note goes|Delete it when the blocker is resolved
that tool directives stay|Tool directives
that license headers stay|License or copyright headers
that a published package's API docs stay|Public API docs
that text a program reads stays|Text consumed at runtime
that code is not left commented out|Never leave commented-out code
that a TODO needs a linked ticket|TODOs without a linked ticket
that a disallowed comment on touched code goes|When you touch code that has a disallowed comment, delete the comment
PHRASES
  has_dash "$entry" && echo "the entry holds an em or en dash"
  return 0
}

missing_from_prompt() {
  local file="$1" item what phrase
  item="$(grep -m 1 -e '^11\. A description that no longer matches the code' "$file" 2>/dev/null)"
  if [ -z "$item" ]; then
    echo "no item 11 about a description that no longer matches the code"
    return 0
  fi
  while IFS='|' read -r what phrase; do
    grep -q -F -- "$phrase" <<< "$item" || echo "item 11 does not ask for $what: no '$phrase'"
  done <<'PHRASES'
every description of one behaviour at once, as before|every other place that describes the same behaviour
a comment the change adds|a comment the change ADDS
one of a kind the rule does not allow|none of the kinds the global code comment rule allows
a blocker note's link|a note on an outside blocker with its link
text a program reads|text a program reads at run time
PHRASES
  has_dash "$item" && echo "item 11 holds an em or en dash"
  return 0
}

gaps="$(missing_from_rules "$CLAUDE_MD")"
check "the global CLAUDE.md carries the code comment standard under Code Standards" \
  "$([ -z "$gaps" ] && echo ok || printf '%s: %s' "$CLAUDE_MD" "$gaps")"
gaps="$(missing_from_prompt "$PROMPT")"
check "item 11 of the review prompt asks for an added comment of a kind the comment rule does not allow" \
  "$([ -z "$gaps" ] && echo ok || printf '%s: %s' "$PROMPT" "$gaps")"

fixture_dir="$(mktemp -d "${TMPDIR:-/tmp}/code-comment-rule.XXXXXX")"
trap 'rm -rf "$fixture_dir"' EXIT
reports() {
  check "$1" "$(grep -q -F -- "$3" <<< "$2" && echo ok || echo "the reader printed '$2'")"
}

{ awk '
    /^- \*\*Code comments\*\*/ { open = 1; next }
    open && /^  - / { next }
    { open = 0; print }
  ' "$CLAUDE_MD" 2>/dev/null
  printf '\n## Somewhere else\n\n'
  entry_of "$CLAUDE_MD"
} > "$fixture_dir/moved.md"
reports "an entry outside the Code Standards section is reported" \
  "$(missing_from_rules "$fixture_dir/moved.md")" "no Code comments entry inside the Code Standards section"

grep -v -F -- 'License or copyright headers' "$CLAUDE_MD" > "$fixture_dir/one-rule-short.md" 2>/dev/null
reports "an entry missing one rule is reported by that rule" \
  "$(missing_from_rules "$fixture_dir/one-rule-short.md")" "no 'License or copyright headers'"

{ cat "$CLAUDE_MD" 2>/dev/null; printf '\n- **Code comments** said a second time.\n'; } > "$fixture_dir/twice.md"
reports "a second entry is reported" \
  "$(missing_from_rules "$fixture_dir/twice.md")" "times, not once"

printf '## Code Standards\n\n- **Code comments** (Dan, 2026-11-27). Give the reason \xe2\x80\x94 and leave out the story.\n' > "$fixture_dir/dash.md"
reports "an em dash in the entry is reported" \
  "$(missing_from_rules "$fixture_dir/dash.md")" "holds an em or en dash"

reports "a rules file that is not there is reported" \
  "$(missing_from_rules "$fixture_dir/absent.md")" "no Code comments entry inside the Code Standards section"

sed 's/^11\. /12. /' "$PROMPT" > "$fixture_dir/renumbered.txt" 2>/dev/null
reports "a renumbered item is reported" \
  "$(missing_from_prompt "$fixture_dir/renumbered.txt")" "no item 11 about a description"

printf '11. A description that no longer matches the code: a comment that still describes what the change replaced. Search for every other place that describes the same behaviour.\n' > "$fixture_dir/old-item.txt"
old_gaps="$(missing_from_prompt "$fixture_dir/old-item.txt")"
reports "an item that asks only for a stale description is reported for the kinds the rule allows" \
  "$old_gaps" "no 'none of the kinds the global code comment rule allows'"
reports "and for the blocker note's link" \
  "$old_gaps" "no 'a note on an outside blocker with its link'"

echo ""
echo "passed: $pass, failed: $fail"
echo "SUITE-RESULT passed=$pass failed=$fail"
[ "$fail" -eq 0 ]
