#!/usr/bin/env bash
# Tests for lib/lesson-fanout.sh: one "sweep this project for the defect" issue per digest repo
# for each new lesson.
#
# Every seam the script has is set here, so nothing reaches a real service (L2, L284):
#   gh                         a fake first on PATH, asserted below before anything runs
#   LESSON_FANOUT_SYNC_TOOL    a fake claude-sync answering `lesson Lnnn` from fixtures
#   LESSON_FANOUT_HELPERS_DIR  fake ensure-priority-labels.sh and ensure-milestone.sh
#   CLAUDE_HOME                a temp dir, so the ledger it writes is this suite's own
#   GH_ALLOWANCE_FLOOR and LESSON_FANOUT_LIST_LIMIT  unset, so the defaults apply
#   GH_ALLOWANCE_STATE_DIR     a temp dir, so the allowance stop a run writes is this suite's own
# The fake gh records every call with the token it was given, so the tests can assert which
# account each write went out as and that no write happened on the paths that must refuse.
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPT="$DIR/lib/lesson-fanout.sh"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

pass=0
fail=0
check() { # check <description> <expected-substring> <actual>
  if [[ "$3" == *"$2"* ]]; then pass=$((pass + 1)); else
    fail=$((fail + 1)); echo "FAIL: $1"; echo "  expected to contain: $2"; echo "  actual: $3"; fi
}
check_not() { # check_not <description> <forbidden-substring> <actual>
  if [[ "$3" != *"$2"* ]]; then pass=$((pass + 1)); else
    fail=$((fail + 1)); echo "FAIL: $1 (should not contain '$2')"; echo "  actual: $3"; fi
}
check_eq() { # check_eq <description> <expected> <actual>
  if [[ "$3" == "$2" ]]; then pass=$((pass + 1)); else
    fail=$((fail + 1)); echo "FAIL: $1 (expected '$2', got '$3')"; fi
}

# ---- the fakes ----
mkdir -p "$TMP/bin" "$TMP/helpers"
cat >"$TMP/bin/gh" <<'STUB'
#!/usr/bin/env bash
# Answers from files under $FAKE; records "<token> <args>" for every call.
printf '%s %s\n' "${GH_TOKEN:-<none>}" "$*" >>"$FAKE/calls"
# Under GH_DEBUG=api it logs the allowance GHA_FAKE_ALLOWANCE names, as gh does (gh-allowance.sh).
# The one kind of call $FAKE/unlogged names is answered with no allowance in its log.
[ -f "$FAKE/unlogged" ] && [ "$1 $2" = "$(cat "$FAKE/unlogged")" ] && unset GHA_FAKE_ALLOWANCE
. "$GHA_FAKE_LOG_LIB" && gha_fake_log
key(){ printf '%s' "$1" | tr '/' '_'; }
case "$1 $2" in
  "auth status")
    [ -f "$FAKE/auth.json" ] && cat "$FAKE/auth.json" || echo '{"hosts":{}}'
    exit 0 ;;
  "auth token")
    login=""; prev=""
    for a in "$@"; do [ "$prev" = "-u" ] && login="$a"; prev="$a"; done
    [ -f "$FAKE/notoken-$login" ] && { echo "no token for $login" >&2; exit 1; }
    printf 'tok-%s\n' "$login"; exit 0 ;;
  "issue list")
    repo=""; prev=""
    for a in "$@"; do [ "$prev" = "--repo" ] && repo="$a"; prev="$a"; done
    [ -f "$FAKE/listfail-$(key "$repo")" ] && { echo "gh: simulated list failure" >&2; exit 1; }
    f="$FAKE/issues-$(key "$repo").json"
    [ -f "$f" ] && cat "$f" || echo '[]'
    exit 0 ;;
  "issue create")
    repo=""; prev=""; body=""
    for a in "$@"; do
      [ "$prev" = "--repo" ] && repo="$a"
      [ "$prev" = "--body-file" ] && body="$a"
      prev="$a"
    done
    [ -f "$FAKE/createfail-$(key "$repo")" ] && { echo "gh: simulated create failure" >&2; exit 1; }
    # GitHub's own wording for a spent allowance, so the classifier meets the text it will meet.
    [ -f "$FAKE/createlimited-$(key "$repo")" ] && { echo "GraphQL: API rate limit exceeded for user ID 1." >&2; exit 1; }
    printf '%s\n' "$*" >>"$FAKE/created"
    [ -n "$body" ] && cat "$body" >>"$FAKE/bodies" && cp "$body" "$FAKE/body-$(key "$repo")"
    echo "https://github.com/$repo/issues/77"; exit 0 ;;
  "label create")
    repo=""; prev=""
    for a in "$@"; do [ "$prev" = "--repo" ] && repo="$a"; prev="$a"; done
    # GitHub's own answer to a write in an archived repository.
    [ -f "$FAKE/archived-$(key "$repo")" ] && { echo "HTTP 403: Repository was archived so is read-only." >&2; exit 1; }
    exit 0 ;;
esac
if [ "$1 $2" = "api rate_limit" ]; then
  # Per account: $FAKE/rate-<token>.json when a case sets one, else a full allowance. Reset is
  # 1794697200, 2026-11-14 6:00 PM ET.
  f="$FAKE/rate-${GH_TOKEN:-none}.json"
  [ -f "$FAKE/ratefail" ] && { echo "gh: simulated rate_limit failure" >&2; exit 1; }
  [ -f "$f" ] && { cat "$f"; exit 0; }
  echo '{"resources":{"core":{"remaining":5000,"reset":1794697200},"graphql":{"remaining":5000,"reset":1794697200}}}'
  exit 0
fi
if [ "$1" = "api" ]; then
  path=""
  for a in "$@"; do case "$a" in repos/*) path="$a" ;; esac; done
  case "$path" in
    repos/dwright-pennie/repo-digest/contents/*)
      f="$FAKE/digest/${path##*/}"
      [ -f "$f" ] && { cat "$f"; exit 0; }
      echo "gh: Not Found (HTTP 404)" >&2; exit 1 ;;
    repos/*)
      r="${path#repos/}"
      push=false; archived=false
      [ -f "$FAKE/push/${GH_TOKEN:-none}/$(key "$r")" ] && push=true
      [ -f "$FAKE/archived-$(key "$r")" ] && archived=true
      # GitHub's repository answer always carries archived; $FAKE/noarchived-<repo> leaves it out.
      if [ -f "$FAKE/noarchived-$(key "$r")" ]; then
        echo "{\"permissions\":{\"push\":$push}}"
      else
        echo "{\"permissions\":{\"push\":$push},\"archived\":$archived}"
      fi
      exit 0 ;;
  esac
fi
echo "fake gh: unhandled call: $*" >&2
exit 1
STUB
chmod +x "$TMP/bin/gh"

cat >"$TMP/bin/claude-sync" <<'STUB'
#!/usr/bin/env bash
printf '%s home=%s notify=%s\n' "$*" "${CLAUDE_HOME:-<unset>}" "${SYNC_NO_NOTIFY:-<unset>}" >>"$FAKE/synccalls"
# lesson-faults answers as the real one does: silent and 0 when the file is sound, otherwise the
# sentence on stderr and 1. $FAKE/faults holds the sentence, copied from what the real tool printed
# for a duplicate on 2026-10-13, so the shape the guard parses is the shape it will meet (L48).
if [ "$1" = "lesson-faults" ]; then
  [ -f "$FAKE/faults" ] || exit 0
  cat "$FAKE/faults" >&2; exit 1
fi
[ "$1" = "lesson" ] || { echo "fake claude-sync: unhandled $*" >&2; exit 2; }
f="$FAKE/lessons/$2.txt"
[ -f "$f" ] || { echo "claude-sync: $2 is not in LESSONS.md" >&2; exit 1; }
cat "$f"
STUB
chmod +x "$TMP/bin/claude-sync"

for h in ensure-priority-labels.sh ensure-milestone.sh; do
  cat >"$TMP/helpers/$h" <<STUB
#!/usr/bin/env bash
printf '%s %s %s\n' "\${GH_TOKEN:-<none>}" "$h" "\$*" >>"\$FAKE/calls"
[ -f "\$FAKE/helperfail-$h" ] && { echo "$h: simulated failure" >&2; exit 6; }
echo "OK"
STUB
  chmod +x "$TMP/helpers/$h"
done

export PATH="$TMP/bin:$PATH"
export LESSON_FANOUT_SYNC_TOOL="$TMP/bin/claude-sync"
export LESSON_FANOUT_HELPERS_DIR="$TMP/helpers"
# The script's own defaults are what these cases assert against, so a value left in the caller's
# environment must not move them; the cases that need another value set it on that one run.
unset GH_TOKEN GITHUB_TOKEN CLAUDE_DETACHED_RUN LESSON_FANOUT_LIST_LIMIT
unset GHA_RUN GHA_FAKE_ALLOWANCE GH_ALLOWANCE_FLOOR GH_ALLOWANCE_NOW 2>/dev/null || true
export GHA_FAKE_LOG_LIB="$DIR/gh-allowance-fixtures/fake-log.sh"
export GH_ALLOWANCE_STATE_DIR="$TMP/allowance"; mkdir -p "$GH_ALLOWANCE_STATE_DIR"

# The structural guard: if the fake is not the gh this suite will run, stop before anything does.
if [ "$(command -v gh)" != "$TMP/bin/gh" ]; then
  echo "FAIL: the fake gh is not first on PATH, refusing to run against a real GitHub"
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
fi

# ---- fixtures ----
# A fresh world per case: two signed in accounts, one daily and one weekly list, three repos.
reset_world() {
  export FAKE="$TMP/fake-$1"
  export CLAUDE_HOME="$TMP/home-$1"
  rm -rf "$FAKE" "$CLAUDE_HOME"
  mkdir -p "$FAKE/digest" "$FAKE/lessons" "$FAKE/push/tok-work" "$FAKE/push/tok-personal" "$CLAUDE_HOME/state"
  : >"$FAKE/calls"
  cat >"$FAKE/auth.json" <<'JSON'
{"hosts":{"github.com":[
  {"login":"work","active":true,"state":"success"},
  {"login":"personal","active":false,"state":"success"}
]}}
JSON
  cat >"$FAKE/digest/repos.json" <<'JSON'
{"repos":[{"owner":"Acme-Corp","name":"bidboard","label":"bidboard"},
          {"owner":"Acme-Corp","name":"storefront","label":"SL"}]}
JSON
  cat >"$FAKE/digest/repos-weekly.json" <<'JSON'
{"repos":[{"owner":"danwright32","name":"overture","label":"overture"}]}
JSON
  touch "$FAKE/push/tok-work/Acme-Corp_bidboard" "$FAKE/push/tok-work/Acme-Corp_storefront" \
        "$FAKE/push/tok-personal/danwright32_overture"
  cat >"$FAKE/lessons/L900.txt" <<'TXT'
id: abc1234567 (this survives a renumber; L900 may not)
- **L900. A partitioned query bounded by the clock locks every
  partition, so pass literal bounds.** More explanation of the rule.
  (bidboard#1720, 2026-10-02: SECRET-EVIDENCE refresh_field_presence_daily held 430 locks.)
  SHORT: A clock bounded partitioned query locks every partition; pass literal bounds.
TXT
  cat >"$FAKE/lessons/L902.txt" <<'TXT'
id: aaa0000002 (this survives a renumber; L902 may not)
- **L902. Rule learned where the repo goes by its digest label.** Why.
  (sl#44, 2026-10-02: evidence.)
TXT
  cat >"$FAKE/lessons/L901.txt" <<'TXT'
id: def7654321 (this survives a renumber; L901 may not)
- **L901. Short rule with no short form.** Why it matters.
  (claude-config#5, 2026-10-02: evidence.)
TXT
}

run() { out="$(bash "$SCRIPT" "$@" 2>&1)"; rc=$?; }

# ---- 1. happy path ----
reset_world happy
run L900
check_eq "happy: exits 0 when every repo is covered" "0" "$rc"
created="$(cat "$FAKE/created" 2>/dev/null)"
check "happy: files in storefront" "--repo Acme-Corp/storefront" "$created"
check "happy: files in overture" "--repo danwright32/overture" "$created"
# The repo a lesson came from is the one most likely to hold more of the same defect, since the fix
# that taught it covered the case in front of it, so it gets a sweep too (claude-config#2945).
check "happy: files in the repo the lesson came from" "--repo Acme-Corp/bidboard" "$created"
check_not "happy: skips no repo" "SKIPPED" "$out"
check "happy: title names the lesson and uses the short form" \
  "Lesson L900 sweep: A clock bounded partitioned query locks every partition; pass literal bounds." "$created"
check "happy: priority and category labels" "priority-p2,lesson-sweep" "$created"
check "happy: catch-all milestone" "--milestone Ungrouped" "$created"
calls="$(cat "$FAKE/calls")"
check "happy: storefront is written as the account that can push to it" "tok-work issue create --repo Acme-Corp/storefront" "$calls"
check "happy: overture is written as the account that can push to it" "tok-personal issue create --repo danwright32/overture" "$calls"
check "happy: priority labels ensured per repo" "tok-personal ensure-priority-labels.sh danwright32/overture" "$calls"
check "happy: milestone ensured per repo" "tok-work ensure-milestone.sh Acme-Corp/storefront Ungrouped" "$calls"
bodies="$(cat "$FAKE/bodies")"
check "happy: body carries the rule sentence, whitespace collapsed" \
  "A partitioned query bounded by the clock locks every partition, so pass literal bounds." "$bodies"
check "happy: body carries the stable id marker" "<!-- lesson-id: abc1234567 -->" "$bodies"
check_not "happy: body never carries the evidence (public repos)" "SECRET-EVIDENCE" "$bodies"
check_not "happy: body never names the source repo (public repos)" "bidboard" "$bodies"
check "happy: the source repo's body says the lesson came from there" \
  "This lesson was recorded from a defect found in this project" "$(cat "$FAKE/body-Acme-Corp_bidboard" 2>/dev/null)"
check_not "happy: the source repo's body does not say another project" "recorded in another project" \
  "$(cat "$FAKE/body-Acme-Corp_bidboard" 2>/dev/null)"
check "happy: other repos' bodies say another project" "A new lesson was recorded in another project" \
  "$(cat "$FAKE/body-Acme-Corp_storefront" 2>/dev/null)"
# Every issue carries an Open questions section (claude-config#1279), and the filing gate never sees
# this script's body file (claude-config#1321), so each body sent is judged here by the gate's own
# reader rather than a copy of its rule. The count first, so a loop over no bodies cannot pass.
check "happy: body carries an Open questions section saying None" $'\n## Open questions\nNone\n' "$bodies"
body_files=("$FAKE"/body-*)
check_eq "happy: one body judged per issue created" "3" "${#body_files[@]}"
for b in "${body_files[@]}"; do
  check_eq "happy: the filing gate's own reader finds the section in ${b##*/}" "True" \
    "$(python3 -B -c 'import importlib.util, sys
s = importlib.util.spec_from_file_location("gate", sys.argv[1] + "/issue_field_gate.py")
g = importlib.util.module_from_spec(s); s.loader.exec_module(g)
print(g.has_open_questions(["--body-file", sys.argv[2]], "gh issue create --body-file " + sys.argv[2]))' "$DIR" "$b" 2>&1)"
done
check "happy: ledger records the lesson as fanned out" "L900 abc1234567" "$(cat "$CLAUDE_HOME/state/lesson-fanout.done" 2>/dev/null)"

# ---- 2. without a short form the rule is the title ----
reset_world noshort
run L901
check_eq "noshort: exits 0" "0" "$rc"
check "noshort: title uses the rule" "Lesson L901 sweep: Short rule with no short form." "$(cat "$FAKE/created")"
check "noshort: files in bidboard" "--repo Acme-Corp/bidboard" "$(cat "$FAKE/created")"
check "noshort: a source outside the digest gives bidboard the another project wording" \
  "A new lesson was recorded in another project" "$(cat "$FAKE/body-Acme-Corp_bidboard" 2>/dev/null)"
check_not "noshort: and never the came from here wording" "recorded from a defect found in this project" \
  "$(cat "$FAKE"/body-* 2>/dev/null)"

# ---- 3. a rerun files nothing twice: matched by number ----
reset_world rerun
echo '[{"number":5,"title":"Lesson L900 sweep: older wording","body":"x"}]' >"$FAKE/issues-Acme-Corp_storefront.json"
run L900
check_eq "rerun: exits 0" "0" "$rc"
check_not "rerun: no second issue in storefront" "Acme-Corp/storefront" "$(cat "$FAKE/created")"
check "rerun: still files where it is missing" "danwright32/overture" "$(cat "$FAKE/created")"
check "rerun: names the existing issue" "Acme-Corp/storefront#5" "$out"

# ---- 4. a renumbered lesson is matched by id ----
reset_world renum
echo '[{"number":9,"title":"Lesson L612 sweep: same rule","body":"text\n<!-- lesson-id: abc1234567 -->"}]' >"$FAKE/issues-danwright32_overture.json"
run L900
check_eq "renum: exits 0" "0" "$rc"
check_not "renum: no second issue in overture" "danwright32/overture" "$(cat "$FAKE/created")"

# ---- 5. a number that only shares a prefix is not a match ----
reset_world prefix
echo '[{"number":3,"title":"Lesson L9001 sweep: other","body":"<!-- lesson-id: zzz -->"}]' >"$FAKE/issues-Acme-Corp_storefront.json"
run L900
check "prefix: L9001 does not count as L900" "--repo Acme-Corp/storefront" "$(cat "$FAKE/created")"

# ---- 6. a repo no signed in account can write to ----
reset_world noaccess
rm "$FAKE/push/tok-personal/danwright32_overture"
run L900
check_eq "noaccess: exits nonzero" "1" "$rc"
check "noaccess: names the repo it could not reach" "danwright32/overture" "$out"
check "noaccess: says why" "no signed in account can write" "$out"
check "noaccess: still files the others" "Acme-Corp/storefront" "$(cat "$FAKE/created")"
check_eq "noaccess: ledger not written, so it is offered again" "" "$(cat "$CLAUDE_HOME/state/lesson-fanout.done" 2>/dev/null)"

# ---- 6b. an archived repo is nothing to file, so the lesson is recorded (claude-config#4694) ----
# GitHub refuses every write in an archived repo, so filing there can never succeed and the lesson
# would be offered again after every cooldown.
reset_world archived
touch "$FAKE/archived-danwright32_overture"
run L900
check_eq "archived: exits 0" "0" "$rc"
check "archived: says the repo was skipped as archived" "SKIPPED L900 danwright32/overture: it is archived" "$out"
check_not "archived: the run is not reported incomplete" "NOT COMPLETE" "$out"
check_not "archived: nothing is filed in it" "danwright32/overture" "$(cat "$FAKE/created")"
check_not "archived: no write is tried in it" "label create lesson-sweep --repo danwright32/overture" "$(cat "$FAKE/calls")"
check "archived: still files the others" "--repo Acme-Corp/storefront" "$(cat "$FAKE/created")"
check "archived: ledger records the lesson" "L900 abc1234567" "$(cat "$CLAUDE_HOME/state/lesson-fanout.done" 2>/dev/null)"
# Whether a repo is archived comes from the answer that chose its account, read once per run.
reset_world archived-many
touch "$FAKE/archived-danwright32_overture"
run L900 L901
check_eq "archived-many: exits 0" "0" "$rc"
check "archived-many: the second lesson skips it too" "SKIPPED L901 danwright32/overture: it is archived" "$out"
check_eq "archived-many: the repo is read once for two lessons" "1" \
  "$(grep -c "tok-personal api repos/danwright32/overture" "$FAKE/calls")"
check "archived-many: both lessons recorded" "L901 def7654321" "$(cat "$CLAUDE_HOME/state/lesson-fanout.done" 2>/dev/null)"
# An answer that does not say whether the repo is archived is not taken as archived.
reset_world archived-unknown
touch "$FAKE/noarchived-danwright32_overture"
run L900
check_eq "archived-unknown: exits 1" "1" "$rc"
check "archived-unknown: says it could not tell" "FAILED L900 danwright32/overture: could not read whether it is archived" "$out"
check "archived-unknown: the run is reported incomplete" "NOT COMPLETE" "$out"
check_not "archived-unknown: nothing is filed in it" "danwright32/overture" "$(cat "$FAKE/created")"
check_eq "archived-unknown: ledger not written, so it is offered again" "" "$(cat "$CLAUDE_HOME/state/lesson-fanout.done" 2>/dev/null)"

# ---- 7. an unreadable existing issue list never creates blind ----
reset_world listfail
touch "$FAKE/listfail-Acme-Corp_storefront"
run L900
check_eq "listfail: exits nonzero" "1" "$rc"
check_not "listfail: nothing created where the list could not be read" "Acme-Corp/storefront" "$(cat "$FAKE/created")"
check "listfail: names it" "Acme-Corp/storefront" "$out"
# A list that could not be read is not reread for every later lesson in the run.
reset_world listfail-many
touch "$FAKE/listfail-Acme-Corp_storefront"
run L900 L901
check_eq "listfail-many: storefront's list is asked for once" "1" \
  "$(grep -c "issue list --repo Acme-Corp/storefront" "$FAKE/calls")"
check "listfail-many: and the second lesson still says why" "FAILED L901 Acme-Corp/storefront: could not read" "$out"

# ---- 8. a failing create is reported ----
reset_world createfail
touch "$FAKE/createfail-danwright32_overture"
run L900
check_eq "createfail: exits nonzero" "1" "$rc"
check "createfail: carries gh's own words" "simulated create failure" "$out"

# ---- 9. a failing helper stops that repo ----
reset_world helperfail
touch "$FAKE/helperfail-ensure-milestone.sh"
run L900
check_eq "helperfail: exits nonzero" "1" "$rc"
check_eq "helperfail: nothing created without a milestone" "" "$(cat "$FAKE/created" 2>/dev/null)"

# ---- 10. repo-digest unreadable ----
reset_world nodigest
rm "$FAKE/digest/repos-weekly.json"
run L900
check_eq "nodigest: exits nonzero" "1" "$rc"
check "nodigest: says which list it could not read" "repos-weekly.json" "$out"
check_eq "nodigest: files nothing from a partial list" "" "$(cat "$FAKE/created" 2>/dev/null)"

# ---- 11. repo-digest readable but empty ----
reset_world emptydigest
echo '{"repos":[]}' >"$FAKE/digest/repos.json"
echo '{"repos":[]}' >"$FAKE/digest/repos-weekly.json"
run L900
check_eq "emptydigest: exits nonzero" "1" "$rc"
check "emptydigest: refuses an empty list" "no repos" "$out"

# ---- 12. unknown lesson ----
reset_world unknown
run L999
check_eq "unknown: exits nonzero" "1" "$rc"
check "unknown: names the lesson" "L999" "$out"
check_not "unknown: no gh call at all" "issue" "$(cat "$FAKE/calls")"

# ---- 13. nobody signed in ----
reset_world noauth
echo '{"hosts":{}}' >"$FAKE/auth.json"
run L900
check_eq "noauth: exits nonzero" "1" "$rc"
check "noauth: says so" "no GitHub account is signed in" "$out"

# ---- 13b. a lesson citing a repo by its digest LABEL is recognised as its source too ----
reset_world bylabel
run L902
check_eq "bylabel: exits 0" "0" "$rc"
check "bylabel: files in the repo cited by its label" "--repo Acme-Corp/storefront" "$(cat "$FAKE/created")"
check "bylabel: that repo's body says the lesson came from there" \
  "This lesson was recorded from a defect found in this project" "$(cat "$FAKE/body-Acme-Corp_storefront" 2>/dev/null)"
check "bylabel: still files elsewhere" "danwright32/overture" "$(cat "$FAKE/created")"

# ---- 14. bad usage ----
reset_world usage
run
check_eq "usage: no argument exits 2" "2" "$rc"
run banana
check_eq "usage: a non lesson argument exits 2" "2" "$rc"

# ---- 15. several lessons in one run ----
reset_world many
run L900 L901
check_eq "many: exits 0" "0" "$rc"
check "many: L900 filed" "Lesson L900 sweep" "$(cat "$FAKE/created")"
check "many: L901 filed" "Lesson L901 sweep" "$(cat "$FAKE/created")"
ledger="$(cat "$CLAUDE_HOME/state/lesson-fanout.done")"
check "many: both in the ledger" "L901 def7654321" "$ledger"
# A repo's existing sweeps are read once per run and its labels and milestone made sure of once, not
# once per lesson: a backfill over hundreds of lessons would otherwise spend the hourly allowance on
# rereading the same list (claude-config#2945).
check_eq "many: storefront's issues read once for two lessons" "1" \
  "$(grep -c "issue list --repo Acme-Corp/storefront" "$FAKE/calls")"
check_eq "many: storefront's milestone made sure of once" "1" \
  "$(grep -c "ensure-milestone.sh Acme-Corp/storefront" "$FAKE/calls")"

# ---- 16. a number used twice is refused, before anything reaches GitHub (claude-config#1140) ----
# On 2026-10-13 L762 named two lessons on one Mac, `claude-sync lesson L762` answered with the first,
# and twelve sweep issues went out carrying the other project's rule. The wording below is what the
# real lesson-faults printed for a duplicate, L90 included so a shorter number sharing the prefix is
# in the same sentence as the real one.
reset_world dup
printf '%s\n' "claude-sync: the same lesson number is used twice, which silently breaks every reference to it: LESSONS.md: L90 used 2 times;LESSONS.md: L900 used 2 times. Renumber the later entry ('claude-sync next-lesson' prints the next free number)." >"$FAKE/faults"
run L900
check_eq "dup: exits nonzero" "1" "$rc"
check "dup: says it refused that number" "REFUSED L900" "$out"
check "dup: says which number is used twice, in the tool's own words" "L900 used 2 times" "$out"
check "dup: says what to do" "next-lesson" "$out"
check_eq "dup: nothing filed anywhere" "" "$(cat "$FAKE/created" 2>/dev/null)"
check_not "dup: GitHub is never asked anything" "issue" "$(cat "$FAKE/calls")"
check_eq "dup: not recorded as fanned out" "" "$(cat "$CLAUDE_HOME/state/lesson-fanout.done" 2>/dev/null)"
check "dup: the guard reads the home the run reads" "lesson-faults home=$CLAUDE_HOME" "$(cat "$FAKE/synccalls")"
check "dup: and asks for no desktop notification" "notify=1" "$(cat "$FAKE/synccalls")"

# ---- 17. a duplicate of ANOTHER number, or another fault, refuses nothing ----
reset_world otherdup
printf '%s\n' "claude-sync: the same lesson number is used twice, which silently breaks every reference to it: LESSONS.md: L90 used 2 times;LESSONS.md: L9001 used 2 times. Renumber the later entry ('claude-sync next-lesson' prints the next free number)." >"$FAKE/faults"
run L900
check_eq "otherdup: exits 0" "0" "$rc"
check "otherdup: still files" "Lesson L900 sweep" "$(cat "$FAKE/created")"
check_not "otherdup: refuses nothing" "REFUSED" "$out"
check "otherdup: and the lesson is read from the same home" "lesson L900 home=$CLAUDE_HOME" "$(cat "$FAKE/synccalls")"

# ---- 18. only the duplicated number is held back in a run of several ----
reset_world mixdup
printf '%s\n' "claude-sync: the same lesson number is used twice, which silently breaks every reference to it: LESSONS.md: L900 used 2 times. Renumber the later entry ('claude-sync next-lesson' prints the next free number)." >"$FAKE/faults"
run L900 L901
check_eq "mixdup: exits nonzero" "1" "$rc"
check "mixdup: the sound number is filed" "Lesson L901 sweep" "$(cat "$FAKE/created")"
check_not "mixdup: the duplicated one is not" "Lesson L900 sweep" "$(cat "$FAKE/created")"
check "mixdup: says so" "REFUSED L900" "$out"
check "mixdup: and says the run is not complete" "NOT COMPLETE" "$out"

# ---- 19. a claude-sync that cannot answer the question refuses the run, never skips the guard ----
reset_world nofaults
printf '%s\n' "claude-sync: unknown command 'lesson-faults' (try: push, pull)" >"$FAKE/faults"
run L900
check_eq "nofaults: exits nonzero" "1" "$rc"
check "nofaults: says the duplicate check could not run" "could not check" "$out"
check_eq "nofaults: nothing filed" "" "$(cat "$FAKE/created" 2>/dev/null)"
check "nofaults: and says what the tool said" "unknown command 'lesson-faults'" "$out"

# ---- 20. a failure that is not a duplicate report cannot be read as "no duplicate" ----
# A report of OTHER faults only reads the same as a check that failed before reaching the duplicates
# (a lock, a missing home), because neither carries the duplicate sentence, so both refuse. The
# overcap wording is lesson_fault_cause's own.
reset_world otherfault
printf '%s\n' "claude-sync: it holds lesson entries whose line in the generated index runs past the cap, and that index loads into every session in every project: LESSONS.md:12: L900. Give each one a 'SHORT: <the rule in one line>' line inside its entry; the full rule stays exactly as it is and the index renders the short form instead." >"$FAKE/faults"
run L900 L901
check_eq "otherfault: exits nonzero" "1" "$rc"
check "otherfault: refuses each number" "REFUSED L901: could not check" "$out"
check "otherfault: and relays the fault" "runs past the cap" "$out"
check_eq "otherfault: nothing filed" "" "$(cat "$FAKE/created" 2>/dev/null)"
reset_world lockfail
printf '%s\n' "claude-sync: $CLAUDE_HOME does not exist, so nothing can be checked." >"$FAKE/faults"
run L900
check_eq "lockfail: exits nonzero" "1" "$rc"
check "lockfail: says the check could not be made" "REFUSED L900: could not check" "$out"
check_not "lockfail: GitHub is never asked anything" "issue" "$(cat "$FAKE/calls")"

# ---- 21. an issue list as long as the most one read returns cannot prove a lesson absent ----
reset_world listcap
echo '[{"number":1,"title":"Lesson L1 sweep: a","body":"x"},{"number":2,"title":"Lesson L2 sweep: b","body":"y"}]' \
  >"$FAKE/issues-Acme-Corp_storefront.json"
out="$(LESSON_FANOUT_LIST_LIMIT=2 bash "$SCRIPT" L900 2>&1)"; rc=$?
check_eq "listcap: exits nonzero" "1" "$rc"
check_not "listcap: nothing filed blind in storefront" "Acme-Corp/storefront" "$(cat "$FAKE/created")"
check "listcap: says why" "FAILED L900 Acme-Corp/storefront: it holds 2 or more" "$out"
check "listcap: other repos are still filed" "danwright32/overture" "$(cat "$FAKE/created")"

# ==== source backfill (claude-config#2945) ====
# Lessons fanned out before #2945 never got a sweep in the repo they came from. The backfill files
# only that one, and only for lessons that cite a digest repo, so the hundreds of lessons without
# one cost nothing at GitHub.
add_uncited() {
  cat >"$FAKE/lessons/L903.txt" <<'TXT'
id: ccc0000003 (this survives a renumber; L903 may not)
- **L903. A rule whose evidence cites no repository at all.** Why.
  (2026-10-02: evidence with no issue reference.)
TXT
}
backfill() { out="$(bash "$SCRIPT" --source-backfill "$@" 2>&1)"; rc=$?; }

# ---- 22. a lesson citing no digest repo makes no GitHub call ----
reset_world bf-nosource
add_uncited
backfill L903
check_eq "bf-nosource: exits 0" "0" "$rc"
check_eq "bf-nosource: GitHub is never asked anything" "" "$(cat "$FAKE/calls")"
check "bf-nosource: summary counts it as checked with no source" \
  "SUMMARY: checked 1, with a source 0, CREATED 0, EXISTS 0, FAILED 0" "$out"
reset_world bf-outside
backfill L901
check_eq "bf-outside: a source outside the digest exits 0" "0" "$rc"
check_not "bf-outside: no issue is read or filed" "issue" "$(cat "$FAKE/calls")"
check_not "bf-outside: no allowance is spent asking" "rate_limit" "$(cat "$FAKE/calls")"
check_not "bf-outside: no repo's permissions are asked" "api repos/Acme-Corp" "$(cat "$FAKE/calls")"
check "bf-outside: summary" "SUMMARY: checked 1, with a source 0" "$out"

# ---- 23. a sourced lesson is filed only in its source repo, with the source wording ----
reset_world bf-sourced
echo "L900 abc1234567" >"$CLAUDE_HOME/state/lesson-fanout.done"
backfill L900
check_eq "bf-sourced: exits 0" "0" "$rc"
created="$(cat "$FAKE/created" 2>/dev/null)"
check "bf-sourced: files in the source repo" "--repo Acme-Corp/bidboard" "$created"
check_not "bf-sourced: not in storefront" "Acme-Corp/storefront" "$created"
check_not "bf-sourced: not in overture" "danwright32/overture" "$created"
check_not "bf-sourced: never reads another repo's issues" "issue list --repo Acme-Corp/storefront" "$(cat "$FAKE/calls")"
check "bf-sourced: the source wording" "This lesson was recorded from a defect found in this project" \
  "$(cat "$FAKE/body-Acme-Corp_bidboard" 2>/dev/null)"
check "bf-sourced: the same title as a fan out" \
  "Lesson L900 sweep: A clock bounded partitioned query locks every partition; pass literal bounds." "$created"
# The allowance is read from the answers themselves (gh-allowance.sh), never asked for (#4841).
check_not "bf-sourced: no call is spent asking for the allowance" "rate_limit" "$(cat "$FAKE/calls")"
check "bf-sourced: says what it made" "CREATED L900 Acme-Corp/bidboard" "$out"
check "bf-sourced: summary" "SUMMARY: checked 1, with a source 1, CREATED 1, EXISTS 0, FAILED 0" "$out"
check_eq "bf-sourced: the ledger is left exactly as it was" "L900 abc1234567" "$(cat "$CLAUDE_HOME/state/lesson-fanout.done")"
reset_world bf-label
backfill L902
check "bf-label: a source cited by its digest label is found" "--repo Acme-Corp/storefront" "$(cat "$FAKE/created" 2>/dev/null)"
check_eq "bf-label: and the ledger is never written" "" "$(cat "$CLAUDE_HOME/state/lesson-fanout.done" 2>/dev/null)"

# ---- 23b. a backfill skips an archived source repo the same way a fan out does (claude-config#4694) ----
reset_world bf-archived
touch "$FAKE/archived-Acme-Corp_bidboard"
backfill L900
check_eq "bf-archived: exits 0" "0" "$rc"
check "bf-archived: says the repo was skipped as archived" "SKIPPED L900 Acme-Corp/bidboard: it is archived" "$out"
check_not "bf-archived: the run is not reported incomplete" "NOT COMPLETE" "$out"
check_eq "bf-archived: nothing is filed" "" "$(cat "$FAKE/created" 2>/dev/null)"
check_not "bf-archived: no write is tried in it" "label create" "$(cat "$FAKE/calls")"
check "bf-archived: summary counts it skipped, not failed" \
  "SUMMARY: checked 1, with a source 1, CREATED 0, EXISTS 0, FAILED 0, SKIPPED 1" "$out"
reset_world bf-archived-unknown
touch "$FAKE/noarchived-Acme-Corp_bidboard"
backfill L900
check_eq "bf-archived-unknown: exits 1" "1" "$rc"
check "bf-archived-unknown: says it could not tell" "FAILED L900 Acme-Corp/bidboard: could not read whether it is archived" "$out"
check "bf-archived-unknown: the run is reported incomplete" "NOT COMPLETE" "$out"
check_eq "bf-archived-unknown: nothing is filed" "" "$(cat "$FAKE/created" 2>/dev/null)"
check "bf-archived-unknown: summary counts it failed" "CREATED 0, EXISTS 0, FAILED 1, SKIPPED 0" "$out"

# ---- 24. a source issue already there is EXISTS, by number or by id ----
reset_world bf-exists
echo '[{"number":12,"title":"Lesson L900 sweep: older wording","body":"x"}]' >"$FAKE/issues-Acme-Corp_bidboard.json"
backfill L900
check_eq "bf-exists: exits 0" "0" "$rc"
check_eq "bf-exists: nothing filed" "" "$(cat "$FAKE/created" 2>/dev/null)"
check "bf-exists: names it" "EXISTS L900 Acme-Corp/bidboard#12" "$out"
check "bf-exists: summary" "SUMMARY: checked 1, with a source 1, CREATED 0, EXISTS 1, FAILED 0" "$out"
check_not "bf-exists: no label or milestone work for an issue already there" "ensure-milestone" "$(cat "$FAKE/calls")"
reset_world bf-exists-id
echo '[{"number":13,"title":"Lesson L612 sweep: renumbered","body":"<!-- lesson-id: abc1234567 -->"}]' >"$FAKE/issues-Acme-Corp_bidboard.json"
backfill L900
check "bf-exists-id: matched by its id" "EXISTS L900 Acme-Corp/bidboard#13" "$out"

# ---- 25. no numbers: every lesson in the ledger, baseline ones included ----
reset_world bf-ledger
add_uncited
printf '%s\n' "L900 abc1234567" "L903 baseline" "L901 baseline" >"$CLAUDE_HOME/state/lesson-fanout.done"
backfill
check_eq "bf-ledger: exits 0" "0" "$rc"
check "bf-ledger: summary covers all three" "SUMMARY: checked 3, with a source 1, CREATED 1" "$out"
check "bf-ledger: the sourced one is filed" "--repo Acme-Corp/bidboard" "$(cat "$FAKE/created" 2>/dev/null)"
reset_world bf-noledger
backfill
check_eq "bf-noledger: a missing ledger exits 1" "1" "$rc"
check "bf-noledger: says so" "REFUSED" "$out"
check_eq "bf-noledger: GitHub is never asked anything" "" "$(cat "$FAKE/calls")"

# ---- 26. a ledger number that now names another lesson is refused, not filed ----
reset_world bf-renum
printf '%s\n' "L900 fff9999999" >"$CLAUDE_HOME/state/lesson-fanout.done"
backfill
check_eq "bf-renum: exits 1" "1" "$rc"
check "bf-renum: says the number now names another lesson" "REFUSED L900" "$out"
check "bf-renum: names both ids" "fff9999999" "$out"
check_eq "bf-renum: nothing filed" "" "$(cat "$FAKE/created" 2>/dev/null)"

# ---- 27. a low allowance stops the run cleanly and says how many are left ----
# The allowance is read from the first answer's headers (gh-allowance.sh, #4841), so the list read
# that reveals it is the one call made; nothing is written once it is under the floor.
reset_world bf-low
add_uncited
export GHA_FAKE_ALLOWANCE="graphql 12 5000 1794697200" GH_ALLOWANCE_NOW=1794690000
backfill L903 L900 L902
unset GHA_FAKE_ALLOWANCE GH_ALLOWANCE_NOW
check_eq "bf-low: exits 3, stopped early" "3" "$rc"
check "bf-low: says it stopped on the allowance" "STOPPED" "$out"
check "bf-low: names the remaining allowance" "has 12 of 5000 left" "$out"
check "bf-low: says when it resets, in ET" "6:00 PM ET" "$out"
check "bf-low: says how many are left" "Lessons left to check: 2" "$out"
check_eq "bf-low: nothing filed" "" "$(cat "$FAKE/created" 2>/dev/null)"
check_eq "bf-low: one issue read, the one that showed the allowance" "1" "$(grep -c "issue list" "$FAKE/calls")"
check_not "bf-low: no label is made after the stop" "label create" "$(cat "$FAKE/calls")"
check_not "bf-low: the priority labels are not ensured after the stop" "ensure-priority-labels" "$(cat "$FAKE/calls")"
check "bf-low: still prints the summary" "SUMMARY: checked 1, with a source 0" "$out"
reset_world bf-floor
export GHA_FAKE_ALLOWANCE="graphql 12 5000" GH_ALLOWANCE_FLOOR=10
backfill L900
unset GHA_FAKE_ALLOWANCE GH_ALLOWANCE_FLOOR
check_eq "bf-floor: the one floor setting, GH_ALLOWANCE_FLOOR, moves it" "0" "$rc"
check "bf-floor: and the lesson is filed" "--repo Acme-Corp/bidboard" "$(cat "$FAKE/created" 2>/dev/null)"

# ---- 28. a rate limit answer mid run stops it the same way ----
reset_world bf-limited
touch "$FAKE/createlimited-Acme-Corp_bidboard"
backfill L900 L902
check_eq "bf-limited: exits 3" "3" "$rc"
check "bf-limited: relays GitHub's words" "API rate limit exceeded" "$out"
check "bf-limited: counts the stopped lesson as left" "Lessons left to check: 2" "$out"
check "bf-limited: and not as checked" "SUMMARY: checked 0, with a source 0" "$out"
check_not "bf-limited: GitHub's closing full stop is not doubled" "1.." "$out"
check_not "bf-limited: the next lesson is not attempted" "Acme-Corp/storefront" "$(cat "$FAKE/calls")"

# ---- 29. a fan out under the floor asks nothing more and records nothing done ----
reset_world fo-low
export GHA_FAKE_ALLOWANCE="graphql 12 5000"
run L900
unset GHA_FAKE_ALLOWANCE
check_eq "fo-low: exits 1, not done" "1" "$rc"
check "fo-low: says why each repo was left" "FAILED L900 Acme-Corp/storefront: the graphql allowance has 12 of 5000 left" "$out"
check_eq "fo-low: one issue read, the one that showed the allowance" "1" "$(grep -c "issue list" "$FAKE/calls")"
check_eq "fo-low: nothing filed" "" "$(cat "$FAKE/created" 2>/dev/null)"
check_eq "fo-low: the ledger is not written" "" "$(cat "$CLAUDE_HOME/state/lesson-fanout.done" 2>/dev/null)"

# ---- 29b. what the allowance helper says about a create stays out of the line naming the issue ----
# The helper notes on stderr, once a run, a good answer whose log carried no allowance. The create
# is the first such answer here, so its note arrives with the issue's address.
reset_world bf-note
echo "issue create" >"$FAKE/unlogged"
export GHA_FAKE_ALLOWANCE="graphql 4000 5000"
backfill L900
unset GHA_FAKE_ALLOWANCE
check_eq "bf-note: exits 0" "0" "$rc"
check "bf-note: the created line ends in the issue's address" \
  "CREATED L900 Acme-Corp/bidboard https://github.com/Acme-Corp/bidboard/issues/77" "$out"
check_not "bf-note: and holds none of the helper's note" "allowance header" "$(printf '%s\n' "$out" | grep '^CREATED')"
check "bf-note: the note is still said" "no allowance header was read" "$out"

# ---- 30. backfill usage ----
reset_world bf-usage
backfill banana
check_eq "bf-usage: a non lesson argument exits 2" "2" "$rc"

printf 'SUITE-RESULT passed=%d failed=%d\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
