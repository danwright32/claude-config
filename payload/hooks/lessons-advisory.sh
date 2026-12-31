#!/usr/bin/env bash
. "${BASH_SOURCE[0]%/*}/lib/hook-time.sh" 2>/dev/null || true
#
# lessons-advisory.sh
# Claude Code PreToolUse(Bash) hook: ADVISORY, never blocking.
#
# When a `git push` introduces code matching a pattern that a past defect was
# made of, hand Claude the specific lessons from ~/.claude/LESSONS.md that apply,
# with the files that triggered them. It injects context via
# hookSpecificOutput.additionalContext and exits 0, so the push proceeds and no
# override flag is needed.
#
# WHY ADVISORY AND NOT A GATE. The lessons are mostly design shaped (assume it
# runs twice, fail closed, never destroy good state). By push time the design is
# committed, so a gate there produces rework at the moment the pressure to skip
# is highest, and a third overridable push gate would train the reflex of typing
# SKIP_ past the two that already work.
#
# WHAT IT CANNOT DO. Its trigger list is hand written, so it only ever sees what
# that list names, and the design shaped majority of the lessons are invisible to
# any pattern match (LESSONS.md L96). It therefore NEVER reports a clean result:
# it either has something specific to say, or it says nothing at all. Silence
# from this hook means "no pattern matched", never "this push is lesson clean".
#
# It also does not read the files whose CONTENT IS rule text, LESSONS.md and the
# index generated from it, because those quote the very lessons it matches on
# (claude-config#484). See RULE_TEXT_PATH_RE below for the set and how it is kept
# in step with the sync.
#
# It also deliberately does NOT emit permissionDecision. Emitting "allow" would
# auto-approve every push and bypass both the user's confirmation and the other
# hooks on this matcher.
#
# Guards:
#   - CLAUDE_DETACHED_RUN set: nobody is reading advice in a headless run. Skip.
#   - Not a git push, or not inside a work tree ................. silent
#   - Nothing matched .......................................... silent
#   - Cooldown stamp (90s per repo AND per finding, a window this hook sets and not measured):
#     pushing again after acting
#     on the advice does not repeat it, while a DIFFERENT finding still gets
#     through rather than being swallowed by the window.
#
# Seams for tests: LESSONS_FILE overrides the lessons path, TMPDIR the cooldown
# stamp directory.
#
# The README's "The lessons advisory on every push" lists every trigger and its lessons
# (test-lessons-advisory.sh fails when the table and TRIG_IDS disagree), and says how to measure a
# trigger change before shipping it: measure-lessons-advisory.sh, beside this hook.
#
# Fails QUIET on most faults: it is an advisor, so a broken advisor should add nothing rather
# than nag. Except on a push, where a library it cannot load or a payload it cannot parse is said
# once, "LESSONS ADVISORY DID NOT RUN" (claude-config#1922), since silence there reads as a push it
# checked. The one thing it will not do quietly is lose a lesson: an id that no
# longer resolves, or a lessons file it cannot read, is reported in the advisory
# itself rather than dropped. Nor will it quietly lose the WHOLE advisory: the
# emit at the bottom is python3, and with no python3 every lesson this matched
# was found and then thrown away, on a push that then looked exactly like one
# with nothing to say (claude-config#486, L98). It stays advisory, so that is
# said on stderr with exit 1, the non blocking error, and only on a push that
# actually had advice waiting.

set -uo pipefail

[ -n "${CLAUDE_DETACHED_RUN:-}" ] && exit 0

# Its own folder cut from its path in bash, never by dirname (claude-config#2081, #2130).
case "${BASH_SOURCE[0]}" in */*) HOOK_DIR="${BASH_SOURCE[0]%/*}" ;; *) HOOK_DIR=. ;; esac
HOOK_DIR="$(cd "${HOOK_DIR:-/}" && pwd)"
# shellcheck source=lib/hook-notice.sh
. "$HOOK_DIR/lib/hook-notice.sh" 2>/dev/null || hook_allow_notice() {  # the library is missing
  printf '%s\n' "$1" >&2
  printf '{"systemMessage": "%s (lib/hook-notice.sh is missing beside this hook)"}\n' "${1//[^A-Za-z0-9 .,:;()\/_=+#-]/}"; exit 0; }

# Taken raw, before the libraries load, so a library that will not load can still be told apart
# from a call this never advises on.
payload="$(cat)"

# A library this hook cannot load, or a payload it cannot parse, is not a push with no advice
# (claude-config#1922): it used to stop here in silence, which reads exactly like a push it checked.
# Said once, and only on a call whose raw text names a push, the one call it advises on. It never
# refuses: it is advice.
did_not_run() {   # $1 = what went wrong, as a clause
  case "$payload" in
    *push*) hook_allow_notice "LESSONS ADVISORY DID NOT RUN: lessons-advisory.sh $1, so this push was not checked against the lessons." ;;
  esac
  exit 0
}
# shellcheck source=lib/push-scope.sh
. "$HOOK_DIR/lib/push-scope.sh" 2>/dev/null \
  || did_not_run "could not load lib/push-scope.sh (reinstall the hooks with claude-sync pull)"
# shellcheck source=lib/failure-handling.sh
. "$HOOK_DIR/lib/failure-handling.sh" 2>/dev/null \
  || did_not_run "could not load lib/failure-handling.sh (reinstall the hooks with claude-sync pull)"
# Which files the repository marks generated, from the reader the push review uses (claude-config#1525),
# in the library that builds a review's diff (#5550). Without it every file is scanned, and the
# advisory says so rather than reading as having checked.
# shellcheck source=lib/ar-review-diff.sh
. "$HOOK_DIR/lib/ar-review-diff.sh" 2>/dev/null || true

LESSONS_FILE="${LESSONS_FILE:-$HOME/.claude/LESSONS.md}"
COOLDOWN=90

# Cleaned before anything parses it: a lone surrogate escape made jq read nothing (claude-config#1944).
payload="$(ps_clean_payload "$payload")"
# What the segmented form hides is judged in a run of its own, in what is left of this hook's
# registered time limit, which is the number here (claude-config#3739).
ps_both_readings "$payload" 30
parsed="$(ps_parse_payload "$payload" segmented)" \
  || did_not_run "could not parse its hook payload as JSON (neither jq nor python3 read it)"
cmd="${parsed%%$'\x1f'*}"
cwd="${parsed#*$'\x1f'}"
[ -n "$cmd" ] || exit 0

ps_is_git_push "$cmd" || exit 0

# shellcheck source=lib/push-git.sh
{ . "$HOOK_DIR/lib/push-git.sh" 2>/dev/null && declare -F pg_open >/dev/null; } \
  || did_not_run "could not load lib/push-git.sh, the one reader of commits the push hooks share (reinstall the hooks with claude-sync pull)"

repo_dir="$(ps_repo_dir "$cmd" "$cwd")" || exit 0
[ -n "$repo_dir" ] || exit 0
cd "$repo_dir" 2>/dev/null || exit 0
repo_root="$(git rev-parse --show-toplevel 2>/dev/null)" \
  || did_not_run "could not find the top of the repository holding $PWD (git did not name it)"

stamp_dir="${TMPDIR:-/tmp}"
now="$(date +%s)"

# --- The added lines this push introduces ------------------------------------
# Added lines only. Matching the whole file would re-raise the same lesson on
# every push that happens to touch a file where the pattern already lived, which
# is the fastest way to teach someone to ignore this hook.
# Where the range starts and what a pending commit takes both come from the shared helpers
# (claude-config#457). This hook used the plain push range for a command that commits first, so it
# re-read the last commit already on the remote, and read every tracked change for any add while
# never reading an untracked file the add named.
base="$(ps_base_ref || true)"
commit_in_chain=0
ps_commit_in_chain "$cmd" && commit_in_chain=1
if [ "$commit_in_chain" -eq 1 ]; then
  mb="$(ps_pending_base "$base")"
else
  mb="$(ps_merge_base "$base")"
fi

# Everything below reads the pushed text, which no JSON reader has parsed, so it all runs in the C
# locale, where every byte is a character (claude-config#1900). Under a UTF-8 locale macOS awk stops
# with an error at the first pattern that scans a byte that is not UTF-8, grep never matches a line
# holding one, and cut and sed refuse the input outright, so a push carrying one such byte read as
# matching no trigger at all. Every trigger pattern is ASCII, and python3 started from here runs in
# its UTF-8 mode, which the C locale turns on.
export LC_ALL=C

diff_opts=(--unified=0 --src-prefix=a/ --dst-prefix=b/ --diff-filter=ACMR)

# A line is this push's only when the branch itself adds it (claude-config#3054). After a branch
# pushed once merges main in, the range from its upstream holds every line main gained since, and
# this advice was about lines the branch never wrote. So what that merge brought in is set apart by
# the shared answer the push gates read (ps_merged_apart, #3015); a line the conflict resolution
# adds is still the branch's and still scanned. When it cannot be set apart the whole range is
# scanned as before, and the advice says why.
from="$mb"
merge_unsplit=""
if [ -n "$mb" ]; then
  apart="$(ps_merged_apart "$mb")"
  case "$apart" in
    "apart "*) apart="${apart#apart }"; from="${apart%% *}" ;;
    "whole "*) merge_unsplit="${apart#whole }" ;;
  esac
fi

raw=""
pending_widened=0
LINES_FILE=""
reading=""
leave() {
  [ -z "$reading" ] || pg_close "$reading"
  [ -z "$LINES_FILE" ] || rm -f "$LINES_FILE" "$LINES_FILE.code" "$LINES_FILE.markers" "$LINES_FILE.flags"
}
trap leave EXIT
if [ -n "$from" ]; then
  pg_open "$repo_root" 2>/dev/null \
    || did_not_run "could not open a reading of the commits (${PG_SAID:-the reader gave no reason})"
  reading="$PG_DIR"
  head_id="$(pg_commit "$reading" HEAD 2>/dev/null)" || did_not_run "could not read which commit HEAD names in $repo_root"
  raw="$(pg_without_nulls pg_diff "$reading" "$from" "$head_id" "${diff_opts[@]}" 2>/dev/null)" \
    || did_not_run "could not read what the commits from $from to HEAD change"
fi
if [ "$commit_in_chain" -eq 1 ]; then
  raw="$raw
$(git -c core.quotePath=false diff "${diff_opts[@]}" --cached 2>/dev/null)"
  pending_list="$(ps_pending_files "$cmd")"
  [ "${pending_list%%$'\n'*}" = "WIDENED" ] && pending_widened=1
  loop_input="$(printf '%s\n' "$pending_list" | tail -n +2)" || true
  while IFS= read -r f; do
    [ -n "$f" ] && [ -f "$repo_root/$f" ] || continue
    one="$(git -C "$repo_root" -c core.quotePath=false diff "${diff_opts[@]}" -- "$f" 2>/dev/null)"
    # Nothing against the index means the file is untracked: read it whole, as a new file.
    [ -n "$one" ] || one="$(git -C "$repo_root" -c core.quotePath=false diff --no-index "${diff_opts[@]}" /dev/null "$f" 2>/dev/null)"
    raw="$raw
$one"
  done <<LOOP_INPUT
$loop_input
LOOP_INPUT
fi
[ -n "$(printf '%s' "$raw" | tr -d '[:space:]')" ] || exit 0

# --- Files whose CONTENT IS rule text (claude-config#484) ---------------------
# LESSONS.md and the index generated from it are rule text: they QUOTE the lessons about background
# work, destructive operations and retries, so scanning them matches this hook's own patterns
# against its own subject matter. The claude-config#473 push was reported for all three of those,
# purely because the generated index says the words, and an advisory that fires on every push
# touching the lessons is the one that stops being read (L36, L147).
#
# The set is named ONCE, here. The sync decides the same question with is_derived_rule_file and the
# LESSONS_FILE beside it, in claude-sync, and calling that predicate from here is not possible: the
# config root holds the installed hooks, not the sync tool, so a hook running from the installed
# copy has no claude-sync to source. What holds the two together instead is a test:
# test-lessons-advisory.sh reads this constant out of this file, reads the sync's own predicate out
# of claude-sync, and fails when a name the SYNC calls rule text would still be scanned here
# (L41, L613).
#
# It matches the index by its whole family of names rather than by the one it has today, because
# the index is being split into one file per section (claude-config#473) and the skip has to cover
# LESSONS-INDEX-<section>.md the moment those files land, not one push later.
# The literal dots are written as bracket expressions rather than as backslash escapes. This value
# is handed to awk through -v, which processes escape sequences in it, and the two awks differ:
# the one the Mac ships takes an unknown escape silently while gawk WARNS on stderr, so on Linux
# every run of this hook wrote `awk: warning: escape sequence ...` into its own stderr (L434). It
# was invisible while every path here exited 0, because Claude Code discards a PreToolUse hook's
# stderr on exit 0; the stand down below speaks on exit 1, which is where it surfaced. A bracket
# expression means the same thing to awk and to grep -E with no backslash for either to read.
# The lessons core files (claude-config#564) are the same index lines, a subset, so they are rule
# text exactly as the library files are.
RULE_TEXT_PATH_RE='(^|/)(LESSONS[.]md|LESSONS-INDEX[^/]*[.]md|LESSONS-CORE-[^/]*[.]md)$'

# path<TAB>added-line, one per added line. A rule text file is dropped at its header, so none of
# its lines reach the triggers below.
added="$(printf '%s\n' "$raw" | awk -v ruletext="$RULE_TEXT_PATH_RE" '
  /^\+\+\+ /      { f = substr($0, 7); if (f == "/dev/null" || f ~ ruletext) f = ""; next }
  /^\+\+\+/       { next }
  /^\+/           { if (f != "") print f "\t" substr($0, 2) }
')"
[ -n "$added" ] || exit 0

# --- Triggers -----------------------------------------------------------------
# Each entry: lesson ids | what was spotted | regex | second regex (both must
# appear in the same file, empty when the first is enough). Kept deliberately
# small and precise: a trigger that fires on ordinary code costs more than the
# lesson it carries.
TRIG_IDS=(
  "L10,L11,L95"
  "L13,L71"
  "L18,L19"
  "L5,L7,L9"
  "L33,L35,L77,L524"
  "L50"
  "L290,L524"
  "L313"
)
TRIG_WHAT=(
  "an error path that returns an empty or success value"
  "new scheduled, queued or background work"
  "a new route or endpoint"
  "a destructive data operation"
  "new retry or failure-handling logic"
  "a parsed value flowing into a comparison"
  "a test that waits a fixed time instead of waiting on a condition or setting the clock"
  "a workflow job added with no timeout, so a hang runs to the platform's six hour default"
)
TRIG_RE1=(
  ''
  '((^|[^[:alnum:]-]|(^|[^[:alnum:]])-+)(cron|celery|sidekiq)|setInterval|\.schedule\(|scheduleJob|CronCreate|BackgroundTasks|queue\.(add|send))'
  '((app|router|server)\.(get|post|put|patch|delete)\(|export[[:space:]]+(async[[:space:]]+)?function[[:space:]]+(GET|POST|PUT|PATCH|DELETE)|@(app|router)\.route|addEventListener\([[:punct:]]fetch)'
  '(DROP[[:space:]]+TABLE|DROP[[:space:]]+COLUMN|TRUNCATE[[:space:]]|DELETE[[:space:]]+FROM|rm[[:space:]]+-rf|fs\.rm\(|unlinkSync|\.drop\()'
  ''
  '(parseInt|parseFloat|JSON\.parse|Number\()'
  '(waitForTimeout\(|setTimeout\(|Task\.sleep|Thread\.sleep|time\.sleep\(|usleep\(|(^|[^[:alnum:]_.])sleep[[:space:]]*(\(|[0-9]))'
  ''
)
TRIG_RE2=(
  '(return[[:space:]]*(\[\]|\{\}|null|None|true|""|'"''"'|;|$)|^[[:space:]]*pass[[:space:]]*$)'
  ''
  ''
  ''
  ''
  '([<>]=?|[=!]==?)'
  ''
  ''
)
# Which FILES a trigger may fire on (a regex over the path; empty means any file). The fixed
# wait trigger is scoped to test files on purpose: the same setTimeout in production code is a
# retry's business and is covered by the retry trigger above, while in a test it is a wait on
# the machine's load. A trigger with no scope fires everywhere, exactly as before this was added.
TRIG_PATH=(
  ''
  ''
  ''
  ''
  ''
  ''
  '(^|/)(tests?|__tests__|specs?|e2e|spec|Tests)/|\.(test|spec)\.[A-Za-z]+$|(Tests?|Spec)\.swift$|(^|/)test[-_][^/]*\.(sh|py|ts|js)$|_test\.(py|go|rb)$'
  '^\.github/workflows/[^/]*\.ya?ml$'
)

# Some triggers cannot be a regex over the added lines, because what is wrong is a key that is
# ABSENT (claude-config#223). Those name a FUNCTION here instead, which is handed the file of added
# lines and answers by its exit status. Empty means the ordinary regex pair decides, exactly as
# before, so nothing that existed changes shape.
TRIG_FN=(
  'trig_error_path_returns_empty'
  'trig_background_work'
  ''
  'trig_destructive_data_op'
  'trig_retry_or_failure_handling'
  ''
  'trig_fixed_wait'
  'trig_workflow_job_without_timeout'
)

# A trigger's regex matched against the added lines READ AS CODE, through the one stripper the
# failure triggers use (lib/failure-handling.sh, L370): string contents and comments removed, and a
# shell string kept only when it is a program handed to something that runs it.
trig_code_matches(){   # $1 = a file holding the added lines  $2 = the path  $3 = the regex
  # A here-string, never a pipe: `grep -q` leaving on its first match kills the writer with SIGPIPE,
  # and under pipefail a large file then reads as no match (L183).
  grep -Eqi -- "$3" <<< "$(fh_code_only "$2" < "$1")"
}

# The background work and fixed wait triggers were word lists over raw added lines, so the words
# alone fired them: the #1477 push was told its suite "waits a fixed time" because its fixture
# arguments say sleep (claude-config#1540). Read as code, a sleep, a setTimeout, a setInterval or a
# queue in a string or a comment is silent, and the same call in code fires as before. What this can
# now miss is a wait or a schedule held ONLY inside a string some other code runs: a command string
# given to subprocess, exec or system, a script a test writes out with printf or an escaped heredoc
# and runs later, a shell string run through a variable or piped into bash, and a schedule named only
# by a string or a JSON key (`add_job(fn, "cron")`, `"crons": [...]`). Measured on 150 claude-config
# and 60 Overture merges before it shipped; the pull request records what each dropped flag was.
#
# What the word list matches (claude-config#1578). `cron` counts only at the START of a word, so
# crontab, CronJob, @Cron( and cron.schedule fire while Overture #4541's `endsAcronym` does not; a
# camelCase compound (scheduleCron) was missed until #1688, below. `queue.push` is gone: it is how
# a breadth first search or any work list appends to an array (claude-config #1277's rules.ts), and
# a job queue's enqueue is add or send. And a job a shell script starts with `&` counts, outside test files only: a detached
# runner a hook leaves behind is the case L13 and L71 are about, while a test backgrounding a fake
# and waiting on it is the suite's own business and would make this fire on about one push in ten.
# Measured on 2026-10-24 over 210 claude-config and 59 Overture merges; the pull request lists every
# hit, and every one outside a test was a real background job.
#
# Three mismatches that left (claude-config#1688). The word starts at the start of a word, after an
# underscore (schedule_cron), at a camelCase join (scheduleCron, startCelery: TRIG_BG_CAMEL_RE, case
# sensitive, so endsAcronym's lower case c still does not count), or after a flag's dashes (--cron),
# but not after a hyphen inside a word: this suite's own fixture repo names, bg-cron, bg-celery and
# bg-cronjob, are bare words in shell code and fired on every push touching it. celery and sidekiq
# take the same boundary, where before they matched anywhere. And a file with no extension is read
# by its shebang (trig_read_as), where fh_lang reads every one as shell, so "A & B" in a LICENSE
# no longer starts a job. Measured over the same history; the pull request lists what moved.
TRIG_BG_CAMEL_RE='[[:lower:][:digit:]](Cron|Celery|Sidekiq)'

# The first line of a pushed file, from the working tree: the head being pushed, or what the command
# is about to commit. A seam of its own so a replay over history can read it at each commit instead.
trig_first_line(){   # $1 = the path, relative to the repository root
  head -n 1 "${repo_root:-.}/$1" 2>/dev/null
}

# The path a file's added lines are READ AS. A file with an extension, or a name fh_lang knows
# (Makefile, Dockerfile), is itself. A file with no extension is a script only when its shebang says
# so: a shell one is read as shell, python, ruby and node as those, and anything else (a LICENSE, a
# NOTICE, a script in a language with no stripper here) as prose, which has no code to match.
trig_read_as(){   # $1 = the path
  local base="${1##*/}" first
  case "$base" in *.*) printf '%s' "$1"; return ;; esac
  [ "$(fh_lang "$1")" = shell ] || { printf '%s' "$1"; return; }
  first="$(trig_first_line "$1")"
  case "$first" in
    '#!'*python*) printf '%s.py' "$1" ;;
    '#!'*ruby*) printf '%s.rb' "$1" ;;
    '#!'*node*|'#!'*deno*|'#!'*bun*) printf '%s.js' "$1" ;;
    '#!'*sh|'#!'*sh[[:space:]]*) printf '%s' "$1" ;;
    *) printf '%s.txt' "$1" ;;
  esac
}

trig_background_work(){   # $1 = a file holding the added lines  $2 = the path
  local as code
  as="$(trig_read_as "$2")"
  code="$(fh_code_only "$as" < "$1")"
  grep -Eqi -- "${TRIG_RE1[1]}" <<< "$code" && return 0
  grep -Eq -- "$TRIG_BG_CAMEL_RE" <<< "$code" && return 0
  [ "$(fh_lang "$as")" = shell ] || return 1
  is_test "$2" && return 1
  # An arithmetic expression, $(( x & mask )) or (( mode & bit )), is removed first: its & is a
  # bitwise and, and its operands are bare names (found by the lessons review of this change). One
  # nested in further parentheses is left, and fires.
  grep -Eq -- "$TRIG_SHELL_JOB_RE" <<< "$(sed -E 's/\(\([^()]*\)\)//g' <<< "$code")"
}

# An `&` that starts a job: not half of && or |&, not a redirection (>&2, 2>&1, &>file), and followed
# by the end of the command or by another command after a space. So `cmd &`, `( ... ) &` and
# `cmd & pid=$!` match, while `$st & 127` in a perl program and `?a=1&b=2` in a URL do not.
TRIG_SHELL_JOB_RE='(^|[^&<>|])&([[:space:]]*($|[;)}#])|[[:space:]]+[[:alpha:]_])'

trig_fixed_wait(){   # $1 = a file holding the added lines  $2 = the path
  trig_code_matches "$1" "$2" "${TRIG_RE1[6]}"
}

# The two failure triggers ask lib/failure-handling.sh, the predicate the push gate and the lessons
# review read too (claude-config#1477, L261, L370). They were word lists over every added line, so a
# mocked response's field `retries_assumed: 2` in a Bidspoke test raised "new retry or
# failure-handling logic", and a comment or a message saying "catch" or "except" counted as a catch.
# The lib reads constructs, with string literal contents and comments removed; the empty return
# beside a catch is matched on those same code only lines, so a "return []" in a comment is not one.
trig_error_path_returns_empty(){   # $1 = a file holding the added lines  $2 = the path
  fh_catch "$2" "$1" || return 1
  trig_code_matches "$1" "$2" "${TRIG_RE2[0]}"
}

trig_retry_or_failure_handling(){   # $1 = a file holding the added lines  $2 = the path
  fh_retry "$2" "$1"
}

# A destructive data operation, less a file removing the temp directory IT created
# (claude-config#578). On 2026-09-24 the plain regex fired on about eight pushes, every one a
# test's `rm -rf "$WORK"` of its own mktemp directory, and every reply was that it did not apply,
# which is how an advisory stops being read (L36). A removal counts as cleanup only when EVERY
# target is a variable the same added lines assigned from mktemp, optionally with a path below it;
# anything else on the line, and every other destructive pattern, fires exactly as before (L104).
#
# Less, too, a FIXTURE a shell test hands to the code under test (claude-config#3071). This suite's
# own `make_repo x "$(printf '...rm -rf /var/data/customers...')"` raised L5, L7 and L9 on every push
# touching it: data the test feeds the gate, not a removal that runs. trig_destructive_judged says
# which lines are judged at all; the cleanup rule above still decides each one it passes.
trig_destructive_data_op(){   # $1 = a file holding the added lines  $2 = the path
  # Written to a file, never handed over as <(...): a process substitution is a child the shell
  # never waits for, and bash 3.2 can drop what follows when it exits (claude-config#1984).
  trig_destructive_judged "$1" "$2" > "$1.flags" || : > "$1.flags"
  # The pattern travels in the ENVIRONMENT: `awk -v` processes backslash escapes, so `fs\.rm\(`
  # would arrive as the invalid `fs.rm(` (L434). ENVIRON is read verbatim.
  TRIG_DESTRUCTIVE_RE="${TRIG_RE1[3]}" awk '
    BEGIN { re = tolower(ENVIRON["TRIG_DESTRUCTIVE_RE"]); fire = 0 }
    # The first file is one flag per added line, 1 where the line is judged and 0 where it is data.
    FILENAME == ARGV[1] { judged[FNR] = $0; next }
    # Each line is judged AS IT IS READ, against the variables whose latest assignment so far is a
    # mktemp: reassigned to anything else, a variable is no longer temp (found by the PR lessons
    # review of #579). One pass, so a large pushed file costs one read.
    {
      if (match($0, /(^|[^A-Za-z0-9_])[A-Za-z_][A-Za-z0-9_]*=/)) {
        a = substr($0, RSTART, RLENGTH); sub(/^[^A-Za-z_]/, "", a); sub(/=$/, "", a)
        rhs = substr($0, RSTART + RLENGTH)
        if (rhs ~ /^[[:space:]]*"?\$\([[:space:]]*mktemp/) tmp[a] = 1; else delete tmp[a]
      }
      # A line with no flag is judged: a reader that failed must not make every line read as data.
      if (fire || ((FNR in judged) && judged[FNR] == 0) || tolower($0) !~ re) next
      if ($0 !~ /rm[[:space:]]+-rf/ || $0 ~ /(DROP|TRUNCATE|DELETE[[:space:]]+FROM|unlinkSync|fs\.rm\(|\.drop\()/) { fire = 1; next }
      # EVERY rm on the line is judged, not only the last, and a target climbing out with .. is
      # not the temp directory (both found by the PR lessons review of #579).
      own = 0; other = 0; scan = $0
      while (match(scan, /rm[[:space:]]+-rf[[:space:]]*/)) {
        scan = substr(scan, RSTART + RLENGTH)
        seg = scan; sub(/[\047;&|].*$/, "", seg)
        n = split(seg, t, /[[:space:]]+/)
        for (k = 1; k <= n; k++) {
          if (t[k] == "") continue
          x = t[k]; gsub(/"/, "", x)
          if (x !~ /\.\./ && match(x, /^\$\{?[A-Za-z_][A-Za-z0-9_]*\}?/)) {
            v = substr(x, RSTART, RLENGTH); gsub(/[${}]/, "", v)
            if ((v in tmp) && (x ~ /^\$\{?[A-Za-z_][A-Za-z0-9_]*\}?(\/.*)?$/)) { own++; continue }
          }
          other++
        }
      }
      if (other > 0 || own == 0) fire = 1
    }
    END { exit !fire }' "$1.flags" "$1"
}

# One flag per added line for the trigger above: 1 where the line is judged, 0 where it is data.
# Outside a TEST file every line is judged, exactly as before: a script in source that writes
# a command out with printf and runs it later is the case that must still fire, and a SQL statement
# in a string is how most code issues one. In a shell test file a line is judged on its CODE text,
# read by the stripper the other triggers use (lib/failure-handling.sh, L370), so a quoted argument
# handed to an ordinary command (make_repo, printf, a gate under test) is data, while one handed to
# something that runs it (bash -c, ssh, trap) stays code. A heredoc's body is data unless the
# command it is handed to, or a pipe after it, runs it (bash <<EOF, cat <<EOF | sh), judged by the
# same list of runners (FH_RUNNER_WORDS). What this reads as data although it runs: a SQL client
# handed a statement in a test (psql -c "DROP ...", sqlite3 db <<EOF), whose target in a test is a
# throwaway database, and a script a test writes out and then runs itself.
#
# A Python, JavaScript or TypeScript TEST file is read the same way (claude-config#3083): a line is
# judged where the pattern is in its code text (fs.rm, unlinkSync and .drop called by the test), or
# where the line hands a string to a call that runs it (FH_RUNNER_CALLS: execSync, subprocess.run,
# os.system, a SQL client's execute, query or prepare, Prisma's raw calls, spark.sql, a tagged sql
# template; the full list is in lib/failure-handling.sh). Any other string, and every
# comment, is data. Measured before choosing, on 2026-11-16, over all 3168 commits on claude-config's
# main line: the trigger fired on such a file 51 times, in 35 commits, and all 51 were words held only
# in a string or a comment, none a removal the test ran; replayed with this rule, none of the 51
# fires. What this reads as data although it runs: a statement or command built on one line and run
# on another (a variable, a list of statements a loop executes), and one handed to a helper of the
# suite's own that runs it.
#
# A Swift TEST file is read the same way (claude-config#3104), with sqlite3_exec, sqlite3_prepare and
# a Process's arguments or Process.run added to the calls that run a string. Measured on 2026-11-16
# over the main line of every local Swift repository (Overture, Ovation, backstage, Downbeat,
# PostRoll, playeditapp, Intonation; 4163 commits): the trigger fired on a Swift test file 21 times,
# in 17 commits, 18 of them on words held only in a comment (16) or a string (2), none a removal the
# test ran; replayed with this rule, none of the 18 fires. The other 3 are calls to Swift's own drop
# method (drop while a character is a space), in code, which this does not change. Go and Ruby tests are judged whole, as before: no local
# repository holds one, so there was nothing to measure.
trig_destructive_judged(){   # $1 = a file holding the added lines  $2 = the path
  local as lines kind
  as="$(trig_read_as "$2")"
  kind=whole
  if is_test "$2"; then
    case "$(fh_lang "$as"):$as" in
      shell:*) kind=shell ;;
      python:*|slash:*.ts|slash:*.tsx|slash:*.mts|slash:*.cts|slash:*.js|slash:*.jsx|slash:*.mjs|slash:*.cjs|slash:*.swift) kind=strings ;;
    esac
  fi
  if [ "$kind" = whole ]; then
    awk '{ print 1 }' "$1"
    return
  fi
  # The code text, one line for each added line. A reader that failed, or answered with a different
  # number of lines, is no reading: every line is then judged as before, never read as data.
  lines="$(awk 'END { print NR }' "$1")"
  if ! fh_code_only "$as" < "$1" > "$1.code" || [ "$(awk 'END { print NR }' "$1.code")" != "$lines" ]; then
    awk '{ print 1 }' "$1"
    return
  fi
  if [ "$kind" = strings ]; then
    # Both patterns travel in the environment, read verbatim (L434).
    TRIG_DESTRUCTIVE_RE="${TRIG_RE1[3]}" TRIG_RUNNER_CALLS="$FH_RUNNER_CALLS" awk '
      BEGIN { re = tolower(ENVIRON["TRIG_DESTRUCTIVE_RE"]); calls = ENVIRON["TRIG_RUNNER_CALLS"] }
      FILENAME == ARGV[1] { code[FNR] = $0; next }
      { print ((tolower(code[FNR]) ~ re || (code[FNR] ~ calls && tolower($0) ~ re)) ? 1 : 0) }' "$1.code" "$1"
    return
  fi
  # Where each heredoc opens and the word that ends it, from the one reading of a marker
  # (lib/shell-words.py heredoc-markers, claude-config#2080). With no python3 there are none, and
  # every body line is judged on its code text, as before.
  python3 -B "$HOOK_DIR/lib/shell-words.py" heredoc-markers < "$1" > "$1.markers" 2>/dev/null || : > "$1.markers"
  TRIG_DESTRUCTIVE_RE="${TRIG_RE1[3]}" awk -v runners="$FH_RUNNER_WORDS" '
    function runs(text,   n, W, k, w) {
      n = split(text, W, /[ \t]+/)
      for (k = 1; k <= n; k++) { w = W[k]; sub(/^.*\//, "", w); if (w ~ ("^(" runners ")$")) return 1 }
      return 0
    }
    BEGIN { re = tolower(ENVIRON["TRIG_DESTRUCTIVE_RE"]); n = 0; qh = 0; qt = 0 }
    FILENAME == ARGV[1] { code[FNR] = $0; next }
    # line number TAB marker, one row for each heredoc a line opens, in order.
    FILENAME == ARGV[2] { k = index($0, "\t"); ln = substr($0, 1, k - 1) + 0; nm[ln]++; mk[ln, nm[ln]] = substr($0, k + 1); next }
    {
      n = FNR
      # What the line is as code, kept for the fallback at the END.
      ascode[n] = (tolower(code[n]) ~ re) ? 1 : 0
      if (qh < qt) {
        t = $0
        sub(/^\t+/, "", t)
        if (t == Q[qh + 1]) { qh++; flag[n] = 0; next }
        # A body handed to something that runs it is that program, read as it stands.
        flag[n] = (hdrun && tolower($0) ~ re) ? 1 : 0
        next
      }
      flag[n] = ascode[n]
      # A heredoc opens here only when its << is in the code text, so not inside a string.
      p = index(code[n], "<<")
      if ((n in nm) && p) {
        for (k = 1; k <= nm[n]; k++) Q[++qt] = mk[n, k]
        opened = n
        # The command it is handed to: the words since the last | ; & ( or backtick, once each
        # redirection (2>&1, >&2, &>file) is taken out, since its & separates nothing.
        pre = substr(code[n], 1, p - 1)
        gsub(/[0-9]*[<>]&[0-9-]*/, " ", pre); gsub(/&>>?/, " ", pre)
        sub(/.*[|;&(`]/, "", pre)
        post = substr(code[n], p)
        hdrun = runs(pre)
        if (!hdrun && index(post, "|")) { sub(/^[^|]*\|/, "", post); hdrun = runs(post) }
      }
    }
    END {
      # Only ADDED lines arrive, so a heredoc whose closing line is unchanged never closes here, and
      # every added line after it, in later hunks too, would read as its body. Found 2026-11-16
      # replaying the last 150 claude-config merges (claude-config#2334): a cleanup loop a hunk
      # below such a heredoc went unjudged. So a heredoc never seen to close is no evidence: every
      # line after its opening is judged as code, as before claude-config#3071, which fires on any
      # fixture text in that body.
      if (qh < qt) for (k = opened + 1; k <= n; k++) flag[k] = ascode[k]
      for (k = 1; k <= n; k++) print flag[k]
    }' "$1.code" "$1.markers" "$1"
}

# A workflow job added with no `timeout-minutes` (L313). The platform default is six hours, and a
# hang that runs to it is both invisible, because it reads as slowness, and expensive on a metered
# runner.
#
# What makes a two-space key a JOB is `runs-on` or `uses` inside its own block. Without that test
# every `on:` block's `push:` and `pull_request:` would read as jobs with no timeout, and the
# advisory would fire on every workflow change anyone ever made, which is how a guard stops being
# read (L36).
#
# It sees only the ADDED lines, so what it catches is a job written in this push. A job whose
# timeout was added in some earlier push is not visible here and is not meant to be: this is the
# moment somebody is looking at that block, and the suite's own check (claude-config#210) is what
# holds the whole tree afterwards.
trig_workflow_job_without_timeout(){   # $1 = a file holding the added lines
  awk '
    function close_job() {
      if (job != "" && isjob && !hastimeout) bad = 1
      job = ""; isjob = 0; hastimeout = 0
    }
    /^[[:space:]]{2}[A-Za-z0-9_-]+:[[:space:]]*$/ { close_job(); job = $1; next }
    job != "" && /^[[:space:]]{4}(runs-on|uses):/ { isjob = 1 }
    job != "" && /^[[:space:]]{4}timeout-minutes:/ { hastimeout = 1 }
    /^[^[:space:]#]/ { close_job() }
    END { close_job(); exit !bad }
  ' "$1"
}

files="$(printf '%s\n' "$added" | cut -f1 | sort -u)"

# --- Files the repository marks GENERATED (claude-config#1525) -------------------------------
# A Slate push adding only a design record (docs/design/*.html, linguist-generated) was told it had
# an error path returning empty and a destructive data operation, both inside the captured product
# page the record inlines: text nobody wrote in the change. A file .gitattributes marks generated
# (linguist-generated, or a merge driver of its own: the push review's own definition, read by its
# own reader, never a second copy) is still matched, so silence keeps meaning "no pattern matched",
# but a hit there is named in one line instead of raising its lessons. The attributes are read at
# the head being pushed, or from the working tree when the command commits first.
generated=""
generated_unread=0
if declare -F ar_generated_among >/dev/null 2>&1; then
  attr_rev=HEAD
  [ "$commit_in_chain" -eq 1 ] && attr_rev=""
  generated="$(cd "$repo_root" && ar_generated_among "$files" "$attr_rev")"
else
  generated_unread=1
fi
gen_hits=""

hit_ids=""
findings=""
# One scratch file for the whole scan, removed on the way out. Named, so a run killed part way
# through leaves something attributable rather than an anonymous file (claude-config#36).
LINES_FILE="$(mktemp "${TMPDIR:-/tmp}/claude-sync-work.advisory.XXXXXXXX")"
for i in "${!TRIG_IDS[@]}"; do
  hit_files=""
  while IFS= read -r f; do
    [ -z "$f" ] && continue
    if [ -n "${TRIG_PATH[$i]}" ]; then
      # A here-string, not a pipe: `printf | grep -q` is the short circuit class this hook was
      # once silenced by (L183), and the repo's ratchet refuses a new one.
      grep -Eq -- "${TRIG_PATH[$i]}" <<< "$f" || continue
    fi
    # The WHOLE rest of the row after the path's tab, never `$2`: a field split keeps only the text
    # before the added line's own first tab, so tab indented code (Go, a Makefile recipe, tab
    # indented shell) reached every trigger as an empty line (claude-config#1724, L536).
    lines="$(printf '%s\n' "$added" | awk -F'\t' -v want="$f" '$1 == want { print substr($0, length($1) + 2) }')"
    # Written to a file and matched from there, rather than piped in from a printf. This runs under
    # `pipefail`, and `grep -q` leaves on its first match: a printf whose string is larger than the
    # pipe buffer is then killed by SIGPIPE, the pipeline reports failure, and `|| continue` reads
    # that as NO MATCH. The advisory would go quiet on exactly the pushes that add the most lines,
    # which is when it has most to say (L183, and the same shape as the guard in claude-config#117
    # that got slower the more it had to report).
    printf '%s\n' "$lines" > "$LINES_FILE"
    if [ -n "${TRIG_FN[$i]:-}" ]; then
      # The predicate reads the same file the regexes would, so it is subject to the same path
      # scope above and sees exactly the same lines.
      "${TRIG_FN[$i]}" "$LINES_FILE" "$f" || continue
    else
      grep -Eqi -- "${TRIG_RE1[$i]}" "$LINES_FILE" || continue
      if [ -n "${TRIG_RE2[$i]}" ]; then
        grep -Eqi -- "${TRIG_RE2[$i]}" "$LINES_FILE" || continue
      fi
    fi
    if [ -n "$generated" ] && grep -Fxq -- "$f" <<< "$generated"; then
      gen_hits="$gen_hits
$f"
      continue
    fi
    hit_files="$hit_files $f"
  done <<< "$files"
  [ -z "$hit_files" ] && continue
  # Three examples is enough to find it; a full list turns advice into a wall.
  shown="$(printf '%s' "$hit_files" | tr ' ' '\n' | sed '/^$/d' | awk 'NR <= 3' | tr '\n' ' ')"
  more="$(printf '%s' "$hit_files" | tr ' ' '\n' | sed '/^$/d' | wc -l | tr -d ' ')"
  extra=""
  [ "$more" -gt 3 ] && extra=" (and $((more - 3)) more)"
  findings="$findings
- ${TRIG_WHAT[$i]} -> ${TRIG_IDS[$i]}
  in: ${shown}${extra}"
  hit_ids="$hit_ids,${TRIG_IDS[$i]}"
done

# One line naming the generated files a pattern matched in, three by name like the findings above.
gen_line=""
gen_names="$(printf '%s\n' "$gen_hits" | sed '/^$/d' | awk '!seen[$0]++')"
if [ -n "$gen_names" ]; then
  gen_count="$(printf '%s\n' "$gen_names" | wc -l | tr -d ' ')"
  gen_shown="$(printf '%s\n' "$gen_names" | awk 'NR <= 3' | tr '\n' ' ' | sed 's/ $//')"
  gen_extra=""
  [ "$gen_count" -gt 3 ] && gen_extra=" (and $((gen_count - 3)) more)"
  gen_line="Skipped as generated (.gitattributes marks them), so their matches raise no lessons: ${gen_shown}${gen_extra}"
fi

[ -n "$hit_ids" ] || [ -n "$gen_line" ] || exit 0

# --- Cooldown, keyed on WHAT WAS FOUND, not merely on the repo ----------------
# The quiet is for repetition: pushing again after acting on the advice should
# not repeat it. A cooldown keyed on the repo alone would also swallow a DIFFERENT
# problem raised minutes later, and this hook's silence is supposed to mean "no
# pattern matched". Silence that sometimes means "matched, but recently" would
# make the quiet case unreadable.
stamp="$stamp_dir/.claude-lessons-advisory-$(printf '%s|%s|%s' "$repo_root" "$hit_ids" "$gen_names" | cksum | tr -d ' ')"
if [ -f "$stamp" ]; then
  last="$(cat "$stamp" 2>/dev/null || echo 0)"
  case "$last" in ''|*[!0-9]*) last=0 ;; esac
  [ $((now - last)) -lt "$COOLDOWN" ] && exit 0
fi

# --- Resolve each lesson's own words from LESSONS.md --------------------------
# The wording lives in one place. This hook stores pattern-to-id pairs only, so
# an edit to a lesson reaches the advice without anyone updating a second copy
# (LESSONS.md L41). An id that no longer resolves is reported, never dropped: a
# renumbering would otherwise quietly empty the map behind everyone's back.
ids="$(printf '%s' "$hit_ids" | tr ',' '\n' | sed '/^$/d' | sort -u -V)"

lesson_text=""
if [ ! -r "$LESSONS_FILE" ]; then
  lesson_text="COULD NOT READ $LESSONS_FILE: the lessons below could not be quoted, so read them there yourself. This is not a clean result."
else
  while IFS= read -r id; do
    [ -z "$id" ] && continue
    body="$(awk -v id="$id" '
      $0 ~ ("^- \\*\\*" id "\\.") { inblock = 1; print; next }
      inblock && /^- \*\*L[0-9]/   { exit }
      inblock && /^#/              { exit }
      inblock                      { print }
    ' "$LESSONS_FILE")"
    if [ -z "$body" ]; then
      lesson_text="$lesson_text
$id NOT FOUND in $LESSONS_FILE: the trigger map names a lesson this file no longer has. Do not treat it as inapplicable; the id was renumbered or removed."
    else
      lesson_text="$lesson_text
$body"
    fi
  done <<< "$ids"
fi

widened_line=""
[ "$pending_widened" -eq 1 ] && widened_line="

(The git add in this command could not be read, so every change in the working tree was
scanned as part of the commit it is about to make.)"
[ -n "$merge_unsplit" ] && widened_line="$widened_line

(These commits merge the default branch in, and what that merge brought could not be set
apart, so a line above may already be on the default branch rather than this branch's own:
$merge_unsplit.)"

gen_block=""
[ -n "$gen_line" ] && gen_block="

$gen_line"
[ "$generated_unread" -eq 1 ] && gen_block="$gen_block

(Which files are generated could not be read, because lib/ar-review-diff.sh did not load, so
every file was scanned, generated or not.)"

context="LESSONS CHECK (advisory, from a pattern scan of the lines this push ADDS)

This is a partial pattern check, not a full audit: it can only see the patterns
it was taught, and most of the recorded lessons are about design, which no
pattern match can see. It never means the push is clean.

What was spotted:${findings}${widened_line}${gen_block}

The lessons that apply:
${lesson_text}

Before pushing, check each one against what you actually changed. Where it
applies and the code does not honour it, fix it and push the fix in the same
breath. Where it does not apply, say so in one line and carry on. Do not
silently ignore one."

# Only generated files matched: the one line, and no lessons, because nothing written in this
# change raised any.
[ -n "$hit_ids" ] || context="LESSONS CHECK (advisory): no pattern matched outside generated files. $gen_line"

# THE EMITTER'S OWN READER, asked here rather than at the top (claude-config#486, L490).
#
# Everything above this line is shell, so the matching still happens on a machine with no python3;
# what cannot happen is the delivery, because additionalContext travels as JSON and python3 is what
# builds it. Without it the whole advisory was dropped and the hook exited 0, which is the same
# silence this hook uses to mean "no pattern matched" (L98, L622).
#
# It is asked HERE, past every silent path above, so nothing is said on a push that had no advice
# to lose: an advisory that spoke on every push on such a machine would be the one that gets turned
# off (L36, L324).
#
# Exit 1 rather than 2: this hook decides nothing and must not start refusing pushes now. Claude
# Code discards a PreToolUse hook's stderr on exit 0, and exit 1 is the non blocking error the
# push hooks in this repo already use to reach a reader without stopping anything.
if ps_reader_missing python3; then
  {
    echo "LESSONS ADVISORY NOT DELIVERED: python3 is not on PATH, and this hook hands its advice over as JSON built with it. The push is going ahead unadvised."
    echo "It had something specific to say about this push. Rather than lose it, here it is as plain text:"
    echo ""
    printf '%s\n' "$context"
  } >&2
  printf '%s' "$now" > "$stamp" 2>/dev/null
  exit 1
fi

printf '%s' "$context" | python3 -c '
import io, sys, json
ctx = io.TextIOWrapper(sys.stdin.buffer, encoding="utf-8", errors="replace").read()
print(json.dumps({"hookSpecificOutput": {"hookEventName": "PreToolUse", "additionalContext": ctx}}))
' 2>/dev/null || exit 0

printf '%s' "$now" > "$stamp" 2>/dev/null
exit 0
