#!/usr/bin/env bash
#
# test-merge-override-scope.sh: every override word a hook that reads a merge takes lifts its own
# rule and no other (claude-config#4867).
#
# A word that lifts a second rule widens every use of it, and nothing where it is typed says so.
# It has shipped twice: the merge tool's rule and the commit pin shared one word (#347), and
# ALLOW_RED_MERGE=1 let a merge past three rules that each had a word of their own (#4867). Each
# time every rule's own suite was green, because a rule was only ever tried against its own word.
# This suite tries every word against every rule.
#
# lib/merge-overrides.tsv is the one table of which word lifts which rule, and three things are
# held to it:
#
#   1. The hooks. Every hook the hooks block registers that reads a merge (mg_merge_hook_files in
#      lib/merge-gates.sh) has rows in the table, and reads exactly the words its rows name.
#   2. The README. Its table of the words says what the rows say. Measured only in a checkout,
#      since the README is not installed.
#   3. The rules. For a hook that takes more than one word, each rule's refusal is produced by the
#      real hook against a stand in gh, and tried with no word, with each word alone and with each
#      pair of words. The merge is refused unless one of the words given lifts that rule by the
#      table, and a refusal names the rule's own word.
#
# What this cannot see. A word is found in a hook's file where it is read as a glob (*WORD=1*) or
# as a grep pattern, or anywhere outside a comment when its name starts ALLOW_ or SKIP_, so a word
# of another name read another way is not listed. And a rule is tried only through the case this
# file holds for it, so a rule with no row in the table (one no word lifts) is not tried here; each
# hook's own suite holds those.
#
# The merge command is assembled from $MERGE rather than written out, because writing it literally
# makes this file trip the merge gates on the way in.

set -uo pipefail

# Its own wall clock, and whatever it starts stopped with it however it ends (claude-config#465).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

HOOK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TABLE="$HOOK_DIR/lib/merge-overrides.tsv"
MERGE="gh pr me""rge"

passed=0
failed=0
fail() { echo "  FAIL: $1"; failed=$((failed + 1)); }
pass() { passed=$((passed + 1)); }
holds() { case "$1" in *"$2"*) return 0 ;; *) return 1 ;; esac; }
finish() {
  echo "  $passed passed, $failed failed"
  printf 'SUITE-RESULT passed=%s failed=%s\n' "$passed" "$failed"
  [ "$failed" -eq 0 ]
}

for tool in jq python3; do
  command -v "$tool" >/dev/null 2>&1 || {
    echo "FAIL: $(basename "$0"): $tool is not on PATH, so this suite cannot run."
    printf 'SUITE-RESULT passed=0 failed=1\n'
    exit 1
  }
done

WORK="$(mktemp -d "${TMPDIR:-/tmp}/test-override-scope.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
# The refused sign ins a gate could record are this suite's own, never this Mac's (claude-config#1626).
export MT_SIGNIN_LEDGER_DIR="$WORK/gh-signin"

# ---- the table ----
echo "merge-override-scope: the table of override words reads as rows of five fields"

T_HOOK=(); T_WORD=(); T_RULE=(); T_IN=(); T_TEXT=()
bad_rows=""
if [ -f "$TABLE" ]; then
  while IFS= read -r line || [ -n "$line" ]; do
    case "$line" in ''|'#'*) continue ;; esac
    IFS=$'\t' read -r f_hook f_word f_rule f_in f_text f_more <<< "$line"
    if [ -z "$f_hook" ] || [ -z "$f_word" ] || [ -z "$f_rule" ] || [ -z "$f_in" ] || [ -z "$f_text" ] || [ -n "${f_more:-}" ]; then
      bad_rows="$bad_rows [$line]"; continue
    fi
    T_HOOK+=("$f_hook"); T_WORD+=("$f_word"); T_RULE+=("$f_rule"); T_IN+=("$f_in"); T_TEXT+=("$f_text")
  done < "$TABLE"
fi
ROWS="${#T_HOOK[@]}"
if [ "$ROWS" -ge 1 ] && [ -z "$bad_rows" ]; then pass; else
  fail "$TABLE read as $ROWS rows, with these not five fields with a tab between them:$bad_rows"
  finish; exit 1
fi

table_hooks() { printf '%s\n' "${T_HOOK[@]}" | sort -u; }
hook_words() {  # $1 = a hook's file ; prints the words its rows name, sorted
  local i
  for ((i = 0; i < ROWS; i++)); do
    [ "${T_HOOK[$i]}" = "$1" ] && [ "${T_WORD[$i]}" != - ] && printf '%s\n' "${T_WORD[$i]}"
  done | sort -u
}
hook_rules() {  # $1 = a hook's file ; prints the rules its rows name, in the table's order
  local i
  for ((i = 0; i < ROWS; i++)); do
    [ "${T_HOOK[$i]}" = "$1" ] && [ "${T_RULE[$i]}" != - ] && printf '%s\n' "${T_RULE[$i]}"
  done
}
row_of() {  # $1 = a hook's file, $2 = a rule ; prints the row's index
  local i
  for ((i = 0; i < ROWS; i++)); do
    [ "${T_HOOK[$i]}" = "$1" ] && [ "${T_RULE[$i]}" = "$2" ] && { printf '%s' "$i"; return 0; }
  done
  return 1
}
word_rule() {  # $1 = a hook's file, $2 = a word ; prints the rule the word lifts
  local i
  for ((i = 0; i < ROWS; i++)); do
    [ "${T_HOOK[$i]}" = "$1" ] && [ "${T_WORD[$i]}" = "$2" ] && { printf '%s' "${T_RULE[$i]}"; return 0; }
  done
  return 1
}
# A word lifts its own rule and every rule that is a part of it, and no other.
lifts() {  # $1 = a hook's file, $2 = a word, $3 = a rule
  local own at i steps=0
  own="$(word_rule "$1" "$2")" || return 1
  at="$3"
  while [ "$at" != - ] && [ "$steps" -le "$ROWS" ]; do
    [ "$at" = "$own" ] && return 0
    i="$(row_of "$1" "$at")" || return 1
    at="${T_IN[$i]}"; steps=$((steps + 1))
  done
  return 1
}

# A word names one rule, a rule has one word, and a rule a row says it is a part of is a rule of
# the same hook: a table that broke any of those would make the cases below mean something else.
shape=""
for ((i = 0; i < ROWS; i++)); do
  if [ "${T_WORD[$i]}" = - ]; then
    { [ "${T_RULE[$i]}" = - ] && [ "${T_IN[$i]}" = - ]; } || shape="$shape [${T_HOOK[$i]}: a row with no word names a rule]"
    continue
  fi
  [ "${T_RULE[$i]}" != - ] || shape="$shape [${T_WORD[$i]}: no rule]"
  for ((j = i + 1; j < ROWS; j++)); do
    [ "${T_WORD[$j]}" != "${T_WORD[$i]}" ] || shape="$shape [${T_WORD[$i]}: two rows]"
    { [ "${T_HOOK[$j]}" = "${T_HOOK[$i]}" ] && [ "${T_RULE[$j]}" = "${T_RULE[$i]}" ]; } && shape="$shape [${T_HOOK[$i]} ${T_RULE[$i]}: two words]"
  done
  if [ "${T_IN[$i]}" != - ]; then
    row_of "${T_HOOK[$i]}" "${T_IN[$i]}" >/dev/null || shape="$shape [${T_WORD[$i]}: a part of ${T_IN[$i]}, which is no rule of ${T_HOOK[$i]}]"
    [ "${T_IN[$i]}" != "${T_RULE[$i]}" ] || shape="$shape [${T_WORD[$i]}: a part of itself]"
  fi
done
if [ -z "$shape" ]; then pass; else fail "the table does not hold one word to a rule and one rule to a word:$shape"; fi

# ---- 1. the hooks ----
echo "merge-override-scope: each hook that reads a merge reads exactly the words its rows name"

. "$HOOK_DIR/lib/settings-file.sh"
SETTINGS_FILE="$(hook_settings_file "$HOOK_DIR/..")"
merge_hooks=""; merge_gates=""
# shellcheck source=lib/merge-gates.sh
if { . "$HOOK_DIR/lib/merge-gates.sh" 2>/dev/null && declare -F mg_merge_hook_files >/dev/null; }; then
  merge_hooks="$(mg_merge_hook_files "$SETTINGS_FILE" "$HOOK_DIR")"
  merge_gates="$(mg_gate_files "$SETTINGS_FILE" "$HOOK_DIR")"
else
  fail "lib/merge-gates.sh did not load, or has no mg_merge_hook_files, so no hook that reads a merge is listed"
fi
# The listing is read from the hooks block, so it is checked against two things it must hold: the
# gate this suite's cases run, and every gate the guard on gh asks.
missing=""
for g in block-red-merge.sh $merge_gates; do
  printf '%s\n' "$merge_hooks" | grep -x -F -e "$g" >/dev/null || missing="$missing $g"
done
if [ -n "$merge_gates" ] && [ -z "$missing" ]; then pass; else
  fail "control: the hooks listed as reading a merge [$(printf '%s' "$merge_hooks" | tr '\n' ' ')] leave out:${missing:- every merge gate, since none was listed}"
fi
if [ "$(table_hooks)" = "$merge_hooks" ]; then pass; else
  fail "the table's hooks are not the hooks that read a merge. Give each hook a row in lib/merge-overrides.tsv, with - for one that takes no word. The table: [$(table_hooks | tr '\n' ' ')] The hooks block: [$(printf '%s' "$merge_hooks" | tr '\n' ' ')]"
fi

# The words a hook reads, from its file with the comments left out: a word matched as a glob in a
# case (*WORD=1*), one inside a grep's pattern, between its groups, and any name starting ALLOW_ or
# SKIP_, the two the guard on gh takes for an override word (mg__override_name).
words_read() {  # $1 = a hook's file
  grep -v -E '^[[:space:]]*#' "$1" \
    | grep -o -E '[*)][A-Z][A-Z0-9_]*=1[*(]|(ALLOW|SKIP)_[A-Z0-9_]+' \
    | sed -E 's/^[*)]//; s/=1[*(]$//' | sort -u
}
# A reading that found no word would agree with rows that named none, so it is shown to find a
# word read each way. Held as a floor and never as the whole list: a word the table lacks is the
# next check's to report, in its own words.
brm_reads=" $(words_read "$HOOK_DIR/block-red-merge.sh" | tr '\n' ' ')"
quiz_reads=" $(words_read "$HOOK_DIR/pr-merge-quiz.sh" | tr '\n' ' ')"
if holds "$brm_reads" " ALLOW_RED_MERGE " && holds "$brm_reads" " SKIP_MERGE_TOOL " && holds "$quiz_reads" " SKIP_PR_QUIZ "; then pass; else
  fail "control: the words read out of block-red-merge.sh [$brm_reads] and pr-merge-quiz.sh [$quiz_reads] leave out one each is known to read (ALLOW_RED_MERGE and SKIP_MERGE_TOOL as a glob in a case, SKIP_PR_QUIZ in a grep), so the rows below compare with a reading that misses words"
fi
for h in $merge_hooks; do
  reads="$(words_read "$HOOK_DIR/$h" | tr '\n' ' ')"
  named="$(hook_words "$h" | tr '\n' ' ')"
  if [ "$reads" = "$named" ]; then pass; else
    fail "$h reads the override words [$reads] and its rows in lib/merge-overrides.tsv name [$named]. A word a hook takes has one row, naming the one rule it lifts, and a row names a word its hook reads."
  fi
done

# ---- 2. the README ----
echo "merge-override-scope: the README's table says what the rows say"

readme_row() {  # $1 = a row's index ; prints the README's line for it
  if [ "${T_WORD[$1]}" = - ]; then printf '| `%s` | none | %s |' "${T_HOOK[$1]}" "${T_TEXT[$1]}"
  else printf '| `%s` | `%s=1` | %s |' "${T_HOOK[$1]}" "${T_WORD[$1]}" "${T_TEXT[$1]}"; fi
}
scan_root="$(bash "$HOOK_DIR/lib/checkout-root.sh" "$HOOK_DIR/.." 2>/dev/null || true)"
if [ -z "$scan_root" ] || [ ! -f "$scan_root/README.md" ]; then
  echo "SUITE-PART-UNMEASURED the README's table of override words, held to lib/merge-overrides.tsv, because $HOOK_DIR/.. is not the payload of a claude-config checkout"
else
  # The table's lines: the ones that start with a hook's file, under the heading that names them.
  readme_rows="$(awk '
    /^#+ / { on = ($0 ~ /^#+ Override words on a merge/) }
    on && /^\| `[a-z0-9-]+\.sh` \| / { print }
  ' "$scan_root/README.md")"
  want_rows="$(for ((i = 0; i < ROWS; i++)); do readme_row "$i"; printf '\n'; done)"
  if [ -n "$readme_rows" ]; then pass; else
    fail "the README has no table under a heading starting \"Override words on a merge\", so nothing there is held to lib/merge-overrides.tsv"
  fi
  if [ "$readme_rows" = "$want_rows" ]; then pass; else
    fail "$(printf "the README's table of override words is not lib/merge-overrides.tsv row for row. Wanted:\n%s\nThe README holds:\n%s" "$want_rows" "$readme_rows" | sed '2,$s/^/  /')"
  fi
fi

# ---- 3. the rules ----
echo "merge-override-scope: a word lets a merge past its own rule and no other, alone and in pairs"

json() { printf '%s' "$1" | python3 -c 'import json,sys; print(json.dumps(sys.stdin.read()))'; }
denied() { local re='"permissionDecision": *"deny"'; [[ "$1" =~ $re ]]; }

# block-red-merge.sh: a checkout, one carrying its own merge tool, and a gh that answers with the
# pull request and the comparison a case hands it. Each case trips one rule and satisfies the rest.
BRM_SHA='a1b2c3d4e5f60718293a4b5c6d7e8f9012345678'
mkdir -p "$WORK/brm/bin" "$WORK/brm/plain/.git" "$WORK/brm/tool/.git" "$WORK/brm/tool/tools"
printf '#!/usr/bin/env python3\n' > "$WORK/brm/tool/tools/wait_for_checks.py"
cat > "$WORK/brm/bin/gh" <<'SH'
#!/usr/bin/env bash
case "$*" in
  *"/compare/"*) printf '%s\n' "$SCOPE_COMPARE" ;;
  *"/actions/runs"*) printf '%s\n' '{"total_count":0,"workflow_runs":[]}' ;;
  *"pr view"*) printf '%s\n' "$SCOPE_VIEW" ;;
esac
SH
chmod +x "$WORK/brm/bin/gh"
brm_view() {  # $1 = the one check's conclusion
  printf '{"number":7,"baseRefName":"main","headRefName":"feat/x","url":"https://github.com/acme/widget/pull/7","statusCheckRollup":[{"name":"tests","conclusion":"%s"}],"headRefOid":"%s"}' "$1" "$BRM_SHA"
}
BRM_LEVEL='{"status":"ahead","ahead_by":1,"behind_by":0}'
BRM_BEHIND='{"status":"diverged","ahead_by":1,"behind_by":3}'
brm_run() {  # $1 = plain or tool, $2 = the check's conclusion, $3 = the comparison, $4 = the command ; sets OUT and RC
  OUT="$(printf '{"tool_input":{"command":%s},"cwd":%s}' "$(json "$4")" "$(json "$WORK/brm/$1")" \
    | (cd "$WORK/brm/$1" && PATH="$WORK/brm/bin:$PATH" SCOPE_VIEW="$(brm_view "$2")" SCOPE_COMPARE="$3" \
        BRM_SLEEP=true BRM_READ_BUDGET_SECONDS=3600 BRM_OVERRIDE_READ_SECONDS=3600 bash "$HOOK_DIR/block-red-merge.sh" 2>&1))"; RC=$?
}

# require-verification-run.sh: the fixture its own suite runs it against.
HOOK="$HOOK_DIR/require-verification-run.sh"
SCRIPTS="$HOOK_DIR/../skills/verification-guides/scripts"
export CLAUDE_SLEEP_RECORD="/nonexistent/sleep-record.json"
unset CLAUDE_DETACHED_RUN MT_GATE_READ_BUDGET_SECONDS 2>/dev/null || true
vr_fixture=""
if . "$HOOK_DIR/lib/verification-run-fixture.sh" 2>/dev/null && declare -F setup >/dev/null; then vr_fixture=1; fi
vr_run() {  # $1 = the fixture's spec, $2 = the command ; sets OUT and RC
  setup "$1"
  OUT="$(run_hook "$2" 2>&1)"; RC=$?
}

# The case that trips one rule of one hook and no other, run with the words given in front.
# Returns 3 where this file holds no case for the rule.
drive() {  # $1 = a hook's file, $2 = a rule, $3 = the words in front, each with its =1 and a space after
  case "$1 $2" in
    "block-red-merge.sh checks")      brm_run plain FAILURE "$BRM_LEVEL" "$3$MERGE 7 --squash --match-head-commit $BRM_SHA" ;;
    "block-red-merge.sh merge-tool")  brm_run tool SUCCESS "$BRM_LEVEL" "$3$MERGE 7 --squash --match-head-commit $BRM_SHA" ;;
    "block-red-merge.sh up-to-date")  brm_run plain SUCCESS "$BRM_BEHIND" "$3$MERGE 7 --squash --match-head-commit $BRM_SHA" ;;
    "block-red-merge.sh commit-pin")  brm_run plain SUCCESS "$BRM_LEVEL" "$3$MERGE 7 --squash" ;;
    "require-verification-run.sh verification")
      [ -n "$vr_fixture" ] || return 3
      vr_run '{"no_record": true}' "$3$MERGE 7 --squash --match-head-commit $HEAD" ;;
    "require-verification-run.sh screenshots")
      [ -n "$vr_fixture" ] || return 3
      vr_run '{"screens": true, "shots_mode": "block"}' "$3$MERGE 7 --squash --match-head-commit $HEAD" ;;
    *) return 3 ;;
  esac
  return 0
}
refused() { denied "$OUT" || [ "$RC" -ne 0 ]; }

try() {  # $1 = a hook's file, $2 = a rule, the rest = the words given
  local hook="$1" rule="$2" front="" lifted="" w own
  shift 2
  own="${T_WORD[$(row_of "$hook" "$rule")]}"
  for w in "$@"; do
    front="$front$w=1 "
    lifts "$hook" "$w" "$rule" && lifted="$w"
  done
  drive "$hook" "$rule" "$front" || { fail "$hook: this suite holds no case that trips its $rule rule, so [$front] was tried against nothing. Add one to drive()."; return; }
  if [ -n "$lifted" ]; then
    if refused; then
      fail "$hook: the merge its $rule rule refuses was still refused with [$front] in front, and $lifted lifts that rule by lib/merge-overrides.tsv, so either the case trips a second rule or the word no longer lifts its own: ${OUT:0:500}"
    else pass; fi
  elif ! refused; then
    fail "$hook: [${front:-no word}] let a merge past the $rule rule, which only $own=1 lifts by lib/merge-overrides.tsv. A word that lifts a rule other than its own widens every use of it (claude-config#4867): ${OUT:0:300}"
  elif holds "$OUT" "$own=1"; then pass
  else
    fail "$hook: with [${front:-no word}] in front the merge was refused, but not in the words of its $rule rule, which name $own=1, so the case did not reach that rule: ${OUT:0:500}"
  fi
}

tried_hooks=0
for h in $(table_hooks); do
  words=($(hook_words "$h"))
  [ "${#words[@]}" -ge 2 ] || continue
  tried_hooks=$((tried_hooks + 1))
  before="$passed"
  for rule in $(hook_rules "$h"); do
    try "$h" "$rule"
    for ((a = 0; a < ${#words[@]}; a++)); do
      try "$h" "$rule" "${words[$a]}"
      for ((b = a + 1; b < ${#words[@]}; b++)); do
        try "$h" "$rule" "${words[$a]}" "${words[$b]}"
      done
    done
  done
  echo "  $h: $((passed - before)) cases held, of ${#words[@]} words against $(hook_rules "$h" | grep -c .) rules"
done
# Two hooks take more than one word today. A table read as holding none would try nothing above.
if [ "$tried_hooks" -ge 2 ]; then pass; else
  fail "control: $tried_hooks hooks were found to take more than one word, and block-red-merge.sh and require-verification-run.sh both do, so the rules of one of them were tried against nothing"
fi

finish
