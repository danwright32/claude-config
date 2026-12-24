#!/usr/bin/env bash
. "${BASH_SOURCE[0]%/*}/lib/hook-time.sh" 2>/dev/null || true
# rtk-hook-version: 2
# RTK Claude Code hook: rewrites commands to use rtk for token savings.
# Requires: rtk >= 0.23.0, jq
#
# This is a thin delegating hook: all rewrite logic lives in `rtk rewrite`,
# which is the single source of truth (src/discover/registry.rs).
# To add or change rewrite rules, edit the Rust registry, not this file.
#
# Each WARNING below goes out as a systemMessage (lib/hook-notice.sh): Claude Code discards a
# PreToolUse hook's stderr on exit 0, so a warning there reached nobody (claude-config#1906). After
# editing this file, re-record .rtk-hook.sha256 beside it, or rtk refuses to run at all.
# The directory is cut from the path in bash itself, since this runs before every Bash call and a
# dirname fork there is paid on all of them. A bare name (run from its own folder) is ".".
case "${BASH_SOURCE[0]}" in */*) RTK_HOOK_DIR="${BASH_SOURCE[0]%/*}" ;; *) RTK_HOOK_DIR=. ;; esac
# shellcheck source=lib/hook-notice.sh
. "$RTK_HOOK_DIR/lib/hook-notice.sh" 2>/dev/null || hook_allow_notice() {  # the library is missing
  printf '%s\n' "$1" >&2
  printf '{"systemMessage": "%s (lib/hook-notice.sh is missing beside this hook)"}\n' "${1//[^A-Za-z0-9 .,:;()\/_=+#-]/}"; exit 0; }

if ! command -v jq &>/dev/null; then
  hook_allow_notice "[rtk] WARNING: jq is not installed. Hook cannot rewrite commands. Install jq: https://jqlang.github.io/jq/download/"
fi

if ! command -v rtk &>/dev/null; then
  hook_allow_notice "[rtk] WARNING: rtk is not installed or not in PATH. Hook cannot rewrite commands. Install: https://github.com/rtk-ai/rtk#installation"
fi

# Version guard: rtk rewrite was added in 0.23.0.
# Older binaries: warn once and exit cleanly (no silent failure).
RTK_VERSION=$(rtk --version 2>/dev/null | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | awk 'NR <= 1')
if [ -n "$RTK_VERSION" ]; then
  MAJOR=$(echo "$RTK_VERSION" | cut -d. -f1)
  MINOR=$(echo "$RTK_VERSION" | cut -d. -f2)
  # Require >= 0.23.0
  if [ "$MAJOR" -eq 0 ] && [ "$MINOR" -lt 23 ]; then
    hook_allow_notice "[rtk] WARNING: rtk $RTK_VERSION is too old (need >= 0.23.0). Upgrade: cargo install rtk"
  fi
fi

INPUT=$(cat)
# Cleaned by the shared reader before jq reads it: a lone surrogate escape anywhere in the payload
# made jq read nothing, so the command was never rewritten (claude-config#1944). Without the library
# the payload is read as it came, as before; the gh and git log reading below says what its absence
# costs.
# shellcheck source=lib/push-scope.sh
. "$RTK_HOOK_DIR/lib/push-scope.sh" 2>/dev/null && INPUT="$(ps_clean_payload "$INPUT")"
CMD=$(echo "$INPUT" | jq -r '.tool_input.command // empty')

if [ -z "$CMD" ]; then
  exit 0
fi

# Delegate all rewrite logic to the Rust binary.
# rtk rewrite exits 1 when there's no rewrite: hook passes through silently.
REWRITTEN=$(rtk rewrite "$CMD" 2>/dev/null) || exit 0

# Every refusal below is judged against EVERY rtk invocation in the rewritten command, never only
# its first word (claude-config#399).
#
# rtk rewrites each part of a compound command separately, so `cd x && diff a b` comes back as
# `cd x && rtk diff a b`. The refusals used to read the first word of the rewrite, which there is
# `cd`, so none of them ever saw the `rtk diff`. On 2026-09-17 exactly that shape, `cd ... && git
# show ... > f; diff <(sed ...) ~/.claude/CLAUDE.md | head -20; git log ...`, printed
# "[ok] Files are identical" for two files cmp said differ at line 99, with the diff refusal below
# already installed. The blind spot was shared by every refusal, the `rtk read` and test summariser
# ones included, so the fix is here where they are all applied and not in any one of them (L30).
#
# The scan errs toward refusing. Shell punctuation and quotes become word breaks and every word
# that is exactly `rtk` counts as an invocation, so a quoted argument spelling out `rtk diff` also
# refuses. That costs a token saving on a rare command and cannot cost a verdict. A refused
# destination anywhere refuses the WHOLE rewrite, and the command runs exactly as written: putting
# back just the one part would mean editing a shell command by matching text, which is its own
# way of running something nobody wrote (L266). Compound commands with no refused destination in
# them are still rewritten, so git, gh and the rest keep saving tokens.
rtk_help_text="$(rtk --help 2>/dev/null)"
# rtk's own excluded list, as `rtk config` prints it, space separated with a space at each end. Its
# one home is payload/rtk-exclude-commands.txt, which every pull writes into rtk's config, so this
# reads that list where it is installed rather than keeping a second copy here (claude-config#3639).
# The reading is lib/rtk-excluded.sh, shared with the suite (claude-config#4827). Without it the
# list cannot be read, and an empty list would let a prefixed grep reach rtk grep, so nothing is
# rewritten and that is said.
# shellcheck source=lib/rtk-excluded.sh
. "$RTK_HOOK_DIR/lib/rtk-excluded.sh" 2>/dev/null \
  || hook_allow_notice "[rtk] DID NOT RUN: rtk-rewrite.sh could not load lib/rtk-excluded.sh (reinstall the hooks with claude-sync pull), so rtk's own excluded list could not be read, and the command runs unrewritten."
rtk_excluded=" $(rtk_excluded_commands) "

rtk_refused_destination() { # rtk_refused_destination <subcommand> <first argument>  -> 0 to refuse
local rtk_dest_sub="$1" rtk_dest_verb="$2"

# NEVER rewrite a command into `rtk read` (downbeat#254).
#
# `rtk read` STRIPS COMMENT LINES and renumbers what remains from 1. Measured
# 2026-08-17 on rtk 0.31.0: a 51 line Swift file came back as 28 lines. So every
# line number taken from it is wrong AND plausible, which is worse than mangled
# output, because a wrong line number looks exactly like a line number. Three
# consecutive planning passes cited wrong file:line pairs for this reason and
# each one corrected the previous pass's numbers rather than suspecting the
# instrument.
#
# This refuses by the DESTINATION rather than by the source command. rtk's own
# `[hooks] exclude_commands` setting honours `cat` but is ignored for `head` and
# `tail` (measured on 0.31.0 with all three listed), so a source based list both
# misses those two and would miss the next command that starts mapping here.
# Whatever produced it, `rtk read` is the thing that corrupts the output.
#
# Everything else still goes through rtk, which is the point: git, gh and the
# rest keep saving tokens. Only file reads pass through untouched.
if [ "$rtk_dest_sub" = "read" ]; then return 0; fi

# NEVER rewrite into an rtk subcommand that rtk's own excluded list names (claude-config#3639).
# rtk 0.31.0 checks that list against the command's first word only, so with something in front
# (`FOO=1`, `VAR=1 OTHER=2`, `env`, `env FOO=1` or `sudo` before grep or rg) it still answers `rtk grep`, whose
# `-h` is its help, printed with exit 0, the matches lost. Measured 2026-11-25 on 357 asks: grep and
# rg behind each of those five prefixes reached `rtk grep` in all 3 argument sets (30 asks); `time`, `nice`, `command`, `timeout`, `xargs`,
# a full path and grep after `&&`, `;` or a pipe did not. An empty list refuses nothing here, so
# an rtk with no config keeps the rewrites it chooses (Dan's #1419 decision for a lone grep).
case "$rtk_excluded" in *" $rtk_dest_sub "*) return 0 ;; esac

# NEVER rewrite a TEST RUN into an rtk summariser (claude-config#259).
#
# Twice on 2026-09-01 a full Playwright run came back as exactly 18 bytes, `PASS (0) FAIL (3)`, and
# nothing else. Both commands EXITED 0 and the true results were 4356 and 4359 passed with nothing
# failed, confirmed by re-running with a different reporter. Two properties compound: it invented
# three failures that did not exist, and it discarded the entire underlying output, so there was
# nothing left to cross-check against. The same parser failing the other way round reports PASS on
# a red suite by the same mechanism, and there would be no output left to contradict it either.
#
# It is size dependent, so the condensing engages exactly on the runs too long to eyeball, and
# intermittent, so a correct summary yesterday says nothing about today.
#
# A summary that can disagree with the exit code, while being the only thing printed, is not a
# summary a reader can rely on. A test verdict is the one output where being wrong is
# indistinguishable from being right, so these pass through unfiltered. Everything else still goes
# through rtk, which is the point: git, gh and the rest keep saving tokens.
#
# Refused by DESTINATION, like `rtk read` above, and for the same reason: whatever produced it,
# the summariser is the thing that corrupts the output.

# The `test` VERB, wherever it appears as the first argument. rtk's help describes `cargo`, `go`,
# `dotnet` and `npm` as compact output for those tools generally, so the subcommand alone cannot
# tell `cargo test` from `cargo build`, and only the verb makes it a verdict.
if [ "$rtk_dest_verb" = "test" ]; then return 0; fi

# The floor: summarisers whose whole job is a test verdict. Held in code AND checked by the
# derivation below, so neither is the only guard (L96).
case " test playwright pytest vitest " in
  *" $rtk_dest_sub "*) return 0 ;;
esac

# And derived from rtk's OWN subcommand list, so a summariser this hook has never heard of is
# refused because rtk says it runs tests, rather than because somebody remembered to add it (L41).
# A help output that cannot be read finds nothing and refuses nothing extra, which is why the floor
# above is not folded into it: the derivation going quiet must not take the known cases with it.
#
# It errs toward refusing, and the cost of that is measured rather than assumed. Against rtk 0.31.0
# it also catches `dotnet` (its description lists build/test/restore/format) and `verify` (it runs
# TOML filter inline tests), neither of which is purely a test verdict. Both simply run unfiltered,
# which loses some token saving and cannot lose a result, and neither is used by any project here.
if [ -n "$rtk_dest_sub" ] && printf '%s\n' "$rtk_help_text" | awk -v want="$rtk_dest_sub" '
     $1 == want && tolower($0) ~ /test/ { found = 1 }
     END { exit found ? 0 : 1 }
   '; then
  return 0
fi

# NEVER rewrite into a destination MEASURED to report a different verdict than the tool it
# replaces (claude-config#318, claude-config#319).
#
# Two measurements against rtk 0.31.0 on 2026-09-05. `rtk diff` on two one line files that differ
# prints the difference and EXITS 0, where the real diff exits 1, so anything judging by the exit
# code reads "different" as "same" (L184). And comparing a regenerated lessons index against the
# committed one, it printed "[ok] Files are identical" for two files that genuinely differ; cmp on
# the same pair reported "differ: char 44885, line 206", and a repeat of the same command a minute
# later reported the difference correctly. That half is intermittent, which is worse than always
# wrong: it was caught only because the line was read by hand afterwards.
#
# A comparison verdict has the same property as the test verdict above, that being wrong is
# indistinguishable from being right, and it is worse in one way: the two things a reader could
# cross-check against each other are the output and the exit code, and the exit code here carries
# no verdict at all.
#
# `rtk find` is the second, found by the check rather than by a person: `find ./no-such-dir` exits
# 1 and `rtk find ./no-such-dir` exits 0, so a search over a path that does not exist, a typo or
# something since moved, reads as a search that ran and found nothing (L100, L320).
#
# No derivation from rtk's help for these, unlike the summarisers above. The only thing a help line
# offers to match on is a word in a description, and the day `git`'s description mentions diffs
# that match refuses every git rewrite, which is the largest saving this hook exists for. What
# stops this list being the only guard is not a cleverer pattern, it is a MEASUREMENT:
# `check-rtk-exit-fidelity.sh` runs a genuinely failing case and a genuinely succeeding one through
# both the real tool and whatever this hook substitutes, and fails when a destination it ALLOWS
# disagrees. So the next liar is found by the check rather than by somebody remembering to add it
# here (L96), and a destination listed here is reported by that check as contained rather than as
# a finding.
#
# `rtk git diff` is a different destination and was measured to carry its exit code through (a
# dirty tree gave 1 through both the real git and rtk), so it is untouched here and
# `git diff --quiet` goes on answering. So do `rtk ls`, `rtk git status` and `rtk git log`, all
# measured to agree in both directions. That is their exit codes only: `rtk git log` changes which
# commits it lists, and is refused for that below, with gh (claude-config#3469).
#
# `cmp` needs no refusal because rtk 0.31.0 does not rewrite it at all, so it always runs raw; the
# exit fidelity check probes it for the day that changes (claude-config#399).
case " diff find " in
  *" $rtk_dest_sub "*) return 0 ;;
esac

# NEVER rewrite into a destination that runs a DIFFERENT PROGRAM than the one named
# (claude-config#1408).
#
# On 2026-10-20 a background `cd "<checkout>" && npx wrangler kv key list --namespace-id <id>
# --remote --config ...` printed "npm error Missing script: wrangler" and never ran wrangler. rtk
# 0.31.0 rewrites any `npx <tool>` it has no dedicated filter for into `rtk npx <tool>`, and
# `rtk npx` runs that as `npm <tool> <args>`, an npm SCRIPT lookup (its own -vvv prints "Running:
# npm wrangler ..."). Measured the same day against a local bin exiting 3: `npx probe --version`
# became `npm probe --version`, which printed npm's own version and EXITED 0, so a failure read as
# a success; `npx probe check` exited 1 on the missing script where the real one passed; and
# `rtk npx next dev` ran `npx next build`. Every npx tool rtk does filter (tsc, eslint, prisma,
# prettier, next build, vitest) is rewritten to its own subcommand, so `rtk npx` is only ever
# reached by the tools it then misroutes, and the whole destination is refused.
#
# `rtk lint` has the same fault in one shape. Its first argument names the LINTER whenever it is a
# bare word, so `eslint src` became `rtk lint src`, which ran `npx src`: a registry package called
# src, run in place of eslint. A first argument that is a flag or holds a `/` or `.` (`rtk lint .`,
# `rtk lint src/`, `rtk lint --fix src`) was measured to run eslint, and keeps its rewrite.
#
# check-rtk-exit-fidelity.sh probes npx in both directions, so a substitute that starts running
# some other program is found by the measurement and not only by this list (L96).
if [ "$rtk_dest_sub" = "npx" ]; then return 0; fi

# `rtk tsc` is refused whatever the source, since it always runs `npx tsc` (its -vvv says so), and
# where TypeScript is not a local dependency npx can fetch the unrelated registry package called
# tsc. A bare `tsc` named no runner, so the runner rule below cannot see that one is ADDED. Dan's
# decision, 2026-10-20: "Leave tsc unrewritten".
if [ "$rtk_dest_sub" = "tsc" ]; then return 0; fi
if [ "$rtk_dest_sub" = "lint" ]; then
  case "$rtk_dest_verb" in
    ''|-*|*/*|*.*) ;;
    *) return 0 ;;
  esac
fi

# NEVER rewrite into a destination that REPLACES what a person reads with a summary that drops what
# they act on (claude-config#1428).
#
# Measured 2026-10-20 against rtk 0.31.0 with HOME emptied, each command run plain and through rtk,
# bytes compared. `rtk curl` (its help: "auto-JSON detection and schema output") gave back a 200
# item array as `[{ number: int, ... }] (200)` and an issue body as `body: string[7210]`: every
# value gone, nothing that parses, down to a 50 byte array, and HTML and text bodies cut to a
# tenth. Since #1423 refuses a piped rtk, this is what a curl read DIRECTLY showed, and a session
# reading it sees field names and no values.
#
# `rtk gh` reformats every subcommand but one. Issue and pr views drop labels, milestone,
# assignees and reviewers (it asks gh for number,title,state,author,body,url and nothing more, and
# the issue view came out LARGER than gh's own), issue and pr lists drop the labels column, which
# carries the priority, and cut titles, run list drops branch and title, repo view drops the
# README, pr diff is no longer a patch, and pr status EXITS 1 on "Unknown JSON field" where gh exits
# 0. Each drops what a reader decides on, silently, so the whole destination is refused, writes
# included, rather than a list of the shapes measured so far (L96). That refusal is the one below
# this function, because which gh subcommand runs is read by the shared reader, not by word position.
if [ "$rtk_dest_sub" = "curl" ]; then return 0; fi

# The same refusal for the three destinations nobody had measured (claude-config#1443). Measured
# 2026-10-21 against rtk 0.31.0 with HOME emptied, offline, each command run plain and through rtk
# against a stub first on PATH that recorded the arguments rtk handed it, bytes compared.
#
# `rtk aws` appends `--output json` and prints the JSON's SHAPE, as `rtk curl` does: a 40 object
# s3api list-objects-v2 came back as `[{ ETag: string, Key: string, ... }] (40)`, every key gone,
# and log events as `message: string`, the messages gone.
#
# `rtk wget` changes the download, not only its report. `wget URL -O saved.txt` ran as
# `wget -q -O - saved.txt URL`, so the file the command asked for was never written and saved.txt
# was handed to wget as a second URL; `wget -O - URL` gained a stray `-` URL and a header in front
# of the body.
#
# `rtk prisma` runs the same prisma (a bare one from PATH; `npx prisma`, where it would be a
# different one, is refused by the runner rule below) but `prisma generate` lost the client
# version and the schema path, and `prisma migrate status` moved every line, the unapplied
# migrations included, from stdout to stderr.
case " aws wget prisma " in
  *" $rtk_dest_sub "*) return 0 ;;
esac

# NEVER rewrite into `rtk init` (claude-config#1468). Measured in claude-config#1446: `rtk init -g`
# deletes this hook and its hash baseline, installs rtk's own hook with none of the refusals in this
# file, and adds @RTK.md to CLAUDE.md. check-rtk-init.sh refuses a command that runs it as written;
# this holds that no rewrite rule rtk adds can produce one.
if [ "$rtk_dest_sub" = "init" ]; then return 0; fi

return 1
}

# Every word that is exactly `rtk`, with the two words after it, one invocation per line. Read
# through a here string rather than a pipe, so a refusal exits the hook and not a subshell.
rtk_invocations="$(printf '%s\n' "$REWRITTEN" | tr ';&|()`<>{}"'"'" '            ' | awk '
  { for (i = 1; i <= NF; i++) if ($i == "rtk") print $(i + 1) " " $(i + 2) }
')"
while read -r rtk_dest_sub rtk_dest_verb; do
  [ -n "$rtk_dest_sub" ] || continue
  if rtk_refused_destination "$rtk_dest_sub" "$rtk_dest_verb"; then exit 0; fi
done <<< "$rtk_invocations"

# NEVER rewrite into `rtk gh` other than `rtk gh api` (claude-config#1428, measured above with the
# curl refusal).
#
# `rtk gh api` keeps its rewrite: byte for byte identical, a 6MB paginated array and a 4,219
# character body included, and test-rtk-rewrite.sh pins those bytes through the real rtk so a
# version that starts condensing it fails the suite. `gh ... --json` is not rewritten by rtk 0.31.0
# at all, and if a later one starts, it is refused here with the rest of `rtk gh`.
#
# Which gh subcommand a command runs is read in ONE place, lib/push-scope.sh over
# lib/shell-words.py, as gh itself reads it (claude-config#1188): gh takes flags in front of its
# subcommand, so `rtk gh -R o/x api ...` is gh api and the third word is not. Only the commands rtk
# runs are judged, so a gh that rtk left as written costs the rest of the rewrite nothing. With no
# reader to ask (no python3, no lib), nothing can tell gh api from the rest and the rewrite is
# refused: that costs a token saving and cannot cost a field (L42). The word test only spares
# commands that cannot run gh at all the cost of starting the reader. It was a bare gh anywhere,
# which "wright" in every path under a home folder on Dan's Macs matched, so each rtk rewrite naming
# one started python3 for nothing (claude-config#1880). Every character but a letter, digit or
# underscore counts as a boundary, so it errs toward reading, and the C locale keeps a byte that is
# not UTF-8 from failing the match and skipping the reader.
#
# NEVER rewrite into `rtk git log` (claude-config#3469), judged by the same reader and in the same
# walk, because git too takes options in front of its subcommand (`git -C <dir> log`). rtk 0.31.0
# runs every git log it filters with `--no-merges` put in front of the command's own arguments
# (unless they name `--merges`), and `-10` or `-50` when they set no count: measured through a stub
# git recording its argv, `rtk git log -1 --format=%H` ran `git log --no-merges -1 --format=%H`. So
# a head check on a branch whose newest commit is a merge named an older commit with no error, and
# a range left out every merge and stopped at 50. That changes the answer, not only its length.
# `git show -s --format=%H` and `git rev-parse HEAD` were measured to name the true head. The
# reader is started only when the words git and log both appear, with the same boundaries as the
# gh word, so an `rtk git status` costs nothing more, and an rtk flag in front of git
# (`rtk -v git log`) is still read, as `rtk -v gh` is.
RTK_GH_WORD='(^|[^A-Za-z0-9_])gh([^A-Za-z0-9_]|$)'
RTK_GIT_WORD='(^|[^A-Za-z0-9_])git([^A-Za-z0-9_]|$)'
RTK_LOG_WORD='(^|[^A-Za-z0-9_])log([^A-Za-z0-9_]|$)'
rtk_names_gh() { local LC_ALL=C; [[ "$1" =~ $RTK_GH_WORD ]]; }
rtk_may_run_git_log() { local LC_ALL=C; [[ "$1" =~ $RTK_GIT_WORD ]] && [[ "$1" =~ $RTK_LOG_WORD ]]; }
if rtk_names_gh "$REWRITTEN" || rtk_may_run_git_log "$REWRITTEN"; then
  rtk_hook_dir="${BASH_SOURCE[0]%/*}"; [ "$rtk_hook_dir" != "${BASH_SOURCE[0]}" ] || rtk_hook_dir=.
  # shellcheck source=lib/push-scope.sh
  # Without it neither gh api nor git log can be told from the rest, so the rewrite is not made,
  # and that is said rather than passed in silence (claude-config#1922).
  . "$rtk_hook_dir/lib/push-scope.sh" 2>/dev/null \
    || hook_allow_notice "[rtk] DID NOT RUN: rtk-rewrite.sh could not load lib/push-scope.sh (reinstall the hooks with claude-sync pull), so whether this rewrite would drop a field from a GitHub API call, or drop merge commits from a git log, could not be read, and the command runs unrewritten."
  ps__read "$REWRITTEN"; [ "$?" -ne 1 ] || exit 0
  rtk_rec="${PS__M_FIRST[$PS__HIT]}"; rtk_rec_end=$((rtk_rec + PS__M_COUNT[PS__HIT]))
  while [ "$rtk_rec" -lt "$rtk_rec_end" ]; do
    case $'\x1f'"${PS__R_WORDS[$rtk_rec]}"$'\x1f' in
      *$'\x1f'rtk$'\x1f'*)
        if ! ps_runs_at gh "$rtk_rec" api && [ -n "$PS_RUN_SUB" ]; then exit 0; fi
        if ps_runs_at git "$rtk_rec" log; then exit 0; fi ;;
    esac
    rtk_rec=$((rtk_rec + 1))
  done
fi

# NEVER rewrite a command so that a package RUNNER it named disappears (claude-config#1408).
#
# The destination refusals above cannot see this one, because the fault is visible only against
# the SOURCE. rtk 0.31.0 rewrites `pnpm tsc --noEmit` to `rtk tsc --noEmit`, which runs
# `npx tsc --noEmit` (its own -vvv says so), and `npx prisma migrate status` to
# `rtk prisma migrate status`, which runs a bare `prisma` from PATH. Which runner, and so which
# program and version, then runs is rtk's choice rather than the command's, and nothing in the
# rewritten text shows it. Where the project has no local copy, npx fetches whatever registry
# package carries that name (`tsc` there is not TypeScript).
#
# rtk rewrites each part of a command separately and leaves every part it does not rewrite exactly
# as written, so a runner word can only go missing from a part rtk rewrote. Counting each runner
# word in both, with the same word breaks as the rtk scan above, therefore needs no alignment of
# parts: fewer in the rewrite means a runner was dropped. A rewrite that keeps it
# (`npm run build` to `rtk npm run build`) is untouched, and so is a command that named none.
rtk_runner_words() { # rtk_runner_words <command>  -> "<word> <count>" per runner word present
  printf '%s\n' "$1" | tr ';&|()`<>{}"'"'" '            ' | awk '
    { for (i = 1; i <= NF; i++) if ($i ~ /^(npm|npx|pnpm|pnpx|yarn|bun|bunx)$/) n[$i]++ }
    END { for (w in n) print w, n[w] }
  '
}
rtk_runners_after="$(rtk_runner_words "$REWRITTEN")"
while read -r rtk_runner rtk_runner_before; do
  [ -n "$rtk_runner" ] || continue
  rtk_runner_now="$(printf '%s\n' "$rtk_runners_after" | awk -v w="$rtk_runner" '$1 == w { print $2 }')"
  if [ "${rtk_runner_now:-0}" -lt "$rtk_runner_before" ]; then exit 0; fi
done <<< "$(rtk_runner_words "$CMD")"

# NEVER rewrite a command in which an rtk invocation's OUTPUT is read by another program
# (claude-config#1419).
#
# rtk's output is a summary written for a person, and a pipe or a redirect hands it to a program
# instead, which then works on the summary as if it were the data. On 2026-10-20
# `grep "|first|" nsf-sep.txt | awk ... | sort | head -60 | cut -f2` drew a 31 line "sample" built
# from rtk grep's header lines ("2 matches in 1F:", "[file] ... (2):", line number prefixes) with
# no error, caught only because the counts looked wrong. Dan's decision on the issue, 2026-10-20:
# "Leave grep unrewritten when its output is piped or redirected."
#
# The rule is about where the output GOES, so it holds for every destination, not grep alone.
# Measured against rtk 0.31.0 the same day: `rtk git log | wc -l` counted 1 line where git gave 5,
# `rtk git diff > p` wrote a stat summary in place of a patch, and `rtk ls | cat` and
# `rtk git status | cat` both changed what the next command read. One predicate, one rule (L30).
# A command whose output only the person reads keeps its rewrite and its token saving.
#
# The scan reads the rewritten command as the shell would, closely enough to tell a real pipe from
# a quoted one (`grep "a|b" f` has no pipe), and treats as "read by a program": a pipe (`|`, `|&`),
# any redirect of standard output (`>`, `>>`, `>|`, `1>`, `&>`, `>&2`), and capture by the shell
# (`$(...)`, backticks, `<(...)`, `>(...)`). A group, subshell, loop or `if` holding an rtk
# invocation counts as one command for its own pipe or redirect. Standard error alone (`2>/dev/null`) changes nothing
# the next program reads, so it keeps the rewrite, and so do input redirects and here documents,
# whose bodies are skipped rather than read as commands, except that an unquoted delimiter's body
# holding a substitution with the word rtk in it is refused, since the shell expands it. A command it cannot balance, an unclosed
# quote, a stray `)` or a case pattern, is refused rather than guessed at, which costs a token saving and cannot
# cost the data (L98).
rtk_output_read_by_program() { # rtk_output_read_by_program <command>  -> 0 to refuse
  printf '%s' "$1" | awk '
    { s = (NR > 1) ? s "\n" $0 : $0 }
    function push(t) {
      depth++; ctx[depth] = t; rtk[depth] = 0; out[depth] = 0; grp[depth] = 0
      # A nested command starts its own words; a double quote only continues the current one.
      if (t != "dq") { word = ""; inword = 0; wordq = 0; atcmd = 1 }
    }
    function endcmd() { if (rtk[depth] && out[depth]) bad = 1; rtk[depth] = 0; out[depth] = 0; atcmd = 1 }
    function flushword(   k) {
      if (inword && !wordq && word == "rtk") {
        rtk[depth] = 1; grp[depth] = 1
        for (k = 1; k <= depth; k++)
          if (ctx[k] == "cmdsub" || ctx[k] == "procsub" || ctx[k] == "bt") bad = 1
      }
      # A loop or conditional is ONE command to the pipe or redirect after its closing word, so
      # `for ...; do rtk ls; done | cat` is judged like a group.
      if (inword && atcmd) {
        if (!wordq && word ~ /^(for|while|until|if|case|select)$/) push("kw")
        else if (!wordq && word ~ /^(done|fi|esac)$/ && ctx[depth] == "kw") { popgroup(); atcmd = 0 }
        else if (!wordq && word ~ /^(do|then|else|elif|!|time|[A-Za-z_][A-Za-z0-9_]*=.*)$/) atcmd = 1
        else atcmd = 0
      } else if (inword) atcmd = 0
      word = ""; inword = 0; wordq = 0
    }
    # Arithmetic opening at the "(" at position p: the position of its balancing ")", or 0 when it
    # never balances. It is skipped whole rather than scanned, so a span holding the word rtk at all
    # (`$(( $(rtk grep -c x f) + 1 ))`) is refused here.
    function arith_end(p,   q, lvl, d, span) {
      lvl = 0
      for (q = p; q <= n; q++) {
        d = substr(s, q, 1)
        if (d == "(") lvl++
        else if (d == ")") { lvl--; if (lvl == 0) break }
      }
      if (q > n) return 0
      span = substr(s, p, q - p + 1)
      # Any rtk word in the span refuses: inside real arithmetic it can only be a substitution, and
      # `((rtk grep x f) | cat)` is nested subshells, not arithmetic, with a real pipe.
      if (span ~ /(^|[^A-Za-z0-9_-])rtk([^A-Za-z0-9_-]|$)/) bad = 1
      return q
    }
    function popgroup(   inner) {
      inner = grp[depth]; endcmd(); depth--
      if (inner) { rtk[depth] = 1; grp[depth] = 1 }
    }
    END {
      n = length(s); i = 1; depth = 0; ctx[0] = "top"; bad = 0; hd_n = 0; atcmd = 1
      while (i <= n && !bad) {
        c = substr(s, i, 1); nx = substr(s, i + 1, 1)
        if (ctx[depth] == "dq") {
          if (c == "\\") { i += 2; continue }
          if (c == "\"") { depth--; inword = 1; wordq = 1; i++; continue }
          if (c == "$" && nx == "(" && substr(s, i + 2, 1) == "(") {
            j = arith_end(i + 1); if (!j) { bad = 1; break }
            i = j + 1; continue
          }
          if (c == "$" && nx == "(") { push("cmdsub"); i += 2; continue }
          if (c == "`") { push("bt"); i++; continue }
          i++; continue
        }
        if (c == "'"'"'") {
          j = index(substr(s, i + 1), "'"'"'")
          if (j == 0) { bad = 1; break }
          i += j + 1; inword = 1; wordq = 1; continue
        }
        if (c == "\\") { inword = 1; wordq = 1; i += 2; continue }
        if (c == "\"") { inword = 1; wordq = 1; push("dq"); i++; continue }
        # Arithmetic, $((...)) or ((...)), whose << is a shift, not a here document.
        if ((c == "$" && nx == "(" && substr(s, i + 2, 1) == "(") || (c == "(" && nx == "(" && !inword)) {
          j = arith_end((c == "$") ? i + 1 : i); if (!j) { bad = 1; break }
          inword = 1; wordq = 1; i = j + 1; continue
        }
        if (c == "$" && nx == "(") { flushword(); push("cmdsub"); i += 2; continue }
        if (c == "$" && nx == "{") {
          j = index(substr(s, i + 2), "}")
          if (j == 0) { bad = 1; break }
          inword = 1; wordq = 1; i += j + 2; continue
        }
        if (c == "`") {
          flushword()
          if (ctx[depth] == "bt") popgroup(); else push("bt")
          i++; continue
        }
        if (c == "#" && !inword) {
          while (i <= n && substr(s, i, 1) != "\n") i++
          continue
        }
        if (c == " " || c == "\t") { flushword(); i++; continue }
        if (c == "\n") {
          flushword(); endcmd(); i++
          # Here document bodies are data, not commands: skip each one to its delimiter line. With
          # an UNQUOTED delimiter the shell still expands $(...) and backticks in the body, so a
          # body line holding a substitution and the word rtk is a captured invocation, refused.
          for (k = 1; k <= hd_n; k++) {
            while (i <= n) {
              rest = substr(s, i); j = index(rest, "\n")
              line = j ? substr(rest, 1, j - 1) : rest
              if (hd_dash[k]) sub(/^\t+/, "", line)
              i = j ? i + j : n + 1
              if (line == hd[k]) break
              if (!hd_quoted[k] && line ~ /(\$\(|`)/ && line ~ /(^|[^A-Za-z0-9_-])rtk([^A-Za-z0-9_-]|$)/) bad = 1
            }
          }
          hd_n = 0
          continue
        }
        if (c == ";") { flushword(); endcmd(); i++; continue }
        if (c == "&") {
          flushword()
          if (nx == "&") { endcmd(); i += 2; continue }
          if (nx == ">") { out[depth] = 1; i += 2; if (substr(s, i, 1) == ">") i++; continue }
          endcmd(); i++; continue
        }
        if (c == "|") {
          flushword()
          if (nx == "|") { endcmd(); i += 2; continue }
          if (rtk[depth]) { bad = 1; break }
          endcmd(); i++; if (substr(s, i, 1) == "&") i++
          continue
        }
        if (c == ">") {
          if (nx == "(") { flushword(); push("procsub"); i += 2; continue }
          fd = 1
          if (inword && !wordq && word ~ /^[0-9]+$/) { fd = word + 0; word = ""; inword = 0 } else flushword()
          if (fd == 1) out[depth] = 1
          i++; c2 = substr(s, i, 1)
          if (c2 == ">" || c2 == "|" || c2 == "&") i++
          continue
        }
        if (c == "<") {
          if (nx == "(") { flushword(); push("procsub"); i += 2; continue }
          flushword()
          if (nx == "<" && substr(s, i + 2, 1) == "<") { i += 3; continue }
          if (nx == "<") {
            i += 2; dash = 0
            if (substr(s, i, 1) == "-") { dash = 1; i++ }
            while (substr(s, i, 1) == " " || substr(s, i, 1) == "\t") i++
            delim = ""; quoted = 0
            while (i <= n) {
              d = substr(s, i, 1)
              if (d ~ /[ \t\n;|&<>()]/) break
              if (d != "\"" && d != "'"'"'" && d != "\\") delim = delim d; else quoted = 1
              i++
            }
            hd[++hd_n] = delim; hd_dash[hd_n] = dash; hd_quoted[hd_n] = quoted
            continue
          }
          i++; c2 = substr(s, i, 1); if (c2 == "&" || c2 == ">") i++
          continue
        }
        if (c == "(") { flushword(); push("paren"); i++; continue }
        if (c == ")") {
          flushword()
          # A closing parenthesis that closes nothing it can name, a case pattern or a stray one, is not guessed at.
          if (depth == 0 || ctx[depth] == "brace" || ctx[depth] == "bt" || ctx[depth] == "kw") { bad = 1; break }
          popgroup(); i++; continue
        }
        if (c == "{" && !inword && (nx == " " || nx == "\t" || nx == "\n")) { push("brace"); i++; continue }
        if (c == "}" && !inword && ctx[depth] == "brace") { popgroup(); i++; continue }
        word = word c; inword = 1; i++
      }
      if (!bad) { flushword(); if (depth != 0) bad = 1; else endcmd() }
      exit (bad ? 0 : 1)
    }
  '
}
if rtk_output_read_by_program "$REWRITTEN"; then exit 0; fi

# No change: nothing to do.
if [ "$CMD" = "$REWRITTEN" ]; then
  exit 0
fi

# A subagent's call is left as typed. A rewritten call can be refused by auto mode's check with no
# verdict, and those refusals fall almost only on subagents (claude-config#3548). Who is calling is
# read as the subagent gates read it: agent_id is in the payload only inside a subagent, and its
# presence is the signal, so an empty one still counts. This sits after every refusal and warning
# above, so a subagent's caller is still warned; only the rewrite itself is withheld.
if echo "$INPUT" | jq -e 'has("agent_id")' >/dev/null 2>&1; then
  exit 0
fi

ORIGINAL_INPUT=$(echo "$INPUT" | jq -c '.tool_input')
UPDATED_INPUT=$(echo "$ORIGINAL_INPUT" | jq --arg cmd "$REWRITTEN" '.command = $cmd')

# The rewrite carries NO permission decision (claude-config#1455). This hook used to answer
# "allow", which approved every command it rewrote by itself: rtk 0.31.0 rewrites `git push` and
# `git commit` too, so anything rtk filters skipped the prompt, or in auto mode the classifier,
# that would otherwise have judged it. Measured 2026-10-21 on Claude Code 2.1.304, headless: with
# no decision the updated input still applies, and the permission rules judge the REWRITTEN
# command (an allow rule on the original alone left it blocked), so whether it runs is decided
# exactly where every other command's is. A token saving is never a reason to grant permission.
jq -n \
  --argjson updated "$UPDATED_INPUT" \
  '{
    "hookSpecificOutput": {
      "hookEventName": "PreToolUse",
      "updatedInput": $updated
    }
  }'
