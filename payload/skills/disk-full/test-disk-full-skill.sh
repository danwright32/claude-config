#!/usr/bin/env bash
# Tests for the disk-full skill's own commands (claude-config#683).
#
# The skill is a sequence of commands Claude runs on a Mac whose disk is full, which is the worst
# moment to find one of them does not work. Step 2 computed its rate with awk strftime, which macOS
# awk does not have ("calling undefined function strftime"), and told Claude to wait five minutes
# in the foreground, which the Bash tool refuses. Step 4 ran sudo itself while step 5 said sudo is
# only ever Dan's to run. Each of those is checked here against the skill's text, and the rate
# command is RUN, on whatever awk, df and date this machine has, rather than read (L442).
#
# Nothing here measures this Mac's disk: the rate command is run with every reading supplied and a
# state directory of the suite's own, so the shared history the prompt warning keeps is untouched.
set -uo pipefail

# Its own wall clock, and whatever it starts stopped with it however it ends (claude-config#465).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../../hooks/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SKILL="$DIR/SKILL.md"
HOOKS="$(cd "$DIR/../../hooks" && pwd)"

pass=0
fail=0
check() { # check <description> <result>   ("ok" passes, anything else is the failure text)
  if [[ "$2" == "ok" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 ($2)"; fi
}

TMP="$(mktemp -d "${TMPDIR:-/tmp}/disk-full-skill.XXXXXXXX")" || TMP=""
case "${TMP%/}" in
  ''|/|"${HOME%/}") echo "test-disk-full-skill: refusing to run: throwaway directory came back as '$TMP'." >&2; exit 2 ;;
esac
trap 'rm -rf "$TMP"' EXIT

check "the skill is there to read" "$([ -f "$SKILL" ] && echo ok || echo "no $SKILL")"

# Every line inside a fenced block, which is what Claude actually runs.
CODE="$(awk '/^```/ { inside = !inside; next } inside' "$SKILL")"

# ---- 1. no awk strftime, which macOS awk does not have ----
check "no command uses awk strftime, which macOS awk lacks" \
  "$(grep -q 'strftime' "$SKILL" && echo "strftime is still in $SKILL" || echo ok)"

# ---- 2. no foreground wait, which the Bash tool refuses ----
check "no command sleeps in the foreground" \
  "$(grep -qE '(^|[;&| ])sleep ' <<< "$CODE" && echo "a sleep is in a command block" || echo ok)"
check "no step tells Claude to wait minutes inside the session" \
  "$(grep -qiE 'wait (five|5|several|a few) minutes' "$SKILL" && echo "still says to wait minutes" || echo ok)"

# ---- 3. the rate comes from check-free-space.sh, and the command as written works ----
rate_line="$(grep -m 1 -F 'check-free-space.sh' <<< "$CODE")"
check "the rate step runs the free space check rather than measuring a second way" \
  "$([ -n "$rate_line" ] && echo ok || echo "no command in a block runs check-free-space.sh")"
check "and runs the installed copy, with --report so a disk with room still answers" \
  "$(grep -qF '~/.claude/hooks/check-free-space.sh --report' <<< "$rate_line" && echo ok || echo "the line is: $rate_line")"
check "and prints the exit code, which is the verdict (L184)" \
  "$(grep -qF 'echo "exit $?"' <<< "$rate_line" && echo ok || echo "the line is: $rate_line")"

# Run that exact line, pointed at this checkout's copy, with a reading three hours old already in
# the history: the command must state a rate and an exit code on this machine's own tools.
STATE="$TMP/state"; mkdir -p "$STATE"
GB=$((1024 * 1024 * 1024)); T0=1757500000
printf '%s %s\n' "$((T0 - 10800))" "$((300 * GB))" > "$STATE/_fixture"
runnable="${rate_line//\~\/.claude\/hooks\//$HOOKS/}"
# The check reads swap too (claude-config#1770); a reader of the suite's own, never this Mac's.
printf '#!/bin/sh\necho "vm.swapusage: total = 0.00M  used = 0.00M  free = 0.00M  (encrypted)"\n' > "$TMP/swap"; chmod +x "$TMP/swap"
out="$(FREE_SPACE_BYTES="$((240 * GB))" FREE_SPACE_NOW="$T0" FREE_SPACE_STATE_DIR="$STATE" \
  FREE_SPACE_PATH=/fixture FREE_SPACE_SYMBOL_CACHE="$TMP/no-symbol-cache" FREE_SPACE_SWAP_CMD="$TMP/swap" \
  FREE_SPACE_DISK_BYTES=$((926 * GB)) bash -c "$runnable" 2>&1)"
check "the rate command, run as written, states the rate it measured (20 GiB an hour, which the one size rule words as 21.5 GB)" \
  "$(grep -q 'about 21.5 GB per hour' <<< "$out" && echo ok || echo "said: $out")"
check "and the exit code beside it" \
  "$(grep -qx 'exit 0' <<< "$out" && echo ok || echo "said: $out")"

# ---- 4. every sudo command is handed to Dan, never run by Claude ----
# The prose paragraph introducing each block that holds a sudo command must say it is Dan's.
unhanded="$(awk '
  /^```/ { if (!inside) before = para; inside = !inside; next }
  inside { if ($0 ~ /^sudo /) { if (before !~ /Dan/) print $0 }; next }
  /^[[:space:]]*$/ { blank = 1; next }
  { if (blank) para = $0; else para = para " " $0; blank = 0 }
' "$SKILL")"
check "every sudo command is introduced as Dan's to run" \
  "$([ -z "$unhanded" ] && echo ok || echo "not handed to Dan: $unhanded")"
# The positive control: the scan finds the sudo commands that ARE there (L159).
n_sudo="$(grep -c '^sudo ' <<< "$CODE")"
check "and the scan saw the sudo commands the skill does hand over" \
  "$([ "${n_sudo:-0}" -ge 2 ] && echo ok || echo "only $n_sudo sudo line(s) found")"

# ---- 5. a du figure is checked against df before it names a cause or justifies a delete ----
# On 2026-10-08 du showed 60 GB of growth in Chrome's code_sign_clone folders, and deleting 90 of
# them freed nothing: they are APFS clones, which du counts at full size (claude-config#983). The
# section on deleting must carry a df command to confirm the gain with, which is a command Claude
# runs rather than a sentence it may skim, and the known false lead must stay named.
delete_code="$(awk '
  /^## / { in_section = ($0 ~ /^## Deleting anything/) ; next }
  /^```/ { if (in_section) inside = !inside; next }
  inside
' "$SKILL")"
check "the section on deleting carries a df command to confirm what a delete freed" \
  "$(grep -qE '(^|[;&| ])df ' <<< "$delete_code" && echo ok || echo "no df command in a block under ## Deleting anything")"
# The confirming reading must be finer than whole gigabytes: a delete predicted to free 1.5 GB
# cannot be told from zero or from 2 GB by df -g or df -h, so the check could never fail.
df_line="$(grep -m 1 -E '(^|[;&| ])df ' <<< "$delete_code")"
check "and that df reads in megabytes or kilobytes, fine enough to see a gain of a gigabyte or two" \
  "$(grep -qE '(^|[;&| ])df (-[a-zA-Z]*[mk][a-zA-Z]*|-P)( |$)' <<< "$df_line" && echo ok || echo "the line is: $df_line")"
# One paragraph must carry the whole explanation, never words scattered across the file: clone is
# already in code_sign_clone, and APFS can be mentioned for any reason (L178).
clone_para="$(awk -v RS= 'tolower($0) ~ /apfs/ && $0 ~ /`du`/ && tolower($0) ~ /full size/ && tolower($0) ~ /clones? / { print; exit }' "$SKILL")"
check "the skill says, in one paragraph, that du counts APFS clones at full size" \
  "$([ -n "$clone_para" ] && echo ok || echo "no paragraph names du, APFS clones and full size together")"
check "and names Chrome's code_sign_clone folder as a known false lead" \
  "$(grep -qF 'com.google.Chrome.code_sign_clone' "$SKILL" && echo ok || echo "code_sign_clone is not named")"

# ---- 6. Xcode's orphaned build caches are listed by the sweep, and deleting them is Dan's ----
# Every agent worktree starts a DerivedData folder of its own and nothing removes it when the
# worktree goes: 30 of them, about 48.6 GB, on 2026-10-19 (claude-config#1369). The skill lists them
# with the one copy of the orphan rule rather than a du of the whole folder, which cannot tell a
# live cache from a dead one, and the listing command is RUN as written against a fixture (L442).
sweep_line="$(grep -m 1 -xF 'bash ~/.claude/hooks/derived-data-sweep.sh' <<< "$CODE")"
check "a command block lists Xcode's orphaned build caches with the sweep" \
  "$([ -n "$sweep_line" ] && echo ok || echo "no block line is exactly: bash ~/.claude/hooks/derived-data-sweep.sh")"
DD="$TMP/derived-data"; mkdir -p "$DD/App-orphan"
printf '<?xml version="1.0" encoding="UTF-8"?>\n<plist version="1.0"><dict><key>WorkspacePath</key><string>%s</string></dict></plist>\n' \
  "$TMP/removed-worktree/App.xcodeproj" > "$DD/App-orphan/info.plist"
find "$DD" -exec touch -t 202601011200 {} +
printf '#!/bin/sh\nexit 0\n' > "$TMP/ps"; chmod +x "$TMP/ps"
sweep_out="$(XCODE_DERIVED_DATA_ROOT="$DD" DERIVED_DATA_PS="$TMP/ps" bash -c "${sweep_line//\~\/.claude\/hooks\//$HOOKS/}" 2>&1)"
check "and that command, run as written, lists the orphan and deletes nothing" \
  "$(grep -qF "$DD/App-orphan" <<< "$sweep_out" && [ -d "$DD/App-orphan" ] && echo ok || echo "said: $sweep_out")"
# The deleting form is Dan's decision (L9), so the paragraph introducing it must say so.
unhanded_delete="$(awk '
  /^```/ { if (!inside) before = para; inside = !inside; next }
  inside { if ($0 ~ /derived-data-sweep\.sh --delete/) { if (before !~ /Dan/) print $0 }; next }
  /^[[:space:]]*$/ { blank = 1; next }
  { if (blank) para = $0; else para = para " " $0; blank = 0 }
' "$SKILL")"
check "the command that deletes them is introduced as Dan's decision" \
  "$([ -z "$unhanded_delete" ] && grep -qF 'derived-data-sweep.sh --delete' <<< "$CODE" && echo ok || echo "not handed to Dan, or missing: $unhanded_delete")"
# Since Dan's decision of 2026-10-20 the low space warning clears them on its own, so the skill has
# to say so, hand over the command that reads what the last sweep did (run as written, L442), and
# name the switch that turns it off on one Mac, or a reader takes step 8 for the only way they go.
check "the skill says the low space warning clears them on its own, naming the off switch" \
  "$(grep -qF 'FREE_SPACE_DERIVED_DATA_AUTO_DELETE=0' "$SKILL" && grep -qi 'on its own' "$SKILL" && echo ok || echo "no paragraph names the automatic sweep and its off switch")"
last_line="$(grep -m 1 -xF 'bash ~/.claude/hooks/derived-data-sweep.sh --last' <<< "$CODE")"
check "a command block reads what the last automatic sweep did" \
  "$([ -n "$last_line" ] && echo ok || echo "no block line is exactly: bash ~/.claude/hooks/derived-data-sweep.sh --last")"
LS="$TMP/sweep-state"; mkdir -p "$LS"
printf 'started=1\nfinished=2\nexit=1\norphans=3\ndeleted=2\nfailed=1\nlog=%s\n' "$LS/run-1.log" > "$LS/last-result"
last_out="$(DERIVED_DATA_SWEEP_STATE_DIR="$LS" bash -c "${last_line//\~\/.claude\/hooks\//$HOOKS/}" 2>&1)"
check "and that command, run as written, reports a failed sweep as failed" \
  "$(grep -qF 'FAILED' <<< "$last_out" && grep -qF 'could not delete 1 of 3' <<< "$last_out" && echo ok || echo "said: $last_out")"

# ---- 7. swap is checked before any folder is ranked (claude-config#1769) ----
# On 2026-10-26 the disk reached 1.1 GB free and the cause was 95 GB of swap, kept on its own volume,
# /System/Volumes/VM, which shares the disk and which no `du` of a folder reaches. The skill had no
# step that looked at swap, every step came back clean, and it took six rounds to find. The step
# must come before the folder rankings, carry the three commands that found it, say why `ps` cannot
# see it, and name a restart as the remedy, never deleting files.
swap_heading="$(grep -n -m 1 -iE '^### [0-9]+\..*swap' "$SKILL" | cut -d: -f1)"
weight_heading="$(grep -n -m 1 -E '^### [0-9]+\. Where the weight is' "$SKILL" | cut -d: -f1)"
check "a step about swap comes before the folder rankings" \
  "$([ -n "$swap_heading" ] && [ -n "$weight_heading" ] && [ "$swap_heading" -lt "$weight_heading" ] && echo ok || echo "swap step at line '${swap_heading}', folder rankings at '${weight_heading}'")"
swap_section="$(awk -v s="${swap_heading:-0}" 'NR > s && /^### / { exit } NR > s' "$SKILL")"
swap_code="$(awk '/^```/ { inside = !inside; next } inside' <<< "$swap_section")"
for swap_cmd in 'sysctl vm.swapusage' 'df -h /System/Volumes/VM' 'top -l 1 -o mem -n 10 -stats pid,command,mem,time'; do
  check "the swap step runs: $swap_cmd" \
    "$(grep -qxF "$swap_cmd" <<< "$swap_code" && echo ok || echo "not a line in a block of the swap step")"
done
check "and says ps's resident size cannot see swapped out pages" \
  "$(grep -qF '`ps`' <<< "$swap_section" && grep -qi 'swapped out' <<< "$swap_section" && echo ok || echo "the swap step does not say why ps misses it")"
check "and names a restart as the remedy, never deleting files" \
  "$(grep -qi 'restart' <<< "$swap_section" && grep -qi 'never deleting files' <<< "$swap_section" && echo ok || echo "the swap step does not name the remedy")"

# ---- 8. anything removed goes through disk-remove.sh (claude-config#1805) ----
# disk-remove.sh is the one place anything is removed: it refuses sync stores, app packages and
# credentials, judges each item again just before it goes, logs INTENT before and OUTCOME after, and
# checks each item really went. The section on deleting must hand Claude its commands rather than a
# hand typed rm, and the propose command is RUN as written (L442), through the disk-clean harness so
# HOME is a throwaway one and nothing real is read or written.
propose_line="$(grep -m 1 -E '^bash ~/\.claude/hooks/lib/disk-remove\.sh --propose ' <<< "$delete_code")"
check "the section on deleting proposes removals with disk-remove.sh" \
  "$([ -n "$propose_line" ] && echo ok || echo "no block line under ## Deleting anything starts: bash ~/.claude/hooks/lib/disk-remove.sh --propose")"
delete_section="$(awk '/^## / { on = ($0 ~ /^## Deleting anything/); next } on' "$SKILL")"
check "and runs the plan it writes only once Dan has decided" \
  "$(grep -qF 'disk-remove.sh --plan' <<< "$delete_section" && grep -q 'Dan' <<< "$(grep -F -B3 -e '--plan' <<< "$delete_section")" && echo ok || echo "no --plan handed over on Dan's decision")"
check "and carries no hand typed rm, trash or mv in its commands" \
  "$(awk '/(^|[;&|][[:space:]]*)(sudo )?(rm|trash|mv|\/usr\/bin\/trash) /' <<< "$delete_code" | awk 'END { exit NR > 0 }' && echo ok || echo "found: $(awk '/(^|[;&|][[:space:]]*)(sudo )?(rm|trash|mv) /' <<< "$delete_code")")"
# Clearing what regenerates, the Trash and forgotten files is /disk-clean's flow, a scan and one
# review page, so the section points at it rather than proposing them path by path (#1808).
check "and points to /disk-clean for clearing" \
  "$(grep -qE '(^|[ `(])/disk-clean([ `.,)]|$)' <<< "$delete_section" && [ -f "$DIR/../disk-clean/SKILL.md" ] && echo ok || echo "the section does not name /disk-clean, or that skill is missing")"
check "and says moving to the Trash frees nothing until the Trash is emptied" \
  "$(grep -qi 'until the Trash is emptied' <<< "$delete_section" && echo ok || echo "the section does not say so")"
if . "$HOOKS/lib/disk-clean-harness.sh" && dc_setup; then
  trap 'rm -rf "$TMP"; dc_cleanup' EXIT
  mkdir -p "$DC_HOME/Downloads"; printf 'x\n' > "$DC_HOME/Downloads/old-installer.dmg"
  dc_stub du 'printf "8\t%s\n" "$2"'
  propose_out="$(dc_run bash -c "${propose_line//\~\/.claude\/hooks\//$HOOKS/}" 2>&1)"; propose_rc=$?
  check "and that propose command, run as written, offers the file and writes a plan, removing nothing" \
    "$([ "$propose_rc" -eq 0 ] && grep -qF 'Plan: ' <<< "$propose_out" && [ -f "$DC_HOME/Downloads/old-installer.dmg" ] && echo ok || echo "exit $propose_rc, said: $propose_out")"
else
  check "the disk-clean harness sets up to run the propose command" "it could not"
fi

# ---- 9. a step names which program is writing, before any folder is ranked (claude-config#3589) ----
# On 2026-11-24 free space fell 21 GB in 34 minutes in bursts and every folder step came back clean;
# on 2026-11-25 it fell 88 GB in 23 minutes and the writer, a photo editor's export holding its temp
# files open in a per user temp folder no `du` of the home folder reaches, was named only by an lsof
# nobody had written down. The step must come after swap and before the folder rankings, every
# command in it must be one line Claude can run, and the ones that can be run here are RUN (L442).
writer_heading="$(grep -n -m 1 -E '^### [0-9]+\. Which program is writing' "$SKILL" | cut -d: -f1)"
check "a step naming which program is writing comes after swap and before the folder rankings" \
  "$([ -n "$writer_heading" ] && [ -n "$swap_heading" ] && [ -n "$weight_heading" ] && [ "$swap_heading" -lt "$writer_heading" ] && [ "$writer_heading" -lt "$weight_heading" ] && echo ok || echo "writer step at line '${writer_heading}', swap at '${swap_heading}', folder rankings at '${weight_heading}'")"
writer_section="$(awk -v s="${writer_heading:-0}" 's > 0 && NR > s && /^### / { exit } s > 0 && NR > s' "$SKILL")"
writer_code="$(awk '/^```/ { inside = !inside; next } inside' <<< "$writer_section")"
# One line per fenced block: a command Claude copies is the whole block, and a second line in it is
# either run blind or dropped.
long_blocks="$(awk '/^```/ { if (inside) { if (n != 1) bad++ } else n = 0; inside = !inside; next } inside { n++ } END { print bad + 0 }' <<< "$writer_section")"
n_blocks="$(grep -c '^```' <<< "$writer_section")"
check "and every fenced command in it is one line" \
  "$([ "${n_blocks:-0}" -ge 10 ] && [ "${long_blocks:-1}" -eq 0 ] && echo ok || echo "$((n_blocks / 2)) block(s), $long_blocks of them not exactly one line")"
writers_line="$(grep -m 1 -xF 'python3 ~/.claude/hooks/lib/disk-writers.py' <<< "$writer_code")"
for want in 'python3 ~/.claude/hooks/lib/disk-writers.py' 'memory_pressure | tail -1'; do
  check "the writer step runs: $want" \
    "$(grep -qF -- "$want" <<< "$writer_code" && echo ok || echo "not in a block of the writer step")"
done
# The lsof commands. What a session runs lands in its transcript, so the two it runs print no file
# name and no login name: one totals deleted files held open per program, the other totals one
# program's open files per folder, a home folder shown as ~ and any path piece equal to lsof's USER
# column, on any disk, as <login>. A listing by file name prints both, so it is Dan's own read in a
# Terminal window of his, named in the prose and in no block, never one a session runs into its
# transcript. Every one carries -b, so a network volume that has stopped answering is far
# less likely to stall it, and -w, so no warning naming a mount point is printed. Each is found by how it starts,
# run as written further down where it can be, and pinned to the exact text step 4 shows by its
# checksum: any change to a command changes its checksum, so the figures below change with it. The text is
# not copied here because a copy holds pipes into head, which the pipefail scan counts as pipelines.
# The prose read as one line, since a sentence wraps across lines of the file.
writer_prose="$(tr '\n' ' ' <<< "$writer_section")"
held_line="$(grep -m 1 -E '^lsof -b -w \+c 0 -n -P \+L1 ' <<< "$writer_code")"
folder_line="$(grep -m 1 -E '^lsof -b -w -a -n -P -p <pid> ' <<< "$writer_code")"
dan_line="$(grep -m 1 -oE '`lsof -b -w -a -n -P -p <pid> [^`]*`' <<< "$writer_prose")"
check "the writer step runs the held files total, exactly the command this suite checks" \
  "$([ "$(cksum <<< "$held_line")" = '1837232333 203' ] && echo ok || echo "the line is: $held_line")"
check "the writer step runs the one program folder total, exactly the command this suite checks" \
  "$([ "$(cksum <<< "$folder_line")" = '26833054 488' ] && echo ok || echo "the line is: $folder_line")"
check "the writer step names the listing by file name in its prose, exactly the command this suite checks" \
  "$([ "$(cksum <<< "$dan_line")" = '3189840469 77' ] && grep -qF "awk '\$5 == \"REG\"'" <<< "$dan_line" && echo ok || echo "the command is: $dan_line")"
check "and runs no other lsof: those two are every lsof in its blocks, and none is a ! command" \
  "$([ "$(grep -c 'lsof' <<< "$writer_code")" -eq 2 ] && ! grep -qE '^!' <<< "$writer_code" && echo ok || echo "lsof lines: $(grep 'lsof' <<< "$writer_code")")"
check "and says in a sentence that a listing by file name is Dan's own read, never one a session runs into its transcript" \
  "$(grep -qF "listing by file name is Dan's own read in a Terminal window of his, never one a session runs into its transcript" <<< "$writer_prose" && ! grep -qF '`!` prefix' <<< "$writer_prose" && echo ok || echo "the step does not say so")"
check "and says stopping a writer is Dan's decision, and that nothing in the step stops anything" \
  "$(grep -qF "is Dan's decision, and nothing in this step stops anything" <<< "$writer_prose" && echo ok || echo "the step does not say so")"
# The file event log's entry count, read from its folder's size and link count (the folder itself
# cannot be listed without a password).
fsevents_line="$(grep -m 1 -F '/System/Volumes/Data/.fseventsd' <<< "$writer_code")"
check "the writer step reads the file event log's size and link count" \
  "$(case "$fsevents_line" in (*'%z'*'%l'*) echo ok ;; (*) echo "the line is: $fsevents_line" ;; esac)"
check "and says the programs it could not read are unknown, never zero" \
  "$(grep -qi 'never as zero\|not zero\|never zero' <<< "$writer_section" && echo ok || echo "the step does not say so")"
check "and says a file deleted while held open still takes space, and how it shows" \
  "$(grep -qi 'no name' <<< "$writer_section" && grep -qF 'NLINK' <<< "$writer_section" && echo ok || echo "the step does not say how a deleted open file shows")"
check "and says a whole disk walk while memory is full is not known to be safe" \
  "$(grep -qi 'memory is full' <<< "$writer_section" && grep -qi 'not yet known\|not known' <<< "$writer_section" && echo ok || echo "the step does not carry the caution")"
check "and names no cause from one number" \
  "$(grep -qi 'one number\|single number\|one reading' <<< "$writer_section" && echo ok || echo "the step does not keep the rule")"

# The writer reading, run as written on readings the suite supplies, so it answers the same on any
# machine: the unread programs are counted by who they run as, and the writers are named.
WF="$TMP/writers.json"
printf '%s\n' '{"seconds": 10.2, "free": [60000000000, 59100000000], "total": 900, "read": 3,' \
  ' "unread": {"root": 160, "other": 95, "gone": 7},' \
  ' "rows": [{"pid": 41, "name": "Photo-Editor", "start": 1764000000, "lifetime": 88000000000, "window": 880000000},' \
  '          {"pid": 42, "name": "quiet", "start": 1764000000, "lifetime": 1000, "window": 0},' \
  '          {"pid": 43, "name": "sync-client", "start": 1763000000, "lifetime": 30000000000, "window": 5000000}]}' > "$WF"
w_out="$(DISK_WRITERS_SAMPLES="$WF" bash -c "${writers_line//\~\/.claude\/hooks\//$HOOKS/}" 2>&1)"; w_rc=$?
check "the writer reading, run as written, sets the window's writes against free space" \
  "$([ "$w_rc" -eq 0 ] && grep -qF 'fell 900 MB' <<< "$w_out" && grep -qF '885 MB in all' <<< "$w_out" && echo ok || echo "exit $w_rc, said: $w_out")"
check "and counts the programs it could not read by who runs them, as unknown" \
  "$(grep -qF '255 could not be read without a password (160 run as root, 95 as other system users)' <<< "$w_out" && grep -qF 'unknown, not zero' <<< "$w_out" && echo ok || echo "said: $w_out")"
# Each list read into a variable first: a grep -q at the end of a pipeline can stop its producer
# early, which pipefail reports as a failure that never happened.
w_first="$(grep -A1 'Written in those' <<< "$w_out")"
w_life="$(grep -A2 'since each started' <<< "$w_out")"
check "and names the writer in the window first, and the lifetime writers" \
  "$(grep -qF 'Photo-Editor' <<< "$w_first" && grep -qF 'sync-client' <<< "$w_life" && echo ok || echo "said: $w_out")"
printf '%s\n' '{"seconds": 10, "free": [1, 1], "total": 900, "read": 0, "unread": {"root": 900, "other": 0, "gone": 0}, "rows": []}' > "$WF"
w_out="$(DISK_WRITERS_SAMPLES="$WF" bash -c "${writers_line//\~\/.claude\/hooks\//$HOOKS/}" 2>&1)"; w_rc=$?
check "and fails loudly, exit 2, when it could read no program at all, never reporting nothing as no writer" \
  "$([ "$w_rc" -eq 2 ] && grep -qF 'no program could be read' <<< "$w_out" && echo ok || echo "exit $w_rc, said: $w_out")"

# The positive control that the script reads the right libproc field: a process of this suite's own
# writes and flushes 8 MiB to a file in the suite's folder and reads its own count, through the
# script's own reader, before and after. It reads no other program. The 8 MiB goes out as one 64 KiB
# buffer written 128 times, so the process's memory grows by far less than it writes, and a reader
# pointed at a memory field of the same record reads too little and fails. Elsewhere than macOS, or where its
# own process refuses the read, it cannot be measured and says so rather than passing (L411).
if [ "$(uname -s)" = Darwin ]; then
  self_out="$(python3 -B -c '
import importlib.util, os, sys
sys.dont_write_bytecode = True
spec = importlib.util.spec_from_file_location("disk_writers", sys.argv[1])
m = importlib.util.module_from_spec(spec)
spec.loader.exec_module(m)
proc = m.Proc()
me = os.getpid()
before = proc.written(me)
if before is None:
    print("its own process refused the read")
    sys.exit(3)
chunk = os.urandom(64 * 1024)
size = 128 * len(chunk)
with open(sys.argv[2], "wb") as f:
    for _ in range(128):
        f.write(chunk)
    f.flush()
    os.fsync(f.fileno())
after = proc.written(me)
if after is None:
    print("its own process refused the second read")
    sys.exit(3)
print("wrote %d bytes, start %s then %s" % (after[0] - before[0], before[1], after[1]))
sys.exit(0 if after[1] == before[1] and after[0] - before[0] >= size else 1)
' "$HOOKS/lib/disk-writers.py" "$TMP/self-write.bin" 2>&1)"; self_rc=$?
  if [ "$self_rc" -eq 3 ]; then
    echo "SUITE-PART-UNMEASURED the writer reading of this suite's own bytes written, because ${self_out}"
  else
    check "the writer reading's own reader counts at least the 8 MiB this suite's process wrote and flushed" \
      "$([ "$self_rc" -eq 0 ] && echo ok || echo "exit $self_rc, said: $self_out")"
  fi
else
  echo "SUITE-PART-UNMEASURED the writer reading of this suite's own bytes written, which needs macOS's libproc and so was not run on $(uname -s)"
fi

# The reading itself, once, on this Mac's real process table, so the parts that read it (the pid
# list, each program's count, its owner, its name and start) run somewhere. It prints counts only,
# never a name, a pid or a path, and asserts only that it ran and that its buckets add up to its
# total. Any error is shown by its type alone, since a traceback names the script's path and with it
# the home folder. Elsewhere than macOS, or where libproc refuses the table or no program can be
# read, it says so (L411); any other error, a missing libproc function included, is a failure, since
# on macOS that is a fault in the script.
if [ "$(uname -s)" = Darwin ]; then
  live_out="$(python3 -B -c '
import sys
try:
    import importlib.util
    sys.dont_write_bytecode = True
    spec = importlib.util.spec_from_file_location("disk_writers", sys.argv[1])
    m = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(m)
    try:
        s = m.sample_this_mac(0.1, "/System/Volumes/Data")
    except OSError as e:
        print("the process table could not be read (%s)" % type(e).__name__)
        sys.exit(3)
    if not s["read"]:
        print("no program could be read")
        sys.exit(3)
    u = s["unread"]
    parts = s["read"] + u["root"] + u["other"] + u["gone"] + u.get("refused", 0) + u.get("new", 0)
    print("total %d, read %d, buckets add up to %d" % (s["total"], s["read"], parts))
    sys.exit(0 if parts == s["total"] else 1)
except SystemExit:
    raise
except BaseException as e:
    print("the reading failed (%s)" % type(e).__name__)
    sys.exit(1)
' "$HOOKS/lib/disk-writers.py" 2>&1)"; live_rc=$?
  if [ "$live_rc" -eq 3 ]; then
    echo "SUITE-PART-UNMEASURED the writer reading on this Mac's process table, because ${live_out}"
  else
    check "the writer reading runs on this Mac's process table, and its buckets add up to its total" \
      "$([ "$live_rc" -eq 0 ] && echo ok || echo "exit $live_rc, said: $live_out")"
  fi
else
  echo "SUITE-PART-UNMEASURED the writer reading on a real process table, which needs macOS's libproc and so was not run on $(uname -s)"
fi

# The two lsof commands a session runs, run as written on made up lsof output: an lsof of the
# suite's own on PATH prints it, so no real lsof runs and no real program is read. The output must
# hold sizes, counts, program names and folders only, never a file name or the login name.
mkdir -p "$TMP/bin"
printf '#!/bin/sh\ntouch "$LSOF_STUB_RAN"\ncat "$LSOF_STUB_OUT"\n' > "$TMP/bin/lsof"; chmod +x "$TMP/bin/lsof"
printf '%s\n' 'COMMAND     PID    USER   FD   TYPE DEVICE  SIZE/OFF NLINK    NODE NAME' \
  'bash       4242 someone   7w   REG   1,15   4000000     0 1234567 /private/var/folders/ab/cdefgh/T/held.tmp' \
  'Photo\x20Editor 4343 someone 12u REG 1,15 600000000 0 5679 /private/var/folders/ab/cdefgh/T/export two.tmp' \
  'Photo\x20Editor 4343 someone 13u REG 1,15 400000000 0 5680 /private/var/folders/ab/cdefgh/T/export one.tmp' > "$TMP/lsof-held.txt"
rm -f "$TMP/lsof-ran"
h_out="$(PATH="$TMP/bin:$PATH" LSOF_STUB_RAN="$TMP/lsof-ran" LSOF_STUB_OUT="$TMP/lsof-held.txt" bash -c "$held_line" 2>&1)"
h_want="$(printf '%s\n' '    1000 MB in 2 files  Photo\x20Editor pid 4343' '       4 MB in 1 files  bash pid 4242')"
check "the held files command, run as written on made up lsof output, charges each deleted file held open to its program" \
  "$([ -f "$TMP/lsof-ran" ] && [ "$h_out" = "$h_want" ] && echo ok || echo "stub ran: $([ -f "$TMP/lsof-ran" ] && echo yes || echo no), said: $h_out")"
# A temp folder, an app, a home folder at three depths, a path with spaces, a line with no path,
# a short path and a folder that is not a regular file.
printf '%s\n' 'COMMAND    PID    USER   FD   TYPE DEVICE  SIZE/OFF    NODE NAME' \
  'Photo\x20E 4242 someone  txt   REG   1,15   3000000    1234 /Applications/Photo Editor.app/Contents/MacOS/Photo Editor' \
  'Photo\x20E 4242 someone  12u   REG   1,15 400000000    5678 /private/var/folders/ab/cdefgh/T/export one.tmp' \
  'Photo\x20E 4242 someone  13u   REG   1,15 600000000    5679 /private/var/folders/ab/cdefgh/T/export two.tmp' \
  'Photo\x20E 4242 someone  14u   REG   1,15  50000000    9999 /Users/<login>/Pictures/Catalog Folder/catalog.lrcat' \
  'Photo\x20E 4242 someone  15u   REG   1,15  20000000    9998 /Users/<login>/Pictures/x.jpg' \
  'Photo\x20E 4242 someone  16u   REG   1,15  10000000    9997 /Users/<login>/a/b/c/d/deep.bin' \
  'Photo\x20E 4242 someone  17u   REG   1,15   7000000    9996 /Users/<login>/top-level-file.bin' \
  'Photo\x20E 4242 someone  cwd   DIR   1,15       640       2 /' \
  'Photo\x20E 4242 someone  18u   REG   1,15   1000000    1111 (revoked)' \
  'Photo\x20E 4242 someone  19u   REG   1,15   2000000    1112 /tmp/x' \
  'Photo\x20E 4242 someone  20u   REG   1,15   6000000    2001 /Volumes/Backup Disk/someone/x/y.bin' \
  'Photo\x20E 4242 someone  21u   REG   1,15   5000000    2002 /opt/someone/x/y.bin' \
  'Photo\x20E 4242 someone  22u   REG   1,15   4000000    2003 /Users/<login>/someone/z/w.bin' > "$TMP/lsof-open.txt"
rm -f "$TMP/lsof-ran"
f_out="$(PATH="$TMP/bin:$PATH" LSOF_STUB_RAN="$TMP/lsof-ran" LSOF_STUB_OUT="$TMP/lsof-open.txt" bash -c "${folder_line//<pid>/4242}" 2>&1)"
f_want="$(printf '%s\n' '    1000 MB in 2 files  /private/var/folders' '      50 MB in 1 files  ~/Pictures/Catalog Folder' \
  '      20 MB in 1 files  ~/Pictures' '      10 MB in 3 files  (other)' '      10 MB in 1 files  ~/a/b' \
  '       6 MB in 1 files  /Volumes/Backup Disk/<login>' '       5 MB in 1 files  /opt/<login>/x' \
  '       4 MB in 1 files  ~/<login>/z' '       3 MB in 1 files  /Applications/Photo Editor.app/Contents')"
check "the folder total, run as written on made up lsof output, totals by folder at most three levels deep, a home folder as ~" \
  "$([ -f "$TMP/lsof-ran" ] && [ "$f_out" = "$f_want" ] && echo ok || echo "stub ran: $([ -f "$TMP/lsof-ran" ] && echo yes || echo no), said: $f_out")"
# The login is lsof's USER column, someone here. A path piece equal to it, under /Users or anywhere
# else, is printed as <login>, so <login> shows on exactly the three lines holding such a piece.
check "and prints no file name and no login name" \
  "$(! grep -qE 'someone|\.tmp|\.lrcat|\.jpg|\.bin|/tmp/x|revoked' <<< "$f_out$h_out" && [ "$(grep -c '<login>' <<< "$f_out$h_out")" -eq 3 ] && echo ok || echo "said: $f_out $h_out")"

echo ""
echo "passed: $pass, failed: $fail"
echo "SUITE-RESULT passed=$pass failed=$fail"
[ "$fail" -eq 0 ]
