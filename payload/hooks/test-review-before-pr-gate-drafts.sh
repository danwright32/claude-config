#!/usr/bin/env bash
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$DIR/lib/review-before-pr-gate-harness.sh" || {
  echo "FAIL: $(basename "$0"): lib/review-before-pr-gate-harness.sh is missing, so there are no fixtures to run the gate in. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}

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

echo "a session does not mark a draft ready where the repository's drafts wait for their turn (claude-config#5014)"
READY='gh pr ready 12'
HELPER_SAID="bash ~/.claude/hooks/lib/merge-when-ready.sh <number> --repo acme/widget"
reset_state; new_tx; clean_review
rm -f "$FAKE_LOG/gh-calls"
reviews_before="$(calls)"
FAKE_GH_SWITCH="$ON" fire "$REPO" "$READY"
check_eq "#5014 R1 a gh pr ready where the switch is on is refused" "2" "$rc"
check "#5014 R1 it says the marking is what was refused" "Refusing to mark the pull request ready for review: acme/widget's drafts wait for their turn to merge." "$err"
check "#5014 R1 it names the case, the repository and its switch" "MARKED READY BY HAND: this gh pr ready marks a draft ready for review, and acme/widget's drafts switch (.claude/drafts-until-turn.json on its default branch) is on." "$err"
check "#5014 R1 it says what to run instead, with the command" "Leave the pull request a draft. Once it is ready to merge, start its merge with $HELPER_SAID --squash --delete-branch" "$err"
check "#5014 R1 it says the helper marks it ready at its turn" "marks it ready for review at its turn to merge" "$err"
check "#5014 R1 it says why" "A draft marked ready before its turn is tested at once" "$err"
check_not "#5014 R1 and it is not called an opening" "open the pull request" "$err"
check_not "#5014 R1 nor a record that was not read" "NOT READ" "$err"
check_eq "#5014 R1 the switch was asked for once, through the one reader" "$SWITCH_READ" "$(gh_calls)"
check_eq "#5014 R1 the refusal left its line in the ledger, under its own case, with no branch read" "MARKED READY BY HAND	acme/widget	-	-" "$(cut -f2- "$LEDGER" 2>/dev/null | tail -n 1)"
check_eq "#5014 R1 and no review was started for it" "$reviews_before" "$(calls)"

for c in 'gh pr ready' 'gh pr ready 12 --repo acme/widget' 'gh -R acme/widget pr ready 12' 'rtk gh pr ready 12' 'GH pr ready 12' \
         'cd . && gh pr ready 12' "bash -c 'gh pr ready 12'" 'gh pr ready --undo=false 12' 'gh pr ready --undo --undo=false 12' \
         'gh pr ready feat/sync' 'gh pr ready https://github.com/acme/widget/pull/12' 'gh pr ready -- --undo' \
         'gh pr ready 12 -R=acme/widget' 'gh pr ready 12 && gh pr view 12' 'gh pr ready --undo 12; gh pr ready 12'; do
  FAKE_GH_SWITCH="$ON" fire "$REPO" "$c"
  check_eq "#5014 R2 a marking gh reads as one is refused where the switch is on: $c" "2" "$rc"
  check "#5014 R2 as one made by hand: $c" "MARKED READY BY HAND: " "$err"
done

for c in 'gh pr ready --undo 12' 'gh pr ready 12 --undo' 'gh pr ready --undo' 'gh pr ready --undo=true 12' \
         'gh pr ready --undo=false --undo 12' 'gh -R acme/widget pr ready --undo 12' 'rtk gh pr ready --undo 12' \
         "bash -c 'gh pr ready --undo 12'" 'gh pr ready --help' 'gh pr ready -h' 'gh pr ready 12 --help'; do
  rm -f "$FAKE_LOG/gh-calls"
  FAKE_GH_SWITCH="$ON" fire "$REPO" "$c"
  check_eq "#5014 R3 a gh pr ready that makes a draft or only prints passes where the switch is on, with nothing asked: $c" "0||" "$rc|$out$err|$(gh_calls)"
done

for c in 'echo "gh pr ready 12"' 'grep -rn "gh pr ready" payload/hooks' "printf '%s\n' 'gh pr ready 12'" \
         'git commit -m "never run gh pr ready by hand"' 'gh issue create --title "refuse gh pr ready" --body b' \
         'gh pr view 12' 'gh pr checks 12' 'gh pr edit 12 --title "ready"' 'gh pr comment 12 --body "gh pr ready is the helper own step"' \
         $'cat > notes.md <<\'EOF\'\ngh pr ready 12\nEOF' 'bash ~/.claude/hooks/lib/merge-when-ready.sh 12 --repo acme/widget --squash --delete-branch'; do
  rm -f "$FAKE_LOG/gh-calls"
  FAKE_GH_SWITCH="$ON" fire "$REPO" "$c"
  check_eq "#5014 R4 a command that only names the words, or runs the merge helper, passes where the switch is on, with nothing asked: $c" "0||" "$rc|$out$err|$(gh_calls)"
done

rm -f "$FAKE_LOG/gh-calls"
FAKE_GH_SWITCH='{"enabled": false}' fire "$REPO" "$READY"
check_eq "#5014 R5 where the switch is off a gh pr ready goes through, in silence" "0|" "$rc|$out$err"
check_eq "#5014 R5 on the one read of the switch" "$SWITCH_READ" "$(gh_calls)"
rm -f "$FAKE_LOG/gh-calls"
lines_before="$(ledger_lines)"
fire "$REPO" "$READY"
check_eq "#5014 R5 in a repository with no switch a gh pr ready goes through, in silence" "0|" "$rc|$out$err"
check_eq "#5014 R5 once the repository itself answered" "$SWITCH_READ"$'\n'"api repos/acme/widget --silent" "$(gh_calls)"
check_eq "#5014 R5 neither wrote a line to the ledger" "$lines_before" "$(ledger_lines)"

FAKE_GH_SWITCH='{}' fire "$REPO" "$READY"
check_eq "#5014 R6 a switch that says neither on nor off refuses a gh pr ready" "2" "$rc"
check "#5014 R6 as a marking, not an opening" "Refusing to mark the pull request ready for review: whether acme/widget's drafts wait for their turn could not be read." "$err"
check "#5014 R6 it names the case and what is wrong with the file" "SWITCH NOT READ: acme/widget's drafts switch (.claude/drafts-until-turn.json on its default branch) says neither on nor off: the file has no enabled set to true or false" "$err"
check "#5014 R6 it says what to do next" "Leave the pull request a draft, and tell Dan the SWITCH NOT READ line above" "$err"
check_not "#5014 R6 and it is not read as on" "MARKED READY BY HAND" "$err"
check_eq "#5014 R6 under its own case in the ledger" "SWITCH NOT READ	acme/widget	-	-" "$(cut -f2- "$LEDGER" 2>/dev/null | tail -n 1)"
FAKE_GH_SWITCH='{}' fire "$REPO" 'gh pr ready --undo 12'
check_eq "#5014 R6 and a gh pr ready --undo goes through there" "0|" "$rc|$out$err"
FAKE_GH_SWITCH="$ON" FAKE_GH_SWITCH_FAIL='error connecting to api.github.com' fire "$REPO" "$READY"
check_eq "#5014 R7 a switch that could not be read refuses a gh pr ready" "2" "$rc"
check "#5014 R7 saying it could not be read, with gh's own words" "SWITCH NOT READ: whether acme/widget opens its pull requests as drafts (.claude/drafts-until-turn.json on its default branch) could not be read: " "$err"
check "#5014 R7 gh's words" "error connecting to api.github.com" "$err"
check "#5014 R7 and what to do next" "Run this gh pr ready again as it is. If this refusal comes back, leave the pull request a draft, and tell Dan" "$err"
FAKE_GH_SWITCH="$ON" FAKE_GH_REPO_HIDDEN=1 fire "$REPO" "$READY"
check_eq "#5014 R7 a repository no account here can see is never read as one with no switch" "2" "$rc"
check "#5014 R7 it is a switch that could not be read" "no account gh is logged in as here could read acme/widget" "$err"
GATE="$NODUT/review-before-pr-gate.sh"
cp "$GATE_WHOLE" "$NODUT/"; rm -rf "$NODUT/lib"; cp -RL "$DIR/lib" "$NODUT/lib"; rm -f "$NODUT/lib/drafts_until_turn.py"
fire "$REPO" "$READY"
check_eq "#5014 R8 with lib/drafts_until_turn.py missing a gh pr ready is refused, not passed unread" "2" "$rc"
check "#5014 R8 naming the case and the file" "SWITCH NOT READ: $NODUT/lib/drafts_until_turn.py is missing" "$err"
GATE="$GATE_WHOLE"

PLAIN="$WORKDIR/plain"; mkdir -p "$PLAIN"
rm -f "$FAKE_LOG/gh-calls"
FAKE_GH_SWITCH="$ON" fire "$PLAIN" 'gh pr ready 12 --repo acme/widget'
check_eq "#5014 R9 a marking by --repo from a folder that is no checkout is refused where that repository's switch is on" "2|$SWITCH_READ" "$rc|$(gh_calls)"
rm -f "$FAKE_LOG/gh-calls"
FAKE_GH_SWITCH="$ON" fire "$REPO" 'gh pr ready 12 --repo other/thing'
check_eq "#5014 R9 the switch asked for is the named repository's, not the folder's" "2|api repos/other/thing/contents/.claude/drafts-until-turn.json -H Accept: application/vnd.github.raw" "$rc|$(gh_calls)"
check "#5014 R9 and the refusal names it" "other/thing's drafts switch" "$err"
rm -f "$FAKE_LOG/gh-calls"
FAKE_GH_SWITCH="$ON" fire "$PLAIN" 'gh pr ready https://github.com/other/thing/pull/12'
check_eq "#5014 R9 a pull request named by its address is read in the repository the address names" "2|api repos/other/thing/contents/.claude/drafts-until-turn.json -H Accept: application/vnd.github.raw" "$rc|$(gh_calls)"
rm -f "$FAKE_LOG/gh-calls"
fire "$PLAIN" "$READY"
check_eq "#5014 R10 a marking that names no repository, from a folder that is no checkout, is refused" "2" "$rc"
check "#5014 R10 as a switch that could not be read, saying what could not" "SWITCH NOT READ: the repository this gh pr ready marks a pull request in could not be read: $PLAIN is not inside a git repository" "$err"
check "#5014 R10 and how to name it" "with --repo <owner>/<name>" "$err"
check_eq "#5014 R10 with nothing asked of GitHub" "" "$(gh_calls)"
fire "$NOSLUG" "$READY"
check "#5014 R10 so is one in a repository origin's address does not name" "SWITCH NOT READ: the repository this gh pr ready marks a pull request in could not be read as <owner>/<name> from origin's address in " "$err"
fire "$REPO" 'gh pr ready 12 --repo ghe.example.com/acme/widget'
check "#5014 R10 and one whose --repo is no <owner>/<name>" "SWITCH NOT READ: the repository this gh pr ready marks a pull request in could not be read as <owner>/<name> from the repository the command names (ghe.example.com/acme/widget)" "$err"
# shellcheck disable=SC2016
fire "$REPO" 'gh pr ready 12 --repo "$SLUG"'
# shellcheck disable=SC2016
check "#5014 R10 or is a word the shell expands" 'could not be read as <owner>/<name> from the repository the command names ($SLUG)' "$err"

# shellcheck disable=SC2016
for c in 'gh pr ready --undo $PR' 'gh pr ready "$@" --undo' 'gh pr ready --undo `cat number`'; do
  FAKE_GH_SWITCH="$ON" fire "$REPO" "$c"
  check_eq "#5014 R11 an --undo beside a word the shell expands is refused where the switch is on: $c" "2" "$rc"
  check "#5014 R11 as one whose --undo cannot be read as gh will get it: $c" "MARKED READY BY HAND: whether this gh pr ready makes a draft cannot be read as gh will get it" "$err"
  check "#5014 R11 with the step that passes: $c" "write the pull request's number out" "$err"
done

rm -f "$FAKE_LOG/gh-calls"
FAKE_GH_SWITCH="$ON" fire "$REPO" 'gh pr create --draft --fill && gh pr ready'
check_eq "#5014 R12 a draft opened and marked ready in one command is refused for the marking" "2" "$rc"
check "#5014 R12 by its case" "MARKED READY BY HAND: " "$err"
rm -f "$FAKE_LOG/gh-calls"
FAKE_GH_SWITCH='{"enabled": false}' fire "$REPO" 'gh pr ready 12 --repo acme/widget; gh pr ready 13 --repo other/thing'
check_eq "#5014 R12 two markings in two repositories ask for each one's switch" "0|2" "$rc|$(gh_calls | grep -c 'drafts-until-turn')"

rm -f "$FAKE_LOG/gh-calls"
HOOK_TESTS_RUNNING=1 REVIEW_BEFORE_PR_BUDGET_SECONDS=4 FAKE_GH_SWITCH_HANG=50 fire "$REPO" "$READY"
check_eq "#5014 R13 a gh that hangs on the switch is refused inside the gate's time" "2" "$rc"
check "#5014 R13 as a switch that could not be read" "SWITCH NOT READ: whether acme/widget opens its pull requests as drafts (.claude/drafts-until-turn.json on its default branch) could not be read: " "$err"
check_not "#5014 R13 and not as the gate's own stop" "RECORD NOT READ" "$err"

for c in 'gh pr ready 12 --repo=' 'gh pr ready 12 --repo ""' 'gh pr ready 12 -R ""' "gh pr ready 12 -R ''" 'gh pr ready 12 -R=' 'gh -R "" pr ready 12'; do
  rm -f "$FAKE_LOG/gh-calls"
  FAKE_GH_SWITCH="$ON" fire "$REPO" "$c"
  check_eq "#5014 R14 a marking whose --repo is empty, which gh reads as none, is judged in the folder's repository: $c" "2|$SWITCH_READ" "$rc|$(gh_calls)"
  check "#5014 R14 and refused there as one made by hand: $c" "MARKED READY BY HAND: this gh pr ready marks a draft ready for review, and acme/widget's drafts switch" "$err"
done

REAL_GIT="$(command -v git)"
cat > "$FAKEBIN/git" <<EOS
#!/usr/bin/env bash
if [ -e "$WORKDIR/git-hold" ] && [ ! -e "$WORKDIR/git-holding" ]; then
  echo \$\$ > "$WORKDIR/git-holding.new"; mv "$WORKDIR/git-holding.new" "$WORKDIR/git-holding"
  t0=\$SECONDS
  while [ -e "$WORKDIR/git-hold" ] && [ \$((SECONDS - t0)) -lt "\${FAKE_HANG_S:-300}" ]; do /bin/sleep 0.1; done
  exit 1
fi
exec "$REAL_GIT" "\$@"
EOS
chmod +x "$FAKEBIN/git"
reset_state; new_tx
: > "$WORKDIR/git-hold"; rm -f "$WORKDIR/git-holding"
NO_CALL_LINE=1 HOOK_TESTS_RUNNING=1 REVIEW_BEFORE_PR_STOP_WHEN="$WORKDIR/git-holding" FAKE_GH_SWITCH='{"enabled": false}' \
  fire "$REPO" 'gh pr ready 12 --repo other/thing && gh pr create --draft --fill'
rm -f "$WORKDIR/git-hold" "$FAKEBIN/git"
check_eq "#5014 R15 an opening stopped after a marking of the same command passed is refused" "2" "$rc"
check "#5014 R15 as the gate's own stop, in the opening" "RECORD NOT READ: review-before-pr-gate.sh stopped itself" "$err"
check_eq "#5014 R15 and its ledger line does not carry the repository the marking named" "RECORD NOT READ	-	-	-" "$(cut -f2- "$LEDGER" 2>/dev/null | tail -n 1)"

printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
