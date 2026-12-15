#!/usr/bin/env bash
# Tests for goal-draft.sh, the script that turns a session's items into one /goal line.
#
# A stand in gh answers from fixture files and a stand in pbcopy writes what it was given to a file,
# so nothing here reads GitHub or touches the clipboard. GOAL_DRAFT_SCRIPT points the suite at
# another copy, which is how a broken copy is shown to fail.
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../../hooks/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPT="${GOAL_DRAFT_SCRIPT:-$DIR/goal-draft.sh}"

pass=0
fail=0
check() { # check <description> <result>   ("ok" passes, anything else is the failure text)
  if [[ "$2" == "ok" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 ($2)"; fi
}

T="$(mktemp -d "${TMPDIR:-/tmp}/goal-draft-test.XXXXXX")"
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/bin" "$T/gh"

# The stand in gh answers `gh api <path> --jq <filter>` by running the script's own filter through jq
# over the JSON in $T/gh/<path with / as _>, writes GH_NOISE to stderr first when it is set (as gh
# does with GH_DEBUG), logs the allowance ALLOWANCE names under GH_DEBUG=api as gh does (the helper
# reads it from there), and fails like gh does (exit 1, a message on stderr) for a path with no fixture.
cat > "$T/bin/gh" <<'EOF'
#!/usr/bin/env bash
[[ "$1" == "api" && "$3" == "--jq" ]] || { echo "stand in gh: only api <path> --jq <filter> is answered" >&2; exit 2; }
[[ -n "${GH_NOISE:-}" ]] && printf '%s\n' "$GH_NOISE" >&2
. "$GHA_FAKE_LOG_LIB" && gha_fake_log
f="$GH_FIXTURES/$(printf '%s' "$2" | tr '/' '_')"
[[ -f "$f" ]] || { echo "gh: Not Found (HTTP 404)" >&2; exit 1; }
jq -r "$4" "$f"
EOF
cat > "$T/bin/pbcopy" <<'EOF'
#!/usr/bin/env bash
[[ -n "${CLIP_FAILS:-}" ]] && { cat > /dev/null; echo "pbcopy: no pasteboard" >&2; exit 1; }
cat > "$CLIP_FILE"
EOF
chmod +x "$T/bin/gh" "$T/bin/pbcopy"
export GHA_FAKE_LOG_LIB="$DIR/../../hooks/gh-allowance-fixtures/fake-log.sh"
export GH_ALLOWANCE_STATE_DIR="$T/allowance"; mkdir -p "$GH_ALLOWANCE_STATE_DIR"
unset GHA_RUN GHA_FAKE_ALLOWANCE GH_ALLOWANCE_FLOOR GH_ALLOWANCE_WAIT 2>/dev/null || true

# fixture <owner/repo> issues|milestones <number> <json>   what GitHub's API answers for it
fixture() { local f="$T/gh/repos_$(printf '%s' "$1" | tr '/' '_')_$2_$3"; printf '%s\n' "$4" > "$f"; }

fixture o/app issues 12 '{"state":"open"}'
fixture o/app issues 13 '{"state":"closed"}'
fixture o/app issues 14 '{"state":"closed","pull_request":{"merged_at":"2026-12-14T10:00:00Z"}}'
fixture o/app issues 15 '{"state":"open","pull_request":{"merged_at":null}}'
fixture o/web issues 7 '{"state":"open"}'
fixture o/app issues 16 '{"state":"locked"}'
fixture o/app milestones 4 '{"state":"open","title":"Live call cover"}'
fixture o/app milestones 5 '{"state":"closed","title":"Old work"}'

run() { # run <stdin text>   prints the script's stdout, then its exit code on the last line
  rm -f "$T/clip"
  printf '%s' "$1" | PATH="$T/bin:$PATH" GH_FIXTURES="$T/gh" CLIP_FILE="$T/clip" GH_NOISE="${NOISE:-}" CLIP_FAILS="${CLIP_FAILS:-}" GHA_FAKE_ALLOWANCE="${ALLOWANCE:-}" bash "$SCRIPT" 2>"$T/err"
  echo "exit=$?"
}

check "the script is there to run" "$([ -f "$SCRIPT" ] && echo ok || echo "no $SCRIPT")"

# One milestone and nothing else is the short form.
out="$(run $'milestone\to/app\t4\n')"
want='/goal complete and close milestone 4 (Live call cover) in o/app; any issue that needs me stops with one line in handoff.md saying what it waits on.'
check "one milestone alone is written as complete and close it" "$([[ "$out" == "$want"$'\nexit=0' ]] && echo ok || echo "got: $out")"
check "the line copied is the line printed" "$([[ "$(cat "$T/clip" 2>/dev/null)" == "$want" ]] && echo ok || echo "clipboard: $(cat "$T/clip" 2>/dev/null)")"

# A mixed board names each open item by repo and number, grouped by repo in first seen order.
out="$(run $'item\to/app\t12\tedge error retry\nitem\to/web\t7\tbudget warning\tPR left open for me\nitem\to/app\t15\trebooking check\n')"
want='/goal Finish o/app #12 (edge error retry), #15 (rebooking check); o/web #7 (budget warning: PR left open for me). Each is merged and confirmed live unless it says otherwise, or stops with one line in handoff.md saying what it waits on.'
check "a mixed board names each item and the shared finish rule" "$([[ "$out" == "$want"$'\nexit=0' ]] && echo ok || echo "got: $out")"

# Finished items are dropped and said on stderr: a closed issue, a merged pull request, a closed milestone.
out="$(run $'item\to/app\t12\tkept\nitem\to/app\t13\tclosed issue\nitem\to/app\t14\tmerged pr\nmilestone\to/app\t5\n')"
check "a closed issue, a merged pull request and a closed milestone are left out" \
  "$([[ "$out" == *"#12 (kept)"* && "$out" != *"closed issue"* && "$out" != *"merged pr"* && "$out" != *"milestone 5"* ]] && echo ok || echo "got: $out")"
check "each item left out is named with why" \
  "$(grep -q 'o/app#13.*closed' "$T/err" && grep -q 'o/app#14.*merged' "$T/err" && grep -q 'milestone 5.*closed' "$T/err" && echo ok || echo "stderr: $(cat "$T/err")")"

# Approvals the plan needs go in, in Dan's words.
out="$(run $'item\to/app\t12\tmigration\napprove\tapplying migration 0346 to production with supabase db push\n')"
check "an approval is written into the goal in the first person" \
  "$([[ "$out" == *" I approve applying migration 0346 to production with supabase db push."$'\nexit=0' ]] && echo ok || echo "got: $out")"

# A task with no issue passes through as written.
out="$(run $'task\tdeploy the engine import alerts and send the test alert\n')"
want='/goal Finish deploy the engine import alerts and send the test alert. Each is merged and confirmed live unless it says otherwise, or stops with one line in handoff.md saying what it waits on.'
check "a task with no issue is kept as written" "$([[ "$out" == "$want"$'\nexit=0' ]] && echo ok || echo "got: $out")"

# An approval after a milestone alone starts its own sentence.
out="$(run $'milestone\to/app\t4\napprove\tapplying migration 0346 to production\n')"
check "an approval after a milestone alone starts its own sentence" \
  "$([[ "$out" == *"saying what it waits on. I approve applying migration 0346 to production."$'\nexit=0' ]] && echo ok || echo "got: $out")"

# gh writing to stderr on a good read (GH_DEBUG) does not change the state read.
out="$(NOISE='* Request at 2026-12-15 08:00:00' run $'item\to/app\t12\tkept\n')"
check "gh's own stderr on a good read is not read as the state" \
  "$([[ "$out" == *"#12 (kept)"*$'\nexit=0' ]] && echo ok || echo "got: $out / $(cat "$T/err")")"

# An item given twice is written once.
out="$(run $'item\to/app\t12\tkept\nitem\to/app\t12\tkept\n')"
check "an item given twice the same way is written once" \
  "$([[ "$out" == "/goal Finish o/app #12 (kept). Each is merged"*$'\nexit=0' ]] && echo ok || echo "got: $out")"

# Failures are loud and copy nothing.
out="$(run $'item\to/app\t99\tunknown\n')"
check "an item whose state cannot be read stops the draft, never drops the item" \
  "$([[ "$out" == "exit=4" && ! -f "$T/clip" ]] && grep -q 'o/app#99' "$T/err" && echo ok || echo "got: $out / $(cat "$T/err")")"
out="$(run $'item\to/app\t13\tclosed issue\n')"
check "a board where every item is finished copies nothing and says so" \
  "$([[ "$out" == "exit=2" && ! -f "$T/clip" ]] && grep -qi 'nothing' "$T/err" && echo ok || echo "got: $out / $(cat "$T/err")")"
out="$(run $'item\to/app\t16\tlocked one\n')"
check "a state that is neither open nor closed stops the draft" \
  "$([[ "$out" == "exit=4" && ! -f "$T/clip" ]] && grep -q 'o/app#16' "$T/err" && echo ok || echo "got: $out / $(cat "$T/err")")"

# Two copies of one item that disagree are refused, so a finish line on either is never lost.
out="$(run $'item\to/app\t12\tkept\nitem\to/app\t12\tkept\tPR left open for me\n')"
check "an item given twice with different words is refused, naming it" \
  "$([[ "$out" == "exit=64" && ! -f "$T/clip" ]] && grep -q 'o/app#12' "$T/err" && echo ok || echo "got: $out / $(cat "$T/err")")"

# A carriage return at a line's end never reaches the goal.
out="$(run $'item\to/app\t12\tkept\r\n')"
check "a carriage return at a line's end is dropped" "$([[ "$out" == *"#12 (kept)."*$'\nexit=0' && "$out" != *$'\r'* ]] && echo ok || echo "got: $out")"

# The cap is the 4,000 characters a /goal condition may hold: exactly 4000 goes, 4001 does not.
base="$(run $'item\to/app\t12\tx\n')"
base="${base%%$'\n'*}"
at_cap="$(printf 'x%.0s' $(seq 1 $((4000 - ${#base} + 1))))"
out="$(run "$(printf 'item\to/app\t12\t%s\n' "$at_cap")")"
first="$(head -1 <<<"$out")"
check "a line of exactly 4000 characters is copied" \
  "$([[ "$(tail -1 <<<"$out")" == "exit=0" && ${#first} -eq 4000 ]] && echo ok || echo "got ${#first} characters, $(tail -1 <<<"$out") / $(cat "$T/err")")"
out="$(run "$(printf 'item\to/app\t12\t%sx\n' "$at_cap")")"
check "a line of 4001 characters is refused" \
  "$([[ "$out" == "exit=3" && ! -f "$T/clip" ]] && grep -q '4000' "$T/err" && echo ok || echo "got: ${out:0:80} / $(cat "$T/err")")"

out="$(CLIP_FAILS=1 run $'item\to/app\t12\tkept\n')"
check "a clipboard that fails still prints the line, and exits 1" \
  "$([[ "$out" == "/goal Finish o/app #12 (kept)."*$'\nexit=1' ]] && grep -q 'clipboard' "$T/err" && echo ok || echo "got: $out / $(cat "$T/err")")"

out="$(run $'bogus\to/app\t12\n')"
check "a line the script does not know is refused, naming it" \
  "$([[ "$out" == "exit=64" ]] && grep -q 'bogus' "$T/err" && echo ok || echo "got: $out / $(cat "$T/err")")"
out="$(run $'item\to/app\t12\t\tPR left open\n')"
check "an empty label is refused, never shifted into the next field" "$([[ "$out" == "exit=64" && ! -f "$T/clip" ]] && echo ok || echo "got: $out")"
out="$(run $'task\tdeploy\tthe rest\n')"
check "a field past the last one is refused" "$([[ "$out" == "exit=64" && ! -f "$T/clip" ]] && echo ok || echo "got: $out")"
out="$(run $'approve\tmerging it\n')"
check "approvals with no item are refused as no items" "$([[ "$out" == "exit=64" && ! -f "$T/clip" ]] && echo ok || echo "got: $out")"
out="$(run '')"
check "no items at all is refused" "$([[ "$out" == "exit=64" && ! -f "$T/clip" ]] && echo ok || echo "got: $out")"

# GitHub's allowance under the floor kept for merges stops the reads, and no goal is drafted from a
# part of the items.
out="$(ALLOWANCE="core 100" run $'item\to/app\t12\tkept\nitem\to/web\t7\tother\n')"
check "a read under the allowance floor stops it with 75 and copies nothing" \
  "$([[ "$out" == "exit=75" && ! -f "$T/clip" ]] && grep -q 'STOPPED FOR THE GITHUB ALLOWANCE' "$T/err" && echo ok || echo "got: $out / $(cat "$T/err")")"
out="$(ALLOWANCE="core 4000" run $'item\to/app\t12\tkept\n')"
check "a read with allowance to spare goes on as before" "$([[ "$out" == "/goal Finish o/app #12 (kept)."*$'\nexit=0' ]] && echo ok || echo "got: $out")"

printf 'SUITE-RESULT passed=%d failed=%d\n' "$pass" "$fail"
[[ "$fail" -eq 0 ]]
