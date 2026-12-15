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

# The stand in gh answers `gh api <path> --jq <filter>` from $T/gh/<path with / as _>, and fails
# like gh does (exit 1, a message on stderr) for a path with no fixture.
cat > "$T/bin/gh" <<'EOF'
#!/usr/bin/env bash
[[ "$1" == "api" ]] || { echo "stand in gh: only api is answered" >&2; exit 2; }
f="$GH_FIXTURES/$(printf '%s' "$2" | tr '/' '_')"
[[ -f "$f" ]] || { echo "gh: Not Found (HTTP 404)" >&2; exit 1; }
cat "$f"
EOF
cat > "$T/bin/pbcopy" <<'EOF'
#!/usr/bin/env bash
cat > "$CLIP_FILE"
EOF
chmod +x "$T/bin/gh" "$T/bin/pbcopy"

# fixture <owner/repo> issues|milestones <number> <line>...   what gh's --jq prints for it
fixture() { local f="$T/gh/repos_$(printf '%s' "$1" | tr '/' '_')_$2_$3"; shift 3; printf '%s\n' "$@" > "$f"; }

fixture o/app issues 12 open ""
fixture o/app issues 13 closed ""
fixture o/app issues 14 closed "2026-12-14T10:00:00Z"
fixture o/app issues 15 open ""
fixture o/web issues 7 open ""
fixture o/app milestones 4 open "Live call cover"
fixture o/app milestones 5 closed "Old work"

run() { # run <stdin text>   prints the script's stdout, then its exit code on the last line
  rm -f "$T/clip"
  printf '%s' "$1" | PATH="$T/bin:$PATH" GH_FIXTURES="$T/gh" CLIP_FILE="$T/clip" bash "$SCRIPT" 2>"$T/err"
  echo "exit=$?"
}

check "the script is there to run" "$([ -f "$SCRIPT" ] && echo ok || echo "no $SCRIPT")"

# One milestone and nothing else is the short form.
out="$(run $'milestone\to/app\t4\n')"
want='/goal complete and close milestone 4 (Live call cover) in o/app; any issue that needs me stops with one line in handoff.md saying what it waits on'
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
check "a task with no issue is kept as written" \
  "$([[ "$out" == *"Finish deploy the engine import alerts and send the test alert."* || "$out" == *"deploy the engine import alerts and send the test alert"* ]] && [[ "$out" == *$'\nexit=0' ]] && echo ok || echo "got: $out")"

# Failures are loud and copy nothing.
out="$(run $'item\to/app\t99\tunknown\n')"
check "an item whose state cannot be read stops the draft, never drops the item" \
  "$([[ "$out" == "exit=4" && ! -f "$T/clip" ]] && grep -q 'o/app#99' "$T/err" && echo ok || echo "got: $out / $(cat "$T/err")")"
out="$(run $'item\to/app\t13\tclosed issue\n')"
check "a board where every item is finished copies nothing and says so" \
  "$([[ "$out" == "exit=2" && ! -f "$T/clip" ]] && grep -qi 'nothing' "$T/err" && echo ok || echo "got: $out / $(cat "$T/err")")"
long="$(printf 'x%.0s' $(seq 1 4000))"
out="$(run "$(printf 'item\to/app\t12\t%s\n' "$long")")"
check "a line past the 4,000 characters /goal takes is refused" \
  "$([[ "$out" == "exit=3" && ! -f "$T/clip" ]] && grep -q '4000' "$T/err" && echo ok || echo "got: ${out:0:80} / $(cat "$T/err")")"
out="$(run $'bogus\to/app\t12\n')"
check "a line the script does not know is refused, naming it" \
  "$([[ "$out" == "exit=64" ]] && grep -q 'bogus' "$T/err" && echo ok || echo "got: $out / $(cat "$T/err")")"
out="$(run '')"
check "no items at all is refused" "$([[ "$out" == "exit=64" && ! -f "$T/clip" ]] && echo ok || echo "got: $out")"

printf 'SUITE-RESULT passed=%d failed=%d\n' "$pass" "$fail"
[[ "$fail" -eq 0 ]]
