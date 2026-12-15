#!/usr/bin/env bash
# Tests for two things scanners-before-push.sh decides about the floor and the opening check
# (claude-config#5161), kept beside test-scanners-before-push.sh rather than in it, which is too big
# already (#3926).
#
# A suite too slow to run before every push says so on a line that begins with
# `OPENING_CHECK_ONLY="<its reason>"`. The gate then never runs it before a push, and lists it as
# `AT-OPENING <path>`, which lib/pr-opening-check.sh reads and runs before a pull request opens. The
# floor (.claude/scanners-floor.txt) names it in that form, and one that loses its mark blocks the
# push by name, like any suite the floor names.
#
# The floor is JUDGED against the listing, and no push is refused on it: a scanner selected and not
# named never fails a push. Asked for its listing with SCANNERS_FLOOR=1, the gate adds what the
# floor comes to against that listing, in FLOOR- lines. That is the one comparison of the two there
# is: lib/pr-opening-check.sh reads it on a clone of the head, and test-scanners-before-push.sh
# reads it over the real repository, which is the row CI runs.
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
H="$DIR/scanners-before-push.sh"

pass=0; fail=0
check(){ if [[ "$2" == "ok" ]]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: $1 ($2)"; fi; }

TMPROOT="$(mktemp -d "${TMPDIR:-/tmp}/claude-config-scanner-opening.XXXXXXXX")" || TMPROOT=""
_tmp="${TMPDIR:-/tmp}"
case "${TMPROOT%/}" in
  ''|.|/|"${HOME%/}"|"${_tmp%/}")
    echo "test-scanners-opening-only: refusing to run: throwaway directory came back as '${TMPROOT}'." >&2
    exit 2 ;;
esac
trap 'rm -rf "$TMPROOT"' EXIT

# Every record the gate writes here is in the throwaway, never in the real state folder, where a
# fixture's pass would be trusted by a real push.
export SCANNERS_STATE_DIR="$TMPROOT/state"

# The gate reads the work repository list through gh for the commits a push adds. No case here may
# depend on the real list, which CI cannot read, so gh is a stand in that answers only that list.
mkdir -p "$TMPROOT/ghbin"
cat > "$TMPROOT/ghbin/gh" <<'SH'
#!/usr/bin/env bash
case "$*" in
  *contents/repos.json*) cat "$WN_FAKE_LIST"; exit 0 ;;
esac
echo "stand in gh in test-scanners-opening-only.sh: unexpected call: $*" >&2
exit 1
SH
chmod +x "$TMPROOT/ghbin/gh"
printf '{"repos":[{"owner":"Globex-Corp","name":"halcyon"}]}\n' > "$TMPROOT/wn-list.json"
printf '## Projects\n\nOn Dans-MacBook-Pro:\n- `~/Apps/Quillfeather`\n' > "$TMPROOT/wn-projects.md"
export WN_FAKE_LIST="$TMPROOT/wn-list.json" PATH="$TMPROOT/ghbin:$PATH"
# The gate reads a project list named this way only under the marker the runner exports.
export HOOK_TESTS_RUNNING=1 WORK_NAMES_PROJECT_LIST="$TMPROOT/wn-projects.md"

# A throwaway repository shaped like this one: the runner the gate keys on.
mkrepo(){            # $1 = name -> prints the repo path
  local r="$TMPROOT/$1"
  mkdir -p "$r/payload/hooks/lib" "$r/.claude"
  git -C "$r" init -q
  git -C "$r" config user.email t@t; git -C "$r" config user.name t
  printf '#!/usr/bin/env bash\necho runner\n' > "$r/payload/hooks/run-all-tests.sh"
  chmod +x "$r/payload/hooks/run-all-tests.sh"
  printf '%s' "$r"
}
# A suite in the fixture: $3 is its body after the first line.
suite(){             # $1 = repo  $2 = name  $3 = body
  printf '#!/usr/bin/env bash\n%s\n' "$3" > "$1/payload/hooks/test-$2.sh"
  chmod +x "$1/payload/hooks/test-$2.sh"
}
LISTS="git ls-files '*.sh' >/dev/null"
commit_all(){ git -C "$1" add -A >/dev/null 2>&1; git -C "$1" commit -q -m "fixture" >/dev/null 2>&1; }
floor(){ local r="$1"; shift; printf '%s\n' "# the suites this fixture expects the gate to select" "$@" > "$r/.claude/scanners-floor.txt"; }

# Each gate call runs in a process group of its own and is stopped, with whatever it started, at
# CALL_DEADLINE seconds, so a gate that hangs fails its row by name (exit 124) and leaves nothing.
. "$DIR/lib/bounded-run.sh" || {
  echo "FAIL: $(basename "$0"): lib/bounded-run.sh is missing, so the gate calls cannot be bounded. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
CALL_DEADLINE="${SCANNERS_TEST_FIRE_DEADLINE:-60}"
push(){              # $1 = repo -> OUT, everything the gate printed, and RC, its exit code
  bounded_run "$CALL_DEADLINE" bash "$H" <<< "$(printf '{"tool_name":"Bash","tool_input":{"command":"git push"},"cwd":"%s"}' "$1")"
  OUT="$BOUNDED_OUT"; RC="$BOUNDED_RC"
}
listing(){           # $1 = repo -> LIST, what the gate would run
  bounded_run "$CALL_DEADLINE" env SCANNERS_LIST=1 bash "$H" <<< "$(printf '{"tool_name":"Bash","tool_input":{"command":"git push"},"cwd":"%s"}' "$1")"
  LIST="$BOUNDED_OUT"
}
floor_listing(){     # $1 = repo -> LIST, the listing asked for the floor too, and FLOOR, its FLOOR- lines
  bounded_run "$CALL_DEADLINE" env SCANNERS_LIST=1 SCANNERS_FLOOR=1 bash "$H" <<< "$(printf '{"tool_name":"Bash","tool_input":{"command":"git push"},"cwd":"%s"}' "$1")"
  LIST="$BOUNDED_OUT"; FLOOR="$(grep '^FLOOR-' <<< "$LIST" || true)"
}

# --- the mark ----------------------------------------------------------------------------------
R="$(mkrepo mark)"
suite "$R" alpha "$LISTS"
# A scanner that fails when run, so a push that ran it would be refused.
suite "$R" slowscan "OPENING_CHECK_ONLY=\"a stand in for a suite too slow for every push\"
$LISTS
echo 'slowscan ran'
exit 1"
# The mark alone selects a suite that lists nothing, indented and with its reason in single quotes.
suite "$R" slowglob "  OPENING_CHECK_ONLY='reads the hooks by a glob of its own'
exit 1"
# A mark with no reason is no mark, and neither is a comment naming it.
suite "$R" blankmark "OPENING_CHECK_ONLY=\"\"
$LISTS"
suite "$R" commentmark "# OPENING_CHECK_ONLY=\"named in a comment\"
$LISTS"
# The gate reads lines, never shell: a line of a heredoc that begins with the mark is the mark.
suite "$R" heredocmark "cat > /dev/null <<'FIXTURE'
OPENING_CHECK_ONLY=\"a line of a fixture this suite writes\"
FIXTURE
$LISTS"
commit_all "$R"
listing "$R"
[ "$(grep -E ' payload/hooks/test-heredocmark[.]sh$' <<< "$LIST")" = "AT-OPENING payload/hooks/test-heredocmark.sh" ] \
  && check "a line inside a heredoc that begins with the mark is read as the mark: the suite is listed for the opening check, never left out" ok \
  || check "a line inside a heredoc that begins with the mark is read as the mark: the suite is listed for the opening check, never left out" "got=$LIST"
# Every line naming the suite, which must be the one AT-OPENING line and no SUITE line beside it.
[ "$(grep -E ' payload/hooks/test-slowscan[.]sh$' <<< "$LIST")" = "AT-OPENING payload/hooks/test-slowscan.sh" ] \
  && check "a scanner marked OPENING_CHECK_ONLY is listed to run at the opening check, and not as a scanner" ok \
  || check "a scanner marked OPENING_CHECK_ONLY is listed to run at the opening check, and not as a scanner" "got=$LIST"
grep -q -x 'AT-OPENING payload/hooks/test-slowglob.sh' <<< "$LIST" \
  && check "the mark alone selects a suite that lists nothing, indented or with its reason in single quotes" ok \
  || check "the mark alone selects a suite that lists nothing, indented or with its reason in single quotes" "got=$LIST"
grep -q -x 'SUITE payload/hooks/test-blankmark.sh' <<< "$LIST" && grep -q -x 'SUITE payload/hooks/test-commentmark.sh' <<< "$LIST" \
  && ! grep -q -E '^AT-OPENING .*test-(blank|comment)mark' <<< "$LIST" \
  && check "a mark with no reason, or one in a comment, leaves a scanner a scanner" ok \
  || check "a mark with no reason, or one in a comment, leaves a scanner a scanner" "got=$LIST"
push "$R"
[ "$RC" -eq 0 ] && ! grep -q 'slowscan ran' <<< "$OUT" \
  && check "a push does not run a suite marked for the opening check" ok \
  || check "a push does not run a suite marked for the opening check" "exit=$RC out=$OUT"

# --- the floor names a marked suite in the listing's form ---------------------------------------
floor "$R" payload/hooks/test-alpha.sh payload/hooks/test-blankmark.sh payload/hooks/test-commentmark.sh \
  "AT-OPENING payload/hooks/test-slowscan.sh" "AT-OPENING payload/hooks/test-slowglob.sh" \
  "AT-OPENING payload/hooks/test-heredocmark.sh"
commit_all "$R"
push "$R"
[ "$RC" -eq 0 ] && grep -q 'floor of 6' <<< "$OUT" \
  && check "a floor naming the suites marked for the opening check lets the push through" ok \
  || check "a floor naming the suites marked for the opening check lets the push through" "exit=$RC out=$OUT"
floor_listing "$R"
[ "$FLOOR" = "FLOOR-EQUAL 6" ] \
  && check "and the gate reads the floor's AT-OPENING lines when it compares the floor with its listing: the 6 are equal" ok \
  || check "and the gate reads the floor's AT-OPENING lines when it compares the floor with its listing: the 6 are equal" "got=$LIST"
suite "$R" slowglob "exit 0"; commit_all "$R"
push "$R"
[ "$RC" -eq 2 ] && grep -q -F 'payload/hooks/test-slowglob.sh (run at the opening check)' <<< "$OUT" \
  && check "a named suite that loses its mark for the opening check blocks the push, naming it" ok \
  || check "a named suite that loses its mark for the opening check blocks the push, naming it" "exit=$RC out=$OUT"

# --- an unnamed scanner never fails a push, the checkout's own gate or not -------------------------
# The gate and its repository helper are the checkout's own copies here, byte for byte: the one
# place a push was ever refused for a suite the floor does not name.
R="$(mkrepo equal)"
suite "$R" alpha "$LISTS"; suite "$R" beta "$LISTS"
cp "$H" "$R/payload/hooks/scanners-before-push.sh"
python3 "$DIR/lib/install-hook-libs.py" "$DIR/lib" "$R/payload/hooks/lib" repo-files.sh >/dev/null \
  || check "the install of the fixture's repository helper" "the install refused"
floor "$R" payload/hooks/test-alpha.sh payload/hooks/test-beta.sh
commit_all "$R"
push "$R"
[ "$RC" -eq 0 ] \
  && check "a floor naming every suite the checkout's own gate selects lets the push through" ok \
  || check "a floor naming every suite the checkout's own gate selects lets the push through" "exit=$RC out=$OUT"
floor_listing "$R"
[ "$FLOOR" = "FLOOR-EQUAL 2" ] \
  && check "asked for the floor with its listing, the gate says the floor names exactly the 2 suites listed" ok \
  || check "asked for the floor with its listing, the gate says the floor names exactly the 2 suites listed" "got=$LIST"
[ "$(grep -v '^FLOOR-' <<< "$LIST")" = "$(printf 'SUITE payload/hooks/test-alpha.sh\nSUITE payload/hooks/test-beta.sh')" ] \
  && check "and the lines above it are the listing the gate always printed" ok \
  || check "and the lines above it are the listing the gate always printed" "got=$LIST"
listing "$R"
[ "$LIST" = "$(printf 'SUITE payload/hooks/test-alpha.sh\nSUITE payload/hooks/test-beta.sh')" ] \
  && check "a listing not asked for the floor carries no FLOOR line" ok \
  || check "a listing not asked for the floor carries no FLOOR line" "got=$LIST"

# A scanner run by section with no scanning section, the shape of tests/test-claude-sync.sh: the
# gate selects it, lists no line for it and runs nothing of it, so the floor does not name it.
suite "$R" bysection 'section(){ [ -z "${SECTION_ONLY:-}" ] || [ "$SECTION_ONLY" = "$1" ]; }
section "one"
n="$(git -C "$somewhere" ls-files | grep -c nested)"'
commit_all "$R"
push "$R"
[ "$RC" -eq 0 ] && ! grep -q 'PUSH BLOCKED' <<< "$OUT" \
  && check "a scanner run by section that has no scanning section, which no floor names, does not block the push" ok \
  || check "a scanner run by section that has no scanning section, which no floor names, does not block the push" "exit=$RC out=$OUT"
floor_listing "$R"
[ "$FLOOR" = "FLOOR-EQUAL 2" ] \
  && check "and the floor is still equal to the listing, which has no line for that suite" ok \
  || check "and the floor is still equal to the listing, which has no line for that suite" "got=$LIST"

# A draft suite nobody committed. CI reads the commit and never sees it.
suite "$R" draft "$LISTS"
push "$R"
[ "$RC" -eq 0 ] && ! grep -q 'PUSH BLOCKED' <<< "$OUT" \
  && check "a draft scanner not committed and not named does not block the push" ok \
  || check "a draft scanner not committed and not named does not block the push" "exit=$RC status=$(git -C "$R" status --short | tr '\n' ' ') out=$OUT"
rm -f "$R/payload/hooks/test-draft.sh"

# Committed suites the floor does not name: still no refusal, and the floor's lines say which.
suite "$R" gamma "$LISTS"
suite "$R" slowmark "OPENING_CHECK_ONLY=\"a stand in\""
commit_all "$R"
push "$R"
[ "$RC" -eq 0 ] && ! grep -q 'PUSH BLOCKED' <<< "$OUT" \
  && check "a committed scanner selected and not named does not block the push" ok \
  || check "a committed scanner selected and not named does not block the push" "exit=$RC out=$OUT"
floor_listing "$R"
[ "$FLOOR" = "$(printf 'FLOOR-UNNAMED AT-OPENING payload/hooks/test-slowmark.sh\nFLOOR-UNNAMED payload/hooks/test-gamma.sh')" ] \
  && check "the floor's lines name each suite listed and not named, in the form the floor takes, and do not say equal" ok \
  || check "the floor's lines name each suite listed and not named, in the form the floor takes, and do not say equal" "got=$LIST"

# A suite the floor names that the gate does not list, and one named in the wrong form.
floor "$R" payload/hooks/test-alpha.sh payload/hooks/test-beta.sh payload/hooks/test-gamma.sh \
  payload/hooks/test-slowmark.sh payload/hooks/test-gone.sh
commit_all "$R"
floor_listing "$R"
[ "$FLOOR" = "$(printf 'FLOOR-UNNAMED AT-OPENING payload/hooks/test-slowmark.sh\nFLOOR-UNSELECTED payload/hooks/test-gone.sh\nFLOOR-UNSELECTED payload/hooks/test-slowmark.sh')" ] \
  && check "the floor's lines name a suite named and not listed, and one named bare that is listed for the opening check" ok \
  || check "the floor's lines name a suite named and not listed, and one named bare that is listed for the opening check" "got=$LIST"

# A floor that names no suite, or no floor at all, is said not judged: never equal, never a difference.
printf '# a count, as the floor was before it named its suites\n3\n' > "$R/.claude/scanners-floor.txt"; commit_all "$R"
floor_listing "$R"
[ "$(grep -c . <<< "$FLOOR")" = 1 ] && grep -q '^FLOOR-NOT-JUDGED .*names no suite' <<< "$FLOOR" \
  && check "a floor holding a count alone is said not judged, with why" ok \
  || check "a floor holding a count alone is said not judged, with why" "got=$LIST"
rm -f "$R/.claude/scanners-floor.txt"; commit_all "$R"
floor_listing "$R"
[ "$(grep -c . <<< "$FLOOR")" = 1 ] && grep -q '^FLOOR-NOT-JUDGED .*no [.]claude/scanners-floor[.]txt' <<< "$FLOOR" \
  && check "a repository with no floor file is said not judged, with why" ok \
  || check "a repository with no floor file is said not judged, with why" "got=$LIST"

echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
