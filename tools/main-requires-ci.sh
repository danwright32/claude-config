#!/usr/bin/env bash
#
# main-requires-ci.sh: the GitHub ruleset that makes main require the tests workflow's verdict
# (claude-config#4485).
#
# The merge gates are hooks on this Mac, so they judge only the merges that pass through them. A
# merge sent to GitHub by a route they never see (a gh run by its full path inside a program, the
# merge API called with curl, a session running somewhere else) is refused only where GitHub
# itself refuses it. This tool turns that on: one ruleset on refs/heads/main with one rule, that
# the commit status named below says success on the commit.
#
# A status and not a job's check (claude-config#5018): GitHub reports a job its own condition
# skipped as passing, a required check included, and the tests workflow skips every job on a draft
# pull request. A draft's skipped fan in would satisfy a rule that required its check. The status
# is posted only by the fan in's last step, so a head whose suites never ran carries none.
#
# Usage:
#   tools/main-requires-ci.sh show  --repo <owner>/<name>
#   tools/main-requires-ci.sh apply --repo <owner>/<name> --bypass none|admin
#   tools/main-requires-ci.sh off   --repo <owner>/<name>
#
#   show    reads only. Prints the rules GitHub has in force on main, this tool's ruleset with who
#           may bypass it, and whether the signed in account may.
#   apply   creates the ruleset, or updates it where one with its name exists, so running it twice
#           leaves one ruleset. --bypass has no default, because the two answers differ in what
#           still works: `none` lets nobody past the rule, which also refuses a commit pushed
#           straight to main (claude-sync pushes its sync commits that way); `admin` lets the
#           repository's administrators past it, always, which keeps those pushes working and
#           leaves an administrator's own token able to merge a red pull request. After writing it
#           reads the ruleset back from GitHub and fails when what is live is not what it sent.
#   off     turns the ruleset off (enforcement disabled) and keeps it, rule and bypass list
#           included, so `apply` turns the same one back on. Nothing here deletes a ruleset. It
#           fails when GitHub goes on listing the rule as in force on main after that.
#
# What a caller can rely on: an action missing, or apply without --repo and --bypass, writes
# nothing. apply refuses before writing when GitHub Actions has not posted the status on main's
# newest commit, since a required status nothing posts holds every pull request for ever, and when
# more than one ruleset carries its name. A read GitHub does not answer is a failure, never "no
# rule".
#
# Exit codes: 0 done and read back; 1 GitHub refused or failed, or the read back differs from what
# was sent; 2 refused before anything was written (usage, a missing tool, a state it will not
# guess about).

set -uo pipefail

# The commit status the fan in job of .github/workflows/tests.yml posts as its last step: success
# only when the deal, every part and the fan in's own steps passed, and absent from a head whose
# jobs were skipped. It is posted with the workflow's own token, so it comes from GitHub Actions,
# whose app id pins the source: a status of the same name posted by anything else does not satisfy
# the rule. tests/test-main-requires-ci.sh holds the name to the one that step posts under, and to
# no job's name.
CHECK=tested
CHECK_APP_ID=15368
# The account GitHub shows as the poster of a status made with a workflow's own token.
CHECK_POSTER="github-actions[bot]"
RULESET_NAME="main requires green CI"
BRANCH=main
# The id GitHub gives the repository admin role in a bypass list.
ADMIN_ROLE_ID=5
# The rules in force on a branch are worked out from its rulesets, so that listing can trail a
# write. After apply or off writes, the listing is read this many times in all, this many seconds
# apart, before a listing that still disagrees with the ruleset is a failure. Both are settings,
# not measurements.
INFORCE_TRIES=5
INFORCE_WAIT=3

usage() { sed -n '3,43p' "$0" >&2; exit 2; }
refuse() { printf 'main-requires-ci: %s\n' "$1" >&2; exit 2; }
failed() { printf 'main-requires-ci: %s\n' "$1" >&2; exit 1; }

action="${1:-}"; [ "$#" -gt 0 ] && shift
repo=""; bypass=""
while [ "$#" -gt 0 ]; do
  case "$1" in
    --repo) [ "$#" -ge 2 ] || usage; repo="$2"; shift 2 ;;
    --bypass) [ "$#" -ge 2 ] || usage; bypass="$2"; shift 2 ;;
    *) usage ;;
  esac
done
case "$action" in show|apply|off) ;; *) usage ;; esac
case "$repo" in
  */*/*|/*|*/|"") refuse "name the repository with --repo <owner>/<name>. Nothing was read or written." ;;
  */*) ;;
  *) refuse "name the repository with --repo <owner>/<name>. Nothing was read or written." ;;
esac
if [ "$action" = apply ]; then
  case "$bypass" in
    none|admin) ;;
    *) refuse "apply needs --bypass none or --bypass admin, and has no default: none lets nobody past the rule, which also refuses commits pushed straight to main; admin lets the repository's administrators past it. Nothing was written." ;;
  esac
elif [ -n "$bypass" ]; then
  usage
fi
for tool in gh jq; do
  command -v "$tool" >/dev/null 2>&1 || refuse "$tool is not on PATH. Nothing was read or written."
done

# One read of GitHub. Prints the answer; on a failure says what GitHub said and stops.
read_api() {  # $1 = what is being read, in words, $2.. = gh api's arguments
  local what="$1" out; shift
  out="$(gh api "$@" 2>&1)" || failed "GitHub did not answer for $what: ${out:0:400}"
  printf '%s' "$out"
}

# The ids of the rulesets carrying this tool's name, one a line.
named_ids() {
  local list
  list="$(read_api "the repository's rulesets" "repos/$repo/rulesets?per_page=100")" || exit 1
  printf '%s' "$list" | jq -r --arg name "$RULESET_NAME" '.[] | select(.name == $name) | .id' \
    || failed "the list of rulesets GitHub sent could not be read as JSON."
}

body_for() {  # $1 = none | admin ; prints the ruleset to send
  jq -n --arg name "$RULESET_NAME" --arg ref "refs/heads/$BRANCH" --arg check "$CHECK" \
     --argjson app "$CHECK_APP_ID" --argjson role "$ADMIN_ROLE_ID" --arg bypass "$1" '{
    name: $name,
    target: "branch",
    enforcement: "active",
    conditions: {ref_name: {include: [$ref], exclude: []}},
    rules: [{
      type: "required_status_checks",
      parameters: {
        strict_required_status_checks_policy: false,
        do_not_enforce_on_create: false,
        required_status_checks: [{context: $check, integration_id: $app}]
      }
    }],
    bypass_actors: (if $bypass == "admin" then [{actor_id: $role, actor_type: "RepositoryRole", bypass_mode: "always"}] else [] end)
  }'
}

# What of a ruleset this tool decides, in one shape, so what was sent and what is live compare.
decided='{
  name, target, enforcement,
  include: (.conditions.ref_name.include // []),
  exclude: (.conditions.ref_name.exclude // []),
  rules: [(.rules // [])[] | {type, strict: .parameters.strict_required_status_checks_policy,
          checks: [(.parameters.required_status_checks // [])[] | {context, integration_id}]}],
  bypass: [(.bypass_actors // [])[] | {actor_id, actor_type, bypass_mode}]
}'

show() {
  local ids id live rules protected
  rules="$(read_api "the rules in force on $BRANCH" "repos/$repo/rules/branches/$BRANCH?per_page=100")" || exit 1
  protected="$(read_api "the branch $BRANCH" "repos/$repo/branches/$BRANCH")" || exit 1
  ids="$(named_ids)" || exit 1
  echo "Rules GitHub has in force on $BRANCH of $repo:"
  printf '%s' "$rules" | jq -r --arg branch "$BRANCH" '
    if length == 0 then "  no rule is in force on " + $branch + " from any ruleset."
    else .[] | "  " + .type + " (ruleset " + (.ruleset_id | tostring) + ")"
      + (if .type == "required_status_checks" then ": " + ([.parameters.required_status_checks[] | .context + " from app " + ((.integration_id // "any") | tostring)] | join(", "))
           + (if .parameters.strict_required_status_checks_policy then ", branch must be up to date" else "" end) else "" end)
    end' || failed "the rules GitHub sent for $BRANCH could not be read as JSON."
  printf '%s' "$protected" | jq -r '"  classic branch protection: " + (if .protection.enabled then "on" else "off" end)' \
    || failed "what GitHub sent about the branch $BRANCH could not be read as JSON."
  if [ -z "$ids" ]; then
    echo "The ruleset \"$RULESET_NAME\": not made yet."
    return 0
  fi
  for id in $ids; do
    live="$(read_api "ruleset $id" "repos/$repo/rulesets/$id")" || exit 1
    echo "The ruleset \"$RULESET_NAME\" (id $id):"
    printf '%s' "$live" | jq -r '
      "  enforcement: " + .enforcement,
      "  on: " + ((.conditions.ref_name.include // []) | join(", ")),
      ((.rules // [])[] | "  requires: " + ([(.parameters.required_status_checks // [])[] | .context + " from app " + ((.integration_id // "any") | tostring)] | join(", "))),
      "  may bypass: " + (if ((.bypass_actors // []) | length) == 0 then "nobody"
         else ([.bypass_actors[] | (if .actor_type == "RepositoryRole" and .actor_id == 5 then "the repository admin role" else .actor_type + " " + (.actor_id | tostring) end) + " (" + .bypass_mode + ")"] | join(", ")) end),
      "  the signed in account may bypass it: " + (.current_user_can_bypass // "not said")' \
      || failed "ruleset $id as GitHub sent it could not be read as JSON."
  done
}

# Reads the rules in force on the branch until they agree with the ruleset just written: its
# required check listed (after apply), or no rule of that ruleset listed (after off).
await_inforce() {  # $1 = listed | gone, $2 = the ruleset's id
  local want="$1" id="$2" try=1 inforce listed
  while :; do
    inforce="$(read_api "the rules in force on $BRANCH" "repos/$repo/rules/branches/$BRANCH?per_page=100")" || exit 1
    if [ "$want" = listed ]; then
      listed="$(printf '%s' "$inforce" | jq -r --arg check "$CHECK" --argjson id "$id" 'any(.[]; .type == "required_status_checks" and .ruleset_id == $id and any(.parameters.required_status_checks[]; .context == $check))' 2>/dev/null)"
    else
      listed="$(printf '%s' "$inforce" | jq -r --argjson id "$id" 'any(.[]; .ruleset_id == $id)' 2>/dev/null)"
    fi
    case "$want:$listed" in
      listed:true|gone:false) return 0 ;;
      listed:false|gone:true) ;;
      *) failed "the rules GitHub sent for $BRANCH could not be read as JSON." ;;
    esac
    if [ "$try" -ge "$INFORCE_TRIES" ]; then
      if [ "$want" = listed ]; then
        failed "ruleset $id reads back as sent, but after $try reads, $INFORCE_WAIT seconds apart, GitHub does not list its required check among the rules in force on $BRANCH. Run: tools/main-requires-ci.sh show --repo $repo"
      fi
      failed "ruleset $id reads back as disabled, but after $try reads, $INFORCE_WAIT seconds apart, GitHub still lists a rule of it among the rules in force on $BRANCH, so the rule may still be holding merges. Run: tools/main-requires-ci.sh show --repo $repo"
    fi
    if [ "$want" = listed ]; then
      echo "GitHub does not list the rule as in force on $BRANCH yet (read $try of $INFORCE_TRIES); reading again in $INFORCE_WAIT seconds." >&2
    else
      echo "GitHub still lists the rule as in force on $BRANCH (read $try of $INFORCE_TRIES); reading again in $INFORCE_WAIT seconds." >&2
    fi
    sleep "$INFORCE_WAIT"
    try=$((try + 1))
  done
}

case "$action" in
  show)
    show ;;

  apply)
    # Newest first, so the first status of the name is the one GitHub reads for the commit.
    posted="$(read_api "the statuses on $BRANCH's newest commit" "repos/$repo/commits/$BRANCH/statuses?per_page=100")" || exit 1
    poster="$(printf '%s' "$posted" | jq -r --arg check "$CHECK" 'if type != "array" then error("not a list") else ([.[] | select((.context // "" | ascii_downcase) == ($check | ascii_downcase))] | first | if . == null then "" else (.creator.login // "nobody GitHub names") end) end')" \
      || failed "the statuses GitHub sent for $BRANCH could not be read as JSON."
    [ -n "$poster" ] || refuse "no status named $CHECK has been posted on $BRANCH's newest commit in $repo. A required status that nothing posts holds every pull request for ever, so nothing was written. Wait for the tests workflow's run on that commit to finish, then check the name its fan in posts under in .github/workflows/tests.yml against CHECK in this file."
    [ "$poster" = "$CHECK_POSTER" ] || refuse "the newest status named $CHECK on $BRANCH's newest commit in $repo was posted by $poster, not by $CHECK_POSTER, and the rule takes it from GitHub Actions (app $CHECK_APP_ID) alone, so it holds every pull request for ever. Nothing was written."
    ids="$(named_ids)" || exit 1
    count="$(printf '%s\n' "$ids" | grep -c .)"
    [ "$count" -le 1 ] || refuse "$count rulesets in $repo are named \"$RULESET_NAME\" (ids $(printf '%s' "$ids" | tr '\n' ' ')), and this tool keeps one. Nothing was written. Remove the extra one in the repository's settings, under Rules, then run this again."
    body="$(body_for "$bypass")" || failed "jq could not write the ruleset to send. Nothing was written."
    if [ "$count" -eq 0 ]; then
      answer="$(printf '%s' "$body" | gh api -X POST "repos/$repo/rulesets" --input - 2>&1)" \
        || failed "GitHub refused to create the ruleset: ${answer:0:600}"
      id="$(printf '%s' "$answer" | jq -r '.id // empty' 2>/dev/null)"
      [ -n "$id" ] || failed "GitHub answered the create with no ruleset id, so what it made cannot be read back: ${answer:0:400}"
      echo "Created the ruleset \"$RULESET_NAME\" (id $id) in $repo."
    else
      id="$ids"
      answer="$(printf '%s' "$body" | gh api -X PUT "repos/$repo/rulesets/$id" --input - 2>&1)" \
        || failed "GitHub refused to update ruleset $id: ${answer:0:600}"
      echo "Updated the ruleset \"$RULESET_NAME\" (id $id) in $repo."
    fi
    live="$(read_api "ruleset $id, to read back what is live" "repos/$repo/rulesets/$id")" || exit 1
    want="$(printf '%s' "$body" | jq -c -S "$decided")"
    have="$(printf '%s' "$live" | jq -c -S "$decided" 2>/dev/null)"
    [ -n "$have" ] && [ "$want" = "$have" ] \
      || failed "the ruleset GitHub holds is not the one sent, on the read back. Sent: $want. Live: ${have:-not readable}. Run: tools/main-requires-ci.sh show --repo $repo"
    await_inforce listed "$id"
    show ;;

  off)
    ids="$(named_ids)" || exit 1
    count="$(printf '%s\n' "$ids" | grep -c .)"
    if [ "$count" -eq 0 ]; then
      echo "There is no ruleset named \"$RULESET_NAME\" in $repo, so there is nothing to turn off."
      show
      exit 0
    fi
    [ "$count" -eq 1 ] || refuse "$count rulesets in $repo are named \"$RULESET_NAME\" (ids $(printf '%s' "$ids" | tr '\n' ' ')), and this tool keeps one. Nothing was written. Turn them off in the repository's settings, under Rules."
    id="$ids"
    answer="$(printf '%s' '{"enforcement":"disabled"}' | gh api -X PUT "repos/$repo/rulesets/$id" --input - 2>&1)" \
      || failed "GitHub refused to turn ruleset $id off: ${answer:0:600}"
    live="$(read_api "ruleset $id, to read back what is live" "repos/$repo/rulesets/$id")" || exit 1
    [ "$(printf '%s' "$live" | jq -r '.enforcement' 2>/dev/null)" = disabled ] \
      || failed "ruleset $id does not read back as disabled. Run: tools/main-requires-ci.sh show --repo $repo"
    await_inforce gone "$id"
    echo "Turned the ruleset \"$RULESET_NAME\" (id $id) off in $repo. It is kept, and apply turns it back on."
    show ;;
esac
