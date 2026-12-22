#!/usr/bin/env bash
# Tests for review-before-pr-gate.sh, the rows of claude-config#5605 (D1 to D19): a pull request
# opens as a draft where the repository's drafts wait for their turn. An opening gh does not read
# as a draft is refused as OPENS READY where the repository's switch is on, and as SWITCH NOT READ
# where the switch is broken or could not be read; a draft, a switch that is off and a repository
# with no switch go on as before.
#
# A fake gh answers the switch from FAKE_GH_SWITCH and stands in for the real one, so nothing here
# reaches the network or a real repository's switch.
#
# The gate's checks are spread over six suites, each a run of its sections in their order, so that
# none is a long pole held against run-all-tests.sh's cost ceiling (L315, claude-config#3575,
# #5630). Each section keeps its number, so "section N" in a comment names the section of that
# number in whichever suite holds it. The world they run the gate in (the fake claude and gh, the
# clock and sleep, the repository, the transcripts, the counters, fire and reset_state) is
# lib/review-before-pr-gate-harness.sh, the one place every one of them takes it from.
#
# A receive runs a suite when it names a file the receive changed, so each of the six names the
# gate and what it and that world read: hooks/review-before-pr-gate.sh,
# hooks/lib/ai-review-common.sh, hooks/lib/brace-pair.sh, hooks/lib/drafts_until_turn.py,
# hooks/lib/gate-budget.sh, hooks/lib/hook-notice.sh, hooks/lib/merge-target.sh,
# hooks/lib/merge-when-ready.sh, hooks/lib/pr-opening-check.sh, hooks/lib/pr-opening.sh,
# hooks/lib/pr-review.sh, hooks/lib/review-agents.py, hooks/lib/session_record.py,
# hooks/lib/shell-words.py, hooks/lib/hang-wait.sh, hooks/lib/fifo-gate.sh,
# hooks/lib/fake-claude-stream.py, hooks/lib/review-runners-done.sh, hooks/pr-review-push-gate.sh
# and .claude/drafts-until-turn.json. These names are what the suite picker reads, so they stay
# here as written.
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$DIR/lib/review-before-pr-gate-harness.sh" || { echo "FAIL: lib/review-before-pr-gate-harness.sh could not be read, so this suite has no world to run the gate in"; printf 'SUITE-RESULT passed=0 failed=1\n'; exit 1; }

echo "a pull request opens as a draft where the repository's drafts wait for their turn (claude-config#5605)"
gh_calls(){ grep '^api ' "$FAKE_LOG/gh-calls" 2>/dev/null; }
SWITCH_READ="api repos/acme/widget/contents/.claude/drafts-until-turn.json -H Accept: application/vnd.github.raw"
ON='{"enabled": true}'
DRAFT_CREATE='gh pr create --draft --title "Sync fix" --body-file body.md'
G branch -q sync/mac-1a2b feat/sync 2>/dev/null

reset_state; new_tx; clean_review
rm -f "$FAKE_LOG/gh-calls"
FAKE_GH_SWITCH="$ON" fire "$REPO" "$CREATE"
check_eq "#5605 D1 an opening with no --draft where the switch is on is refused" "2" "$rc"
check "#5605 D1 it says the opening is what was refused" "Refusing to open the pull request for feat/sync" "$err"
check "#5605 D1 it names the case" "OPENS READY: " "$err"
check "#5605 D1 it names the repository and its switch" "acme/widget's drafts switch (.claude/drafts-until-turn.json on its default branch) is on" "$err"
check "#5605 D1 it says to add --draft" "Run this gh pr create again with --draft added" "$err"
check "#5605 D1 it says the merge helper marks it ready at its turn" "lib/merge-when-ready.sh marks the pull request ready for review at its turn to merge" "$err"
check_not "#5605 D1 and it is not called a record that was not read" "NOT READ" "$err"
check_eq "#5605 D1 the switch was asked for once, through the one reader" "$SWITCH_READ" "$(gh_calls)"
check_eq "#5605 D1 the refusal left its line in the ledger, under its own case" "OPENS READY	acme/widget	feat/sync	$HEAD_SHA" "$(cut -f2- "$LEDGER" 2>/dev/null | tail -n 1)"

rm -f "$FAKE_LOG/gh-calls"
FAKE_GH_SWITCH="$ON" fire "$REPO" "$DRAFT_CREATE"
check_eq "#5605 D2 the same opening with --draft goes through where the switch is on" "0|" "$rc|$out$err"
check_eq "#5605 D2 and a draft asks GitHub nothing" "" "$(gh_calls)"

for c in 'gh pr create --draft=false --title T --body B' 'gh pr create -d=false --title T --body B' \
         'gh pr create --draft --draft=false --title T --body B' 'gh pr create -d --draft=0 --title T --body B' \
         'gh pr create --draft=maybe --title T --body B' 'gh pr create --title --draft --body B' \
         'gh pr create -t -d -b B' 'gh pr create -fd=false' 'gh pr create --fill -- --draft' \
         'gh pr new --title T --body B' 'rtk gh pr create --fill' 'GH pr create --fill' \
         'gh pr create --fill --web' 'cd . && gh pr create --fill' "bash -c 'gh pr create --fill'"; do
  FAKE_GH_SWITCH="$ON" fire "$REPO" "$c"
  check_eq "#5605 D3 an opening gh does not read as a draft is refused where the switch is on: $c" "2" "$rc"
  check "#5605 D3 as one that opens ready: $c" "OPENS READY: " "$err"
done

for c in 'gh pr create -d --title T --body B' 'gh pr create --draft=true --title T --body B' 'gh pr create -fd' \
         'gh pr create --draft=false --draft --fill' 'gh pr create -d=false -d --fill' 'gh pr create -dH feat/sync --fill' \
         'gh pr new --draft --fill' 'rtk gh pr create --fill --draft' 'GH pr create --draft --fill' \
         'gh --draft pr create --fill' "bash -c 'gh pr create --draft --fill'"; do
  FAKE_GH_SWITCH="$ON" fire "$REPO" "$c"
  check_eq "#5605 D4 an opening gh reads as a draft goes through where the switch is on: $c" "0|" "$rc|$out$err"
done

# shellcheck disable=SC2016
for c in 'gh pr create --draft $EXTRA --title T --body B' 'gh pr create "$@" --draft' 'gh pr create --draft `cat flags`' \
         'gh pr create --draft --$NAME x' 'gh pr create -d$REST'; do
  FAKE_GH_SWITCH="$ON" fire "$REPO" "$c"
  check_eq "#5605 D5 a --draft beside a word the shell expands where gh reads a flag is refused where the switch is on: $c" "2" "$rc"
  check "#5605 D5 as one whose --draft cannot be read as gh will get it: $c" "OPENS READY: whether this gh pr create opens a draft cannot be read" "$err"
done
# shellcheck disable=SC2016
for c in 'gh pr create --draft --title "Sync $KIND" --body "$(cat body.md)"' 'gh pr create --draft --title=$T --body-file body.md' \
         'gh pr create -d -t "$T" -b"$B"' $'gh pr create --draft --title T --body "$(cat <<\'EOF\'\nThe body, with $HOME and `ticks`.\nEOF\n)"'; do
  FAKE_GH_SWITCH="$ON" fire "$REPO" "$c"
  check_eq "#5605 D5 a word the shell expands as a flag's own value leaves --draft read: $c" "0|" "$rc|$out$err"
done

rm -f "$FAKE_LOG/gh-calls"
FAKE_GH_SWITCH='{"enabled": false}' fire "$REPO" "$CREATE"
check_eq "#5605 D6 where the switch is off an opening with no --draft goes through as before, in silence" "0|" "$rc|$out$err"
check_eq "#5605 D6 on the one read of the switch" "$SWITCH_READ" "$(gh_calls)"
FAKE_GH_SWITCH='{"enabled": false}' fire "$REPO" "$DRAFT_CREATE"
check_eq "#5605 D6 and so does one with --draft" "0|" "$rc|$out$err"

rm -f "$FAKE_LOG/gh-calls"
fire "$REPO" "$CREATE"
check_eq "#5605 D7 in a repository with no switch an opening with no --draft goes through as before, in silence" "0|" "$rc|$out$err"
check_eq "#5605 D7 once the repository itself answered, so a missing file is not a repository unseen" \
  "$SWITCH_READ"$'\n'"api repos/acme/widget --silent" "$(gh_calls)"
lines_before="$(ledger_lines)"
fire "$REPO" "$DRAFT_CREATE"
check_eq "#5605 D7 and one with --draft goes through there too" "0|" "$rc|$out$err"
check_eq "#5605 D7 neither wrote a line to the ledger" "$lines_before" "$(ledger_lines)"

FAKE_GH_SWITCH='{}' fire "$REPO" "$CREATE"
check_eq "#5605 D8 a switch that says neither on nor off refuses an opening with no --draft" "2" "$rc"
check "#5605 D8 it names the case" "SWITCH NOT READ: " "$err"
check "#5605 D8 it says what is wrong with the file" "says neither on nor off: the file has no enabled set to true or false" "$err"
check "#5605 D8 it says what to do next" "Run this gh pr create again with --draft added, and tell Dan" "$err"
check_not "#5605 D8 and it is not called an opening where the switch is on" "OPENS READY" "$err"
check_eq "#5605 D8 the refusal left its line in the ledger, under its own case" "SWITCH NOT READ	acme/widget	feat/sync	$HEAD_SHA" "$(cut -f2- "$LEDGER" 2>/dev/null | tail -n 1)"
FAKE_GH_SWITCH='' fire "$REPO" "$CREATE"
check_eq "#5605 D8 an empty switch refuses too" "2" "$rc"
check "#5605 D8 saying the file is empty" "SWITCH NOT READ: acme/widget's drafts switch (.claude/drafts-until-turn.json on its default branch) says neither on nor off: the file is empty" "$err"
FAKE_GH_SWITCH='{}' fire "$REPO" "$DRAFT_CREATE"
check_eq "#5605 D8 and the opening with --draft goes through" "0|" "$rc|$out$err"

FAKE_GH_SWITCH="$ON" FAKE_GH_SWITCH_FAIL='error connecting to api.github.com' fire "$REPO" "$CREATE"
check_eq "#5605 D9 a switch that could not be read refuses an opening with no --draft" "2" "$rc"
check "#5605 D9 it names the case and says it could not read it" "SWITCH NOT READ: whether acme/widget opens its pull requests as drafts (.claude/drafts-until-turn.json on its default branch) could not be read" "$err"
check "#5605 D9 with gh's own words" "error connecting to api.github.com" "$err"
check "#5605 D9 it says what to do next" "Run this gh pr create again as it is" "$err"
check_not "#5605 D9 and it is not read as off" "OPENS READY" "$err"

FAKE_GH_SWITCH="$ON" FAKE_GH_REPO_HIDDEN=1 fire "$REPO" "$CREATE"
check_eq "#5605 D10 a repository no account here can see is never read as one with no switch" "2" "$rc"
check "#5605 D10 it is a switch that could not be read" "SWITCH NOT READ: whether acme/widget opens its pull requests as drafts" "$err"
check "#5605 D10 saying no account could read the repository" "no account gh is logged in as here could read acme/widget" "$err"

NODUT="$WORKDIR/hooks-nodut"; mkdir -p "$NODUT"
cp "$GATE" "$NODUT/"; cp -RL "$DIR/lib" "$NODUT/lib"; rm -f "$NODUT/lib/drafts_until_turn.py"
GATE_WHOLE="$GATE"; GATE="$NODUT/review-before-pr-gate.sh"
fire "$REPO" "$CREATE"
check_eq "#5605 D11 with lib/drafts_until_turn.py missing an opening with no --draft is refused, not passed unread" "2" "$rc"
check "#5605 D11 naming the case and the file" "SWITCH NOT READ: $NODUT/lib/drafts_until_turn.py is missing" "$err"
check "#5605 D11 and the reinstall" "Reinstall the hooks with claude-sync pull" "$err"
GATE="$GATE_WHOLE"

for c in 'claude-sync push' '~/claude-config-sync/claude-sync push' 'bash ~/claude-config-sync/claude-sync pull'; do
  rm -f "$FAKE_LOG/gh-calls"
  FAKE_GH_SWITCH="$ON" fire "$REPO" "$c"
  check_eq "#5605 D12 the sync's own command opens nothing this gate reads, so it passes where the switch is on: $c" "0|" "$rc|$out$err"
  check_eq "#5605 D12 with nothing asked of GitHub: $c" "" "$(gh_calls)"
done
FAKE_GH_SWITCH="$ON" fire "$REPO" 'gh pr create --repo acme/widget --base main --head sync/mac-1a2b --title "sync from mac" --body "Sent by claude-sync from mac. It merges itself with a merge commit, keeping each sync commit, once the suite check passes."'
check_eq "#5605 D12 a session's gh pr create written as the sync writes its own is refused where the switch is on" "2" "$rc"
check "#5605 D12 as one that opens ready, on the branch it names" "Refusing to open the pull request for sync/mac-1a2b: it would open ready for review" "$err"

reset_state; new_tx
FAKE_GH_SWITCH="$ON" fire "$REPO" "$CREATE"
check_eq "#5605 D13 an opening with no --draft and no review of its head is refused where the switch is on" "2" "$rc"
check "#5605 D13 for the draft first" "OPENS READY: " "$err"
check_not "#5605 D13 before any review is named" "STILL RUNNING" "$err"
check_eq "#5605 D13 and no review was started for a head whose opening will be run again" "0" "$(calls)"
: > "$WORKDIR/hold"
export FAKE_CLAUDE_HOLD="$WORKDIR/hold"
FAKE_GH_SWITCH="$ON" fire "$REPO" "$DRAFT_CREATE"
check_eq "#5605 D13 the opening with --draft is then judged by its reviews as any opening is" "2" "$rc"
check "#5605 D13 and held for the lessons review" "STILL RUNNING: the lessons review" "$err"
rm -f "$WORKDIR/hold"; unset FAKE_CLAUDE_HOLD
wait_final "$HEAD_SHA" || bad "the review the D13 case started never finished"

reset_state; new_tx; clean_review
rm -f "$FAKE_LOG/gh-calls"
FAKE_GH_SWITCH="$ON" fire "$ELSEWHERE" "gh pr create --repo acme/widget --head feat/sync --base main --title T --body B"
check_eq "#5605 D14 an opening by --repo and --head from another folder is refused where that repository's switch is on" "2" "$rc"
check "#5605 D14 naming the branch and the repository" "Refusing to open the pull request for feat/sync: it would open ready for review, and acme/widget opens its pull requests as drafts" "$err"
check_eq "#5605 D14 the switch asked for is the named repository's" "$SWITCH_READ" "$(gh_calls)"

rm -f "$FAKE_LOG/gh-calls"
FAKE_GH_SWITCH="$ON" fire "$REPO" 'gh pr create --help'
check_eq "#5605 D15 a gh pr create that only prints passes where the switch is on, with nothing asked" "0||" "$rc|$out$err|$(gh_calls)"

NOSLUG="$WORKDIR/noslug"
git init -q "$NOSLUG"
NS(){ git -C "$NOSLUG" -c user.name=t -c user.email=t@t -c commit.gpgsign=false "$@"; }
NS symbolic-ref HEAD refs/heads/main
: > "$NOSLUG/a"
NS add a
NS commit -q -m seed
NS remote add origin "$WORKDIR/noslug-origin.git"
NS checkout -q -b feat/noslug
rm -f "$FAKE_LOG/gh-calls"
fire "$NOSLUG" "$CREATE"
check_eq "#5605 D16 an opening with no --draft in a repository origin's address does not name is refused" "2" "$rc"
check "#5605 D16 as a switch that could not be read, saying what could not" "SWITCH NOT READ: the repository this pull request opens in could not be read as <owner>/<name> from origin's address in " "$err"
check "#5605 D16 and how to name it" "with --repo <owner>/<name>" "$err"
check_eq "#5605 D16 with nothing asked of GitHub" "" "$(gh_calls)"
fire "$NOSLUG" "gh pr create --repo ghe.example.com/acme/widget --title t --body b"
check_eq "#5605 D16 and one whose --repo is no <owner>/<name> is refused there too" "2" "$rc"
check "#5605 D16 naming the --repo it could not read" "SWITCH NOT READ: the repository this pull request opens in could not be read as <owner>/<name> from the command's --repo (ghe.example.com/acme/widget)" "$err"
check_eq "#5605 D16 again with nothing asked of GitHub" "" "$(gh_calls)"

for c in 'gh pr create --web --title T --body B' 'gh pr create -w --fill' 'gh pr create -fw' 'gh pr create --web=true --fill'; do
  FAKE_GH_SWITCH="$ON" fire "$REPO" "$c"
  check_eq "#5605 D17 an opening in the browser with no --draft is refused where the switch is on: $c" "2" "$rc"
  check "#5605 D17 as one that opens ready: $c" "OPENS READY: " "$err"
  check "#5605 D17 its next step is one gh accepts: $c" "Run this gh pr create again without --web and with --draft added (gh refuses --draft together with --web), then show its page with gh pr view --web." "$err"
  check_not "#5605 D17 and never --draft beside --web, which gh refuses: $c" "Run this gh pr create again with --draft added" "$err"
done
FAKE_GH_SWITCH='{}' fire "$REPO" 'gh pr create --web --fill'
check "#5605 D17 a broken switch gives an opening in the browser the same way on" "SWITCH NOT READ: " "$err"
check "#5605 D17 without --web" "Run this gh pr create again without --web and with --draft added (gh refuses --draft together with --web), then show its page with gh pr view --web" "$err"
for c in 'gh pr create --web=false --fill' 'gh pr create --title --web --body B' 'gh pr create --fill -- --web'; do
  FAKE_GH_SWITCH="$ON" fire "$REPO" "$c"
  check "#5605 D17 an opening gh does not read as one in the browser keeps the plain step: $c" "Run this gh pr create again with --draft added." "$err"
done

rm -f "$FAKE_LOG/gh-calls"
HOOK_TESTS_RUNNING=1 REVIEW_BEFORE_PR_BUDGET_SECONDS=0 FAKE_GH_SWITCH_HANG=50 fire "$REPO" "$CREATE"
check_eq "#5605 D18 with none of the gate's time left the opening is refused" "2" "$rc"
check "#5605 D18 as a switch that could not be read, in the reader's words" "SWITCH NOT READ: whether acme/widget opens its pull requests as drafts (.claude/drafts-until-turn.json on its default branch) could not be read: no time was left of the 0 seconds it was given to ask gh" "$err"
check_eq "#5605 D18 with GitHub asked nothing" "" "$(gh_calls)"
HOOK_TESTS_RUNNING=1 REVIEW_BEFORE_PR_BUDGET_SECONDS=4 FAKE_GH_SWITCH_HANG=50 fire "$REPO" "$CREATE"
check_eq "#5605 D18 a gh that hangs on the switch is refused inside the gate's time" "2" "$rc"
check "#5605 D18 as a switch that could not be read" "SWITCH NOT READ: whether acme/widget opens its pull requests as drafts (.claude/drafts-until-turn.json on its default branch) could not be read: " "$err"
check_not "#5605 D18 and not as the gate's own stop" "RECORD NOT READ" "$err"
check_eq "#5605 D18 under its own case in the ledger" "SWITCH NOT READ	acme/widget	feat/sync	$HEAD_SHA" "$(cut -f2- "$LEDGER" 2>/dev/null | tail -n 1)"

# shellcheck disable=SC2016
UNREAD_DRAFT='gh pr create --draft $EXTRA --fill'
FAKE_GH_SWITCH='{}' fire "$REPO" "$UNREAD_DRAFT"
check_eq "#5605 D19 a --draft beside a word that can undo it is refused where the switch is broken" "2" "$rc"
check "#5605 D19 as a switch that could not be read" "SWITCH NOT READ: acme/widget's drafts switch (.claude/drafts-until-turn.json on its default branch) says neither on nor off" "$err"
# shellcheck disable=SC2016
check "#5605 D19 it says why the --draft it holds is not read" 'Whether this gh pr create opens a draft cannot be read as gh will get it: the word $EXTRA is expanded by the shell before gh sees it' "$err"
check "#5605 D19 its next step fits a command that already has --draft" "Run this gh pr create again with --draft and every other flag written out as words of their own, and tell Dan" "$err"
check_not "#5605 D19 it is not told to add the --draft it has" "with --draft added" "$err"
check_not "#5605 D19 nor that it opens no draft" "opens no draft" "$err"
FAKE_GH_SWITCH="$ON" FAKE_GH_SWITCH_FAIL='error connecting to api.github.com' fire "$REPO" "$UNREAD_DRAFT"
check_eq "#5605 D19 and where the switch could not be read" "2" "$rc"
check "#5605 D19 the step for a refusal that comes back fits it too" "If this refusal comes back, run it with --draft and every other flag written out as words of their own, and tell Dan" "$err"
check_not "#5605 D19 again not told to add the --draft it has" "with --draft added" "$err"
# shellcheck disable=SC2016
FAKE_GH_SWITCH='{}' fire "$REPO" 'gh pr create --web --draft $EXTRA --fill'
check "#5605 D19 with --web beside it the step drops --web as well" "Run this gh pr create again without --web and with --draft and every other flag written out as words of their own (gh refuses --draft together with --web), then show its page with gh pr view --web" "$err"
FAKE_GH_SWITCH='{}' fire "$REPO" "$CREATE"
check "#5605 D19 an opening with no --draft keeps its own sentence" "This gh pr create opens no draft as gh reads its words, so it would open the pull request ready for review" "$err"
check "#5605 D19 and its own step" "Run this gh pr create again with --draft added, and tell Dan" "$err"

printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
