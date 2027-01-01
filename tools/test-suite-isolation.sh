#!/usr/bin/env bash
#
# test-suite-isolation.sh: a suite started on its own writes into throwaway records exactly as one
# the runner starts does, and tools/suite-home-writes.sh fails a suite that writes under ~/.claude
# (claude-config#2156).
#
# What is proved, in order:
#   1. suite_deadline_arm, which every suite calls, points every seam lib/suite-isolation.sh lists
#      at one throwaway folder when nothing set it, never under HOME, and leaves one a caller set.
#   2. The runner takes the same list from the same file and sets none of those seams by hand, so
#      the two places that start suites cannot drift apart (L613).
#   3. The check names a file a suite leaves under ~/.claude, a store beside it too, and passes a
#      suite whose writes the seams catch, and that pass is the arming's doing: the same suite with
#      no arming is failed (L1). It measures a suite started on its own even from inside a run that
#      exported the seams, and it never writes under the HOME it was started with.
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../payload/hooks/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HOOKS="$DIR/../payload/hooks"
LIB="$HOOKS/lib/suite-isolation.sh"
. "$HOOKS/lib/hang-wait.sh" || { echo "FAIL: lib/hang-wait.sh is missing, so no wait here would have a ceiling"; printf 'SUITE-RESULT passed=0 failed=1\n'; exit 1; }
CHECK="$DIR/suite-home-writes.sh"

W="$(mktemp -d "${TMPDIR:-/tmp}/claude-sync-work.suiteiso.XXXXXXXX")" || W=""
case "${W%/}" in ''|/|"${HOME%/}") echo "refusing to run: throwaway directory came back as '$W'" >&2; exit 2 ;; esac
trap 'rm -rf "$W"' EXIT
# Everything below makes its throwaway folders in here, the check's HOMEs and the arming's own
# folders alike, so they go with this run and can be counted.
mkdir -p "$W/tmp"
export TMPDIR="$W/tmp"

pass=0; fail=0
ok(){ pass=$((pass + 1)); }
bad(){ fail=$((fail + 1)); echo "FAIL: $1"; }
says(){ case "$3" in *"$2"*) ok ;; *) bad "$1 (wanted [$2] in: ${3:0:600})" ;; esac; }
lacks(){ case "$3" in *"$2"*) bad "$1 (did not want [$2] in: ${3:0:600})" ;; *) ok ;; esac; }
eq(){ if [ "$2" = "$3" ]; then ok; else bad "$1 (wanted '$2', got '$3')"; fi; }

. "$LIB" || { echo "FAIL: lib/suite-isolation.sh is missing"; printf 'SUITE-RESULT passed=0 failed=1\n'; exit 1; }
VARS="$(suite_isolation_vars)"
unsets=(-u CLAUDE_HOME -u HOOK_TESTS_RUNNING)
for v in $VARS; do unsets+=(-u "$v"); done
NV="$(printf '%s\n' "$VARS" | wc -l | tr -d ' ')"
# Read from the library rather than typed here; at least the seven the runner exported before
# #2156 and the claude binary, so a list emptied by mistake cannot pass every case below.
case "
$VARS
" in *"
WRAPPED_REFUSAL_LEDGER_DIR
"*) has_wrapped=1 ;; *) has_wrapped=0 ;; esac
if [ "$NV" -ge 8 ] && [ "$has_wrapped" = 1 ]; then ok
else bad "the library lists the seams and the claude binary (got $NV: $VARS)"; fi

# ---- 1. arming isolates a suite started on its own ----
# What a suite sees after arming, with nothing around it: each variable's value, one per line.
mkdir -p "$W/home1"
armed="$(env "${unsets[@]}" HOME="$W/home1" SUITE_WALL_TIMEOUT=0 bash -c '
  . "$1/lib/suite-deadline.sh" || exit 9
  suite_deadline_arm || exit 8
  for v in $2; do printf "%s=%s\n" "$v" "${!v:-}"; done' _ "$HOOKS" "$VARS")"
eq "arming on its own sets a value for every listed variable" "$NV" "$(printf '%s\n' "$armed" | grep -c '=.')"
lacks "no seam armed on its own points under HOME" "$W/home1" "$armed"
iso="$(printf '%s\n' "$armed" | sed -n 's/^CLAUDE_ISSUE_SPOOL_DIR=\(.*\)\/issue-spool$/\1/p')"
says "the seams sit in one throwaway folder, named so the scratch sweep reclaims one left behind" "$W/tmp/claude-sync-suite-work.isolated." "$iso"
eq "every seam sits in that same folder" "$((NV - 1))" "$(printf '%s\n' "$armed" | grep -c -F "=$iso/")"
eq "the claude binary is one that does not exist" "SYNC_CLAUDE_BIN=$SUITE_ISOLATION_NO_CLAUDE" "$(printf '%s\n' "$armed" | grep '^SYNC_CLAUDE_BIN=')"

# Bytecode off for whatever an armed suite runs, as the runner hands it down (claude-config#2751):
# a suite typed straight into a shell leaves lib/__pycache__ behind for test-shell-code-lines.sh and
# test-work-names.sh to find otherwise. Measured as the flag Python itself reads, not only the
# variable (L322), with an empty inherited value to show arming sets it whatever came down. That
# the flag stops an import leaving bytecode is measured in test-lib-bytecode-importers.sh.
eq "control: with nothing handed down, Python writes bytecode" 0 \
  "$(env -u PYTHONDONTWRITEBYTECODE python3 -c 'import sys; print(sys.flags.dont_write_bytecode)')"
bc_seen="$(env "${unsets[@]}" PYTHONDONTWRITEBYTECODE= HOME="$W/home1" SUITE_WALL_TIMEOUT=0 bash -c '
  . "$1/lib/suite-deadline.sh" || exit 9
  suite_deadline_arm || exit 8
  python3 -c "import sys; print(sys.flags.dont_write_bytecode)"' _ "$HOOKS")"
eq "arming on its own turns bytecode off for what the suite runs" 1 "$bc_seen"
mkdir -p "$W/timed/hooks/lib"
python3 -B "$HOOKS/lib/install-hook-libs.py" "$HOOKS/lib" "$W/timed/hooks/lib" hook-time.sh hook-time.pl > /dev/null \
  || bad "the hook time recorder could not be installed beside the stand in hooks"
printf '%s\n' '{"hooks": {}}' > "$W/timed/settings.json"
for n in armed-hook.sh control-hook.sh; do
  printf '%s\n' '#!/bin/bash' '. "${BASH_SOURCE[0]%/*}/lib/hook-time.sh"' > "$W/timed/hooks/$n"
done
env "${unsets[@]}" -u HOOK_TIME_OFF HOME="$W/home1" SUITE_WALL_TIMEOUT=0 bash -c '
  . "$1/lib/suite-deadline.sh" || exit 9
  suite_deadline_arm || exit 8
  bash "$2/hooks/armed-hook.sh"' _ "$HOOKS" "$W/timed"; armed_rc=$?
eq "the armed suite's hook ran, so its missing line is one not recorded (#5688)" 0 "$armed_rc"
env -u HOOK_TIME_OFF -u HOOK_TESTS_RUNNING bash "$W/timed/hooks/control-hook.sh"
hang_wait 'grep -q "	control-hook[.]sh	" "$W/timed/state/hook-times.tsv" 2>/dev/null'
eq "control: a hook run with nothing armed records its time (#5688)" 1 "$(grep -c '	control-hook[.]sh	' "$W/timed/state/hook-times.tsv" 2>/dev/null)"
window_wait 1 'grep -q "	armed-hook[.]sh	" "$W/timed/state/hook-times.tsv"'; armed_seen=$?
if [ "$armed_seen" = 1 ]; then ok; else bad "a hook an armed suite ran was added to the hook times (#5688)"; fi

# A seam the suite or the runner already set wins, and a fully set environment makes no folder.
kept="$(env "${unsets[@]}" HOME="$W/home1" SUITE_WALL_TIMEOUT=0 WRAPPED_REFUSAL_LEDGER_DIR="$W/mine" bash -c '
  . "$1/lib/suite-deadline.sh" || exit 9
  suite_deadline_arm || exit 8
  printf "%s\n%s\n" "$WRAPPED_REFUSAL_LEDGER_DIR" "$CLAUDE_ISSUE_SPOOL_DIR"' _ "$HOOKS")"
eq "a seam already set is left as it was" "$W/mine" "$(printf '%s\n' "$kept" | sed -n 1p)"
says "and the rest are still filled in" "claude-sync-suite-work.isolated." "$(printf '%s\n' "$kept" | sed -n 2p)"
# Set every variable in this test's own environment, so a fresh arming has nothing to fill.
full=(); for v in $VARS; do full+=("$v=$W/set-$v"); done
mkdir -p "$W/tmp-full"
none="$(env "${unsets[@]}" "${full[@]}" HOME="$W/home1" TMPDIR="$W/tmp-full" SUITE_WALL_TIMEOUT=0 bash -c '
  . "$1/lib/suite-deadline.sh" || exit 9
  suite_deadline_arm || exit 8
  ls "$TMPDIR"' _ "$HOOKS")"
eq "with every seam already set, arming makes no folder" "" "$none"

# The library refuses to point the seams at nothing, the root or HOME.
r="$(HOME="$W/home1" bash -c '. "$1"; suite_isolate "$HOME" every' _ "$LIB" 2>&1)"; rc=$?
eq "suite_isolate refuses HOME as the throwaway folder" 2 "$rc"
says "naming it" "refusing to point the seams" "$r"
r="$(bash -c '. "$1"; suite_isolate "" unset' _ "$LIB" 2>&1)"; rc=$?
eq "suite_isolate refuses an empty folder" 2 "$rc"
r="$(bash -c '. "$1"; suite_isolate "$2" sometimes' _ "$LIB" "$W/x" 2>&1)"; rc=$?
eq "suite_isolate refuses a mode it does not know" 2 "$rc"
# "every" replaces what was inherited, which is what the runner needs.
r="$(WRAPPED_REFUSAL_LEDGER_DIR=/elsewhere bash -c '. "$1"; suite_isolate "$2" every; printf %s "$WRAPPED_REFUSAL_LEDGER_DIR"' _ "$LIB" "$W/run")"
eq "every replaces an inherited seam" "$W/run/wrapped-refusals" "$r"
# Each seam is set by a line naming it (never printf -v "$var", which the Slack drafts gate cannot
# follow, #2465), so every listed seam must land exactly where the list points it.
r="$(env "${unsets[@]}" bash -c '. "$1"; suite_isolate "$2" every || exit 9
  suite_isolation_seams | while read -r v rel; do [ "${!v:-}" = "$2/$rel" ] || printf "%s=%s " "$v" "${!v:-}"; done' _ "$LIB" "$W/each")"
eq "every listed seam is set to its own place in the folder" "" "$r"
r="$(env "${unsets[@]}" -u AGENT_SCRATCH_STATE HOME="$W/home1" bash -c '. "$1/lib/suite-isolation.sh"; suite_isolate "$2" every || exit 9
  python3 -I -B -c "import importlib.util, sys
spec = importlib.util.spec_from_file_location(\"agent_scratch\", sys.argv[1])
made = importlib.util.module_from_spec(spec)
spec.loader.exec_module(made)
print(made.record_path(\"a-session\"))" "$1/lib/agent-scratch.py"' _ "$HOOKS" "$W/each" 2>&1)"
eq "the scratchpad check's record of a session lands in the folder too (#4056)" "$W/each/agent-scratch/a-session.json" "$r"
# A seam added to the list with no line setting it is refused, never skipped and left at the real record.
r="$(env "${unsets[@]}" bash -c '. "$1"; suite_isolation_seams(){ printf "%s\n" "NEW_SEAM_2465 new"; }
  suite_isolate "$2" every; printf "rc=%s new=%s" "$?" "${NEW_SEAM_2465:-}"' _ "$LIB" "$W/each" 2>&1)"
says "a listed seam with no line setting it is refused (2)" "rc=2 new=" "$r"
says "naming the seam" "the seam NEW_SEAM_2465 is listed but suite_isolate has no line setting it" "$r"

# ---- 2. the runner reads the same list ----
RUNNER="$HOOKS/run-all-tests.sh"
if grep -Eq '^[[:space:]]*suite_isolate "\$WORK" every' "$RUNNER"; then ok
else bad "run-all-tests.sh points the seams at its throwaway folder through suite_isolate \"\$WORK\" every"; fi
# A standalone assignment is what sets a seam for every suite after it. A prefix assignment
# (VAR=value command ...) reaches that one command only, which is how the runner's own spool canary
# points a single note at its canary folder, so it is not a second home for the list.
hand=""
for v in $VARS; do
  grep -Eq "^[[:space:]]*(export[[:space:]]+)?$v=(\"[^\"]*\"|[^[:space:]\"]*)[[:space:]]*(;.*)?\$" "$RUNNER" && hand="$hand $v"
done
eq "run-all-tests.sh sets none of the listed seams by hand, so the list has one home" "" "$hand"
# The same scan finds every seam the runner used to set by hand, so its empty answer above is a
# measurement and not a pattern that matches nothing (L100).
old_hand=""
printf '%s\n' 'CLAUDE_ISSUE_SPOOL_DIR="$WORK/issue-spool"' 'export SYNC_CLAUDE_BIN="/nonexistent/x"' \
  '  PUSH_GATE_LEDGER_DIR="$WORK/push-gates"' 'SYNC_LOG_FILE=$WORK/sync-log; export SYNC_LOG_FILE' > "$W/old-runner.sh"
for v in CLAUDE_ISSUE_SPOOL_DIR SYNC_CLAUDE_BIN PUSH_GATE_LEDGER_DIR SYNC_LOG_FILE; do
  grep -Eq "^[[:space:]]*(export[[:space:]]+)?$v=(\"[^\"]*\"|[^[:space:]\"]*)[[:space:]]*(;.*)?\$" "$W/old-runner.sh" && old_hand="$old_hand $v"
done
eq "the by hand scan finds each form a seam used to be set in" " CLAUDE_ISSUE_SPOOL_DIR SYNC_CLAUDE_BIN PUSH_GATE_LEDGER_DIR SYNC_LOG_FILE" "$old_hand"

# ---- 3. the check ----
# Fixture suites, each a few lines. One that arms and then writes the two ways a hook does when no
# seam is set: the wrapped command record by its default (check-wrapped-commands.sh's own line) and
# a spool note through the real library. One that does the same without arming. One that writes a
# file under ~/.claude that no seam covers, and one that writes beside it.
arm_lines(){ printf '. "%s/lib/suite-deadline.sh" || exit 9\nsuite_deadline_arm || exit 8\n' "$HOOKS"; }
writes(){
  printf 'd="${WRAPPED_REFUSAL_LEDGER_DIR:-$HOME/.claude/state/wrapped-commands}"; mkdir -p "$d"; printf "x\\n" >> "$d/refusals.tsv"\n'
  printf '. "%s/lib/issue-spool.sh" && issue_spool_note "%s" "a fixture finding" fixture >/dev/null 2>&1\n' "$HOOKS" "$W"
  printf 'printf "SUITE-RESULT passed=1 failed=0\\n"\n'
}
{ printf '#!/usr/bin/env bash\n'; arm_lines; writes; } > "$W/test-armed.sh"
{ printf '#!/usr/bin/env bash\n'; writes; } > "$W/test-unarmed.sh"
{ printf '#!/usr/bin/env bash\n'; arm_lines; printf 'mkdir -p "$HOME/.claude/state/stray" && printf x > "$HOME/.claude/state/stray/record"\n'; } > "$W/test-stray.sh"
{ printf '#!/usr/bin/env bash\n'; arm_lines; printf 'mkdir -p "$HOME/.claude-issue-spool" && printf x > "$HOME/.claude-issue-spool/by-hand.jsonl"\nexit 3\n'; } > "$W/test-beside.sh"
# One that stops before it writes anything, the way a suite refusing to run or crashing at its top
# does, and one that runs to the end writing nothing (#2208).
{ printf '#!/usr/bin/env bash\n'; arm_lines; printf 'echo "refusing to run" >&2\nexit 4\n'; } > "$W/test-crashed.sh"
{ printf '#!/usr/bin/env bash\n'; arm_lines; printf 'printf "SUITE-RESULT passed=1 failed=0\\n"\n'; } > "$W/test-quiet.sh"

# The HOME the check itself is started with stands in for the real one, and must stay empty.
mkdir -p "$W/realhome"
out="$(HOME="$W/realhome" bash "$CHECK" "$W/test-armed.sh" 2>&1)"; rc=$?
eq "a suite whose writes the seams catch is passed" 0 "$rc"
says "and said to be clean, with its exit status" "clean $W/test-armed.sh: run on its own it left nothing under ~/.claude (the suite exited 0)" "$out"

out="$(HOME="$W/realhome" bash "$CHECK" "$W/test-unarmed.sh" 2>&1)"; rc=$?
eq "the same writes with no arming are failed, so the pass above is the arming's doing (L1)" 1 "$rc"
says "naming the wrapped command record" "~/.claude/state/wrapped-commands/refusals.tsv" "$out"
says "and the spool beside ~/.claude" "~/.claude-issue-spool/" "$out"

# From inside a run that already exported every seam (as the runner does), the check still measures
# the suite on its own: the inherited seams are cleared, so the unarmed suite is still caught. The
# runner's run id is cleared too: inherited, it made the spool refuse its real folder, so the
# spool write went unseen whenever this suite ran inside a full run.
out="$(env "${full[@]}" HOOK_TESTS_RUNNING=1 CLAUDE_SUITE_RUN_ID=inherited HOME="$W/realhome" bash "$CHECK" "$W/test-unarmed.sh" 2>&1)"; rc=$?
eq "inherited seams do not hide a suite's writes from the check" 1 "$rc"
says "it still names the record" "refusals.tsv" "$out"
says "and an inherited run id does not hide the spool write" "~/.claude-issue-spool/" "$out"
for v in $VARS; do
  [ "$v" = SYNC_CLAUDE_BIN ] && continue
  [ -e "$W/set-$v" ] && bad "the check let a suite write into an inherited seam ($v)"
done

out="$(HOME="$W/realhome" bash "$CHECK" "$W/test-stray.sh" 2>&1)"; rc=$?
eq "a file under ~/.claude no seam covers fails the suite" 1 "$rc"
says "named by its path" "WRITES-HOME $W/test-stray.sh: run on its own it left 1 file(s) under ~/.claude" "$out"
says "with the path itself" "~/.claude/state/stray/record" "$out"

out="$(HOME="$W/realhome" bash "$CHECK" "$W/test-beside.sh" 2>&1)"; rc=$?
eq "a store beside ~/.claude written by hand fails too" 1 "$rc"
says "giving the suite's own exit status" "(the suite exited 3)" "$out"
lacks "a suite that wrote and then failed keeps its WRITES-HOME verdict" "NOT-MEASURED" "$out"

# A suite that exited non zero having written nothing was never measured: it may have stopped
# before reaching any write, so nothing it left is a finding, and the check must not say clean or
# exit 0 (L98, L11, #2208).
out="$(HOME="$W/realhome" bash "$CHECK" "$W/test-crashed.sh" 2>&1)"; rc=$?
eq "a suite that failed having written nothing means the check could not measure it (2)" 2 "$rc"
says "and says not measured, naming the suite's exit status" "NOT-MEASURED $W/test-crashed.sh: it exited 4 having left nothing under ~/.claude" "$out"
lacks "and never calls it clean" "clean $W/test-crashed.sh" "$out"
# Beside a suite that wrote, the run still exits 2, because one suite was not measured at all.
out="$(HOME="$W/realhome" bash "$CHECK" "$W/test-stray.sh" "$W/test-crashed.sh" 2>&1)"; rc=$?
eq "a not measured suite beside one that wrote still exits 2" 2 "$rc"
says "naming the one that wrote" "WRITES-HOME $W/test-stray.sh" "$out"
says "and the one that was not measured" "NOT-MEASURED $W/test-crashed.sh" "$out"
# A suite that exits 0 having written nothing is still clean.
out="$(HOME="$W/realhome" bash "$CHECK" "$W/test-quiet.sh" 2>&1)"; rc=$?
eq "a suite that passed having written nothing is clean (0)" 0 "$rc"
says "and said to be clean" "clean $W/test-quiet.sh: run on its own it left nothing under ~/.claude (the suite exited 0)" "$out"

out="$(HOME="$W/realhome" bash "$CHECK" "$W/test-armed.sh" "$W/no-such-suite.sh" 2>&1)"; rc=$?
eq "a suite that is not a file means the check could not run (2), never clean" 2 "$rc"
says "and says so" "is not a file, so nothing was checked" "$out"
out="$(HOME="$W/realhome" bash "$CHECK" 2>&1)"; rc=$?
eq "no suite named is a usage error" 2 "$rc"

eq "the check never wrote under the HOME it was started with" "" "$(find "$W/realhome" -mindepth 1 2>/dev/null)"
left="$(find "$W/tmp" -maxdepth 1 -name 'claude-sync-suite-work.home.*' 2>/dev/null)"
eq "and removed every throwaway HOME it made" "" "$left"

# ---- 4. the refusals ----
# Arming refuses (2) rather than running a suite against the real records when the list is missing:
# a copy of suite-deadline.sh in a lib folder without suite-isolation.sh beside it.
python3 "$HOOKS/lib/install-hook-libs.py" "$HOOKS/lib" "$W/nolib/lib" suite-deadline.sh >/dev/null \
  || bad "#2204 suite-deadline.sh could not be installed with what it sources"
# It names what it sources as "${BASH_SOURCE[0]%suite-deadline.sh}./x.sh" (#2465), which the installer
# reads as beside it only when the name cut off is the file's OWN: cut off any other and the path is
# the whole source path with ./x.sh on the end, nowhere near a helper, and the installer refuses.
mkdir -p "$W/strip/src" "$W/strip/dst"
printf '%s\n' '. "${BASH_SOURCE[0]%other.sh}./helper.sh"' > "$W/strip/src/mine.sh"
printf '%s\n' ': helper' > "$W/strip/src/helper.sh"
if python3 "$HOOKS/lib/install-hook-libs.py" "$W/strip/src" "$W/strip/dst" mine.sh >/dev/null 2>&1; then
  bad "#2465 a path cut by a name other than the file's own was read as beside it"
else ok; fi
printf '%s\n' '. "${BASH_SOURCE[0]%mine.sh}./helper.sh"' > "$W/strip/src/mine.sh"
if python3 "$HOOKS/lib/install-hook-libs.py" "$W/strip/src" "$W/strip/dst" mine.sh >/dev/null 2>&1 \
   && [ -f "$W/strip/dst/helper.sh" ]; then ok
else bad "#2465 a path cut by the file's own name was not installed with the helper beside it"; fi
rm -f "$W/nolib/lib/suite-isolation.sh"   # the copy without the list, on purpose
r="$(env "${unsets[@]}" HOME="$W/home1" SUITE_WALL_TIMEOUT=0 bash -c '
  . "$1/lib/suite-deadline.sh" || exit 9
  suite_deadline_arm; rc=$?
  printf "rc=%s spool=%s\n" "$rc" "${CLAUDE_ISSUE_SPOOL_DIR:-}"' _ "$W/nolib" 2>&1)"
says "arming with no lib/suite-isolation.sh refuses (2)" "rc=2 spool=" "$r"
says "and says the suite would write into the real records" "lib/suite-isolation.sh is missing" "$r"
lacks "and points no seam anywhere" "spool=/" "$r"

# Arming refuses when no throwaway folder can be made: TMPDIR names a folder that does not exist.
r="$(env "${unsets[@]}" HOME="$W/home1" TMPDIR="$W/no-such-tmp" SUITE_WALL_TIMEOUT=0 bash -c '
  . "$1/lib/suite-deadline.sh" || exit 9
  suite_deadline_arm; rc=$?
  printf "rc=%s spool=%s\n" "$rc" "${CLAUDE_ISSUE_SPOOL_DIR:-}"' _ "$HOOKS" 2>&1)"
says "arming with no throwaway folder refuses (2)" "rc=2 spool=" "$r"
says "naming why" "no throwaway folder could be made" "$r"
lacks "and points no seam anywhere" "spool=/" "$r"

# The check exits 2, never clean, when it cannot make a throwaway HOME for a suite.
out="$(HOME="$W/realhome" TMPDIR="$W/no-such-tmp" bash "$CHECK" "$W/test-armed.sh" 2>&1)"; rc=$?
eq "the check with no throwaway HOME could not run (2)" 2 "$rc"
says "and says the suite was not run" "was not run" "$out"
lacks "and never calls it clean" "clean $W/test-armed.sh" "$out"

# The check exits 2 when the library naming the seams to clear is missing: a copy of it with no
# payload/hooks/lib beside it.
mkdir -p "$W/nocheck/tools"
cp "$CHECK" "$W/nocheck/tools/"
out="$(HOME="$W/realhome" bash "$W/nocheck/tools/suite-home-writes.sh" "$W/test-armed.sh" 2>&1)"; rc=$?
eq "the check with no lib/suite-isolation.sh could not run (2)" 2 "$rc"
says "and says the seams to clear are unknown" "the seams to clear are unknown" "$out"
eq "the refusals never wrote under the HOME they were started with" "" "$(find "$W/realhome" -mindepth 1 2>/dev/null)"

# ---- 5. the folder goes with the suite ----
# The folder goes with the suite that made it (claude-config#3253). On 2026-11-19 this Mac's temp
# folder held 1,687 of them, all empty, because nothing removed one but claude-sync's daily sweep of
# scratch four hours old: one section of test-claude-sync.sh run on its own, passing, left one. So
# every way a suite can end is tried here, the ones its own EXIT trap never sees included, and a
# folder still in use is shown to be kept.
iso_suite(){ # iso_suite <temp folder> <deadline seconds, 0 for none> <body>
  mkdir -p "$1"
  env "${unsets[@]}" HOME="$W/home1" TMPDIR="$1" SUITE_WALL_TIMEOUT="$2" SUITE_WALL_POLL=0.2 bash -c '
    . "$1/lib/suite-deadline.sh" || exit 9
    suite_deadline_arm || exit 8
    '"$3" _ "$HOOKS" "$W"
}
isos(){ find "$1" -maxdepth 1 -name 'claude-sync-suite-work.isolated.*' 2>/dev/null; }
gone(){ hang_wait "[ -z \"\$(isos '$1')\" ]" 0.2; }
ended(){ # ended <description> <name>: the suite recorded the folder it made, and that folder went
  local made; made="$(cat "$W/made-$2" 2>/dev/null)"
  case "$made" in
    "$W/tmp-$2/claude-sync-suite-work.isolated."*) ;;
    *) bad "$1 (the suite made no folder to measure, it recorded '$made')"; return ;;
  esac
  if gone "$W/tmp-$2"; then ok; else bad "$1 (still there after ${HANG_S}s: $(isos "$W/tmp-$2"))"; fi
}
rec='ls -d "$TMPDIR"/claude-sync-suite-work.isolated.* > "$2/made-$3"'
iso_suite "$W/tmp-pass" 0 "set -- \"\$1\" \"\$2\" pass; $rec; exit 0"
ended "a suite that passed leaves no folder behind" pass
iso_suite "$W/tmp-fail" 0 "set -- \"\$1\" \"\$2\" fail; $rec; exit 3"
ended "a suite that failed leaves no folder behind" fail
iso_suite "$W/tmp-trap" 0 "set -- \"\$1\" \"\$2\" trap; $rec; trap 'echo own trap' EXIT; exit 0" >/dev/null
ended "a suite with an EXIT trap of its own leaves no folder behind" trap
iso_suite "$W/tmp-deadline" 60 "set -- \"\$1\" \"\$2\" deadline; $rec; exit 0"
ended "a suite armed with a deadline leaves no folder behind" deadline
iso_suite "$W/tmp-killed" 0 "set -- \"\$1\" \"\$2\" killed; $rec; kill -KILL \$\$" 2>/dev/null
ended "a suite killed outright, which no trap of its own can see, leaves no folder behind" killed
# Kept while the suite runs: the folder is read while the suite waits on a file, several polls on.
iso_suite "$W/tmp-live" 0 'ls -d "$TMPDIR"/claude-sync-suite-work.isolated.* > "$2/live-iso"; until [ -e "$2/live-go" ]; do sleep 0.2; done' &
live_pid=$!
hang_wait '[ -s "$W/live-iso" ]' 0.2 || bad "the running suite never said which folder it made"
live_dir="$(cat "$W/live-iso" 2>/dev/null)"
# A window the passing case runs out, five of the waiter's polls: a waiter that removed a live
# suite's folder would have done it inside them.
window_wait 1 "[ ! -d '$live_dir' ]" 0.2; live_ww=$?
if [ -n "$live_dir" ] && [ "$live_ww" = 1 ]; then ok
else bad "the folder of a suite still running is kept (got '$live_dir', window_wait ended $live_ww where 1, ran out, was wanted)"; fi
touch "$W/live-go"; wait "$live_pid"
gone "$W/tmp-live" && ok || bad "and removed once that suite ends ($(isos "$W/tmp-live"))"
# A suite stopped at its deadline: the watchdog stops it, waits for it to go, and takes its folder.
iso_suite "$W/tmp-expired" 1 "set -- \"\$1\" \"\$2\" expired; $rec; while :; do sleep 0.2; done" >/dev/null 2>&1
ended "a suite stopped at its deadline leaves no folder behind" expired
# A watchdog signalled while its suite still runs leaves that suite's folder alone: the folder is
# the suite's records, in use, and the watchdog's own end is not the suite's.
SUITE_WALL_PIDFILE="$W/sig.wd" iso_suite "$W/tmp-sig" 60 'ls -d "$TMPDIR"/claude-sync-suite-work.isolated.* > "$2/sig-iso"; until [ -e "$2/sig-go" ]; do sleep 0.2; done' &
sig_pid=$!
hang_wait '[ -s "$W/sig-iso" ] && [ -s "$W/sig.wd" ]' 0.2 || bad "the signalled watchdog case never started (no folder or watchdog pid)"
sig_dir="$(cat "$W/sig-iso" 2>/dev/null)"; sig_wd="$(head -1 "$W/sig.wd" 2>/dev/null)"
case "$sig_wd" in ''|*[!0-9]*) bad "the watchdog wrote no pid ('$sig_wd')" ;; *) kill -TERM "$sig_wd" 2>/dev/null ;; esac
hang_wait "! kill -0 '$sig_wd' 2>/dev/null" 0.2 || bad "the signalled watchdog did not end"
window_wait 1 "[ ! -d '$sig_dir' ]" 0.2; sig_ww=$?
if [ -n "$sig_dir" ] && [ "$sig_ww" = 1 ]; then ok
else bad "a watchdog signalled while its suite runs leaves the suite's folder (got '$sig_dir', window_wait ended $sig_ww where 1, ran out, was wanted)"; fi
touch "$W/sig-go"; wait "$sig_pid"

# A suite the shell may not signal-test keeps its folder while it runs (claude-config#4163). kill -0
# exits 1 for a process the shell may not signal, under a sandbox that refuses signals, as for one
# that has gone, and a waiter or watchdog that read the refusal as gone took a live suite's records.
# BASH_ENV hands the suite and the waiter or watchdog it starts a kill that refuses kill -0 of the
# suite's own pid while it lives, in bash's words, and passes the rest to the real kill, so a suite
# that has really gone still reads as gone.
cat > "$W/refusing-kill.sh" <<'SH'
kill(){ if [ "${1:-}" = -0 ] && [ "$#" -eq 2 ] && [ "$2" = "$(cat "$REFUSE_PID_FILE" 2>/dev/null)" ] && builtin kill -0 "$2" 2>/dev/null; then echo "bash: kill: ($2) - Operation not permitted" >&2; return 1; fi; builtin kill "$@"; }
SH
iso_refused(){ # iso_refused <temp folder> <deadline seconds, 0 for none> <name> <body>
  mkdir -p "$1"
  env "${unsets[@]}" HOME="$W/home1" TMPDIR="$1" SUITE_WALL_TIMEOUT="$2" SUITE_WALL_POLL=0.2 \
    BASH_ENV="$W/refusing-kill.sh" REFUSE_PID_FILE="$W/refuse-$3" bash -c '
    echo "$$" > "$REFUSE_PID_FILE"
    . "$1/lib/suite-deadline.sh" || exit 9
    suite_deadline_arm || exit 8
    '"$4" _ "$HOOKS" "$W"
}
iso_refused "$W/tmp-rlive" 0 rlive 'ls -d "$TMPDIR"/claude-sync-suite-work.isolated.* > "$2/rlive-iso"; until [ -e "$2/rlive-go" ]; do sleep 0.2; done' &
rlive_pid=$!
hang_wait '[ -s "$W/rlive-iso" ]' 0.2 || bad "#4163 the refused running suite never said which folder it made"
rlive_dir="$(cat "$W/rlive-iso" 2>/dev/null)"
window_wait 1 "[ ! -d '$rlive_dir' ]" 0.2; rlive_ww=$?
if [ -n "$rlive_dir" ] && [ "$rlive_ww" = 1 ]; then ok
else bad "#4163 the waiter keeps the folder of a running suite whose kill -0 is refused (got '$rlive_dir', window_wait ended $rlive_ww where 1, ran out, was wanted)"; fi
touch "$W/rlive-go"; wait "$rlive_pid"
gone "$W/tmp-rlive" && ok || bad "#4163 control: and removes it once that suite has really gone ($(isos "$W/tmp-rlive"))"
SUITE_WALL_PIDFILE="$W/rsig.wd" iso_refused "$W/tmp-rsig" 60 rsig 'ls -d "$TMPDIR"/claude-sync-suite-work.isolated.* > "$2/rsig-iso"; until [ -e "$2/rsig-go" ]; do sleep 0.2; done' &
rsig_pid=$!
hang_wait '[ -s "$W/rsig-iso" ] && [ -s "$W/rsig.wd" ]' 0.2 || bad "#4163 the refused watchdog case never started (no folder or watchdog pid)"
rsig_dir="$(cat "$W/rsig-iso" 2>/dev/null)"; rsig_wd="$(head -1 "$W/rsig.wd" 2>/dev/null)"
case "$rsig_wd" in ''|*[!0-9]*) bad "#4163 the watchdog wrote no pid ('$rsig_wd')" ;; *) kill -TERM "$rsig_wd" 2>/dev/null ;; esac
hang_wait "! kill -0 '$rsig_wd' 2>/dev/null" 0.2 || bad "#4163 the signalled watchdog did not end"
window_wait 1 "[ ! -d '$rsig_dir' ]" 0.2; rsig_ww=$?
if [ -n "$rsig_dir" ] && [ "$rsig_ww" = 1 ]; then ok
else bad "#4163 a watchdog that ends while a suite whose kill -0 is refused still runs leaves its folder (got '$rsig_dir', window_wait ended $rsig_ww where 1, ran out, was wanted)"; fi
touch "$W/rsig-go"; wait "$rsig_pid"
iso_refused "$W/tmp-rdone" 60 rdone "set -- \"\$1\" \"\$2\" rdone; $rec; exit 0"
ended "#4163 control: a suite whose kill -0 is refused while it lives, armed with a deadline, leaves no folder once it has gone" rdone

echo
echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
