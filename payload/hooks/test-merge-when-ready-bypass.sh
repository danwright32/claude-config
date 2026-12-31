#!/usr/bin/env bash
# Tests for lib/merge-when-ready.sh's bypass merge, the one merge it sends with --admin itself, and
# for sleep mode outranking it (claude-config#3534), with sleep mode's judgement asked through
# lib/sleep-admin-merge.mjs and the rulesets GitHub answered with in
# merge-when-ready-fixtures/review-bypass-2026-11-24. It also holds the stop for an approval GitHub
# reads as gone after the helper's own update (claude-config#4868), a section of its own.
#
# These were section 34 of test-merge-when-ready.sh until claude-config#3572. They added 249 checks
# and about 48 runs of the helper, each a second or more, to a suite that was already near
# run-all-tests.sh's 1,200 second wall limit, and on 2026-11-24 it ran out of time on a slow GitHub
# runner (exit 124), which stopped the config sync between the two Macs. A suite of their own is
# dealt to a part by its own measured cost (L315). Every moved check is as it was there.
#
# The world they run in (the fake gh, the injected clock and sleep, the stub gates and review
# checker, the checkout, the counters and the result line) is lib/merge-when-ready-harness.sh, the
# one place all seven of the helper's suites take it from, so nothing of it is copied here. Nothing
# reaches the network or a real pull request (L2).
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$DIR/lib/merge-when-ready-harness.sh" || {
  echo "FAIL: $(basename "$0"): lib/merge-when-ready-harness.sh is missing, so there is no world to run the helper in. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
mwr_harness_build

# =================================================================================================
# The bypass merge it sends itself (claude-config#3534). On 2026-11-24, in a repository whose
#     ruleset asks for one code owner approval and lets a team bypass it for pull requests, every
#     gate passed and then gh refused the merge: "the base branch policy prohibits the merge". gh
#     refuses a blocked pull request itself unless --admin is passed, and --admin is refused here as
#     an argument (test-merge-when-ready.sh, section 1), so the only way through was a second
#     command sent by hand. Now the helper sends that merge itself, with --admin and the same pin, and only when GitHub's own
#     answers at that moment say the review is the one thing missing and that the account merging
#     may bypass the ruleset asking for it. Anything else, an answer that could not be read
#     included, stops as before, saying the review is missing.
#     The fixtures are the shapes GitHub answered with on 2026-11-24 (the rules in force on a
#     branch, and each ruleset as the account asking is shown it), with every owner, repository,
#     team, name and id replaced by an invented one.
# =================================================================================================
BY_FIX="$DIR/merge-when-ready-fixtures/review-bypass-2026-11-24"
BY_AS='as a bypass of the approving review the ruleset "Owner approves main" requires'
by_state(){   # a green, up to date pull request the base branch's rules block for a missing review
  fresh "$OLD" 0 "$GREEN"
  : > "$ST/policy-blocks"; printf 'REVIEW_REQUIRED' > "$ST/review-decision"
  cp "$BY_FIX/rules.json" "$ST/rules"; cp "$BY_FIX/ruleset-501.json" "$ST/ruleset-501"; cp "$BY_FIX/ruleset-502.json" "$ST/ruleset-502"
}
by_edit(){ jq -c "$2" "$ST/$1" > "$ST/$1.tmp" && mv "$ST/$1.tmp" "$ST/$1"; }   # by_edit <state file> <jq filter>
by_admin(){ count gh-calls 'pr merge .* --admin '; }
# BY_N is the issue a refusal's checks are named for: 3534 everywhere but the section on who opened
# the pull request (claude-config#3571), which sets it and puts it back.
BY_N=3534
by_refused(){   # by_refused <the case> <exit> <output>: a refusal sends no bypass merge and names the review
  check_eq "#$BY_N $1: it stops for a person" "1" "$2"
  check_eq "#$BY_N $1: no bypass merge is sent" "0" "$(by_admin)"
  check_eq "#$BY_N $1: nothing merged" "no" "$( [ -e "$ST/merged" ] && echo yes || echo no)"
  check "#$BY_N $1: it says an approving review is missing" "GitHub refused the merge of #7 at ${OLD:0:7} for main's branch policy: it lacks an approving review GitHub requires" "$3"
  check "#$BY_N $1: and that no bypass merge was sent" "No bypass merge was sent and nothing was merged." "$3"
}

# The review is the one thing missing and the account may bypass its ruleset: merged, as a bypass.
by_state
out="$(run 7 --repo acme/widget --squash --delete-branch --log="$WORKDIR/by.log")"; rc=$?
check_eq "#3534 a merge blocked only for a review the account may bypass merges" "0" "$rc"
check "#3534 said as a bypass of the review, naming the ruleset" "Merged #7 in acme/widget at ${OLD:0:7} $BY_AS. Deleted its branch feat/x." "$out"
check "#3534 and so does its log" "Merged #7 in acme/widget at ${OLD:0:7} $BY_AS" "$(cat "$WORKDIR/by.log")"
check_eq "#3534 the plain merge is tried first, then the bypass merge" "pr merge 7 --repo acme/widget --squash --match-head-commit $OLD|pr merge 7 --repo acme/widget --squash --admin --match-head-commit $OLD" "$(grep '^pr merge' "$ST/gh-calls" | tr '\n' '|' | sed 's/|$//')"
check "#3534 the checks gate is asked about the exact bypass command" "gh pr merge 7 --repo acme/widget --squash --admin --match-head-commit $OLD" "$(cat "$ST/red-gate-payloads")"
check "#3534 it says why it may, in GitHub's own word" "current_user_can_bypass: pull_requests_only" "$out"
check_eq "#3534 every ruleset in force on the branch is read, once each" "rulesets/501 rulesets/502" "$(grep -o 'rulesets/[0-9]*' "$ST/gh-calls" | sort | tr '\n' ' ' | sed 's/ $//')"
check_eq "#3534 the branch is deleted, once" "feat/x" "$(cat "$ST/deleted" 2>/dev/null)"
# A second run finds it merged: nothing more is read about a bypass, and nothing is merged again.
out="$(run 7 --repo acme/widget --squash)"; rc=$?
check_eq "#3534 a second run finds it merged" "0" "$rc"
check "#3534 and says so" "is already merged" "$out"
check_eq "#3534 with no second bypass merge" "1" "$(by_admin)"
check_eq "#3534 and no second read of the rules" "1" "$(count gh-calls 'rules/branches')"

# The REAL checks gate judges the bypass command as it judges the plain one: pinned to the head it
# read green, so the gate that insists on the pin allows it (L52).
by_state
out="$(MWR_RED_GATE="$DIR/block-red-merge.sh" run 7 --repo acme/widget --squash)"; rc=$?
check_eq "#3534 the real block-red-merge.sh allows the pinned bypass merge" "0" "$rc"
check "#3534 and it merges as a bypass" "Merged #7 in acme/widget at ${OLD:0:7} $BY_AS" "$out"
# A bypass command the checks gate refuses is never sent.
by_state; printf 'the checks went red' > "$ST/red-gate-deny-admin"
out="$(run 7 --squash)"; rc=$?
check_eq "#3534 a bypass merge the checks gate refuses stops" "1" "$rc"
check "#3534 in the gate's words" "block-red-merge.sh refused the bypass merge of #7 at ${OLD:0:7}: the checks went red" "$out"
check_eq "#3534 and is not sent" "0" "$(by_admin)"

# Control: a merge nothing blocks reads none of this, and a typed --admin is still refused
# (test-merge-when-ready.sh, section 1).
fresh "$OLD" 0 "$GREEN"
out="$(run 7 --squash)"; rc=$?
check_eq "#3534 control: an ordinary merge merges" "0" "$rc"
check_eq "#3534 control: with no read of the rules" "0" "$(count gh-calls 'rules/branches')"
check_eq "#3534 control: and no bypass merge" "0" "$(by_admin)"
check_not "#3534 control: and is not called a bypass" "bypass" "$out"

# The account may not bypass the ruleset that asks for the review.
by_state; by_edit ruleset-501 '.current_user_can_bypass = "never"'
out="$(run 7 --squash)"; rc=$?
by_refused "an account that may not bypass" "$rc" "$out"
check "#3534 it says the account may not bypass it, naming the ruleset and GitHub's answer" 'the active gh account may not bypass the ruleset "Owner approves main" that requires it (GitHub answers current_user_can_bypass: never)' "$out"
check "#3534 and what to do" "Have it approved, then run the same command again." "$out"

# An answer that cannot be read is never taken as permission.
by_state; by_edit ruleset-501 'del(.current_user_can_bypass)'
out="$(run 7 --squash)"; rc=$?
by_refused "a ruleset that does not say" "$rc" "$out"
check "#3534 it says GitHub did not say" 'GitHub did not say whether the active gh account may bypass the ruleset "Owner approves main"' "$out"
by_state; by_edit ruleset-501 '.current_user_can_bypass = "exempt"'
out="$(run 7 --squash)"; rc=$?
by_refused "an answer it does not know" "$rc" "$out"
by_state; printf 'gh: Server Error (HTTP 502)\n' > "$ST/ruleset-down"
out="$(run 7 --squash)"; rc=$?
by_refused "a ruleset GitHub would not show" "$rc" "$out"
check "#3534 it names the read that failed, and that it was asked again" "could not read ruleset 501 of acme/widget (gh: Server Error (HTTP 502), still failing after 4 tries" "$out"
check "#3534 and that an unread answer is not permission" "an answer that cannot be read is never taken as permission" "$out"
by_state; rm -f "$ST/ruleset-502"
out="$(run 7 --squash)"; rc=$?
by_refused "a ruleset GitHub answers 404 for" "$rc" "$out"
by_state; printf 'gh: Server Error (HTTP 502)\n' > "$ST/rules-down"
out="$(run 7 --squash)"; rc=$?
by_refused "rules GitHub would not list" "$rc" "$out"
check "#3534 it names the list" "could not read the rules in force on main in acme/widget" "$out"
by_state; printf '{"message":"nothing like a list"}' > "$ST/rules"
out="$(run 7 --squash)"; rc=$?
by_refused "an answer that is not a list of rules" "$rc" "$out"
by_state; by_edit rules '. as $r | [range(0; 100) | $r[0]]'
out="$(run 7 --squash)"; rc=$?
by_refused "a list GitHub may have cut short" "$rc" "$out"
check "#3534 it says the list may be cut short" "100 rules or more" "$out"
# A read made again after GitHub failed once is still believed.
by_state; printf 'gh: Server Error (HTTP 502)\n' > "$ST/ruleset-fails"
out="$(run 7 --squash)"; rc=$?
check_eq "#3534 a ruleset read GitHub fails once is asked again, and it merges" "0" "$rc"
check "#3534 as a bypass" "$BY_AS" "$out"

# The review is not simply still to come: nothing about a bypass is read at all.
for decision in CHANGES_REQUESTED APPROVED ""; do
  by_state; printf '%s' "$decision" > "$ST/review-decision"
  out="$(run 7 --squash)"; rc=$?
  check_eq "#3534 a blocked merge whose review reads '$decision' stops" "1" "$rc"
  check "#3534 '$decision': as the merge GitHub refused" "Stopped: gh pr merge did not merge #7 at ${OLD:0:7}: X Pull request acme/widget#7 is not mergeable: the base branch policy prohibits the merge." "$out"
  check "#3534 '$decision': saying how GitHub reads its review" "GitHub reads its review as ${decision:-not required}, not as an approving review still to come" "$out"
  check_eq "#3534 '$decision': no bypass merge is sent" "0" "$(by_admin)"
  check_eq "#3534 '$decision': and the rules are not read" "0" "$(count gh-calls 'rules/branches')"
done

# Every rule asking for a review must be one the account may bypass, and one must be found.
by_state
by_edit rules '. + [.[-1] | .ruleset_id = 503]'
jq -c '.id = 503 | .name = "Second approval" | .current_user_can_bypass = "never"' "$BY_FIX/ruleset-501.json" > "$ST/ruleset-503"
out="$(run 7 --squash)"; rc=$?
by_refused "a second review the account may not bypass" "$rc" "$out"
check "#3534 it names the ruleset it may not bypass" 'may not bypass the ruleset "Second approval" that requires it' "$out"
# Two rulesets ask for a review and the account may bypass both: merged, naming both.
by_state
by_edit rules '. + [.[-1] | .ruleset_id = 503]'
jq -c '.id = 503 | .name = "Second approval"' "$BY_FIX/ruleset-501.json" > "$ST/ruleset-503"
out="$(run 7 --squash)"; rc=$?
check_eq "#3534 two reviews the account may bypass merge" "0" "$rc"
check "#3534 naming both rulesets" 'as a bypass of the approving review the rulesets "Owner approves main" and "Second approval" require' "$out"
by_state; by_edit rules 'map(select(.ruleset_id == 502))'
out="$(run 7 --squash)"; rc=$?
by_refused "a review no ruleset asks for" "$rc" "$out"
check "#3534 it says no ruleset asks for the review" "no ruleset in force on main asks for that review" "$out"
by_state; by_edit rules 'map(if .ruleset_id == 501 then del(.parameters) else . end)'
out="$(run 7 --squash)"; rc=$?
by_refused "a pull request rule with nothing to read" "$rc" "$out"

# The bypass is for the missing review alone: a ruleset the account may bypass must hold nothing
# else a bypass merge would skip, whichever ruleset that is.
by_state; by_edit rules '. + [{"type":"required_status_checks","parameters":{"required_status_checks":[{"context":"deploy preview","integration_id":15368}]},"ruleset_source_type":"Repository","ruleset_source":"acme/widget","ruleset_id":501}]'
out="$(run 7 --squash)"; rc=$?
by_refused "a bypassed ruleset that also requires checks" "$rc" "$out"
check "#3534 it names the rule a bypass would skip, and its ruleset" 'the ruleset "Owner approves main", which the active gh account may bypass, also holds a required_status_checks rule that a bypass merge would skip unjudged' "$out"
by_state; by_edit ruleset-502 '.current_user_can_bypass = "always"'
out="$(run 7 --squash)"; rc=$?
by_refused "another ruleset the account may bypass" "$rc" "$out"
check "#3534 it names that ruleset's rule" 'the ruleset "Protect main", which the active gh account may bypass, also holds a required_status_checks rule' "$out"
by_state; by_edit rules 'map(if .ruleset_id == 501 then .parameters.required_review_thread_resolution = true else . end)'
out="$(run 7 --squash)"; rc=$?
by_refused "a ruleset that also wants conversations resolved" "$rc" "$out"
check "#3534 it says so" 'the ruleset "Owner approves main" also requires every review conversation resolved' "$out"
by_state; by_edit rules 'map(if .ruleset_id == 501 then .parameters.allowed_merge_methods = ["merge"] else . end)'
out="$(run 7 --squash)"; rc=$?
by_refused "a ruleset that does not allow the merge method" "$rc" "$out"
check "#3534 it names the method" 'the ruleset "Owner approves main" does not allow merging by squash' "$out"
# The method is read from the flag as it was passed, short or long.
by_state; by_edit rules 'map(if .ruleset_id == 501 then .parameters.allowed_merge_methods = ["squash", "rebase"] else . end)'
out="$(run 7 -m)"; rc=$?
by_refused "a short flag naming a method the ruleset does not allow" "$rc" "$out"
check "#3534 it names that method" 'the ruleset "Owner approves main" does not allow merging by merge commit' "$out"
by_state; by_edit rules 'map(if .ruleset_id == 501 then .parameters.allowed_merge_methods = ["squash", "rebase"] else . end)'
out="$(run 7 -s)"; rc=$?
check_eq "#3534 a short flag naming a method the ruleset allows merges" "0" "$rc"
check "#3534 as a bypass" "pr merge 7 --repo acme/widget -s --admin --match-head-commit $OLD" "$(cat "$ST/gh-calls")"
# Control: a rule no pull request merge can break, in the ruleset being bypassed, changes nothing.
by_state; by_edit rules '. + [{"type":"deletion","ruleset_source_type":"Repository","ruleset_source":"acme/widget","ruleset_id":501}]'
out="$(run 7 --squash)"; rc=$?
check_eq "#3534 control: a rule a merge cannot break in the bypassed ruleset still merges" "0" "$rc"
check "#3534 control: as a bypass" "$BY_AS" "$out"

# A merge queue is never jumped.
by_state; by_edit rules '. + [{"type":"merge_queue","parameters":{"merge_method":"SQUASH"},"ruleset_source_type":"Repository","ruleset_source":"acme/widget","ruleset_id":502}]'
out="$(run 7 --squash)"; rc=$?
by_refused "a base branch with a merge queue" "$rc" "$out"
check "#3534 it says the queue would be jumped" "main has a merge queue, which a bypass merge would jump" "$out"

# Classic branch protection is nothing a ruleset answers for.
BY_CLASSIC_ON='{"name":"main","protected":true,"protection":{"enabled":true,"required_status_checks":{"enforcement_level":"non_admins","contexts":["tests"],"checks":[]}}}'
by_state; printf '%s' "$BY_CLASSIC_ON" > "$ST/branch-summary"
printf '%s' '{"url":"https://api.github.com/repos/acme/widget/branches/main/protection","required_pull_request_reviews":{"required_approving_review_count":1},"enforce_admins":{"enabled":false}}' > "$ST/classic"
out="$(run 7 --squash)"; rc=$?
by_refused "a branch with classic protection too" "$rc" "$out"
check "#3534 it says classic protection is there" "main also has classic branch protection, which a bypass merge can skip and no ruleset answers for" "$out"
by_state; printf '%s' "$BY_CLASSIC_ON" > "$ST/branch-summary"; : > "$ST/classic-hidden"
out="$(run 7 --squash)"; rc=$?
by_refused "classic protection the account is not shown" "$rc" "$out"
check "#3534 it says that could not be read" "whether main also has classic branch protection could not be read" "$out"
by_state; printf '%s' '{"name":"main"}' > "$ST/branch-summary"
out="$(run 7 --squash)"; rc=$?
by_refused "a branch GitHub does not describe" "$rc" "$out"
by_state; printf 'gh: Server Error (HTTP 502)\n' > "$ST/branch-down"
out="$(run 7 --squash)"; rc=$?
by_refused "a branch GitHub would not show" "$rc" "$out"
# Control: GitHub marking the branch protected, with no classic protection behind it, still merges.
by_state; printf '%s' "$BY_CLASSIC_ON" > "$ST/branch-summary"
out="$(run 7 --squash)"; rc=$?
check_eq "#3534 control: protection that turns out to be the rulesets' own still merges" "0" "$rc"
check "#3534 control: as a bypass" "$BY_AS" "$out"

# The head moves between the gates and the bypass merge: the pin refuses it, and the new head is
# judged afresh, as on the plain path.
by_state; printf '%s\n' "printf '%s' $NEW > \"\$ST/head\"" > "$ST/on-rules-read"
out="$(run 7 --squash)"; rc=$?
check_eq "#3534 a head that moves before the bypass merge merges as the new head" "0" "$rc"
check "#3534 the pin on the old head is refused, and said" "The head moved while it was being merged (GitHub refused the pin on ${OLD:0:7}); judging the new head." "$out"
check "#3534 merged at the new head, as a bypass" "Merged #7 in acme/widget at ${NEW:0:7} $BY_AS" "$out"
check_eq "#3534 the old head was sent as a bypass once, never again" "1" "$(count gh-calls "pr merge 7 .*--admin --match-head-commit $OLD")"
check_eq "#3534 every gate judged the new head before it merged" "yes" "$(grep -q "match-head-commit $NEW" "$ST/review-gate-payloads" && echo yes || echo no)"
check_eq "#3534 and the rules were read again for it" "2" "$(count gh-calls 'rules/branches')"

# GitHub's rate limit and its Something went wrong, answered to the bypass merge, are handled as
# they are for the plain one: nothing merged, so every gate and every reading is asked again.
by_state; printf '%s\n' "$LIMITED" > "$ST/admin-merge-fails"
printf 'HTTP/2.0 200 OK\r\n\r\n{"resources":{"core":{"limit":5000,"remaining":4989,"reset":1003600},"graphql":{"limit":5000,"remaining":4900,"reset":1003600}}}\n' > "$ST/probe"
out="$(run 7 --squash)"; rc=$?
check_eq "#3534 a bypass merge refused for the rate limit merges once it lifts" "0" "$rc"
check "#3534 said as a rate limit" "GitHub refused the merge of #7 for its rate limit" "$out"
check_eq "#3534 two bypass merges, a pause apart" "2" "$(by_admin)"
check_not "#3534 a rate limit is not a stop" "Stopped" "$out"
by_state; printf '%s\n' "$LIMITED" > "$ST/rules-fails"
printf 'HTTP/2.0 200 OK\r\n\r\n{"resources":{"core":{"limit":5000,"remaining":4989,"reset":1003600},"graphql":{"limit":5000,"remaining":4900,"reset":1003600}}}\n' > "$ST/probe"
out="$(run 7 --squash)"; rc=$?
check_eq "#3534 a rules read refused for the rate limit is made again after the pause, and it merges" "0" "$rc"
check "#3534 said as a rate limit on that read" "GitHub refused reading the rules in force on main in acme/widget for its rate limit" "$out"
check_eq "#3534 with one bypass merge" "1" "$(by_admin)"
by_state; printf '%s\n' "$WRONG" > "$ST/admin-merge-fails"
out="$(run 7 --squash)"; rc=$?
check_eq "#3534 a bypass merge GitHub answers Something went wrong merges on the next try" "0" "$rc"
check "#3534 the retry is said" "GitHub answered the merge of #7 at ${OLD:0:7} with Something went wrong (try 1 of 3" "$out"
check_eq "#3534 after the 2 minute wait" "1" "$(count sleeps '^120$')"
check_eq "#3534 the checks gate judged each bypass command" "2" "$(grep -c -- ' --admin ' "$ST/red-gate-payloads")"
by_state; printf '%s\n%s\n%s\n%s\n' "$WRONG" "$WRONG" "$WRONG" "$WRONG" > "$ST/admin-merge-fails"
out="$(run 7 --squash)"; rc=$?
check_eq "#3534 a bypass merge GitHub keeps answering Something went wrong stops" "1" "$rc"
check_eq "#3534 after three tries" "3" "$(by_admin)"
check "#3534 naming the error and the tries" "with Something went wrong 3 times, 2m apart" "$out"

# GitHub refuses the bypass itself, whatever was read: it stops in GitHub's words, nothing merged.
by_state; printf 'GraphQL: Repository rule violations found. At least 1 approving review is required by reviewers with write access. (mergePullRequest)\n' > "$ST/bypass-denied"
out="$(run 7 --squash)"; rc=$?
check_eq "#3534 a bypass merge GitHub refuses stops" "1" "$rc"
check "#3534 saying it was sent as a bypass, with GitHub's refusal" "Stopped: GitHub did not merge #7 at ${OLD:0:7} $BY_AS: GraphQL: Repository rule violations found." "$out"
check_eq "#3534 one bypass merge, not tried again" "1" "$(by_admin)"
check_eq "#3534 and nothing merged" "no" "$( [ -e "$ST/merged" ] && echo yes || echo no)"

# Whether an account may bypass is GitHub's answer about the account ASKING, so every ruleset is
# read as the account the merge is made as, never the one that happened to read the pull request.
by_person(){ jq -nc --arg l "$1" '{id: "U_kgDOinvented", is_bot: false, login: $l, name: ""}'; }   # a person, as gh prints an author
by_author(){ printf '%s' "$1" > "$ST/author"; }   # by_author <who opened the pull request, as JSON>
by_state; printf 'reader\nwriter\n' > "$ST/accounts"; printf READ > "$ST/perm-reader"; by_author "$(by_person writer)"
out="$(run 7 --squash)"; rc=$?
check_eq "#3534 a merge made as a second account merges as a bypass" "0" "$rc"
check_eq "#3534 every ruleset was read as the account that merges" "writer" "$(sort -u "$ST/ruleset-asked" | tr '\n' ' ' | sed 's/ $//')"
check_eq "#3534 and the bypass merge was made as it" "writer" "$(tail -n 1 "$ST/merge-as")"
check "#3534 which the line names" "which writer may bypass" "$out"

# =================================================================================================
# The bypass merge is sent only for a pull request the merging account opened (claude-config#3571).
#     Until this the helper never read who opened the pull request, so it sent the bypass for
#     whatever pull request it was run on: in a repository whose ruleset exists so that other
#     people's pull requests wait for the owner's approval, a run on a teammate's or a bot's pull
#     request merged it with no approval, and the only thing in the way was a session not running
#     the helper there (L27). A pull request from anyone else never needs the bypass: the owner can
#     approve it, and the plain merge then goes through.
#     Who opened it is read in the read back that says its state, head and review. Who merges is
#     GitHub's own answer for the token the merge is sent with, since that is the account GitHub
#     will record as merging: the name gh holds for an account is what was true when it signed in,
#     and with no account named the merge goes out as whichever account is active at that moment.
#     So the token is taken once, GitHub is asked whose it is, and the bypass merge is sent with
#     that same token. An author or a login that cannot be read is never taken as a match (L42).
# =================================================================================================
BY_N=3571
BY_ELSE="Have it approved, then run the same command again."
by_users(){ count gh-calls '^api user$'; }   # how often GitHub was asked whose token it is

# Its own pull request: the bypass is sent as before, and the line says who opened it.
by_state
out="$(run 7 --squash)"; rc=$?
check_eq "#3571 a pull request the merging account opened merges as a bypass, as before" "0" "$rc"
check "#3571 its own pull request: as a bypass" "Merged #7 in acme/widget at ${OLD:0:7} $BY_AS" "$out"
# The same read back names the merge commit and when it merged (claude-config#4770), for the merge
# line's ledger, so the ledger costs no call of its own.
check_eq "#3571 its own pull request: who opened it is read in the read back that says its state, head and review" "yes" "$(grep -qx 'pr view 7 --repo acme/widget --json state,headRefOid,reviewDecision,author,mergeCommit,mergedAt' "$ST/gh-calls" && echo yes || echo no)"
check_eq "#4770 every read back is that one view, so the merge commit costs no read of its own" "0" "$(grep 'pr view 7 --repo acme/widget --json state,headRefOid' "$ST/gh-calls" | grep -c -v 'author,mergeCommit,mergedAt$')"
check_eq "#3571 its own pull request: GitHub is asked once whose token the merge is sent with" "1" "$(by_users)"
check "#3571 its own pull request: the line says who opened it" "#7 was opened by active, the account this merge is made as." "$out"

# Someone else's: it waits for the review, and nothing about the rules is read.
by_state; by_author "$(by_person teammate)"
out="$(run 7 --squash)"; rc=$?
by_refused "a pull request someone else opened" "$rc" "$out"
check "#3571 a pull request someone else opened: it says who opened it and who would merge it" "#7 was opened by someone else (teammate, where this merge would be made as active), so it waits for that review" "$out"
check "#3571 a pull request someone else opened: and what to do" "$BY_ELSE" "$out"
check_eq "#3571 a pull request someone else opened: it is refused before the rules are read" "0" "$(count gh-calls 'rules/branches')"

# A bot is someone else, whatever it is called.
by_state; by_author '{"is_bot":true,"login":"app/dependabot"}'
out="$(run 7 --squash)"; rc=$?
by_refused "a pull request a bot opened" "$rc" "$out"
check "#3571 a pull request a bot opened: it says a bot opened it" "#7 was opened by someone else (app/dependabot, a bot), so it waits for that review" "$out"
check "#3571 a pull request a bot opened: and what to do" "$BY_ELSE" "$out"
by_state; by_author '{"is_bot":true,"login":"active"}'
out="$(run 7 --squash)"; rc=$?
by_refused "a bot carrying the merging account's own name" "$rc" "$out"
check "#3571 a bot carrying the merging account's own name: it is still a bot" "(active, a bot)" "$out"

# An author GitHub's answer does not name is never taken as a match: none at all, one with no
# login, one that does not say whether it is a bot, and an answer of another shape.
for au in 'null' '{"id":"","is_bot":false,"login":"","name":""}' '{"login":"active"}' '{"is_bot":"false","login":"active"}' '"active"'; do
  by_state; by_author "$au"
  out="$(run 7 --squash)"; rc=$?
  by_refused "an author GitHub does not name, $au" "$rc" "$out"
  check "#3571 an author GitHub does not name, $au: it says so" "GitHub's answer did not say who opened #7 (author: ${au:0:120}), so whether the active gh account opened it is not known, and an answer that cannot be read is never taken as permission" "$out"
  check "#3571 an author GitHub does not name, $au: and what to do" "Run the same command again once GitHub answers, or have it approved first." "$out"
  check_eq "#3571 an author GitHub does not name, $au: nothing more is asked of GitHub about a bypass" "0 0" "$(by_users) $(count gh-calls 'rules/branches')"
done

# Nor is a login that cannot be read: GitHub not answering, an answer naming none, and no token.
by_state; printf 'gh: Server Error (HTTP 502)\n' > "$ST/user-down"
out="$(run 7 --squash)"; rc=$?
by_refused "a login GitHub would not give" "$rc" "$out"
check "#3571 a login GitHub would not give: it names the read that failed, and that it was asked again" "could not read GitHub's login for the active gh account (gh: Server Error (HTTP 502), still failing after 4 tries" "$out"
check "#3571 a login GitHub would not give: and that an unread answer is not permission" "so whether it opened #7 is not known, and an answer that cannot be read is never taken as permission" "$out"
for ans in '{"message":"Requires authentication","status":"401"}' '{"login":""}' '{"login":17}' '[]'; do
  by_state; printf '%s' "$ans" > "$ST/user-answer"
  out="$(run 7 --squash)"; rc=$?
  by_refused "an answer naming no login, $ans" "$rc" "$out"
  check "#3571 an answer naming no login, $ans: it says so" "GitHub's answer for the active gh account named no login (${ans:0:200}), so whether it opened #7 is not known" "$out"
done
by_state; : > "$ST/token-empty"
out="$(run 7 --squash)"; rc=$?
by_refused "no token to ask GitHub with" "$rc" "$out"
check "#3571 no token to ask GitHub with: it says so" "gh gave no token for the active gh account, so which account the merge would be made as could not be asked of GitHub" "$out"
check_eq "#3571 no token to ask GitHub with: so GitHub is not asked as some other account" "0" "$(by_users)"
# A read made again after GitHub failed once is still believed, and a rate limit is waited out.
by_state; printf 'gh: Server Error (HTTP 502)\n' > "$ST/user-fails"
out="$(run 7 --squash)"; rc=$?
check_eq "#3571 a login read GitHub fails once is asked again, and it merges" "0" "$rc"
check "#3571 a login read GitHub fails once: as a bypass" "$BY_AS" "$out"
by_state; printf '%s\n' "$LIMITED" > "$ST/user-fails"
printf 'HTTP/2.0 200 OK\r\n\r\n{"resources":{"core":{"limit":5000,"remaining":4989,"reset":1003600},"graphql":{"limit":5000,"remaining":4900,"reset":1003600}}}\n' > "$ST/probe"
out="$(run 7 --squash)"; rc=$?
check_eq "#3571 a login read refused for the rate limit is made again after the pause, and it merges" "0" "$rc"
check "#3571 a login read refused for the rate limit: said as a rate limit on that read" "GitHub refused reading GitHub's login for the active gh account for its rate limit" "$out"
check_eq "#3571 a login read refused for the rate limit: with one bypass merge" "1" "$(by_admin)"

# The account compared is the one the merge is MADE as, never the one that read the pull request.
# Here reader, the active account, can only read the repository and opened the pull request, and
# writer is the account every write is made as.
by_state; printf 'reader\nwriter\n' > "$ST/accounts"; printf READ > "$ST/perm-reader"; by_author "$(by_person reader)"
out="$(run 7 --squash)"; rc=$?
by_refused "a pull request the account that only read it opened" "$rc" "$out"
check "#3571 a pull request the account that only read it opened: it names both accounts" "#7 was opened by someone else (reader, where this merge would be made as writer), so it waits for that review" "$out"
check_eq "#3571 a pull request the account that only read it opened: GitHub was asked as the account that merges" "writer" "$(cat "$ST/user-asked")"
# And it is GitHub's login for that account's token, not the name gh holds for the account, which
# is only what it was called when it signed in.
by_state; printf 'reader\nwriter\n' > "$ST/accounts"; printf READ > "$ST/perm-reader"; by_author "$(by_person writer)"; printf 'writer-renamed' > "$ST/login-writer"
out="$(run 7 --squash)"; rc=$?
by_refused "an account GitHub now calls something else" "$rc" "$out"
check "#3571 an account GitHub now calls something else: it names GitHub's login for it" "#7 was opened by someone else (writer, where this merge would be made as writer-renamed), so it waits for that review" "$out"
by_state; printf 'reader\nwriter\n' > "$ST/accounts"; printf READ > "$ST/perm-reader"; by_author "$(by_person writer-renamed)"; printf 'writer-renamed' > "$ST/login-writer"
out="$(run 7 --squash)"; rc=$?
check_eq "#3571 a pull request opened under the login GitHub now gives the account merges" "0" "$rc"
check_eq "#3571 a pull request opened under the login GitHub now gives the account: made as that account" "writer" "$(tail -n 1 "$ST/merge-as")"

# The bypass merge is sent with the very token GitHub was asked about. Here alice is active and
# opened the pull request, and another session switches gh to bob while the checks gate is asked
# about the bypass command: the merge still goes out as alice, never as whoever is active by then.
by_state; printf 'alice\nbob\n' > "$ST/accounts"; by_author "$(by_person alice)"
printf '%s' "printf 'bob\\nalice\\n' > \"\$ST/accounts\"" > "$ST/on-red-gate-admin"
out="$(run 7 --squash)"; rc=$?
check_eq "#3571 gh's active account switched before the send: it merges" "0" "$rc"
check_eq "#3571 gh's active account switched before the send: the switch happened, so bob is active by then" "bob" "$(head -1 "$ST/accounts")"
check_eq "#3571 gh's active account switched before the send: the bypass merge is made as the account whose login was compared" "alice" "$(tail -n 1 "$ST/merge-as")"
check_eq "#3571 gh's active account switched before the send: which is the one GitHub was asked about" "alice" "$(cat "$ST/user-asked")"

by_state; printf '%s' '{"enabled": true}' > "$ST/dut"
cat > "$ST/steal.sh" <<EOS
. "$DIR/lib/shared-turn.sh"; SHARED_TURN_HOST=other-mac
st_open acme/widget "$WORKDIR/offline/acme/widget.git" "$WORKDIR/steal-mac" || exit 2
st_read 1 0; ST_MY_HOLDER="#9 from the other Mac"; ST_MY_TTL=600; ST_MY_SINCE=1; ST_MY_KEY=stolen
n="\$(st__commit 1)"; st__move "\$ST_SHA" "\$n"; st_close
EOS
printf 'bash "%s"' "$ST/steal.sh" > "$ST/on-red-gate-admin"
out="$(MWR_MAX_POLLS=2 run 7 --squash)"; rc=$?
check_eq "#5018 p4: a lease taken over while the bypass merge was asked about sends no bypass merge" "0" "$(by_admin)"
check "#5018 p4: and says the renewal just before that merge found it taken over" "Did not merge #7: the turn both Macs share to merge in acme/widget is no longer its own" "$out"
rm -f "$ST/dut" "$ST/steal.sh" "$ST/on-red-gate-admin"; rm -rf "$WORKDIR/steal-mac"
BY_N=3534

# SLEEP MODE OUTRANKS THE BYPASS (Dan, 2026-11-24: "Respect sleep mode first"). The bypass merge is made
# inside the helper, where no hook sees it, so while this Mac is asleep the helper asks sleep mode's
# own judgement of an admin merge in that repository tonight, at the moment of the bypass, and
# sends it only where that allows one. The judgement is the scope modes mod's (readSleep and
# adminMergeNightRefusal), asked through lib/sleep-admin-merge.mjs under node, so no rule of it is
# written a second time here or in the helper. Every case above ran with no sleep record (the
# suite's CLAUDE_SLEEP_RECORD names none), which is sleep mode off. Here the record is one of this
# boot, as a fixed sysctl prints it, ending long after the suite's clock (1000000 s, which is
# 1000000000 ms, the unit the record keeps its end in).
BY_ENTRY="$DIR/lib/sleep-admin-merge.mjs"
BY_SLEEP="$WORKDIR/by-sleep"; BY_REC="$BY_SLEEP/current.json"; mkdir -p "$BY_SLEEP/bin" "$BY_SLEEP/no-node"
BY_BOOT='{ sec = 1700000000, usec = 0 } Tue Nov 14 17:13:20 2023'
BY_SESSION='11111111-2222-3333-4444-555555555555'
printf '#!/usr/bin/env bash\ncase "$*" in\n  "-n kern.boottime") echo "%s" ;;\n  "-n kern.bootsessionuuid") echo "%s" ;;\n  *) exit 1 ;;\nesac\n' "$BY_BOOT" "$BY_SESSION" > "$BY_SLEEP/bin/sysctl"
# A node that cannot run the mod's judgement, as one too old to read its TypeScript answers.
printf '#!/usr/bin/env bash\necho "TypeError [ERR_UNKNOWN_FILE_EXTENSION]: Unknown file extension .ts" >&2\nexit 1\n' > "$BY_SLEEP/no-node/node"
chmod +x "$BY_SLEEP/bin/sysctl" "$BY_SLEEP/no-node/node"
by_night(){   # by_night <the night's lists, as JSON> [<when it ends, in ms>]: the record of a sleep of this boot
  jq -nc --argjson repos "$1" --argjson until "${2:-2000000000000}" --arg session "$BY_SESSION" '{v: 1, generation: "g", since: 1, until: $until, night: "2026-11-24", bootTime: 1700000000, bootSession: $session, report: "r", startedBy: {sessionId: "s", cwd: "/"}, workers: [], placeBefore: "home", repos: $repos}' > "$BY_REC"
}
by_lists(){ jq -nc --argjson e "$1" '{mayDeploy: [], mergeOnly: [$e], closed: []}'; }   # by_lists <one mergeOnly entry>
# What sleep mode answers for acme/widget at the suite's clock, asked of the entry directly: its verdict and why.
by_verdict(){ node --experimental-strip-types --no-warnings "$BY_ENTRY" "$BY_REC" acme/widget 1000000000 "$BY_BOOT" "${1:-$BY_SESSION}" 2>&1 | jq -r '[.verdict, (.why // "")] | join(": ")' 2>&1; }
by_asleep(){ PATH="$BY_SLEEP/bin:$PATH" CLAUDE_SLEEP_RECORD="$BY_REC" run "$@"; }
BY_OPTED='{"repo":"acme/widget","mergeDeploys":false,"adminMerge":"green-pinned"}'
BY_PLAIN='{"repo":"acme/widget","mergeDeploys":false}'
BY_DEPLOYS='{"repo":"acme/widget","mergeDeploys":true}'
BY_SLEEP_NO="sleep mode is on and does not allow a merge past that review in acme/widget tonight (sleep mode will not admin merge a PR in acme/widget"

# Asleep, in a repository whose entry allows an admin merge tonight: sent, and said.
by_state; by_night "$(by_lists "$BY_OPTED")"
out="$(by_asleep 7 --squash)"; rc=$?
check_eq "#3534 asleep, where sleep mode allows an admin merge tonight, the bypass merge merges" "0" "$rc"
check "#3534 asleep and allowed: as a bypass" "Merged #7 in acme/widget at ${OLD:0:7} $BY_AS" "$out"
check "#3534 asleep and allowed: it says sleep mode allows it" "Sleep mode is on, and it allows a merge past an approving review in acme/widget tonight" "$out"
check_eq "#3534 asleep and allowed: said once, though sleep mode is asked twice" "1" "$(printf '%s\n' "$out" | grep -c 'Sleep mode is on, and it allows')"
check_eq "#3534 asleep and allowed: one bypass merge" "1" "$(by_admin)"

by_state; by_night "$(by_lists "$BY_DEPLOYS")"
out="$(by_asleep 7 --squash)"; rc=$?
by_refused "asleep, where a merge deploys" "$rc" "$out"
check "#3534 asleep, where a merge deploys: it says sleep mode does not allow it there, in sleep mode's words" "$BY_SLEEP_NO, where a merge deploys, so it is never merged overnight)" "$out"
check "#3534 asleep, where a merge deploys: and what to do" "Have it approved, or run the same command again once sleep mode is off." "$out"
check_eq "#3534 asleep, where a merge deploys: only the plain merge was sent" "1" "$(count gh-calls '^pr merge')"

# The same lists once the sleep has ended (its record still there, as it is until a session moves it
# aside): sleep mode is off, so the bypass merge is sent as it was before this.
by_state; by_night "$(by_lists "$BY_DEPLOYS")" 999999999
out="$(by_asleep 7 --squash)"; rc=$?
check_eq "#3534 a sleep that has ended is sleep mode off: the bypass merge merges" "0" "$rc"
check "#3534 a sleep that has ended: as a bypass" "Merged #7 in acme/widget at ${OLD:0:7} $BY_AS" "$out"
check_not "#3534 a sleep that has ended: and nothing is said about sleep mode" "leep mode" "$out"

# A record that cannot be read is never taken as permission, nor as sleep mode being off.
by_state; printf '{"v":1,' > "$BY_REC"
out="$(by_asleep 7 --squash)"; rc=$?
by_refused "a sleep record that cannot be read" "$rc" "$out"
check "#3534 a sleep record that cannot be read: it says so, with why" "sleep mode's record on this Mac could not be read (the sleep record is not JSON), so whether it allows a merge past that review in acme/widget tonight is not known, and an answer that cannot be read is never taken as permission" "$out"
check "#3534 a sleep record that cannot be read: and what to do" "Run the same command again once that can be read or sleep mode is off, or have it approved first." "$out"

# Nor is a judgement that could not be run: a record is there, and node cannot ask the mod about it.
by_state; by_night "$(by_lists "$BY_OPTED")"
out="$(PATH="$BY_SLEEP/no-node:$PATH" by_asleep 7 --squash)"; rc=$?
by_refused "sleep mode's judgement cannot be run" "$rc" "$out"
check "#3534 sleep mode's judgement cannot be run: it says so, with what node answered" "what sleep mode allows in acme/widget tonight could not be asked of the scope modes mod (node exited 1: TypeError [ERR_UNKNOWN_FILE_EXTENSION]: Unknown file extension .ts), and an answer that cannot be read is never taken as permission" "$out"

# A sleep that begins while the checks gate is asked about the bypass command, after bypass_judge
# found this Mac awake. The gate reads GitHub under a budget of its own, so sleep mode is asked
# again as the very last thing before the merge is sent, and the sleep is seen.
by_state; by_night "$(by_lists "$BY_DEPLOYS")"; mv "$BY_REC" "$BY_SLEEP/next.json"
printf 'cp "%s" "%s"' "$BY_SLEEP/next.json" "$BY_REC" > "$ST/on-red-gate-admin"
out="$(by_asleep 7 --squash)"; rc=$?
by_refused "a sleep that begins while the checks gate is asked" "$rc" "$out"
check "#3534 a sleep that begins while the checks gate is asked: it says sleep mode does not allow it there" "$BY_SLEEP_NO, where a merge deploys, so it is never merged overnight" "$out"
check_eq "#3534 a sleep that begins while the checks gate is asked: the gate had been asked about the bypass command, so the first ask found this Mac awake" "1" "$(grep -c -- ' --admin ' "$ST/red-gate-payloads")"

# With no HOME there is nowhere to look for the record, which is not the same as there being none.
by_state
out="$(HOME="" CLAUDE_SLEEP_RECORD="" run 7 --squash)"; rc=$?
by_refused "no HOME folder to look for sleep mode's record under" "$rc" "$out"
check "#3534 no HOME folder: it says so" "this run has no HOME folder to look for sleep mode's record under, so whether sleep mode allows a merge past that review in acme/widget tonight is not known" "$out"

# What sleep mode answers for every other night, asked of the entry directly: one run of node each,
# not a whole run of the helper (L298). The helper sends the bypass merge on `awake` and `allowed`
# alone, which the runs above and the weakened helper prove; these prove which nights get which.
by_night "$(by_lists "$BY_OPTED")"
check_eq "#3534 sleep mode's answer: an entry with adminMerge green-pinned whose merge does not deploy" "allowed: " "$(by_verdict)"
check_eq "#3534 sleep mode's answer: a record of another boot is not this sleep" "awake: other-boot" "$(by_verdict 99999999-2222-3333-4444-555555555555)"
by_night "$(by_lists "$BY_PLAIN")"
check_eq "#4583 sleep mode's answer: a merge only entry with no setting of its own" "allowed: " "$(by_verdict)"
by_night "$(by_lists '{"repo":"acme/widget","mergeDeploys":true,"adminMerge":"green-pinned"}')"
check_eq "#3534 sleep mode's answer: where a merge deploys" "refused: admin merge a PR in acme/widget, where a merge deploys, so it is never merged overnight" "$(by_verdict)"
by_night "$(by_lists '{"repo":"acme/widget","mergeDeploys":true,"deployingMerge":"green-pinned","deployChecks":["Deploy app"]}')"
check_eq "#4920 sleep mode's answer: where a merge deploys and the entry says deployingMerge green-pinned" "allowed: " "$(by_verdict)"
by_night "$(by_lists '{"repo":"acme/widget","mergeDeploys":true,"deployingMerge":"always"}')"
check_eq "#4920 sleep mode's answer: any other deployingMerge is not the setting" "refused: admin merge a PR in acme/widget, where a merge deploys, so it is never merged overnight" "$(by_verdict)"
by_night "$(by_lists '{"repo":"acme/widget","mergeDeploys":"unknown","adminMerge":"green-pinned"}')"
check_eq "#3534 sleep mode's answer: where whether a merge deploys is not recorded" "refused: admin merge a PR in acme/widget, where whether a merge deploys is not recorded, so it is never merged overnight" "$(by_verdict)"
by_night "$(jq -nc --argjson e "$BY_OPTED" '{mayDeploy: [], mergeOnly: [$e], closed: [{repo: "acme/widget", why: "the question about acme/widget was left unanswered at bedtime"}]}')"
check_eq "#3534 sleep mode's answer: a repository closed for the night" "refused: admin merge a PR in acme/widget, and the question about acme/widget was left unanswered at bedtime, so tonight it neither merges nor deploys" "$(by_verdict)"
by_night "$(by_lists '{"repo":"acme/other","mergeDeploys":false,"adminMerge":"green-pinned"}')"
check_eq "#3534 sleep mode's answer: a repository on neither list" "refused: admin merge a PR in acme/widget, and acme/widget is on neither list in mods/sleep-repos.local.json, so tonight it neither merges nor deploys" "$(by_verdict)"
by_night '{"mayDeploy": ["acme/widget"], "mergeOnly": [], "closed": []}'
check_eq "#4583 sleep mode's answer: a repository that may deploy allows an admin merge" "allowed: " "$(by_verdict)"
by_night '{"mayDeploy": [], "mergeOnly": "acme/widget"}'
check_eq "#3534 sleep mode's answer: lists that are not the shape expected" "refused: admin merge a PR in acme/widget, and the sleep record carries no merge and deploy lists, so tonight it neither merges nor deploys" "$(by_verdict)"
by_night null
check_eq "#3534 sleep mode's answer: a record with no lists" "refused: admin merge a PR in acme/widget, and the sleep record carries no merge and deploy lists, so tonight it neither merges nor deploys" "$(by_verdict)"
printf '{"v":1,"bootTime":1700000000}' > "$BY_REC"
check_eq "#3534 sleep mode's answer: a record naming no end" "unreadable: the sleep record names no end" "$(by_verdict)"
rm -f "$BY_REC"
check_eq "#3534 sleep mode's answer: no record" "awake: none" "$(by_verdict)"

# =================================================================================================
# An approval gone since this run's own update stops the run at once, unless it opened it (#4868).
# =================================================================================================
AD_SOMEONE='{"id":"U_kgDOsomeone","is_bot":false,"login":"someone","name":""}'
ad_state(){   # ad_state <decision after the update>: approved, one commit behind, someone else's
  fresh "$OLD" 1 "$GREEN"
  printf 'APPROVED' > "$ST/review-decision"; printf '%s' "$AD_SOMEONE" > "$ST/author"
  printf '%s\n' "$NEW" > "$ST/next-heads"
  printf 'printf %%s %q > "$ST/review-decision"' "$1" > "$ST/on-update"
}
ad_turns(){ grep -l -x 'pr 7' "$MWR_TURN_DIR"/acme/widget/[0-9]* 2>/dev/null | wc -l | tr -d ' '; }
# How many reads of the pull request came after the update, one a look.
AD_LOOKS_AWK='$1 > u { n++ } END { print n + 0 }'
ad_looks(){ awk -v u="$(head -1 "$ST/update-times")" "$AD_LOOKS_AWK" "$ST/view-times"; }
# The new head's checks turn green at a sleep once <n> reads have come since the update.
ad_green_after(){
  local i step
  step="$(printf '[ "$(awk -v u="$(head -1 "$ST/update-times")" %q "$ST/view-times")" -ge %s ] && printf %%s %q > "$ST/rollup"' "$AD_LOOKS_AWK" "$1" "$GREEN")"
  for i in $(seq 1 40); do printf '%s\n' "$step" >> "$ST/on-sleep"; done
}
AD_STOP="GitHub has read its review as REVIEW_REQUIRED at head ${NEW:0:7} at two looks since this run updated it with main, where it read APPROVED before"

# The approval is gone after the update, the checks of the new head still running: it stops at the
# second look that reads it so, not after the checks and the merge's refusal.
ad_state REVIEW_REQUIRED; : > "$ST/policy-blocks"
out="$(run 7 --repo acme/widget --squash)"; rc=$?
check_eq "#4868 an approval gone since the update stops for a person" "1" "$rc"
check "#4868 it says so, naming the new head" "$AD_STOP" "$out"
check "#4868 and who opened it, which is why no bypass is made" "#7 was opened by someone, not by the active gh account this merge is made as" "$out"
check "#4868 and that its place in the merge line is given up" "Its place in the merge line is given up." "$out"
check "#4868 and what to do" "Have it approved again, then run the same command again. Nothing was merged." "$out"
check_not "#4868 it claims only what it read, never that the update dropped it" "the update dropped" "$out"
check_eq "#4868 one update was made" "1" "$(count gh-calls 'pr update-branch 7')"
check_eq "#4868 no merge was sent" "0" "$(count gh-calls 'pr merge')"
check_eq "#4868 it stopped at the second look after the update" "2" "$(ad_looks)"
check_eq "#4868 its ticket in the line is gone" "0" "$(ad_turns)"

# One read of REVIEW_REQUIRED, then APPROVED again at the next look: a moment's answer stops nothing.
ad_state APPROVED; printf 'REVIEW_REQUIRED\n' > "$ST/review-next.after"
printf '; cp "$ST/review-next.after" "$ST/review-next"' >> "$ST/on-update"
printf '%s' "$PENDING" > "$ST/rollup-after-update"; ad_green_after 2
out="$(run 7 --squash)"; rc=$?
check_eq "#4868 a REVIEW_REQUIRED read once, then APPROVED, merges" "0" "$rc"
check "#4868 read once: the new head is the one merged" "--match-head-commit $NEW" "$(grep 'pr merge' "$ST/gh-calls")"
check_eq "#4868 read once: the moment's answer was spent" "" "$(cat "$ST/review-next")"
check_not "#4868 read once: not stopped for the review" "Stopped" "$out"

# A bot opened it: someone else whatever its login, so it stops without asking GitHub who merges.
ad_state REVIEW_REQUIRED; printf '%s' '{"is_bot":true,"login":"app/renovate"}' > "$ST/author"
out="$(run 7 --squash)"; rc=$?
check_eq "#4868 a bot's pull request whose approval is gone stops" "1" "$rc"
check "#4868 a bot's: said as a bot" "#7 was opened by app/renovate, a bot" "$out"
check_eq "#4868 a bot's: with no read of who merges" "0" "$(count gh-calls '^api user')"

# The approval is still there after the update: it goes on and merges, saying nothing about it.
ad_state APPROVED; printf '%s' "$GREEN" > "$ST/rollup-after-update"
out="$(run 7 --squash)"; rc=$?
check_eq "#4868 an approval still there after the update merges" "0" "$rc"
check "#4868 still approved: the new head is the one merged" "--match-head-commit $NEW" "$(grep 'pr merge' "$ST/gh-calls")"
check_not "#4868 still approved: nothing said about the review" "REVIEW_REQUIRED" "$out"

# A policy that asks for no approval: GitHub reads no decision before or after, and nothing changes.
ad_state ""; printf '' > "$ST/review-decision"; printf '%s' "$GREEN" > "$ST/rollup-after-update"
out="$(run 7 --squash)"; rc=$?
check_eq "#4868 a policy needing no approval merges after its update" "0" "$rc"
check_not "#4868 no approval needed: nothing said about the review" "the review" "$out"
# Approved before, and no decision after, as GitHub answers where no rule asks for one.
ad_state ""; printf '%s' "$GREEN" > "$ST/rollup-after-update"
out="$(run 7 --squash)"; rc=$?
check_eq "#4868 approved, then no decision after the update: merges" "0" "$rc"
check_not "#4868 no decision after: not stopped for the review" "REVIEW_REQUIRED" "$out"

# A decision that cannot be read is unknown, said as such, and never stops the merge on its own.
ad_state REVIEW_REQUIRED; printf '%s' "$GREEN" > "$ST/rollup-after-update"
printf 'printf %%s REVIEW_REQUIRED > "$ST/review-decision"; printf 99 > "$ST/review-absent"' > "$ST/on-update"
out="$(run 7 --squash)"; rc=$?
check_eq "#4868 a decision that cannot be read merges" "0" "$rc"
check "#4868 unreadable: it says the decision is unknown" "GitHub's answer for #7 at head ${NEW:0:7} did not say how it reads the review, so whether the approval it had before this run's update is still there is unknown. It goes on, and reads it again at the next look." "$out"
check_eq "#4868 unreadable: said once for the head, not at every look" "1" "$(printf '%s\n' "$out" | grep -c 'did not say how it reads the review')"
# Read again at the next look: unreadable once, then GitHub answers REVIEW_REQUIRED, and it stops.
ad_state REVIEW_REQUIRED
printf 'printf %%s REVIEW_REQUIRED > "$ST/review-decision"; printf 1 > "$ST/review-absent"' > "$ST/on-update"
out="$(run 7 --squash)"; rc=$?
check_eq "#4868 unreadable, then read: it stops once read so at two looks" "1" "$rc"
check "#4868 unreadable, then read: said first as unknown" "did not say how it reads the review" "$out"
check "#4868 unreadable, then read: then as gone" "$AD_STOP" "$out"
check_eq "#4868 unreadable, then read: at the third look" "3" "$(ad_looks)"
check_eq "#4868 unreadable, then read: no merge was sent" "0" "$(count gh-calls 'pr merge')"
# A read of the pull request that fails after the update is retried, never read as no approval.
ad_state REVIEW_REQUIRED
printf '; printf "%%s\\n" %q > "$ST/view-fails"' "$WRONG" >> "$ST/on-update"
out="$(run 7 --squash)"; rc=$?
check_eq "#4868 a failed read after the update: stopped once GitHub answers" "1" "$rc"
check "#4868 a failed read after the update: for the approval gone" "$AD_STOP" "$out"
check_eq "#4868 a failed read after the update: the failure was spent on a read" "" "$(cat "$ST/view-fails")"

# Its own pull request: the bypass merge can still take it past the missing review, so it goes on to
# that merge as before (claude-config#3534), saying why it did not stop.
ad_state REVIEW_REQUIRED; rm -f "$ST/author"; printf '%s' "$PENDING" > "$ST/rollup-after-update"; ad_green_after 2
: > "$ST/policy-blocks"
cp "$BY_FIX/rules.json" "$ST/rules"; cp "$BY_FIX/ruleset-501.json" "$ST/ruleset-501"; cp "$BY_FIX/ruleset-502.json" "$ST/ruleset-502"
out="$(run 7 --squash)"; rc=$?
check_eq "#4868 its own pull request whose approval is gone still merges as a bypass" "0" "$rc"
check "#4868 its own: merged as a bypass at the new head" "Merged #7 in acme/widget at ${NEW:0:7} $BY_AS" "$out"
check "#4868 its own: says why it goes on" "#7 was opened by the active gh account this merge is made as, so the bypass merge may still take it past that review. It goes on." "$out"
# Who merges cannot be read: unknown, said, read once for the head, and it goes on.
ad_state REVIEW_REQUIRED; rm -f "$ST/author"
printf '; printf "%%s\\n" %q > "$ST/user-down"' "$SIGNIN" >> "$ST/on-update"
out="$(MWR_READ_TRIES=1 MWR_DEADLINE_SECONDS=900 run 7 --squash)"; rc=$?
check "#4868 who merges unreadable: said as unknown" "so whether #7 was opened by the account this merge is made as is unknown. It goes on." "$out"
check_not "#4868 who merges unreadable: never stopped for the review on that" "Stopped: $AD_STOP" "$out"
check_eq "#4868 who merges unreadable: it looked at least twice more after reading it" "yes" "$( [ "$(ad_looks)" -ge 4 ] && echo yes || echo "only $(ad_looks) looks")"
check_eq "#4868 who merges unreadable: GitHub asked who merges once for the head, not at every look" "1" "$(count gh-calls '^api user')"

# =================================================================================================
# One failed overnight deploy stops the night's merges there (claude-config#4920). Where tonight's
#     lists say a merge deploys and may still merge (deployingMerge on the entry), sleep mode keeps
#     a record of each such merge and holds every later one in that repository while an earlier
#     deploy has failed or is unconfirmed, but for a pull request that reverts it or names it as
#     the failure it fixes. The judgement is the scope modes mod's judgeDeployStop, asked through
#     lib/sleep-deploys.mjs as the last thing before each merge the helper sends. The pull requests
#     and checks GitHub answers with here are invented, in the shapes its REST API gives.
# =================================================================================================
DS_ENTRY="$DIR/lib/sleep-deploys.mjs"
DS_HELD='{"repo":"acme/widget","mergeDeploys":true,"deployingMerge":"green-pinned","deployChecks":["Deploy app"]}'
DS_DIR="$BY_SLEEP/deploys/g"
DS_SHA="4444444444444444444444444444444444444444"
DS_FAILED="the deploy of PR #5, merged there earlier tonight, failed (its check Deploy app is failure on its merge commit ${DS_SHA:0:12}), so nothing more merges in acme/widget tonight except a pull request that reverts #5 or fixes it"
DS_PAST='A pull request opened after #5 merged that reverts it or fixes it says so in its body, on a line of its own, and may merge now: "Reverts acme/widget#5", as GitHub'"'"'s Revert button writes it, or "Fixes the overnight deploy of #5".'
DS_UNREAD="sleep mode's record on this Mac could not be read"
# Times GitHub gives, as it writes them: pull request 5 merged between the two openings.
DS_OPENED_BEFORE="1970-01-12T13:30:00Z"
DS_MERGED="1970-01-12T13:38:20Z"
DS_OPENED_AFTER="1970-01-12T13:45:00Z"
ds_night(){   # ds_night [<one mergeOnly entry>]: a night with no deploy yet, the pull requests asked about here open on GitHub
  local n
  rm -rf "$BY_SLEEP/deploys"; by_night "$(by_lists "${1:-$DS_HELD}")"
  for n in 7 8 9; do ds_open "$n" ''; done
}
ds_file(){ printf '%s/acme@widget@%s.%s.json' "$DS_DIR" "$1" "${2:-entry}"; }   # ds_file <pr> [entry|failed|ended|held-<pr>|past-<pr>|through-<ms>]
ds_earlier(){   # ds_earlier <pr>: a merge sleep mode let through earlier tonight, which GitHub shows merged
  mkdir -p "$DS_DIR"
  jq -nc --argjson pr "$1" '{v: 1, repo: "acme/widget", pr: $pr, at: 999000000, session: "s0", checks: ["Deploy app"]}' > "$(ds_file "$1")"
  jq -nc --argjson pr "$1" --arg sha "$DS_SHA" --arg at "$DS_MERGED" '{number: $pr, merged: true, merge_commit_sha: $sha, merged_at: $at, body: "", base: {ref: "main"}}' > "$ST/pull-$1.json"
}
# ds_checks <how the deploy check ended, or nothing while it still runs>: what reported on the merge
# commit, each check in a workflow run of its own. A check that is not the deploy failed there too,
# in another run, which the stop never asks about.
ds_checks(){
  rm -f "$ST/suite-check-runs"
  jq -nc --arg c "${1:-}" '{total_count: 2, check_runs: [
    {id: 9, name: "Unit tests", status: "completed", conclusion: "failure", check_suite: {id: 76}},
    (if $c == "" then {id: 10, name: "Deploy app", status: "in_progress", conclusion: null, check_suite: {id: 77}} else {id: 10, name: "Deploy app", status: "completed", conclusion: $c, check_suite: {id: 77}} end)]}' > "$ST/commit-check-runs"
}
# ds_suite <how the check before the deploy job ended>: the workflow run a skipped deploy check is
# in, as GitHub lists it: the job before it, then the skipped deploy job itself.
ds_suite(){
  jq -nc --arg c "$1" '{total_count: 2, check_runs: [
    {id: 11, name: "Build", status: "completed", conclusion: $c},
    {id: 10, name: "Deploy app", status: "completed", conclusion: "skipped"}]}' > "$ST/suite-check-runs"
}
# ds_open <pr> <its description> [<when GitHub says it was opened>]: by default after pull request 5 merged.
ds_open(){ jq -nc --argjson pr "$1" --arg body "$2" --arg at "${3:-$DS_OPENED_AFTER}" '{number: $pr, merged: false, merge_commit_sha: null, created_at: $at, body: $body, base: {ref: "main"}}' > "$ST/pull-$1.json"; }
# ds_verdict [<pr> [<now, ms> [<the session asking>]]]: what the entry answers for a pull request of
# acme/widget: verdict, why, next, again. The later clock is past the minutes a merge just let
# through counts as on its way.
DS_NOW=1000000000
DS_LATER=1000600000
ds_verdict(){ PATH="$BY_SLEEP/bin:$PATH" node --experimental-strip-types --no-warnings "$DS_ENTRY" judge "$BY_REC" acme/widget "${1:-7}" "${2:-$DS_NOW}" "$BY_BOOT" "$BY_SESSION" "${3:-s1}" 2>&1 | jq -r '[.verdict, (.why // ""), (.next // ""), (if has("again") then (.again | tostring) else "" end)] | join(" | ")' 2>&1; }
ds_merges(){ count gh-calls '^pr merge '; }

# The first merge of the night there: written to the record, then merged.
fresh "$OLD" 0 "$GREEN"; ds_night
out="$(by_asleep 7 --squash)"; rc=$?
check_eq "#4920 asleep, the first merge of the night where a merge deploys merges" "0" "$rc"
check "#4920 the first merge of the night: it says the merge is in the record" "Sleep mode is on, and this merge is in its record of tonight's deploys in acme/widget" "$out"
check_eq "#4920 the first merge of the night: the record names it, the repository, the session and its deploy checks" '{"repo":"acme/widget","pr":7,"session":"mwr-suite","checks":["Deploy app"]}' "$(jq -c '{repo, pr, session, checks}' "$(ds_file 7)" 2>&1)"
check_eq "#4920 the first merge of the night: one merge was sent" "1" "$(ds_merges)"

# An earlier deploy there failed: the helper's last ask stops before any merge is sent.
fresh "$OLD" 0 "$GREEN"; ds_night; ds_earlier 5; ds_checks failure
out="$(by_asleep 7 --squash)"; rc=$?
check_eq "#4920 after a failed overnight deploy the next merge there stops for a person" "1" "$rc"
check_eq "#4920 after a failed overnight deploy: no merge is sent" "0" "$(ds_merges)"
check "#4920 after a failed overnight deploy: it says which deploy failed, naming the check, in sleep mode's words" "] Blocked overnight: sleep mode is on and holds the merge of #7 in acme/widget: $DS_FAILED." "$out"
check "#4920 after a failed overnight deploy: it quotes the line a revert or a fix carries" "$DS_PAST" "$out"
check "#4920 after a failed overnight deploy: and that nothing was merged" "Nothing was merged." "$out"
check_eq "#4920 after a failed overnight deploy: the failure is kept, so it holds whatever GitHub shows later" "5" "$(jq -r '.pr' "$(ds_file 5 failed)" 2>&1)"
check_eq "#4920 after a failed overnight deploy: the held merge is kept for the morning report, named by the deploy it is held behind" "5" "$(jq -r '.past' "$(ds_file 7 held-5)" 2>&1)"

# An earlier deploy there is live, and a check that is not the deploy failed on its commit: merged.
fresh "$OLD" 0 "$GREEN"; ds_night; ds_earlier 5; ds_checks success
out="$(by_asleep 7 --squash)"; rc=$?
check_eq "#4920 a failed check that is not a deploy check holds nothing: the merge merges" "0 1" "$rc $(ds_merges)"
check_eq "#4920 a deploy read as live is kept as that" "live" "$(jq -r '.how' "$(ds_file 5 ended)" 2>&1)"

# An earlier deploy there is still running: refused, in words that say to run it again.
fresh "$OLD" 0 "$GREEN"; ds_night; ds_earlier 5; ds_checks
out="$(by_asleep 7 --squash)"; rc=$?
check_eq "#4920 while an earlier deploy is unconfirmed the merge stops" "1" "$rc"
check_eq "#4920 while an earlier deploy is unconfirmed: no merge is sent" "0" "$(ds_merges)"
check "#4920 while an earlier deploy is unconfirmed: it says which, and why" "holds the merge of #7 in acme/widget: the deploy of PR #5, merged there earlier tonight, is still unconfirmed (its check Deploy app is in_progress on its merge commit ${DS_SHA:0:12})." "$out"
check "#4920 while an earlier deploy is unconfirmed: and that the same command may be sent again" "This refusal is not final: send the same command again once that deploy has finished." "$out"
check "#6116 while an earlier deploy is unconfirmed: the stop opens as sleep mode's own, so a sleeping session may follow it" "] Blocked overnight: sleep mode is on and holds the merge of #7 in acme/widget: the deploy of PR #5" "$out"
check_not "#6116 while an earlier deploy is unconfirmed: the stop is not worded as the helper's own" "Stopped:" "$out"
check_eq "#4920 while an earlier deploy is unconfirmed: nothing is kept as held" "no" "$( [ -e "$(ds_file 7 held-5)" ] && echo yes || echo no)"

# A deploy that failed while this run waited: the bypass merge is asked about too, as its last step.
by_state; ds_night
cat > "$BY_SLEEP/fail-5.sh" <<EOS
mkdir -p "$DS_DIR"
jq -nc '{v: 1, repo: "acme/widget", pr: 5, at: 999000000, session: "s0", checks: ["Deploy app"]}' > "$(ds_file 5)"
jq -nc --arg sha "$DS_SHA" --arg at "$DS_MERGED" '{number: 5, merged: true, merge_commit_sha: \$sha, merged_at: \$at, body: "", base: {ref: "main"}}' > "$ST/pull-5.json"
jq -nc '{total_count: 1, check_runs: [{id: 10, name: "Deploy app", status: "completed", conclusion: "failure"}]}' > "$ST/commit-check-runs"
EOS
printf 'bash "%s"' "$BY_SLEEP/fail-5.sh" > "$ST/on-red-gate-admin"
out="$(by_asleep 7 --squash)"; rc=$?
check_eq "#4920 a deploy that failed while the run waited stops the bypass merge" "1" "$rc"
check_eq "#4920 a deploy that failed while the run waited: no bypass merge is sent" "0" "$(by_admin)"
check "#4920 a deploy that failed while the run waited: it says which deploy failed" "holds the merge of #7 in acme/widget: $DS_FAILED." "$out"

# A repository whose entry does not say deployingMerge is judged as before: nothing new runs, so a
# node that cannot run the mod's files changes nothing, and no record is made.
fresh "$OLD" 0 "$GREEN"; ds_night "$BY_PLAIN"
out="$(PATH="$BY_SLEEP/no-node:$PATH" by_asleep 7 --squash)"; rc=$?
check_eq "#4920 an entry that does not say deployingMerge merges as before, with node never started" "0" "$rc"
check_eq "#4920 an entry that does not say deployingMerge: no record of deploys is made" "no" "$( [ -e "$BY_SLEEP/deploys" ] && echo yes || echo no)"
check_not "#4920 an entry that does not say deployingMerge: nothing is said about the record" "record of tonight's deploys" "$out"
check_not "#4920 an entry that does not say deployingMerge: nor that the sleep record could not be read" "$DS_UNREAD" "$out"

# The judgement cannot be run where a merge deploys: never taken as permission.
fresh "$OLD" 0 "$GREEN"; ds_night
out="$(PATH="$BY_SLEEP/no-node:$PATH" by_asleep 7 --squash)"; rc=$?
check_eq "#4920 the judgement cannot be run: the merge stops" "1" "$rc"
check_eq "#4920 the judgement cannot be run: no merge is sent" "0" "$(ds_merges)"
check "#4920 the judgement cannot be run: it says so, with what node answered" "] Blocked overnight: whether sleep mode holds the merge of #7 in acme/widget after an earlier deploy tonight could not be asked of the scope modes mod (node exited 1: TypeError [ERR_UNKNOWN_FILE_EXTENSION]: Unknown file extension .ts). Nothing was merged. Run the same command again once that can be asked or sleep mode is off." "$out"

# A sleep record that is not JSON names no repository, so the stop is not asked and the plain merge
# goes on as on a Mac with no sleep record, as sleep mode's own check judges only a record it reads.
fresh "$OLD" 0 "$GREEN"; ds_night; ds_earlier 5; ds_checks failure; printf '{"v":1,' > "$BY_REC"
out="$(PATH="$BY_SLEEP/no-node:$PATH" by_asleep 7 --squash)"; rc=$?
check_eq "#4920 a sleep record that is not JSON: the plain merge merges as before, with node never started" "0 1" "$rc $(ds_merges)"
check_not "#4920 a sleep record that is not JSON: nothing is said about the record of deploys" "record of tonight's deploys" "$out"
# One that is JSON and names this repository as such an entry, and that sleep mode still cannot
# read, stops the merge: whether an earlier deploy failed is not known, which is never permission.
fresh "$OLD" 0 "$GREEN"; ds_night; ds_earlier 5; ds_checks failure
jq -c 'del(.until)' "$BY_REC" > "$BY_REC.cut"; mv "$BY_REC.cut" "$BY_REC"
out="$(by_asleep 7 --squash)"; rc=$?
check_eq "#4920 a sleep record that names the repository and that sleep mode cannot read: the merge stops, and none is sent" "1 0" "$rc $(ds_merges)"
check "#4920 a sleep record sleep mode cannot read: it says so, with sleep mode's own words for why" "] Blocked overnight: $DS_UNREAD (the sleep record names no end), so whether an earlier deploy in acme/widget failed tonight is not known. Nothing was merged. Run the same command again once that can be read or sleep mode is off." "$out"
check_eq "#4920 a sleep record sleep mode cannot read: nothing is written to a record of deploys" "no" "$( [ -e "$(ds_file 7)" ] && echo yes || echo no)"

# What the entry answers for every other night, asked of it directly: one run of node each (L298).
fresh "$OLD" 0 "$GREEN"; ds_night
check_eq "#4920 the entry: the first merge of the night is allowed" "allowed |  |  | " "$(ds_verdict)"
check_eq "#4920 the entry: and is written to the record before it answers" '{"v":1,"repo":"acme/widget","pr":7,"at":1000000000,"session":"s1","checks":["Deploy app"]}' "$(jq -c . "$(ds_file 7)" 2>&1)"
check_eq "#4920 the entry: asked again of the same pull request by another session, later, it is allowed and the first record stands" 'allowed |  |  |  {"at":1000000000,"session":"s1"}' "$(ds_verdict 7 1000000500 s2) $(jq -c '{at, session}' "$(ds_file 7)" 2>&1)"
check_eq "#4920 the entry: the later ask leaves its time beside the entry, and nothing half written is left in the record" "acme@widget@7.entry.json acme@widget@7.through-1000000500.json" "$(ls "$DS_DIR" | tr '\n' ' ' | sed 's/ $//')"
check "#4920 the entry: another pull request asked about moments after one was let through, which GitHub shows unmerged, is refused" "refused | PR #7 was let through there moments ago, at " "$(ds_verdict 8)"
check "#4920 the entry: and may be sent again in a few minutes" "and GitHub does not show it merged yet, so its deploy cannot be read | This refusal is not final: send the same command again in a few minutes. | true" "$(ds_verdict 8)"
check_eq "#4920 the entry: once those minutes have passed an unmerged pull request holds nothing" "allowed |  |  | " "$(ds_verdict 8 "$DS_LATER")"
ds_night; ds_earlier 5; ds_checks success
check_eq "#4920 the entry: an earlier deploy that is live holds nothing, whatever a check that is not the deploy shows" "allowed |  |  | " "$(ds_verdict 8)"
ds_checks failure
check_eq "#4920 the entry: a deploy read as live is final, so a later failure of its check is not asked about" "allowed |  |  | " "$(ds_verdict 9 "$DS_LATER")"
ds_night; ds_earlier 5; ds_checks failure
check_eq "#4920 the entry: an earlier deploy that failed refuses, finally" "refused | $DS_FAILED | $DS_PAST Any other pull request stays open: write a note for the morning report saying what is waiting and why, and carry on with other work. | false" "$(ds_verdict 9)"
ds_checks success
check "#4920 the entry: a failed deploy holds for the rest of the night, whatever GitHub shows later" "refused | $DS_FAILED" "$(ds_verdict 9)"
ds_open 10 "$(printf 'Reverts acme/widget#5\r\n\r\nIt broke the build.')"
check_eq "#4920 the entry: a revert of the failed pull request, as GitHub writes one, is allowed" "allowed |  |  | " "$(ds_verdict 10)"
check_eq "#4920 the entry: and the record says which deploy it was let past, and how" '{"pr":10,"past":5,"how":"revert"}' "$(jq -c '{pr, past, how}' "$(ds_file 10 past-5)" 2>&1)"
ds_open 11 "$(printf 'Pins the base image.\n\nFixes the overnight deploy of #5\n')"
check_eq "#4920 the entry: a pull request naming it as the failure it fixes is allowed once the revert is no longer on its way" "allowed |  |  |  fix" "$(ds_verdict 11 "$DS_LATER") $(jq -r '.how' "$(ds_file 11 past-5)" 2>&1)"
ds_open 12 'This mentions that it Fixes the overnight deploy of #5 inside a sentence.'
check "#4920 the entry: the line counts only alone on its line" "refused | $DS_FAILED" "$(ds_verdict 12 "$DS_LATER")"
ds_open 13 "$(printf 'Fixes the overnight deploy of #5\n')" "$DS_OPENED_BEFORE"
check "#4920 the entry: the line on a pull request opened before that merge gets it nothing past the failure" "and PR #13 does not get past it: its description says it fixes #5, but GitHub shows it was opened at " "$(ds_verdict 13 "$DS_LATER")"
check_eq "#4920 the entry: and nothing says it was let past" "no" "$( [ -e "$(ds_file 13 past-5)" ] && echo yes || echo no)"
ds_night; ds_earlier 5; ds_checks cancelled
check "#4920 the entry: a deploy check that was canceled is unconfirmed, in its own words" "is still unconfirmed (its check Deploy app was canceled on its merge commit ${DS_SHA:0:12}, so nothing shows the deploy is live) | This refusal is not final" "$(ds_verdict 9)"
ds_night; ds_earlier 5; ds_checks skipped; ds_suite success
check_eq "#4920 the entry: a deploy check skipped in a run where no check failed deployed nothing, and holds nothing" "allowed |  |  |  skipped" "$(ds_verdict 9) $(jq -r '.how' "$(ds_file 5 ended)" 2>&1)"
ds_night; ds_earlier 5; ds_checks skipped; ds_suite failure
check "#4920 the entry: a deploy check skipped in a run where another check failed is a failed deploy, said as skipped" "refused | the deploy of PR #5, merged there earlier tonight, did not run (its check Deploy app was skipped on its merge commit ${DS_SHA:0:12}, in a run where the check Build failed), which is read as a failed deploy, so nothing more merges in acme/widget tonight except a pull request that reverts #5 or fixes it | $DS_PAST" "$(ds_verdict 9)"
check_eq "#4920 the entry: and it is kept as a failure, so it holds for the rest of the night" "5" "$(jq -r '.pr' "$(ds_file 5 failed)" 2>&1)"
ds_night; ds_earlier 5; ds_checks skipped; printf 'HTTP 502: Bad Gateway' > "$ST/suite-checks-down"
check "#4920 the entry: a skipped deploy check whose run cannot be read is unconfirmed, and may be sent again" "is still unconfirmed (its check Deploy app was skipped on its merge commit ${DS_SHA:0:12}, and whether a check failed in its run could not be read (" "$(ds_verdict 9)"
check "#4920 the entry: a skipped deploy check whose run cannot be read: the refusal is not final" "This refusal is not final: send the same command again once that deploy has finished." "$(ds_verdict 9)"
rm -f "$ST/suite-checks-down"
ds_night; ds_earlier 5; jq -nc '{total_count: 1, check_runs: [{id: 9, name: "Unit tests", status: "completed", conclusion: "success"}]}' > "$ST/commit-check-runs"
check "#4920 the entry: a deploy check that has not reported is unconfirmed, naming the check, so a name the repository does not use shows" "is still unconfirmed (its check Deploy app has not reported on its merge commit ${DS_SHA:0:12})" "$(ds_verdict 9)"
ds_night; ds_earlier 5; printf 'HTTP 502: Bad Gateway' > "$ST/commit-checks-down"
check "#4920 the entry: GitHub not answering about an earlier deploy is unconfirmed, and may be sent again" "is still unconfirmed (GitHub could not be asked about its check Deploy app on its merge commit ${DS_SHA:0:12} (HTTP 502: Bad Gateway)) | This refusal is not final: send the same command again once that deploy has finished." "$(ds_verdict 9)"
rm -f "$ST/commit-checks-down"; printf 'not a record' > "$(ds_file 6)"
check "#4920 the entry: a record that cannot be read refuses, and is never an empty night" "refused | the record of tonight's deploys could not be read (acme@widget@6.entry.json is not JSON), so whether an earlier deploy in acme/widget failed is not known" "$(ds_verdict 9)"
ds_night "$BY_PLAIN"
check_eq "#4920 the entry: an entry that does not say deployingMerge is not one the record keeps" "not-held |  |  | " "$(ds_verdict)"
ds_night '{"repo":"acme/other","mergeDeploys":true,"deployingMerge":"green-pinned","deployChecks":["Deploy app"]}'
check_eq "#4920 the entry: nor is a repository the lists do not name" "not-held |  |  | " "$(ds_verdict)"
ds_night '{"repo":"acme/widget","mergeDeploys":true,"deployingMerge":"green-pinned"}'
check_eq "#4920 the entry: nor is an entry that says deployingMerge and lists no deploy checks" "not-held |  |  | " "$(ds_verdict)"
check_eq "#4920 the entry: none of those writes a record" "no" "$( [ -e "$BY_SLEEP/deploys" ] && echo yes || echo no)"
ds_night; by_night "$(by_lists "$DS_HELD")" 999999999
check_eq "#4920 the entry: a sleep that has ended is sleep mode off" "awake | expired |  | " "$(ds_verdict)"
rm -f "$BY_REC"
check_eq "#4920 the entry: no record" "awake | none |  | " "$(ds_verdict)"
node --experimental-strip-types --no-warnings "$DS_ENTRY" judge "$BY_REC" acme/widget seven 1000000000 >/dev/null 2>&1; rc=$?
check_eq "#4920 the entry: a pull request that is not a number is an argument it cannot read" "2" "$rc"

echo
mwr_harness_result
