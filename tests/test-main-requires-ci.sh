#!/usr/bin/env bash
# Tests for tools/main-requires-ci.sh, which creates, updates, turns off and reads back the GitHub
# ruleset that makes main require the tests workflow's verdict (claude-config#4485).
#
# Run: bash tests/test-main-requires-ci.sh
#
# Nothing here reaches GitHub. A stand in gh keeps the repository's rulesets in a file, records
# every call with the body it was sent, and answers as GitHub's REST API does for the calls the
# tool makes. The suite holds: a call that names no action, or no choice about the bypass list,
# writes nothing; show only reads; apply creates the ruleset once and updates that one ever after,
# so running it twice leaves one ruleset; what it sends names main, the commit status the tests
# workflow's fan in posts and the app that posts it; it reads back what is live and fails when
# that is not what it sent; it reads the rules in force again when that listing trails the write,
# and fails only when the rule never appears there; it refuses before writing when GitHub Actions
# has posted no such status on main's newest commit, when two rulesets carry its name, or when
# GitHub cannot be read; off turns the rule off and keeps the ruleset, and fails when the rule
# goes on being listed as in force; and the status the tool requires is the one the fan in of the
# tests workflow posts, under a name no job of that workflow carries, on a workflow that runs on
# every pull request.
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../payload/hooks/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TOOL="$ROOT/tools/main-requires-ci.sh"
WORK="$(mktemp -d)"
WORK="$(cd "$WORK" && pwd -P)"
trap 'rm -rf "$WORK"' EXIT
pass=0; fail=0
ok() { pass=$((pass + 1)); }
no() { fail=$((fail + 1)); echo "FAIL: $1"; }
holds() { case "$1" in *"$2"*) return 0 ;; esac; return 1; }

for tool in jq; do
  command -v "$tool" >/dev/null 2>&1 || { echo "FAIL: $tool is not on PATH, so this suite cannot run."; printf 'SUITE-RESULT passed=0 failed=1\n'; exit 1; }
done

# The stand in gh. STORE is a JSON array of rulesets. Every call is a line in CALLS, and a body
# sent on standard input is kept beside it, numbered.
mkdir -p "$WORK/bin" "$WORK/bodies"
STORE="$WORK/rulesets.json"; CALLS="$WORK/calls"
cat > "$WORK/bin/gh" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "$CALLS"
[ -z "\${FAKE_FAIL:-}" ] || { echo "HTTP 502: Bad Gateway (stand in)" >&2; exit 1; }
[ "\$1" = api ] || { echo "the stand in gh answers only gh api" >&2; exit 1; }
shift
method=GET; path=""; body=""
while [ "\$#" -gt 0 ]; do
  case "\$1" in
    -X|--method) method="\$2"; shift 2 ;;
    --input) body="\$(cat)"; shift 2 ;;
    --paginate|--slurp) shift ;;
    -H) shift 2 ;;
    *) path="\$1"; shift ;;
  esac
done
n="\$(grep -c . "$CALLS")"
[ -z "\$body" ] || printf '%s' "\$body" > "$WORK/bodies/\$n.json"
live() { jq -c --arg can "\${FAKE_CAN_BYPASS:-never}" '. + {current_user_can_bypass: \$can}'; }
case "\$method \$path" in
  "GET repos/acme/widget/rulesets"|"GET repos/acme/widget/rulesets?"*)
    jq -c '[.[] | {id, name, target, enforcement}]' "$STORE" ;;
  "POST repos/acme/widget/rulesets")
    id="\$(jq '([.[].id] | max // 100) + 1' "$STORE")"
    new="\$(printf '%s' "\$body" | jq -c --argjson id "\$id" '. + {id: \$id}')" || { echo "HTTP 422: the body is not JSON (stand in)" >&2; exit 1; }
    [ -z "\${FAKE_DROP_RULE:-}" ] || new="\$(printf '%s' "\$new" | jq -c '.rules = []')"
    jq -c --argjson new "\$new" '. + [\$new]' "$STORE" > "$STORE.tmp" && mv "$STORE.tmp" "$STORE"
    printf '%s' "\$new" | live ;;
  "PUT repos/acme/widget/rulesets/"*)
    id="\${path##*/}"
    patch="\$(printf '%s' "\$body" | jq -c .)" || { echo "HTTP 422: the body is not JSON (stand in)" >&2; exit 1; }
    [ -z "\${FAKE_DROP_RULE:-}" ] || patch="\$(printf '%s' "\$patch" | jq -c '.rules = []')"
    jq -c --argjson id "\$id" --argjson patch "\$patch" 'map(if .id == \$id then . + \$patch else . end)' "$STORE" > "$STORE.tmp" && mv "$STORE.tmp" "$STORE"
    jq -c --argjson id "\$id" '.[] | select(.id == \$id)' "$STORE" | live ;;
  "GET repos/acme/widget/rulesets/"*)
    id="\${path##*/}"
    jq -e -c --argjson id "\$id" '.[] | select(.id == \$id)' "$STORE" | live || { echo "HTTP 404: Not Found (stand in)" >&2; exit 1; } ;;
  "GET repos/acme/widget/rules/branches/main"*)
    # FAKE_INFORCE_LAG: the listing trails a write, and answers with no rule that many times first.
    printf 'read\n' >> "$WORK/inforce-reads"
    if [ "\$(grep -c . "$WORK/inforce-reads")" -le "\${FAKE_INFORCE_LAG:-0}" ]; then printf '[]\n'
    # FAKE_INFORCE_STALE: the listing trails a ruleset being turned off, and still lists its rule
    # that many times first.
    elif [ "\$(grep -c . "$WORK/inforce-reads")" -le "\${FAKE_INFORCE_STALE:-0}" ]; then jq -c '[.[] | .id as \$id | .rules[] | . + {ruleset_id: \$id, ruleset_source_type: "Repository"}]' "$STORE"
    else jq -c '[.[] | select(.enforcement == "active") | .id as \$id | .rules[] | . + {ruleset_id: \$id, ruleset_source_type: "Repository"}]' "$STORE"; fi ;;
  "GET repos/acme/widget/commits/main/statuses"*)
    # Newest first, as GitHub lists a commit's statuses. FAKE_NO_STATUS: the commit carries only
    # another status. FAKE_STATUS_BY: who posted the newest status of the name the tool requires.
    if [ -n "\${FAKE_NO_STATUS:-}" ]; then printf '%s\n' '[{"context":"deploy/preview","state":"success","creator":{"login":"github-actions[bot]"}}]'
    else jq -c -n --arg by "\${FAKE_STATUS_BY:-github-actions[bot]}" '[{context:"tested",state:"failure",creator:{login:\$by}},{context:"deploy/preview",state:"success",creator:{login:"someone"}},{context:"tested",state:"success",creator:{login:"github-actions[bot]"}}]'; fi ;;
  "GET repos/acme/widget/branches/main")
    printf '%s\n' '{"name":"main","protected":false,"protection":{"enabled":false}}' ;;
  *) echo "HTTP 404: the stand in gh has no answer for \$method \$path" >&2; exit 1 ;;
esac
EOF
chmod +x "$WORK/bin/gh"
# A sleep that records what it was asked for and returns at once, so no row waits for real.
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$1" >> "%s/slept"\n' "$WORK" > "$WORK/bin/sleep"
chmod +x "$WORK/bin/sleep"

reset() { printf '[]\n' > "$STORE"; : > "$CALLS"; rm -f "$WORK/bodies"/* "$WORK/inforce-reads" "$WORK/slept"; }
tool() {  # the tool's arguments ; sets out and rc
  out="$(PATH="$WORK/bin:$PATH" bash "$TOOL" "$@" 2>&1)"; rc=$?
}
writes() { grep -c -E -e '(-X|--method) (POST|PUT|PATCH|DELETE)' "$CALLS" 2>/dev/null; }
posts() { grep -c -E -e '(-X|--method) POST' "$CALLS" 2>/dev/null; }
puts() { grep -c -E -e '(-X|--method) PUT' "$CALLS" 2>/dev/null; }
last_body() { printf '%s/%s\n' "$WORK/bodies" "$(ls "$WORK/bodies" 2>/dev/null | sort -n | tail -1)"; }
stored() { jq -c "$1" "$STORE" 2>/dev/null; }

echo "main-requires-ci: a call that chooses nothing writes nothing (#4485)"
reset
tool
if [ "$rc" -eq 2 ] && [ ! -s "$CALLS" ] && holds "$out" "apply"; then ok; else no "no arguments: expected the usage, exit 2 and no call to GitHub: rc=$rc calls=[$(cat "$CALLS")] $out"; fi
# The usage is the tool's own header, printed by line number, so a header that grows has to move
# the range with it: its first and last lines are both read here.
if holds "$out" "main-requires-ci.sh: the GitHub ruleset" && holds "$out" "Exit codes:" && [ "$(tail -1 <<<"$out")" = "# guess about)." ]; then ok
else no "the usage does not run from the header's first line to its last (the exit codes), so part of it is cut off or code is printed after it: last line [$(tail -1 <<<"$out")]"; fi
tool apply --bypass none
if [ "$rc" -eq 2 ] && [ "$(writes)" -eq 0 ] && holds "$out" "--repo"; then ok; else no "apply with no --repo: expected exit 2 and no write: rc=$rc $out"; fi
reset
tool apply --repo acme/widget
if [ "$rc" -eq 2 ] && [ "$(writes)" -eq 0 ] && holds "$out" "--bypass"; then ok; else no "apply with no --bypass: expected exit 2, no write and the choice named: rc=$rc $out"; fi
reset
tool apply --repo acme/widget --bypass everyone
if [ "$rc" -eq 2 ] && [ "$(writes)" -eq 0 ]; then ok; else no "apply with a bypass choice that is neither none nor admin: expected exit 2 and no write: rc=$rc $out"; fi
reset
tool remove --repo acme/widget
if [ "$rc" -eq 2 ] && [ ! -s "$CALLS" ]; then ok; else no "an action the tool does not have: expected exit 2 and no call: rc=$rc $out"; fi

echo "main-requires-ci: show only reads (#4485)"
reset
tool show --repo acme/widget
if [ "$rc" -eq 0 ] && [ "$(writes)" -eq 0 ] && [ -s "$CALLS" ]; then ok; else no "show with no ruleset: expected exit 0, reads and no write: rc=$rc calls=[$(cat "$CALLS")] $out"; fi
if holds "$out" "no rule" && holds "$out" "main"; then ok; else no "show with no ruleset does not say no rule is in force on main: $out"; fi
reset
FAKE_FAIL=1 tool show --repo acme/widget
if [ "$rc" -ne 0 ] && holds "$out" "502" && ! holds "$out" "no rule is in force"; then ok; else no "show with GitHub unreadable: expected a failure that says so, never that no rule is in force: rc=$rc $out"; fi

echo "main-requires-ci: apply creates the ruleset once and updates it after (#4485)"
reset
tool apply --repo acme/widget --bypass none
if [ "$rc" -eq 0 ] && [ "$(posts)" -eq 1 ] && [ "$(puts)" -eq 0 ]; then ok; else no "first apply: expected exit 0 and one create: rc=$rc posts=$(posts) puts=$(puts) $out"; fi
body="$(cat "$(last_body)" 2>/dev/null)"
sent() { printf '%s' "$body" | jq -r "$1" 2>/dev/null; }
if [ "$(sent '.target')" = branch ] && [ "$(sent '.enforcement')" = active ] && [ "$(sent '.conditions.ref_name.include | join(",")')" = "refs/heads/main" ] && [ "$(sent '.conditions.ref_name.exclude | length')" = 0 ]; then ok
else no "the ruleset sent is not an active branch ruleset on refs/heads/main alone: $body"; fi
if [ "$(sent '.rules | length')" = 1 ] && [ "$(sent '.rules[0].type')" = required_status_checks ] \
   && [ "$(sent '.rules[0].parameters.required_status_checks | map(.context + ":" + (.integration_id | tostring)) | join(",")')" = "tested:15368" ]; then ok
else no "the ruleset sent does not require exactly the status tested from GitHub Actions (app 15368): $body"; fi
if [ "$(sent '.rules[0].parameters.strict_required_status_checks_policy')" = false ]; then ok; else no "the ruleset sent asks GitHub to hold branches up to date, which nobody chose: $body"; fi
if [ "$(sent '.bypass_actors | length')" = 0 ]; then ok; else no "--bypass none sent a bypass list that is not empty: $body"; fi
if holds "$out" "requires: tested from app 15368" && holds "$out" "active" && holds "$out" "nobody"; then ok; else no "apply does not print the live ruleset it read back (the status, its enforcement, who may bypass): $out"; fi
if grep -q -e "commits/main/statuses" "$CALLS" && ! grep -q -e "check-runs" "$CALLS"; then ok; else no "apply did not read the statuses on main's newest commit, or still read its check runs, which a skipped job passes: $(cat "$CALLS")"; fi
name="$(sent '.name')"
# The control for the row above: the stand in keeps a read of a commit's check runs like any other
# call, so that row would have seen one.
PATH="$WORK/bin:$PATH" gh api "repos/acme/widget/commits/main/check-runs" > /dev/null 2>&1
if grep -q -e "check-runs" "$CALLS"; then ok; else no "control: the stand in gh did not keep a read of the check runs, so the row above could not have seen one: $(cat "$CALLS")"; fi

: > "$CALLS"
tool apply --repo acme/widget --bypass none
if [ "$rc" -eq 0 ] && [ "$(posts)" -eq 0 ] && [ "$(puts)" -eq 1 ] && [ "$(stored 'length')" = 1 ]; then ok
else no "second apply: expected exit 0, an update of the one ruleset and no second create: rc=$rc posts=$(posts) puts=$(puts) rulesets=$(stored 'length') $out"; fi
if grep -q -e "rulesets/101" "$CALLS"; then ok; else no "the second apply did not update the ruleset the first made (101): $(cat "$CALLS")"; fi

: > "$CALLS"
FAKE_CAN_BYPASS=always tool apply --repo acme/widget --bypass admin
body="$(cat "$(last_body)" 2>/dev/null)"
if [ "$rc" -eq 0 ] && [ "$(posts)" -eq 0 ] && [ "$(sent '.bypass_actors | map(.actor_type + ":" + (.actor_id | tostring) + ":" + .bypass_mode) | join(",")')" = "RepositoryRole:5:always" ]; then ok
else no "--bypass admin did not update the ruleset with the repository admin role alone on the bypass list: rc=$rc $body $out"; fi
if holds "$out" "repository admin" && holds "$out" "always"; then ok; else no "apply --bypass admin does not say who may bypass, read back: $out"; fi
if [ "$(stored '.[0].name')" = "\"$name\"" ] && [ "$(stored 'length')" = 1 ]; then ok; else no "the ruleset's name changed between applies, or there is more than one: $(stored '.')"; fi

echo "main-requires-ci: apply fails when what is live is not what it sent (#4485)"
reset
FAKE_DROP_RULE=1 tool apply --repo acme/widget --bypass none
if [ "$rc" -eq 1 ] && holds "$out" "read back"; then ok; else no "a ruleset GitHub kept without its rule: expected exit 1 naming the read back: rc=$rc $out"; fi

echo "main-requires-ci: the rules in force may trail the write, so apply reads them again (#4485)"
reset
FAKE_INFORCE_LAG=2 tool apply --repo acme/widget --bypass none
if [ "$rc" -eq 0 ] && holds "$out" "Created the ruleset"; then ok; else no "the listing of rules in force trailed the write by two reads: expected apply to read again and exit 0: rc=$rc $out"; fi
if [ "$(tr '\n' ' ' < "$WORK/slept" 2>/dev/null)" = "3 3 " ]; then ok; else no "apply did not wait 3 seconds before each of its two reads again: [$(tr '\n' ' ' < "$WORK/slept" 2>/dev/null)]"; fi
if holds "$out" "reading again"; then ok; else no "apply did not say it was reading the rules in force again: $out"; fi
reset
FAKE_INFORCE_LAG=99 tool apply --repo acme/widget --bypass none
if [ "$rc" -eq 1 ] && holds "$out" "after 5 reads" && holds "$out" "reads back as sent"; then ok; else no "a rule that never comes into force: expected exit 1 after 5 reads, saying the ruleset itself reads back as sent: rc=$rc $out"; fi
reset
tool apply --repo acme/widget --bypass none
if [ "$rc" -eq 0 ] && [ ! -e "$WORK/slept" ]; then ok; else no "control: with the rule in force on the first read apply waited, or failed: rc=$rc [$(cat "$WORK/slept" 2>/dev/null)]"; fi

echo "main-requires-ci: apply refuses before it writes (#4485)"
reset
FAKE_NO_STATUS=1 tool apply --repo acme/widget --bypass none
if [ "$rc" -eq 2 ] && [ "$(writes)" -eq 0 ] && holds "$out" "tested" && holds "$out" "holds every pull request"; then ok; else no "no status of the name on main's newest commit: expected exit 2, no write and the reason: rc=$rc writes=$(writes) $out"; fi
reset
FAKE_STATUS_BY=octocat tool apply --repo acme/widget --bypass none
if [ "$rc" -eq 2 ] && [ "$(writes)" -eq 0 ] && holds "$out" "octocat"; then ok; else no "the newest status of the name was posted by an account and not by GitHub Actions, which the rule would never accept: expected exit 2, no write and who posted it: rc=$rc writes=$(writes) $out"; fi
reset
tool apply --repo acme/widget --bypass none
if [ "$rc" -eq 0 ] && [ "$(posts)" -eq 1 ]; then ok; else no "control: a status of the name whose newest posting is a failure from GitHub Actions has reported, so apply goes ahead: rc=$rc $out"; fi
reset
printf '%s\n' "[{\"id\":7,\"name\":\"$name\",\"target\":\"branch\",\"enforcement\":\"active\",\"rules\":[]},{\"id\":8,\"name\":\"$name\",\"target\":\"branch\",\"enforcement\":\"disabled\",\"rules\":[]}]" > "$STORE"
tool apply --repo acme/widget --bypass none
if [ "$rc" -eq 2 ] && [ "$(writes)" -eq 0 ] && holds "$out" "7" && holds "$out" "8"; then ok; else no "two rulesets carry the name: expected exit 2, no write and both ids named: rc=$rc $out"; fi
reset
FAKE_FAIL=1 tool apply --repo acme/widget --bypass none
if [ "$rc" -ne 0 ] && [ "$(writes)" -eq 0 ] && holds "$out" "502"; then ok; else no "GitHub unreadable: expected a failure and no write: rc=$rc $out"; fi

echo "main-requires-ci: off turns the rule off and keeps the ruleset (#4485)"
reset
tool apply --repo acme/widget --bypass admin
: > "$CALLS"
tool off --repo acme/widget
if [ "$rc" -eq 0 ] && [ "$(puts)" -eq 1 ] && [ "$(posts)" -eq 0 ] && ! grep -q -e "DELETE" "$CALLS"; then ok; else no "off: expected exit 0 and one update, no delete: rc=$rc calls=[$(cat "$CALLS")] $out"; fi
if [ "$(stored '.[0].enforcement')" = '"disabled"' ] && [ "$(stored '.[0].rules | length')" = 1 ] && [ "$(stored '.[0].bypass_actors | length')" = 1 ]; then ok
else no "off did not leave the ruleset in place, disabled, with its rule and bypass list: $(stored '.')"; fi
if holds "$out" "disabled" && holds "$out" "no rule"; then ok; else no "off does not say the ruleset is disabled and that no rule is in force on main: $out"; fi
: > "$CALLS"
tool apply --repo acme/widget --bypass admin
if [ "$rc" -eq 0 ] && [ "$(stored '.[0].enforcement')" = '"active"' ] && [ "$(stored 'length')" = 1 ]; then ok; else no "apply after off did not turn the same ruleset back on: rc=$rc $(stored '.')"; fi
reset
tool off --repo acme/widget
if [ "$rc" -eq 0 ] && [ "$(writes)" -eq 0 ] && holds "$out" "nothing to turn off"; then ok; else no "off with no ruleset: expected exit 0, no write and that said: rc=$rc $out"; fi

echo "main-requires-ci: the rules in force may trail the write, so off reads them again (#4485)"
reset
tool apply --repo acme/widget --bypass admin
rm -f "$WORK/inforce-reads" "$WORK/slept"
FAKE_INFORCE_STALE=2 tool off --repo acme/widget
if [ "$rc" -eq 0 ] && holds "$out" "reading again" && holds "$out" "no rule"; then ok; else no "the listing still held the rule for two reads after off: expected off to read again, exit 0 and then show no rule in force: rc=$rc $out"; fi
if [ "$(tr '\n' ' ' < "$WORK/slept" 2>/dev/null)" = "3 3 " ]; then ok; else no "off did not wait 3 seconds before each of its two reads again: [$(tr '\n' ' ' < "$WORK/slept" 2>/dev/null)]"; fi
reset
tool apply --repo acme/widget --bypass admin
rm -f "$WORK/inforce-reads" "$WORK/slept"
FAKE_INFORCE_STALE=99 tool off --repo acme/widget
if [ "$rc" -eq 1 ] && holds "$out" "after 5 reads" && holds "$out" "reads back as disabled" && [ "$(stored '.[0].enforcement')" = '"disabled"' ]; then ok; else no "a rule GitHub goes on listing after off: expected exit 1 after 5 reads, saying the ruleset itself reads back as disabled: rc=$rc $out"; fi
reset
tool apply --repo acme/widget --bypass admin
rm -f "$WORK/inforce-reads" "$WORK/slept"
tool off --repo acme/widget
if [ "$rc" -eq 0 ] && [ ! -e "$WORK/slept" ]; then ok; else no "control: with the rule gone on the first read off waited, or failed: rc=$rc [$(cat "$WORK/slept" 2>/dev/null)]"; fi

echo "main-requires-ci: the status it requires is the one the tests workflow's fan in posts (#5018)"
WORKFLOW="$ROOT/.github/workflows/tests.yml"
check="$(sed -n 's/^CHECK=//p' "$TOOL" 2>/dev/null | tr -d "\"'")"
if [ -n "$check" ]; then ok; else no "the tool does not set CHECK plainly, so the status it requires could not be read"; fi
code="$(sed 's/[[:space:]]#.*$//; s/^#.*$//' "$WORKFLOW" 2>/dev/null)"
job="$(awk '$0 == "  suite:" { on = 1; next } on && /^  [A-Za-z0-9_-]+:$/ { on = 0 } on { print }' <<<"$code")"
if holds "$job" "needs: [deal, parts]" && holds "$job" 'if: ${{ always() && '; then ok
else no "the job suite in .github/workflows/tests.yml is not the fan in (it does not need the deal and the parts, or does not run whatever they did), so a status it posts would not speak for the suites: [${job:0:200}]"; fi
# The name the fan in posts under, read from the one step of the whole file that sets one.
posted_as="$(sed -n 's/^[[:space:]]*CONTEXT:[[:space:]]*//p' <<<"$code" | sed 's/[[:space:]]*$//')"
in_fanin="$(sed -n 's/^[[:space:]]*CONTEXT:[[:space:]]*//p' <<<"$job" | sed 's/[[:space:]]*$//')"
if [ -n "$check" ] && [ "$posted_as" = "$check" ] && [ "$in_fanin" = "$check" ]; then ok
else no "the status the tool requires ($check) is not the one name the tests workflow posts a status under, from its fan in (the file posts under [$posted_as], the fan in under [$in_fanin]), so main would require a status nothing posts and hold every pull request"; fi
# It is the fan in's last step: a step after it that failed would leave a pass standing on a head
# whose fan in is red.
last_step="$(grep -n -E '^      - ' <<<"$job" | tail -1 | cut -d: -f1)"
ctx_line="$(grep -n -E '^[[:space:]]*CONTEXT:' <<<"$job" | tail -1 | cut -d: -f1)"
if [ -n "$last_step" ] && [ -n "$ctx_line" ] && [ "$ctx_line" -gt "$last_step" ]; then ok
else no "the step that posts the status is not the fan in's last, so a step after it could fail and leave a passing status on a head whose fan in is red"; fi
# A job GitHub skips reports as passing under the job's own name. The status must share a name with
# no job, or the skipped job of a draft would satisfy the rule the status exists to hold.
names="$(awk '/^jobs:[[:space:]]*$/ { on = 1; next } on && /^[^[:space:]]/ { on = 0 } on && /^  [A-Za-z0-9_-]+:[[:space:]]*$/ { sub(/^  /, ""); sub(/:.*/, ""); print } on && /^    name:/ { sub(/^    name:[[:space:]]*/, ""); print }' <<<"$code")"
if [ "$(grep -c . <<<"$names")" -ge 3 ] && ! grep -q -i -x -F -e "$check" <<<"$names"; then ok
else no "a job of the tests workflow is named $check, as the status is (or its jobs could not be read), so a job a draft skipped would pass main's rule: [$(tr '\n' ' ' <<<"$names")]"; fi
if grep -q -x -F -e suite <<<"$names" && [ "$check" != suite ]; then ok
else no "control: the reading of job names did not find the fan in job suite, or the tool still requires the check of that name, which a skipped job passes"; fi
triggers_of() { awk '/^on:/ { on = 1 } /^concurrency:/ { on = 0 } on' "$1" 2>/dev/null; }
filters_paths() { grep -q -E '^ +paths(-ignore)?:' <<<"$(triggers_of "$1")"; }
printf 'name: filtered\non:\n  pull_request:\n    paths:\n      - "app/**"\njobs: {}\n' > "$WORK/filtered.yml"
if filters_paths "$WORK/filtered.yml"; then ok; else no "control: a workflow that runs only for some paths was not read as filtered, so the row below would pass on any workflow"; fi
if grep -q -E '^  pull_request:$' <<<"$(triggers_of "$WORKFLOW")" && ! filters_paths "$WORKFLOW"; then ok
else no "the tests workflow no longer runs on every pull request with no path filter, so a required check from it could never report on some pull requests"; fi

printf 'SUITE-RESULT passed=%d failed=%d\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
