#!/usr/bin/env bash
#
# pr-opening-check.sh: before a pull request opens, bring its branch up to date with its base and
# run on that head what would otherwise be found after it opened (claude-config#5136).
#
#   bash ~/.claude/hooks/lib/pr-opening-check.sh [--dir <folder standing on the branch>] [--base <branch>]
#   bash ~/.claude/hooks/lib/pr-opening-check.sh verdict --dir <checkout> --sha <commit> [--from <folder>]
#
# Run it from the folder standing on the branch, or name that folder with --dir, in the background:
# a round takes minutes, longer than one Bash call may run. review-before-pr-gate.sh refuses a
# gh pr create whose head has no pass recorded here, in a repository that has whole repository
# checks (see NEEDED).
#
# WHY. A fix pushed after a pull request opened starts every check again. What sent a branch back
# after opening was mostly known the moment it opened: a whole repository check that CI runs and the
# push gate did not, a base that had moved, and the lessons review of the head the merge helper
# makes when it brings the base in. A PreToolUse hook has a minute, and these take several, so the
# work is this command's and the gate reads only its record.
#
# WHAT IT DOES, in order:
#   1. Fetches the base (--base, else origin's default branch, else main) and, where the branch
#      does not hold its tip, merges it in. A merge that conflicts is undone and named: the branch
#      is left as it was.
#   2. Makes a throwaway clone of that head, borrowing this checkout's objects, told what is
#      published the way the merge helper tells its own, so every check reads the commit and
#      nothing a folder happens to hold beside it.
#   3. Runs the repository's whole repository checks there, all DERIVED, none listed here:
#        every suite the head's own push gate selects (payload/hooks/scanners-before-push.sh asked
#          for its listing), the ones it runs only when a push changes a suite included, since
#          nothing here has that gate's minute to fit in. The head's own runner
#          (payload/hooks/run-all-tests.sh) is dealt those suites and judges each as CI does;
#        every script a pull request workflow step runs on the pull request's base, or its base
#          and head (lib/ci-direct-checks.py reads .github/workflows for them).
#   4. Asks the lessons review of the head, the question the push gate asks, and waits for it.
#   5. Records the result of step 3 for the exact head, and says what failed, each by name.
#
# The lessons review is asked and waited for here, and its answer is this command's exit, but it is
# not in the record: the gate asks the review itself, in the one place that rule lives.
#
# MAIN ITSELF RED. A suite that fails on the head is run again on the base's own tip. Failing there
# too, with no more failures on the head than on the base where both say how many, it is not this
# branch's to fix: it is named as main being red, the pass is recorded with that note, and the gate
# says it when the pull request opens (Dan's answer to #5136's open question is the recommended
# one, recorded in the pull request). A suite failing more on the head than on the base is failing
# for the branch as well, and is held.
#
# NEEDED. A repository has whole repository checks when its checkout holds the push gate's own
# marker, payload/hooks/run-all-tests.sh, beside payload/hooks/scanners-before-push.sh. Anywhere
# else `verdict` answers that none is needed and the gate asks for nothing; the command still
# brings the base in and waits for the lessons review when it is run there.
#
# WHAT IT SAYS WHILE IT RUNS, each line beginning with how long it has run:
#   STARTED         once, naming the branch, the head and what will run
#   STILL RUNNING   every PR_OPENING_CHECK_BEAT_SECONDS, with how many suites have finished
#   PASSED          the record holds a pass for the head
#   FAILED          one line a check that failed, then one saying nothing was recorded as passed
#   STOPPED         it ended its own run at PR_OPENING_CHECK_DEADLINE_SECONDS, naming what it was
#                   waiting on; everything it started is stopped, and nothing counts as passed
#                   or it was ended by a signal it could answer: the same, as its last line
# A run killed outright leaves a record that says running under a process that is gone, and
# `verdict` reads that as stopped without finishing, never as running.
#
# EXIT: 0 passed, the lessons review included. 1 a check failed or the review has findings.
# 2 it could not run (no branch, uncommitted changes, no fetch, a conflict). 3 another run of the
# same head is going. `verdict` exits 0 passed, 1 failed, 3 running, 4 never run, 5 stopped without
# finishing, 10 not needed here, 2 the record could not be read.
#
# The deadline, the beat and the poll are settings, not measurements. A record is kept
# RECORD_KEEP_DAYS and removed by a later run. That is the age lib/ai-review-common.sh removes the
# lessons review's own files at: the gate reads the two together for one head, so a pass that left
# first would send a head back for a check while its review still stood.

set -uo pipefail
case "${BASH_SOURCE[0]}" in */*) LIB_DIR="${BASH_SOURCE[0]%/*}" ;; *) LIB_DIR=. ;; esac
LIB_DIR="$(cd "${LIB_DIR:-/}" && pwd)"
SELF="pr-opening-check.sh"

num_or(){ case "$1" in ''|*[!0-9]*) printf '%s' "$2" ;; *) printf '%s' "$1" ;; esac; }
DEADLINE="$(num_or "${PR_OPENING_CHECK_DEADLINE_SECONDS:-}" 1800)"
BEAT="$(num_or "${PR_OPENING_CHECK_BEAT_SECONDS:-}" 30)"
POLL="$(num_or "${PR_OPENING_CHECK_POLL_SECONDS:-}" 2)"
RECORD_KEEP_DAYS=14
# For a suite only, under the hooks' test marker: a sleep that returns at once, and the lessons
# review asked of a stand in.
SLEEP=sleep
REVIEW="$LIB_DIR/pr-review.sh"
if [ "${HOOK_TESTS_RUNNING:-}" = 1 ]; then
  SLEEP="${PR_OPENING_CHECK_SLEEP:-sleep}"
  REVIEW="${PR_OPENING_CHECK_REVIEW:-$REVIEW}"
fi

verb=run; dir=""; base=""; sha=""; from=""
case "${1:-}" in verdict|run) verb="$1"; shift ;; esac
while [ "$#" -gt 0 ]; do
  case "$1" in
    --dir) dir="${2:-}"; shift 2 || shift ;;
    --dir=*) dir="${1#--dir=}"; shift ;;
    --base) base="${2:-}"; shift 2 || shift ;;
    --base=*) base="${1#--base=}"; shift ;;
    --sha) sha="${2:-}"; shift 2 || shift ;;
    --sha=*) sha="${1#--sha=}"; shift ;;
    --from) from="${2:-}"; shift 2 || shift ;;
    --from=*) from="${1#--from=}"; shift ;;
    -h|--help) sed -n '3,8p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) printf '%s: unknown argument %s\n' "$SELF" "$1" >&2; exit 2 ;;
  esac
done
[ -n "$dir" ] || dir="$(pwd -P)"
# The lessons review is told a base only when the caller named one, as the gate at gh pr create
# tells it, so both ask one question of one record.
base_named="$base"

# The state folder's one home, and the key the lessons review files a repository under.
# shellcheck source=ai-review-common.sh
. "$LIB_DIR/ai-review-common.sh" 2>/dev/null || true
if [ -z "${AR_STATE_DIR:-}" ] || ! declare -F ar_repo_key >/dev/null; then
  printf '%s: lib/ai-review-common.sh is missing beside it, or is not the version it reads with, so where its record is kept is not known. Reinstall the hooks with claude-sync pull.\n' "$SELF" >&2
  exit 2
fi

needed(){   # $1 = a checkout -> 0 when it has whole repository checks
  [ -f "$1/payload/hooks/run-all-tests.sh" ] && [ -f "$1/payload/hooks/scanners-before-push.sh" ]
}
dur(){ if [ "$1" -ge 60 ]; then printf '%dm %02ds' "$(($1 / 60))" "$(($1 % 60))"; else printf '%ds' "$1"; fi; }
record_of(){   # $1 = a checkout, $2 = a commit -> sets rec, or returns 1
  local key
  key="$(ar_repo_key "$1")" || return 1
  [ -n "$key" ] || return 1
  rec="$AR_STATE_DIR/pr-opening-checks/$key/$2"
}
field(){   # $1 = a record, $2 = a label -> the rest of its first line under that label
  awk -F'\t' -v want="$2" '$1 == want && !seen { seen = 1; sub(/^[^\t]*\t/, ""); print }' "$1" 2>/dev/null
}
# A run is alive when the process it recorded is running and began when the record says: a process
# id alone is handed to another process once its own has gone.
alive(){   # $1 = a record
  local pid began now_began
  pid="$(field "$1" pid | cut -f1)"; began="$(field "$1" pid | cut -f2)"
  case "$pid" in ''|*[!0-9]*) return 1 ;; esac
  kill -0 "$pid" 2>/dev/null || return 1
  now_began="$(ps -o lstart= -p "$pid" 2>/dev/null | tr -s ' ')"
  [ -n "$began" ] && [ "${now_began# }" = "$began" ]
}

# ---------------------------------------------------------------------------------------------
# verdict: what the record holds for a head, in a sentence the gate can say as it is.
# ---------------------------------------------------------------------------------------------
if [ "$verb" = verdict ]; then
  top="$(git -C "$dir" rev-parse --show-toplevel 2>/dev/null)" || { printf 'the folder %s is not inside a git repository, so its opening check could not be read.\n' "$dir"; exit 2; }
  case "$sha" in ''|*[!0-9a-f]*) printf 'no commit was named with --sha, so no record could be read.\n'; exit 2 ;; esac
  if ! needed "$top"; then
    printf 'This repository has no whole repository checks (no payload/hooks/run-all-tests.sh beside payload/hooks/scanners-before-push.sh), so no opening check is asked for.\n'
    exit 10
  fi
  # A record is filed under the whole id, so a shortened one is resolved first, and an id that
  # names no commit here is said as that: answered as never run, it would send a check to a commit
  # that may already hold a pass, or to none at all.
  named="$sha"
  sha="$(git -C "$top" rev-parse --verify -q "$named^{commit}" 2>/dev/null)" \
    || { printf '%s names no commit of the repository at %s, so no opening check record could be read for it.\n' "$named" "$top"; exit 2; }
  record_of "$top" "$sha" || { printf 'the repository at %s could not be keyed, so its opening check record could not be read.\n' "$top"; exit 2; }
  short="${sha:0:7}"
  # The run reads the branch its folder stands on, so the caller that knows that folder names it
  # with --from, and the command said here is then one to run as it is.
  how="bash ~/.claude/hooks/lib/$SELF --dir ${from:-<the folder standing on the branch>}"
  if [ ! -f "$rec" ]; then
    printf 'No opening check has run on %s. Run it, in the background: %s\n' "$short" "$how"
    exit 4
  fi
  state="$(field "$rec" state)"
  started="$(num_or "$(field "$rec" started)" 0)"
  case "$state" in
    passed)
      printf 'The opening check passed on %s.\n' "$short"
      awk -F'\t' '$1 == "main-red" { printf "MAIN IS RED: %s fails on %s itself too (%s), so it was not held against this branch.\n", $2, $3, $4 }' "$rec"
      exit 0 ;;
    failed)
      printf 'The opening check failed on %s:\n' "$short"
      awk -F'\t' '$1 == "failed" { printf "  %s: %s\n", $2, $3 }' "$rec"
      out="$(field "$rec" output)"
      [ -z "$out" ] || printf 'What each said is in %s.\n' "$out"
      exit 1 ;;
    running)
      if alive "$rec"; then
        printf 'The opening check of %s is still running, %s so far.\n' "$short" "$(dur $(( $(date +%s) - started )))"
        exit 3
      fi
      printf 'The opening check of %s stopped without finishing: its record says running and the process that wrote it is gone. Run it again: %s\n' "$short" "$how"
      exit 5 ;;
    *)
      printf 'The opening check record of %s holds the state "%s", which is none of its states, so it could not be read. Run it again: %s\n' "$short" "$state" "$how"
      exit 2 ;;
  esac
fi

# ---------------------------------------------------------------------------------------------
# run
# ---------------------------------------------------------------------------------------------
t0="$(date +%s)"
elapsed(){ dur $(( $(date +%s) - t0 )); }
say(){ printf 'pr-opening-check: [%s] %s\n' "$(elapsed)" "$*"; }
work=""; runner_pid=""; direct_pids=""; rec=""; rec_mine=""
stop_group(){   # $1 = a job this shell started in a process group of its own
  local i=0
  [ -n "$1" ] || return 0
  # The group exists only once perl has run setpgrp, so the job's own pid is signalled too.
  kill -TERM -- "-$1" 2>/dev/null; kill -TERM "$1" 2>/dev/null
  while kill -0 "$1" 2>/dev/null && [ "$i" -lt 5 ]; do "$SLEEP" 1; i=$((i + 1)); done
  kill -KILL -- "-$1" 2>/dev/null; kill -KILL "$1" 2>/dev/null
  wait "$1" 2>/dev/null
  return 0
}
write_record(){   # $1 = the state; the lines after it come on stdin
  local tmp="$rec.$$.tmp"
  mkdir -p "${rec%/*}" 2>/dev/null || return 1
  {
    printf 'state\t%s\n' "$1"
    printf 'branch\t%s\nbase\t%s\t%s\nstarted\t%s\nended\t%s\n' "$branch" "$base" "$base_sha" "$t0" "$(date +%s)"
    printf 'pid\t%s\t%s\n' "$$" "$my_began"
    cat
  } > "$tmp" 2>/dev/null && mv -f "$tmp" "$rec" 2>/dev/null
}
cleanup(){
  local p
  stop_group "$runner_pid"; runner_pid=""
  for p in $direct_pids; do stop_group "$p"; done
  direct_pids=""
  # A run that ends any other way than by writing its result says so in the record it began.
  if [ -n "$rec_mine" ] && [ "$(field "$rec" state)" = running ]; then
    printf 'failed\t%s\t%s\n' "the opening check" "it ended before it had finished" | write_record failed || true
    # Its last line, so a reader of the output is not left on a line saying it is still running.
    say "STOPPED: this run was ended before it finished (a signal, or a fault of its own). Everything it started was stopped, and nothing is recorded as passed. Run it again."
  fi
  [ -z "$work" ] || rm -rf "$work"
  work=""
}
trap cleanup EXIT
trap 'exit 143' TERM
trap 'exit 130' INT
cannot(){ say "FAILED: $1 Nothing was checked, and nothing is recorded as passed."; exit 2; }

command -v git >/dev/null 2>&1 || cannot "git is not on PATH."
top="$(git -C "$dir" rev-parse --show-toplevel 2>/dev/null)" || cannot "the folder $dir is not inside a git repository."
branch="$(git -C "$top" symbolic-ref --quiet --short HEAD 2>/dev/null)" \
  || cannot "the folder $top stands on no branch. Run this from the folder standing on the branch the pull request opens on, or name it with --dir."
if [ -z "$base" ]; then
  base="$(git -C "$top" symbolic-ref --quiet --short refs/remotes/origin/HEAD 2>/dev/null)" || base=""
  base="${base#origin/}"
  [ -n "$base" ] || base=main
fi
[ "$branch" != "$base" ] || cannot "the folder $top stands on $base, the base itself, and a pull request opens on a branch of its own."
# The checks read a commit, so what the folder holds beside its commit would be judged by nothing.
dirty="$(git -C "$top" status --porcelain --untracked-files=no 2>/dev/null)" || cannot "git could not say whether $top has changes not committed."
if [ -n "$dirty" ]; then
  cannot "the folder $top has changes that are not committed ($(printf '%s\n' "$dirty" | awk 'NR <= 3 { sub(/^.. /, ""); printf "%s%s", (NR > 1 ? ", " : ""), $0 }')), and the pull request opens on commits. Commit them, then run this again."
fi
my_began="$(ps -o lstart= -p "$$" 2>/dev/null | tr -s ' ')"; my_began="${my_began# }"

# --- 1. the base, brought in ---
if ! fetched="$(git -C "$top" fetch --quiet --no-tags origin "+refs/heads/$base:refs/remotes/origin/$base" 2>&1)"; then
  cannot "origin's $base could not be fetched ($(printf '%s' "$fetched" | tr '\n' ' ' | cut -c1-300)), so the branch could not be brought up to date with it."
fi
base_sha="$(git -C "$top" rev-parse --verify -q "refs/remotes/origin/$base^{commit}" 2>/dev/null)" || cannot "origin's $base could not be read after fetching it."
before="$(git -C "$top" rev-parse --verify -q HEAD 2>/dev/null)" || cannot "the folder $top has no commit."
merged=""
if ! git -C "$top" merge-base --is-ancestor "$base_sha" "$before" 2>/dev/null; then
  if ! mergesaid="$(GIT_MERGE_AUTOEDIT=no git -C "$top" merge --quiet --no-edit "origin/$base" 2>&1)"; then
    clash="$(git -C "$top" diff --name-only --diff-filter=U 2>/dev/null | tr '\n' ' ')"
    git -C "$top" merge --abort >/dev/null 2>&1 || true
    if [ -n "$clash" ]; then
      cannot "origin's $base (${base_sha:0:7}) does not merge into $branch cleanly: both changed ${clash% }. The merge was undone and the branch is as it was. Merge origin/$base by hand, settle each file, commit, then run this again."
    fi
    cannot "origin's $base (${base_sha:0:7}) could not be merged into $branch ($(printf '%s' "$mergesaid" | tr '\n' ' ' | cut -c1-300)). The branch is as it was."
  fi
  merged=1
fi
head="$(git -C "$top" rev-parse --verify -q HEAD 2>/dev/null)" || cannot "the folder $top has no commit."
short="${head:0:7}"
record_of "$top" "$head" || cannot "the repository at $top could not be keyed, so nowhere to record the result is known."
if [ -f "$rec" ] && [ "$(field "$rec" state)" = running ] && alive "$rec"; then
  say "Another opening check of $branch at $short is already running (process $(field "$rec" pid | cut -f1)), so this one starts nothing. Wait for that one."
  rec=""; exit 3
fi
# Records nobody has written for RECORD_KEEP_DAYS, removed here so the folder does not grow for ever.
find "${rec%/*}" -type f -mtime "+$RECORD_KEEP_DAYS" -delete 2>/dev/null || true

has_checks=""; needed "$top" && has_checks=1
already=""
[ -f "$rec" ] && [ "$(field "$rec" state)" = passed ] && already=1
what="the lessons review"
[ -n "$has_checks" ] && [ -z "$already" ] && what="the whole repository checks and the lessons review"
say "STARTED: checking $branch at $short against origin/$base (${base_sha:0:7}): $what. It ends its own run after $(dur "$DEADLINE")."
[ -z "$merged" ] || say "origin/$base was brought into $branch with a merge commit, so the head is now $short (it was ${before:0:7}). Push it before the pull request opens."

out_of_time(){ [ $(( $(date +%s) - t0 )) -ge "$DEADLINE" ]; }
failures=""     # one line a failed check: <name><TAB><why>
main_red=""     # one line a suite failing on the base too: <name><TAB><base><TAB><why>
notes=""
fail_add(){ failures+="$1"$'\t'"$2"$'\n'; say "FAILED: $1: $2"; }
stopped=""

# --- the lessons review, asked now so it runs beside the suites ---
review_rc=""; review_said=""
review_args=(check --gate push --dir "$top" --sha "$head" --branch "$branch")
[ -z "$base_named" ] || review_args+=(--base-ref "origin/$base")
review_ask(){
  if [ ! -f "$REVIEW" ]; then review_rc=127; review_said="$REVIEW is missing"; return 0; fi
  review_said="$(PR_REVIEW_READ="" bash "$REVIEW" "${review_args[@]}" 2>&1 </dev/null)"; review_rc=$?
}
review_ask

# --- 2 and 3. the whole repository checks, on a clone of the head ---
clone_at(){   # $1 = a new folder, $2 = the commit to stand on -> 0 once it is a checkout of it
  local common url
  git init -q "$1" >/dev/null 2>&1 || return 1
  common="$(git -C "$top" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)"
  [ -n "$common" ] && [ -d "$common/objects" ] || return 1
  printf '%s\n' "$common/objects" > "$1/.git/objects/info/alternates" || return 1
  # Told what is published, as the checkouts suites are written for are: where origin is, the base
  # as origin's branch, and that branch as origin's default. A repository that knows no remote
  # reads the whole history as new work.
  url="$(git -C "$top" config --get remote.origin.url 2>/dev/null)"
  [ -z "$url" ] || git -C "$1" remote add origin "$url" >/dev/null 2>&1 || return 1
  git -C "$1" update-ref "refs/remotes/origin/$base" "$base_sha" >/dev/null 2>&1 || return 1
  git -C "$1" symbolic-ref refs/remotes/origin/HEAD "refs/remotes/origin/$base" >/dev/null 2>&1 || return 1
  git -C "$1" checkout -q --detach "$2" >/dev/null 2>&1
}
# The head's own runner, dealt the chosen suites as part 1 of 2 and run on that part, so each is
# judged exactly as a run of the checks judges it. Started in a process group of its own, so a
# stop takes every suite it started with it.
runner_deal(){   # $1 = a clone, $2 = a file of suite paths, $3 = where the deal goes -> 0 once dealt
  local runner="$1/payload/hooks/run-all-tests.sh"
  (cd "$1" && HOOK_TESTS_ROOT="$1" HOOK_TESTS_DEAL=1 HOOK_TESTS_SLOT=0 bash "$runner") > "$3.all" 2> "$3.err" </dev/null || return 1
  awk -F'\t' 'FILENAME == ARGV[1] { if ($0 != "") { mine[$0] = 1; want++ } ; next }
    NF >= 2 && $1 ~ /^[0-9]+$/ { print (($2 in mine) ? 1 : 2) "\t" $2; if ($2 in mine) got++ }
    END { if (got != want) exit 3 }' "$2" "$3.all" > "$3"
}
runner_start(){   # $1 = a clone, $2 = the deal, $3 = where its output goes -> sets runner_pid
  local runner="$1/payload/hooks/run-all-tests.sh"
  (cd "$1" && exec perl -e 'setpgrp(0, 0); exec @ARGV or exit 127' env -u HOOK_TESTS_DEAL \
    HOOK_TESTS_ROOT="$1" HOOK_TESTS_DEALT="$2" HOOK_TESTS_PART=1 HOOK_TESTS_PARTS=2 HOOK_TESTS_SLOT=0 \
    HOOK_TESTS_UNMEASURED_FILE="$2.still" bash "$runner") > "$3" 2>&1 </dev/null &
  runner_pid=$!
}
# How many suites have ended. The runner says so in a progress line as each ends and prints its
# result lines only once all have, so the newest progress line is read, and the result lines only
# where a runner prints no progress.
finished_in(){
  local n
  n="$(sed -n 's/^run-all-tests progress: \([0-9][0-9]*\) of [0-9][0-9]* suite(s) finished.*/\1/p' "$1" 2>/dev/null | tail -n 1)"
  [ -n "$n" ] || n="$(grep -c -E '^  (ok|FAIL|NOT RUN|UNMEASURED) ' "$1" 2>/dev/null || true)"
  printf '%s' "${n:-0}"
}
# Waits for the runner, saying it is alive every BEAT. Returns 1 when the deadline came first.
runner_wait(){   # $1 = its output, $2 = how many suites, $3 = what is running, for the line
  local said now
  said="$(date +%s)"
  while kill -0 "$runner_pid" 2>/dev/null; do
    if out_of_time; then return 1; fi
    now="$(date +%s)"
    if [ $(( now - said )) -ge "$BEAT" ]; then
      say "STILL RUNNING: $3, $(finished_in "$1") of $2 finished."
      said="$now"
    fi
    "$SLEEP" "$POLL"
  done
  return 0
}
failed_names(){   # $1 = the runner's output -> <status><TAB><suite's file name><TAB><its line>
  awk '/^  (FAIL|UNMEASURED) / { print $1 "\t" $2 "\t" $0 } /^  NOT RUN / { print "NOT RUN\t" $3 "\t" $0 }' "$1" 2>/dev/null
}
count_failed(){ local n; n="$(printf '%s' "$1" | sed -n 's/.*[^0-9]\([0-9][0-9]*\) failed.*/\1/p')"; printf '%s' "${n%%$'\n'*}"; }

if [ -n "$has_checks" ] && [ -n "$already" ]; then
  say "The whole repository checks already passed on $short (recorded in $rec), so they are not run again."
elif [ -n "$has_checks" ]; then
  rec_mine=1
  : | write_record running || cannot "the record at $rec could not be written, so a pass could not be recorded."
  work="$(mktemp -d "${TMPDIR:-/tmp}/pr-opening-check.XXXXXXXX" 2>/dev/null)" || { work=""; cannot "no folder could be made to run the checks in."; }
  # Spelled as a checkout is, with every link resolved and no doubled slash. A suite that compares
  # paths fails in a folder spelled any other way, and fails the same way in the clone of the base,
  # which would be read below as main being red.
  work_real="$(cd "$work" 2>/dev/null && pwd -P)" || work_real=""
  [ -n "$work_real" ] || cannot "the folder made to run the checks in, $work, could not be entered."
  work="$work_real"
  kept="$rec.out"; : > "$kept" 2>/dev/null || kept="$work/kept.out"
  wt="$work/head"
  if ! clone_at "$wt" "$head"; then
    fail_add "the clone" "no clone of $short could be made to run the checks in"
  else
    # Which suites: the head's own push gate, asked for its listing of this clone. The command it is
    # handed is joined from its words, so nothing reading this file takes the line for one that sends.
    python3 -c 'import json, sys; print(json.dumps({"tool_name": "Bash", "tool_input": {"command": " ".join(("git", "push", "origin", "HEAD"))}, "cwd": sys.argv[1]}))' "$wt" > "$work/push.json" 2>/dev/null
    listing="$(cd "$wt" && SCANNERS_LIST=1 bash "$wt/payload/hooks/scanners-before-push.sh" < "$work/push.json" 2> "$work/list.err")"; list_rc=$?
    printf '%s\n' "$listing" | awk '$1 == "SUITE" || $1 == "SECTION" || $1 == "WHEN-A-SUITE-CHANGES" { print $2 }' | LC_ALL=C sort -u > "$work/chosen"
    k="$(grep -c . "$work/chosen" || true)"; k="${k:-0}"
    # The scripts a pull request workflow runs on the base, or the base and the head.
    direct=""
    if [ -d "$wt/.github/workflows" ]; then
      if ! direct="$(python3 "$LIB_DIR/ci-direct-checks.py" "$wt" 2> "$work/direct.err")"; then
        fail_add "the pull request workflows" "lib/ci-direct-checks.py could not read .github/workflows ($(tr '\n' ' ' < "$work/direct.err" | cut -c1-300)), so the scripts they run on a pull request were not run"
        direct=""
      fi
    fi
    if [ "$list_rc" -ne 0 ] || [ "$k" -eq 0 ]; then
      # Reading nothing and reading everything green look alike, so no listing is a failure.
      fail_add "the push gate's listing" "payload/hooks/scanners-before-push.sh at $short did not list its whole repository suites (exit $list_rc: $(tr '\n' ' ' < "$work/list.err" | cut -c1-400)), so none was run"
    elif ! runner_deal "$wt" "$work/chosen" "$work/deal"; then
      fail_add "the suite runner" "payload/hooks/run-all-tests.sh at $short could not deal the $k suites the push gate lists ($(tail -n 3 "$work/deal.err" 2>/dev/null | tr '\n' ' ' | cut -c1-300)), so none was run"
    else
      n_direct="$(printf '%s' "$direct" | grep -c . || true)"
      say "Running $k whole repository suites the push gate lists${n_direct:+ and $n_direct script(s) the pull request workflows run} on a clone of $short."
      i=0
      while IFS=$'\t' read -r d_path d_args; do
        [ -n "$d_path" ] || continue
        i=$((i + 1))
        printf '%s\n' "$d_path" > "$work/direct.$i.name"
        if [ "$d_args" = 2 ]; then set -- "$base_sha" "$head"; else set -- "$base_sha"; fi
        # Nothing is printed between this start and the wait below that reaps it by the same name:
        # the script writes to a file of its own.
        (cd "$wt" && exec perl -e 'setpgrp(0, 0); exec @ARGV or exit 127' bash "$wt/$d_path" "$@") > "$work/direct.$i.out" 2>&1 </dev/null &
        d_pid=$!
        printf '%s\n' "$d_pid" > "$work/direct.$i.pid"
        direct_pids="$direct_pids $d_pid"
      done <<DIRECT
$direct
DIRECT
      runner_start "$wt" "$work/deal" "$kept"
      if ! runner_wait "$kept" "$k" "the whole repository suites on $short"; then
        stopped="the whole repository suites ($(finished_in "$kept") of $k had finished)"
      else
        wait "$runner_pid"; run_rc=$?; runner_pid=""
        bad_lines="$(failed_names "$kept")"
        if [ "$run_rc" -eq 0 ] && [ -z "$bad_lines" ] && grep -qxF "ALL $k SUITES PASSED" "$kept"; then
          say "All $k whole repository suites passed on $short."
        elif [ -z "$bad_lines" ]; then
          fail_add "the suite runner" "it did not report all $k suites passed (exit $run_rc; its last line: $(tail -n 1 "$kept" | cut -c1-200)), and a suite that could not run is not a pass"
        else
          # Each suite that FAILED is run on the base's own tip before it is held against the
          # branch. One that could not run or be measured is not a finding about either.
          printf '%s\n' "$bad_lines" | awk -F'\t' '$1 == "FAIL" { print $2 }' > "$work/failed.names"
          : > "$work/base.chosen"
          while IFS= read -r nm; do
            [ -n "$nm" ] || continue
            awk -v nm="$nm" '{ n = split($0, p, "/"); if (p[n] == nm) print }' "$work/chosen" >> "$work/base.chosen"
          done < "$work/failed.names"
          base_out="$work/base.out"; : > "$base_out"
          if [ -s "$work/base.chosen" ] && ! out_of_time; then
            bt="$work/base"
            if clone_at "$bt" "$base_sha"; then
              # Only the suites the base's tree holds: one the branch adds cannot be red on main.
              : > "$work/base.have"
              while IFS= read -r p; do [ -f "$bt/$p" ] && printf '%s\n' "$p" >> "$work/base.have"; done < "$work/base.chosen"
              kb="$(grep -c . "$work/base.have" || true)"; kb="${kb:-0}"
              if [ "$kb" -gt 0 ] && runner_deal "$bt" "$work/base.have" "$work/base.deal"; then
                say "Running the $kb suite(s) that failed again on origin/$base itself (${base_sha:0:7}), to tell a red main from a red branch."
                runner_start "$bt" "$work/base.deal" "$base_out"
                if runner_wait "$base_out" "$kb" "the failed suites on origin/$base itself"; then
                  wait "$runner_pid" 2>/dev/null; runner_pid=""
                else
                  stopped="the failed suites run again on origin/$base itself"
                fi
              fi
            fi
          fi
          while IFS=$'\t' read -r st nm line; do
            [ -n "$nm" ] || continue
            why="$(printf '%s' "$line" | tr -s ' ' | cut -c1-200)"
            if [ "$st" != FAIL ]; then
              fail_add "$nm" "it could not be run or measured here (${why# }), which is not a pass. If this Mac is busy, run the check again"
              continue
            fi
            base_line="$(awk -v nm="$nm" '/^  FAIL / && $2 == nm { print }' "$base_out" 2>/dev/null)"
            if [ -n "$base_line" ]; then
              here_n="$(count_failed "$line")"; base_n="$(count_failed "$base_line")"
              if [ -n "$here_n" ] && [ -n "$base_n" ] && [ "$here_n" -gt "$base_n" ]; then
                fail_add "$nm" "${why# } (it fails on origin/$base too, with $base_n failed there and $here_n here, so the branch adds to it)"
              else
                main_red+="$nm"$'\t'"origin/$base"$'\t'"${base_sha:0:7}"$'\n'
                say "MAIN IS RED: $nm fails on origin/$base itself too (${base_sha:0:7}), so it is not held against $branch."
              fi
            else
              fail_add "$nm" "${why# }"
            fi
          done <<BAD
$bad_lines
BAD
        fi
        still="$(cat "$work/deal.still" 2>/dev/null || true)"
        while IFS=$'\t' read -r s why; do
          [ -n "$s" ] && notes+="not tested on this Mac: $s: $why"$'\n' && say "Not tested on this Mac: $s: $why"
        done <<STILL
$still
STILL
      fi
      # The scripts the workflows run, each by its own exit.
      j=0
      while [ "$j" -lt "$i" ]; do
        j=$((j + 1))
        d_name="$(cat "$work/direct.$j.name")"; d_pid="$(cat "$work/direct.$j.pid")"
        while kill -0 "$d_pid" 2>/dev/null; do
          if out_of_time; then stopped="${stopped:+$stopped, and }$d_name"; break; fi
          "$SLEEP" "$POLL"
        done
        kill -0 "$d_pid" 2>/dev/null && continue
        wait "$d_pid"; d_rc=$?
        if [ "$d_rc" -ne 0 ]; then
          { printf '\n==== %s (exit %s) ====\n' "$d_name" "$d_rc"; cat "$work/direct.$j.out"; } >> "$kept" 2>/dev/null
          fail_add "$d_name" "exit $d_rc: $(tail -n 3 "$work/direct.$j.out" | tr '\n' ' ' | cut -c1-300)"
        fi
      done
    fi
  fi
  if [ -n "$stopped" ]; then
    stop_group "$runner_pid"; runner_pid=""
    for p in $direct_pids; do stop_group "$p"; done
    direct_pids=""
    fail_add "the opening check" "STOPPED after $(dur "$DEADLINE"), the bound PR_OPENING_CHECK_DEADLINE_SECONDS sets, while waiting on $stopped. Everything it started was stopped, and not one check is counted as passed. If this Mac is busy, run it again"
  fi
  if [ -n "$failures" ]; then
    { printf '%s' "$failures" | sed 's/^/failed	/'; printf 'output\t%s\n' "$kept"; } | write_record failed \
      || say "The result could not be recorded in $rec."
  else
    { printf '%s' "$main_red" | sed 's/^/main-red	/'; printf '%s' "$notes" | sed 's/^/note	/'; } | write_record passed \
      || { fail_add "the record" "the pass could not be written to $rec, so the gate cannot read it"; }
  fi
  rec_mine=""
fi

# --- 4. the lessons review of the head ---
review_state="passed"
while [ "$review_rc" = 3 ]; do
  if out_of_time; then review_state="running"; break; fi
  now="$(date +%s)"
  if [ $(( now - ${review_beat:-$t0} )) -ge "$BEAT" ]; then
    say "STILL RUNNING: the lessons review of $branch at $short."
    review_beat="$now"
  fi
  "$SLEEP" "$POLL"
  review_ask
done
review_outcome=""
case "$review_rc" in
  0) ;;
  3) ;;
  1)
    review_outcome="$(bash "$REVIEW" outcome --dir "$top" --sha "$head" 2>/dev/null </dev/null | cut -f2)"
    if [ "$review_outcome" = ok ]; then review_state="findings"
    elif [ -n "$review_outcome" ] && [ "$review_outcome" != - ]; then review_state="no review"
    else review_state="unread"; fi ;;
  *) review_state="unread" ;;
esac

# --- 5. what it came to ---
rc=0
if [ -n "$failures" ]; then
  rc=1
  say "FAILED: $branch at $short is not ready to open. $(printf '%s' "$failures" | grep -c . || true) failed: $(printf '%s' "$failures" | cut -f1 | tr '\n' ',' | sed 's/,$//; s/,/, /g'). What each said is in ${kept:-the lines above}. Fix each with a new commit, then run this again: the record is for the exact head."
fi
case "$review_state" in
  passed) ;;
  findings)
    rc=1
    say "FAILED: the lessons review of $branch at $short has findings nobody has read. What the push gate says of this head, the findings and their read key included:"
    printf '%s\n' "$review_said" ;;
  running)
    rc=1
    say "STOPPED: the lessons review of $branch at $short was still running after $(dur "$DEADLINE"), the bound PR_OPENING_CHECK_DEADLINE_SECONDS sets. It goes on running; the gate at gh pr create asks for it again." ;;
  "no review")
    say "The lessons review of $branch at $short did not finish as a review (it is recorded as $review_outcome), which is neither a pass nor findings, so it is not held against the branch here. The merge gate asks for it again." ;;
  *)
    rc=1
    say "FAILED: the lessons review of $branch at $short could not be asked (lib/pr-review.sh exit $review_rc: $(printf '%s' "$review_said" | tr '\n' ' ' | cut -c1-300))." ;;
esac
if [ "$rc" -eq 0 ]; then
  ahead=""
  pushed="$(git -C "$top" rev-parse --verify -q "refs/remotes/origin/$branch^{commit}" 2>/dev/null)" || pushed=""
  [ "$pushed" = "$head" ] || ahead=" origin does not have $short as $branch yet, so push it first."
  if [ -n "$has_checks" ]; then
    say "PASSED: $branch at $short holds origin/$base (${base_sha:0:7}), its whole repository checks passed${main_red:+ (with main red, named above)} and its lessons review is done. The pass is recorded for $short alone.$ahead"
  else
    say "PASSED: $branch at $short holds origin/$base (${base_sha:0:7}) and its lessons review is done. This repository has no whole repository checks, so none was run.$ahead"
  fi
fi
exit "$rc"
