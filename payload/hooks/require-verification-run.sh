#!/usr/bin/env bash
#
# Refuse a pull request merge unless every area it touches has a passing verification run at the
# head being merged (claude-config#1529).
#
# A verification run is the verification-guides skill's RUN procedure (claude-config#1528): a fresh
# agent serves the app at the pull request's head on this machine, works through each touched
# area's guide, and posts one record per area in a PR comment, backed by a receipt the harness wrote.
# This gate is what makes that run a condition of merging rather than a suggestion (L27).
#
# SCOPE. A repository is judged only when the BASE commit of the pull request holds
# .claude/verification/areas.json. Every other merge in every project leaves after two reads, the
# pull request and that file at its base, and says nothing. Nothing in this repository lists the
# projects that opted in: the file is the opt in, and it lives in the project.
#
# BASE, NOT HEAD. areas.json (the ownership rules, which are the areas command, #1528) and every
# guide are read from the base commit GitHub reports for the pull request, so a pull request cannot
# edit what judges it: a record run against a guide the pull request changed does not count, and a
# file no area owns needs an owner merged first. Two narrow cases read the head. A file the pull
# request itself adds may be owned by a pattern its own areas.json adds to an area the base already
# has, never by a new area or an exemption (claude-config#5263). And a guide is read there only to
# see that it still words a check as an older run tried it: it judges nothing (#5686).
#
# WHAT PASSES. Every changed file lands in exactly one bucket, and each touched area's newest record
# at the head (or at an earlier commit since which this pull request's own patch leaves the area
# untouched: a change the base branch alone made to a file, merged into the branch since, is not the
# pull request's, #3574) passes every check and done when item, or Dan has approved the pull
# request's new wording of each check that did not and the app meets it (#5686). Its receipt is on this machine, shows serve
# stopped, a clean egress verdict, a build stamp equal to the record's commit, and a successful drive
# call for the area. The merge is pinned to the head judged (--match-head-commit), read by the same
# lib/merge-target.sh reading block-red-merge.sh uses; a repository's own merge tool pins for itself
# and asks the gates again with the exact pinned command (merge-when-ready.sh does).
#
# The judgment is skills/verification-guides/scripts/merge_check.py, which reads every verification
# format through verification.py, the one reader the skill writes them with (L370, L655). This file
# only gathers what GitHub says into a bundle folder and turns the verdict into a hook answer.
#
# MODE. areas.json's `mode` decides. `block` refuses with every problem named. `warn` allows a merge
# whose run was attempted, whatever the run found but for a check the pull request rewrites that waits
# on Dan's approval (lib/check-edit-merge.py, #5686) or on a new run (check-edit-untried), and hands the full verdict to the session through
# additionalContext; it refuses a merge that needs a run (as `merge_check.py need` judges it) and has
# none attempted at its head, or of which that cannot be told, naming the RUN step
# (claude-config#5284). It also refuses a merge that does not pin the head judged, where a run
# verifies an area it touches: an unpinned auto merge can land a later push no run was attempted
# at. A run is attempted for an area once the pull request's comments hold a well
# formed record for it that speaks for the head, or this machine keeps the record of a run
# run_session.py start made at the head naming it, with the receipt beside that run still that
# record; a run at the head that is refused is no attempt, and the refusal names it (#5370). Either way warn appends the verdict to a tally keyed by pull request
# (verification.py, outside ~/.claude); verification-tally-notice.sh asks Dan whether to switch to
# block once the pass rate in that tally moves, or holds high for a week (claude-config#5226), and
# starts the count that adds the merges no hook saw to it. Where the mode cannot be read (the pull
# request or areas.json unreadable, areas.json malformed), the gate refuses: cannot tell is never
# "not gated" (L490).
#
# EGRESS: run_session.py's egress monitor (skills/verification-guides/scripts/egress.py, #1571) gives
# each receipt a verdict. Only `clean` passes; `not-clean` names the hosts reached outside the
# project's egress.allow, and `unmeasured` (a monitor that could not start or could not prove it
# saw the whole run) is never clean. In block mode either refuses; in warn mode it is named.
#
# Covers every route to a merge (lib/merge-target.sh), refuses a command merging more than one pull
# request as block-red-merge.sh does, and gives its GitHub reads a budget inside the hook's timeout:
# a hook the harness kills for overrunning says nothing, which for a PreToolUse gate can read as an
# allow (#1081).
#
# SCREENSHOTS (claude-config#2516): a pull request touching an area that declares `screens` must
# carry its before and after pictures in a `## Screenshots` block of its body, judged by
# skills/verification-guides/scripts/screenshots.py under areas.json's own `screenshots.mode`
# (warn by default). Only when a block links pictures does this read more: whether the repository
# is public, and the folder of pictures at the commit the block links. In warn mode the verdict is
# handed to the session even when the run records pass in block mode. Their own override is
# ALLOW_NO_SCREENSHOTS=1 <the same command>, which lifts the pictures check alone.
#
# Deliberate override: ALLOW_UNVERIFIED_MERGE=1 <the same command> (visible in the command).
#
# Seams, for the tests: VR_READ_TRIES (3 in all), VR_READ_RETRY_SECONDS (2), VR_READ_BUDGET_SECONDS
# (15, against a hook timeout of 30; MT_GATE_READ_BUDGET_SECONDS, which merge-when-ready.sh sets,
# when it is unset), VR_SLEEP (sleep), all chosen, not measured; VR_CLOCK (the read budget's clock,
# the shell's own SECONDS when unset); VR_SCRIPTS (the
# skill's scripts folder); VERIFICATION_HOME (where receipts and the tally live, verification.py).

set -uo pipefail

# Its own folder cut from its path in bash, never by dirname (claude-config#2081, #2130).
case "${BASH_SOURCE[0]}" in */*) HOOK_DIR="${BASH_SOURCE[0]%/*}" ;; *) HOOK_DIR=. ;; esac
HOOK_DIR="$(cd "${HOOK_DIR:-/}" && pwd)"
payload=$(cat)

# Before every Bash command, so the commonest case leaves here before anything is loaded: a payload
# in which the first filter finds no route to a merge (lib/merge-first-words.sh says which
# payloads it sends on).
# shellcheck source=lib/merge-first-words.sh
{ . "$HOOK_DIR/lib/merge-first-words.sh" 2>/dev/null && declare -F mfw_may_merge >/dev/null; } || {
  # Without the filter nothing says which commands the reader is worth loading for. A payload
  # naming a merge is refused, naming the file; every other payload goes on to the reader, and
  # leaves here only where the filter itself would have had it leave, with python3 or jq missing.
  case "$payload" in
    *ALLOW_UNVERIFIED_MERGE=1*) ;;
    *merge*|*Merge*|*enqueuePullRequest*)
      echo "Cannot judge this merge's verification runs: require-verification-run.sh could not load $HOOK_DIR/lib/merge-first-words.sh, or lib/script-run-words.sh beneath it, which says whether a command could merge a pull request at all, so this gate is not whole and whether every area the merge touches has a passing verification run was not checked. A library this gate cannot load is not a merge with nothing to check. Reinstall the hooks with claude-sync pull. Deliberate override: ALLOW_UNVERIFIED_MERGE=1 <the same command>." >&2
      exit 2 ;;
  esac
  mfw_may_merge() { command -v python3 >/dev/null 2>&1 && command -v jq >/dev/null 2>&1; }
}
mfw_may_merge "$payload" || exit 0

# shellcheck source=lib/merge-target.sh
{ . "$HOOK_DIR/lib/merge-target.sh" 2>/dev/null && declare -F mt_runs_merge >/dev/null; } || {
  # A library this gate cannot load is not a merge with nothing to check (claude-config#1900,
  # L10). Past the words above this may be a merge, so it is refused, naming the file.
  case "$payload" in *ALLOW_UNVERIFIED_MERGE=1*) exit 0 ;; esac
  echo "Cannot judge this merge's verification runs: require-verification-run.sh could not load $HOOK_DIR/lib/merge-target.sh${MT_UNLOADED:+ (it stopped at lib/$MT_UNLOADED, which it loads)}, which reads whether this command merges a pull request and which one, so whether every area it touches has a passing verification run could not be checked. A library this gate cannot load is not a merge with nothing to check. Reinstall the hooks with claude-sync pull. Deliberate override: ALLOW_UNVERIFIED_MERGE=1 <the same command>." >&2
  exit 2
}

SCRIPTS="${VR_SCRIPTS:-$HOOK_DIR/../skills/verification-guides/scripts}"
AREAS_PATH=".claude/verification/areas.json"
RECORD_DIR="${CLAUDE_HOME:-$HOME/.claude}/state/lesson-merges"
[ "${HOOK_TESTS_RUNNING:-}" = 1 ] && [ -n "${LM_MERGE_RECORD_DIR:-}" ] && RECORD_DIR="$LM_MERGE_RECORD_DIR"
OVERRIDE="Deliberate override: ALLOW_UNVERIFIED_MERGE=1 <the same command>."

# On stderr with exit 2 rather than through deny(), which builds its JSON with jq, one of the tools
# that can be missing.
refuse_no_reader() {  # $1 = the absence clause, $2 = what it costs, $3 = what to install
  echo "Cannot judge this merge's verification runs: $(ps_reader_absent_why "$1" "$2" "$3") $OVERRIDE" >&2
  exit 2
}

if ps_reader_missing jq python3; then
  case "$payload" in
    *ALLOW_UNVERIFIED_MERGE=1*) exit 0 ;;
    *)
      refuse_no_reader "neither jq nor python3 is on PATH" \
        "require-verification-run.sh reads this command out of the hook payload, which is JSON, with one of them, so with neither installed it cannot tell whether this command merges a pull request at all, let alone which one." \
        "jq or python3" ;;
  esac
fi

# Taken raw above so the commonest call leaves before anything loads, and cleaned here, before
# anything parses it: a lone surrogate escape made jq read nothing, and this gate let the merge
# through (claude-config#1944). A payload still unreadable is judged by its words (#1922).
payload="$(ps_clean_payload "$payload")"
parsed=$(ps_parse_payload "$payload" raw) \
  || mt_unparsed_refuse "$payload" require-verification-run.sh ALLOW_UNVERIFIED_MERGE "a merge of a pull request" '*merge*' '*Merge*' '*enqueuePullRequest*'
command="${parsed%%$'\x1f'*}"
cwd="${parsed#*$'\x1f'}"

mt_runs_merge "$command" "$cwd" "$payload" || exit 0

case "$command" in
  *ALLOW_UNVERIFIED_MERGE=1*) exit 0 ;;
esac

# The reason goes to jq on stdin: as an argument, one past the platform's limit (128 KiB on Linux)
# stops jq from starting, and a hook that prints nothing lets the merge through. Should jq still
# fail, a fixed refusal is printed in its place.
deny() {
  printf '%s' "$1" | jq -Rsc '{
    hookSpecificOutput: {
      hookEventName: "PreToolUse",
      permissionDecision: "deny",
      permissionDecisionReason: .
    }
  }' || printf '%s\n' '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":"require-verification-run.sh refused this merge, and its reason could not be printed (jq failed). Run the merge again; set ALLOW_UNVERIFIED_MERGE=1 only once the verification run is settled by hand."}}'
  exit 0
}

ps_reader_missing jq && refuse_no_reader "jq is not on PATH" \
  "require-verification-run.sh reads GitHub's answers about this pull request with it, so with jq absent nothing here can tell whether its base branch asks for verification runs at all." \
  "jq"

command -v gh >/dev/null 2>&1 || deny "Cannot tell whether this merge needs verification runs: gh is not on PATH, so GitHub cannot be asked whether the base branch holds $AREAS_PATH. $OVERRIDE"

# One pull request per command, as block-red-merge.sh insists for every merge (#1062): the verdict
# below is about one head, and a second merge would land on it.
if span_why="$(mt_merge_span_why "$command" "$cwd")"; then
  deny "Cannot judge this merge's verification runs: $span_why"
fi

# A merge through the GitHub API whose pull request cannot be named (#1181). Asked in this shell, so a
# GraphQL merge's node is resolved once, and MT_API_ROUTE and MT_API_PIN reach mt_merge_pin below.
if mt_api_merge_untold "$command"; then
  deny "Cannot judge this merge's verification runs: $MT_API_WHY $OVERRIDE"
fi

if mt_is_pr_merge "$command" && mt_reader_missing; then
  deny "Cannot tell whether this merge needs verification runs: $(mt_reader_absent_why) $OVERRIDE"
fi

repo_flag="$(mt_repo_flag "$command")"
cd "$(mt_repo_dir "$command" "$cwd")" 2>/dev/null || true
local_slug=$(mt_remote_slug)
slug="${repo_flag:-$local_slug}"
pr=$(mt_pr_number "$command")

# THE READS ARE ASKED AGAIN when GitHub did not answer, through mt_retry_read, the one retry loop the
# other merge gates use (#1061, #1081), inside a BUDGET measured from the start of this hook in the
# shell's own SECONDS: no read starts once it is spent, and no retry is made whose wait would end
# past it. A read that still fails refuses, in block mode or wherever the mode cannot yet be read.
#
# A SIGN IN GITHUB REFUSED (a 401 "Requires authentication") is asked again by the same loop, and one that outlasts the tries
# refuses as GitHub refusing the sign in N times (lib/merge-target.sh's mt_signin_said), never as GitHub
# being unreadable (claude-config#1615, L11). Asked by merge-when-ready.sh, which runs this under no
# harness timeout, the budget is the one it names (mt_gate_read_budget): on 2026-10-23, at a load
# average of 342, the 15 seconds kept for the harness were spent before areas.json could be read, twice.
#
# THE NETWORK TO GITHUB FAILING is asked again by the same loop (#1675, #1735), and one that outlasts
# the tries refuses as the connection failing N times (mt_connect_said, through mt_unanswered_said),
# never as GitHub being unreadable (claude-config#1728, L11), with the budget it was tried within.
vr_num(){ case "$1" in ''|*[!0-9]*) printf '%s' "$2" ;; *) printf '%s' "$1" ;; esac; }
READ_TRIES="$(vr_num "${VR_READ_TRIES:-}" 3)"
READ_WAIT="$(vr_num "${VR_READ_RETRY_SECONDS:-}" 2)"
READ_DEADLINE="$(mt_gate_read_budget "${VR_READ_BUDGET_SECONDS:-}" 15)"
READ_SLEEP="${VR_SLEEP:-sleep}"
BUDGET_SPENT="this hook's read budget of $READ_DEADLINE seconds was spent before it could be read"
TRIED_WITHIN=". Tried within this hook's read budget ($READ_TRIES tries, $READ_DEADLINE seconds)"
read_again(){ mt_retry_read "$READ_TRIES" "$READ_WAIT" "$READ_SLEEP" "$READ_DEADLINE" "" "$1"; }
# VR_CLOCK, a test seam unset everywhere else, names a command printing what the clock reads now. It
# sets SECONDS itself before each budget check, so mt_retry_read's deadline reads the same clock, and
# a test holds the clock still or moves it past the budget without waiting on real time (#5475). A
# clock that prints no number reads as past the budget, so a broken seam refuses rather than falling
# back to real time unnoticed.
vr_clock(){
  [ -n "${VR_CLOCK:-}" ] || return 0
  local now
  now="$("$VR_CLOCK" 2>/dev/null)"
  case "$now" in ''|*[!0-9]*) now=$((READ_DEADLINE + 1)) ;; esac
  SECONDS="$now"
}

read_view(){
  vr_clock
  if [ "$SECONDS" -gt "$READ_DEADLINE" ]; then
    envelope=$(jq -nc --arg e "$BUDGET_SPENT" '{found: false, wrongRepo: "", notFound: false, error: $e}')
    return 1
  fi
  envelope=$(mt_pr_view "$pr" "number,url,headRefOid,baseRefOid,baseRefName,body,changedFiles" "$slug" "$repo_flag")
  mt_view_class "$envelope"
}
read_again read_view; view_rc=$?

if [ "$(printf '%s' "$envelope" | jq -r '.found // false' 2>/dev/null)" != "true" ]; then
  searched="$(mt_searched_repo "$repo_flag" "$local_slug" "$PWD")"
  searched_why="$(mt_searched_why "$repo_flag" "$local_slug" "$PWD")"
  pr_label="$(mt_pr_label "$pr")"
  wrong=$(printf '%s' "$envelope" | jq -r '.wrongRepo // ""' 2>/dev/null)
  [ -n "$wrong" ] && deny "Refusing to merge: the only answer gh gave was about $wrong, not about $slug, and judging one pull request's verification runs while merging another judges neither. $OVERRIDE"
  # NOT FOUND is not "GitHub could not be read" (L11): the remedy is naming the right repository.
  if [ "$(printf '%s' "$envelope" | jq -r '.notFound // false' 2>/dev/null)" = "true" ]; then
    deny "Refusing to merge: no $pr_label was found in $searched under any logged-in account, so there is nothing here to judge. It was looked for there because $searched_why. If it lives in another repository, name that repository with --repo owner/name on the merge, or cd into its checkout before the merge."
  fi
  gh_error=$(printf '%s' "$envelope" | jq -r '.error // ""' 2>/dev/null)
  if said="$(mt_unanswered_said "$view_rc" "the $pr_label in $searched" "$gh_error")"; then
    [ "$view_rc" = "$MT_CONNECT_RC" ] && said="$said$TRIED_WITHIN"
    deny "Cannot tell whether this merge needs verification runs: $said, so whether its base branch asks for verification runs is unknown. $OVERRIDE"
  fi
  budget=""
  [ "$view_rc" = 2 ] && budget=", and GitHub did not answer within this hook's read budget ($READ_TRIES tries, $READ_DEADLINE seconds)"
  deny "Cannot tell whether this merge needs verification runs: GitHub could not be read for the $pr_label in $searched under any logged-in account (${gh_error:-gh printed nothing})$budget, so whether its base branch asks for verification runs is unknown. $OVERRIDE"
fi

view=$(printf '%s' "$envelope" | jq -c '.view')
view_account=$(printf '%s' "$envelope" | jq -r '.account // ""')
number=$(printf '%s' "$view" | jq -r '.number // ""')
head=$(printf '%s' "$view" | jq -r '.headRefOid // ""')
base_oid=$(printf '%s' "$view" | jq -r '.baseRefOid // ""')
# The repository the answer is about, from its own URL, since mt_pr_view proved it is the one asked.
api_slug=$(printf '%s' "$view" | jq -r '.url // ""' | sed -nE 's#^https://github\.com/([^/]+/[^/]+)/pull/[0-9]+$#\1#p')
if [ -z "$number" ] || [ -z "$base_oid" ] || [ -z "$api_slug" ]; then
  deny "Cannot tell whether this merge needs verification runs: GitHub's answer about the pull request named no number, base commit or repository, so its base branch cannot be read. $OVERRIDE"
fi

# One gh api read inside the budget, kept in $1. Returns 0 answered, 3 GitHub's own 404, 1 failed,
# with VR_FAIL the sentence saying what could not be read and why, and VR_UNANSWERED, when the sign
# in was refused or the network to GitHub failed on every try, that in its own words (#1615, #1728).
VR_OUT=""; VR_WHAT=""; VR_FAIL=""; VR_UNANSWERED=""; VR_ARGS=()
vr__read(){
  vr_clock
  if [ "$SECONDS" -gt "$READ_DEADLINE" ]; then
    MT_READ_STATE="unknown"; MT_READ_ERR="$BUDGET_SPENT"; return 1
  fi
  mt_api_read "$VR_OUT" "$view_account" "${VR_ARGS[@]}"
}
vr_get(){  # $1 = file for the answer, $2 = what is being read, $3.. = gh api arguments
  local rc
  VR_OUT="$1"; VR_WHAT="$2"; shift 2; VR_ARGS=("$@"); VR_FAIL=""; VR_UNANSWERED=""
  read_again vr__read; rc=$?
  case "$rc" in
    0) [ "$MT_READ_STATE" = absent ] && return 3; return 0 ;;
    2) VR_FAIL="$VR_WHAT: $MT_READ_ERR, and GitHub did not answer within this hook's read budget ($READ_TRIES tries, $READ_DEADLINE seconds)" ;;
    "$MT_SIGNIN_RC") VR_UNANSWERED="$(mt_signin_said "$VR_WHAT" "$MT_READ_ERR")"; VR_FAIL="$VR_WHAT, because $VR_UNANSWERED" ;;
    "$MT_CONNECT_RC") VR_UNANSWERED="$(mt_connect_said "$VR_WHAT" "$MT_READ_ERR")$TRIED_WITHIN"
       VR_FAIL="$VR_WHAT: $(mt_connect_said "" "$MT_READ_ERR")$TRIED_WITHIN" ;;
    *) VR_FAIL="$VR_WHAT: $MT_READ_ERR" ;;
  esac
  return 1
}

WORK=$(mktemp -d "${TMPDIR:-/tmp}/verify-merge.XXXXXX") \
  || deny "Cannot judge this merge's verification runs: no temporary folder could be made for GitHub's answers. $OVERRIDE"
trap 'rm -rf "$WORK"' EXIT

RAW="Accept: application/vnd.github.raw"
vr_get "$WORK/areas.json" "$AREAS_PATH at the base commit $base_oid" -H "$RAW" "repos/$api_slug/contents/$AREAS_PATH?ref=$base_oid"
case "$?" in
  0) ;;
  # The commonest answer by far: this repository has not opted in. Nothing to say.
  3) exit 0 ;;
  *) [ -n "$VR_UNANSWERED" ] && deny "Cannot tell whether this merge needs verification runs: $VR_UNANSWERED. $OVERRIDE"
     deny "Cannot tell whether this merge needs verification runs: GitHub could not be read for $VR_FAIL. $OVERRIDE" ;;
esac

# The judge needs python3, asked only now that the rule is known to apply, so a machine without it
# loses nothing on the repositories that never opted in (L54).
command -v python3 >/dev/null 2>&1 || deny "Cannot judge this merge's verification runs: $(ps_detector_absent_why "python3 is not on PATH" "require-verification-run.sh judges them through merge_check.py and verification.py, the one reader of every verification format, so with it absent nothing here can tell a passing run from a missing one." "python3") $OVERRIDE"
for f in merge_check.py verification.py pinned.py; do
  [ -f "$SCRIPTS/$f" ] || deny "Cannot judge this merge's verification runs: $SCRIPTS/$f is missing, and it is part of the judge (the verification-guides skill). Restore it with claude-sync pull. $OVERRIDE"
done

printf '%s' "$view" > "$WORK/view.json"
printf '%s' "$api_slug" > "$WORK/slug"
# A merge this gate can read the pin of must pin the head judged. A repository's own merge tool
# pins for itself and hands the gates the exact pinned command, where this is asked again.
case "${MT_API_ROUTE:-}" in
  pr|rest|graphql) mt_merge_pin "$command"; printf 'required %s' "$MT_PIN_SHA" > "$WORK/pin" ;;
  *) printf 'not-required' > "$WORK/pin" ;;
esac
# The screenshots check's own override (#2516): it lifts that check alone, never the run records.
case "$command" in
  *ALLOW_NO_SCREENSHOTS=1*) : > "$WORK/allow-no-screenshots" ;;
esac

# What a failed read leaves: its .err beside where the answer would have been, and no answer.
keep_or_fail(){  # $1 = the answer file, $2 = vr_get's return code
  case "$2" in
    0) ;;
    3) rm -f "$1"; printf '%s: GitHub answered that it does not exist (HTTP 404)' "$VR_WHAT" > "${1%.*}.err" ;;
    *) rm -f "$1"; printf '%s' "$VR_FAIL" > "${1%.*}.err" ;;
  esac
}
vr_get "$WORK/files.json" "this pull request's changed files" --paginate "repos/$api_slug/pulls/$number/files?per_page=100"
keep_or_fail "$WORK/files.json" "$?"
# A pull request that changes areas.json may name the owner of a file it adds (claude-config#5263),
# so its own copy is read too, at the head, and only then. The judge takes one thing from it, and a
# read that fails leaves areas.head.err, on which the base judges alone.
if [[ "$head" =~ ^[0-9a-f]{40}$ ]] && [ -f "$WORK/files.json" ] \
   && jq -e -s --arg p "$AREAS_PATH" 'any(.[][]?; .filename? == $p)' "$WORK/files.json" >/dev/null 2>&1; then
  vr_get "$WORK/areas.head.json" "$AREAS_PATH at the head commit $head" -H "$RAW" "repos/$api_slug/contents/$AREAS_PATH?ref=$head"
  keep_or_fail "$WORK/areas.head.json" "$?"
fi
vr_get "$WORK/comments.json" "this pull request's comments" --paginate "repos/$api_slug/issues/$number/comments?per_page=100"
keep_or_fail "$WORK/comments.json" "$?"

judge(){  # $@ = extra arguments to merge_check.py verdict
  verdict=$(python3 "$SCRIPTS/merge_check.py" verdict "$WORK" "$@" 2>"$WORK/judge.err")
}
judge_failed(){
  deny "Cannot judge this merge's verification runs: merge_check.py gave no verdict ($(awk 'NF { last = $0 } END { print last }' "$WORK/judge.err" 2>/dev/null | cut -c1-300)). That is the judge failing, not the runs passing. $OVERRIDE"
}

read_guides(){
  local input line area gpath enc
  input="$(printf '%s' "$verdict" | jq -r --arg k "$1" '.need[$k][]? | "\(.area)\t\(.path)"')" || true
  mkdir -p "$WORK/$2"
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    area="${line%%$'\t'*}"; gpath="${line#*$'\t'}"
    enc=$(jq -rn --arg p "$gpath" '$p | split("/") | map(@uri) | join("/")')
    vr_get "$WORK/$2/$area.md" "the guide $gpath at the $3 commit $4" -H "$RAW" "repos/$api_slug/contents/$enc?ref=$4"
    case "$?" in
      0) ;;
      3) rm -f "$WORK/$2/$area.md"; : > "$WORK/$2/$area.absent" ;;
      *) rm -f "$WORK/$2/$area.md"; printf '%s' "$VR_FAIL" > "$WORK/$2/$area.err" ;;
    esac
  done <<LOOP_INPUT
$input
LOOP_INPUT
}

ask_dan(){
  local why session transcript args mend="Reinstall the hooks with claude-sync pull"
  session="$(printf '%s' "$payload" | jq -r '.session_id // empty' 2>/dev/null)"
  transcript="$(printf '%s' "$payload" | jq -r '.transcript_path // empty' 2>/dev/null)"
  args=(judge --repo "$api_slug" --pr "$number" --edits "$WORK/edits.json" --record-dir "$RECORD_DIR"
        --transcript "$transcript" --session "$session")
  [ -n "$(printf '%s' "$payload" | jq -r '.agent_id // empty' 2>/dev/null)" ] && args+=(--agent)
  if ! { . "$HOOK_DIR/lib/sleep.sh" 2>/dev/null && declare -F sleep_active >/dev/null; }; then
    why="lib/sleep.sh, which says whether Dan is asleep, could not be loaded"
  else
    sleep_active --session "$session" && args+=(--asleep)
    if printf '%s' "$verdict" | jq -c '.approval.edits' > "$WORK/edits.json" 2>"$WORK/rule.err" \
       && python3 "$HOOK_DIR/lib/check-edit-merge.py" "${args[@]}" > "$WORK/approval.json" 2>"$WORK/rule.err" \
       && jq -e 'has("verdict")' "$WORK/approval.json" >/dev/null 2>&1; then
      return 0
    fi
    why="$(awk 'NF { last = $0 } END { print last }' "$WORK/rule.err" 2>/dev/null | cut -c1-300)"
    [ ! -f "$HOOK_DIR/lib/check-edit-merge.py" ] || mend="Put right what that names, then send the merge again. The record of his answers is $RECORD_DIR"
  fi
  jq -nc --arg why "Whether he has approved it could not be read (${why:-check-edit-merge.py gave no answer}). $mend" \
    '{verdict: "refuse", reason: $why}' > "$WORK/approval.json"
}

judge || judge_failed
# The judge asks for what it lacks and is asked again once it is fetched. One round is the rule. An
# older record whose area changed since, after a merge into the branch, takes up to three more
# (#3574): the pull request's patch at the record's commit and at the head, then the base branch's
# own change between the two commits those name, then, only when those leave every file as the base
# branch's change alone, each such file's mode at the four commits, which no compare shows. A merge
# that changed only files the pull request does not list takes one more, the patch at the record's
# commit, which says whether the pull request dropped a change (#3838). Pictures taken at an older
# commit are asked about in the same rounds, by the same reads. The last round's answer is final:
# what is still missing then is GitHub unreadable, never a pass.
NEED_ROUNDS=4
round=0
while [ "$(printf '%s' "$verdict" | jq -r 'has("need")' 2>/dev/null)" = "true" ]; do
  round=$((round + 1))
  mkdir -p "$WORK/guides" "$WORK/compare"
  # Split by parameter expansion, never `IFS=$'\t' read`, which collapses an empty field.
  read_guides guides guides base "$base_oid"
  [[ "$head" =~ ^[0-9a-f]{40}$ ]] && read_guides head_guides head-guides head "$head"
  loop_input="$(printf '%s' "$verdict" | jq -r '.need.compares[]?')" || true
  while IFS= read -r sha; do
    [ -n "$sha" ] || continue
    vr_get "$WORK/compare/$sha.json" "the changes from $sha to the head $head" "repos/$api_slug/compare/$sha...$head"
    keep_or_fail "$WORK/compare/$sha.json" "$?"
  done <<LOOP_INPUT
$loop_input
LOOP_INPUT
  # GitHub's compare of any two commits the judge names (#3574). Each is a commit GitHub itself
  # reported or a record's own, and only 40 hex characters reach a GitHub path.
  loop_input="$(printf '%s' "$verdict" | jq -r '.need.diffs[]? | "\(.from)\t\(.to)"')" || true
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    from="${line%%$'\t'*}"; to="${line#*$'\t'}"
    [[ "$from" =~ ^[0-9a-f]{40}$ && "$to" =~ ^[0-9a-f]{40}$ ]] || continue
    vr_get "$WORK/compare/$from...$to.json" "the changes from $from to $to" "repos/$api_slug/compare/$from...$to"
    keep_or_fail "$WORK/compare/$from...$to.json" "$?"
  done <<LOOP_INPUT
$loop_input
LOOP_INPUT
  # The modes of the files a record would otherwise outlive (#3574), since GitHub's compare shows
  # no change of mode. The judge writes the reads (merge_check.py modes-calls), each one's document
  # and variables on the command line, where the guard on gh reads them and sees they merge nothing:
  # a document in a file names no pull request, so the guard holds it as a possible merge. One read,
  # or several where one would be too long for a command line, each one's words a JSON array on its
  # own line. The first read that fails leaves modes.err, which the judge refuses on, and the rest
  # are not sent; their answers are otherwise joined into modes.json by the judge (modes-join).
  if [ "$(printf '%s' "$verdict" | jq -r '.need.modes != null' 2>/dev/null)" = "true" ]; then
    python3 "$SCRIPTS/merge_check.py" modes-calls "$WORK" > "$WORK/modes.calls" 2>"$WORK/judge.err" \
      && [ -s "$WORK/modes.calls" ] || judge_failed
    modes_rc=0; modes_answers=(); i=0
    while IFS= read -r call; do
      [ -n "$call" ] || continue
      # gh's words, split at the NUL jq writes after each: a path may hold any other character. A
      # NUL cannot stand in a variable or a here document, so they go through a file.
      i=$((i + 1))
      words=()
      if printf '%s' "$call" | jq -j '.[] | ., "\u0000"' > "$WORK/modes.words.$i" 2>/dev/null; then
        while IFS= read -r -d '' word; do words+=("$word"); done < "$WORK/modes.words.$i"
      fi
      [ "${#words[@]}" -gt 2 ] && [ "${words[0]}" = api ] || { printf 'merge_check.py modes-calls wrote a read that is not gh api: %s' "${call:0:200}" > "$WORK/judge.err"; judge_failed; }
      vr_get "$WORK/modes.$i.json" "the file modes" "${words[@]:1}" </dev/null; modes_rc=$?
      [ "$modes_rc" = 0 ] || break
      modes_answers+=("$WORK/modes.$i.json")
    done < "$WORK/modes.calls"
    if [ "$modes_rc" = 0 ]; then
      python3 "$SCRIPTS/merge_check.py" modes-join "${modes_answers[@]}" > "$WORK/modes.json" 2>"$WORK/judge.err" || judge_failed
    fi
    keep_or_fail "$WORK/modes.json" "$modes_rc"
  fi
  # The screenshots check's reads (#2516), asked only when a pictures block makes them matter:
  # whether the repository is public, and each folder of pictures on the pr-screenshots branch at
  # the commit the block links.
  if [ "$(printf '%s' "$verdict" | jq -r '.need.repo // false')" = "true" ]; then
    vr_get "$WORK/repo.json" "whether $api_slug is public" "repos/$api_slug"
    keep_or_fail "$WORK/repo.json" "$?"
  fi
  mkdir -p "$WORK/shots"
  loop_input="$(printf '%s' "$verdict" | jq -r '.need.listings[]? | "\(.commit)\t\(.folder)"')" || true
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    commit="${line%%$'\t'*}"; folder="${line#*$'\t'}"
    # Read from the pull request body, so only the shape publish writes reaches a GitHub path:
    # a 40 hex commit and pr-<number>/<40 hex>, never a dot segment.
    [[ "$commit" =~ ^[0-9a-f]{40}$ && "$folder" =~ ^pr-[1-9][0-9]*/[0-9a-f]{40}$ ]] || continue
    vr_get "$WORK/shots/$commit.json" "the pictures in $folder at $commit" "repos/$api_slug/contents/$folder?ref=$commit"
    keep_or_fail "$WORK/shots/$commit.json" "$?"
  done <<LOOP_INPUT
$loop_input
LOOP_INPUT
  if [ "$round" -ge "$NEED_ROUNDS" ]; then
    judge --final || judge_failed
    break
  fi
  judge || judge_failed
done

if [ "$(printf '%s' "$verdict" | jq -r 'has("approval")' 2>/dev/null)" = "true" ]; then
  ask_dan
  judge --final || judge_failed
fi

decision=$(printf '%s' "$verdict" | jq -r '.decision // ""' 2>/dev/null)
text=$(printf '%s' "$verdict" | jq -r '.text // ""' 2>/dev/null)
mode=$(printf '%s' "$verdict" | jq -r '.mode // ""' 2>/dev/null)
# Said on an allow in warn mode, and whenever the screenshots check found something (#2516), so its
# warning reaches the session behind a passing block mode run check too.
say=$(printf '%s' "$verdict" | jq -r '.say // false' 2>/dev/null)
case "$decision" in
  refuse) deny "$text" ;;
  allow)
    if [ "$mode" = warn ] || [ "$say" = true ]; then
      printf '%s' "$text" | jq -Rsc '{hookSpecificOutput: {hookEventName: "PreToolUse", additionalContext: .}}'
    fi
    exit 0 ;;
  *) judge_failed ;;
esac
