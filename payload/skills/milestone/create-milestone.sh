#!/usr/bin/env bash
# create-milestone.sh: create or reuse a GitHub milestone and file one issue per
# phase, all assigned to it.
#
# Milestone resolution lives in ensure-milestone.sh, which every issue filing path
# shares, so this script cannot drift from the rule that an issue always belongs to
# a milestone, and re-running a plan reuses the milestone instead of twinning it.
#
# Usage:
#   create-milestone.sh <owner/name> <plan.json>
#
# plan.json shape:
#   {
#     "title": "Feature name",            # required, becomes the milestone title
#     "description": "markdown body",     # optional, milestone description
#     "due_on": "2026-09-01T00:00:00Z",   # optional, ISO8601 due date
#     "priority": "p2",                   # optional default for every issue below
#     "labels": ["enhancement"],          # optional default for every issue below
#     "design": "/abs/path/settled.html", # REQUIRED when the feature has a settled design file
#     "announce": "unasked",              # REQUIRED where the repository announces to agents:
#                                         # "yes", "no" (Dan's own recorded answer) or "unasked"
#     "issues": [                         # optional, one GitHub issue each
#       { "title": "Phase 1: ...", "body": "...", "priority": "p1",
#         "labels": ["tech-debt", "accessibility"] }
#     ]
#   }
#
# With "design", the settled design file's decision map is checked first by
# design-rounds/check-decision-map.py: a decision no requirement owns (and not marked as having no
# code consequence), or a requirement no issue names as "Requirement <number>", files nothing at all
# (exit 11), and neither does a design path that is not absolute, a file that cannot be read, or a
# file in no git checkout. A plan that passes gets one more issue at its end, "Match the settled
# design", unless it already carries one by that title (whose body then gets the design mark): done is
# the build at 100% on both halves of the design match score, and hooks/design-score-gate.sh refuses
# to close that issue or the milestone below it. Every other issue is told its pull request posts the
# current score, and the milestone's description carries the design mark (claude-config#1290, #1364).
#
# With "announce", in a repository whose entry in this Mac's dev update registry names an
# announcements channel, the milestone's description carries Dan's decision about announcing the
# feature to agents as one line, read back from GitHub before any issue is filed. A plan there with
# no "announce", a "yes" or "no" this Mac's record does not hold as his own answer, a title that
# lands in an existing milestone titled differently, or a line GitHub did not keep, files nothing
# (exit 12). The section below says why (claude-config#3669).
#
# Every issue needs a priority AND at least one category label, either its own or the
# plan-level default. Priority accepts "p2" or "priority-p2". Categories are not
# restricted to any vocabulary: any label counts, as long as it is not just a priority
# level. Apply as many as genuinely apply.
#
# A category label the repo does not have yet is created once the milestone's own
# refusals have been checked and before the milestone is touched (grey, with a
# description naming the plan that first used it), because gh refuses an issue carrying
# an unknown label. A missing label that is not a short kebab case name, or one that
# cannot be created, files nothing at all (exit 9), and a refused milestone creates no
# label.
#
# This script is the ONE issue-filing path the PreToolUse gates cannot see (they read
# the Bash command, and here the create runs inside a script), so both rules are
# enforced here instead.
#
# Set DRY_RUN=1 to print what would happen without writing to GitHub.
# Prints: CATEGORY-LABEL-CREATED <name> per label it had to make, MILESTONE <url> (or
# MILESTONE-EXISTS ...), then ISSUE <url> per issue, or WOULD-CREATE-* lines in dry run.
# On stderr: ISSUE-FAILED with the reason per issue not filed, and ISSUE-NOTE with what gh
# warned about per issue that was.
#
# Callers reach this only after the user has previewed and approved the plan, so it
# passes --create-approved. It still aborts without filing anything when the helper
# finds a near duplicate or a closed milestone with the same name, because those
# need a human decision and half filed issues are worse than none.
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ENSURE="${ENSURE_MILESTONE_SH:-$HERE/ensure-milestone.sh}"
# The filing gate, whose reader says whether a body already has its Open questions section (#1320).
OQ_GATE="${OPEN_QUESTIONS_GATE:-$HERE/../../hooks/issue_field_gate.py}"
# shellcheck source=labels-lib.sh
. "$HERE/labels-lib.sh" || {
  echo "labels-lib.sh is missing beside create-milestone.sh, so the plan's labels cannot be checked. Nothing was filed." >&2
  exit 1
}
# shellcheck source=public-text-check.sh
. "$HERE/public-text-check.sh" || {
  echo "WORK-NAME-CHECK-DID-NOT-RUN public-text-check.sh is missing beside create-milestone.sh, so whether the plan's text names a work organization or repository could not be checked. No name was found, because none was looked for. Reinstall the skills with claude-sync pull." >&2
  echo "ABORTED: no issues were filed, and nothing was created." >&2
  exit 14
}

repo="${1:-}"
plan="${2:-}"

if [[ -z "$repo" || -z "$plan" ]]; then
  echo "Usage: create-milestone.sh <owner/name> <plan.json>" >&2
  exit 1
fi
if [[ ! -f "$plan" ]]; then
  echo "Plan file not found: $plan" >&2
  exit 1
fi
if ! jq -e . "$plan" >/dev/null 2>&1; then
  echo "Plan file is not valid JSON: $plan" >&2
  exit 1
fi

title="$(jq -r '.title // empty' "$plan")"
if [[ -z "$title" ]]; then
  echo "Plan is missing a required \"title\" (used as the milestone title)." >&2
  exit 1
fi

# --- a feature with a settled design is held to its decision map (claude-config#1290) ---
# On 2026-10-17 a redesign settled 65 decisions and its PRD got 16 numbered requirements. The build
# was one issue per requirement, every one shipped and closed, and about 35 decisions nobody owned
# shipped as the old screen while the milestone read as nearly done. So a plan naming its settled
# design files nothing until the design's decision map holds (every decision owned by a requirement
# or marked as having no code consequence, and every requirement named by one of the plan's issues),
# and then the milestone gets one more issue, "Match the settled design", closed only at 100% on both
# halves of the design match score, which finds drift on the decisions that did have owners (#1364).
# Checked before the plan's other refusals, and before anything is written, so a refused plan creates
# nothing.
design="$(jq -r '.design // empty' "$plan")"
compare_added=0
if [[ -n "$design" ]]; then
  if [[ "$design" != /* ]]; then
    echo "DESIGN-NOT-ABSOLUTE the plan's \"design\" is $design, and it must be the settled design file's absolute path, so it names the same file wherever this runs." >&2
    echo "ABORTED: no issues were filed, and the milestone was not touched." >&2
    exit 11
  fi
  map_check="${DECISION_MAP_CHECK:-$HERE/../design-rounds/check-decision-map.py}"
  map_out="$(python3 "$map_check" "$design" "$plan" 2>&1)"
  map_rc=$?
  printf '%s\n' "$map_out"
  if [[ "$map_rc" -ne 0 ]]; then
    echo "ABORTED: no issues were filed, and the milestone was not touched, because the settled design's decision map does not hold (the design rounds skill's deliverable says how to write it)." >&2
    exit 11
  fi
  # The design is named by its path in the app's checkout, the same on every machine, since the score
  # and the close gate find it by that name (claude-config#1364). A design in no checkout cannot be.
  design_top="$(git -C "$(dirname "$design")" rev-parse --show-toplevel 2>/dev/null)"
  design_real="$(cd -P "$(dirname "$design")" 2>/dev/null && pwd)/$(basename "$design")"
  design_top_real="$(cd -P "$design_top" 2>/dev/null && pwd)"
  if [[ -z "$design_top" || -z "$design_top_real" || "$design_real" != "$design_top_real"/* ]]; then
    echo "DESIGN-NOT-IN-CHECKOUT the settled design $design is not inside a git checkout, so the design match score could not name it the same way on every machine. Commit it in the app's repository (the design rounds skill's deliverable)." >&2
    echo "ABORTED: no issues were filed, and the milestone was not touched." >&2
    exit 11
  fi
  design_rel="${design_real#"$design_top_real"/}"
  # The marks the close gate (hooks/design-score-gate.py) and `design_score.py post` read, written by
  # the one helper that writes them, so the writer and the readers cannot drift (score_github.py).
  marks="$(python3 -B -c 'import sys; sys.path.insert(0, sys.argv[1]); import score_github as g; print(g.mark(g.ISSUE_MARK, sys.argv[2])); print(g.mark(g.MILESTONE_MARK, sys.argv[2]))' "$HERE/../design-rounds/score" "$design_rel" 2>&1)"
  issue_mark="$(printf '%s\n' "$marks" | sed -n 1p)"
  milestone_mark="$(printf '%s\n' "$marks" | sed -n 2p)"
  if [[ "$issue_mark" != "<!-- design-score-issue "* || "$milestone_mark" != "<!-- design-score-milestone "* ]]; then
    echo "ABORTED: the design score marks could not be written ($marks), so nothing was filed." >&2
    exit 11
  fi
  # The milestone's last issue is "Match the settled design": the milestone is done when the build
  # matches the design on both halves of the design match score, not when its issues are closed, and
  # a hook refuses to close this issue or the milestone below 100% (Dan, 2026-10-19, #1364). It
  # replaced the comparison issue #1290 added, which listed differences by eye.
  match_title="Match the settled design"
  match_body="The last issue of this milestone, and the one that says it is done (claude-config#1364). Done is not every issue closed: it is the build matching the settled design, \`$design_rel\`, at 100% on both halves of the design match score. Decisions: every decision in the design's decision map met by its automated check. Pictures: every frame of the design matching the build drawn from the same fixture data, at the frame's own width.

Score it with the platform adapter (a Playwright screenshot of the fixture route on web, a snapshot test on SwiftUI), then \`python3 ~/.claude/skills/design-rounds/score/design_score.py score <capture folder>\`, and post it from the pull request with \`design_score.py post <score.json> --repo <owner/name> --pr <number>\`, which puts it here too.

A hook refuses to close this issue, or the milestone, below 100% on both halves, and an unmeasured build is never 100%. A difference Dan means to keep is settled by a new design round, or by an exception he approves, recorded in the design file in his words.

$issue_mark"
  phase_note="This milestone is built from the settled design \`$design_rel\`. This issue's pull request posts the current design match score: \`python3 ~/.claude/skills/design-rounds/score/design_score.py post <score.json> --repo <owner/name> --pr <number>\` (claude-config#1364)."
  with_match="$(mktemp)"
  trap 'rm -f "$with_match"' EXIT
  # Its level and categories are the plan's defaults, else the last phase's own, so a plan whose
  # phases each carry theirs is not refused over an issue it never wrote (lessons review of #1290).
  # A plan that carries its own Match issue keeps its words, with the mark added; every other issue
  # is told how its pull request posts the score.
  if ! jq --arg t "$match_title" --arg b "$match_body" --arg m "$issue_mark" --arg n "$phase_note" '
      (.issues // []) as $is | ($is | last) as $l
      | ([$is[] | select(.title == $t)] | length) as $own
      | .issues = [$is[] | if .title == $t
                            then .body = ((.body // "") + "\n\n" + $m)
                            else .body = ((.body // "") + "\n\n" + $n) end]
        + (if $own > 0 then [] else [{title: $t, body: $b}
            + (if (.priority // "") != "" then {} elif ($l.priority // "") != "" then {priority: $l.priority} else {} end)
            + (if ((.labels // []) | length) > 0 then {} elif (($l.labels // []) | length) > 0 then {labels: $l.labels} else {} end)] end)
      | .description = ((.description // "") + (if (.description // "") == "" then "" else "\n\n" end) + $mm)' \
      --arg mm "$milestone_mark" "$plan" >"$with_match"; then
    echo "ABORTED: the Match the settled design issue could not be added to the plan, so nothing was filed." >&2
    exit 11
  fi
  if [[ "$(jq --arg t "$match_title" '[(.issues // [])[] | select(.title == $t)] | length' "$plan")" -eq 0 ]]; then
    compare_added=1
  fi
  plan="$with_match"
fi

description="$(jq -r '.description // ""' "$plan")"
due_on="$(jq -r '.due_on // empty' "$plan")"

dry="${DRY_RUN:-}"

# --- a repository that announces carries Dan's answer about announcing (claude-config#3669) ---
# Where this Mac's dev update registry names an announcements channel for the repository, a change
# whose agents must or can act differently is announced to them under the changelog/announce label.
# Whether a FEATURE is announced is Dan's decision (2026-11-25: "it should ask me before applying
# the label. It can be part of the new feature discovery"), so the plan carries it and the
# milestone's description records it as one line, which the merge gate reads when a pull request
# closes the milestone's last open issue (hooks/require-changelog-tag.sh).
#
# "yes" and "no" put a decision in his name, so they are taken only when
# hooks/lib/announce-approval.py finds his own answer to the discovery picker on this Mac's record,
# and the line quotes the option he chose and the day. "unasked" needs nothing and says he was not
# asked yet, so a milestone made for alert fixes or an audit never carries a decision he did not
# make. The line holds no name: the answer, his option's words and a date.
#
# Refused before anything is written, like every other refusal here, with a code of its own (12).
# Cannot tell whether the repository announces is never "it does not" (L98).
HOOKS_LIB="$HERE/../../hooks/lib"
announce_given="$(jq -r 'has("announce")' "$plan")"
announce="$(jq -r 'if has("announce") then (.announce | if type == "string" then . else tojson end) else "" end' "$plan")"
# One name only (Dan, by picker, 2026-11-26): his answer about a feature counts for a milestone only
# when the picker named the feature exactly as the milestone is titled, letter case and spacing
# aside, because the merge gate looks his answers up by the title. So the plan's title is the one
# name the library is asked about, and a plan that still names the feature a second way is refused.
# The title it must equal is the MILESTONE's own on GitHub, which announce_title_holds checks below:
# on the title the plan would resolve to before any label is made (when a label is missing and the
# run is not a dry run), and on the title it did resolve to, in every run.
announce_feature_given="$(jq -r 'has("announce_feature")' "$plan")"
announces=0
announce_line=""
abort_announce() {
  echo "ABORTED: no issues were filed, and the milestone was not touched." >&2
  exit 12
}
# announce_line_for <description> [<the milestone's own title>]: asks the library for the line and
# the description carrying it. Sets line_json; the library reads the record only, and its standard
# input is not read. The feature asked about is always the plan's title. The title it is held to is
# the plan's where no second argument is given (the first question, before any milestone is
# known), and otherwise the milestone's own, which announce_title_holds passes, because
# ensure-milestone.sh reuses a milestone whose title is the plan's once everything but letters and
# digits is dropped, while the record keeps spaces and punctuation in a feature's name.
announce_line_for() {
  local held ms_title="${2:-$title}"
  held="$(mktemp)"
  printf '%s' "$1" >"$held"
  line_json="$(python3 -B "$HOOKS_LIB/announce-approval.py" milestone-line --repo "$repo" --feature "$title" --title "$ms_title" --answer "$announce" --description-file "$held" </dev/null 2>/dev/null)"
  rm -f "$held"
  [[ "$(printf '%s' "$line_json" | jq -r '.ok // false' 2>/dev/null)" == true ]]
}
# announce_title_holds <the milestone's own title>: one name only, held to the milestone's OWN
# title. The plan's title is checked against the record before anything is written; the milestone it
# resolves to can be titled differently (the comment above), and the merge gate looks Dan's answers
# up under the milestone's title. So the library is asked again under that title, and a plan whose
# title is not its milestone's own by the record's key stops here with exit 12. Called twice: on the
# title the plan WOULD resolve to, before any label is made, and on the one it did resolve to.
announce_title_holds() {
  local ms_title="$1"
  announce_line_for "$description" "$ms_title" && return 0
  if [[ -z "$line_json" ]]; then
    echo "ANNOUNCE-UNREAD hooks/lib/announce-approval.py, which python3 runs and which holds Dan's answers about announcing a feature, gave no answer, so the plan's \"announce\": \"$announce\" could not be checked against the milestone \"$ms_title\". Reinstall the hooks with claude-sync pull." >&2
  elif [[ "$announce" == unasked && "$ms_title" != "$title" ]]; then
    # Nobody put the question to him about an unasked plan, and the plan says so. The library's
    # words are about an answer of his, so this refusal says the one remedy, the title, instead.
    echo "ANNOUNCE-TITLE-APART the plan is titled \"$title\" and its milestone on GitHub is \"$ms_title\". The milestone's line about announcing is kept under the milestone's own title, so title the plan exactly as the milestone is titled, letter case and spacing aside, and run this again. The plan says nobody put the question to Dan, and nothing here changes that." >&2
  else
    echo "ANNOUNCE-NOT-HIS-ANSWER $(printf '%s' "$line_json" | jq -r '.why // ""')" >&2
    if [[ "$ms_title" != "$title" ]]; then
      echo "The plan is titled \"$title\" and its milestone on GitHub is \"$ms_title\". The merge gate looks his answers up under the milestone's own title, so title the plan exactly as the milestone is titled, letter case and spacing aside, and ask him again with a picker that names the feature that way." >&2
    fi
  fi
  echo "ABORTED: no issues were filed, and the milestone's description was not changed." >&2
  exit 12
}
if ! command -v node >/dev/null 2>&1; then
  echo "ANNOUNCE-UNREAD whether $repo announces to agents could not be told: node is not on PATH, and it reads this Mac's dev update registry. Install node, then run this again." >&2
  abort_announce
fi
reg_args=(announce-channel "$repo")
[[ -n "${CHANGELOG_REGISTRY:-}" ]] && reg_args+=("$CHANGELOG_REGISTRY")
reg_json="$(node "$HOOKS_LIB/dev-update-registry.js" "${reg_args[@]}" 2>/dev/null)"
if [[ "$(printf '%s' "$reg_json" | jq -r '.state // ""' 2>/dev/null)" != ok || "$(printf '%s' "$reg_json" | jq -r '.bad // false' 2>/dev/null)" == true ]]; then
  reg_why="$(printf '%s' "$reg_json" | jq -r '.why // ""' 2>/dev/null)"
  echo "ANNOUNCE-UNREAD whether $repo announces to agents could not be told: ${reg_why:-hooks/lib/dev-update-registry.js gave no answer that could be read} Cannot tell is never \"does not announce\", so nothing is filed until this Mac's dev update registry can say." >&2
  abort_announce
fi
if [[ -n "$(printf '%s' "$reg_json" | jq -r '.channel // ""' 2>/dev/null)" ]]; then
  announces=1
  if [[ "$announce_feature_given" == true ]]; then
    echo "ANNOUNCE-FEATURE-GONE the plan carries \"announce_feature\", which is no longer read: Dan's answer about a feature counts for a milestone only when the picker named the feature exactly as the milestone is titled, letter case and spacing aside (claude-config#3669)." >&2
    echo "Take \"announce_feature\" out of the plan. If his picker named the feature in other words than the plan's \"title\", either title the milestone as the picker named it, or ask him again with a picker that names the feature as the title." >&2
    abort_announce
  fi
  if [[ "$announce_given" != true ]]; then
    echo "MISSING-ANNOUNCE $repo announces to agents, so the plan must carry \"announce\": \"yes\", \"no\" or \"unasked\"." >&2
    echo "\"yes\" and \"no\" are Dan's own answer to the picker feature discovery asks (metadata source announce-discovery), and are taken only when this Mac's record holds that answer. \"unasked\" is for a milestone nobody asked him about (alert fixes, an audit): it needs nothing, and the milestone then says he was not asked yet." >&2
    abort_announce
  fi
  case "$announce" in
    yes|no|unasked) ;;
    *)
      echo "BAD-ANNOUNCE the plan's \"announce\" is $announce, and it must be \"yes\", \"no\" or \"unasked\"." >&2
      abort_announce ;;
  esac
  if ! announce_line_for "$description"; then
    if [[ -z "$line_json" ]]; then
      echo "ANNOUNCE-UNREAD hooks/lib/announce-approval.py, which python3 runs and which holds Dan's answers about announcing a feature, gave no answer, so the plan's \"announce\": \"$announce\" could not be checked. Reinstall the hooks with claude-sync pull." >&2
    else
      echo "ANNOUNCE-NOT-HIS-ANSWER $(printf '%s' "$line_json" | jq -r '.why // ""')" >&2
      line_how="$(printf '%s' "$line_json" | jq -r '.how // ""')"
      [[ -n "$line_how" ]] && echo "$line_how" >&2
      echo "His answer is read into this Mac's record when a Bash call runs create-milestone.sh by name in the session that asked him, so run this as a command of its own there. His answer counts for this milestone only when the picker named the feature exactly as the plan's \"title\", letter case and spacing aside: asked under another name, he is asked again under the title." >&2
    fi
    abort_announce
  fi
  announce_line="$(printf '%s' "$line_json" | jq -r '.line')"
  description="$(printf '%s' "$line_json" | jq -r '.description')"
elif [[ "$announce_given" == true ]]; then
  echo "ANNOUNCE-NOT-IN-USE $repo names no announcements channel in this Mac's dev update registry, so the plan's \"announce\" was not used and the milestone carries no line about it."
fi

# --- every issue needs a priority, checked BEFORE anything is written ----------
# Refusing beats defaulting. A silent default is how the priority labels became
# meaningless in the first place, and this runs before the milestone is touched so a
# plan missing a level files nothing at all rather than half of itself.
default_priority="$(jq -r '.priority // empty' "$plan")"
n_issues="$(jq '(.issues // []) | length' "$plan")"

# labels_for <index> : the issue's own labels, else the plan-level default, one per line
labels_for() {
  local n="$1" out
  out="$(jq -r "(.issues[$n].labels // []) | .[]" "$plan" 2>/dev/null)"
  [[ -z "$out" ]] && out="$(jq -r '(.labels // []) | .[]' "$plan" 2>/dev/null)"
  printf '%s' "$out"
}

# A category is any label that is not just a priority level, because the vocabulary is
# deliberately open: Dan restricted the levels, not the categories.
has_category() {
  local l
  while IFS= read -r l; do
    [[ -z "$l" ]] && continue
    if [[ ! "$l" =~ ^priority-[pP][0-4]$ ]]; then return 0; fi
  done <<<"$1"
  return 1
}

missing_priority=""
missing_category=""
i=0
while [[ "$i" -lt "$n_issues" ]]; do
  it="$(jq -r ".issues[$i].title // empty" "$plan")"
  lvl="$(jq -r ".issues[$i].priority // empty" "$plan")"
  [[ -z "$lvl" ]] && lvl="$default_priority"
  # "p2" and "priority-p2" are both natural to write by hand, so accept either.
  [[ "$lvl" =~ ^[pP][0-4]$ ]] && lvl="priority-${lvl}"
  if [[ ! "$lvl" =~ ^priority-[pP][0-4]$ ]]; then
    missing_priority="$missing_priority  \"${it:-<untitled issue $i>}\": ${lvl:-(none given)}"$'\n'
  fi
  if ! has_category "$(labels_for "$i")"; then
    missing_category="$missing_category  \"${it:-<untitled issue $i>}\""$'\n'
  fi
  i=$((i + 1))
done

if [[ -n "$missing_priority" ]]; then
  echo "MISSING-PRIORITY every issue needs a priority level, and these do not have a valid one:" >&2
  printf '%s' "$missing_priority" >&2
  echo "Add \"priority\" to each issue in the plan, or a plan-level \"priority\" as the default for all of them. Accepted: p0 to p4, or the full priority-p0 to priority-p4." >&2
  echo "  priority-p0 broken now, drop everything; priority-p1 important, do next; priority-p2 normal, the default for real work; priority-p3 nice to have; priority-p4 someday, maybe never." >&2
  echo "You choose the level per phase: these are your plan's phases, not something the user should have to grade. The rule is in ~/.claude/skills/milestone/NAMING.md." >&2
fi

if [[ -n "$missing_category" ]]; then
  echo "MISSING-CATEGORY every issue needs at least one label saying what it is about, and these have none:" >&2
  printf '%s' "$missing_category" >&2
  echo "Add \"labels\" to each issue in the plan, or a plan-level \"labels\" array as the default for all of them. Apply as many as genuinely apply, since a phase is often about more than one thing." >&2
  echo "A starting point, one for the kind of work (bug, enhancement, tech-debt, documentation) plus any that fit for what it touches (accessibility, ui-ux, performance, security, data-integrity, error-handling, monitoring, analytics, ci-hygiene, test-coverage, onboarding, deployment)." >&2
  echo "That list is NOT fixed. Prefer a label the repo already has (\`gh label list --limit 100\`) over a near synonym, and invent one when nothing fits rather than forcing a bad match. A priority level on its own does not count as a category." >&2
fi

if [[ -n "$missing_priority" || -n "$missing_category" ]]; then
  echo "ABORTED: no issues were filed, and the milestone was not touched." >&2
  exit 9
fi

# --- make sure every category label the plan uses exists (claude-config#1034) ---
# gh fails the WHOLE issue create on an unknown label, so the first run of a plan whose
# phases used a label new to the repo filed none of those phases and had to be re-run
# once the label was made by hand. Every label is collected across the whole plan and
# the repo's list is read once. The missing ones are made only after the milestone's
# own refusals have been checked, and before the milestone is touched, so a refused
# plan creates nothing at all. Re-running is safe: a label already there is left alone.
plan_labels=""
missing_labels=""
seen_labels=""  # the same names lowercased, which is how GitHub tells two labels apart
i=0
while [[ "$i" -lt "$n_issues" ]]; do
  # A phase with no title is never filed below, so its labels are not made either.
  if [[ -n "$(jq -r ".issues[$i].title // empty" "$plan")" ]]; then
    while IFS= read -r l; do
      [[ -z "$l" ]] && continue
      [[ "$l" =~ ^priority-[pP][0-4]$ ]] && continue  # ensure-priority-labels.sh owns these
      lb_has "$seen_labels" "$l" && continue
      seen_labels="$seen_labels"$'\n'"$(printf '%s' "$l" | tr '[:upper:]' '[:lower:]')"
      plan_labels="${plan_labels:+$plan_labels$'\n'}$l"
    done <<<"$(labels_for "$i")"
  fi
  i=$((i + 1))
done

if [[ -n "$plan_labels" ]]; then
  label_err="$(mktemp)"
  if ! existing_labels="$(lb_read "$repo" "$label_err")"; then
    echo "Could not read the label list for $repo: $(tr '\n' ' ' <"$label_err")" >&2
    echo "ABORTED: no issues were filed, and the milestone was not touched, because which of the plan's labels are missing could not be told." >&2
    rm -f "$label_err"
    exit 9
  fi
  missing_labels=""
  badly_named=""
  while IFS= read -r l; do
    lb_has "$existing_labels" "$l" && continue
    missing_labels="${missing_labels:+$missing_labels$'\n'}$l"
    # A NEW label is a short kebab case name (NAMING.md), at most GitHub's 50 characters.
    if [[ ! "$l" =~ ^[a-z0-9]+(-[a-z0-9]+)*$ || "${#l}" -gt 50 ]]; then
      badly_named="$badly_named  \"$l\""$'\n'
    fi
  done <<<"$plan_labels"
  if [[ -n "$badly_named" ]]; then
    echo "LABEL-NOT-KEBAB these labels are not in $repo yet, and a new label must be a short kebab case name (lowercase words joined by single hyphens, at most 50 characters):" >&2
    printf '%s' "$badly_named" >&2
    echo "Rename them in the plan, or use a label the repo already has (\`gh label list --limit 100\`)." >&2
    echo "ABORTED: no issues were filed, and the milestone was not touched." >&2
    rm -f "$label_err"
    exit 9
  fi
  rm -f "$label_err"
fi

label_place() {
  local want n=0 k l own
  want="$(printf '%s' "$1" | tr '[:upper:]' '[:lower:]')"
  while [[ "$n" -lt "$n_issues" ]]; do
    if [[ -n "$(jq -r ".issues[$n].title // empty" "$plan")" ]]; then
      own="$(jq -r "(.issues[$n].labels // []) | length" "$plan" 2>/dev/null)"
      k=0
      while IFS= read -r l; do
        [[ -z "$l" ]] && continue
        k=$((k + 1))
        if [[ "$(printf '%s' "$l" | tr '[:upper:]' '[:lower:]')" == "$want" ]]; then
          if [[ "$own" =~ ^[1-9] ]]; then
            printf "issue %d's label %d" "$((n + 1))" "$k"
          else
            printf "the plan's label %d" "$k"
          fi
          return 0
        fi
      done <<<"$(labels_for "$n")"
    fi
    n=$((n + 1))
  done
  printf 'a label the plan would create'
}

new_label_description="Category first used by the plan for ${title:0:60}"
ptc_open
ptc_text "the title" "$title"
ptc_text "the description" "$description"
i=0
while [[ "$i" -lt "$n_issues" ]]; do
  if ! it="$(jq -r ".issues[$i].title // empty" "$plan")"; then
    ptc_unread "issue $((i + 1))'s title"
  fi
  if [[ -n "$it" ]]; then
    if ! ib="$(jq -r ".issues[$i].body // \"\"" "$plan")"; then
      ptc_unread "issue $((i + 1))'s body"
    fi
    ptc_text "issue $((i + 1))'s title" "$it"
    ptc_text "issue $((i + 1))'s body" "$ib"
  fi
  i=$((i + 1))
done
while IFS= read -r l; do
  [[ -z "$l" ]] && continue
  ptc_text "$(label_place "$l")" "$l"
done <<<"$missing_labels"
if [[ -n "$missing_labels" ]]; then
  ptc_text "a new label's description (the title's first 60 characters)" "$new_label_description"
fi
ptc_check "$repo"
plan_text_rc=$?
ptc_close
if [[ "$plan_text_rc" -ne 0 ]]; then
  echo "ABORTED: no issues were filed, and nothing was created." >&2
  exit "$plan_text_rc"
fi
text_checked="$(ptc_digest "$repo" "$title" "$description")"

# --- the milestone's own refusals, before anything is written ---------------
# The plan's own issue count is passed through, so the "2 or more issues" threshold
# is enforced on this path too rather than only on the ad hoc filing paths. A plan
# with a single phase is a label with extra steps just as much as a single ad hoc
# issue is, so it gets the same refusal and the same visible override.
# The Match issue a settled design adds is not one of the plan's phases, so it is not counted:
# a plan of one phase is refused here as it would be with no design (lessons review of #1290).
ensure_args=("$repo" "$title" --create-approved --for-issues "$((n_issues - compare_added))" --description "$description")
[[ -n "$due_on" ]] && ensure_args+=(--due "$due_on")

# The labels below must not be made for a plan the milestone step then refuses (a
# closed or near duplicate milestone, a title not shaped like a feature, a single
# issue), or a refused plan would leave labels behind. So the helper first classifies
# the title without writing anything, and every one of its refusals stops the plan
# here. Only a change on GitHub between this read and the real resolution below, a
# milestone created or closed in those seconds, can still refuse after the labels exist.
if [[ -z "$dry" && -n "$missing_labels" ]]; then
  pre_out="$(DRY_RUN=1 MILESTONE_TEXT_CHECKED="$text_checked" bash "$ENSURE" "${ensure_args[@]}" 2>&1)"
  pre_rc=$?
  if [[ "$pre_rc" -ne 0 ]]; then
    printf '%s\n' "$pre_out"
    echo "ABORTED: no issues were filed, and nothing was created, because the milestone could not be resolved."
    exit "$pre_rc"
  fi
  # The same holds for the refusal of a plan whose title is not its milestone's own
  # (claude-config#3669): the classification names the milestone the plan would resolve to, so that
  # title is checked here, before any label exists. A classification that names no title leaves the
  # check to the one after the real resolution.
  if [[ "$announces" -eq 1 ]]; then
    pre_title="$(printf '%s\n' "$pre_out" | sed -n 's/^MILESTONE-TITLE //p' | awk 'NR <= 1')"
    if [[ -n "$pre_title" ]]; then
      announce_title_holds "$pre_title"
    fi
  fi
fi

# --- create the labels the repo is missing ----------------------------------
if [[ -n "$missing_labels" ]]; then
  label_err="$(mktemp)"
  label_failed=0
  while IFS= read -r l; do
    [[ -z "$l" ]] && continue
    if [[ -n "$dry" ]]; then
      echo "WOULD-CREATE-LABEL $l"
      continue
    fi
    lb_create "$repo" "$l" "ededed" "$new_label_description" "$label_err"
    case $? in
      0) echo "CATEGORY-LABEL-CREATED $l" ;;
      3) echo "CATEGORY-LABEL-EXISTS $l" ;;
      *) echo "LABEL-FAILED $l: $(tr '\n' ' ' <"$label_err")" >&2
         label_failed=$((label_failed + 1)) ;;
    esac
  done <<<"$missing_labels"
  rm -f "$label_err"
  if [[ "$label_failed" -gt 0 ]]; then
    echo "ABORTED: no issues were filed, and the milestone was not touched, because $label_failed label(s) the plan uses could not be created and gh would refuse every issue carrying one. Re-running is safe: labels already made are left alone." >&2
    exit 9
  fi
fi

# --- resolve the milestone through the shared helper ----------------------
ms_out="$(MILESTONE_TEXT_CHECKED="$text_checked" bash "$ENSURE" "${ensure_args[@]}" 2>&1)"
ms_rc=$?

printf '%s\n' "$ms_out"

if [[ "$ms_rc" -ne 0 ]]; then
  echo "ABORTED: no issues were filed, because the milestone could not be resolved."
  exit "$ms_rc"
fi

# The reference passed to gh must be the milestone's own TITLE: gh issue create
# matches a milestone by name, not by number (gh 2.88: "Add the issue to a
# milestone by name"). The helper reports the resolved title, which can differ in
# case or punctuation from the title this plan asked for.
verdict="$(printf '%s\n' "$ms_out" | grep -E '^(MILESTONE-EXISTS|MILESTONE-CREATED|WOULD-CREATE-MILESTONE|WOULD-REOPEN-MILESTONE)' | awk 'NR <= 1')"
resolved="$(printf '%s\n' "$ms_out" | sed -n 's/^MILESTONE-TITLE //p' | awk 'NR <= 1')"
case "$verdict" in
  # WOULD-REOPEN is the dry run's answer for a closed catch-all (claude-config#1058): the
  # milestone exists with a real title, it is only left closed, so preview against it.
  MILESTONE-EXISTS*|MILESTONE-CREATED*|WOULD-REOPEN-MILESTONE*)
    ms_ref="$resolved"
    ;;
  WOULD-CREATE-MILESTONE*)
    ms_ref="$title"  # dry run: nothing exists yet, so the plan's title is the title
    ;;
  *)
    echo "ABORTED: could not tell which milestone to use from the helper output. No issues were filed." >&2
    exit 6
    ;;
esac

if [[ -z "$ms_ref" ]]; then
  echo "ABORTED: the resolved milestone has no usable reference. No issues were filed." >&2
  exit 6
fi

# --- the line about announcing is in the milestone before any issue is filed (claude-config#3669) ---
# A milestone just created was handed its description with the line. One that was already there
# keeps its own description, with the line written into it: in place of a line it already carries,
# else as a last paragraph. Either way the description is read back from GitHub, since the merge
# gate reads it from there, and a line that is not in it stops the plan here, with nothing filed:
# written is not kept (L3). Re-running reuses the milestone.
if [[ "$announces" -eq 1 ]]; then
  # One name only is held to the title of the milestone the plan DID resolve to, in a dry run too
  # (announce_title_holds, above). The check before the labels reads the title the plan would
  # resolve to and runs only when a label is missing, so this one is the check every plan passes.
  announce_title_holds "$ms_ref"
  if [[ -n "$dry" ]]; then
    echo "WOULD-WRITE-ANNOUNCE-LINE $announce_line"
  else
    # ms_err holds what GitHub said on a failed read or write. Each message below has read it
    # before unwritten is called, so unwritten removes it: no refusal leaves it behind.
    ms_err=""
    unwritten() {
      if [[ -n "$ms_err" ]]; then rm -f "$ms_err"; fi
      echo "$1" >&2
      echo "ABORTED: no issues were filed. The milestone exists, so re-running this will reuse it." >&2
      exit 12
    }
    ms_num="$(printf '%s\n' "$verdict" | awk '{ print $2 }')"
    [[ "$ms_num" =~ ^[0-9]+$ ]] || unwritten "ANNOUNCE-LINE-UNREAD the milestone's number could not be told from the helper's answer ($verdict), so its description could not be read."
    ms_err="$(mktemp)"
    ms_json="$(gh api "repos/$repo/milestones/$ms_num" 2>"$ms_err")" \
      || unwritten "ANNOUNCE-LINE-UNREAD GitHub did not give the description of milestone $ms_num ($(tr '\n' ' ' <"$ms_err")), so the line about announcing could not be written into it or read back."
    current="$(printf '%s' "$ms_json" | jq -r '.description // ""' 2>/dev/null)"
    announce_line_for "$current" "$ms_ref" \
      || unwritten "ANNOUNCE-LINE-UNWRITTEN hooks/lib/announce-approval.py gave no line for milestone $ms_num's description ($(printf '%s' "$line_json" | jq -r '.why // "no answer"' 2>/dev/null))."
    announce_line="$(printf '%s' "$line_json" | jq -r '.line')"
    wanted="$(printf '%s' "$line_json" | jq -r '.description')"
    if [[ "$wanted" != "$current" ]]; then
      gh api -X PATCH "repos/$repo/milestones/$ms_num" -f "description=$wanted" >/dev/null 2>"$ms_err" \
        || unwritten "ANNOUNCE-LINE-UNWRITTEN GitHub refused the description of milestone $ms_num ($(tr '\n' ' ' <"$ms_err")), so it does not carry the line about announcing."
      back="$(gh api "repos/$repo/milestones/$ms_num" 2>"$ms_err" | jq -r '.description // ""' 2>/dev/null)"
      [[ "$back" == *"$announce_line"* ]] \
        || unwritten "ANNOUNCE-LINE-UNWRITTEN the line about announcing was written to milestone $ms_num, and its description, read back from GitHub, does not carry it. The merge gate reads the line from there."
    fi
    rm -f "$ms_err"
    echo "ANNOUNCE-LINE $announce_line"
  fi
fi

# --- make sure the priority labels exist before referencing one -----------
# gh fails the WHOLE issue create on an unknown label, so a repo that has never been
# labelled would lose every issue in the plan. Idempotent, so a repo already set up
# costs one read.
if [[ -z "$dry" && "$n_issues" -gt 0 ]]; then
  if ! bash "$HERE/ensure-priority-labels.sh" "$repo" >/dev/null 2>&1; then
    echo "Could not confirm the priority labels exist in $repo. Filing would fail on an unknown label, so nothing was filed. Run ensure-priority-labels.sh to see why." >&2
    exit 9
  fi
fi

# --- file one issue per phase, each assigned to that milestone ------------
n="$n_issues"
i=0
failed=0
while [[ "$i" -lt "$n" ]]; do
  it="$(jq -r ".issues[$i].title // empty" "$plan")"
  ib="$(jq -r ".issues[$i].body // \"\"" "$plan")"
  lvl="$(jq -r ".issues[$i].priority // empty" "$plan")"
  [[ -z "$lvl" ]] && lvl="$default_priority"
  [[ "$lvl" =~ ^[pP][0-4]$ ]] && lvl="priority-${lvl}"
  if [[ -z "$it" ]]; then
    i=$((i + 1)); continue
  fi
  # One --label per name, so a label containing a comma cannot be split in two.
  label_args=(--label "$lvl")
  while IFS= read -r l; do
    [[ -z "$l" ]] && continue
    [[ "$l" =~ ^priority-[pP][0-4]$ ]] && continue  # the level is already applied
    label_args+=(--label "$l")
  done <<<"$(labels_for "$i")"

  if [[ -n "$dry" ]]; then
    echo "WOULD-CREATE-ISSUE repo=$repo milestone=$ms_ref priority=$lvl labels=$(printf '%s' "$(labels_for "$i")" | tr '\n' ',' | sed 's/,$//') title=$it"
  else
    # The issue names the session that filed it, from the one shared line maker (claude-config#536).
    # This script calls gh itself, so the gate that asks for the line never sees these creates.
    # Every issue carries an Open questions section (claude-config#1279), None when the plan gave the
    # phase none, as the gate this script's creates never pass through asks of every other create.
    # Whether the body has one is asked of the filing gate's own reader, so a fenced example of the
    # heading is not taken for it and the two never read it differently (claude-config#1320). A
    # reader that cannot answer is said and the section added: a second None section is untidy, a
    # missing one is what the gate exists to stop.
    # Only its printed yes or no is an answer: a crash exits 1 as plainly as a no would (lessons review).
    oq_err="$(mktemp)"
    oq="$(python3 "$OQ_GATE" --holds-open-questions <<<"$ib" 2>"$oq_err")"
    oq_rc=$?
    if [[ $oq_rc -ne 0 || ( "$oq" != yes && "$oq" != no ) ]]; then
      echo "OPEN-QUESTIONS-UNREAD title=$it: could not ask $OQ_GATE whether the body has an Open questions section (exit $oq_rc, answer '${oq}', $(tail -1 "$oq_err" 2>/dev/null)), so one saying None was added." >&2
      oq=no
    fi
    rm -f "$oq_err"
    [[ "$oq" == no ]] && ib="$ib"$'\n\n## Open questions\n\nNone'
    sess_line="$(bash "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../hooks/lib" 2>/dev/null && pwd)/claude-session-line.sh" 2>/dev/null)" || sess_line=""
    [[ -n "$sess_line" ]] && ib="$ib"$'\n\n'"$sess_line"
    iss_err="$(mktemp)"
    iss_url="$(gh issue create --repo "$repo" --title "$it" --body "$ib" --milestone "$ms_ref" "${label_args[@]}" 2>"$iss_err")"
    iss_rc=$?
    iss_said="$(cat "$iss_err")"
    rm -f "$iss_err"
    if [[ $iss_rc -ne 0 ]]; then
      echo "ISSUE-FAILED title=$it: ${iss_said:-no reason was given (exit $iss_rc)}" >&2
      [[ -n "$iss_url" ]] && echo "gh also printed: $iss_url" >&2
      failed=$((failed + 1))
    else
      echo "ISSUE $iss_url"
      [[ -n "$iss_said" ]] && echo "ISSUE-NOTE title=$it: $iss_said" >&2
    fi
  fi
  i=$((i + 1))
done

if [[ "$failed" -gt 0 ]]; then
  echo "$failed of $n issues could not be filed. The milestone exists, so re-running this will reuse it rather than duplicate it." >&2
  exit 7
fi
exit 0
