#!/usr/bin/env bash
# Tests for the deferral guard (claude-config#430): check-deferrals.sh (the push gate),
# deferral-edit-check.sh (the edit time check) and the one detector they share, lib/deferrals.py.
#
# The REAL hooks are driven with payload JSON on stdin against fixture repositories and files built
# here, and the detector is driven directly with fixture text. Nothing here re-implements the rule
# (L52). Every fixture phrase below is a planted defect the guard must catch (L1), and each clean
# case sits beside the dirty case of the same shape, so a guard that stopped reading would fail the
# dirty one rather than passing both.
#
# This file is one the detector deliberately never judges (its fixtures are made of the phrases),
# and that exemption is itself asserted below, so it cannot quietly widen.
set -uo pipefail

# Its own wall clock, and whatever it starts stopped with it however it ends (claude-config#465).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PUSH_HOOK="$DIR/check-deferrals.sh"
EDIT_HOOK="$DIR/deferral-edit-check.sh"
DETECTOR="$DIR/lib/deferrals.py"

pass=0
fail=0
check() { if [[ "$2" == "ok" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 ($2)"; fi; }

for f in "$PUSH_HOOK" "$EDIT_HOOK" "$DETECTOR" "$DIR/lib/deferral-phrases.txt"; do
  if [ ! -f "$f" ]; then
    echo "test-check-deferrals: $f is not beside this suite, so nothing can be driven." >&2
    printf 'SUITE-NOT-RUN %s\n' "needs $(basename "$f") beside it"
    echo "passed: $pass, failed: $fail"
    printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
    exit 2
  fi
done

WORK="$(mktemp -d "${TMPDIR:-/tmp}/claude-sync-work.deferrals.XXXXXXXX")" || WORK=""
case "${WORK%/}" in
  ''|/|"${HOME%/}") echo "test-check-deferrals: refusing to run: throwaway directory came back as '$WORK'." >&2; exit 2 ;;
esac
trap 'rm -rf "$WORK"' EXIT
WORK="$(cd "$WORK" && pwd -P)"

# ---------------------------------------------------------------------------------------------
# 1. The detector, driven directly with fixture text.
# ---------------------------------------------------------------------------------------------
detect_file() {  # detect_file <path as judged> <text> -> findings on stdout
  printf '%s' "$2" | python3 "$DETECTOR" --file "$1"
}
detect_diff() {  # detect_diff <diff text>
  printf '%s' "$1" | python3 "$DETECTOR" --diff
}
want_finding() {  # want_finding <desc> <output> [needle the output must carry]
  if [ -z "$2" ]; then check "$1" "expected a finding, got none"; return; fi
  if [ -n "${3:-}" ]; then
    case "$2" in *"$3"*) check "$1" ok ;; *) check "$1" "finding did not say [$3], said: $2" ;; esac
  else
    check "$1" ok
  fi
}
want_clean() {  # want_clean <desc> <output>
  if [ -z "$2" ]; then check "$1" ok; else check "$1" "expected no finding, got: $2"; fi
}

# The real case: the README mods table rows that had to split the phrase across two lines to get
# past this check (#2123). Each row's line is found by text it holds split or whole, and is judged
# joined to the line after it, the shape a rejoin gives it, so these real words are held clean
# before and after the README is rejoined (L48). A reworded row fails here rather than passing a
# scan of nothing. The README is the repository's, so it is found through the checkout this copy
# sits in, by the one shared test of that (lib/checkout-root.sh, #1567). The installed copy, which
# the hook suite runs after every pull, is in none and has no README, so there the rows are reported
# unmeasured rather than failing for a file it can never hold (claude-config#2620, L411).
CHECKOUT="$(bash "$DIR/lib/checkout-root.sh" "$DIR/.." 2>/dev/null || true)"
README_NEEDLES=()
if [ -n "$CHECKOUT" ]; then
  README_FILE="$CHECKOUT/README.md"
  README_NEEDLES=('not when it limits it ("for now",' '"stay read only", "read only for now",')
else
  echo "SUITE-PART-UNMEASURED the README mods table rows quoting a limit phrase: $DIR/.. is not the payload of a claude-config checkout, so there is no README.md to read"
fi
for needle in ${README_NEEDLES[@]+"${README_NEEDLES[@]}"}; do
  n="$(grep -n -m 1 -F -- "$needle" "$README_FILE")"
  n="${n%%:*}"
  if [ -z "$n" ]; then
    check "README still holds the row quoting the limit phrase: $needle" "line not found in README.md"
    continue
  fi
  joined="$(sed -n "${n}p;$((n + 1))p" "$README_FILE")"
  joined="${joined//$'\n'/ }"
  case "$joined" in
    *'"for now"'*|*'"read only for now"'*) ;;
    *) check "README line $n joined to the next quotes the phrase whole" "it does not: $joined"; continue ;;
  esac
  out="$(detect_file README.md "$joined")"
  want_clean "the real README line $n, joined to the next, quotes the phrase as a mention" "$out"
done

# DEFERRALS_README_ONLY=1 is this suite's own run of a copy of itself, placed as installed and as a
# fixture checkout (below): only the README rows above, then the result.
if [ -n "${DEFERRALS_README_ONLY:-}" ]; then
  echo "passed: $pass, failed: $fail"
  printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
  [ "$fail" -eq 0 ]
  exit
fi

# The README rows, judged from both places this suite runs (claude-config#2620). Installed, as the
# hook suite after every pull runs it, there is no README, so they are reported unmeasured and the
# suite passes (L411). In a checkout whose README has the row reworded, they still fail (L1).
. "$DIR/lib/placement-copy.sh"
PLACED=(hooks/test-check-deferrals.sh hooks/check-deferrals.sh hooks/deferral-edit-check.sh hooks/lib)
placed_run() { DEFERRALS_README_ONLY=1 bash "$1/hooks/test-check-deferrals.sh" 2>&1; }
if copy="$(placement_copy installed "$WORK/placed-installed" "$DIR/.." "${PLACED[@]}")"; then
  out="$(placed_run "$copy")"; rc=$?
  case "$out" in *"SUITE-PART-UNMEASURED"*README*) said=yes ;; *) said=no ;; esac
  [ "$rc $said" = "0 yes" ] && check "#2620 installed, with no README, the README rows are reported unmeasured and the run passes" ok \
    || check "#2620 installed, with no README, the README rows are reported unmeasured and the run passes" "exit $rc, said: $out"
else
  check "#2620 an installed copy of this suite could be placed" "placement_copy failed"
fi
if copy="$(placement_copy checkout "$WORK/placed-checkout" "$DIR/.." "${PLACED[@]}")"; then
  printf '%s\n' '| mods | listens for its words, not when it limits it ("now and then",' 'and "stay read only") |' \
    > "$WORK/placed-checkout/README.md"
  out="$(placed_run "$copy")"; rc=$?
  case "$out" in *"FAIL: README still holds the row"*) said=yes ;; *) said=no ;; esac
  [ "$rc $said" = "1 yes" ] && check "#2620 in a checkout whose README row is reworded, the README check still fails" ok \
    || check "#2620 in a checkout whose README row is reworded, the README check still fails" "exit $rc, said: $out"
else
  check "#2620 a checkout copy of this suite could be placed" "placement_copy failed"
fi

# The positive control, in the shape of the real Slate finding this guard exists for
# (src/lib/security-headers.ts:13, whose nearest issue number sits four lines away).
REAL_CASE='/**
 * The CSP is frame-ancestors ONLY (no script-src, which would need nonces). A full
 * content CSP is a separate effort.
 *
 * The non-framing hardening is served on EVERY response via next.config
 * headers() (HSTS #1024; nosniff + Referrer-Policy #1030).
 */
export const X = 1;
'
out="$(detect_file src/lib/security-headers.ts "$REAL_CASE")"
want_finding "the real Slate case: a block comment continuation saying separate effort with the issue four lines away" "$out" "src/lib/security-headers.ts:3: separate effort:"

# The finding names file, line, phrase and the line itself, in that order.
out="$(detect_file a.ts $'const a = 1;\n// TODO wire the retry\n')"
want_finding "a // comment carrying TODO is a finding" "$out" "a.ts:2: TODO: // TODO wire the retry"

# The two lines either side rule, in BOTH directions, and its edge.
out="$(detect_file a.ts $'// see #123\n// x\n// TODO wire the retry\n')"
want_clean "an issue number exactly two lines ABOVE clears it" "$out"
out="$(detect_file a.ts $'// TODO wire the retry\n// x\n// see #123\n')"
want_clean "an issue number exactly two lines BELOW clears it" "$out"
out="$(detect_file a.ts $'// see #123\n// x\n// y\n// TODO wire the retry\n')"
want_finding "an issue number three lines above does NOT clear it" "$out" "a.ts:4: TODO:"
out="$(detect_file a.ts $'// TODO wire the retry\n// x\n// y\n// see #123\n')"
want_finding "an issue number three lines below does NOT clear it" "$out" "a.ts:1: TODO:"
out="$(detect_file a.ts $'// TODO wire the retry (#123)\n')"
want_clean "an issue number on the line itself clears it" "$out"
out="$(detect_file a.ts $'// TODO wire the retry\n// https://github.com/Acme-Corp/storefront/issues/2564\n')"
want_clean "a GitHub issue URL counts as the reference" "$out"
out="$(detect_file a.ts $'// TODO wire the retry, see #\n')"
want_finding "a bare hash with no digits is not a reference" "$out" "TODO"

# Comment versus code string: the phrase inside a string literal is never a finding.
out="$(detect_file a.ts $'const s = "good enough for now";\nconst t = \'TODO later\';\n')"
want_clean "a phrase inside a string literal is not a comment" "$out"
out="$(detect_file a.ts $'const s = "for now"; // for now, until the flag flips\n')"
want_finding "the same phrase in the trailing comment of a line that also holds it in a string IS a finding" "$out" "a.ts:1: for now:"
out="$(detect_file a.ts $'const url = "https://x.example/for now";\n')"
want_clean "a // inside a URL in a string is not a comment marker" "$out"
# "later" was dropped from the shipped list for firing on ordinary sentences (see the header of
# check-deferrals.sh), so the string literal rule the issue asks for is proved with a fixture
# list that still carries it, driven through --phrases.
printf 'later  # fixture only\n' > "$WORK/later-phrases.txt"
out="$(printf '%s' $'const s = "do it later";\nsetTimeout(later, 1);\n' | python3 "$DETECTOR" --phrases "$WORK/later-phrases.txt" --file a.ts)"
want_clean "later inside a string literal or as an identifier must not fire" "$out"
out="$(printf '%s' $'const s = 1; // do it later\n' | python3 "$DETECTOR" --phrases "$WORK/later-phrases.txt" --file a.ts)"
want_finding "and the fixture list does see later in a comment, so the clean case above is not a blind detector" "$out" "later"

# Markdown: every line is prose, no marker needed.
out="$(detect_file docs/notes.md $'# Retention\n\nAccepted, for now, with the trade stated.\n')"
want_finding "a markdown line carrying a phrase is a finding" "$out" "docs/notes.md:3: for now:"
out="$(detect_file docs/notes.md $'Accepted, for now, with the trade stated (#77).\n')"
want_clean "a markdown line with its issue number is clean" "$out"

# A phrase QUOTED as the subject of a sentence is a mention, not a deferral (claude-config#2133):
# the README mods table names the words a mod listens for, and had to split them across two lines
# to get past this check. Only a short span (six words at most) inside backticks or double quotes
# closed on the same line is skipped; every way around that is still a finding.
out="$(detect_file docs/notes.md $'The mod skips a limit ("for now", "today", "this session").\n')"
want_clean "a phrase inside double quotes is a mention" "$out"
out="$(detect_file docs/notes.md $'Dan\'s "read only for now" turns the mode on.\n')"
want_clean "a short double quoted span holding the phrase is a mention" "$out"
out="$(detect_file docs/notes.md $'The mod listens for `for now` as a limit.\n')"
want_clean "a phrase inside backticks is a mention" "$out"
out="$(detect_file a.ts $'const a = 1; // listens for "for now" and `follow up` as limits\n')"
want_clean "a quoted phrase in a code comment is a mention" "$out"
out="$(detect_file docs/notes.md $'The mod listens for the limit, for now.\n')"
want_finding "the same words as plain prose are still a finding" "$out" "docs/notes.md:1: for now:"
out="$(detect_file docs/notes.md $'Leave the "retry" flag off for now.\n')"
want_finding "a deferral beside a short quoted word elsewhere is still a finding" "$out" "docs/notes.md:1: for now:"
out="$(detect_file docs/notes.md $'Leave the `retry` flag off for now.\n')"
want_finding "a deferral beside a short backticked word elsewhere is still a finding" "$out" "docs/notes.md:1: for now:"
out="$(detect_file docs/notes.md $'Accepted "for now, with the trade stated.\n')"
want_finding "an unclosed double quote hides nothing" "$out" "docs/notes.md:1: for now:"
out="$(detect_file docs/notes.md $'Accepted `for now, with the trade stated.\n')"
want_finding "a lone backtick hides nothing" "$out" "docs/notes.md:1: for now:"
out="$(detect_file docs/notes.md $'Accepted "for now, with\nthe trade stated".\n')"
want_finding "a double quote closed only on the NEXT line hides nothing" "$out" "docs/notes.md:1: for now:"
out="$(detect_file docs/notes.md $'Accepted `for now, with\nthe trade stated`.\n')"
want_finding "a backtick closed only on the NEXT line hides nothing" "$out" "docs/notes.md:1: for now:"
out="$(detect_file docs/notes.md $'The note says "we will wire the retry properly for now and tidy it".\n')"
want_finding "a quoted span longer than six words is judged, so a quoted deferral sentence is still a finding" "$out" "docs/notes.md:1: for now:"
out="$(detect_file docs/notes.md $'Use a 5" pipe, for now, then "the long one".\n')"
want_finding "an inch mark straight after a digit opens no span, so it cannot pair with a later quote" "$out" "docs/notes.md:1: for now:"
out="$(detect_file docs/notes.md $'Keep the x"for now"y flag off.\n')"
want_finding "a quote run into the words either side is not a mention" "$out" "docs/notes.md:1: for now:"
out="$(detect_file docs/notes.md $'The mod listens for \'for now\' as a limit.\n')"
want_finding "single quotes are not a quote here (apostrophes would pair), so the phrase is a finding" "$out" "docs/notes.md:1: for now:"

# A phrase written as the END of a proper name is a name, not a deferral (claude-config#3019): a
# table of booking counts named calendar event types ending in Follow Up and was refused three
# times. A name is the phrase in Title Case, every word a capital and then lower case letters, run
# straight on (spaces only) from another capitalised word of two letters or more, on a line that
# is not a markdown heading. Every way around that is still a finding.
out="$(detect_file docs/counts.md $'| Event type | Bookings |\n| --- | --- |\n| Customer Follow Up | 12 |\n| Partner Follow Up | 3 |\n')"
want_clean "a Title Case name ending in Follow Up, in a table cell, is a name" "$out"
out="$(detect_file docs/counts.md $'| Customer Follow-Up | 12 |\n')"
want_clean "the hyphenated spelling of the same name is a name" "$out"
out="$(detect_file a.ts $'// counts bookings of the Customer Follow Up event type\n')"
want_clean "the name inside a code comment is a name" "$out"
out="$(detect_file docs/counts.md $'| Customer Follow Up | 12 |\n| | we will follow up on the stragglers |\n')"
want_finding "the lower case phrase putting work off is still a finding, beside the name" "$out" "docs/counts.md:2: follow up:"
out="$(detect_file docs/counts.md $'Follow Up with the vendor about the cap.\n')"
want_finding "the phrase capitalised at the start of a sentence is not a name" "$out" "docs/counts.md:1: Follow Up:"
out="$(detect_file docs/counts.md $'Done. Follow Up with the vendor.\n')"
want_finding "a capitalised word before a full stop does not make a name" "$out" "Follow Up"
out="$(detect_file docs/counts.md $'A Follow Up is needed on the cap.\n')"
want_finding "a one letter word before the phrase does not make a name" "$out" "Follow Up"
out="$(detect_file docs/counts.md $'Customer follow up is owed on the cap.\n')"
want_finding "a lower case phrase after a capitalised word is not a name" "$out" "follow up"
out="$(detect_file docs/counts.md $'Customer Follow up is owed on the cap.\n')"
want_finding "a phrase only partly capitalised is not a name" "$out" "Follow up"
out="$(detect_file docs/counts.md $'RELEASE FOLLOW UP on the cap.\n')"
want_finding "a phrase in capitals is not Title Case, so it is not a name" "$out" "FOLLOW UP"
out="$(detect_file docs/counts.md $'## Release Follow Up\n')"
want_finding "a Title Case markdown heading is Title Case by style, so it is not a name" "$out" "Follow Up"
out="$(detect_file docs/counts.md $'| Customer Follow Up | TODO wire the reminder |\n')"
want_finding "a real deferral on the same line as a name is still a finding" "$out" "TODO"
out="$(detect_file docs/counts.md $'Customer Follow Up counts are low, for now.\n')"
want_finding "a later phrase on the line is still judged after a name is skipped" "$out" "for now"

# Word boundaries and case.
out="$(detect_file a.ts $'// todo: tidy this\n')"
want_finding "matching is case insensitive" "$out" "todo"
out="$(detect_file a.ts $'// the todos array is rendered here\n')"
want_clean "a phrase inside a longer word does not match" "$out"
out="$(detect_file a.ts $'// this is deferred work run by after()\n')"
want_clean "bare deferred (the narrowed phrase) does not fire on Slate's after() vocabulary" "$out"
out="$(detect_file a.ts $'// the 14 day horizon is deferred pending a 200 agent soak\n')"
want_finding "deferred pending does fire" "$out" "deferred pending"

# Comment syntax by file kind.
out="$(detect_file run.sh $'#!/usr/bin/env bash\necho hi # for now, no lock\n')"
want_finding "a # comment in a shell script" "$out" "run.sh:2: for now:"
out="$(detect_file a.ts $'const tag = "#for now";\nconst n = 3 # for now\n')"
want_clean "a # in TypeScript is not a comment marker" "$out"
out="$(detect_file q.sql $'select 1; -- for now, no index\n')"
want_finding "a -- comment in SQL" "$out" "q.sql:1: for now:"
out="$(detect_file a.ts $'const n = a -- b; // fine\nconst m = 2; // TODO\n')"
want_finding "a -- in TypeScript is not a comment marker but the // still is" "$out" "a.ts:2: TODO:"
out="$(detect_file page.html $'<div>\n<!-- for now the footer is static -->\n</div>\n')"
want_finding "an HTML comment" "$out" "page.html:2: for now:"
out="$(detect_file a.ts $'/* the cache is\n   good enough for now\n   and revisited later */\nconst x = 1;\n')"
want_finding "a block comment body with no leading star" "$out" "a.ts:2: for now:"
out="$(detect_file a.ts $'/* done */ const x = 1; // TODO\n')"
want_finding "a closed block comment followed by a line comment on the same line" "$out" "TODO"

# Diff mode: only ADDED lines are judged, context can clear, a removed line cannot.
out="$(detect_diff $'--- a/x.ts\n+++ b/x.ts\n@@ -1,3 +1,4 @@\n const a = 1;\n+// for now we skip the lock\n+const b = 2;\n const c = 3;\n')"
want_finding "an added comment line in a hunk is a finding at its NEW line number" "$out" "x.ts:2: for now:"
out="$(detect_diff $'--- a/x.ts\n+++ b/x.ts\n@@ -1,3 +1,4 @@\n // tracked as #55\n+// for now we skip the lock\n+const b = 2;\n const c = 3;\n')"
want_clean "a context line two above carrying the issue clears the added line" "$out"
out="$(detect_diff $'--- a/x.ts\n+++ b/x.ts\n@@ -1,3 +1,3 @@\n-// tracked as #55\n+// for now we skip the lock\n const b = 2;\n const c = 3;\n')"
want_finding "a REMOVED line carrying the issue cannot clear the added line" "$out" "for now"
out="$(detect_diff $'--- a/x.ts\n+++ b/x.ts\n@@ -1,3 +1,2 @@\n-// TODO old\n const b = 2;\n const c = 3;\n')"
want_clean "a removed TODO is not judged" "$out"
out="$(detect_diff $'--- a/x.ts\n+++ b/x.ts\n@@ -1,3 +1,3 @@\n const a = 1;\n // TODO never added by this push\n const c = 3;\n')"
want_clean "a context line carrying a phrase is not judged, only added lines are" "$out"
out="$(detect_diff $'--- /dev/null\n+++ b/new.md\n@@ -0,0 +1,2 @@\n+# Plan\n+Punt on the widget until someday.\n')"
want_finding "a brand new file in a diff" "$out" "new.md:2:"

# The exemptions, asserted rather than assumed.
out="$(detect_file "$DIR/lib/deferral-phrases.txt" $'TODO # a phrase\n')"
want_clean "the phrase list itself is never judged" "$out"
out="$(detect_file payload/hooks/test-anything.sh $'# TODO fixture\n')"
want_clean "a config repo suite under payload/hooks is never judged" "$out"
out="$(detect_file /somewhere/tests/test-anything.sh $'# TODO fixture\n')"
want_clean "a config repo suite under tests/ is never judged" "$out"
out="$(detect_file payload/hooks/some-hook.sh $'# TODO fixture\n')"
want_finding "a hook that is not a suite IS judged, so the suite exemption is not the whole directory" "$out" "TODO"
out="$(detect_file scripts/test-thing.ts $'// TODO fixture\n')"
want_finding "a test file in another shape (Slate's scripts/test-*.ts) is judged" "$out" "TODO"

# A missing phrase list is a refusal, never a clean scan of nothing (L98).
printf '%s' $'// TODO\n' | python3 "$DETECTOR" --phrases "$WORK/no-such-list.txt" --file a.ts >/dev/null 2>"$WORK/err.txt"; rc=$?
[ "$rc" -eq 3 ] && check "a missing phrase list exits 3" ok || check "a missing phrase list exits 3" "exit $rc"
case "$(cat "$WORK/err.txt")" in *"could not read the phrase list"*) check "and says so" ok ;; *) check "and says so" "said: $(cat "$WORK/err.txt")" ;; esac

# ---------------------------------------------------------------------------------------------
# 2. The push hook, end to end, against fixture repositories.
# ---------------------------------------------------------------------------------------------
G=(git -c user.name=t -c user.email=t@t -c commit.gpgsign=false)
mk_repo() {  # mk_repo <name> -> prints the work tree; main pushed to a bare origin, one clean commit
  local root="$WORK/$1"
  mkdir -p "$root"
  "${G[@]}" init -q --bare "$root/origin.git"
  "${G[@]}" init -q -b main "$root/work"
  (
    cd "$root/work" || exit 1
    echo baseline > README.md
    "${G[@]}" add README.md && "${G[@]}" commit -qm init
    "${G[@]}" remote add origin "$root/origin.git"
    "${G[@]}" push -qu origin main
  ) >/dev/null 2>&1
  printf '%s' "$root/work"
}
commit_file() {  # commit_file <work tree> <path> <content>
  ( cd "$1" && mkdir -p "$(dirname "$2")" && printf '%s' "$3" > "$2" && "${G[@]}" add "$2" && "${G[@]}" commit -qm "add $2" ) >/dev/null 2>&1
}
run_push() {  # run_push <cwd> <command> [<NAME=value>...] -> RC, MSG; the rest are variables for the gate's process
  local p cwd="$1" cmd="$2"; shift 2
  p="$(HK_CMD="$cmd" HK_CWD="$cwd" python3 -c 'import json,os,sys
sys.stdout.write(json.dumps({"tool_name":"Bash","tool_input":{"command":os.environ["HK_CMD"]},"cwd":os.environ["HK_CWD"]}))')"
  MSG="$(printf '%s' "$p" | env "$@" bash "$PUSH_HOOK" 2>&1 >"$WORK/push-stdout")"; RC=$?
  OUT="$(cat "$WORK/push-stdout")"
}
# want_notice <ERE> <desc>: an allowed push's notice is the systemMessage on stdout, the one place
# Claude Code shows a PreToolUse hook that exits 0 (claude-config#1906).
. "$DIR/lib/hook-notice.sh"
want_notice() {
  local why; why="$(hook_notice_verdict "$OUT" "$1")"
  if [ -z "$why" ]; then check "$2" ok; else check "$2" "$why"; fi
}
want_rc() {  # want_rc <expected> <desc>
  if [ "$RC" = "$1" ]; then check "$2" ok; else check "$2" "expected exit $1, got $RC; said: ${MSG:0:300}"; fi
}
want_says() {  # want_says <needle> <desc>
  case "$MSG" in *"$1"*) check "$2" ok ;; *) check "$2" "message did not say [$1], said: ${MSG:0:300}" ;; esac
}
want_silent() {  # want_silent <desc>
  if [ -z "$MSG" ]; then check "$1" ok; else check "$1" "expected nothing on stderr, got: ${MSG:0:200}"; fi
}

# The positive control: a committed comment with a phrase and no issue blocks a plain push.
W="$(mk_repo p1)"
commit_file "$W" src/a.ts $'export const a = 1;\n// good enough for now, the lock comes with the outbox\n'
run_push "$W" "git push"
want_rc 2 "push hook: a committed deferral with no issue blocks the push"
want_says "PUSH BLOCKED" "push hook: the refusal is named as a block"
want_says "src/a.ts:2: for now:" "push hook: the refusal names the file, the line and the phrase"
want_says "SKIP_DEFERRAL_CHECK=1" "push hook: the refusal names the override"
want_says "explain to the user" "push hook: the refusal says to explain before overriding"
want_says "file the issue" "push hook: the refusal says what to do"

# The same line with the issue two lines below passes.
W="$(mk_repo p2)"
commit_file "$W" src/a.ts $'export const a = 1;\n// good enough for now, the lock comes with the outbox\n// (the outbox is its own change)\n// tracked in #4321\n'
run_push "$W" "git push"
want_rc 0 "push hook: the same comment with #NNNN two lines below is allowed"
want_silent "push hook: an allowed push says nothing"

# The same phrase inside a string literal passes.
W="$(mk_repo p3)"
commit_file "$W" src/a.ts $'export const label = "good enough for now";\n'
run_push "$W" "git push"
want_rc 0 "push hook: the phrase inside a string literal is not a finding"

# Markdown is judged whole.
W="$(mk_repo p4)"
commit_file "$W" docs/plan.md $'# Plan\n\nThe widget is future work.\n'
run_push "$W" "git push"
want_rc 2 "push hook: a markdown line is judged"
want_says "docs/plan.md:3: future work:" "push hook: the markdown finding names the line"

# The escape hatch, inline on the push, one command.
W="$(mk_repo p5)"
commit_file "$W" src/a.ts $'// TODO wire the retry\n'
run_push "$W" "SKIP_DEFERRAL_CHECK=1 git push"
want_rc 0 "push hook: SKIP_DEFERRAL_CHECK=1 allows the push"
run_push "$W" "git push"
want_rc 2 "push hook: and the same repo without the override is still blocked, so the hatch is what allowed it"

# A push from a session rooted elsewhere, reaching the repo through the command.
W="$(mk_repo p6)"
commit_file "$W" src/a.ts $'// TODO wire the retry\n'
mkdir -p "$WORK/elsewhere"
run_push "$WORK/elsewhere" "cd $W && git push"
want_rc 2 "push hook: cd-then-push from a non-repo cwd is still judged"
run_push "$WORK/elsewhere" "git -C $W push"
want_rc 2 "push hook: git -C push from a non-repo cwd is still judged"

# Only ADDED lines: a pre-existing deferral untouched by this push is not this push's fault.
W="$(mk_repo p7)"
commit_file "$W" src/a.ts $'// TODO wire the retry\n'
( cd "$W" && "${G[@]}" push -q origin main ) >/dev/null 2>&1
commit_file "$W" src/b.ts $'export const b = 2;\n'
run_push "$W" "git push"
want_rc 0 "push hook: a deferral already upstream is not judged again"

# Removing a deferral is never a finding.
W="$(mk_repo p8)"
commit_file "$W" src/a.ts $'// TODO wire the retry\nexport const a = 1;\n'
( cd "$W" && "${G[@]}" push -q origin main ) >/dev/null 2>&1
commit_file "$W" src/a.ts $'export const a = 1;\n'
run_push "$W" "git push"
want_rc 0 "push hook: a push that removes a deferral is allowed"

# The pending commit, when the same command commits before it pushes.
W="$(mk_repo p9)"
( cd "$W" && mkdir -p src && printf '%s' $'// for now the cap is 7\n' > src/a.ts ) >/dev/null 2>&1
run_push "$W" "cd $W && git add src/a.ts && git commit -qm cap && git push"
want_rc 2 "push hook: a deferral in a file the chained add names is judged before the commit exists"
want_says "about to commit" "push hook: a pending finding says it was read from what the command would stage"
run_push "$W" "cd $W && git push"
want_rc 0 "push hook: a push on its own ignores the same untracked file (the working tree is not the push)"
( cd "$W" && printf '%s' $'// TODO stranger\n' > stranger.ts ) >/dev/null 2>&1
run_push "$W" "cd $W && git add src/a.ts && git commit -qm cap && git push"
want_says "src/a.ts:1: for now:" "push hook: the named file is judged"
case "$MSG" in *stranger.ts*) check "push hook: an untracked file the add does not name is NOT judged" "stranger.ts was read" ;; *) check "push hook: an untracked file the add does not name is NOT judged" ok ;; esac
run_push "$W" "cd $W && git add -A && git commit -qm cap && git push"
want_says "stranger.ts:1: TODO:" "push hook: git add -A takes the stranger, so it is judged"
( cd "$W" && "${G[@]}" add src/a.ts ) >/dev/null 2>&1
run_push "$W" "cd $W && git commit -qm cap && git push"
want_rc 2 "push hook: content already in the index is judged by a bare commit and push"

# A command that commits before it pushes, on a branch already level with its upstream, answers for
# the commit it is about to make and not for the one already on the remote (claude-config#441). The
# shared range helper dropped to HEAD~1 here, so the TODO already pushed was blamed on this push.
W="$(mk_repo p13)"
commit_file "$W" src/a.ts $'// TODO wire the retry\n'
( cd "$W" && "${G[@]}" push -q origin main && printf '%s' $'export const b = 2;\n' > b.ts ) >/dev/null 2>&1
run_push "$W" "cd $W && git add b.ts && git commit -qm b && git push"
want_rc 0 "push hook: a commit then push does not answer for a deferral already on the remote"
( cd "$W" && printf '%s' $'// TODO a new one\n' > c.ts ) >/dev/null 2>&1
run_push "$W" "cd $W && git add c.ts && git commit -qm c && git push"
want_rc 2 "push hook: and the same shape still judges the commit it is about to make"

# An add naming a path beside a commit -a takes both (claude-config#457 item 4): the tracked edit
# -a commits, and the untracked file the add names.
W="$(mk_repo p15)"
commit_file "$W" src/a.ts $'export const a = 1;\n'
( cd "$W" && "${G[@]}" push -q origin main && printf '%s' $'// TODO tracked edit nobody named\n' >> src/a.ts \
    && printf '%s' $'export const n = 1;\n' > n.ts ) >/dev/null 2>&1
run_push "$W" "cd $W && git add n.ts && git commit -qam n && git push"
want_rc 2 "push hook: an add beside commit -a judges the tracked edit -a takes"
W="$(mk_repo p16)"
( cd "$W" && printf '%s' $'// TODO in the named new file\n' > n.ts ) >/dev/null 2>&1
run_push "$W" "cd $W && git add n.ts && git commit -qam n && git push"
want_rc 2 "push hook: an add beside commit -a judges the untracked file it names"

# A branch REBASED onto a newer main and force pushed (claude-config#456). Its upstream still named
# the pre rebase tip, so the range began at the old fork point and a deferral that another pull
# request had already merged into main was blamed on this push, which is how the hook refused a
# force push over two lines nobody on the branch wrote (L11).
W="$(mk_repo p14)"
(
  cd "$W" || exit 1
  "${G[@]}" checkout -q -b feat
  printf '%s' $'export const f = 1;\n' > f.ts && "${G[@]}" add f.ts && "${G[@]}" commit -qm f
  "${G[@]}" push -qu origin feat
  "${G[@]}" checkout -q main
) >/dev/null 2>&1
commit_file "$W" src/merged.ts $'// TODO already merged by someone else\n'
(
  cd "$W" || exit 1
  "${G[@]}" push -q origin main
  "${G[@]}" checkout -q feat
  "${G[@]}" rebase -q main
) >/dev/null 2>&1
run_push "$W" "cd $W && git push --force-with-lease"
want_rc 0 "push hook: a rebased branch's force push does not answer for main's deferral (#456)"
( cd "$W" && printf '%s' $'// TODO this branch adds\n' > mine.ts && "${G[@]}" add mine.ts && "${G[@]}" commit -qm mine ) >/dev/null 2>&1
run_push "$W" "cd $W && git push --force-with-lease"
want_rc 2 "push hook: and the same rebased branch still answers for its own deferral"
case "$MSG" in *merged.ts*) check "push hook: the rebased branch's refusal names only its own line" "it named main's merged.ts" ;; *) check "push hook: the rebased branch's refusal names only its own line" ok ;; esac

# The guard's own files and the config repo's suites never block a push of themselves.
W="$(mk_repo p10)"
commit_file "$W" payload/hooks/test-something.sh $'# TODO fixture text for a suite\n'
commit_file "$W" payload/hooks/lib/deferral-phrases.txt $'TODO # the marker\n'
run_push "$W" "git push"
want_rc 0 "push hook: the phrase list and a suite under payload/hooks are exempt"

# A repository with nothing to compare against skips OUT LOUD (L98).
mkdir -p "$WORK/lonely" && ( cd "$WORK/lonely" && "${G[@]}" init -q -b main . && printf '%s' $'// TODO\n' > a.ts && "${G[@]}" add a.ts && "${G[@]}" commit -qm one ) >/dev/null 2>&1
run_push "$WORK/lonely" "git push"
want_rc 0 "push hook: a repo with one commit and no upstream is allowed"
want_says "check-deferrals: skipped" "push hook: and it says it skipped rather than passing silently"
want_notice "check-deferrals: skipped" "#1906 push hook: and says it where the person sees it"

# Not a push: nothing to judge, nothing said.
W="$(mk_repo p11)"
commit_file "$W" src/a.ts $'// TODO wire the retry\n'
run_push "$W" "git status"
want_rc 0 "push hook: a command that is not a push is ignored"
want_silent "push hook: and says nothing"
run_push "$W" "echo 'git push'"
want_rc 0 "push hook: a command that merely mentions a push is ignored"

# A detector that cannot run is a skip out loud, not a pass. Driven by pointing the hook at a
# copy of itself whose lib/ holds no detector.
mkdir -p "$WORK/nolib/lib"
cp "$PUSH_HOOK" "$WORK/nolib/check-deferrals.sh"
python3 "$DIR/lib/install-hook-libs.py" "$DIR/lib" "$WORK/nolib/lib" push-scope.sh merge-refusal-words.sh \
  || check "#2204 push-scope.sh could be installed into the copy with no detector" "the install refused"
W="$(mk_repo p12)"
commit_file "$W" src/a.ts $'// TODO wire the retry\n'
p="$(HK_CMD="git push" HK_CWD="$W" python3 -c 'import json,os,sys
sys.stdout.write(json.dumps({"tool_name":"Bash","tool_input":{"command":os.environ["HK_CMD"]},"cwd":os.environ["HK_CWD"]}))')"
MSG="$(printf '%s' "$p" | bash "$WORK/nolib/check-deferrals.sh" 2>&1 >/dev/null)"; RC=$?
want_rc 0 "push hook: with no detector beside it the push is allowed"
want_says "deferrals.py is not beside this hook" "push hook: and the skip names what was missing"

# ---------------------------------------------------------------------------------------------
# 3. The edit hook, driven with PostToolUse payloads against real files.
# ---------------------------------------------------------------------------------------------
run_edit() {  # run_edit <json payload> -> RC, MSG
  MSG="$(printf '%s' "$1" | bash "$EDIT_HOOK" 2>&1 >/dev/null)"; RC=$?
}
edit_payload() {  # edit_payload <tool> <file> <new_string or content> [old_string]
  python3 - "$1" "$2" "$3" "${4:-}" <<'PY'
import json, sys
tool, path, new, old = sys.argv[1:5]
if tool == "Write":
    tool_input = {"file_path": path, "content": new}
elif tool == "MultiEdit":
    tool_input = {"file_path": path, "edits": [
        {"old_string": "zzz", "new_string": "const z = 0;"},
        {"old_string": old, "new_string": new}]}
else:
    tool_input = {"file_path": path, "old_string": old, "new_string": new}
sys.stdout.write(json.dumps({"tool_name": tool, "tool_input": tool_input, "tool_response": {"success": True}}))
PY
}
E="$WORK/edits"; mkdir -p "$E/docs" "$E/payload/hooks/lib" "$E/tests"
git init -q "$E" >/dev/null 2>&1

# Positive control: a Write whose content carries a deferral with no issue.
printf '%s' $'export const a = 1;\n// good enough for now\n' > "$E/w.ts"
run_edit "$(edit_payload Write "$E/w.ts" $'export const a = 1;\n// good enough for now\n')"
want_rc 2 "edit hook: a Write carrying a deferral with no issue is refused"
want_says "DEFERRAL WITHOUT AN ISSUE" "edit hook: the refusal is named"
want_says "w.ts:2: for now:" "edit hook: the refusal names the file, the line and the phrase"
want_says "file the issue" "edit hook: the refusal says what to do"

# The same Write with the issue two lines away passes.
run_edit "$(edit_payload Write "$E/w.ts" $'export const a = 1;\n// good enough for now\n// until the outbox lands\n// tracked in #4321\n')"
want_rc 0 "edit hook: a Write with #NNNN two lines below the phrase is allowed"
want_silent "edit hook: an allowed edit says nothing"

# An Edit: the new text is located in the REAL file, so an issue number already sitting two lines
# above the edited region (and not in the new text at all) clears it.
printf '%s' $'// the cap is tracked in #216\n// and stays until the soak\n// for now the cap is 7\nexport const cap = 7;\n' > "$E/e.ts"
run_edit "$(edit_payload Edit "$E/e.ts" $'// for now the cap is 7\nexport const cap = 7;' 'export const cap = 14;')"
want_rc 0 "edit hook: an Edit whose new text sits two lines below an existing issue number in the file is allowed"
printf '%s' $'// the cap is tracked in #216\n// and stays until the soak\n// and a third line\n// for now the cap is 7\nexport const cap = 7;\n' > "$E/e.ts"
run_edit "$(edit_payload Edit "$E/e.ts" $'// for now the cap is 7\nexport const cap = 7;' 'export const cap = 14;')"
want_rc 2 "edit hook: the same Edit with the issue number three lines above is refused, so the file really was read"
want_says "e.ts:4: for now:" "edit hook: and the line number is the REAL line in the file, not the line in the fragment"

# The phrase inside a string literal written by an Edit is not a finding.
printf '%s' $'export const s = "for now";\n' > "$E/s.ts"
run_edit "$(edit_payload Edit "$E/s.ts" 'export const s = "for now";' 'export const s = "x";')"
want_rc 0 "edit hook: a phrase inside a string literal is not a finding"

# MultiEdit: each edit's new_string is judged.
printf '%s' $'const z = 0;\n// TODO wire the retry\n' > "$E/m.ts"
run_edit "$(edit_payload MultiEdit "$E/m.ts" $'// TODO wire the retry' 'old')"
want_rc 2 "edit hook: a MultiEdit whose second edit carries a deferral is refused"
want_says "m.ts:2: TODO:" "edit hook: the MultiEdit finding names the line"

# Markdown written by a Write.
run_edit "$(edit_payload Write "$E/docs/plan.md" $'# Plan\n\nWe punt on the widget.\n')"
want_rc 2 "edit hook: a markdown Write is judged whole"
want_says "plan.md:3: punt:" "edit hook: the markdown finding names the line"

# The new text not where the tool said: the fragment is judged alone and the message says so.
run_edit "$(edit_payload Edit "$E/does-not-exist.ts" $'// TODO wire the retry' 'old')"
want_rc 2 "edit hook: an Edit whose file cannot be read still judges the new text"
want_says "new text line 1" "edit hook: and says the line numbers count from the new text"
want_says "not found where the tool said" "edit hook: and says the neighbours were not read"

# Exemptions: the phrase list, the guard's own files, and this repo's suites.
run_edit "$(edit_payload Write "$E/payload/hooks/lib/deferral-phrases.txt" $'TODO # marker\n')"
want_rc 0 "edit hook: the phrase list is never judged"
run_edit "$(edit_payload Write "$E/payload/hooks/test-anything.sh" $'# TODO fixture\n')"
want_rc 0 "edit hook: a suite under payload/hooks is never judged"
run_edit "$(edit_payload Write "$E/tests/test-anything.sh" $'# TODO fixture\n')"
want_rc 0 "edit hook: a suite under tests/ is never judged"
run_edit "$(edit_payload Write "$E/payload/hooks/deferral-edit-check.sh" $'# TODO in the hook header\n')"
want_rc 0 "edit hook: the guard's own hook file is never judged"
run_edit "$(edit_payload Write "$E/payload/hooks/other-hook.sh" $'# TODO in some other hook\n')"
want_rc 2 "edit hook: another hook in the same directory IS judged, so the exemption is by name"

# Unreadable payloads fail quiet.
run_edit '{not json'
want_rc 0 "edit hook: an unreadable payload is allowed"
want_silent "edit hook: and says nothing"
run_edit '{"tool_name":"Edit","tool_input":{}}'
want_rc 0 "edit hook: a payload naming no file is allowed"
run_edit ''
want_rc 0 "edit hook: an empty payload is allowed"
run_edit '{"tool_name":"Edit","tool_input":{"file_path":"'"$E/w.ts"'","new_string":7}}'
want_rc 0 "edit hook: a new_string that is not text is allowed"

# --- the detector's own reader (claude-config#486) -----------------------------
#
# Both hooks run lib/deferrals.py through python3, and neither asked whether python3 was
# installed. The push hook reported "the detector could not run", on stderr, with exit 0, which
# Claude Code discards entirely: the notice reached nobody and every push went out unjudged. The
# edit hook said nothing at all, so every edit in every project went unchecked (L490, L42, L98).
. "$DIR/lib/no-python-path.sh"
NOPY_ROOT="$WORK/nopy"
NOPY="$NOPY_ROOT/bin"
# jq linked in: the payload stays legible, so the only thing missing is the detector's interpreter.
npp_build_bin "$NOPY" jq
if npp_reaches_python3 "$NOPY"; then
  check "the bare directory really reaches no python3" "it found one, so nothing below measures its absence"
else check "the bare directory really reaches no python3" ok; fi

run_push_nopy() {  # run_push_nopy <cwd> <command> -> RC, MSG
  local p
  p="$(HK_CMD="$2" HK_CWD="$1" python3 -c 'import json,os,sys
sys.stdout.write(json.dumps({"tool_name":"Bash","tool_input":{"command":os.environ["HK_CMD"]},"cwd":os.environ["HK_CWD"]}))')"
  MSG="$(printf '%s' "$p" | ( cd "$1" && env PATH="$NOPY" "$NOPY/bash" "$PUSH_HOOK" 2>&1 >/dev/null ))"; RC=$?
}

# A repository with NOTHING to find in it, on purpose: with no detector nothing can tell the two
# apart, so the refusal has to come from the absence rather than from a finding (L11).
W="$(mk_repo nopy1)"
commit_file "$W" src/ok.ts $'export const a = 1;\n// the cap is 7 because the soak said so\n'
run_push_nopy "$W" "git push"
want_rc 2 "push hook: with no python3 the push is refused rather than judged by a detector that never ran"
want_says "python3" "push hook: and the refusal names the reader that is missing"
# A command the missing detector takes nothing from is not refused (L54, L324).
run_push_nopy "$W" "git status"
want_rc 0 "push hook: a command that is not a push is not refused over a detector it never needed"
# The documented override still clears it (L109).
run_push_nopy "$W" "SKIP_DEFERRAL_CHECK=1 git push"
want_rc 0 "push hook: the visible override still clears the missing detector refusal"
# The control, the same push with python3 present: allowed, so the refusal above is the detector's
# absence and not a fixture that refuses everything (L159).
run_push "$W" "git push"
want_rc 0 "push hook: the control still allows the same clean push with python3 present"

# The EDIT hook is a different decision. It runs on every Edit and Write in every project, so a
# refusal per edit would be the same sentence hundreds of times about a machine state that does
# not change between them (L36). It says it ONCE, keyed on a marker, and the push gate above is
# what refuses. Silence was still wrong: a check that did not run and a file with nothing wrong in
# it arrived as the same quiet (L98).
NOPY_STATE="$WORK/nopy-edit-state"; mkdir -p "$NOPY_STATE"
run_edit_nopy() {  # run_edit_nopy <json payload> -> RC, MSG
  MSG="$(printf '%s' "$1" | env PATH="$NOPY" TMPDIR="$NOPY_STATE" "$NOPY/bash" "$EDIT_HOOK" 2>&1 >/dev/null)"; RC=$?
}
run_edit_nopy "$(edit_payload Write "$E/w.ts" $'export const a = 1;\n// good enough for now\n')"
want_rc 2 "edit hook: with no python3 the first edit says the check did not run"
want_says "python3" "edit hook: and names the reader that is missing"
want_says "check-deferrals.sh" "edit hook: and names the push gate that still refuses the same line"
run_edit_nopy "$(edit_payload Write "$E/w.ts" $'export const a = 1;\n// good enough for now\n')"
want_rc 0 "edit hook: the second edit says nothing, so this is one notice rather than one per edit"
want_silent "edit hook: and the second edit really is silent"
# The control: the same payload with python3 present is refused for its real finding, so the
# notice above is the detector's absence and not a hook that objects to everything (L159).
run_edit "$(edit_payload Write "$E/w.ts" $'export const a = 1;\n// good enough for now\n')"
want_rc 2 "edit hook: the control still refuses the same deferral with python3 present"
want_says "DEFERRAL WITHOUT AN ISSUE" "edit hook: and for the finding rather than for the reader"

# The header line the registration check reads (lib/hook-registration.py compares settings against
# it), asserted so a rename of the event or tools cannot leave the settings pointing at nothing.
grep -q '^# Claude Code PreToolUse(Bash) hook' "$PUSH_HOOK" && check "push hook declares itself a PreToolUse(Bash) hook" ok || check "push hook declares itself a PreToolUse(Bash) hook" "header line missing"
grep -q '^# Claude Code PostToolUse(Edit|Write|MultiEdit) hook' "$EDIT_HOOK" && check "edit hook declares itself a PostToolUse(Edit|Write|MultiEdit) hook" ok || check "edit hook declares itself a PostToolUse(Edit|Write|MultiEdit) hook" "header line missing"

# ---------------------------------------------------------------------------------------------
# A merge of main does not make the branch answer for main's lines (claude-config#3015).
# ---------------------------------------------------------------------------------------------
# A branch pushed once, then main gains a deferral with no issue (in a guide that must hold an old
# script byte for byte, say), and the branch merges main in. From the upstream, the range held
# everything main gained since, so the gate refused the branch for a line it never wrote and must
# not edit. What a merge of the default branch brought in is set apart, by the one helper the
# other push gates use; a line the conflict resolution adds is still the branch's.
#   $1 = name, $2 = clean | conflict, $3 = what the conflict resolution adds of its own
# The repository is built by lib/merged-main-fixture.sh, shared with every gate's suite.
MAIN_DEFERRAL=$'# Old script\n# good enough for now, the lock comes with the outbox\n'
. "$DIR/lib/merged-main-fixture.sh"
mk_merged_main() {
  mmf_repo "$WORK/$1" "$2" guide/old.md "$MAIN_DEFERRAL" src/shared.ts "${3:-}${3:+
}"
}
W="$(mk_merged_main m1 clean)"
if mmf_built "$W" guide/old.md; then check "#3015 fixture builds" ok
else check "#3015 fixture builds" "the branch must track origin/feat and hold main's guide through one merge"; fi
run_push "$W" "git push"
want_rc 0 "#3015 a deferral already on main, arriving only through a merge of main, is not this push's"
run_push "$W" "git commit -q --allow-empty -m more && git push"
want_rc 0 "#3015 the same holds when the command commits before it pushes"

W="$(mk_merged_main m2 conflict "// the retry is good enough for now")"
if mmf_built "$W" guide/old.md && grep -q "as the branch has it" "$W/src/shared.ts" 2>/dev/null; then check "#3015 conflict fixture builds" ok
else check "#3015 conflict fixture builds" "the conflict was not resolved into one merge commit"; fi
run_push "$W" "git push"
want_rc 2 "#3015 a deferral the conflict resolution adds is still the branch's, and refused"
want_says "src/shared.ts:2: for now:" "#3015 the refusal names the line the resolution added"
case "$MSG" in *guide/old.md*) check "#3015 main's line is not named beside it" "said: ${MSG:0:300}" ;; *) check "#3015 main's line is not named beside it" ok ;; esac

W="$(mk_merged_main m3 conflict "// plain resolution text")"
run_push "$W" "git push"
want_rc 0 "#3015 control: a conflict resolved with no deferral is allowed"

# Nothing set in the checkout answers for git in that merge (claude-config#3908). The pushed commit
# and main each changed src/shared.ts, the merge is clean, and the deferral is in a commit of the
# branch's own that was never pushed. A merge driver in the repository's own settings that writes
# the pushed file made the set apart merge already hold that line, so the gate read no line of the
# branch's at all.
W="$(mk_merged_main m3908 both "// the retry is good enough for now")"
if mmf_built "$W" guide/old.md && grep -q "good enough for now" "$W/src/shared.ts" 2>/dev/null; then check "#3908 fixture builds" ok
else check "#3908 fixture builds" "the branch's own line must be in src/shared.ts, which both sides changed, through one clean merge"; fi
run_push "$W" "git push"
want_rc 2 "#3908 control: a deferral in the branch's own unpushed commit, in a file both sides changed, is refused"
want_says "src/shared.ts:3: for now:" "#3908 control: the refusal names the branch's own line"
mmf_pushed_file_driver "$W" src/shared.ts
if mmf_driver_answers "$W" src/shared.ts; then check "#3908 the merge driver answers git's plain merge" ok
else check "#3908 the merge driver answers git's plain merge" "the driver did not make the plain merge hold the pushed file"; fi
run_push "$W" "git push"
want_rc 2 "#3908 the same push is refused with a merge driver set that writes the pushed file into the merge"
# The checkout's merge is then not the one worked out alone, so the gate judges from neither: it
# refuses outright and names the setting (claude-config#3939).
want_says "PUSH BLOCKED: This checkout does not merge as git merges from the repository's objects alone" "#3939 and the refusal says this checkout does not merge as the objects alone do"
want_says "a merge driver (merge.pushedfile.driver)" "#3939 and names the merge driver"
want_says "Files the two merges give differently: src/shared.ts" "#3939 and the file the two merges give differently"
want_says "then push again" "#3939 and what to do"
case "$MSG" in *"for now:"*) check "#3939 and judges no line from either merge" "said: ${MSG:0:300}" ;; *) check "#3939 and judges no line from either merge" ok ;; esac
case "$MSG" in *guide/old.md*) check "#3908 main's line is still set apart" "said: ${MSG:0:300}" ;; *) check "#3908 main's line is still set apart" ok ;; esac

# The checkout is asked for its merge too, only to compare (claude-config#3939). A gate that judges
# from the checkout's merge blames the branch, under a local merge driver that drops lines or
# fails, for a line it did not write: one the first commit already held, or one of main's own. A
# gate that asks git alone and nothing else allows those pushes. Where the two merges differ the
# push is refused outright, with the setting named, and no line is judged from either.
BASE_DEFERRAL="// the old lock is good enough for now"
W="$(mmf_repo "$WORK/m3939d" both guide/new.md $'# New guide\n' src/shared.ts "$BASE_DEFERRAL" "$BASE_DEFERRAL")"
if mmf_built "$W" guide/new.md && [ "$(sed -n 3p "$W/src/shared.ts" 2>/dev/null)" = "$BASE_DEFERRAL" ] \
   && [ "$(git -C "$W" show '@{u}:src/shared.ts' 2>/dev/null | sed -n 3p)" = "$BASE_DEFERRAL" ]; then check "#3939 dropping driver fixture builds" ok
else check "#3939 dropping driver fixture builds" "the pushed commit and HEAD must both hold the first commit's deferral in src/shared.ts, which both sides changed"; fi
run_push "$W" "git push"
want_rc 0 "#3939 control: a deferral the first commit already held, in a file both sides changed, is not this push's"
mmf_dropping_driver "$W" src/shared.ts "good enough for now"
DROPPED="$(mmf_checkout_merge_file "$W" src/shared.ts)"
case "$DROPPED" in
  *"good enough for now"*|"") check "#3939 the dropping driver answers git's plain merge" "the checkout's merge was meant to lack the deferral" ;;
  *) check "#3939 the dropping driver answers git's plain merge" ok ;;
esac
run_push "$W" "git push"
want_rc 2 "#3939 a merge driver that drops the line from the checkout's merge: the push is refused"
want_says "PUSH BLOCKED: This checkout does not merge as git merges from the repository's objects alone" "#3939 with the dropping driver the refusal says this checkout does not merge as the objects alone do"
want_says "a merge driver (merge.dropping.driver)" "#3939 with the dropping driver the refusal names the merge driver"
want_says "Files the two merges give differently: src/shared.ts" "#3939 with the dropping driver the refusal names the file"
case "$MSG" in *"for now:"*) check "#3939 with the dropping driver no line is judged from either merge" "said: ${MSG:0:300}" ;; *) check "#3939 with the dropping driver no line is judged from either merge" ok ;; esac
mmf_index_hook "$W"; mmf_index_watcher "$W"
if mmf_index_hook_answers "$W"; then check "#3939 dropping driver and index hook fixture builds" ok
else check "#3939 dropping driver and index hook fixture builds" "the hook was meant to make an index git writes in the checkout hold HEAD's tree"; fi
run_push "$W" "git push"
want_rc 2 "#3939 the dropping driver, a hook that rewrites every index and a watcher: the push is refused all the same"
want_says "a merge driver (merge.dropping.driver)" "#3939 with the hook file there too the refusal is the same one"

MAIN_NINE="// good enough for now, a line of main's own"
W="$(mmf_repo "$WORK/m3939f" both guide/new.md $'# New guide\n' src/shared.ts "shared line 3" "shared line 3" "" "" "$MAIN_NINE")"
if mmf_built "$W" guide/new.md && [ "$(sed -n 9p "$W/src/shared.ts" 2>/dev/null)" = "$MAIN_NINE" ] \
   && [ "$(git -C "$W" show '@{u}:src/shared.ts' 2>/dev/null | sed -n 9p)" = "shared line 9" ]; then check "#3939 failing driver fixture builds" ok
else check "#3939 failing driver fixture builds" "main's own edit of src/shared.ts, which both sides changed, must hold the deferral, and the pushed commit must not"; fi
run_push "$W" "git push"
want_rc 0 "#3939 control: a deferral in main's own edit of a file both sides changed is set apart"
mmf_failing_driver "$W" src/shared.ts
KEPT="$(mmf_checkout_merge_file "$W" src/shared.ts)"
case "$KEPT" in
  *"good enough for now"*|"") check "#3939 the failing driver answers git's plain merge" "the checkout's merge was meant to keep the pushed file, without main's line" ;;
  *) check "#3939 the failing driver answers git's plain merge" ok ;;
esac
run_push "$W" "git push"
want_rc 2 "#3939 a merge driver that fails: the push is refused"
want_says "PUSH BLOCKED: This checkout does not merge as git merges from the repository's objects alone" "#3939 with the failing driver the refusal says this checkout does not merge as the objects alone do"
want_says "a merge driver (merge.failing.driver)" "#3939 with the failing driver the refusal names the merge driver"
want_says "Files the two merges give differently: src/shared.ts" "#3939 with the failing driver the refusal names the file"
case "$MSG" in *"for now:"*) check "#3939 with the failing driver no line is judged from either merge" "said: ${MSG:0:300}" ;; *) check "#3939 with the failing driver no line is judged from either merge" ok ;; esac
mmf_index_hook "$W"; mmf_index_watcher "$W"
if mmf_index_hook_answers "$W"; then check "#3939 failing driver and index hook fixture builds" ok
else check "#3939 failing driver and index hook fixture builds" "the hook was meant to make an index git writes in the checkout hold HEAD's tree"; fi
run_push "$W" "git push"
want_rc 2 "#3939 the failing driver, a hook that rewrites every index and a watcher: the push is refused all the same"
want_says "a merge driver (merge.failing.driver)" "#3939 with the hook file there too the refusal is the same one"

# The merge asked alone answers and the checkout's cannot be asked. Nothing says the two agree, so
# the push is refused in the same words, saying the two could not be compared.
W="$(mk_merged_main m3939x clean)"
mkdir -p "$WORK/here-fails"
printf '#!/bin/sh\ncase "${GIT_DIR:-}" in */ps-merge.*) ;; *) for a in "$@"; do [ "$a" = merge-tree ] && exit 128; done ;; esac\nexec "%s" "$@"\n' "$(command -v git)" > "$WORK/here-fails/git"; chmod +x "$WORK/here-fails/git"
if mmf_built "$W" guide/old.md; then check "#3939 checkout merge fails fixture builds" ok
else check "#3939 checkout merge fails fixture builds" "the branch must hold main's guide through one merge"; fi
run_push "$W" "git push"
want_rc 0 "#3939 control: the push that only merged main is allowed where both merges can be asked"
run_push "$W" "git push" "PATH=$WORK/here-fails:$PATH"
want_rc 2 "#3939 the same push is refused where the checkout's merge cannot be asked, never read as no difference"
want_says "could not be compared" "#3939 with the checkout's merge failing the refusal says the two merges could not be compared"
want_says "asked in this checkout" "#3939 with the checkout's merge failing the refusal says which merge gave no tree"
want_says "then push again" "#3939 with the checkout's merge failing the refusal says what to do"
case "$MSG" in *"for now:"*) check "#3939 with the checkout's merge failing no line is judged" "said: ${MSG:0:300}" ;; *) check "#3939 with the checkout's merge failing no line is judged" ok ;; esac

# Where git cannot be asked alone for that merge, judging the range whole is not enough. Main
# takes a deferral out of old/keep.ts and the branch's merge commit puts
# it back: the pushed commit held the line and so does HEAD, so no diff between those two has it,
# and only the merge shows it. Every commit carries one time, so in the shallow clone the walk
# asked alone always runs into the cut.
mk_put_back() {  # mk_put_back <name> -> the work tree
  local root="$WORK/$1" w="$WORK/$1/work" i
  mkdir -p "$root"
  (
    export GIT_AUTHOR_DATE='2026-01-01T00:00:00Z' GIT_COMMITTER_DATE='2026-01-01T00:00:00Z'
    "${G[@]}" init -q --bare "$root/origin.git" && "${G[@]}" init -q -b main "$w" && cd "$w" || exit 1
    mkdir -p old notes
    echo baseline > README.md
    printf 'export const k = 1;\n// good enough for now, the legacy lock\n' > old/keep.ts
    "${G[@]}" add README.md old && "${G[@]}" commit -qm first
    for i in 2 3 4 5; do echo "$i" > n.txt; "${G[@]}" add n.txt; "${G[@]}" commit -qm "main $i"; done
    "${G[@]}" remote add origin "$root/origin.git" && "${G[@]}" push -qu origin main
    "${G[@]}" checkout -qb feat
    echo 'Feature notes.' > notes/feat.txt; "${G[@]}" add notes && "${G[@]}" commit -qm feat && "${G[@]}" push -qu origin feat
    echo 'export const o = 1;' > notes/own.ts; "${G[@]}" add notes && "${G[@]}" commit -qm "own, not pushed"
    "${G[@]}" checkout -q main
    echo other > other.txt; "${G[@]}" add other.txt && "${G[@]}" commit -qm "main moves"
    printf 'export const k = 1;\n' > old/keep.ts; "${G[@]}" add old && "${G[@]}" commit -qm "main takes the line out" && "${G[@]}" push -q origin main
    "${G[@]}" checkout -q feat
    "${G[@]}" merge -q --no-commit origin/main
    "${G[@]}" checkout -q origin/feat -- old/keep.ts
    "${G[@]}" commit -q --no-edit
  ) >/dev/null 2>&1
  printf '%s' "$w"
}
W="$(mk_put_back pb)"
PB_MAINS="$(git -C "$W" show origin/main:old/keep.ts 2>/dev/null)"
if [ "$(git -C "$W" rev-list --merges --count '@{u}..HEAD' 2>/dev/null)" = 1 ] \
   && [ -z "$(git -C "$W" diff '@{u}' HEAD -- old/keep.ts 2>/dev/null)" ] \
   && [ "$PB_MAINS" = "export const k = 1;" ]; then check "#3939 put back fixture builds" ok
else check "#3939 put back fixture builds" "the branch's merge of main must put back, unchanged from the pushed commit, a line main took out"; fi
run_push "$W" "git push"
want_rc 2 "#3939 control: a deferral main took out and the branch's merge put back is refused"
want_says "old/keep.ts:2: for now:" "#3939 control: the refusal names the line put back"
# Where git cannot be asked alone the push is refused outright, with the state named and what to
# do: no start is built for the gate to judge the line from, and none it could misread.
unasked_refused() {  # unasked_refused <what> <state's words> : the last run_push was refused for the state, and no line was judged
  want_rc 2 "#3939 $1: the push is refused"
  want_says "PUSH BLOCKED: This push merges" "#3939 $1: the refusal is the one for a merge git could not be asked alone for"
  want_says "$2" "#3939 $1: the refusal names the state"
  want_says "then push again" "#3939 $1: the refusal says what to do"
  case "$MSG" in *"for now:"*|*"judged more strictly"*|*"every file the branch holds"*) check "#3939 $1: no line is judged, from no start standing in for the merge" "said: ${MSG:0:300}" ;; *) check "#3939 $1: no line is judged, from no start standing in for the merge" ok ;; esac
}
run_push "$W" "git push" "TMPDIR=$WORK/names-no-folder"
unasked_refused "a line put back, TMPDIR naming no folder to ask git in" "a folder to ask git in could not be made"
# A git that fails when asked alone has not said the range merges nothing.
mkdir -p "$WORK/lone-fails"
printf '#!/bin/sh\ncase "${GIT_DIR:-}" in */ps-merge.*) exit 128 ;; esac\nexec "%s" "$@"\n' "$(command -v git)" > "$WORK/lone-fails/git"; chmod +x "$WORK/lone-fails/git"
run_push "$W" "git push" "PATH=$WORK/lone-fails:$PATH"
unasked_refused "a line put back, git asked alone failing at every call" "git could not list the commits being pushed"
SHW="$WORK/pb/shallow"
if git clone -q --depth 4 --branch feat "file://$W" "$SHW" >/dev/null 2>&1 \
   && git -C "$SHW" remote set-url origin "$WORK/pb/origin.git" \
   && git -C "$SHW" update-ref refs/remotes/origin/feat "$(git -C "$W" rev-parse origin/feat)" \
   && git -C "$SHW" update-ref refs/remotes/origin/main "$(git -C "$W" rev-parse origin/main)" \
   && rm -rf "$SHW/.git/logs/refs/remotes" \
   && git -C "$SHW" branch -q --set-upstream-to=origin/feat feat >/dev/null 2>&1 \
   && [ -s "$SHW/.git/shallow" ]; then check "#3939 shallow put back fixture builds" ok
else check "#3939 shallow put back fixture builds" "a clone four commits deep that tracks origin/feat and knows origin/main"; fi
run_push "$SHW" "git push"
unasked_refused "a line put back, in a shallow clone cut just below the fork" "git merge-tree could not work out the merge"
want_says "git fetch --unshallow origin" "#3939 in the shallow clone the refusal says how to bring the history in"
# A git that cannot say whether the pushed commit already held main's commit, asked alone or in
# the checkout. The checkout has said the range holds a merge that reaches main, so the push is
# refused: judged whole, the line put back is in no diff.
mkdir -p "$WORK/no-ancestor"
printf '#!/bin/sh\nfor a in "$@"; do [ "$a" = --is-ancestor ] && exit 128; done\nexec "%s" "$@"\n' "$(command -v git)" > "$WORK/no-ancestor/git"; chmod +x "$WORK/no-ancestor/git"
run_push "$W" "git push" "PATH=$WORK/no-ancestor:$PATH"
unasked_refused "a line put back, a git that cannot say whether the pushed commit held main's" "could not say whether the last pushed commit already held it"
run_push "$W" "git push" "PATH=$WORK/no-ancestor:$PATH" "TMPDIR=$WORK/names-no-folder"
unasked_refused "a line put back, that git and TMPDIR naming no folder" "a folder to ask git in could not be made"

# What the checkout says of the history is compared with the objects' too. A graft that hides the
# merge the branch made leaves the checkout seeing no merge, where git asked alone sets main
# apart: two answers for what was merged, so the push is refused, and with the grafts file moved
# away as the refusal says the gate judges the line again.
cp -R "$WORK/pb" "$WORK/pbg"; PBG="$WORK/pbg/work"
mkdir -p "$PBG/.git/info"
printf '%s %s\n' "$(git -C "$PBG" rev-parse HEAD)" "$(git -C "$PBG" rev-parse 'HEAD^1')" > "$PBG/.git/info/grafts"
if [ -z "$(git -C "$PBG" rev-list --merges -n 1 '@{u}..HEAD' 2>/dev/null)" ] \
   && [ -n "$(git -C "$W" rev-list --merges -n 1 '@{u}..HEAD' 2>/dev/null)" ]; then check "#3939 hidden merge fixture builds" ok
else check "#3939 hidden merge fixture builds" "the graft was meant to make git, asked plainly, see no merge where the branch made one"; fi
run_push "$PBG" "git push"
want_rc 2 "#3939 a graft that hides the merge of main: the push is refused"
want_says "PUSH BLOCKED: This checkout does not read the history being pushed as the repository's objects alone give it" "#3939 and the refusal says the checkout reads the history differently"
want_says "a graft (.git/info/grafts)" "#3939 and names the grafts file"
want_says "Move the grafts file" "#3939 and says what to do"
case "$MSG" in *"for now:"*) check "#3939 with the graft no line is judged" "said: ${MSG:0:300}" ;; *) check "#3939 with the graft no line is judged" ok ;; esac
mv "$PBG/.git/info/grafts" "$WORK/pbg/grafts.aside"
run_push "$PBG" "git push"
want_rc 2 "#3939 with the grafts file moved away the gate judges the push again"
want_says "old/keep.ts:2: for now:" "#3939 and refuses it for the line the branch put back"
# Only exit 1 from the checkout's merge-base says the branch shares no commit with main; any other
# failure has said nothing. A branch that never merged main, a graft claiming it did, and a git
# whose merge-base of two commits fails when asked in the checkout: the push is refused, and with
# the grafts file moved away it is allowed.
W="$(mk_repo hmb)"
"${G[@]}" -C "$W" checkout -qb feat >/dev/null 2>&1
commit_file "$W" notes/feat.md $'Feature notes.\n'
"${G[@]}" -C "$W" push -qu origin feat >/dev/null 2>&1
"${G[@]}" -C "$W" checkout -q main >/dev/null 2>&1
commit_file "$W" notes/main.md $'Main notes.\n'
"${G[@]}" -C "$W" push -q origin main >/dev/null 2>&1
"${G[@]}" -C "$W" checkout -q feat >/dev/null 2>&1
commit_file "$W" notes/own.md $'Own notes, not pushed.\n'
mkdir -p "$WORK/mb-fails-here"
printf '#!/bin/sh\ncase "${GIT_DIR:-}" in */ps-merge.*) ;; *) [ "$1" = merge-base ] && [ "$#" = 3 ] && [ "${#2}" = 40 ] && [ "${#3}" = 40 ] && exit 128 ;; esac\nexec "%s" "$@"\n' "$(command -v git)" > "$WORK/mb-fails-here/git"; chmod +x "$WORK/mb-fails-here/git"
run_push "$W" "git push" "PATH=$WORK/mb-fails-here:$PATH"
want_rc 0 "#3939 control: a branch that never merged main, with that git, is allowed"
mkdir -p "$W/.git/info"
printf '%s %s %s\n' "$(git -C "$W" rev-parse HEAD)" "$(git -C "$W" rev-parse '@{u}')" "$(git -C "$W" rev-parse origin/main)" > "$W/.git/info/grafts"
if [ -n "$(git -C "$W" rev-list --merges -n 1 '@{u}..HEAD' 2>/dev/null)" ]; then check "#3939 claimed merge fixture builds" ok
else check "#3939 claimed merge fixture builds" "the graft was meant to make git, asked plainly, see a merge of main the branch never made"; fi
run_push "$W" "git push" "PATH=$WORK/mb-fails-here:$PATH"
want_rc 2 "#3939 a graft claiming a merge of main and a merge-base that fails in the checkout: the push is refused"
want_says "PUSH BLOCKED: This checkout does not read the history being pushed as the repository's objects alone give it" "#3939 and that refusal says the checkout reads the history differently"
want_says "could not say which commit of" "#3939 and says the checkout could not say which commit of main the push merges"
want_says "(exit 128)" "#3939 and gives git's exit"
want_says "a graft (.git/info/grafts)" "#3939 and names the grafts file there"
mv "$W/.git/info/grafts" "$WORK/hmb/grafts.aside"
run_push "$W" "git push" "PATH=$WORK/mb-fails-here:$PATH"
want_rc 0 "#3939 with that grafts file moved away the push is allowed again"
# A replace ref that changes only whether the pushed commit held main's commit. The branch merged
# main and pushed; the range merges another branch that holds the same commit of main; the replace
# ref makes the old merge of main single parent. Asked here, git says the push merges main, and
# asked alone it says the push merges nothing.
W="$(mk_repo hrp)"
"${G[@]}" -C "$W" checkout -qb feat >/dev/null 2>&1
commit_file "$W" notes/feat.md $'Feature notes.\n'
HRP_S0="$(git -C "$W" rev-parse HEAD)"
"${G[@]}" -C "$W" checkout -q main >/dev/null 2>&1
commit_file "$W" notes/main.md $'Main notes.\n'
"${G[@]}" -C "$W" push -q origin main >/dev/null 2>&1
"${G[@]}" -C "$W" checkout -qb other main >/dev/null 2>&1
commit_file "$W" notes/other.md $'Other notes.\n'
"${G[@]}" -C "$W" checkout -q feat >/dev/null 2>&1
"${G[@]}" -C "$W" merge -q --no-edit origin/main >/dev/null 2>&1
HRP_X0="$(git -C "$W" rev-parse HEAD)"
commit_file "$W" notes/own.md $'Own notes.\n'
"${G[@]}" -C "$W" push -qu origin feat >/dev/null 2>&1
"${G[@]}" -C "$W" merge -q --no-ff --no-edit other >/dev/null 2>&1
commit_file "$W" notes/more.md $'More notes, not pushed.\n'
run_push "$W" "git push"
want_rc 0 "#3939 control: another branch merged, main's commit already pushed, nothing set: allowed"
"${G[@]}" -C "$W" replace --graft "$HRP_X0" "$HRP_S0" >/dev/null 2>&1
if [ -n "$(git -C "$W" --no-replace-objects rev-parse --verify --quiet "$HRP_X0^2" 2>/dev/null)" ] && [ -n "$(git -C "$W" replace -l 2>/dev/null)" ] \
   && ! git -C "$W" merge-base --is-ancestor origin/main '@{u}' 2>/dev/null \
   && git -C "$W" --no-replace-objects merge-base --is-ancestor origin/main '@{u}' 2>/dev/null; then check "#3939 single parent merge fixture builds" ok
else check "#3939 single parent merge fixture builds" "the replace ref was meant to make the pushed commit, asked plainly, lack main's commit it holds"; fi
run_push "$W" "git push"
want_rc 2 "#3939 a replace ref that makes the pushed merge of main single parent: the push is refused"
want_says "PUSH BLOCKED: This checkout does not read the history being pushed as the repository's objects alone give it" "#3939 and the refusal says the checkout reads that history differently"
want_says "Asked here, git says this push merges" "#3939 and says the checkout reads the push as merging main"
want_says "a replace ref (git replace -l)" "#3939 and names the replace ref there"
git -C "$W" replace -d "$HRP_X0" >/dev/null 2>&1
run_push "$W" "git push"
want_rc 0 "#3939 with that replace ref deleted the push is allowed again"

# A replace ref that makes the pushed commit read as HEAD moved where the range starts, past the
# branch's own unpushed commit, so its deferral was read by nothing. The start is found with
# replace refs off.
W="$(mk_merged_main m3939r both "// the retry is good enough for now")"
git -C "$W" replace "$(git -C "$W" rev-parse '@{u}')" "$(git -C "$W" rev-parse HEAD)" >/dev/null 2>&1
if mmf_built "$W" guide/old.md && [ -n "$(git -C "$W" for-each-ref refs/replace/ 2>/dev/null)" ] \
   && [ "$(git -C "$W" merge-base '@{u}' HEAD 2>/dev/null)" != "$(git -C "$W" rev-parse '@{u}' 2>/dev/null)" ]; then check "#3939 replace ref fixture builds" ok
else check "#3939 replace ref fixture builds" "the replace ref was meant to make git, asked plainly, start the range somewhere other than the pushed commit"; fi
run_push "$W" "git push"
want_rc 2 "#3939 a replace ref putting HEAD in place of the pushed commit: the push is refused"
# The replace ref also makes the checkout's merge another one than the merge worked out alone, so
# the push is refused outright with the replace ref named, and no line is judged from either.
want_says "PUSH BLOCKED: This checkout does not merge as git merges from the repository's objects alone" "#3939 and the refusal says this checkout does not merge as the objects alone do"
want_says "a replace ref (git replace -l)" "#3939 and the refusal names the replace ref"
case "$MSG" in *"for now:"*) check "#3939 with the replace ref no line is judged from either merge" "said: ${MSG:0:300}" ;; *) check "#3939 with the replace ref no line is judged from either merge" ok ;; esac
W="$(mk_merged_main m3939s both "// the retry is good enough for now")"
git -C "$W" update-ref "refs/alt/$(git -C "$W" rev-parse '@{u}')" "$(git -C "$W" rev-parse HEAD)" >/dev/null 2>&1
run_push "$W" "git push" "GIT_REPLACE_REF_BASE=refs/alt/"
want_rc 2 "#3939 the same replace ref under the namespace GIT_REPLACE_REF_BASE names: the push is refused"
want_says "PUSH BLOCKED: This checkout does not merge as git merges from the repository's objects alone" "#3939 and that refusal says this checkout does not merge as the objects alone do"
want_says "a replace ref (git replace -l)" "#3939 and that refusal names the replace ref"

# A repository whose objects are SHA-256. Git asked alone reads no object there, so a push that
# merges main is refused, with the object format named.
W="$(GIT_DEFAULT_HASH=sha256 mk_merged_main m3939h clean)"
if mmf_built "$W" guide/old.md && [ "$(git -C "$W" rev-parse --show-object-format 2>/dev/null)" = sha256 ]; then check "#3939 SHA-256 fixture builds" ok
else check "#3939 SHA-256 fixture builds" "the repository was meant to hold SHA-256 objects and main's guide through one merge"; fi
run_push "$W" "git push"
unasked_refused "SHA-256, a push that only merged main" "git could not list the commits being pushed"
want_says "git rev-parse --show-object-format" "#3939 SHA-256: the refusal says how to see the object format"

# A post-index-change hook the checkout holds, which makes every index git writes there hold
# HEAD's tree. A tree built through an index with git asked in the checkout comes out as HEAD's
# own with this hook, so the diff is empty and a deferral in the branch's own unpushed commit is
# read by nothing. Where git cannot be asked alone no tree is built: the push is refused.
W="$(mk_merged_main m3939k both "// the retry is good enough for now")"
mmf_index_hook "$W"
if mmf_built "$W" guide/old.md && mmf_index_hook_answers "$W"; then check "#3939 index hook fixture builds" ok
else check "#3939 index hook fixture builds" "the hook was meant to make an index git writes in the checkout hold HEAD's tree"; fi
mmf_index_hook_forget "$W"
run_push "$W" "git push" "TMPDIR=$WORK/names-no-folder"
unasked_refused "a hook that rewrites every index, TMPDIR naming no folder" "a folder to ask git in could not be made"
run_push "$W" "git push" "PATH=$WORK/lone-fails:$PATH"
unasked_refused "a hook that rewrites every index, git failing when asked alone" "git could not list the commits being pushed"
if [ "$(mmf_index_hook_runs "$W")" = 0 ]; then check "#3939 the hook that rewrites every index does not run for either refusal" ok
else check "#3939 the hook that rewrites every index does not run for either refusal" "ran $(mmf_index_hook_runs "$W") times"; fi
# A row per state, on the same push: the own deferral sits in a file both sides changed, the file
# a start with files left out would leave out.
for ua_state in $MMF_UNASKED_STATES; do
  ua_bin="$(mmf_unasked_bin "$ua_state" "$WORK/unasked-bin")"
  if [ -n "$ua_bin" ]; then check "#3939 $ua_state: the stand in for the state is made" ok; else check "#3939 $ua_state: the stand in for the state is made" "mmf_unasked_bin printed nothing"; fi
  run_push "$W" "git push" "PATH=$ua_bin:$PATH"
  unasked_refused "an own deferral in a file both sides changed, state $ua_state" "$(mmf_unasked_words "$ua_state")"
done
# The control: with git as installed the same push is refused by the gate itself, for the line.
git -C "$W" config --unset core.hooksPath >/dev/null 2>&1; rm -f "$W/.git/hooks/post-index-change"
run_push "$W" "git push"
want_rc 2 "#3939 control: with git as installed the same push is refused for the branch's own line"
want_says "src/shared.ts:3: for now:" "#3939 control: and the refusal names that line"
case "$MSG" in *"PUSH BLOCKED: This push merges"*) check "#3939 control: and it is not the refusal for a state" "said: ${MSG:0:300}" ;; *) check "#3939 control: and it is not the refusal for a state" ok ;; esac
W="$(mk_merged_main m3939kp both "// the retry is good enough for now")"
mmf_index_hook "$W" "$WORK/m3939kp/hooks-elsewhere"
if mmf_built "$W" guide/old.md && mmf_index_hook_answers "$W" && [ ! -e "$W/.git/hooks/post-index-change" ]; then check "#3939 index hook under core.hooksPath fixture builds" ok
else check "#3939 index hook under core.hooksPath fixture builds" "the hook was meant to be found through core.hooksPath alone"; fi
run_push "$W" "git push" "TMPDIR=$WORK/names-no-folder"
unasked_refused "the same hook under core.hooksPath, TMPDIR naming no folder" "a folder to ask git in could not be made"
W="$(GIT_DEFAULT_HASH=sha256 mk_merged_main m3939k256 both "// the retry is good enough for now")"
mmf_index_hook "$W"
if mmf_built "$W" guide/old.md && mmf_index_hook_answers "$W" && [ "$(git -C "$W" rev-parse --show-object-format 2>/dev/null)" = sha256 ]; then check "#3939 SHA-256 index hook fixture builds" ok
else check "#3939 SHA-256 index hook fixture builds" "a SHA-256 repository holding the hook"; fi
run_push "$W" "git push"
unasked_refused "a hook that rewrites every index, in a SHA-256 repository (an own deferral in a file both sides changed)" "git could not list the commits being pushed"

# When the merge cannot be set apart (no default branch known), the whole range is judged as it
# was before, never not at all, and the refusal says part of it came in through the merge (L93).
W="$(mk_merged_main m4 clean)"
git -C "$W" update-ref -d refs/remotes/origin/main >/dev/null 2>&1
run_push "$W" "git push"
want_rc 2 "#3015 with no default branch known the merge is not set apart, so main's line is judged as before"
want_says "guide/old.md:2: for now:" "#3015 the whole range was read"
want_says "could not be told from the branch's" "#3015 the refusal says part of what it judged came in through the merge"

# A first push of the branch (no upstream) is unchanged: judged from where it leaves main.
W="$(mk_merged_main m5 clean)"
git -C "$W" branch -q --unset-upstream >/dev/null 2>&1
run_push "$W" "git push -u origin feat"
want_rc 0 "#3015 a first push that merged main is not judged on main's line, as before"
commit_file "$W" src/feat.ts $'export const feat = 1;\n// good enough for now\n'
run_push "$W" "git push -u origin feat"
want_rc 2 "#3015 and a first push still reads the branch's own line"

echo
echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[[ "$fail" -eq 0 ]]
