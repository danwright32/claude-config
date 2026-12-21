#!/usr/bin/env bash
#
# ai-review-on-push.sh
# Claude Code PostToolUse(Bash) hook.
#
# Start an advisory AI review of what a `git push` just sent, once per push, in the background
# (claude-config#433). Two of the ten confirmed findings in the 2026-09-18 Slate review were class
# fixes that missed a sibling: `deleteEvent` skipped when its twin got a typed error, and the
# webhook first send skipped when every retry path got the attempt claim (slate#2561,
# #2563). No scan can see that class; an independent reader did, by reading. So this hands the
# pushed diff to `claude -p` with the review prompt in lib/ai-review-prompt.txt and lets the answer
# arrive on a later prompt through ai-review-nudge.sh.
#
# ONLY WHERE THE PUSH GATE DOES NOT REVIEW (claude-config#1007). Since #599, pr-review-push-gate.sh
# holds every push of a branch other than the default one for the lessons review of the WHOLE
# branch (merge base to head, every file type, the same reviewer, on both Macs), so this review of
# the pushed code files would be a second model run over a subset of the same diff (L301). It
# stands down wherever that gate holds the push, and runs only where the gate does not: a push of
# the default branch, and a push carrying the gate's override SKIP_PR_REVIEW=1. Which pushes the
# gate holds is asked of the gate's own predicate, mt_push_gate_scope in lib/merge-target.sh, never
# a copy of it (L261). It is asked AFTER the push, so it reads the branch the command left the
# checkout on; a command that pushes a branch and then switches to the default one in the same
# breath is judged as a push of the default branch.
#
# IT NEVER BLOCKS AND IT ADDS NO WAIT TO THE PUSH. Every path here exits 0, and the review itself
# runs in a process this hook starts and does not wait for (`nohup ... &` then `disown`, with all
# three standard streams redirected so nothing holds the hook's pipes open). A blocking version
# teaches people to set the skip variable, which is the one habit a review cannot afford. The hook
# does exactly four things before it returns: decide this was a successful push, compute the diff,
# write the pending marker, start the runner.
#
# WHAT IS REVIEWED. The diff of code files only (ts, tsx, js, jsx, py, sh, sql) over the range the
# push added. That range is NOT what a PreToolUse hook reads: after the push the branch's upstream
# IS its HEAD, so the plain push answer (ps_merge_base) falls through to HEAD~1 and a three commit
# push would be reviewed one commit short. So the base comes from ps_pushed_base in lib/push-scope.sh,
# which tries, each step only when the one before it cannot answer:
#   1. the upstream's previous tip, from its reflog, when it is an ancestor of HEAD: exactly what
#      this push added, on a branch pushed before;
#   2. the merge-base with the remote's default branch: the whole branch, on a first push;
#   3. ps_merge_base over ps_base_ref, the plain push answer, which lands on HEAD~1.
#
# SKIPS, each said out loud in one line, because a silent skip is indistinguishable from a review
# that found nothing (L98):
#   - the push did not succeed (tool_response.exit_code non-zero, or the command was interrupted);
#     when the payload cannot say, the review goes ahead;
#   - pr-review-push-gate.sh held this push for the lessons review of the whole branch, which reads
#     everything this review would (see above);
#   - the push sent no commits: it only deletes remote branches, or no repository or commit was
#     found (the same predicate's answer, so a delete pushed from the default branch is not
#     reviewed as though HEAD's last range had just gone out);
#   - `claude` is not on PATH;
#   - python3 is not on PATH, which is what the background reviewer runs under;
#   - CLAUDE_DETACHED_RUN is set (a headless run has nobody to read the review);
#   - this computer is not one AI_REVIEW_HOSTS names (default: the work Mac, Dans-MacBook-Pro);
#   - SKIP_AI_REVIEW_CHECK=1 was put on the push command;
#   - the diff is empty (no code files changed), or over the size cap.
#
# WHAT THE REVIEWER IS SHOWN FIRST: the complete list of files the push changed, each marked shown
# or not shown (claude-config#533), so a file the code filter dropped cannot read as unchanged.
#
# WHAT THE REVIEWER IS SHOWN, and why it is more than the diff. The first real run of this hook
# (2026-09-18, sonnet, a fixture where createEvent got a typed error and its twin deleteEvent did
# not) answered "No issues found.", correctly, because a three line diff context never put
# deleteEvent in front of it. The class this exists to catch is by definition NOT in the diff. In
# Slate the two real pairs from the review sit 98 and 265 lines apart in one file, so wider context
# alone would not show them either. So the input is the diff with 20 lines of context, FOLLOWED by
# the full contents at the pushed revision of each changed code file, appended smallest first for
# as long as the size budget lasts, each headed `===== FULL FILE`. Files left out are named in the
# start line. AI_REVIEW_FULL_FILES=0 sends the diff alone.
#
# THE SIZE CAP IS MEASURED, not guessed (L172). Over the last 200 first-parent commits on Slate main
# (measured 2026-09-18; each is one squash merged push): the code-only diff at -U20 was median
# 40 KB, p95 132 KB, p99 242 KB, largest 291 KB, and 3 of 200 changed no code file, so the 300 KB
# cap on the DIFF skips none of them and refuses only a diff a reader could not use either. The
# full contents of the changed code files were median 108 KB (6 files), p90 430 KB, largest 712 KB;
# diff plus every file fits under 300 KB for 147 of 200 and the rest get the smaller files. Sending
# every file regardless was rejected because it would send 400 KB or more on 36 of 200 pushes, which
# is Dan's usage allowance for a review a reader could not finish either. Override with
# AI_REVIEW_MAX_BYTES; the same number bounds the diff and the whole input.
#
# THE MODEL is `sonnet` by default (AI_REVIEW_MODEL overrides it). This runs on Dan's subscription,
# so it costs usage allowance rather than money, and a review is worth a mid-tier model's attention
# and not more. The budget per review is AI_REVIEW_DEADLINE_SECONDS (240 by default), enforced in
# the runner, which records a review that did not finish rather than leaving a pending marker for
# ever. Measured 2026-09-18 with sonnet, four other agents running: the planted fixture above
# (one file, 1 KB) took 9 s end to end through the hook and was caught; real Slate commit 962a568
# took 130 s with the diff plus all 8 changed files (289 KB, just under the cap) and 193 s on its bare
# 30 KB diff, which is 80 percent of the deadline. If unfinished reviews start appearing, raise the
# deadline before anything else.
#
# THE LESSONS go in on purpose, and the rest of the global config stays out (claude-config#539): the
# runner switches CLAUDE.md loading off and reads every LESSONS-INDEX-*.md beside the hooks into the
# prompt (AI_REVIEW_LESSONS_DIR moves where it looks). Measured 2026-09-23 with sonnet on a 12 line
# diff repeating lesson L215: 90,533 input tokens inheriting the whole config, 79,193 with only the
# lessons, 6 s and 7 s, so the deadline above needs nothing. Three runs of the new prompt all cited a
# fitting lesson (L215 twice, L10 once), which the old one never did; that took the lesson number in
# the OUTPUT FORMAT's own example line, because an instruction the example contradicted was ignored
# (L270). The prompt travels as one argument, about 112 KB of a 1 MB ARG_MAX.
#
# State: $HOME/.claude/state/ai-review/<repo key>-<head sha>.txt (.pending while it runs), where the
# key is a hash of the origin URL; see lib/ai-review-common.sh. AI_REVIEW_STATE_DIR moves it.
#
# Fails QUIET on a payload it cannot read, and OPEN everywhere else: nothing here can stop a push
# that has already happened. A library it cannot load is said once, on a call naming a push
# (claude-config#1922).

set -uo pipefail

# Its own folder cut from its path in bash, never by dirname (claude-config#2081, #2130).
case "${BASH_SOURCE[0]}" in */*) HOOK_DIR="${BASH_SOURCE[0]%/*}" ;; *) HOOK_DIR=. ;; esac
HOOK_DIR="$(cd "${HOOK_DIR:-/}" && pwd)"
# shellcheck source=lib/hook-notice.sh
. "$HOOK_DIR/lib/hook-notice.sh" 2>/dev/null || hook_allow_notice() {  # the library is missing
  printf '%s\n' "$1" >&2
  printf '{"systemMessage": "%s (lib/hook-notice.sh is missing beside this hook)"}\n' "${1//[^A-Za-z0-9 .,:;()\/_=+#-]/}"; exit 0; }

# Taken raw, before the libraries load, so a library that will not load can still be told apart
# from a call this never reviews.
payload="$(cat)"

# A library this hook cannot load is not a push with nothing to review (claude-config#1922): it used
# to stop here in silence. Said once, and only on a call whose raw text names a push.
did_not_run() {   # $1 = what went wrong, as a clause
  case "$payload" in
    *push*) hook_allow_notice "LESSONS REVIEW ON PUSH DID NOT RUN: ai-review-on-push.sh $1, so no lessons review of this push was started here; the merge gate will start one or say why." PostToolUse ;;
  esac
  exit 0
}
# merge-target.sh sources push-scope.sh, and holds the push gate's own answer to which pushes it
# holds (mt_push_gate_scope).
# shellcheck source=lib/merge-target.sh
{ . "$HOOK_DIR/lib/merge-target.sh" 2>/dev/null && declare -F mt_push_gate_scope >/dev/null; } \
  || did_not_run "could not load lib/merge-target.sh${MT_UNLOADED:+, which stopped at lib/$MT_UNLOADED, a library it loads} (reinstall the hooks with claude-sync pull)"
# shellcheck source=lib/ai-review-common.sh
. "$HOOK_DIR/lib/ai-review-common.sh" 2>/dev/null \
  || did_not_run "could not load lib/ai-review-common.sh (reinstall the hooks with claude-sync pull)"
# The building of a review's diff, kept out of ai-review-common.sh, which many hooks load (#5550).
# shellcheck source=lib/ar-review-diff.sh
. "$HOOK_DIR/lib/ar-review-diff.sh" 2>/dev/null \
  || did_not_run "could not load lib/ar-review-diff.sh (reinstall the hooks with claude-sync pull)"

# Cleaned before anything parses it: a lone surrogate escape made jq read nothing (claude-config#1944).
payload="$(ps_clean_payload "$payload")"
# What the segmented form hides is judged in a run of its own, in what is left of this hook's
# registered time limit, which is the number here. This hook runs after the command, and says
# so, so that it is never told the command was refused or should be sent again (claude-config#3739).
ps_both_readings "$payload" 15 after
parsed="$(ps_parse_payload "$payload" segmented)" || exit 0
cmd="${parsed%%$'\x1f'*}"
cwd="${parsed#*$'\x1f'}"
[ -n "$cmd" ] || exit 0

# Only a push, judged by the leading tokens of each segment, never a mention of one.
ps_is_git_push "$cmd" || exit 0

say() { printf 'ai-review: %s\n' "$1"; exit 0; }

[ -n "${CLAUDE_DETACHED_RUN:-}" ] && say "skipped: this is a detached run, so nobody is here to read a review."

if ps_has_override "$cmd" SKIP_AI_REVIEW_CHECK; then
  say "skipped: SKIP_AI_REVIEW_CHECK=1 was set on the push. Tell Dan why the review was skipped; never skip it silently."
fi

# Which computers review at all. This hook syncs to both of Dan's Macs, and he wants the review on
# the work computer only (2026-09-18), so the list names that one and every other skips out loud.
# The short name, the one reading every hook makes (ar_host, over lib/this-mac.sh,
# claude-config#2561). AI_REVIEW_HOSTS is space separated; `*` means every computer.
# AI_REVIEW_HOST judges as a named machine instead of this one, for the suite.
review_hosts="${AI_REVIEW_HOSTS-Dans-MacBook-Pro}"
. "$HOOK_DIR/lib/this-mac.sh" 2>/dev/null \
  || did_not_run "could not load lib/this-mac.sh, so which computer this is could not be read (reinstall the hooks with claude-sync pull)"
this_host="$(ar_host)"
# Matched as text, never looped over unquoted: an unquoted `*` expands to the files in the working
# directory, so the one value meaning everywhere would match nowhere.
host_allowed=0
padded=" $(printf '%s' "$review_hosts" | tr -s '[:space:]' ' ') "
case "$padded" in *" * "*) host_allowed=1 ;; esac
if [ -n "$this_host" ]; then
  case "$padded" in *" $this_host "*) host_allowed=1 ;; esac
fi
[ "$host_allowed" -eq 1 ] \
  || say "skipped: this computer (${this_host:-unknown}) is not one AI_REVIEW_HOSTS names (${review_hosts:-none}), so no review runs here."

# Did the push succeed? The payload says so through tool_response.exit_code. A push that was
# refused sent nothing, so there is nothing to review; a payload with no exit code is read as
# success, because a review of a push that did happen is worth more than silence over one that
# might not have.
fields="$(ar_payload_fields "$payload")" || fields=""
rest="${fields#*$'\x1f'}"
session_id="${rest%%$'\x1f'*}"
rest="${rest#*$'\x1f'}"
push_exit="${rest%%$'\x1f'*}"
push_interrupted="${rest#*$'\x1f'}"
case "$push_exit" in
  ''|0|null) : ;;
  *) say "skipped: the push did not succeed (exit $push_exit), so there is nothing to review." ;;
esac
[ "$push_interrupted" = "true" ] && say "skipped: the push command was interrupted, so there is nothing to review."

# Where the push gate held this push for the lessons review of the whole branch, that review reads
# everything this one would (claude-config#1007). Asked through the gate's own predicate, never a
# copy of it (L261), so the two cannot come to disagree about which pushes the gate covers.
raw="$(ps_parse_payload "$payload" raw)" || raw=""
raw="${raw%%$'\x1f'*}"
# The same predicate also says when the push sent no commits at all (a push that only deletes, from
# the default branch where the gate stands down too): reviewing HEAD then would read a range the
# push never sent.
mt_push_gate_scope "$cmd" "$raw" "$cwd" 2>/dev/null
case $? in
  0) say "skipped: pr-review-push-gate.sh holds this push for the lessons review of the whole branch (merge base to head, every file type), which reads everything this review would, so no second review runs." ;;
  6) say "skipped: ${MT_PUSH_GATE_WHY:-the push sends nothing to review}, so there is nothing to review." ;;
esac

command -v claude >/dev/null 2>&1 || say "skipped: no 'claude' command is on PATH, so no review can run. Install the Claude Code CLI to turn this on."

# The runner this hook starts, lib/ai-review-run.py, is a python3 program (claude-config#486). With
# no python3 the `nohup python3 ...` below died the instant it started and the line straight after
# it said the review had started in the background: a claim about something that never ran, and the
# nudge then waited for findings that were never coming (L12, L11, L98). Asked here, beside the
# other tool this hook cannot work without, so nothing is written and nothing is claimed.
command -v python3 >/dev/null 2>&1 || say "skipped: python3 is not on PATH, and the reviewer this hook starts (lib/ai-review-run.py) runs under it, so no review can run. Install python3 to turn this back on."

repo_dir="$(ps_repo_dir "$cmd" "$cwd")" || exit 0
[ -n "$repo_dir" ] || exit 0
cd "$repo_dir" 2>/dev/null || exit 0
# The code file patterns below are pathspecs, which git reads relative to the folder it runs in, so
# the review is taken from the top of the repository: from a subfolder it saw only the code under
# that folder (claude-config#4050).
typed_dir="$PWD"
repo_dir="$(git rev-parse --show-toplevel 2>/dev/null)" || repo_dir=""
[ -n "$repo_dir" ] || say "skipped: git could not name the top of the repository holding $typed_dir, so the push was not read and no review was started."
cd "$repo_dir" 2>/dev/null || say "skipped: $repo_dir, the top of the repository holding $typed_dir, could not be entered, so the push was not read and no review was started."

head_sha="$(git rev-parse HEAD 2>/dev/null)"
[ -n "$head_sha" ] || say "skipped: could not read HEAD in $repo_dir."

# The base, in the order the header gives, from the shared post push entry point
# (claude-config#441). This hook wrote the three steps out itself while the library had only the
# plain push answer; a second copy of "what did this push add" drifts invisibly (L613).
mb="$(ps_pushed_base || true)"
[ -n "$mb" ] || say "skipped: could not work out what this push added (no base commit to compare against)."

short_mb="$(git rev-parse --short "$mb" 2>/dev/null || printf '%s' "$mb")"
short_head="$(git rev-parse --short "$head_sha" 2>/dev/null || printf '%s' "$head_sha")"

repo_key="$(ar_repo_key "$repo_dir")" || say "skipped: could not key the repository in $repo_dir."
mkdir -p "$AR_STATE_DIR" 2>/dev/null || say "skipped: could not create the state directory $AR_STATE_DIR."

name="$repo_key-$head_sha"
diff_file="$AR_STATE_DIR/$name.diff"
pending_file="$AR_STATE_DIR/$name.txt.pending"
final_file="$AR_STATE_DIR/$name.txt"

# One review per push of one sha: a second push of the same tip (a retry, a push of a second
# remote) has nothing new to read.
if [ -e "$final_file" ] || [ -e "$pending_file" ]; then
  say "skipped: $short_head has already been reviewed, or its review is still running."
fi

CODE_PATHS=('*.ts' '*.tsx' '*.js' '*.jsx' '*.py' '*.sh' '*.sql')
# Generated files at no context (claude-config#591), by the same helper the pull request review uses,
# which leaves embedded base64 out (#2307); each run left out is logged here and named below.
export AR_EMBEDDED_LOG="$diff_file.embedded"
rm -f "$AR_EMBEDDED_LOG"
ar_review_diff "$(ar_generated_paths "$mb" "$head_sha" "${CODE_PATHS[@]}")" "$mb" "$head_sha" "${CODE_PATHS[@]}" > "$diff_file" 2>/dev/null \
  || { rm -f "$diff_file"; say "skipped: git could not produce the diff $short_mb..$short_head."; }

size="$(wc -c < "$diff_file" | tr -d '[:space:]')"
case "$size" in ''|*[!0-9]*) size=0 ;; esac
if [ "$size" -eq 0 ]; then
  rm -f "$diff_file"
  say "skipped: the push changed no code files (ts, tsx, js, jsx, py, sh, sql) between $short_mb and $short_head."
fi
max_bytes="${AI_REVIEW_MAX_BYTES:-307200}"
case "$max_bytes" in ''|*[!0-9]*) max_bytes=307200 ;; esac
if [ "$size" -gt "$max_bytes" ]; then
  rm -f "$diff_file"
  say "skipped: the code diff $short_mb..$short_head is $((size / 1024)) KB, over the $((max_bytes / 1024)) KB cap (AI_REVIEW_MAX_BYTES) a review can use."
fi

# EVERY file the push changed, not only the code files the diff below carries, at the TOP of the
# input (claude-config#533). The diff is filtered to code, and the reviewer used to be told it was
# everything the push added, so a workflow file the filter dropped read as a file the push never
# touched: on bidspoke 39cb11b the review reported, at critical severity, that deploy.yml had not
# been changed when it had. Each path is marked shown or not shown, and the runner reads this same
# block back to mark any finding that calls a listed file unchanged (lib/ai-review-run.py). Capped
# so a huge rename cannot crowd out the diff; past the cap the block says it is TRUNCATED, and the
# runner does not treat a truncated list as the whole truth.
list_file="$diff_file.list"
{
  total_changed="$(git diff --name-only "$mb" "$head_sha" 2>/dev/null | awk 'END { print NR }')"
  printf '===== FILES THIS PUSH CHANGED: the complete list, %s file(s), from %s..%s =====\n' "$total_changed" "$short_mb" "$short_head"
  shown="$(git diff --name-only "$mb" "$head_sha" -- "${CODE_PATHS[@]}" 2>/dev/null)"
  git diff --name-status "$mb" "$head_sha" 2>/dev/null | awk -F '\t' -v shown="$shown" '
    BEGIN { n = split(shown, s, "\n"); for (i = 1; i <= n; i++) if (s[i] != "") in_diff[s[i]] = 1 }
    NR > 500 { over++; next }
    { path = $NF; printf "%s\t%s\t%s\n", $1, path, (path in in_diff) ? "(changed, shown below)" : "(changed, not shown: only code files are in the diff)" }
    END { if (over) printf "TRUNCATED: %d more changed file(s) are not listed\n", over }'
  printf '===== END OF FILE LIST =====\n\n'
} > "$list_file" 2>/dev/null
if [ -s "$list_file" ] && cat "$list_file" "$diff_file" > "$diff_file.new" 2>/dev/null; then
  mv -f "$diff_file.new" "$diff_file"
fi
rm -f "$list_file" "$diff_file.new"

# The full contents of each changed code file, smallest first, while the budget lasts. Smallest
# first because a push that touches one large generated file and five small real ones should still
# show the five, and a file that does not fit is named rather than silently absent (L98).
files_in=0; files_out=0; left_out=""
if [ "${AI_REVIEW_FULL_FILES:-1}" != "0" ]; then
  fitted="$(ar_append_full_files "$diff_file" "$mb" "$head_sha" $((max_bytes - size)) "${CODE_PATHS[@]}")"
  files_in="${fitted%% *}"; rest_fit="${fitted#* }"
  files_out="${rest_fit%% *}"; left_out="${rest_fit#"$files_out"}"
fi
context_note="diff alone"
if [ "$files_in" -gt 0 ] || [ "$files_out" -gt 0 ]; then
  context_note="diff plus the full text of $files_in of $((files_in + files_out)) changed files"
  [ "$files_out" -gt 0 ] && context_note="$context_note; left out for size:$left_out"
fi
if [ -s "$AR_EMBEDDED_LOG" ]; then
  LC_ALL=C sort -u -o "$AR_EMBEDDED_LOG" "$AR_EMBEDDED_LOG"
  embedded_note="$(ar_embedded_note "$AR_EMBEDDED_LOG")"
  context_note="$context_note; ${embedded_note%.}"
else
  rm -f "$AR_EMBEDDED_LOG"   # kept only when it lists something, since the note may point at it
fi

branch="$(git rev-parse --abbrev-ref HEAD 2>/dev/null || true)"
[ -n "$branch" ] && [ "$branch" != "HEAD" ] || branch="$short_head"
repo_label="$(basename "$(git rev-parse --show-toplevel 2>/dev/null || printf '%s' "$repo_dir")")"
# The label is this checkout's folder, a worktree's own when pushed from one; the repository beside
# it outlives the worktree (claude-config#2236, lib/ai-review-common.sh).
repository="$(ar_repository "$repo_dir" || true)"
model="${AI_REVIEW_MODEL:-sonnet}"
started="$(date +%s)"

# The pending marker is written by the HOOK, before the runner exists, so a nudge fired in the gap
# between this exit and the runner's first instruction still sees that a review is under way.
{
  printf 'repo=%s\nrepository=%s\nbranch=%s\nsha=%s\nstarted=%s\nmodel=%s\ndeadline=%s\nsession=%s\n' \
    "$repo_label" "$repository" "$branch" "$head_sha" "$started" "$model" "$AR_DEADLINE" "$session_id"
} > "$pending_file" 2>/dev/null || { rm -f "$diff_file"; say "skipped: could not write $pending_file."; }
touch "$AR_STATE_DIR/.updated" 2>/dev/null || true

# Detached: no stdin, no stdout, no stderr, not waited for. Started by a subshell that ends at once,
# so it is never this hook's child: a runner that fails fast would otherwise exit while the line below
# is being written, and bash 3.2 drops the rest of a write its SIGCHLD interrupts (L1035, #1989).
( nohup python3 "$HOOK_DIR/lib/ai-review-run.py" \
  --state-dir "$AR_STATE_DIR" --key "$repo_key" --sha "$head_sha" \
  --repo-label "$repo_label" --repository "$repository" --branch "$branch" --repo-dir "$repo_dir" \
  --model "$model" --prompt-file "$HOOK_DIR/lib/ai-review-prompt.txt" \
  --lessons-dir "${AI_REVIEW_LESSONS_DIR:-$HOOK_DIR/..}" \
  --diff-file "$diff_file" --deadline "$AR_DEADLINE" --started "$started" \
  </dev/null >/dev/null 2>&1 & )

say "review of $repo_label $branch ($short_mb..$short_head, $((size / 1024)) KB of code diff, $context_note) started in the background with $model; findings will appear on a later prompt."
