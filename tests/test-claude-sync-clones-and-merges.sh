#!/usr/bin/env bash
export GIT_ALLOW_PROTOCOL=file
set -uo pipefail
_suite_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
. "$_suite_root/payload/hooks/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm 2400 || exit $?
. "$_suite_root/tests/claude-sync-suite-alone.sh" || {
  echo "FAIL: $(basename "$0"): tests/claude-sync-suite-alone.sh is missing, so this suite cannot run its checks. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
SCRIPT="$_suite_root/claude-sync"
export SCRIPT

section "== two Macs appending to one lessons section are combined, not handed over (claude-config#315) =="
# Two appended entries with distinct numbers never contradict each other, so the right merge is to
# keep both. Git does not know that: on 2026-09-04 L396 was appended at the end of "Proof over
# green" on one Mac and L588 at the end of the same section on the other, git reported a content
# conflict on payload/LESSONS.md, and the sync died telling Dan to reconcile by hand, which is not
# something he can do. claude-config#200 and #282 had already settled this for the DERIVED index;
# both deliberately stood down here because LESSONS.md is a source.
#
# Resolved in the RECOVERY, after git has stopped, and deliberately not by a union merge rule in
# .git/info/attributes beside the `ours` rule for the derived index. A rule resolves the file
# inside the rebase, which is before anything can look at the result, so the one case that must
# stop the sync, both Macs using one number for different entries, would be committed and pushed as
# two entries under that number. The checks below hold that design: no clone may carry a merge rule
# for the lessons file, in either half.
unset SYNC_NO_GIT
UNB="$WORK/union-bare.git"; git init -q --bare "$UNB"
UNA="$WORK/union-repoA"; git clone -q "$UNB" "$UNA" 2>/dev/null
UNHA="$WORK/union-homeA"; mkdir -p "$UNHA"
echo '{"hooks":{}}' > "$UNHA/settings.json"
printf '# rules\n@LESSONS.md\n@LESSONS-INDEX.md\n' > "$UNHA/CLAUDE.md"
printf '# Lessons\n\n## Proof over green\n\n- **L1. one.** body one\n\n## Data safety\n\n- **L2. two.** body two\n' > "$UNHA/LESSONS.md"
# $3.. are extra environment assignments, which is how the recovery half below turns the merge rule
# off without a second copy of this helper.
unsync(){ local h="$1" r="$2"; shift 2; env CLAUDE_HOME="$h" SYNC_REPO="$r" SYNC_NO_NOTIFY=1 "$@" bash "$SCRIPT" sync 2>&1; }
un_append(){   # $1 = lessons file  $2 = the entry line to add after L1
  python3 - "$1" "$2" <<'UN_PY'
import sys
p, entry = sys.argv[1], sys.argv[2]
t = open(p).read()
old = "- **L1. one.** body one\n"
assert t.count(old) == 1, "the fixture's anchor line is not where this expects it"
open(p, "w").write(t.replace(old, old + entry + "\n"))
UN_PY
}
unsync "$UNHA" "$UNA" >/dev/null 2>&1
UNRB="$WORK/union-repoB"; UNHB="$WORK/union-homeB"
git clone -q "$UNB" "$UNRB" 2>/dev/null; mkdir -p "$UNHB"; echo '{"hooks":{}}' > "$UNHB/settings.json"
env CLAUDE_HOME="$UNHB" SYNC_REPO="$UNRB" SYNC_NO_NOTIFY=1 bash "$SCRIPT" pull >/dev/null 2>&1
check "#315 both Macs start from the same published lessons" "grep -q 'L1. one' '$UNHB/LESSONS.md'"

# ---- the ordinary case ----
un_append "$UNHA/LESSONS.md" '- **L4. four.** written only on Mac A'
unsync "$UNHA" "$UNA" >/dev/null 2>&1
un_append "$UNHB/LESSONS.md" '- **L5. five.** written only on Mac B'
out_un="$(unsync "$UNHB" "$UNRB")"; un_rc=$?
dbg "#315 two sided append with the merge rule on said: $out_un"
check "#315 the sync completes rather than dying on the lessons file" "[ '$un_rc' -eq 0 ]"
# AND THE REBASE ACTUALLY CONCLUDED (claude-config#329). This is the shape the section above is
# already built from and the one assertion it never made: with the index's merge rule on, git
# resolves the index itself and does NOT report it as conflicted, so the regenerated copy is left
# modified in the working tree and never staged, and `rebase --continue` refuses with "You must
# edit all merge conflicts". Measured directly on 2026-09-07 against a repository built the same
# way: only the lessons file is reported unmerged, and an unstaged change to the auto resolved file
# is enough for git to refuse. Observed for real on Dans-MacBook-Pro the same day, where the clone
# sat mid rebase for about four hours, eight commits behind, until somebody ran git add by hand.
#
# Asked of the REPOSITORY rather than of the exit code, because the recovery loop treats a refused
# continue as something to try again rather than as a failure, so it can return success over a
# rebase that never finished (L184).
check "#329 and the rebase it recovered from is actually finished, not merely reported as done" \
  "[ ! -d '$UNRB/.git/rebase-merge' ] && [ ! -d '$UNRB/.git/rebase-apply' ]"
check "#329 and the clone is back on a branch, so it can send and receive again" \
  "git -C '$UNRB' symbolic-ref --short HEAD >/dev/null 2>&1"
check "#315 and it does not tell Dan to reconcile by hand" \
  "! grep -q 'reconcile by hand' <<< \"\$out_un\""
check "#315 the other Mac's entry arrived" "grep -q 'L4. four' '$UNHB/LESSONS.md'"
check "#315 and this Mac's own entry survived" "grep -q 'L5. five' '$UNHB/LESSONS.md'"
# ONCE each. A union that keeps both sides of a hunk is exactly the mechanism that can keep one of
# them twice, and a doubled entry is a duplicate number, which is the state the band mechanism
# exists to prevent.
# A LESSON CARRYING A SHORT FORM SURVIVES THE TWO-MAC MERGE, and survives it ONCE.
#
# A rule sentence too long for the index cap carries an indented `SHORT:` line, and most do, so
# this is the ordinary shape of a new lesson rather than a rare one. The dedupe above is written
# on the ENTRY line: `--union` keeps both sides of a conflicted hunk, and an entry both Macs wrote
# identically would otherwise publish a duplicate number, so identical entry lines are collapsed.
# Nothing collapses the lines UNDER an entry, which is correct for body prose and provenance, and
# is the thing to check here rather than assume: a SHORT line kept twice renders the same index
# (the generator takes the first it finds) while the lessons file quietly grows a copy per merge.
# $'...' so the SHORT line is a REAL newline and a real indent. Written with a literal backslash n
# it lands on the body's line, where a grep for its text still matches and the generator, which
# looks for the marker at the START of a line, correctly does not: three checks then pass on a
# fixture that holds nothing like a short form.
un_append "$UNHA/LESSONS.md" $'- **L6. a rule long enough that its index line would run past the cap without a short form.** body\n  SHORT: A long rule keeps its full text and the index renders a short form.'
unsync "$UNHA" "$UNA" >/dev/null 2>&1
env CLAUDE_HOME="$UNHB" SYNC_REPO="$UNRB" SYNC_NO_NOTIFY=1 bash "$SCRIPT" sync >/dev/null 2>&1
check "#315 the fixture really put the short form on its own indented line" \
  "grep -qE '^[[:space:]]+SHORT: A long rule keeps' '$UNHA/LESSONS.md'"
check "#315 a lesson written with a short form reaches the other Mac" \
  "grep -q 'L6. a rule long enough' '$UNHB/LESSONS.md'"
check "#315 and its short form travels with it" \
  "grep -q 'SHORT: A long rule keeps its full text' '$UNHB/LESSONS.md'"
check "#315 and the short form is there exactly once, not once per merge" \
  "[ \"\$(grep -c 'SHORT: A long rule keeps its full text' '$UNHB/LESSONS.md')\" = '1' ]"
check "#315 and the index on the other Mac renders the short form, not the rule" \
  "grep -q '^- L6. A long rule keeps its full text' $UNHB/LESSONS-INDEX-*.md"

check "#315 each entry is present exactly once" \
  "[ \"\$(grep -c 'L4. four' '$UNHB/LESSONS.md')\" = 1 ] && [ \"\$(grep -c 'L5. five' '$UNHB/LESSONS.md')\" = 1 ]"
check "#315 no conflict marker survives in the lessons file" \
  "! grep -q '^<<<<<<< ' '$UNHB/LESSONS.md'"
check "#315 the index is regenerated from the combined lessons" \
  "grep -q 'L4. four' $UNHB/LESSONS-INDEX-*.md && grep -q 'L5. five' $UNHB/LESSONS-INDEX-*.md"
# PUBLISHED, not merely local. The whole failure this section is about is a merge that was true of
# the live copy and never reached the repo (claude-config#312).
check "#315 and the combined file reached the repo" \
  "grep -q 'L5. five' '$UNRB/payload/LESSONS.md' && grep -q 'L4. four' '$UNRB/payload/LESSONS.md'"
# It SAYS so. A run that combined two sides and one that never conflicted would otherwise read the
# same, and the first is the one worth knowing about (L11, L98).
check "#315 and it says it combined the two sides" \
  "line_has \"\$out_un\" 'kept both' 'LESSONS\.md'"
# The gate can only see a clash while git is still stopped, so a merge rule for the lessons file
# would silently resolve it first and defeat the refusal below. Asserted on the clone that DOES
# take the index's rule, which is where such a line would be added by mistake.
check "#315 no merge rule is written for the lessons file" \
  "! grep -q 'payload/LESSONS.md merge=' '$UNRB/.git/info/attributes' 2>/dev/null"
check "#315 while the index's own rule really is there" \
  "grep -q 'payload/LESSONS-INDEX\*.md merge=ours' '$UNRB/.git/info/attributes'"

# ---- and again with the DERIVED index's own merge rule off ----
# That rule is what normally stops the index conflicting, so turning it off makes both files
# conflict at once, which is the shape that has to resolve in one pass and in the right order: the
# index is regenerated from the lessons file, so combining them the other way round renders the
# unmerged copy (claude-config#282's seam, used here for a second purpose).
UNRC="$WORK/union-repoC"; UNHC="$WORK/union-homeC"
git clone -q "$UNB" "$UNRC" 2>/dev/null; mkdir -p "$UNHC"; echo '{"hooks":{}}' > "$UNHC/settings.json"
env SYNC_DERIVED_MERGE_RULE=0 CLAUDE_HOME="$UNHC" SYNC_REPO="$UNRC" SYNC_NO_NOTIFY=1 \
  bash "$SCRIPT" pull >/dev/null 2>&1
check "#315 no merge rule is written for the lessons file, with the index rule off" \
  "! grep -q 'payload/LESSONS.md merge=' '$UNRC/.git/info/attributes' 2>/dev/null"
un_append "$UNHA/LESSONS.md" '- **L8. eight.** a second entry from Mac A'
unsync "$UNHA" "$UNA" >/dev/null 2>&1
un_append "$UNHC/LESSONS.md" '- **L9. nine.** written only on Mac C'
out_unc="$(unsync "$UNHC" "$UNRC" SYNC_DERIVED_MERGE_RULE=0)"; unc_rc=$?
dbg "#315 two sided append with the merge rule off said: $out_unc"
check "#315 the recovery carries the sync through too" "[ '$unc_rc' -eq 0 ]"
check "#315 and the recovery does not hand it to Dan either" \
  "! grep -q 'reconcile by hand' <<< \"\$out_unc\""
check "#315 the recovery keeps both sides" \
  "grep -q 'L8. eight' '$UNHC/LESSONS.md' && grep -q 'L9. nine' '$UNHC/LESSONS.md'"
check "#315 and leaves no conflict marker behind" \
  "! grep -q '^<<<<<<< ' '$UNHC/LESSONS.md'"

# ---- A GENUINE COLLISION STILL STOPS ----
# The stand down is no broader than the reason (L324). Two entries under ONE number are not two
# appended entries, they are a clash nothing downstream can read apart, and unioning them would
# publish both under that number.
UNRD="$WORK/union-repoD"; UNHD="$WORK/union-homeD"
git clone -q "$UNB" "$UNRD" 2>/dev/null; mkdir -p "$UNHD"; echo '{"hooks":{}}' > "$UNHD/settings.json"
env CLAUDE_HOME="$UNHD" SYNC_REPO="$UNRD" SYNC_NO_NOTIFY=1 bash "$SCRIPT" pull >/dev/null 2>&1
un_append "$UNHA/LESSONS.md" '- **L11. eleven.** Mac A meant this one'
unsync "$UNHA" "$UNA" >/dev/null 2>&1
un_append "$UNHD/LESSONS.md" '- **L11. eleven.** Mac D meant something else entirely'
out_und="$(unsync "$UNHD" "$UNRD")"; und_rc=$?
dbg "#315 a genuine number collision said: $out_und"
check "#315 a collision on one number is refused rather than combined" \
  "[ '$und_rc' -ne 0 ]"
check "#315 and the refusal names the number that clashed" \
  "line_has \"\$out_und\" 'L11' 'LESSONS\.md'"
check "#315 and nothing was published holding the number twice" \
  "[ \"\$(grep -c 'L11\\.' '$UNRD/payload/LESSONS.md' 2>/dev/null || echo 0)\" -le 1 ]"

section "== a merge that never reached the repo is not a successful sync (claude-config#312) =="
# On 2026-09-04 a reconcile merged LESSONS.md and printed both "nothing was dropped" and
# "Synced (sent local changes, pulled remote)". Both sentences were true ABOUT THE LIVE COPY under
# ~/.claude, which held 472 lessons, while the copy committed in the repo held 468: four entries
# existed on that one machine only, so the other Mac would never have received them and an
# overwrite of the live file would have destroyed them.
#
# The mechanism is not a bug in the merge, it is the ORDER. Staging holds back a path this Mac has
# not applied yet, so the local entry is not published; the pull then brings the other Mac's
# version; and the apply merges the two into the LIVE file, which nothing sends. The run that
# merges cannot say whether its merge reached the repo, and it reported success either way (L3,
# L98).
unset SYNC_NO_GIT
MPB="$WORK/mpub-bare.git"; git init -q --bare "$MPB"
MPA="$WORK/mpub-repoA"; git clone -q "$MPB" "$MPA" 2>/dev/null
MPHA="$WORK/mpub-homeA"; mkdir -p "$MPHA"
echo '{"hooks":{}}' > "$MPHA/settings.json"
printf '# rules\n@LESSONS.md\n@LESSONS-INDEX.md\n' > "$MPHA/CLAUDE.md"
printf '# Lessons\n\n## Proof over green\n\n- **L1. one.** body one\n\n## Data safety\n\n- **L2. two.** body two\n' > "$MPHA/LESSONS.md"
mpsync(){ local h="$1" r="$2"; shift 2; env CLAUDE_HOME="$h" SYNC_REPO="$r" SYNC_NO_NOTIFY=1 "$@" bash "$SCRIPT" sync 2>&1; }
mpsync "$MPHA" "$MPA" >/dev/null 2>&1
MPRB="$WORK/mpub-repoB"; MPHB="$WORK/mpub-homeB"
git clone -q "$MPB" "$MPRB" 2>/dev/null; mkdir -p "$MPHB"; echo '{"hooks":{}}' > "$MPHB/settings.json"
env CLAUDE_HOME="$MPHB" SYNC_REPO="$MPRB" SYNC_NO_NOTIFY=1 bash "$SCRIPT" pull >/dev/null 2>&1
check "#312 both Macs start from the same published lessons" "grep -q 'L2. two' '$MPHB/LESSONS.md'"

# The other Mac publishes, and this clone RECEIVES that commit without applying it, which is the
# state unapplied_paths exists to describe: the payload has moved and this Mac's config has not.
# It is what makes staging hold this Mac's own edit back, and holding it back is the whole
# mechanism. Reached the same way the tool reaches it, by moving the clone's head, rather than
# through a seam: any run whose apply does not follow its pull leaves exactly this.
printf -- '- **L4. four.** written only on Mac A\n' >> "$MPHA/LESSONS.md"
mpsync "$MPHA" "$MPA" >/dev/null 2>&1
mp_applied_before="$(cat "$MPRB/.last-applied" 2>/dev/null || true)"
git -C "$MPRB" pull -q --rebase origin "$(git -C "$MPRB" symbolic-ref --short HEAD)" 2>/dev/null || true
check "#312 the clone really did receive a commit it has not applied" \
  "[ -n \"\$mp_applied_before\" ] && [ \"\$mp_applied_before\" != \"\$(git -C '$MPRB' rev-parse HEAD)\" ]"
python3 - "$MPHB/LESSONS.md" <<'MP_PY'
import sys
p = sys.argv[1]
t = open(p).read()
old = "- **L1. one.** body one\n"
assert t.count(old) == 1
open(p, "w").write(t.replace(old, old + "- **L5. five.** written only on Mac B\n"))
MP_PY
out_mp="$(mpsync "$MPHB" "$MPRB")"; mp_rc=$?
dbg "#312 the reconcile said: $out_mp"
check "#312 the reconcile completes" "[ '$mp_rc' -eq 0 ]"
# The state the incident left, asserted from both sides. The live copy holding everything is
# exactly what made the old message truthful and useless.
check "#312 the live copy holds both Macs' entries" \
  "grep -q 'L4. four' '$MPHB/LESSONS.md' && grep -q 'L5. five' '$MPHB/LESSONS.md'"
check "#312 and so does the copy committed in the repo" \
  "grep -q 'L5. five' '$MPRB/payload/LESSONS.md'"
# The index travels in the SAME commit. It used to sit in three states at once, so the index the
# other Mac loads named a shorter list than the file beside it.
check "#312 the published index lists the merged entry too" \
  "grep -q 'L5. five' $MPRB/payload/LESSONS-INDEX-*.md"
check "#312 the index and the lessons file were committed together" \
  "[ -z \"\$(git -C '$MPRB' status --porcelain -- payload)\" ]"
# And it reached the SHARED repo, not just this clone: the other Mac reads that one. Read into a
# variable first: a producer piped into `grep -q` is a short circuiting pipeline, and under
# pipefail the producer being killed fails the whole check (L183).
mp_origin="$(git -C "$MPRB" show "origin/$(git -C "$MPRB" symbolic-ref --short HEAD):payload/LESSONS.md" 2>/dev/null || true)"
check "#312 the merged entry reached the shared repo" \
  "grep -q 'L5. five' <<< \"\$mp_origin\""
check "#312 and the run says the merge was published" \
  "line_has \"\$out_mp\" 'published' 'LESSONS\.md'"
check "#312 and still reports the sync as done" "grep -q '^Synced' <<< \"\$out_mp\""

# ---- THE REFUSAL ----
# A merge that could NOT be published must not be reported as a sync that worked, which is the
# whole of this issue. Reached through a real path rather than a seam: a file already holding one
# number twice is held back by the publish gate, so the merged entries genuinely cannot travel.
MPRC="$WORK/mpub-repoC"; MPHC="$WORK/mpub-homeC"
git clone -q "$MPB" "$MPRC" 2>/dev/null; mkdir -p "$MPHC"; echo '{"hooks":{}}' > "$MPHC/settings.json"
env CLAUDE_HOME="$MPHC" SYNC_REPO="$MPRC" SYNC_NO_NOTIFY=1 bash "$SCRIPT" pull >/dev/null 2>&1
printf -- '- **L6. six.** a second entry from Mac A\n' >> "$MPHA/LESSONS.md"
mpsync "$MPHA" "$MPA" >/dev/null 2>&1
python3 - "$MPHC/LESSONS.md" <<'MP_PY2'
import sys
p = sys.argv[1]
t = open(p).read()
old = "- **L1. one.** body one\n"
assert t.count(old) == 1
open(p, "w").write(t.replace(old, old + "- **L7. seven.** written on Mac C\n- **L7. seven again.** and the same number twice\n"))
MP_PY2
out_mpc="$(mpsync "$MPHC" "$MPRC")"; mpc_rc=$?
dbg "#312 a merge that cannot be published said: $out_mpc"
check "#312 a merge that could not be published is not reported as a done sync" \
  "! grep -q '^Synced' <<< \"\$out_mpc\""
check "#312 and it says which file did not reach the repo" \
  "line_has \"\$out_mpc\" 'did NOT reach' 'LESSONS\.md'"
check "#312 and the run exits non-zero so the watcher can see it" "[ '$mpc_rc' -ne 0 ]"
# Nothing of the operator's was destroyed to produce that refusal. Asserted on the entry TEXT
# rather than its number: the collision settling legitimately renumbers this Mac's unsent entry, so
# a check on the number would go red on the merge working correctly (L103).
check "#312 the merged entries are still on this Mac" \
  "grep -q 'six\.\*\* a second entry from Mac A' '$MPHC/LESSONS.md' && grep -q 'written on Mac C' '$MPHC/LESSONS.md'"
# And the refusal is about the file, not about a number that happens to be free: the number it
# names is the one actually used twice in the file it names.
check "#312 the refusal names the file that was held back" \
  "line_has \"\$out_mpc\" 'did NOT reach' 'LESSONS\.md \\(L[0-9]'"

# ---- NO REGRESSION ON THE ORDINARY RUN ----
# A reconcile that merged nothing must be unaffected: it says what it always said, and says nothing
# about publishing a merge that never happened (L11).
out_mpq="$(mpsync "$MPHB" "$MPRB")"
dbg "#312 a reconcile with nothing merged said: $out_mpq"
check "#312 a reconcile with nothing to merge still reports the sync as done" \
  "grep -q '^Synced' <<< \"\$out_mpq\""
check "#312 and says nothing about publishing a merge" \
  "! grep -q 'did NOT reach' <<< \"\$out_mpq\""

section "== abandoned scratch is reclaimed unasked, and a killed run leaves a trace (claude-config#314) =="
# status reported 73 abandoned scratch directories holding 43 MB, every one belonging to a run
# killed before it could clean up after itself, and told the reader to type a command. Nothing did,
# so the count only grew while reading as routine noise, and a report whose remedy is always a
# manual command is one people stop reading (L36).
#
# claude-config#251 had already put a daily sweep in the watch daemon, and it never fired. Its
# clock was a variable set to "now" when the loop STARTED, held in memory only, and the daemon is
# restarted every time claude-sync itself changes, which here is most days. A twenty four hour
# timer that restarts more often than daily never reaches its own deadline (L169, L175). So the
# cadence is a stamp on disk that a restart cannot reset, and it is read by every mutating run
# rather than by the daemon alone, so a Mac with no watcher reclaims its scratch too.
RSR="$WORK/reap-root"; RSH="$WORK/reap-home"; RSP="$WORK/reap-repo"
mkdir -p "$RSR/claude-sync" "$RSH" "$RSP/payload"; echo '{"hooks":{}}' > "$RSH/settings.json"
# A run of a MUTATING command, which is where a run leaves scratch. status is asked separately
# below and must not reclaim anything.
rs_run(){ env SYNC_SCRATCH_ROOT="$RSR" CLAUDE_HOME="$RSH" SYNC_REPO="$RSP" SYNC_NO_GIT=1 SYNC_NO_NOTIFY=1 "$@" bash "$SCRIPT" pull 2>&1; }
rs_plant(){   # $1 = name  $2 = age in seconds
  : > "$RSR/claude-sync/$1"
  touch -t "$(date -v "-$2S" '+%Y%m%d%H%M.%S' 2>/dev/null || date -d "-$2 seconds" '+%Y%m%d%H%M.%S')" "$RSR/claude-sync/$1"
}
# Older than the sweep's own threshold, and younger than it, so this measures the age rule rather
# than "everything in the directory went".
rs_plant claude-sync-work.OLD 99999
rs_plant claude-sync-work.YOUNG 5
rs_run >/dev/null 2>&1
check "#314 a mutating run reclaims scratch old enough to be abandoned" \
  "[ ! -e '$RSR/claude-sync/claude-sync-work.OLD' ]"
check "#314 and leaves scratch too young to be" \
  "[ -e '$RSR/claude-sync/claude-sync-work.YOUNG' ]"
check "#314 the cadence is written down where a restart cannot reset it" \
  "[ -f '$RSR/claude-sync/.last-reap' ]"

# THE DURABLE CLOCK, which is the whole of the defect. A second run is a different process with a
# different memory, and it must READ the stamp rather than start its own twenty four hours.
rs_plant claude-sync-work.OLD2 99999
rs_run >/dev/null 2>&1
check "#314 a second run inside the interval does not sweep again" \
  "[ -e '$RSR/claude-sync/claude-sync-work.OLD2' ]"
# And once the stamp is old, the very next run sweeps, whatever happened in between.
touch -t "$(date -v-3d '+%Y%m%d%H%M.%S' 2>/dev/null || date -d '-3 days' '+%Y%m%d%H%M.%S')" "$RSR/claude-sync/.last-reap"
rs_run >/dev/null 2>&1
check "#314 and once the stamp is old the next run sweeps" \
  "[ ! -e '$RSR/claude-sync/claude-sync-work.OLD2' ]"

# status is an INSPECTION and must not remove anything, however overdue the sweep is (L206). It is
# the command somebody runs to look around, and a look that deletes is the defect that rule names.
rs_plant claude-sync-work.SEEN 99999
touch -t "$(date -v-3d '+%Y%m%d%H%M.%S' 2>/dev/null || date -d '-3 days' '+%Y%m%d%H%M.%S')" "$RSR/claude-sync/.last-reap"
out_rs="$(env SYNC_SCRATCH_LEGACY_EVERY=0 SYNC_SCRATCH_ROOT="$RSR" CLAUDE_HOME="$RSH" SYNC_REPO="$RSP" SYNC_NO_GIT=1 SYNC_NO_NOTIFY=1 bash "$SCRIPT" status 2>&1)"
dbg "#314 status over overdue scratch said: $(printf '%s' "$out_rs" | tr '\n' '|')"
check "#314 status removes nothing, however overdue the sweep is" \
  "[ -e '$RSR/claude-sync/claude-sync-work.SEEN' ]"
check "#314 and still reports what it found" \
  "line_has \"\$out_rs\" 'abandoned' 'older than'"

# ---- WHAT THE KILLED RUNS WERE DOING ----
# 73 of them is a signal about the tool rather than about the temp folder, and the scratch is the
# only surviving evidence of each one. A count alone cannot be acted on; the command each dead run
# was executing can be (L148, L114).
rs_plant claude-sync-run.KILLED 99999
printf '2026-09-01T02:03:04\t4242\tsync\n' > "$RSR/claude-sync/claude-sync-run.KILLED"
touch -t "$(date -v-2d '+%Y%m%d%H%M.%S' 2>/dev/null || date -d '-2 days' '+%Y%m%d%H%M.%S')" "$RSR/claude-sync/claude-sync-run.KILLED"
out_rs2="$(env SYNC_SCRATCH_LEGACY_EVERY=0 SYNC_SCRATCH_ROOT="$RSR" CLAUDE_HOME="$RSH" SYNC_REPO="$RSP" SYNC_NO_GIT=1 SYNC_NO_NOTIFY=1 bash "$SCRIPT" status 2>&1)"
dbg "#314 status over a killed run's note said: $(printf '%s' "$out_rs2" | tr '\n' '|')"
check "#314 the report says what the killed runs were doing" \
  "line_has \"\$out_rs2\" 'were running' 'sync'"
# A run that FINISHES leaves no note, or the trace becomes the litter it exists to explain.
RSR2="$WORK/reap-root2"; mkdir -p "$RSR2"
env SYNC_SCRATCH_ROOT="$RSR2" CLAUDE_HOME="$RSH" SYNC_REPO="$RSP" SYNC_NO_GIT=1 SYNC_NO_NOTIFY=1 bash "$SCRIPT" pull >/dev/null 2>&1
check "#314 a run that finishes leaves no note behind" \
  "[ -z \"\$(ls -A '$RSR2/claude-sync' 2>/dev/null | grep '^claude-sync-run\\.' || true)\" ]"
# THE CONTROL, and it is the one that matters. Without it the whole trace could be inert and the
# check above would still pass, because a directory with no notes in it and a tool that writes none
# look identical (L1, L98, L159). Watched through a named seam rather than by racing a real kill
# against a run that takes milliseconds.
RSR3="$WORK/reap-root3"; mkdir -p "$RSR3"
out_rs3="$(env SYNC_SCRATCH_NOTE_ECHO=1 SYNC_SCRATCH_ROOT="$RSR3" CLAUDE_HOME="$RSH" SYNC_REPO="$RSP" SYNC_NO_GIT=1 SYNC_NO_NOTIFY=1 bash "$SCRIPT" pull 2>&1)"
dbg "#314 a run reported its own note: $(printf '%s' "$out_rs3" | grep SCRATCH-NOTE || true)"
check "#314 a run really does write a note while it runs" \
  "line_has \"\$out_rs3\" 'SCRATCH-NOTE' 'claude-sync-run\.'"
# And it says what the run was DOING, which is the whole point of keeping it.
check "#314 and the note names the command the run was executing" \
  "line_has \"\$out_rs3\" 'SCRATCH-NOTE' ' pull\$'"
check "#314 and that note is gone once the run finishes" \
  "[ -z \"\$(ls -A '$RSR3/claude-sync' 2>/dev/null | grep '^claude-sync-run\.' || true)\" ]"
check "#314 the run really did use that scratch root" \
  "[ -d '$RSR2/claude-sync' ]"

section "== a clone holding what the shared repo lacks is named as that, not as a fetch (claude-config#359) =="
# The line this replaces read: "the checkout at <dir> is on a commit this clone has never seen
# (<sha>), so how far behind it is cannot be answered from here. Run 'git -C <dir> fetch' there."
#
# Both halves were wrong, and both were measured on 2026-09-10 with two real clones rather than
# reasoned about. The remedy names the WRONG CLONE: the missing object is in THIS clone, and a
# fetch in the other one leaves it exactly as missing, so somebody who runs the command watches
# the same line come back (L111). And "cannot be answered" is not true where this runs.
# report_other_clones_position is called from do_pull and from nowhere else, AFTER this clone has
# pulled its own remote, so a commit still missing at that point is a commit the SHARED REPO does
# not have: the other clone is holding work nobody pushed. That is a finding, and a more alarming
# one than being behind, and it was being reported as a question that could not be answered (L11).
#
# Found on the live machine: ~/claude-config-sync, the clone the scheduled sync runs from, was
# four commits ahead and twenty seven behind, and had been printing that line all day.
unset SYNC_NO_GIT
OC_BARE="$WORK/otherclone-bare.git"; git init -q --bare "$OC_BARE"
OC_A="$WORK/otherclone-A"; git clone -q "$OC_BARE" "$OC_A" 2>/dev/null
OC_HA="$WORK/otherclone-homeA"; mkdir -p "$OC_HA/hooks"
OC_REG="$WORK/otherclone-registry"
OC_AGENTS="$WORK/otherclone-agents"; mkdir -p "$OC_AGENTS"
sh_settings "$OC_HA" "__CLAUDE_HOME__/hooks/alpha.sh"
printf '#!/usr/bin/env bash\n' > "$OC_HA/hooks/alpha.sh"
CLAUDE_HOME="$OC_HA" SYNC_REPO="$OC_A" SYNC_NO_NOTIFY=1 bash "$SCRIPT" sync >/dev/null 2>&1
OC_B="$WORK/otherclone-B"; git clone -q "$OC_BARE" "$OC_B" 2>/dev/null
printf '%s\n' "$OC_B" > "$OC_REG"

oc_pull(){
  CLAUDE_HOME="$OC_HA" SYNC_REPO="$OC_A" SYNC_CLONE_REGISTRY="$OC_REG" \
  SYNC_LAUNCHAGENTS="$OC_AGENTS" SYNC_NO_NOTIFY=1 bash "$SCRIPT" pull 2>&1
}

# The fixture is real: B is a clone of the same bare repo A pushes to.
check "#359 the second clone really is a checkout of the same repo" \
  "[ -e '$OC_B/.git' ] && [ -n \"\$(git -C '$OC_B' rev-parse HEAD 2>/dev/null)\" ]"

# 1. LEVEL. Nothing is said about it, or every run carries a line about a clone that is fine.
out_oc0="$(oc_pull)"
check "#359 a clone level with the shared repo is not reported on" \
  "out_lacks \"\$out_oc0\" 'otherclone-B'"

# 2. BEHIND. The existing reading, kept: this is the case the whole reporter exists for, and it
#    must survive the change or the fix has traded one blind spot for another (L159).
sh_settings "$OC_HA" "__CLAUDE_HOME__/hooks/alpha.sh" "__CLAUDE_HOME__/hooks/beta.sh"
printf '#!/usr/bin/env bash\n' > "$OC_HA/hooks/beta.sh"
CLAUDE_HOME="$OC_HA" SYNC_REPO="$OC_A" SYNC_NO_NOTIFY=1 bash "$SCRIPT" sync >/dev/null 2>&1
out_oc1="$(oc_pull)"
check "#359 a clone that is merely behind is still told how far behind" \
  "grep -qE 'commit\(s\) behind' <<< \"\$out_oc1\""
check "#1198 and a clone on main is still told to pull, the remedy that reaches main" \
  "grep -qF \"otherclone-B pull\" <<< \"\$out_oc1\""

# 2b. A REGISTERED WORKTREE (claude-config#402). The reporter recognised a checkout by a `.git`
#     DIRECTORY, and in a git worktree `.git` is a file, so a worktree that had registered itself
#     was reported as gone and sent its reader to forget a checkout that is sitting right there.
#     Behind, like the clone above, so the control is the same answer the clone gets (L159).
OC_WT="$WORK/otherclone-worktree"
git -C "$OC_B" worktree add -q --detach "$OC_WT" >/dev/null 2>&1
printf '%s\n%s\n' "$OC_B" "$OC_WT" > "$OC_REG"
check "#402 the worktree fixture really is a worktree, with .git a file" \
  "[ -f '$OC_WT/.git' ] && [ -n \"\$(git -C '$OC_WT' rev-parse HEAD 2>/dev/null)\" ]"
out_oc1w="$(oc_pull)"
check "#402 a registered worktree is not reported as gone" \
  "out_lacks \"\$out_oc1w\" 'not there any more'"
check "#402 and is told how far behind it is, as a clone would be" \
  "grep -qE 'otherclone-worktree is [0-9]+ commit\(s\) behind' <<< \"\$out_oc1w\""
# A pull in a worktree on no branch fails outright, so it is never the remedy offered (#1198).
check "#1198 a worktree on no branch is not told to pull" \
  "out_lacks \"\$out_oc1w\" \"otherclone-worktree pull\""

# 2c. A WORKTREE ON A FEATURE BRANCH (claude-config#1198). The warning told every checkout behind
#     main to pull, and in a worktree on a feature branch a pull updates that branch from its own
#     upstream and never reaches main, so the remedy changed nothing (L111). Measured 2026-10-14:
#     an agent worktree whose PR had merged as #1114, reported 56 behind and told to pull.
OC_FB="$WORK/otherclone-feature"
git -C "$OC_B" worktree add -q -b fix/77-done "$OC_FB" >/dev/null 2>&1
git -C "$OC_FB" -c user.email=t@t.t -c user.name=t commit -q --allow-empty -m "the feature" >/dev/null 2>&1
# Pushed, as every branch with a PR is, so the shared repo has its commit and the case reached is
# the one about the branch, not the one about work nobody pushed.
git -C "$OC_FB" push -q origin fix/77-done >/dev/null 2>&1
printf '%s\n' "$OC_FB" > "$OC_REG"
OC_GH="$WORK/otherclone-gh"
cat > "$OC_GH" <<'GHSTUB'
#!/usr/bin/env bash
[ -z "${OC_GH_CALLS:-}" ] || printf '%s\n' "$*" >> "$OC_GH_CALLS"
[ -n "${OC_GH_FAIL:-}" ] && { echo "gh: simulated failure" >&2; exit 1; }
cat "$OC_GH_MERGED"
GHSTUB
chmod +x "$OC_GH"
OC_GH_MERGED="$WORK/otherclone-merged.tsv"
printf 'fix/77-done\t%s\t77\n' "$(git -C "$OC_FB" rev-parse HEAD)" > "$OC_GH_MERGED"

out_fb1="$(OC_GH_MERGED="$OC_GH_MERGED" SYNC_GH="$OC_GH" oc_pull)"
# The fixture really is the case: after that pull the shared repo holds the branch's commit, and
# the worktree is behind main.
check "#1198 the feature worktree's commit reached the shared repo" \
  "git -C '$OC_A' cat-file -e \"\$(git -C '$OC_FB' rev-parse HEAD)^{commit}\""
check "#1198 and the worktree is behind main" \
  "[ \"\$(git -C '$OC_A' rev-list --count \"\$(git -C '$OC_FB' rev-parse HEAD)..HEAD\")\" -gt 0 ]"
check "#1198 a worktree whose PR merged is called finished, naming the PR" \
  "grep -qE 'otherclone-feature is on fix/77-done, whose PR #77 has merged' <<< \"\$out_fb1\""
check "#1198 and is given the command that removes it" \
  "grep -qF \"worktree remove $OC_FB\" <<< \"\$out_fb1\""
check "#1198 and a finished worktree is never told to pull" \
  "out_lacks \"\$out_fb1\" \"otherclone-feature pull\""

: > "$OC_GH_MERGED"
out_fb2="$(OC_GH_MERGED="$OC_GH_MERGED" SYNC_GH="$OC_GH" oc_pull)"
check "#1198 a worktree whose PR has not merged is still told how far behind it is" \
  "grep -qE 'otherclone-feature is [0-9]+ commit\(s\) behind' <<< \"\$out_fb2\""
check "#1198 and that it is on its own branch, so a pull would not bring main in" \
  "grep -qF 'on fix/77-done' <<< \"\$out_fb2\""
check "#1198 and is given a rebase onto main rather than a pull" \
  "grep -qE \"git -C $OC_FB rebase origin/\" <<< \"\$out_fb2\""
check "#1198 and an unfinished one is never told to pull either" \
  "out_lacks \"\$out_fb2\" \"otherclone-feature pull\""

out_fb3="$(OC_GH_FAIL=1 OC_GH_MERGED="$OC_GH_MERGED" SYNC_GH="$OC_GH" oc_pull)"
check "#1198 a PR state that cannot be read is said, never guessed" \
  "grep -qF 'whether its PR has merged could not be read' <<< \"\$out_fb3\""
check "#1198 and it is still never told to pull" \
  "out_lacks \"\$out_fb3\" \"otherclone-feature pull\""

OC_CALLS="$WORK/otherclone-gh-calls"; : > "$OC_CALLS"
oc_fb_pull(){ OC_GH_CALLS="$OC_CALLS" OC_GH_MERGED="$OC_GH_MERGED" SYNC_GH="$OC_GH" oc_pull; }
printf 'fix/77-done\t%s\t77\n' "$(git -C "$OC_FB" rev-parse HEAD)" > "$OC_GH_MERGED"
out_fb4="$(oc_fb_pull)"
check "#5757 over the allowance floor the merged list is asked for once" \
  "[ \"\$(grep -c '^pr list --state merged' '$OC_CALLS')\" = 1 ] && grep -qF 'whose PR #77 has merged' <<< \"\$out_fb4\""
OC_ALLOWANCE="$WORK/otherclone-allowance"; mkdir -p "$OC_ALLOWANCE"
printf '9999999999\tthe graphql allowance has 100 of 5000 left this hour\n' > "$OC_ALLOWANCE/gh-allowance-stop.oc-stopped"
: > "$OC_CALLS"
out_fb5="$(GHA_RUN=oc-stopped GH_ALLOWANCE_STATE_DIR="$OC_ALLOWANCE" oc_fb_pull)"
check "#5757 under the allowance floor the merged list is not asked for" \
  "[ \"\$(grep -c '^pr list' '$OC_CALLS')\" = 0 ]"
check "#5757 and the notice says whether the PR merged could not be read" \
  "grep -qF 'whether its PR has merged could not be read' <<< \"\$out_fb5\""
git -C "$OC_B" worktree remove --force "$OC_FB" >/dev/null 2>&1
printf '%s\n' "$OC_B" > "$OC_REG"

# 3. HOLDING WORK NOBODY PUSHED. The case that was being reported as unanswerable.
git -C "$OC_B" config user.email t@t.t; git -C "$OC_B" config user.name t
mkdir -p "$OC_B/payload"
printf 'only here\n' > "$OC_B/payload/local-only.txt"
git -C "$OC_B" add payload/local-only.txt >/dev/null 2>&1
git -C "$OC_B" commit -qm "a commit nobody pushed" >/dev/null 2>&1
# The condition really holds: A cannot see B's commit even after A has pulled.
CLAUDE_HOME="$OC_HA" SYNC_REPO="$OC_A" SYNC_NO_NOTIFY=1 bash "$SCRIPT" pull >/dev/null 2>&1
check "#359 the fixture really puts a commit beyond the shared repo's reach" \
  "! git -C '$OC_A' cat-file -e \"\$(git -C '$OC_B' rev-parse HEAD)^{commit}\" 2>/dev/null"

out_oc2="$(oc_pull)"
check "#359 the clone is named as holding work that was never pushed" \
  "grep -qE 'not been pushed|nobody pushed|the shared repo does not have' <<< \"\$out_oc2\""
check "#359 and the clone it names is the one holding it" \
  "grep -qF 'otherclone-B' <<< \"\$out_oc2\""
# The measured no-op: a fetch in that clone leaves the object exactly as missing, so telling
# somebody to run one is telling them to watch the same line come back (L111).
check "#359 it does not send anybody to fetch in the clone that already has the commit" \
  "out_lacks \"\$out_oc2\" \"fetch\" i"
# And it must not claim the question cannot be answered, because here it can.
check "#359 it does not report an answerable state as unanswerable" \
  "out_lacks \"\$out_oc2\" 'cannot be answered'"

# The PRECONDITION the messages above rest on, enforced rather than trusted to a comment (L407).
# Every one of them claims the shared repo's position is already known, which is only true because
# this runs after the pull. A caller added before it, or a second caller anywhere else, would make
# each message assert something it had not measured, and no behavioural test would see it because
# the fixtures would still be arranged correctly (L11).
OC_CALLERS="$(grep -c '^  report_other_clones_position$' "$SCRIPT" 2>/dev/null || echo 0)"
check "#359 the reporter has exactly one caller" "[ \"$OC_CALLERS\" = 1 ]"
# Captured into a variable and compared, never piped into a quiet grep: a producer feeding a
# consumer that leaves on its first match dies of SIGPIPE, and under `set -o pipefail` the
# pipeline reports a failure that never happened (L183).
OC_ORDER="$(awk '/^do_pull\(\)\{/{inp=1} inp&&/pull_from_repo_or_die/{pulled=NR} inp&&/^  report_other_clones_position$/{print (pulled>0 && NR>pulled) ? "yes" : "no"; exit}' "$SCRIPT")"
check "#359 and that caller runs after this clone has pulled" "[ \"$OC_ORDER\" = yes ]"

section "== a clone older than the config it just received is named at the apply (claude-config#379) =="
# The payload and the tool travel separately. The payload reaches a Mac through an apply, while
# each clone of the tool updates when that clone next pulls, so an apply can install a hook calling
# a command the deployed copy does not have. Measured 2026-09-11: a hook calling
# `claude-sync lesson-faults` met a clone answering "unknown command", read that as a verdict about
# the lesson, and blocked the edit saying the file could not publish, which is a claim it never
# measured (L11, L640).
#
# Said at the APPLY, which is the moment the mismatch is created and the only moment anybody is
# looking at it, rather than at run time days later about something else.
SCB="$WORK/synccmd-bare.git"; git init -q --bare -b main "$SCB"
SCR="$WORK/synccmd-repo"; git clone -q "$SCB" "$SCR" 2>/dev/null
git -C "$SCR" checkout -q -b main 2>/dev/null || true
mkdir -p "$SCR/payload/hooks"
printf '#!/bin/sh\n' > "$SCR/payload/hooks/keep.sh"
# The hook ARRIVES with the config, which is the real shape: an apply installs it, and the clone it
# will call has not caught up. Written into the payload rather than only into the live home,
# because the apply mirrors the payload over the home and would delete a hook that exists only
# there, which is what the first version of this fixture did.
printf '#!/usr/bin/env bash\nsync="$clone/claude-sync"\nout="$("$sync" lesson-faults 2>&1)"\n' > "$SCR/payload/hooks/needs-it.sh"
echo '{"hooks":{}}' > "$SCR/payload/settings.hooks.json"
git -C "$SCR" add -A
git -C "$SCR" -c user.name=t -c user.email=t@e commit -q -m seed
git -C "$SCR" push -q -u origin main
SCH="$WORK/synccmd-home"; mkdir -p "$SCH/hooks"
echo '{"hooks":{}}' > "$SCH/settings.json"

# An OLD clone: a claude-sync whose dispatch predates the command. Registered, so the apply finds it.
SCOLD="$WORK/synccmd-oldclone"; mkdir -p "$SCOLD"
printf '%s\n' '#!/usr/bin/env bash' 'cmd="${1:-help}"' 'case "$cmd" in' '  pull) ;;' '  status) ;;' '  *) echo "unknown command" >&2; exit 1 ;;' 'esac' > "$SCOLD/claude-sync"
chmod +x "$SCOLD/claude-sync"
SCREG="$WORK/synccmd-clones"; printf '%s\n' "$SCOLD" > "$SCREG"

out_sc="$(CLAUDE_HOME="$SCH" SYNC_REPO="$SCR" SYNC_CLONE_REGISTRY="$SCREG" SYNC_NO_NOTIFY=1 SYNC_NO_HOOK_TESTS=1 bash "$SCRIPT" pull 2>&1 || true)"
dbg "#379 pull with an old clone registered: $out_sc"
check "#379 the apply names a clone missing a command the hooks call" \
  "line_has \"\$out_sc\" 'lesson-faults' '$SCOLD'"
check "#379 and gives the command that updates it" \
  "line_has \"\$out_sc\" '$SCOLD' 'pull'"

# The control. A clone that HAS everything says nothing, or the line is on every apply and stops
# being read (L36, L104).
SCREG2="$WORK/synccmd-clones2"; printf '%s\n' "$(dirname "$SCRIPT")" > "$SCREG2"
out_sc2="$(CLAUDE_HOME="$SCH" SYNC_REPO="$SCR" SYNC_CLONE_REGISTRY="$SCREG2" SYNC_NO_NOTIFY=1 SYNC_NO_HOOK_TESTS=1 bash "$SCRIPT" pull 2>&1 || true)"
check "#379 a clone that has every command is not named" \
  "! grep -q 'does not have the command' <<< \"\$out_sc2\""

section "== a clone that has stopped sending says so (claude-config#360) =="
# Measured on the live machine 2026-09-10: ~/claude-config-sync, the clone the change watcher and
# the receive timer both run from, held four commits stamped 12:44 to 17:02 that never reached the
# shared repo, and its own .last-sent read 23:10 the previous night. Twenty hours, and nothing
# raised it. The stamp was CORRECT, which is the point: record_sent_if_shipped writes it only when
# a run held work and ended level, so it honestly said no send had landed. A number recorded and
# never spoken is not a detector (L357), and a background job that stops working silently is what
# L13 exists to forbid.
#
# The push is made to FAIL deterministically with a pre-receive hook on the bare repo, rather than
# by racing a second pusher, so what is under test is the reporting rather than a timing window.
unset SYNC_NO_GIT
ST_BARE="$WORK/stuck-bare.git"; git init -q --bare "$ST_BARE"
ST_R="$WORK/stuck-repo"; git clone -q "$ST_BARE" "$ST_R" 2>/dev/null
ST_H="$WORK/stuck-home"; mkdir -p "$ST_H/hooks"
sh_settings "$ST_H" "__CLAUDE_HOME__/hooks/alpha.sh"
printf '#!/usr/bin/env bash\n' > "$ST_H/hooks/alpha.sh"
# One send that WORKS, so the clone has an upstream and a real stamp to age.
CLAUDE_HOME="$ST_H" SYNC_REPO="$ST_R" SYNC_NO_NOTIFY=1 bash "$SCRIPT" sync >/dev/null 2>&1
check "#360 the fixture clone really sent once to begin with" \
  "[ -s '$ST_R/.last-sent' ]"

# From here the remote refuses everything.
printf '#!/bin/sh\nexit 1\n' > "$ST_BARE/hooks/pre-receive"
chmod +x "$ST_BARE/hooks/pre-receive"

st_send(){ CLAUDE_HOME="$ST_H" SYNC_REPO="$ST_R" SYNC_NO_NOTIFY=1 bash "$SCRIPT" send 2>&1; }

# New work this Mac is holding, which the remote will not take.
printf '#!/usr/bin/env bash\n# beta\n' > "$ST_H/hooks/beta.sh"
sh_settings "$ST_H" "__CLAUDE_HOME__/hooks/alpha.sh" "__CLAUDE_HOME__/hooks/beta.sh"

# 1. A send that has JUST failed is not an alarm. The remote moving under a run is ordinary and
#    self healing, and speaking on every one of those is the noise that gets the whole surface
#    ignored (L36). The window is left at its shipped default here, so what is measured is the
#    real threshold rather than the seam.
out_st1="$(st_send)"
check "#360 the fixture is really holding work the remote refused" \
  "[ \"\$(git -C '$ST_R' rev-list --count '@{upstream}..HEAD' 2>/dev/null)\" != 0 ]"
check "#360 a send that has only just failed does not raise an alarm" \
  "out_lacks \"\$out_st1\" 'has not sent' i"

# 2. STUCK. The same held work, with the window driven to zero rather than by waiting for two
#    hours of real time to pass (L290).
out_st2="$(SYNC_SEND_STUCK_AFTER=0 st_send)"
check "#360 a clone that has been holding work past the window says so" \
  "grep -qiE 'has not sent' <<< \"\$out_st2\""
check "#360 and it says how much is waiting" \
  "grep -qE '[0-9]+ commit' <<< \"\$out_st2\""
check "#360 and it names how to see what is waiting" \
  "grep -qF '@{upstream}..HEAD' <<< \"\$out_st2\""
# It may claim only what it measured (L11). The count comes from @{upstream}, which is this
# clone's own record of the remote and is as current as its last fetch, so this cannot assert what
# the shared repo does or does not contain. It fires hardest when a send just failed, which is
# exactly when that record is most likely to be stale.
check "#360 it does not claim what the shared repo contains" \
  "out_lacks \"\$out_st2\" 'not in the shared repo'"
check "#360 and it says what the reading was taken against" \
  "grep -qiE 'last fetch|its own record' <<< \"\$out_st2\""

# 3. WHICH CLOCK. It reads the age of the oldest thing WAITING, never the age of the send stamp.
#    Those differ exactly where it matters: a clone that has never sent at all has no stamp to age
#    and is the one most likely to be stuck. A fresh stamp must not silence a real backlog.
date +%s > "$ST_R/.last-sent"
out_st_clock="$(SYNC_SEND_STUCK_AFTER=0 st_send)"
check "#360 a fresh send stamp does not silence work that is still waiting" \
  "grep -qiE 'has not sent' <<< \"\$out_st_clock\""
rm -f "$ST_R/.last-sent"
out_st_nostamp="$(SYNC_SEND_STUCK_AFTER=0 st_send)"
check "#360 and a clone with no send stamp at all is still judged" \
  "grep -qiE 'has not sent' <<< \"\$out_st_nostamp\""

# 4. IDLE IS NOT STUCK. A run holding nothing must never say this, whatever the window (L11).
ST_IDLE_R="$WORK/stuck-idle-repo"; git clone -q "$ST_BARE" "$ST_IDLE_R" 2>/dev/null
out_st_idle="$(CLAUDE_HOME="$ST_H" SYNC_REPO="$ST_IDLE_R" SYNC_NO_NOTIFY=1 SYNC_SEND_STUCK_AFTER=0 bash "$SCRIPT" status 2>&1)"
check "#360 a clone holding nothing to send is not called stuck" \
  "out_lacks \"\$out_st_idle\" 'has not sent' i"

# 5. THE CONTROL, and it is what stops the fix becoming "complain on every run" (L159). The remote
#    accepts again, the clone catches up, and the alarm goes with the condition.
rm -f "$ST_BARE/hooks/pre-receive"
out_st3="$(SYNC_SEND_STUCK_AFTER=0 CLAUDE_HOME="$ST_H" SYNC_REPO="$ST_R" SYNC_NO_NOTIFY=1 bash "$SCRIPT" sync 2>&1)"
check "#360 the clone catches up once the remote accepts again" \
  "[ \"\$(git -C '$ST_R' rev-list --count '@{upstream}..HEAD' 2>/dev/null)\" = 0 ]"
check "#360 and it stops saying it has not sent" \
  "out_lacks \"\$out_st3\" 'has not sent' i"

section "== a send holds back a hooks block that runs a hook for tools its header does not declare (claude-config#413) =="
# Main went red twice on 2026-09-17 (b7190df, 59ab66f) because a send published the Playwright gate
# in the Edit and Write group, and only CI noticed. A red main stops BOTH Macs receiving, so the
# fault has to stay on the Mac that made it (L667). The send now asks the same question
# test-hook-coverage.sh asks, through the same library, and keeps the payload's previous block when
# the answer is a fault. Driven through a real send, with a control either side.
unset SYNC_NO_GIT
HRB="$WORK/hookreg-bare.git"; git init -q --bare "$HRB"
HR_R="$WORK/hookreg-repo"; git clone -q "$HRB" "$HR_R" 2>/dev/null
HR_H="$WORK/hookreg-home"; mkdir -p "$HR_H/hooks"
printf '#!/usr/bin/env bash\n#\n# fencegate.sh\n# Claude Code PreToolUse(Edit|Write) hook: a fixture.\n' > "$HR_H/hooks/fencegate.sh"
# No header in the declared form, so nothing is asked of where it is registered.
printf '#!/usr/bin/env bash\n# Claude Code PreToolUse hook: a fixture that declares no tools.\n' > "$HR_H/hooks/plainhook.sh"
# Commands carry this home's real path, as a live settings.json does, so the merge compares them
# with the payload's detokenized copies the way it does on a real Mac.
hr_settings(){ # hr_settings <matcher=command,command> ...  -> one PreToolUse group per argument
  python3 - "$HR_H/settings.json" "$@" <<'PY_HR'
import json, sys
out, specs = sys.argv[1], sys.argv[2:]
groups = []
for spec in specs:
    matcher, cmds = spec.split("=", 1)
    groups.append({"matcher": matcher,
                   "hooks": [{"type": "command", "command": c} for c in cmds.split(",")]})
json.dump({"hooks": {"PreToolUse": groups}}, open(out, "w"), indent=2)
PY_HR
}
hr_push(){ CLAUDE_HOME="$HR_H" SYNC_REPO="$HR_R" SYNC_NO_NOTIFY=1 bash "$SCRIPT" push 2>&1; }
# hr_groups <file> <command> -> the matcher of every PreToolUse group naming it, one per line
hr_groups(){ jq -r --arg c "$2" '.hooks.PreToolUse[]? | select(any(.hooks[]?; (.command // "") | endswith($c))) | .matcher' "$1" 2>/dev/null; }
hr_published(){ git -C "$HRB" show HEAD:payload/settings.hooks.json 2>/dev/null > "$WORK/hookreg-published.json"; hr_groups "$WORK/hookreg-published.json" "$1"; }

# 1. CONTROL: the gate where its header says, and the headerless hook under an unrelated matcher.
hr_settings "Edit|Write=$HR_H/hooks/fencegate.sh" "Bash=$HR_H/hooks/plainhook.sh"
out_hr1="$(hr_push)"
dbg "#413 the sound send said: $out_hr1"
check "#413 a block registering the gate where its header says is published" \
  "[ \"\$(hr_published hooks/fencegate.sh)\" = 'Edit|Write' ]"
check "#413 and a hook with no declared tools is published wherever it is registered" \
  "[ \"\$(hr_published hooks/plainhook.sh)\" = Bash ]"
check "#413 and the sound send holds nothing back" \
  "out_lacks \"\$out_hr1\" 'NOT published' i"

# 2. THE INCIDENT: this Mac moves the gate into the Bash group, and changes another hook in the same
#    send, which must still travel.
hr_settings "Bash=$HR_H/hooks/fencegate.sh,$HR_H/hooks/plainhook.sh"
printf '#!/usr/bin/env bash\n# Claude Code PreToolUse hook: a fixture that declares no tools, edited.\n' > "$HR_H/hooks/plainhook.sh"
out_hr2="$(hr_push)"
dbg "#413 the moved send said: $out_hr2"
check "#413 a block running the gate away from its declared tools is not published" \
  "[ \"\$(hr_published hooks/fencegate.sh)\" = 'Edit|Write' ]"
check "#413 the payload in the checkout keeps its previous block too" \
  "[ \"\$(hr_groups '$HR_R/payload/settings.hooks.json' hooks/fencegate.sh)\" = 'Edit|Write' ]"
check "#413 the message names the hook, the tool it is not run for, and says the block was held back" \
  "line_has \"\$out_hr2\" 'hooks block' 'NOT published' 'fencegate.sh declares PreToolUse\\(Edit\\|Write\\) and is not run for Edit' 'fencegate.sh .* is also run for Bash'"
check "#413 and it says where the fix is" \
  "line_has \"\$out_hr2\" 'fencegate.sh' 'settings.json'"
check "#413 the other change in the same send still travelled" \
  "case \"\$(git -C '$HRB' show HEAD:payload/hooks/plainhook.sh)\" in *edited*) true ;; *) false ;; esac"

# 3. REGISTERED WHERE IT BELONGS AND ALSO SOMEWHERE ELSE is a fault too: the header declares
#    exactly the tools the hook is for, and the incident shape can sit beside a correct group.
hr_settings "Edit|Write=$HR_H/hooks/fencegate.sh" "Bash=$HR_H/hooks/fencegate.sh,$HR_H/hooks/plainhook.sh"
out_hr3="$(hr_push)"
dbg "#413 the doubled send said: $out_hr3"
check "#413 a block running the gate for an extra tool is not published" \
  "[ \"\$(hr_published hooks/fencegate.sh)\" = 'Edit|Write' ]"
check "#413 and the message names the tool it should not run for" \
  "line_has \"\$out_hr3\" 'NOT published' 'fencegate.sh declares PreToolUse\\(Edit\\|Write\\) and is also run for Bash'"

# 4. THE JUDGE IS THE COPY BEING PUBLISHED. A payload carrying its own library is asked, not the
#    copy beside the tool, because that is the code CI will run on this commit (L398). A stub that
#    always objects proves which one answered.
mkdir -p "$HR_H/hooks/lib"
printf 'import sys\nprint("STUBJUDGE objects to everything")\nsys.exit(1)\n' > "$HR_H/hooks/lib/hook-registration.py"
hr_settings "Edit|Write=$HR_H/hooks/fencegate.sh" "Bash=$HR_H/hooks/plainhook.sh,$HR_H/hooks/newhook.sh"
out_hr4="$(hr_push)"
check "#413 the library in the payload being published is the one that judges" \
  "line_has \"\$out_hr4\" 'hooks block' 'STUBJUDGE'"
check "#413 and its objection holds the block back" \
  "[ \"\$(hr_published hooks/plainhook.sh)\" = Bash ] && [ -z \"\$(hr_published hooks/newhook.sh)\" ]"
# A library that cannot answer at all is not a clean block (L98). It holds the block back and says so.
printf 'import sys\nsys.exit(7)\n' > "$HR_H/hooks/lib/hook-registration.py"
out_hr5="$(hr_push)"
check "#413 a library that could not judge the block holds it back and says it could not check" \
  "line_has \"\$out_hr5\" 'hooks block' 'could not be checked'"
check "#413 and nothing was published on its silence" \
  "[ \"\$(hr_published hooks/plainhook.sh)\" = Bash ] && [ -z \"\$(hr_published hooks/newhook.sh)\" ]"

# 5. CONTROL: the fault fixed and the real library back, the block publishes.
rm -rf "$HR_H/hooks/lib"
out_hr6="$(hr_push)"
dbg "#413 the fixed send said: $out_hr6"
check "#413 once the layout is right the new block is published" \
  "[ \"\$(hr_published hooks/newhook.sh)\" = Bash ]"
check "#413 and nothing is said about holding it back" \
  "out_lacks \"\$out_hr6\" 'hooks block' i"

suite_alone_result
