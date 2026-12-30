#!/usr/bin/env bash
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../../hooks/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPT="$DIR/create-milestone.sh"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

pass=0
fail=0
failed() {
  fail=$((fail + 1))
  printf 'FAIL: %s\n' "$1" | sed '2,$s/^/  /'
}
check() {
  if [[ "$3" == *"$2"* ]]; then pass=$((pass + 1)); else failed "$1 (expected to contain '$2', got: $3)"; fi
}
check_eq() {
  if [[ "$3" == "$2" ]]; then pass=$((pass + 1)); else failed "$1 (expected '$2', got '$3')"; fi
}
check_not() {
  if [[ "$3" != *"$2"* ]]; then pass=$((pass + 1)); else failed "$1 (should not contain '$2', got: $3)"; fi
}
lower() { printf '%s' "$1" | tr '[:upper:]' '[:lower:]'; }

for tool in python3 jq node; do
  if ! command -v "$tool" >/dev/null 2>&1; then
    echo "FAIL: $tool is not on PATH, so this suite cannot run."
    printf 'SUITE-RESULT passed=0 failed=1\n'
    exit 1
  fi
done

mkdir -p "$TMP/bin"
cat >"$TMP/bin/gh" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$GH_CALLS"
if [ "${1:-}" = "label" ] && [ "${2:-}" = "list" ]; then
  python3 -c 'import json, sys; print(json.dumps([{"name": l.rstrip("\n")} for l in open(sys.argv[1]) if l.strip()]))' "$GH_LABELS"
  exit 0
fi
if [ "${1:-}" = "label" ] && [ "${2:-}" = "create" ]; then
  printf '%s\n' "$3" >>"$GH_LABELS"
  exit 0
fi
if [ "${1:-}" = "issue" ] && [ "${2:-}" = "create" ]; then
  [ -z "${CREATE_WARNS:-}" ] || printf '%s\n' "$CREATE_WARNS" >&2
  [ -n "${CREATE_PRINTS_NOTHING:-}" ] || echo "https://github.com/acme/widgets/issues/77"
  exit "${CREATE_EXITS:-0}"
fi
for a in "$@"; do
  if [ "$a" = "-f" ]; then cat "$GH_CREATED"; exit 0; fi
done
cat "$GH_FIXTURE"
exit 0
STUB
chmod +x "$TMP/bin/gh"

printf '[]\n' >"$TMP/none.json"
printf '%s\n' '{ "number": 12, "title": "Onboarding revamp", "state": "open", "html_url": "https://github.com/acme/widgets/milestone/12" }' >"$TMP/created.json"
printf '{"repos": []}\n' >"$TMP/registry-none.json"
export GH_CREATED="$TMP/created.json"
export GH_FIXTURE="$TMP/none.json"
export GH_CALLS="$TMP/calls.log"
export GH_LABELS="$TMP/labels.txt"
export CHANGELOG_REGISTRY="$TMP/registry-none.json"
export GH_ALLOWANCE_STATE_DIR="$TMP/allowance"; mkdir -p "$GH_ALLOWANCE_STATE_DIR"
unset GHA_RUN GH_ALLOWANCE_FLOOR 2>/dev/null || true

. "$DIR/work-names-fixture.sh" || {
  echo "FAIL: $(basename "$0"): work-names-fixture.sh is missing beside this suite, so nothing here could answer the work name check's reads."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
wnf_setup "$TMP/wn"

run() {
  : >"$GH_CALLS"
  printf '%s\n' enhancement >"$GH_LABELS"
  wnf_forget_reads
  PATH="$WNF_BIN:$TMP/bin:$PATH" bash "$SCRIPT" acme/widgets "$1" 2>&1
}
write_calls() {
  awk '
    $1 == "label" && $2 == "list" { next }
    $1 != "api" { print; next }
    / (-X|--method|-f|-F|--field|--raw-field|--input)( |=|$)/ { print }
  ' "$GH_CALLS" 2>/dev/null
}
issues_filed() { grep -c '^issue create' "$GH_CALLS" 2>/dev/null; }
reads_of() { grep -c -- "$1" "$WNF_READS" 2>/dev/null; }

cat >"$TMP/clean.json" <<'JSON'
{
  "title": "Onboarding revamp",
  "description": "Rework the first run.\nFrom the planning panel.",
  "priority": "p2",
  "issues": [
    { "title": "Phase 1: empty states", "body": "Design the empty states.", "labels": ["enhancement", "tracker"] },
    { "title": "Phase 2: tour", "body": "Build the product tour.", "labels": ["enhancement"] },
    { "title": "Phase 3: telemetry", "body": "Instrument the funnel.\nCount each step once.", "labels": ["tracker"] }
  ]
}
JSON
plan_with() {
  jq "$2" "$TMP/clean.json" >"$TMP/$1.json"
  printf '%s\n' "$TMP/$1.json"
}

wnf_all_private; wnf_public acme/widgets; wnf_list_readable

out="$(run "$(plan_with title '.title = "Quasar onboarding"')")"; rc=$?
check_eq "R1 (#5230) no milestone, issue or label is created in a public repository by a plan whose title names a work repository" "13" "$rc"
check_eq "R1 (#5230) no write call of any kind was made, the plan's new label included" "" "$(write_calls)"
check "#5230 the refusal came after the repository's labels were read, so the empty write log is a measurement" "label list --repo acme/widgets" "$(cat "$GH_CALLS")"
check "#5230 the refusal has a heading of its own" "WORK-NAME-IN-PUBLIC-TEXT" "$out"
check "#5230 and says which part to reword, by its line" "the title, line 1" "$out"
check_not "#5230 and never repeats the name it found" "quasar" "$(lower "$out")"
check "#5230 and that nothing was created" "ABORTED: no issues were filed, and nothing was created" "$out"

out="$(run "$(plan_with body '.issues[2].body = "Instrument the funnel.\nSame events as initech-ledger emits."')")"; rc=$?
check_eq "R1 (#5230) nor by a plan whose third issue names one in its body" "13" "$rc"
check_eq "R1 (#5230) with no write call, though the title and the other issues name none" "" "$(write_calls)"
check "#5230 naming the issue, the part and the line" "issue 3's body, line 2" "$out"
check_not "#5230 without the name" "initech" "$(lower "$out")"

out="$(run "$(plan_with issue-title '.issues[0].title = "Phase 1: port the quasar states"')")"; rc=$?
check_eq "#5230 an issue's title is checked as its body is" "13" "$rc"
check "#5230 and named" "issue 1's title, line 1" "$out"
check_eq "#5230 with no write call" "" "$(write_calls)"

out="$(run "$(plan_with description '.description = "Rework the first run.\nPairs with globex-hq."')")"; rc=$?
check_eq "#5230 the milestone's description is checked" "13" "$rc"
check "#5230 and named with its line" "the description, line 2" "$out"
check_not "#5230 without the organization's name" "globex" "$(lower "$out")"
check_eq "#5230 with no write call" "" "$(write_calls)"

out="$(run "$(plan_with label '.issues[1].labels = ["enhancement", "quasar"]')")"; rc=$?
check_eq "R1 (#5230) nor is a label created whose name is a work repository's" "13" "$rc"
check_eq "R1 (#5230) no label is made, that one or the plan's other new one" "" "$(write_calls)"
check "#5230 the label is named by where the plan first uses it" "issue 2's label 2" "$out"
check_not "#5230 and never by its name" "quasar" "$(lower "$out")"

out="$(run "$(plan_with two '.title = "Quasar onboarding" | .issues[2].body = "Ask globex-hq first."')")"; rc=$?
check "#5230 every part that names one is listed, the title" "the title, line 1" "$out"
check "#5230 and the issue body" "issue 3's body, line 1" "$out"

out="$(DRY_RUN=1 run "$(plan_with dry '.title = "Quasar onboarding"')")"; rc=$?
check_eq "#5230 a dry run refuses the same plan, so its preview never promises what the real run refuses" "13" "$rc"
check_not "#5230 and previews no issue" "WOULD-CREATE-ISSUE" "$out"

out="$(run "$TMP/clean.json")"; rc=$?
check_eq "R1 still possible (#5230): a plan whose text names none is filed in full in a public repository" "0" "$rc"
check_eq "#5230 every issue of it" "3" "$(issues_filed)"
check "#5230 its new label" "CATEGORY-LABEL-CREATED tracker" "$out"
check "#5230 and its milestone" "MILESTONE-CREATED 12 Onboarding revamp" "$out"
check_eq "#5230 the repository's visibility was read once for the whole plan, though ensure-milestone.sh ran twice" "1" "$(reads_of '^repo view ')"
check_eq "#5230 and so was the work repository list" "1" "$(reads_of '^work repository list')"
check "#5230 the control for every empty write log above: this detector sees a filed plan's writes" "label create tracker" "$(write_calls)"

out="$(run "$(plan_with untitled '.issues += [{"title": "", "body": "Kept in quasar for now.", "labels": ["enhancement"]}]')")"; rc=$?
check_eq "#5230 an issue with no title is never filed, so its text refuses nothing" "0 3" "$rc $(issues_filed)"

out="$(WNF_VISIBILITY_UNREADABLE=1 run "$TMP/clean.json")"; rc=$?
check_eq "#5230 a visibility that cannot be read creates nothing, under a code of its own" "14" "$rc"
check_eq "#5230 with no write call" "" "$(write_calls)"
check "#5230 saying the check did not run" "WORK-NAME-CHECK-DID-NOT-RUN" "$out"
check_not "#5230 and never that a name was found" "WORK-NAME-IN-PUBLIC-TEXT" "$out"
check "#5230 and that nothing was created" "ABORTED: no issues were filed, and nothing was created" "$out"

wnf_list_unreadable
out="$(run "$TMP/clean.json")"; rc=$?
check_eq "#5230 a work repository list that cannot be read creates nothing" "14" "$rc"
check_eq "#5230 with no write call" "" "$(write_calls)"
check "#5230 saying the check did not run" "WORK-NAME-CHECK-DID-NOT-RUN" "$out"
wnf_list_readable

new_label_plan="$(plan_with new-label '.issues[1].labels = ["enhancement", "quasar"]')"
out="$(wnf_losing_texts loud 3 run "$new_label_plan")"; rc=$?
check_eq "#5230 a plan whose texts stopped reaching the check's file after the description is not read as checked" "14" "$rc"
check_eq "#5230 so no label is created under a name nothing judged, and nothing else is written" "" "$(write_calls)"
check_eq "#5230 the stand in for the disk failed the third write, and the helper stopped handing texts over there" "3" "$(wnf_texts_sent)"
check "#5230 saying the check did not run" "WORK-NAME-CHECK-DID-NOT-RUN" "$out"
check "#5230 and which part never reached it" "issue 1's title" "$out"
check_not "#5230 and never that a name was found" "WORK-NAME-IN-PUBLIC-TEXT" "$out"
check "#5230 and that nothing was created" "ABORTED: no issues were filed, and nothing was created" "$out"
out="$(wnf_losing_texts silent 3 run "$new_label_plan")"; rc=$?
check_eq "#5230 a file cut short after the description, with no write seen to fail, is not read as checked" "14" "$rc"
check_eq "#5230 and nothing is written" "" "$(write_calls)"
check "#5230 saying how many of the texts handed over were judged" "2 of the " "$out"
out="$(wnf_losing_texts loud 99 run "$TMP/clean.json")"; rc=$?
check_eq "#5230 with every write landing a clean plan is filed, so the 14 above is the lost text" "0 3" "$rc $(issues_filed)"

REAL_JQ="$(command -v jq)"
export REAL_JQ
mkdir -p "$TMP/jqbin"
cat >"$TMP/jqbin/jq" <<'STUB'
#!/usr/bin/env bash
for a in "$@"; do
  if [ "$a" = "${JQ_FAILS_ON:-}" ] && [ ! -e "$JQ_FAILED" ]; then
    : >"$JQ_FAILED"
    echo "jq: error: the stand in for jq was told to fail on this read" >&2
    exit 5
  fi
done
exec "$REAL_JQ" "$@"
STUB
chmod +x "$TMP/jqbin/jq"
export JQ_FAILED="$TMP/jq-failed"
body_plan="$(plan_with unread-body '.issues[2].body = "Ask globex-hq first."')"
rm -f "$JQ_FAILED"
out="$(JQ_FAILS_ON='.issues[2].body // ""' PATH="$TMP/jqbin:$PATH" run "$body_plan")"; rc=$?
check_eq "#5230 an issue body jq could not read for the check is not checked as an empty one" "14" "$rc"
check_eq "#5230 so the body is never filed by a later read that works" "" "$(write_calls)"
check_eq "#5230 the stand in for jq did fail one read" "yes" "$([[ -e "$JQ_FAILED" ]] && echo yes || echo no)"
check "#5230 saying which part could not be read" "issue 3's body" "$out"
check "#5230 and that the check did not run" "WORK-NAME-CHECK-DID-NOT-RUN" "$out"
rm -f "$JQ_FAILED"
out="$(JQ_FAILS_ON='a filter nothing asks for' PATH="$TMP/jqbin:$PATH" run "$TMP/clean.json")"; rc=$?
check_eq "#5230 through the same stand in with every read working, a clean plan is filed" "0 3" "$rc $(issues_filed)"

cut_title="Onboarding revamp of the first run for every newcomer quasarium"
check_eq "#5230 fixture: the label description's cut of this title ends on an invented work repository's name" "63 quasar" "${#cut_title} ${cut_title:54:6}"
out="$(ALLOW_ANY_MILESTONE_TITLE=1 run "$(plan_with cut-title ".title = \"$cut_title\"")")"; rc=$?
check_eq "#5230 a new label's description, the title cut at 60 characters, is checked as it will be written" "13" "$rc"
check_eq "#5230 and no label is created with it" "" "$(write_calls)"
check "#5230 the refusal says the cut is what names one" "the title's first 60 characters" "$out"
out="$(ALLOW_ANY_MILESTONE_TITLE=1 run "$(plan_with cut-title-no-label ".title = \"$cut_title\" | .issues[].labels = [\"enhancement\"]")")"; rc=$?
check_eq "#5230 the same title with no label to create is filed, so the refusal above is the cut and not the title" "0 3" "$rc $(issues_filed)"

GATE="$DIR/../../hooks/work_names_publish_gate.py"
gate() {
  PATH="$WNF_BIN:$TMP/bin:$PATH" python3 -B "$GATE" --plan-text "$1" 2>&1
}
out="$(printf 'the title\0Onboarding revamp\0' | gate acme/widgets)"; rc=$?
check_eq "#5230 the gate says in words that clean text was checked, so silence is never read as clean" "0 PLAN-TEXT-CLEAN 1" "$rc $out"
out="$(printf 'the title\0Onboarding revamp\0the description' | gate acme/widgets)"; rc=$?
check_eq "#5230 text handed over cut short is not judged, and is not called clean" "2" "$rc"
check_not "#5230 so it carries no word that it was checked" "PLAN-TEXT-" "$out"
wnf_forget_reads
out="$(printf 'the title\0Quasar onboarding\0' | gate widgets)"; rc=$?
check_eq "#5230 a repository not written as owner/name is not judged as somebody else's" "2" "$rc"
check_eq "#5230 and its visibility is never asked under a guessed owner" "0" "$(reads_of '^repo view ')"

wnf_all_private
out="$(run "$(plan_with private '.title = "Quasar onboarding" | .issues[2].body = "Ask globex-hq first."')")"; rc=$?
check_eq "#5230 a private repository's plan is not refused, whatever it names" "0 3" "$rc $(issues_filed)"
check_eq "#5230 its visibility was asked" "1" "$(reads_of '^repo view acme/widgets')"
check_eq "#5230 and the work repository list was never read" "0" "$(reads_of '^work repository list')"

run_apart() {
  : >"$GH_CALLS"
  printf '%s\n' enhancement tracker >"$GH_LABELS"
  wnf_forget_reads
  PATH="$WNF_BIN:$TMP/bin:$PATH" bash "$SCRIPT" acme/widgets "$TMP/clean.json" >"$TMP/said-out" 2>"$TMP/said-err"
  rc=$?
  said_out="$(cat "$TMP/said-out")"
  said_err="$(cat "$TMP/said-err")"
  issue_lines="$(printf '%s\n' "$said_out" | grep '^ISSUE ')"
}
address="https://github.com/acme/widgets/issues/77"
three_addresses="ISSUE $address"$'\n'"ISSUE $address"$'\n'"ISSUE $address"
guard_says="the work names guard refused this call: the body names a work repository."$'\n'"The project list was left unread: it is not valid JSON."

CREATE_WARNS="$guard_says" CREATE_PRINTS_NOTHING=1 CREATE_EXITS=1 run_apart
check_eq "#5063 a create the guard refuses exits non-zero" "7" "$rc"
check "#5063 and the guard's own words are the reason, every line of them" "ISSUE-FAILED title=Phase 1: empty states: $guard_says" "$said_err"
check_eq "#5063 and no address is reported" "" "$issue_lines"

CREATE_WARNS="$guard_says" CREATE_EXITS=1 run_apart
check "#5063 a create that failed after printing an address still gives the guard's words as the reason" "ISSUE-FAILED title=Phase 1: empty states: $guard_says" "$said_err"
check "#5063 and says what else gh printed, since that issue may exist" "gh also printed: $address" "$said_err"
check_eq "#5063 and does not report it as filed" "" "$issue_lines"

CREATE_PRINTS_NOTHING=1 CREATE_EXITS=4 run_apart
check "#5063 a create that failed saying nothing is said as that, with its exit code" "ISSUE-FAILED title=Phase 1: empty states: no reason was given (exit 4)" "$said_err"

CREATE_WARNS="a newer gh is available" run_apart
check_eq "#5063 a create that works while gh warns exits 0, every issue sent" "0 3" "$rc $(issues_filed)"
check_eq "#5063 and each address is reported alone, with no warning in it" "$three_addresses" "$issue_lines"
check "#5063 and the warning is still said, under the issue it came with" "ISSUE-NOTE title=Phase 1: empty states: a newer gh is available" "$said_err"

run_apart
check_eq "#5063 a create that works and warns of nothing reports the same addresses" "0 $three_addresses" "$rc $issue_lines"
check_not "#5063 and gives no note" "ISSUE-NOTE" "$said_err"

echo
echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[[ "$fail" -eq 0 ]]
