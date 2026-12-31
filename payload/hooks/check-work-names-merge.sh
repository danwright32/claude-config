#!/usr/bin/env bash
. "${BASH_SOURCE[0]%/*}/lib/hook-time.sh" 2>/dev/null || true
#
# Refuse a pull request merge whose title, description or commit messages name a work organisation
# or repository, in a repository that guards its files against them (claude-config#1995, #2111).
#
# This repository is public, and its whole tree is held free of the work GitHub organisations' names
# by lib/work-names.py (#1568). It squash merges with the commit messages as the body and the title
# as the subject, so a name written into either lands in main without ever being a file the tree scan
# reads, and the description is published beside it. On 2026-10-31 a builder's commit message quoted
# a refusal naming a work organisation and repository; it was caught only by reading it by hand.
# scanners-before-push.sh judges the messages of the commits a push adds; this judges everything the
# merge publishes, at the one moment it is published, which also catches a commit pushed from
# anywhere the push gate did not run, a description written in the web, and a later edit (L280).
#
# THE RULE is lib/work-names.py's, the one the tree suite runs over the files, asked through its
# --texts0-from stream (title, description, then each commit by its short sha), so a name is judged
# the same in a file and in a message (L263, L370). What it prints never repeats the name, only the
# label and the line. With --work-repos (#2111) it also matches the work repository list, read live
# through gh by the same reader the publish gate uses; a list it cannot read is refused.
#
# SCOPE. A repository is judged only when the BASE commit of the pull request holds
# payload/hooks/lib/work-names.py: the file check is the opt in, and wherever it guards the files, this
# guards the messages. Every other merge in every project leaves after two reads, the pull request
# and that file at its base, and says nothing. A private work repository naming its own organisation
# is never refused. Read at the base, so a pull request cannot remove what judges it.
#
# Where the pull request, the scope or the verdict cannot be read the merge is refused: cannot tell is
# never "nothing wrong" (L490). Every route to a merge (lib/merge-target.sh), one pull request per
# command (claude-config#1062); its GitHub reads have a budget inside the hook's timeout and are
# asked again while GitHub fails transiently, as the other merge gates' are (#1061, #1081), and
# merge-when-ready.sh asks this gate before it merges as it asks every merge gate.
#
# NO OVERRIDE. It is a privacy rule, and its remedy is always open: edit the title or description,
# or reword the commit on the branch.
#
# Seams, for the tests: WN_MERGE_READ_TRIES (3 in all) and WN_MERGE_READ_RETRY_SECONDS (2, capped at
# 5), both honoured only with HOOK_TESTS_RUNNING=1 (claude-config#2231); WN_MERGE_READ_BUDGET_SECONDS (15, against a hook timeout of 30; MT_GATE_READ_BUDGET_SECONDS, which
# merge-when-ready.sh sets, when it is unset; either is clamped to 15), all chosen, not measured;
# WN_MERGE_SLEEP (sleep, honoured only with HOOK_TESTS_RUNNING=1, claude-config#2317); WN_MERGE_SCANNER (the scanner file, honoured only with HOOK_TESTS_RUNNING=1);
# WN_MERGE_CLOCK_FILE (a test clock that moves this hook's clock forward only, so it can make the
# gate refuse sooner and never later, wn_clock_catch_up).

set -uo pipefail

# Its own folder cut from its path in bash, never by dirname (claude-config#2081, #2130).
case "${BASH_SOURCE[0]}" in */*) HOOK_DIR="${BASH_SOURCE[0]%/*}" ;; *) HOOK_DIR=. ;; esac
HOOK_DIR="$(cd "${HOOK_DIR:-/}" && pwd)"
payload=$(cat)

WHAT="Cannot tell whether this merge publishes a work organisation or repository name"
# shellcheck source=lib/merge-first-words.sh
{ . "$HOOK_DIR/lib/merge-first-words.sh" 2>/dev/null && declare -F mfw_may_merge >/dev/null; } || {
  # Without the filter nothing says which commands the reader is worth loading for. A payload
  # naming a merge is refused, naming the file; every other payload goes on to the reader, and
  # leaves here only where the filter itself would have had it leave, with python3 or jq missing.
  case "$payload" in
    *merge*|*Merge*|*enqueuePullRequest*)
      echo "$WHAT: check-work-names-merge.sh could not load $HOOK_DIR/lib/merge-first-words.sh, or lib/script-run-words.sh beneath it, which says whether a command could merge a pull request at all, so this gate is not whole and the merge's title, description and commit messages were not checked. A library this gate cannot load is not a merge with nothing to check. Reinstall the hooks with claude-sync pull." >&2
      exit 2 ;;
  esac
  mfw_may_merge() { command -v python3 >/dev/null 2>&1 && command -v jq >/dev/null 2>&1; }
}
mfw_may_merge "$payload" || exit 0

# shellcheck source=lib/merge-target.sh
{ . "$HOOK_DIR/lib/merge-target.sh" 2>/dev/null && declare -F mt_runs_merge >/dev/null; } || {
  # A library this gate cannot load is not a merge with nothing to check (claude-config#1900,
  # L10). The first filter sent this payload on, so it may be a merge by any route (a merge's
  # words, a push, graphql, a script file it may run), and it is refused, naming the file.
  echo "$WHAT: check-work-names-merge.sh could not load $HOOK_DIR/lib/merge-target.sh${MT_UNLOADED:+ (it stopped at lib/$MT_UNLOADED, which it loads)}, which reads whether this command merges a pull request and which one, so its title, description and commit messages could not be checked. A library this gate cannot load is not a merge with nothing to check. Reinstall the hooks with claude-sync pull." >&2
  exit 2
}

# WN_MERGE_SCANNER names the scanner whose answer is the verdict, so it is honoured only under the
# hooks' own test runner, which exports HOOK_TESTS_RUNNING=1 to every suite (run-all-tests.sh). This
# hook reads Claude Code's own environment, and a script named there that exits 0 would approve every
# merge; anywhere else the gate's own scanner judges, whatever the variable says (claude-config#2217).
SCANNER="$HOOK_DIR/lib/work-names.py"
[ "${HOOK_TESTS_RUNNING:-}" = 1 ] && [ -n "${WN_MERGE_SCANNER:-}" ] && SCANNER="$WN_MERGE_SCANNER"
SCOPE_PATH="payload/hooks/lib/work-names.py"

# On stderr with exit 2 rather than through deny(), which builds its JSON with jq, one of the tools
# that can be missing.
refuse_no_reader() {  # $1 = the absence clause, $2 = what it costs, $3 = what to install
  echo "$WHAT: $(ps_reader_absent_why "$1" "$2" "$3")" >&2
  exit 2
}

if ps_reader_missing jq python3; then
  refuse_no_reader "neither jq nor python3 is on PATH" \
    "check-work-names-merge.sh reads this command out of the hook payload, which is JSON, with one of them, so with neither installed it cannot tell whether this command merges a pull request at all, let alone which one." \
    "jq or python3"
fi

# Cleaned before anything parses it: a lone surrogate escape made jq read nothing (claude-config#1944).
# A payload still unreadable is judged by its words (#1922).
payload="$(ps_clean_payload "$payload")"
parsed=$(ps_parse_payload "$payload" raw) \
  || mt_unparsed_refuse "$payload" check-work-names-merge.sh - "a merge of a pull request" '*merge*' '*Merge*' '*enqueuePullRequest*'
command="${parsed%%$'\x1f'*}"
cwd="${parsed#*$'\x1f'}"

mt_runs_merge "$command" "$cwd" "$payload" || exit 0

deny() {
  jq -nc --arg reason "$1" '{
    hookSpecificOutput: {
      hookEventName: "PreToolUse",
      permissionDecision: "deny",
      permissionDecisionReason: $reason
    }
  }'
  exit 0
}

ps_reader_missing jq && refuse_no_reader "jq is not on PATH" \
  "check-work-names-merge.sh reads GitHub's answer about this pull request with it, so with jq absent nothing here can read its title, description or commit messages." \
  "jq"

command -v gh >/dev/null 2>&1 || deny "$WHAT: gh is not on PATH, so GitHub cannot be asked for the pull request's title, description and commit messages."

# One pull request per command: the text read below is one pull request's.
if span_why="$(mt_merge_span_why "$command" "$cwd")"; then
  deny "Cannot judge whether this merge publishes a work organisation or repository name: $span_why"
fi

# A merge through the GitHub API whose pull request cannot be named (#1181).
if mt_api_merge_untold "$command"; then
  deny "Cannot judge whether this merge publishes a work organisation or repository name: $MT_API_WHY"
fi

if mt_is_pr_merge "$command" && mt_reader_missing; then
  deny "$WHAT: $(mt_reader_absent_why)"
fi

repo_flag="$(mt_repo_flag "$command")"
cd "$(mt_repo_dir "$command" "$cwd")" 2>/dev/null || true
local_slug=$(mt_remote_slug)
slug="${repo_flag:-$local_slug}"
pr=$(mt_pr_number "$command")

# The reads are asked again while GitHub fails transiently, inside a budget measured from the start of
# this hook in the shell's own SECONDS, through mt_retry_read, the one retry loop the merge gates use.
# A refused sign in, or a network to GitHub that failed on every try, refuses in its own words
# (mt_unanswered_said), never as GitHub being unreadable (claude-config#1615, #1728, L11).
wn_num(){ case "$1" in ''|*[!0-9]*) printf '%s' "$2" ;; *) printf '%s' "$1" ;; esac; }
# The count of tries and the wait between them are the hook's own, 3 and 2, outside its tests
# (claude-config#2231): Claude Code's environment reaches every hook, and a count or a wait named there
# could hold the gate past its timeout, where it is killed and gives no verdict at all. Under the test
# marker a test's own are read, and the wait is still capped at 5 seconds (a setting, not measured: two
# waits of 5 sit inside the read budget of 15). A wait that is not a number keeps the default; one
# whole_above_zero refuses is zero however written, and stays zero; one of three or more digits is past
# the cap however the shell would read it, too long for its arithmetic included.
READ_TRIES=3
READ_WAIT=2
READ_WAIT_CAP=5
if [ "${HOOK_TESTS_RUNNING:-}" = 1 ]; then
  READ_TRIES="$(wn_num "${WN_MERGE_READ_TRIES:-}" 3)"
  READ_WAIT="$(wn_num "${WN_MERGE_READ_RETRY_SECONDS:-}" 2)"
  if _wn_got="$(whole_above_zero "$READ_WAIT")"; then READ_WAIT="$_wn_got";
    case "$READ_WAIT" in ???*) READ_WAIT="$READ_WAIT_CAP" ;; esac
    [ "$READ_WAIT" -le "$READ_WAIT_CAP" ] || READ_WAIT="$READ_WAIT_CAP"
  else
    READ_WAIT=0
  fi
fi
READ_DEADLINE="$(mt_gate_read_budget "${WN_MERGE_READ_BUDGET_SECONDS:-}" 15)"
# Capped, whichever setting named it (claude-config#2217). Every number here is a setting, not
# measured: the hook timeout settings.hooks.json registers (30), the most the work repository list
# is given after these reads (12), and so a cap of 15 that leaves 3 for the refusal itself. A longer
# budget is clamped to the cap rather than ignored, since it asks for as long as possible and the cap
# is the longest this hook can honour; ignoring it would hand the choice to the next setting, which
# may be just as long. That holds even where merge-when-ready.sh asks this gate under no hook timeout
# with a longer budget. mt_gate_read_budget has already refused anything but digits, so a value
# whole_above_zero (lib/whole-number.sh) refuses is zero however written, and stays zero. Otherwise
# it hands the value back with its leading zeros cut, since the shell reads them as octal and a
# budget of 08 crashed the gate; then three or more digits are past the cap however the shell would
# read them, too long for its arithmetic included.
READ_BUDGET_CAP=15
if _wn_got="$(whole_above_zero "$READ_DEADLINE")"; then READ_DEADLINE="$_wn_got";
  case "$READ_DEADLINE" in ???*) READ_DEADLINE="$READ_BUDGET_CAP" ;; esac
  [ "$READ_DEADLINE" -le "$READ_BUDGET_CAP" ] || READ_DEADLINE="$READ_BUDGET_CAP"
else
  READ_DEADLINE=0
fi
# The command run between reads is named from the environment only under the test marker
# (claude-config#2317): one named in Claude Code's environment that never returned would hold this
# hook past its timeout, where it is killed and gives no verdict. Anywhere else it is the sleep on
# the PATH.
READ_SLEEP=sleep
[ "${HOOK_TESTS_RUNNING:-}" = 1 ] && [ -n "${WN_MERGE_SLEEP:-}" ] && READ_SLEEP="$WN_MERGE_SLEEP"
BUDGET_SPENT="this hook's read budget of $READ_DEADLINE seconds was spent before it could be read"
TRIED_WITHIN=". Tried within this hook's read budget ($READ_TRIES tries, $READ_DEADLINE seconds)"
read_again(){ mt_retry_read "$READ_TRIES" "$READ_WAIT" "$READ_SLEEP" "$READ_DEADLINE" "" "$1"; }

# The test clock (claude-config#2169): WN_MERGE_CLOCK_FILE names a file a test's fake gh writes a
# reading of this hook's clock into, so a read can take seconds without a real wait (L290, L524). It
# moves SECONDS FORWARD only, so whoever can set the variable can make this gate refuse sooner, never
# later. A reading that is not one to three plain digits (a negative, one too long to be a clock, which
# bash would wrap to 0, or text bash arithmetic would evaluate) is ignored, leaving the real clock: the
# gate exactly as it is with no file, so ignoring never lets through what the gate would refuse. Only a
# regular file is opened, since a fifo would hold the hook until its timeout, and a hook killed there
# gives no verdict at all.
wn_clock_catch_up(){
  local file="${WN_MERGE_CLOCK_FILE:-}" reading=""
  { [ -n "$file" ] && [ -f "$file" ]; } || return 0
  IFS= read -r -n 8 reading < "$file" 2>/dev/null
  case "$reading" in [0-9]|[0-9][0-9]|[0-9][0-9][0-9]) ;; *) return 0 ;; esac
  if [ "$reading" -gt "$SECONDS" ]; then SECONDS="$reading"; fi
  return 0
}

read_view(){
  wn_clock_catch_up
  if [ "$SECONDS" -gt "$READ_DEADLINE" ]; then
    envelope=$(jq -nc --arg e "$BUDGET_SPENT" '{found: false, wrongRepo: "", notFound: false, error: $e}')
    return 1
  fi
  envelope=$(mt_pr_view "$pr" "number,url,baseRefOid,headRefOid,title,body,commits" "$slug" "$repo_flag")
  wn_clock_catch_up
  mt_view_class "$envelope"
}
read_again read_view; view_rc=$?

if [ "$(printf '%s' "$envelope" | jq -r '.found // false' 2>/dev/null)" != "true" ]; then
  searched="$(mt_searched_repo "$repo_flag" "$local_slug" "$PWD")"
  searched_why="$(mt_searched_why "$repo_flag" "$local_slug" "$PWD")"
  pr_label="$(mt_pr_label "$pr")"
  wrong=$(printf '%s' "$envelope" | jq -r '.wrongRepo // ""' 2>/dev/null)
  [ -n "$wrong" ] && deny "Refusing to merge: the only answer gh gave was about $wrong, not about $slug, and judging one pull request's text while merging another judges neither."
  # NOT FOUND is not "GitHub could not be read" (L11): the remedy is naming the right repository.
  if [ "$(printf '%s' "$envelope" | jq -r '.notFound // false' 2>/dev/null)" = "true" ]; then
    deny "Refusing to merge: no $pr_label was found in $searched under any logged-in account, so there is no text here to judge. It was looked for there because $searched_why. If it lives in another repository, name that repository with --repo owner/name on the merge, or cd into its checkout before the merge."
  fi
  gh_error=$(printf '%s' "$envelope" | jq -r '.error // ""' 2>/dev/null)
  if said="$(mt_unanswered_said "$view_rc" "the $pr_label in $searched" "$gh_error")"; then
    [ "$view_rc" = "$MT_CONNECT_RC" ] && said="$said$TRIED_WITHIN"
    deny "$WHAT: $said."
  fi
  budget=""
  [ "$view_rc" = 2 ] && budget=", and GitHub did not answer within this hook's read budget ($READ_TRIES tries, $READ_DEADLINE seconds)"
  deny "$WHAT: GitHub could not be read for the $pr_label in $searched under any logged-in account (${gh_error:-gh printed nothing})$budget."
fi

view=$(printf '%s' "$envelope" | jq -c '.view')
view_account=$(printf '%s' "$envelope" | jq -r '.account // ""')
number=$(printf '%s' "$view" | jq -r '.number // ""')
base_oid=$(printf '%s' "$view" | jq -r '.baseRefOid // ""')
# The repository the answer is about, from its own URL, since mt_pr_view proved it is the one asked.
api_slug=$(printf '%s' "$view" | jq -r '.url // ""' | sed -nE 's#^https://github\.com/([^/]+/[^/]+)/pull/[0-9]+$#\1#p')
if [ -z "$number" ] || [ -z "$base_oid" ] || [ -z "$api_slug" ]; then
  deny "$WHAT: GitHub's answer about the pull request named no number, base commit or repository, so whether its repository guards against the names cannot be read."
fi

# The scope: the scanner at the base commit. Only gh's own 404 is "not guarded"; any other failure is
# unknown, and refused (L42).
read_scope(){
  local rc
  wn_clock_catch_up
  if [ "$SECONDS" -gt "$READ_DEADLINE" ]; then
    MT_READ_STATE="unknown"; MT_READ_ERR="$BUDGET_SPENT"; return 1
  fi
  mt_api_read /dev/null "$view_account" "repos/$api_slug/contents/$SCOPE_PATH?ref=$base_oid"; rc=$?
  wn_clock_catch_up
  return "$rc"
}
read_again read_scope; scope_rc=$?
scope_what="$SCOPE_PATH at the base commit $base_oid of $api_slug"
case "$scope_rc" in
  0) [ "$MT_READ_STATE" = absent ] && exit 0 ;;   # the commonest answer: a repository that is not guarded
  2) deny "$WHAT: GitHub could not be read for $scope_what ($MT_READ_ERR), and did not answer within this hook's read budget ($READ_TRIES tries, $READ_DEADLINE seconds)." ;;
  "$MT_SIGNIN_RC") deny "$WHAT: $(mt_signin_said "$scope_what" "$MT_READ_ERR")." ;;
  "$MT_CONNECT_RC") deny "$WHAT: $(mt_connect_said "$scope_what" "$MT_READ_ERR")$TRIED_WITHIN." ;;
  *) deny "$WHAT: GitHub could not be read for $scope_what ($MT_READ_ERR)." ;;
esac

# Guarded. What the merge publishes, as the scanner's labelled stream. A missing title, description
# or commit list is an answer that cannot be judged, never an empty one.
shape=$(printf '%s' "$view" | jq -r 'if (.title|type) == "string" and (.body|type) == "string" and (.commits|type) == "array" then "ok" else "bad" end' 2>/dev/null)
[ "$shape" = ok ] || deny "$WHAT: GitHub's answer about the pull request carried no title, description or commit list to read."

command -v python3 >/dev/null 2>&1 || deny "$WHAT: $(ps_detector_absent_why "python3 is not on PATH" "check-work-names-merge.sh reads the text through lib/work-names.py, so with it absent nothing here can tell a clean title from one naming a work organisation." "python3")"
[ -f "$SCANNER" ] || deny "$WHAT: $SCANNER is missing, and it is the rule this gate applies. Restore it with claude-sync pull."

VIEW_PAGE=100
COMMITS_PAGE=100
PAGES=""
STREAM=""
trap '[ -z "$PAGES" ] || rm -rf "$PAGES"; [ -z "$STREAM" ] || rm -f "$STREAM"' EXIT

read_listed(){
  local rc
  LISTED_NO_TIME=0
  wn_clock_catch_up
  if [ "$SECONDS" -gt "$READ_DEADLINE" ]; then
    MT_READ_STATE="unknown"; MT_READ_ERR="$BUDGET_SPENT"; LISTED_NO_TIME=1; return 1
  fi
  mt_api_read "$PAGES/answer.json" "$view_account" "$listed_path"; rc=$?
  wn_clock_catch_up
  return "$rc"
}

read_listed_or_deny(){
  local what="$1" not_known="$2" rc
  read_again read_listed; rc=$?
  [ "$LISTED_NO_TIME" = 0 ] || deny "$WHAT: this hook's read budget of $READ_DEADLINE seconds ran out before $what could be read. $not_known."
  case "$rc" in
    0) [ "$MT_READ_STATE" = ok ] || deny "$WHAT: GitHub has nothing at $what ($MT_READ_ERR). $not_known." ;;
    2) deny "$WHAT: GitHub could not be read for $what ($MT_READ_ERR), and did not answer within this hook's read budget ($READ_TRIES tries, $READ_DEADLINE seconds). $not_known." ;;
    "$MT_SIGNIN_RC") deny "$WHAT: $(mt_signin_said "$what" "$MT_READ_ERR"). $not_known." ;;
    "$MT_CONNECT_RC") deny "$WHAT: $(mt_connect_said "$what" "$MT_READ_ERR")$TRIED_WITHIN. $not_known." ;;
    *) deny "$WHAT: GitHub could not be read for $what ($MT_READ_ERR). $not_known." ;;
  esac
}

read_every_commit(){
  local head_oid ends page=1 total="" pair stated n got=0 unread distinct pull pull_head pull_total
  head_oid=$(printf '%s' "$view" | jq -r '.headRefOid // ""' 2>/dev/null)
  case "$head_oid" in
    ''|*[!0-9a-f]*) deny "$WHAT: GitHub's answer listed $commit_count commits, as many as one page of it holds, so the whole list has to be read page by page up to the pull request's head commit, and the answer named no head commit." ;;
  esac
  PAGES=$(mktemp -d "${TMPDIR:-/tmp}/work-names-merge-pages.XXXXXX") \
    || { PAGES=""; deny "$WHAT: no temporary folder could be made for the pages of the pull request's commits."; }
  : > "$PAGES/commits.jsonl"
  ends="the base ${base_oid:0:7} and the head ${head_oid:0:7} of PR #$number in $api_slug"
  while :; do
    unread="Its commit list was not read whole ($got of ${total:-an unknown total} read), and a list not read whole is not a clean one"
    listed_path="repos/$api_slug/compare/$base_oid...$head_oid?per_page=$COMMITS_PAGE&page=$page"
    read_listed_or_deny "page $page of the commits between $ends" "$unread"
    pair=$(jq -r 'if (.total_commits | type) == "number" and (.commits | type) == "array"
        and all(.commits[]; (.sha | type) == "string" and (.commit.message | type) == "string")
      then "\(.total_commits) \(.commits | length)" else "none none" end' "$PAGES/answer.json" 2>/dev/null)
    stated="${pair%% *}"; n="${pair#* }"
    case "$stated$n" in
      ''|*[!0-9]*) deny "$WHAT: GitHub's answer for page $page of the commits between $ends carried no total and commit list to read. $unread." ;;
    esac
    [ -n "$total" ] || total="$stated"
    [ "$stated" = "$total" ] || deny "$WHAT: GitHub stated $total commits on page 1 and $stated on page $page of the commits between $ends, so how many there are to read is not known. $unread."
    jq -c '.commits[] | {oid: .sha, message: .commit.message}' "$PAGES/answer.json" >> "$PAGES/commits.jsonl" 2>/dev/null \
      || deny "$WHAT: page $page of the commits between $ends could not be kept for the scanner. $unread."
    got=$((got + n))
    [ "$got" -lt "$total" ] || break
    [ "$n" -eq "$COMMITS_PAGE" ] || break
    page=$((page + 1))
  done
  [ "$got" -eq "$total" ] || deny "$WHAT: GitHub states $total commits between $ends, and its pages listed $got (the list ended on page $page), so the list read is not known to be whole, and a list not read whole is not a clean one."
  distinct=$(jq -s -r 'map(.oid) | unique | length' "$PAGES/commits.jsonl" 2>/dev/null)
  [ "$distinct" = "$total" ] || deny "$WHAT: GitHub's pages listed $got commits between $ends, and only ${distinct:-an unknown number} of them are distinct, so a commit was listed twice and another may be missing."

  listed_path="repos/$api_slug/pulls/$number"
  read_listed_or_deny "PR #$number in $api_slug, asked again after its commits were read" "Whether a push arrived while its commits were being read is not known"
  pull=$(jq -r 'if (.head.sha | type) == "string" and (.commits | type) == "number" then "\(.head.sha) \(.commits)" else "" end' "$PAGES/answer.json" 2>/dev/null)
  pull_head="${pull%% *}"; pull_total="${pull#* }"
  case "$pull_head" in ''|*[!0-9a-f]*) pull="" ;; esac
  case "$pull_total" in ''|*[!0-9]*) pull="" ;; esac
  [ -n "$pull" ] || deny "$WHAT: GitHub's second answer about PR #$number in $api_slug named no head commit and commit count, so whether a push arrived while its commits were being read is not known."
  [ "$pull_head" = "$head_oid" ] || deny "$WHAT: PR #$number's head was ${head_oid:0:7} when its commits were read and is ${pull_head:0:7} now, so a push arrived while they were being read and the commits it added were never read. Merge again, and they are read from the new head."
  [ "$pull_total" = "$total" ] || deny "$WHAT: GitHub states $pull_total commits on PR #$number and $total between $ends, so which of the two lists the merge publishes is not known."

  view=$(printf '%s' "$view" | jq -c --slurpfile listed "$PAGES/commits.jsonl" '.commits = $listed' 2>/dev/null)
  [ -n "$view" ] || deny "$WHAT: the $total commits read page by page could not be put in place of the one page gh gave."
}

commit_count=$(printf '%s' "$view" | jq -r '.commits | length' 2>/dev/null)
case "$commit_count" in ''|*[!0-9]*) commit_count="$VIEW_PAGE" ;; esac
[ "$commit_count" -lt "$VIEW_PAGE" ] || read_every_commit

STREAM=$(mktemp "${TMPDIR:-/tmp}/work-names-merge.XXXXXX") \
  || deny "$WHAT: no temporary file could be made for the pull request's text."
printf '%s' "$view" | jq -j '
  def text: split("\u0000") | join("");
  "title\u0000" + (.title | text) + "\u0000"
  + "description\u0000" + (.body | text) + "\u0000"
  + ([.commits[] | ("commit " + ((.oid // "") | .[0:7]) | text) + "\u0000"
       + ((.message // ((.messageHeadline // "") + "\n\n" + (.messageBody // ""))) | text) + "\u0000"] | join(""))' > "$STREAM" 2>/dev/null \
  || deny "$WHAT: the pull request's title, description and commit messages could not be put together for the scanner."

# The scan also reads the work repository list through GitHub (--work-repos, claude-config#2111), so
# it gets what is left before the hook's own timeout, less a margin for the refusal: a hook killed at
# its timeout gives no verdict at all, and this one must refuse in its own words instead.
wn_clock_catch_up
repos_budget=$(( READ_DEADLINE + 12 - SECONDS ))
[ "$repos_budget" -ge 3 ] || deny "$WHAT: $BUDGET_SPENT: the work repository list, which the messages are checked against, had no time left to be read."
# --posted-to: the pull request's own repository, whose name its messages carry. The scanner leaves
# that name out only where the work MacBook's own project list alone gave it (claude-config#4852).
findings=$(WORK_NAMES_REPOS_BUDGET_SECONDS="$repos_budget" python3 "$SCANNER" --texts0-from "$STREAM" --work-repos --posted-to "$api_slug" 2>&1); scan_rc=$?
case "$scan_rc" in
  0) exit 0 ;;
  1) ;;
  *) deny "$WHAT: lib/work-names.py gave no verdict (exit $scan_rc: $(printf '%s' "$findings" | tail -n 1 | cut -c1-300)). That is the scanner failing, not the text passing." ;;
esac

deny "Refusing to merge PR #${number}: it names a work organisation or repository, and $api_slug guards against that, because the merge publishes the title, the description and every commit message (a squash merge copies each one into main):

$findings

A title or description: gh pr edit ${number} --title <a clean title>, or --body-file <a file without it>, and merge again. A commit message: reword it on the branch (git rebase, or git reset --soft to the commit before it and commit again) and force push from the main session, since the branch is already pushed."
