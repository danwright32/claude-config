#!/usr/bin/env bash
# On 2026-09-10 the boot volume hit zero free space, and the first sign of it inside Claude Code
# was an unrelated hook failing with "cannot create temp file for here document", followed by every
# Bash call failing with ENOSPC before it could run. A full disk is the one state where the tool
# that would diagnose it cannot run, so the warning has to arrive while there is still room to act,
# and the diagnosis has to be written down in advance.
#
# Nothing here runs df or reads the real clock: every reading and every instant is supplied, so the
# suite measures the code rather than the machine it happens to run on (L2, L504).
set -uo pipefail

# Its own wall clock, and whatever it starts stopped with it however it ends (claude-config#465).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# Every wait on a condition gives up at the one ceiling only a hang reaches (claude-config#1620).
. "$DIR/lib/hang-wait.sh" || { echo "FAIL: lib/hang-wait.sh is missing"; printf 'SUITE-RESULT passed=0 failed=1\n'; exit 1; }
CHECK="$DIR/check-free-space.sh"
NUDGE="$DIR/free-space-nudge.sh"
TOOL_NUDGE="$DIR/free-space-tool-nudge.sh"

pass=0
fail=0
check() { # check <description> <result>   ("ok" passes, anything else is the failure text)
  if [[ "$2" == "ok" ]]; then
    pass=$((pass + 1))
  else
    fail=$((fail + 1))
    echo "FAIL: $1 ($2)"
  fi
}

TMPROOT="$(mktemp -d "${TMPDIR:-/tmp}/claude-sync-work.freespace.XXXXXXXX")" || TMPROOT=""
case "${TMPROOT%/}" in
  ''|/|"${HOME%/}") echo "test-check-free-space: refusing to run: throwaway directory came back as '$TMPROOT'." >&2; exit 2 ;;
esac
trap 'rm -rf "$TMPROOT"' EXIT

# The symbol cache the warning names is a real folder on this Mac, so every run points the check at
# a folder of the suite's own instead, and none reads the machine (L2, L284). The default is one
# that does not exist; the cases about the folder make one and name it.
export FREE_SPACE_SYMBOL_CACHE="$TMPROOT/no-symbol-cache-here"
# The same for Xcode's DerivedData, which the nudge sizes when it speaks (claude-config#1369): a
# folder of the suite's own that does not exist, unless a case makes one and names it.
export XCODE_DERIVED_DATA_ROOT="$TMPROOT/no-derived-data-here"
# The automatic sweep the warning starts keeps its lock and its record in a folder of the suite's
# own, never ~/.claude/state, and asks a process list of the suite's own (L2).
export DERIVED_DATA_SWEEP_STATE_DIR="$TMPROOT/no-sweep-state-here"
# The measure of Claude Code's own files the warning starts (claude-config#3235) would walk this Mac's
# home folder, so by default it is a script that is not there, and the cases about it name a stub.
export FREE_SPACE_CLAUDE_SHARE="$TMPROOT/no-claude-share-here"
QUIET_PS="$TMPROOT/quiet-ps"
printf '#!/bin/sh\necho "  77 /usr/bin/login -f someone"\n' > "$QUIET_PS"; chmod +x "$QUIET_PS"
export DERIVED_DATA_PS="$QUIET_PS"
# Swap and the memory holders (claude-config#1770) are read from the machine by default, so every
# run hands the check a swap reader of the suite's own that reports none, a disk size of its own, and
# a top that records being called and prints nothing. No case here runs the real sysctl or top; the
# cases about swap swap in readers of their own (L2).
SWAP_NONE="$TMPROOT/swap-none"
printf '#!/bin/sh\necho "vm.swapusage: total = 0.00M  used = 0.00M  free = 0.00M  (encrypted)"\n' > "$SWAP_NONE"; chmod +x "$SWAP_NONE"
export FREE_SPACE_SWAP_CMD="$SWAP_NONE"
TOP_CALLED="$TMPROOT/top-called"
TOP_SILENT="$TMPROOT/top-silent"
printf '#!/bin/sh\n: >> "%s"\n' "$TOP_CALLED" > "$TOP_SILENT"; chmod +x "$TOP_SILENT"
export FREE_SPACE_TOP_CMD="$TOP_SILENT"
export FREE_SPACE_DISK_BYTES=$((926 * 1024 * 1024 * 1024))
# The process table a low or falling warning reads for a process left running with no parent
# (claude-config#3561) is the machine's by default, so every run hands the check a table of the
# suite's own holding only launchd; the cases about such processes hand it tables of their own (L2).
PS_QUIET="$TMPROOT/ps-quiet"
printf '#!/bin/sh\necho "    1     0     1 1-05:48:00   625:26.22 /sbin/launchd"\n' > "$PS_QUIET"; chmod +x "$PS_QUIET"
export FREE_SPACE_PS_CMD="$PS_QUIET"
# The disk-clean scan record a low or falling warning reads (claude-config#1809) is per Mac, under
# ~/.claude/state, so every run points the check at one of the suite's own that does not exist,
# unless a case writes one and names it (L2).
export FREE_SPACE_SCAN_RECORD="$TMPROOT/no-scan-here/last-scan.json"

GB=$((1024 * 1024 * 1024))
T0=1757500000            # a fixed instant, so every span below is arithmetic rather than a race

# One reading, at a stated instant, against a state directory of its own unless one is named. Every
# seam the script honours is set here; none is left to the machine (L284).
#
# The message goes to a FILE and the caller reads $PROBE_MSG afterwards, rather than the obvious
# `probe ...; msg="$PROBE_MSG"`. A command substitution runs in a subshell, so an exit code this function
# assigns to a variable inside one never reaches the caller: every rc assertion then read whatever
# the previous direct call had left behind, and four of them passed against a check that had not
# run yet. Caught only because those four disagreed with the messages printed beside them.
PROBE_MSG=""
PROBE_RC=0
probe(){   # probe <free bytes> <epoch> [state dir] -> sets PROBE_RC and PROBE_MSG
  local state="${3:-$TMPROOT/state-$RANDOM}" out="$TMPROOT/probe-out"
  mkdir -p "$state"
  FREE_SPACE_BYTES="$1" FREE_SPACE_NOW="$2" FREE_SPACE_STATE_DIR="$state" \
    FREE_SPACE_PATH=/fixture bash "$CHECK" > "$out" 2>&1
  PROBE_RC=$?
  PROBE_MSG="$(cat "$out" 2>/dev/null || true)"
  return 0
}
rprobe(){   # rprobe <free bytes> <epoch> <state dir> -> sets PROBE_RC and PROBE_MSG, with --report
  local out="$TMPROOT/rprobe-out"
  mkdir -p "$3"
  FREE_SPACE_BYTES="$1" FREE_SPACE_NOW="$2" FREE_SPACE_STATE_DIR="$3" \
    FREE_SPACE_PATH=/fixture bash "$CHECK" --report > "$out" 2>&1
  PROBE_RC=$?
  PROBE_MSG="$(cat "$out" 2>/dev/null || true)"
}

# ---- a disk with room, and a check that has to say so by SAYING NOTHING and exiting 0 ----
S_FINE="$TMPROOT/state-fine"; mkdir -p "$S_FINE"
probe "$((200 * GB))" "$T0" "$S_FINE"
check "a disk with room exits 0" "$([ "$PROBE_RC" -eq 0 ] && echo ok || echo "exit $PROBE_RC")"

# ---- under the floor ----
S_LOW="$TMPROOT/state-low"; mkdir -p "$S_LOW"
probe "$((7 * GB))" "$T0" "$S_LOW"; low_msg="$PROBE_MSG"
check "under the floor exits 3" "$([ "$PROBE_RC" -eq 3 ] && echo ok || echo "exit $PROBE_RC")"
check "under the floor says how much is left, in a unit a person reads" \
  "$(grep -q '7.5 GB free on' <<< "$low_msg" && echo ok || echo "said: $low_msg")"
check "under the floor names the volume it measured" \
  "$(grep -q '/fixture' <<< "$low_msg" && echo ok || echo "said: $low_msg")"
# The whole point of the issue: the warning must not guess at what is eating the disk.
check "under the floor names no cause, because nothing here measured one" \
  "$(grep -q 'GB free on' <<< "$low_msg" && ! grep -qiE 'synology|backblaze|icloud|backup is|caused by' <<< "$low_msg" && echo ok || echo "said: $low_msg")"

# ---- could not measure, which is its own answer and never 'fine' ----
S_BLIND="$TMPROOT/state-blind"; mkdir -p "$S_BLIND"
blind_msg="$(FREE_SPACE_BYTES=nonsense FREE_SPACE_NOW="$T0" FREE_SPACE_STATE_DIR="$S_BLIND" \
  FREE_SPACE_PATH=/fixture bash "$CHECK" 2>&1)"; blind_rc=$?
check "a reading that cannot be parsed exits 2, not 0" \
  "$([ "$blind_rc" -eq 2 ] && echo ok || echo "exit $blind_rc")"
check "and says it could not measure, rather than reporting a number it does not have" \
  "$(grep -qi 'could not' <<< "$blind_msg" && echo ok || echo "said: $blind_msg")"

# ---- a SETTING that is not a number is refused, not compared against ----
# The reading is validated, and the four numbers that judge it were not. A floor of "abc" makes
# every arithmetic test error, which bash reads as false, so the check falls through to "there is
# room" on a disk with 1 GB left: silently landing on the permissive side is exactly the failure
# L50 describes, and nothing anywhere would have said so.
for bad_setting in FREE_SPACE_FLOOR_GB FREE_SPACE_HORIZON_HOURS FREE_SPACE_MIN_SPAN_MIN FREE_SPACE_WINDOW_HOURS FREE_SPACE_RECOVERY_GB \
                   FREE_SPACE_PERSIST_MIN FREE_SPACE_STOPPED_MIN FREE_SPACE_GIVEBACK_MIN FREE_SPACE_SWAP_SHARE_PCT FREE_SPACE_TOP_SECONDS; do
  S_BAD="$TMPROOT/state-bad-$bad_setting"; mkdir -p "$S_BAD"
  bad_msg="$(env "$bad_setting=abc" FREE_SPACE_BYTES="$((1 * GB))" FREE_SPACE_NOW="$T0" \
    FREE_SPACE_STATE_DIR="$S_BAD" FREE_SPACE_PATH=/fixture bash "$CHECK" 2>&1)"; bad_rc=$?
  check "$bad_setting set to something that is not a number is refused, never compared against" \
    "$([ "$bad_rc" -eq 2 ] && grep -qi 'could not' <<< "$bad_msg" && echo ok || echo "exit $bad_rc, said: $bad_msg")"
  check "and the refusal names which setting it was, so it can be fixed" \
    "$(grep -q "$bad_setting" <<< "$bad_msg" && echo ok || echo "said: $bad_msg")"
done

# ---- a SAWTOOTH IS NOT A FALL (claude-config#436) ----
# The readings between the ends were being kept and then ignored: the rate came from the oldest and
# the newest alone, so any two points could set the verdict however the disk behaved in between.
#
# This is the real shape, measured on 2026-09-18: an Xcode test build takes tens of GB and gives
# every one of them back when it finishes. Across a morning that draws a sawtooth, and a sawtooth's
# endpoints can be given any slope you like by choosing when to look. Three notices went out that
# day, at 23, 135 and 163 GB an hour, while the disk sat comfortably above the floor and the last
# reading before each was HIGHER than an earlier one.
#
# A rate is a claim about a trend, and a series that recovers has no trend to state. So the answer
# is the one this file already uses for a span too short to mean anything: say how much is left,
# and say nothing about where it is going (L36, L656, L216).
S_SAW="$TMPROOT/state-sawtooth"; mkdir -p "$S_SAW"
saw() {
  FREE_SPACE_BYTES="$1" FREE_SPACE_NOW="$2" FREE_SPACE_STATE_DIR="$S_SAW" \
    FREE_SPACE_PATH=/fixture bash "$CHECK" 2>&1
}
saw "$((150 * GB))" "$((T0 - 3600))"  > /dev/null
saw "$((35 * GB))"  "$((T0 - 2400))"  > /dev/null
saw "$((150 * GB))" "$((T0 - 1200))"  > /dev/null
saw_msg="$(saw "$((86 * GB))" "$T0")"; saw_rc=$?
check "a disk that recovered inside the window states no rate" \
  "$(grep -qi 'per hour' <<< "$saw_msg" && echo "said: $saw_msg" || echo ok)"
check "and does not call it falling fast, because there is no trend to be fast" \
  "$([ "$saw_rc" -ne 4 ] && echo ok || echo "exit $saw_rc, said: $saw_msg")"

# THE POSITIVE CONTROL, and it has to be here or the case above is satisfied by a check that simply
# stopped reporting rates at all (L159). Same span, same endpoints, no recovery in between.
S_MONO="$TMPROOT/state-monotonic"; mkdir -p "$S_MONO"
mono() {
  FREE_SPACE_BYTES="$1" FREE_SPACE_NOW="$2" FREE_SPACE_STATE_DIR="$S_MONO" \
    FREE_SPACE_PATH=/fixture bash "$CHECK" 2>&1
}
mono "$((150 * GB))" "$((T0 - 3600))" > /dev/null
mono "$((128 * GB))" "$((T0 - 2400))" > /dev/null
mono "$((107 * GB))" "$((T0 - 1200))" > /dev/null
mono_msg="$(mono "$((86 * GB))" "$T0")"; mono_rc=$?
check "a fall that never recovered still states its rate" \
  "$(grep -qi 'per hour' <<< "$mono_msg" && echo ok || echo "said: $mono_msg")"
check "and still fires when zero is inside the horizon" \
  "$([ "$mono_rc" -eq 4 ] && echo ok || echo "exit $mono_rc, said: $mono_msg")"

# A RECOVERY MUST NOT SILENCE THE WARNING FOR THE REST OF THE WINDOW. The first version of this
# fix refused any rate once the series had ever gone back up, which is exactly the moment a build
# finishes. A genuine fill that began afterwards, a backup say, then went unreported for up to the
# whole six hour window, which is the failure the warning exists to prevent (L695: decide from
# recent samples, never an aggregate that cannot stand down). So the trend is measured from the
# readings SINCE the last recovery, and here that trend is real, sustained and fast.
S_AFTER="$TMPROOT/state-fall-after-build"; mkdir -p "$S_AFTER"
after() {
  FREE_SPACE_BYTES="$1" FREE_SPACE_NOW="$2" FREE_SPACE_STATE_DIR="$S_AFTER" \
    FREE_SPACE_PATH=/fixture bash "$CHECK" 2>&1
}
after "$((150 * GB))" "$((T0 - 5400))" > /dev/null
after "$((35 * GB))"  "$((T0 - 4800))" > /dev/null
after "$((150 * GB))" "$((T0 - 4200))" > /dev/null
after "$((120 * GB))" "$((T0 - 2800))" > /dev/null
after "$((90 * GB))"  "$((T0 - 1400))" > /dev/null
after_msg="$(after "$((60 * GB))" "$T0")"; after_rc=$?
check "a real fall that starts after a build recovered still states its rate" \
  "$(grep -qi 'per hour' <<< "$after_msg" && echo ok || echo "said: $after_msg")"
check "and still fires, because zero is inside the horizon" \
  "$([ "$after_rc" -eq 4 ] && echo ok || echo "exit $after_rc, said: $after_msg")"
# From the level the recovery held for 30 minutes (the 120 GB at T0 - 2800, the least seen in the 30
# minutes from the recovery at T0 - 4200, claude-config#3153) to the most free space seen in the
# last 30 minutes, the 90 GB at T0 - 1400: 23 minutes. Measured from the recovery's own reading it
# was 46, and from before the recovery (T0 - 5400) it would be 66, which reads as 1 hour, so the
# figure tells all three apart (claude-config#1754). Fixture times, not measured.
check "and measures from the level the recovery held, not from before it" \
  "$(grep -qi 'over 23 minute(s)' <<< "$after_msg" && echo ok || echo "said: $after_msg")"

# A RECOVERY OF A FEW BYTES IS NOISE, NOT A RECOVERY. Every write and delete on a live machine
# jitters the reading, so a rule that refused on any increase at all would refuse always, which is
# the same as deleting the feature (L104: check what it must PRESERVE, not only what it must catch).
S_JIT="$TMPROOT/state-jitter"; mkdir -p "$S_JIT"
jit() {
  FREE_SPACE_BYTES="$1" FREE_SPACE_NOW="$2" FREE_SPACE_STATE_DIR="$S_JIT" \
    FREE_SPACE_PATH=/fixture bash "$CHECK" 2>&1
}
jit "$((150 * GB))" "$((T0 - 3600))" > /dev/null
jit "$((128 * GB))" "$((T0 - 2400))" > /dev/null
jit "$(((107 * GB) + 200 * 1024 * 1024))" "$((T0 - 1200))" > /dev/null
jit_msg="$(jit "$((86 * GB))" "$T0")"
check "a fall that jittered up by a fraction of a GB still states its rate" \
  "$(grep -qi 'per hour' <<< "$jit_msg" && echo ok || echo "said: $jit_msg")"

# ---- A BURST THAT COMES BACK IS NOT A FALL (claude-config#1754) ----
# Measured on 2026-10-26 on the work MacBook: Claude sessions' pre push checks (lint, a production
# build and the test suite in a temporary tree, plus a local database stack) each took 1.4 to 4.4 GB
# and gave most of it back minutes later: 36.0 GB free at 11:00 ET, 36.2 GB at 11:27 after two
# bursts. The warning said "17 GB per hour ... zero in about 2 hour(s)", then "7 GB per hour ... 4
# hour(s)", while the space was coming back. The recovery rule above only helps AFTER a burst has
# given its space back; while one is still in progress the oldest reading and the dip made a slope.
#
# The series below is that morning's shape, a reading every few minutes, in tenths of a GB: a level
# 36 GB for half an hour, a 4.4 GB burst that holds for fifteen minutes, back up, a second smaller
# burst, back up. At no reading may the check project zero or state a rate.
S_BURST="$TMPROOT/state-burst"; mkdir -p "$S_BURST"
burst_fired=""
for _reading in -30:360 -20:360 -10:361 0:360 5:335 10:316 15:314 20:359 24:330 27:362; do
  probe "$(( ${_reading#*:} * GB / 10 ))" "$((T0 + ${_reading%%:*} * 60))" "$S_BURST"
  if [ "$PROBE_RC" -eq 4 ] || grep -qi 'per hour' <<< "$PROBE_MSG"; then
    burst_fired="$burst_fired [minute ${_reading%%:*}: exit $PROBE_RC, said: $PROBE_MSG]"
  fi
done
check "a push check's burst that comes back never projects zero, at any reading in the series" \
  "$([ -z "$burst_fired" ] && echo ok || echo "$burst_fired")"

# The same burst seen from a shorter history, which is how the 17 GB an hour of 2026-10-26 was
# reached (the times below are the fixture's, not measured): the first
# reading in the window is 25 minutes before the dip's bottom. A fall seen for less time than a push
# check lasts is not stated as a rate, and --report says that is why (L540).
S_BURST2="$TMPROOT/state-burst-short"
rprobe "$((36 * GB))" "$((T0 - 1500))" "$S_BURST2"
rprobe "$((316 * GB / 10))" "$T0" "$S_BURST2"
check "a drop seen for less than the persistence window states no rate, and says it has not lasted" \
  "$([ "$PROBE_RC" -eq 0 ] && ! grep -qi 'per hour' <<< "$PROBE_MSG" && grep -q 'lasted 30 minutes' <<< "$PROBE_MSG" && echo ok || echo "exit $PROBE_RC, said: $PROBE_MSG")"

# THE CONTROL: a real, sustained fall from the same starting point still projects (L159, L248). Half
# a GB every five minutes for an hour, 6 GB an hour, which reaches zero inside the six hour horizon.
S_SUSTAIN="$TMPROOT/state-sustained"; mkdir -p "$S_SUSTAIN"
_m=-60
while [ "$_m" -lt 0 ]; do
  probe "$(( (300 - _m) * GB / 10 ))" "$((T0 + _m * 60))" "$S_SUSTAIN"
  _m=$((_m + 5))
done
probe "$((30 * GB))" "$T0" "$S_SUSTAIN"; sustain_msg="$PROBE_MSG"
check "a sustained fall from the same level still fires" \
  "$([ "$PROBE_RC" -eq 4 ] && echo ok || echo "exit $PROBE_RC, said: $sustain_msg")"
check "and states the rate it measured" \
  "$(grep -q 'about 6.4 GB per hour' <<< "$sustain_msg" && echo ok || echo "said: $sustain_msg")"
# A persistence window of 0 is the old behaviour, a rate from the newest reading, so the burst that
# the default refuses is projected again: proof the window is what refuses it (L1001).
S_BURST0="$TMPROOT/state-burst-off"; mkdir -p "$S_BURST0"
for _reading in -30:360 -20:360 -10:361 0:360 5:335 10:316; do
  FREE_SPACE_PERSIST_MIN=0 probe "$(( ${_reading#*:} * GB / 10 ))" "$((T0 + ${_reading%%:*} * 60))" "$S_BURST0"
done
check "with the persistence window set to 0 the same burst is projected, so the window is what refuses it" \
  "$([ "$PROBE_RC" -eq 4 ] && echo ok || echo "exit $PROBE_RC, said: $PROBE_MSG")"

# ---- A SPIKE UP THAT DOES NOT LAST IS NOT A BASELINE (claude-config#3153) ----
# The readings below are the real ones this check kept on Daniels-MacBook-Pro-2 on the night of
# 2026-11-16, copied from its readings file (epoch seconds, free bytes), not shaped to the rule. At
# 22:17 ET free space fell from 121 GB to 62 GB; at 22:33 it jumped to 196 GB for about three
# minutes; by 22:41 it was back at 108 GB, and it sat at 105 to 106 GB from then on. At 23:16 ET the
# check said "falling at about 204.5 GB per hour, measured over 26 minute(s) and counting only space
# that has stayed gone for 30 minutes, which reaches zero in under an hour" and exited 4.
#
# The persistence rule (#1754) makes the NEWER end of the rate a level the disk has held for 30
# minutes. The OLDER end, after a recovery, was the reading the disk recovered TO: here the 196 GB
# spike, which held for three minutes. The 90 GB between that spike and the flat level had indeed
# stayed gone for 30 minutes, but it had never been free for longer than three, so a rise that did
# not last was read as space since lost. At no reading of that night may the check project zero.
S_SPIKE="$TMPROOT/state-spike-3153"; mkdir -p "$S_SPIKE"
SPIKE_NIGHT="1794883671 121761333248
1794883746 121720897536
1794884531 121229537280
1794884542 121226928128
1794884775 121173667840
1794884776 121173475328
1794885447 62133657600
1794885708 61934665728
1794885886 61855985664
1794886389 196362051584
1794886390 196305543168
1794886587 151587049472
1794886889 108202409984
1794887139 108382830592
1794887786 105763487744
1794887976 106209177600
1794888109 105271422976
1794888382 106106880000
1794888383 106103205888
1794889013 105956319232
1794889018 105980194816
1794889038 106025984000
1794889039 106025930752
1794889052 105185943552
1794889062 106140241920"
spike_fired=""
while read -r _t _b; do
  probe "$_b" "$_t" "$S_SPIKE"
  if [ "$PROBE_RC" -eq 4 ] || grep -qi 'per hour' <<< "$PROBE_MSG"; then
    spike_fired="$spike_fired [$_t: exit $PROBE_RC, said: $PROBE_MSG]"
  fi
done <<< "$SPIKE_NIGHT"
check "the real night of 2026-11-16, a three minute spike up to 196 GB, never projects zero at any reading" \
  "$([ -z "$spike_fired" ] && echo ok || echo "$spike_fired")"
# And --report at the moment the warning fired says it is not falling, and why, rather than going
# quiet with no reason (L540).
rprobe 106140241920 1794889070 "$S_SPIKE"
check "--report after that spike says it is not falling, naming the rise that did not last" \
  "$([ "$PROBE_RC" -eq 0 ] && ! grep -qi 'per hour' <<< "$PROBE_MSG" && grep -qi 'not falling' <<< "$PROBE_MSG" && grep -qi 'went back up' <<< "$PROBE_MSG" && echo ok || echo "exit $PROBE_RC, said: $PROBE_MSG")"

# THE CONTROL (L159, L248): the same real night, then a fall that lasts. From 23:22 ET free space
# drops 3 GB every five minutes, 36 GB an hour, which empties 106 GB inside the six hour horizon.
# These later readings are the fixture's, not measured. The check must still say so.
S_SPIKE_FALL="$TMPROOT/state-spike-then-fall"; mkdir -p "$S_SPIKE_FALL"
while read -r _t _b; do probe "$_b" "$_t" "$S_SPIKE_FALL"; done <<< "$SPIKE_NIGHT"
_t=1794889062; _b=106140241920; _i=0
while [ "$_i" -lt 18 ]; do
  _t=$((_t + 300)); _b=$((_b - 3 * GB)); _i=$((_i + 1))
  probe "$_b" "$_t" "$S_SPIKE_FALL"
done
check "a fall that lasts after that same spike still fires" \
  "$([ "$PROBE_RC" -eq 4 ] && grep -qi 'per hour' <<< "$PROBE_MSG" && echo ok || echo "exit $PROBE_RC, said: $PROBE_MSG")"

# ---- A DROP THAT HAS STOPPED IS STOOD DOWN ON RECENT READINGS (claude-config#3608) ----
# check-free-space-fixtures/2026-11-25-drop-then-flat.readings holds the real readings this check
# kept on Daniels-MacBook-Pro-2 on 2026-11-25 (epoch seconds, free bytes), copied unchanged, 97 of
# them from 9:26 AM to 12:06 PM ET. Free space fell from 155.1 GB to 67.2 GB between 9:41 and
# 10:12 AM ET, Dan's own work, and then held within 1.7 GB until 10:48. The rate ran from the oldest
# reading, which stayed at the level before the drop, so the check said "zero in under an hour" and
# exited 4 at every reading from 10:19 to 10:57, the 36 minutes the level held included, and would have gone
# on until that reading aged out of the six hour window (L695). A session reads exit 4 as "start
# nothing". Times below are the real ones, in ET.
DROP_DAY="$DIR/check-free-space-fixtures/2026-11-25-drop-then-flat.readings"
replay_rcs(){ # replay_rcs <readings file> <state dir> [VAR=value...]: "<epoch>:<exit>" per reading
  local file="$1" state="$2" t b _r rc out=""; shift 2
  mkdir -p "$state"
  while read -r t b _r; do
    case "$t$b" in ''|*[!0-9]*) continue ;; esac
    env "$@" FREE_SPACE_BYTES="$b" FREE_SPACE_NOW="$t" FREE_SPACE_STATE_DIR="$state" \
      FREE_SPACE_PATH=/fixture bash "$CHECK" > /dev/null 2>&1
    rc=$?
    out="$out $t:$rc"
  done < "$file"
  printf '%s' "${out# }"
}
fours(){ # fours <"epoch:exit" list>: the epochs that exited 4, oldest first
  local p o=""
  for p in $1; do [ "${p#*:}" = 4 ] && o="$o ${p%%:*}"; done
  printf '%s' "${o# }"
}
check "the fixture of 2026-11-25 is there with its 97 readings" \
  "$([ -f "$DROP_DAY" ] && [ "$(grep -c '^[0-9]' "$DROP_DAY")" = 97 ] && echo ok || echo "missing or short: $DROP_DAY")"
drop_rcs="$(replay_rcs "$DROP_DAY" "$TMPROOT/state-drop-3608")"
check "the real readings of 2026-11-25: at 10:45 AM ET, 65.8 GB after 33 minutes within 1.6 GB, the check no longer exits 4" \
  "$(grep -q ' 1795621525:0' <<< " $drop_rcs" && echo ok || echo "replayed: $drop_rcs")"
# Which readings of 2026-11-25 (measured that day, 97 readings) still warn, and why each one should.
# 10:19 to 10:41: the drop ended at 10:12 and
# has not yet held for 30 minutes, so the last 30 minutes still contain it. 10:57, 60.4 GB: the
# slower fall that followed, 6.7 GB in the 32 minutes since 10:25, which reaches zero in under five
# hours. Every other reading of the day, the 22 minutes before 10:19 and the flat stretch included,
# exits 0, and after 10:58 the recovery rule (#436) already said 0 before this change.
# These two lists were measured before #3636, which makes the fall after 10:58 warn (its own cases
# below). So both are replayed with that rule off (FREE_SPACE_GIVEBACK_MIN=0), which is the rule they
# were measured against, and the lists stay exactly as measured; the cases below show that with it
# on, nothing before 10:58 changes.
drop_rcs_436="$(replay_rcs "$DROP_DAY" "$TMPROOT/state-drop-3608-436" FREE_SPACE_GIVEBACK_MIN=0)"
DROP_FOURS_NEW="1795619980 1795619981 1795620079 1795620145 1795620252 1795620340 1795621139 1795621171 1795621285 1795621318 1795622268"
check "and the readings of that day that still exit 4 are the drop not yet 30 minutes over, and the slower fall at 10:57" \
  "$([ "$(fours "$drop_rcs_436")" = "$DROP_FOURS_NEW" ] && echo ok || echo "exit 4 at: $(fours "$drop_rcs_436")")"
# THE CONTROL (L1001): the stand down set to 0 is the rule as it was, and replays that day to the
# exact readings it warned at before this change, measured by running it then (10:19 to 10:57).
DROP_FOURS_OLD="1795619980 1795619981 1795620079 1795620145 1795620252 1795620340 1795621139 1795621171 1795621285 1795621318 1795621495 1795621525 1795621567 1795621693 1795621694 1795621710 1795621906 1795621942 1795621989 1795622007 1795622076 1795622168 1795622253 1795622268"
drop_rcs0="$(replay_rcs "$DROP_DAY" "$TMPROOT/state-drop-3608-off" FREE_SPACE_STOPPED_MIN=0 FREE_SPACE_GIVEBACK_MIN=0)"
check "with FREE_SPACE_STOPPED_MIN=0 the same day warns at every reading it warned at before, so the stand down is what quiets it" \
  "$([ "$(fours "$drop_rcs0")" = "$DROP_FOURS_OLD" ] && echo ok || echo "exit 4 at: $(fours "$drop_rcs0")")"
# What --report says at 10:45: that the fall stopped, how much went and between which times (ET).
S_DROP_R="$TMPROOT/state-drop-3608-report"; mkdir -p "$S_DROP_R"
while read -r _t _b _r; do
  case "$_t$_b" in ''|*[!0-9]*) continue ;; esac
  [ "$_t" -lt 1795621525 ] || break
  probe "$_b" "$_t" "$S_DROP_R"
done < "$DROP_DAY"
rprobe "$(awk '$1 == 1795621525 { print $2 }' "$DROP_DAY")" 1795621525 "$S_DROP_R"
check "--report at 10:45 says when the fall stopped, how much went and between which times, in ET" \
  "$([ "$PROBE_RC" -eq 0 ] && grep -qF '65.8 GB free on /fixture, above the 21.5 GB floor. That fall stopped at 10:12 AM ET: 87.9 GB went between 9:41 AM and 10:12 AM' <<< "$PROBE_MSG" && echo ok || echo "exit $PROBE_RC, said: $PROBE_MSG")"
check "and says how little it has moved since and over how long, rather than a rate per hour" \
  "$(grep -qF 'and in the 33 minute(s) since free space has moved by no more than 1.6 GB. At its pace over the last 32 minute(s) it would not reach zero within 6 hour(s).' <<< "$PROBE_MSG" && ! grep -qi 'per hour' <<< "$PROBE_MSG" && echo ok || echo "said: $PROBE_MSG")"
check "and the stand down line carries no dash used as punctuation" \
  "$(grep -q ' - \|'$'\xe2\x80\x94' <<< "$PROBE_MSG" && echo "said: $PROBE_MSG" || echo ok)"

# ---- A FALL BROKEN BY SMALL GIVE BACKS IS STILL A FALL (claude-config#3636) ----
# The same real day. After the drop stood down, free space fell again, from 67.1 GB at 10:25 AM ET
# to 55.7 GB at 11:10, about 15 GB an hour, which reaches zero in under four hours. Three times on
# the way it went back up by 1 to 3 GB and fell again within minutes: 60.4 to 63.2 GB at 10:58,
# 58.3 to 59.5 GB at 11:05, and 55.7 to 58.0 GB at 11:15, after which it held at 57 to 61 GB until
# the fixture ends at 12:06. Every rise of more than FREE_SPACE_RECOVERY_GB was read as a recovery
# (#436) and restarted the trend, so no stretch lasted long enough to be judged and the check exited
# 0 at every reading from 10:58 on. Times are the real ones, in ET.
SLOW_FROM=1795622291   # 10:58:11 AM ET, 63.2 GB, the first give back
SLOW_TO=1795623035     # 11:10:35 AM ET, 55.7 GB, the bottom of the fall
SLOW_HELD=1795623612   # 11:20:12 AM ET, 59.5 GB, the level after 11:15 has held for its first minutes
slow_fours=""; held_loud=""; before_fours=""
for _p in $drop_rcs; do
  _e="${_p%%:*}"; _x="${_p#*:}"
  [ "$_e" -ge "$SLOW_FROM" ] && [ "$_e" -le "$SLOW_TO" ] && [ "$_x" = 4 ] && slow_fours="$slow_fours $_e"
  [ "$_e" -ge "$SLOW_HELD" ] && [ "$_x" != 0 ] && held_loud="$held_loud $_p"
  [ "$_e" -lt "$SLOW_FROM" ] && [ "$_x" = 4 ] && before_fours="$before_fours $_e"
done
check "the real readings of 2026-11-25: the fall from 10:58 to 11:10 AM ET, 15 GB an hour with give backs of 1 to 3 GB, warns" \
  "$([ -n "$slow_fours" ] && echo ok || echo "no exit 4 from 10:58 to 11:10; replayed: $drop_rcs")"
check "and at 11:10 AM ET, 55.7 GB, the bottom of that fall, it exits 4" \
  "$(grep -q " $SLOW_TO:4" <<< " $drop_rcs" && echo ok || echo "replayed: $drop_rcs")"
# Silent where nothing was wrong: from 11:20 the level held at 57 to 61 GB and rose, so the warning
# says nothing there, as before.
check "and from 11:20 AM ET, once the level after the last give back has held, it says nothing" \
  "$([ -z "$held_loud" ] && echo ok || echo "not 0 at:$held_loud")"
# Before 10:58 this changes nothing: the readings that exit 4 are exactly those #3608 left.
check "and before 10:58 the readings that exit 4 are exactly the ones they were" \
  "$([ "${before_fours# }" = "$DROP_FOURS_NEW" ] && echo ok || echo "exit 4 at:$before_fours")"
# Which readings of the fall warn, and why, measured 2026-11-26 by replaying the fixture of 2026-11-25.
# A rise counts as a recovery until free space falls back to the level it rose from, so the 10:58
# give back (from 60.4 GB) is taken back at 11:01:51, 60.2 GB, and from there the last 30 minutes
# reach zero in about five hours. The 11:05 give back (from 58.3 GB) holds as a recovery for four
# readings, until 57.9 GB at 11:06:52. The 11:15 one (from 55.7 GB) is never taken back, so the
# warning stops there.
SLOW_FOURS="1795622511 1795622690 1795622812 1795623012 1795623035"
check "and the readings of that fall that exit 4 are 11:01, 11:04, 11:06 and both at 11:10, once each give back was taken back" \
  "$([ "${slow_fours# }" = "$SLOW_FOURS" ] && echo ok || echo "exit 4 at:$slow_fours")"
# THE CONTROL (L1001): with the rule off, every give back restarts the trend as before, and the fall
# is silent again, so the rule is what makes it warn.
drop_rcs_gb0="$(replay_rcs "$DROP_DAY" "$TMPROOT/state-drop-3636-off" FREE_SPACE_GIVEBACK_MIN=0)"
gb0_loud=""
for _p in $drop_rcs_gb0; do
  [ "${_p%%:*}" -ge "$SLOW_FROM" ] && [ "${_p#*:}" != 0 ] && gb0_loud="$gb0_loud $_p"
done
check "with FREE_SPACE_GIVEBACK_MIN=0 the fall after 10:58 is silent again, so the new rule is what warns" \
  "$([ -z "$gb0_loud" ] && echo ok || echo "not 0 at:$gb0_loud")"

# A STEADY FALL IS REPORTED AT THE SAME READING AS BEFORE (L93). The stand down only turns an exit 4
# into 0, and only where the last 30 minutes, judged on their own with every dip counted as lost,
# would not reach zero within the horizon. A fall still going at a steady pace fills those 30
# minutes, so it can never stand down. Shown here, not argued: the 19 GB an hour of 2026-09-10,
# from 120 GB after half an hour flat, sampled every 5, 11 and 17 minutes, and once with readings
# that jitter by 0.3 GB, gives the same exit at every reading with the stand down on and off. The
# readings are the fixture's, generated here, not measured.
steady_file(){ # steady_file <file> <interval s> <jitter tenths of a GB>: 30 min flat, then 3 hours at 19 GB/h
  local f="$1" iv="$2" jt="$3" t=$((T0 - 12600)) b i=0
  : > "$f"
  while [ "$t" -le "$T0" ]; do
    b=$((120 * GB))
    [ "$t" -gt $((T0 - 10800)) ] && b=$((b - 19 * GB * (t - (T0 - 10800)) / 3600))
    [ $((i % 2)) -eq 1 ] && b=$((b + jt * GB / 10))
    printf '%s %s\n' "$t" "$b" >> "$f"
    t=$((t + iv)); i=$((i + 1))
  done
}
steady_bad=""
for _case in 300:0 660:0 1020:0 300:3; do
  _f="$TMPROOT/steady-${_case%%:*}-${_case#*:}.readings"
  steady_file "$_f" "${_case%%:*}" "${_case#*:}"
  _on="$(replay_rcs "$_f" "$TMPROOT/state-steady-on-${_case%%:*}-${_case#*:}")"
  _off="$(replay_rcs "$_f" "$TMPROOT/state-steady-off-${_case%%:*}-${_case#*:}" FREE_SPACE_STOPPED_MIN=0)"
  if [ "$_on" != "$_off" ] || [ -z "$(fours "$_on")" ]; then
    steady_bad="$steady_bad [every ${_case%%:*}s, jitter ${_case#*:}: on: $(fours "$_on"); off: $(fours "$_off")]"
  fi
done
check "a steady 19 GB an hour fall warns at exactly the readings it warned at before, however it is sampled" \
  "$([ -z "$steady_bad" ] && echo ok || echo "$steady_bad")"

# WHAT THE STAND DOWN COSTS (L93): a fall that STOPS for 30 minutes or more and then starts again.
# Before this change the warning never went quiet in the pause, so it was already speaking when the
# fall resumed. Now it stands down in the pause, and speaks again once the last 30 minutes reach
# zero within the horizon: never more than 30 minutes (FREE_SPACE_STOPPED_MIN) after the fall
# resumes, since by then the whole window is the fall, about 9.5 GB at the 19 GB an hour measured on
# 2026-09-10. The fixture's numbers below are set here, not measured: 100 GB, two hours at 19 GB an
# hour, an hour flat at about 62 GB, then 19 GB an hour again, read every 5 minutes. The rule as it
# was warns from the first fall through the pause and on (the control below), so the first warning
# after the pause is the whole of the delay.
S_PAUSE_F="$TMPROOT/pause.readings"; : > "$S_PAUSE_F"
_t=$((T0 - 18000)); _i=0; PAUSE_END=$((T0 - 5400))
while [ "$_t" -le "$T0" ]; do
  if [ "$_t" -le $((T0 - 16200)) ]; then _b=$((100 * GB))
  elif [ "$_t" -le $((T0 - 9000)) ]; then _b=$((100 * GB - 19 * GB * (_t - (T0 - 16200)) / 3600))
  elif [ "$_t" -le "$PAUSE_END" ]; then _b=$((62 * GB + (_i % 2) * GB / 5))
  else _b=$((62 * GB - 19 * GB * (_t - PAUSE_END) / 3600))
  fi
  printf '%s %s\n' "$_t" "$_b" >> "$S_PAUSE_F"
  _t=$((_t + 300)); _i=$((_i + 1))
done
pause_on="$(replay_rcs "$S_PAUSE_F" "$TMPROOT/state-pause-on")"
pause_off="$(replay_rcs "$S_PAUSE_F" "$TMPROOT/state-pause-off" FREE_SPACE_STOPPED_MIN=0)"
first_four_after(){ # first_four_after <epoch> <list>: the first epoch at or after it that exited 4
  local p; for p in $2; do [ "${p%%:*}" -ge "$1" ] && [ "${p#*:}" = 4 ] && { printf '%s' "${p%%:*}"; return; }; done
}
pause_new="$(first_four_after "$PAUSE_END" "$pause_on")"
pause_old="$(first_four_after "$PAUSE_END" "$pause_off")"
check "the rule as it was (FREE_SPACE_STOPPED_MIN=0) is still warning when the pause ends, so this fixture measures the delay" \
  "$([ "${pause_old:-x}" = "$PAUSE_END" ] && echo ok || echo "its first exit 4 from the end of the pause: ${pause_old:-never}")"
check "a fall that pauses for an hour stands down in the pause" \
  "$(grep -q " $PAUSE_END:0" <<< " $pause_on" && echo ok || echo "replayed: $pause_on")"
check "and warns again within 30 minutes of starting again" \
  "$([ -n "$pause_new" ] && [ -n "$pause_old" ] && [ $((pause_new - PAUSE_END)) -le 1800 ] && echo ok || echo "first exit 4 after the pause: now ${pause_new:-never}, before ${pause_old:-never}")"
echo "test-check-free-space: a fall resuming after a pause warned $(( (${pause_new:-$PAUSE_END} - PAUSE_END) / 60 )) minute(s) after it resumed, against $(( (${pause_old:-$PAUSE_END} - PAUSE_END) / 60 )) before this change (fixture readings every 5 minutes)."

# THE FLOOR DOES NOT WAIT: a drop that stops UNDER the floor is exit 3 at every reading under it,
# the stand down included. 60 GB, then 15 GB within ten minutes, then an hour flat. Fixture readings.
S_FLOOR_F="$TMPROOT/floor-drop.readings"; : > "$S_FLOOR_F"
_t=$((T0 - 6000)); _i=0
while [ "$_t" -le "$T0" ]; do
  if [ "$_t" -lt $((T0 - 4200)) ]; then _b=$((60 * GB)); else _b=$((15 * GB + (_i % 2) * GB / 5)); fi
  printf '%s %s\n' "$_t" "$_b" >> "$S_FLOOR_F"
  _t=$((_t + 300)); _i=$((_i + 1))
done
floor_rcs="$(replay_rcs "$S_FLOOR_F" "$TMPROOT/state-floor-drop")"
floor_bad=""
for _p in $floor_rcs; do
  [ "${_p%%:*}" -ge $((T0 - 4200)) ] && [ "${_p#*:}" != 3 ] && floor_bad="$floor_bad ${_p}"
done
check "a drop that stops under the floor is exit 3 at every reading under it, stood down or not" \
  "$([ -z "$floor_bad" ] && echo ok || echo "not 3 at:$floor_bad")"

# ---- A WARNING'S READINGS ARE KEPT PAST THE SIX HOUR WINDOW (claude-config#3157) ----
# The readings file holds only FREE_SPACE_WINDOW_HOURS of history, so by the morning after a warning
# the readings behind it are gone; the 2026-11-16 night replayed above survived only because a
# session printed the file into its transcript (L202). So an exit 3 or 4 keeps a copy of the
# readings in the window, with the verdict line and its exit code. A new file starts at most once a
# window per volume; every other warning appends its new readings (and a new verdict's line) to the
# newest file. Each is kept FREE_SPACE_WARNING_KEEP_DAYS (Dan's decision on #3157: 14 days, then
# deleted automatically).
# Every case names its own state folder, so the copies land beside it (the default when the
# readings are moved) unless a case names a folder for them.
kept_copies(){ # kept_copies <folder>: the copies the check named there, one per line
  ls -1 "$1" 2>/dev/null | grep -E '^free-space-warning-[A-Za-z0-9_]+-[0-9]+-exit[34]\.readings$' || true
}
count_copies(){ local l; l="$(kept_copies "$1")"; if [ -z "$l" ]; then echo 0; else grep -c . <<< "$l"; fi; }
# The first of them, read into a variable rather than through head, which can cut the producer off.
first_copy(){ local l; l="$(kept_copies "$1")"; printf '%s' "${l%%$'\n'*}"; }

# A warning writes one copy, holding the verdict line, its exit code and the readings.
S_K1="$TMPROOT/state-keep-one"; mkdir -p "$S_K1"
probe "$((7 * GB))" "$T0" "$S_K1"; k1_msg="$PROBE_MSG"
check "a warning keeps one copy of its readings" \
  "$([ "$(count_copies "$S_K1/warnings")" = 1 ] && echo ok || echo "copies: $(ls -1 "$S_K1/warnings" 2>&1 | tr '\n' ' ')")"
k1_file="$S_K1/warnings/$(first_copy "$S_K1/warnings")"
check "the copy is named for the volume, the instant and the exit code" \
  "$([ "$(kept_copies "$S_K1/warnings")" = "free-space-warning-_fixture-$T0-exit3.readings" ] && echo ok || echo "named: $(kept_copies "$S_K1/warnings")")"
check "the copy holds the verdict line the warning printed" \
  "$(grep -qF "$(head -1 <<< "$k1_msg")" "$k1_file" 2>/dev/null && echo ok || echo "copy: $(cat "$k1_file" 2>&1)")"
check "the copy holds the exit code" \
  "$(grep -qE '^# exit 3$' "$k1_file" 2>/dev/null && echo ok || echo "copy: $(cat "$k1_file" 2>&1)")"
check "the copy holds the reading itself" \
  "$(grep -qxF "$T0 $((7 * GB))" "$k1_file" 2>/dev/null && echo ok || echo "copy: $(cat "$k1_file" 2>&1)")"
check "the warning still says nothing about the copy when it was kept" \
  "$(! grep -qi 'copy' <<< "$k1_msg" && echo ok || echo "said: $k1_msg")"

# A continuing warning does not write another: the check runs on every prompt of every session. Its
# readings are added to the copy it has, so the readings behind every later verdict are kept too.
probe "$((7 * GB))" "$((T0 + 60))" "$S_K1"
probe "$((6 * GB))" "$((T0 + 600))" "$S_K1"
check "a warning that carries on writes no second copy" \
  "$([ "$(count_copies "$S_K1/warnings")" = 1 ] && echo ok || echo "copies: $(kept_copies "$S_K1/warnings" | tr '\n' ' ')")"
check "and its later readings are added to the copy it has" \
  "$(grep -qxF "$((T0 + 600)) $((6 * GB))" "$k1_file" 2>/dev/null && echo ok || echo "copy: $(cat "$k1_file" 2>&1)")"

# A warning after the disk had room again, inside the same window, is added to the same copy rather
# than starting a file of its own: a disk hovering at the floor dips on every build, and a file per
# dip had no bound (the lessons review at baed01d). The readings with room between are added too,
# since they are behind the new verdict, and so is that verdict, because it is a new one.
probe "$((200 * GB))" "$((T0 + 900))" "$S_K1"
probe "$((7 * GB))" "$((T0 + 1200))" "$S_K1"
check "a warning after the disk had room again, inside the window, writes no new copy" \
  "$([ "$(count_copies "$S_K1/warnings")" = 1 ] && echo ok || echo "copies: $(kept_copies "$S_K1/warnings" | tr '\n' ' ')")"
check "the copy then holds every reading behind that warning, the one with room included" \
  "$(grep -qxF "$((T0 + 900)) $((200 * GB))" "$k1_file" 2>/dev/null && grep -qxF "$((T0 + 1200)) $((7 * GB))" "$k1_file" && grep -qxF "$T0 $((7 * GB))" "$k1_file" && echo ok || echo "copy: $(cat "$k1_file" 2>&1)")"
check "and the new warning's verdict, with its time" \
  "$(grep -qE "^# exit 3 at $((T0 + 1200)): claude-sync: only " "$k1_file" 2>/dev/null && echo ok || echo "copy: $(cat "$k1_file" 2>&1)")"
check "but a warning that carries on adds no verdict line of its own" \
  "$(! grep -qE "^# exit 3 at $((T0 + 60)):" "$k1_file" 2>/dev/null && echo ok || echo "copy: $(cat "$k1_file" 2>&1)")"
# A restart empties the temporary folder, and the episode record with it. The copy in its own
# folder is still found, so a restart does not start a new file inside the window either.
rm -f "$S_K1/_fixture.warning-copy"
probe "$((7 * GB))" "$((T0 + 1500))" "$S_K1"
check "a warning after the episode record was lost still adds to the copy inside the window" \
  "$([ "$(count_copies "$S_K1/warnings")" = 1 ] && grep -qxF "$((T0 + 1500)) $((7 * GB))" "$k1_file" && echo ok || echo "copies: $(kept_copies "$S_K1/warnings" | tr '\n' ' '), copy: $(cat "$k1_file" 2>&1)")"
check "without adding a reading it already held a second time" \
  "$([ "$(grep -cxF "$((T0 + 1200)) $((7 * GB))" "$k1_file")" = 1 ] && echo ok || echo "copy: $(cat "$k1_file" 2>&1)")"

# A warning that lasts longer than the window keeps a fresh copy once the last one's readings have
# all left the window, so no reading of a long episode is lost, and never more often than that.
S_KLONG="$TMPROOT/state-keep-long"; mkdir -p "$S_KLONG"
_t="$T0"; _i=0
while [ "$_i" -lt 14 ]; do probe "$((7 * GB))" "$_t" "$S_KLONG"; _t=$((_t + 1800)); _i=$((_i + 1)); done
# The fixture's 14 readings (set here, not measured) half an hour apart span six and a half hours:
# one copy at T0, one at T0 + 6 hours.
check "a warning lasting past the window keeps one more copy per window, no more" \
  "$([ "$(count_copies "$S_KLONG/warnings")" = 2 ] && [ -f "$S_KLONG/warnings/free-space-warning-_fixture-$((T0 + 21600))-exit3.readings" ] && echo ok || echo "copies: $(kept_copies "$S_KLONG/warnings" | tr '\n' ' ')")"

# A DISK FLAPPING AT THE FLOOR STILL HAS A BOUND. A day of readings ten minutes apart (the
# fixture's, set here, not measured) that cross the floor every 10 to 20 minutes, as a disk does
# when every build takes a few GB just under it and gives them back. A new file starts at most once
# a window, so a day holds at most four, however often it dips; and every reading up to the last
# warning is in the copies taken together, so the bound costs no reading.
S_KFLAP="$TMPROOT/state-keep-flap"; mkdir -p "$S_KFLAP"
flap_all=""; flap_last_warn=""; _t="$T0"; _i=0
while [ "$_i" -lt 144 ]; do
  case $((_i % 5)) in 0|3) _b=$((7 * GB)) ;; *) _b=$((30 * GB)) ;; esac
  probe "$_b" "$_t" "$S_KFLAP"
  flap_all="$flap_all$_t $_b
"
  case "$PROBE_RC" in 3|4) flap_last_warn="$_t" ;; esac
  _t=$((_t + 600)); _i=$((_i + 1))
done
flap_n="$(count_copies "$S_KFLAP/warnings")"
check "a day flapping across the floor every 10 to 20 minutes keeps at most four copies" \
  "$([ -n "$flap_last_warn" ] && [ "$flap_n" -ge 1 ] && [ "$flap_n" -le 4 ] && echo ok || echo "copies: $flap_n, last warning at ${flap_last_warn:-never}")"
flap_union="$(cat "$S_KFLAP"/warnings/free-space-warning-* 2>/dev/null || true)"
flap_missing=""
while read -r _t _b; do
  [ -n "$_t" ] || continue
  [ "$_t" -le "${flap_last_warn:-0}" ] || continue
  grep -qxF "$_t $_b" <<< "$flap_union" || flap_missing="$flap_missing $_t"
done <<EOF
$flap_all
EOF
check "and every reading of that day up to its last warning is in them" \
  "$([ -n "$flap_last_warn" ] && [ -z "$flap_missing" ] && echo ok || echo "missing:$flap_missing")"
flap_bytes="$(cat "$S_KFLAP"/warnings/free-space-warning-* 2>/dev/null | wc -c | tr -d ' ')"
echo "test-check-free-space: a flapping day kept $flap_n copies, $flap_bytes bytes in all (measured by this run)."

# A disk with room keeps nothing and makes no folder for copies.
S_KFINE="$TMPROOT/state-keep-fine"; mkdir -p "$S_KFINE"
probe "$((200 * GB))" "$T0" "$S_KFINE"
check "a disk with room keeps no copy and makes no folder for them" \
  "$([ ! -e "$S_KFINE/warnings" ] && echo ok || echo "found: $(ls -1 "$S_KFINE/warnings" 2>&1 | tr '\n' ' ')")"

# The copy replays: its readings, fed back through the check one at a time as the 2026-11-16 night
# is above, give the same verdict. This is the falling half, exit 4, from that same real night and
# the fixture's lasting fall after it.
S_KREP="$TMPROOT/state-keep-replay"; mkdir -p "$S_KREP"
while read -r _t _b; do probe "$_b" "$_t" "$S_KREP"; done <<< "$SPIKE_NIGHT"
_t=1794889062; _b=106140241920; _i=0
while [ "$_i" -lt 18 ]; do _t=$((_t + 300)); _b=$((_b - 3 * GB)); _i=$((_i + 1)); probe "$_b" "$_t" "$S_KREP"; done
rep_file="$S_KREP/warnings/$(first_copy "$S_KREP/warnings")"
# Matched with case on a variable, not a pipe into grep -q, which can cut the producer off.
rep_copies="$(kept_copies "$S_KREP/warnings")"; rep_has4="no"
case "$rep_copies" in *-exit4.readings*) rep_has4="yes" ;; esac
check "a falling warning keeps a copy too, named for exit 4" \
  "$([ "$rep_has4" = yes ] && echo ok || echo "copies: $(ls -1 "$S_KREP/warnings" 2>&1 | tr '\n' ' ')")"
S_KREP2="$TMPROOT/state-keep-replayed"; mkdir -p "$S_KREP2"; rep_rc=""
rep_lines="$(grep -v '^#' "$rep_file" 2>/dev/null || true)"
while read -r _t _b; do
  [ -n "$_t" ] || continue
  probe "$_b" "$_t" "$S_KREP2"; rep_rc="$PROBE_RC"
done <<EOF
$rep_lines
EOF
check "the copy's readings replayed through the check give the same exit 4" \
  "$([ "$rep_rc" = 4 ] && echo ok || echo "replayed to exit '${rep_rc:-<no readings>}' from $(sed -n 1,5p "$rep_file" 2>&1)")"
# Every setting that decides between 4 and 0 is in the copy's settings line, the stand down's
# included (#3608), or a copy made with it set otherwise replays to a different verdict.
check "the copy's settings line names the stand down window it was judged by" \
  "$(grep -q '^# settings: .*FREE_SPACE_PERSIST_MIN=30 FREE_SPACE_STOPPED_MIN=30$' "$rep_file" && echo ok || echo "settings: $(grep '^# settings' "$rep_file" 2>&1)")"
check "and the give back window it was judged by (#3636)" \
  "$(grep -q '^# settings: .* FREE_SPACE_GIVEBACK_MIN=30 ' "$rep_file" && echo ok || echo "settings: $(grep '^# settings' "$rep_file" 2>&1)")"
rep_size="$(wc -c < "$rep_file" 2>/dev/null | tr -d ' ')"
check "a copy of a busy night's readings stays small (under 8 KB)" \
  "$([ -n "$rep_size" ] && [ "$rep_size" -lt 8192 ] && echo ok || echo "size: ${rep_size:-unread} bytes")"

# Copies older than the keep are deleted, younger ones kept, on any run, a disk with room included,
# so copies do not outlive Dan's 14 days just because no warning came along to sweep them.
S_KAGE="$TMPROOT/state-keep-age"; mkdir -p "$S_KAGE/warnings"
old_copy="$S_KAGE/warnings/free-space-warning-_fixture-$((T0 - 15 * 86400))-exit3.readings"
young_copy="$S_KAGE/warnings/free-space-warning-_fixture-$((T0 - 13 * 86400))-exit4.readings"
other_vol="$S_KAGE/warnings/free-space-warning-_System_Volumes_Data-$((T0 - 15 * 86400))-exit3.readings"
printf '# exit 3\n' > "$old_copy"; printf '# exit 4\n' > "$young_copy"; printf '# exit 3\n' > "$other_vol"
# Files the check never named, old enough that a looser rule would take them. None may go.
for _f in notes.txt "free-space-warning-_fixture-$((T0 - 20 * 86400))-exit3.readings.bak" \
          "free-space-warning-_fixture-$((T0 - 20 * 86400))-exit3.txt" \
          "xfree-space-warning-_fixture-$((T0 - 20 * 86400))-exit3.readings" \
          "free-space-warning-_fixture-abc-exit3.readings" \
          "free-space-warning-_fixture-$((T0 - 20 * 86400))-exit5.readings" \
          "free-space-warning-_fixture-$((T0 - 20 * 86400))-exit3.readings.$$"; do
  printf 'not the check'"'"'s\n' > "$S_KAGE/warnings/$_f"
done
mkdir -p "$S_KAGE/warnings/free-space-warning-_fixture-$((T0 - 20 * 86400))-exit3.readings.d"
probe "$((200 * GB))" "$T0" "$S_KAGE"
check "a copy older than 14 days is deleted, on a run where the disk has room" \
  "$([ ! -e "$old_copy" ] && echo ok || echo "still there: $old_copy")"
check "a copy older than 14 days is deleted whichever volume it was for" \
  "$([ ! -e "$other_vol" ] && echo ok || echo "still there: $other_vol")"
check "a copy younger than 14 days is kept" \
  "$([ -f "$young_copy" ] && echo ok || echo "deleted: $young_copy")"
check "no file the check did not name is ever deleted from that folder" \
  "$([ "$(ls -1 "$S_KAGE/warnings" | grep -vxF "$(basename "$young_copy")" | grep -c .)" = 8 ] && echo ok || echo "left: $(ls -1 "$S_KAGE/warnings" | tr '\n' ' ')")"
# The sweep is a loop over the folder, so it runs at most once an hour (--report aside): a copy
# that expires a minute after a sweep is still there a minute later, and gone an hour on.
late_copy="$S_KAGE/warnings/free-space-warning-_fixture-$((T0 - 14 * 86400 + 30))-exit3.readings"
printf '# exit 3\n' > "$late_copy"
probe "$((200 * GB))" "$((T0 + 60))" "$S_KAGE"
check "the sweep does not run again within the hour" \
  "$([ -f "$late_copy" ] && echo ok || echo "swept a minute after the last sweep: $late_copy")"
probe "$((200 * GB))" "$((T0 + 3600))" "$S_KAGE"
check "and does an hour after the last one, so a copy is gone within an hour of its 14 days" \
  "$([ ! -e "$late_copy" ] && [ -f "$young_copy" ] && echo ok || echo "left: $(ls -1 "$S_KAGE/warnings" | tr '\n' ' ')")"
# The keep is a setting, in the script's naming style, and a bad one is refused rather than read as 0.
FREE_SPACE_WARNING_KEEP_DAYS=7 probe "$((200 * GB))" "$((T0 + 7200))" "$S_KAGE"
check "FREE_SPACE_WARNING_KEEP_DAYS shortens the keep" \
  "$([ ! -e "$young_copy" ] && echo ok || echo "a 13 day old copy survived a 7 day keep")"
FREE_SPACE_WARNING_KEEP_DAYS=abc probe "$((200 * GB))" "$((T0 + 7260))" "$S_KAGE"
check "a FREE_SPACE_WARNING_KEEP_DAYS that is not a number is refused by name" \
  "$([ "$PROBE_RC" -eq 2 ] && grep -q 'FREE_SPACE_WARNING_KEEP_DAYS' <<< "$PROBE_MSG" && echo ok || echo "exit $PROBE_RC, said: $PROBE_MSG")"

# The copy cannot be written (a full disk is exactly when this runs): the warning still prints and
# keeps its exit code, the failure is said in one line, and nothing else spills out.
S_KRO="$TMPROOT/state-keep-readonly"; mkdir -p "$S_KRO/warnings"; chmod 555 "$S_KRO/warnings"
probe "$((7 * GB))" "$T0" "$S_KRO"; ro_msg="$PROBE_MSG"; ro_rc="$PROBE_RC"
# A user who can write into a mode 555 folder (root) cannot set this case up, so it says so rather
# than reading as the check failing to say the copy was lost (L411).
if ( : > "$S_KRO/warnings/.can-write" ) 2>/dev/null; then
  rm -f "$S_KRO/warnings/.can-write"
  check "a copy that cannot be written leaves the warning as it was" "UNMEASURED: this user can write into a mode 555 folder (root?), so a copy that cannot be written cannot be set up here"
else
  check "a copy that cannot be written leaves the warning's exit code alone" \
    "$([ "$ro_rc" -eq 3 ] && echo ok || echo "exit $ro_rc")"
  check "a copy that cannot be written leaves the warning itself printed" \
    "$(grep -q 'under the .* floor' <<< "$ro_msg" && echo ok || echo "said: $ro_msg")"
  check "a copy that cannot be written is said, in exactly one line" \
    "$([ "$(grep -ci 'could not keep a copy' <<< "$ro_msg")" = 1 ] && echo ok || echo "said: $ro_msg")"
  check "and the shell's own error does not spill into the warning" \
    "$(! grep -qi 'permission denied\|no such file' <<< "$ro_msg" && echo ok || echo "said: $ro_msg")"
  # The control for the check above: a write into that folder does make the shell say those words,
  # so their absence from the warning means they were kept out, not that they were never said.
  ro_ctl="$( ( : > "$S_KRO/warnings/.control" ) 2>&1 || true)"
  check "control: a write into that folder makes the shell say permission denied" \
    "$(grep -qi 'permission denied' <<< "$ro_ctl" && echo ok || echo "said: ${ro_ctl:-nothing}")"
fi
# Once it can be written again, the same episode keeps its copy: a failed copy is retried.
chmod 755 "$S_KRO/warnings"
probe "$((7 * GB))" "$((T0 + 60))" "$S_KRO"
check "a copy that failed is kept on the next warning once it can be written" \
  "$([ "$(count_copies "$S_KRO/warnings")" = 1 ] && ! grep -qi 'could not keep a copy' <<< "$PROBE_MSG" && echo ok || echo "copies: $(kept_copies "$S_KRO/warnings" | tr '\n' ' '), said: $PROBE_MSG")"
# A folder that cannot even be made (a file stands where it would go).
S_KFILE="$TMPROOT/state-keep-file"; mkdir -p "$S_KFILE"; printf 'x\n' > "$S_KFILE/warnings"
probe "$((7 * GB))" "$T0" "$S_KFILE"
check "a folder for copies that cannot be made is said in one line, with the warning intact" \
  "$([ "$PROBE_RC" -eq 3 ] && [ "$(grep -ci 'could not keep a copy' <<< "$PROBE_MSG")" = 1 ] && ! grep -qi 'not a directory\|file exists' <<< "$PROBE_MSG" && echo ok || echo "exit $PROBE_RC, said: $PROBE_MSG")"
# Its control: making that folder, or writing a file inside it, does make the system say those words.
kf_ctl="$( { mkdir -p "$S_KFILE/warnings"; : > "$S_KFILE/warnings/x"; } 2>&1 || true)"
check "control: making that folder or writing in it says file exists or not a directory" \
  "$(grep -qi 'file exists\|not a directory' <<< "$kf_ctl" && echo ok || echo "said: ${kf_ctl:-nothing}")"
# The episode record is claimed by creating it, then its time is written into it. On a disk too full
# to write even that, the claim leaves the record empty, which is nobody's claim: read as another
# session's, it stopped every copy, silently, for as long as the disk stayed full. The write is made
# to fail here by a printf that refuses only while noclobber is on, which only the claim runs under.
S_KEMPTY="$TMPROOT/state-keep-empty-claim"; mkdir -p "$S_KEMPTY"
printf(){ if [[ $- == *C* ]]; then return 1; fi; builtin printf "$@"; }
export -f printf
probe "$((7 * GB))" "$T0" "$S_KEMPTY"
unset -f printf
check "a claim left empty by a failed write is not read as another session's copy" \
  "$([ "$(count_copies "$S_KEMPTY/warnings")" = 1 ] && [ "$PROBE_RC" -eq 3 ] && echo ok || echo "exit $PROBE_RC, copies: $(kept_copies "$S_KEMPTY/warnings" | tr '\n' ' '), said: $PROBE_MSG")"
probe "$((7 * GB))" "$((T0 + 60))" "$S_KEMPTY"
check "and once that copy is kept, the warning carrying on writes no second one" \
  "$([ "$(count_copies "$S_KEMPTY/warnings")" = 1 ] && echo ok || echo "copies: $(kept_copies "$S_KEMPTY/warnings" | tr '\n' ' ')")"
# An append whose readings cannot be written (a full disk, after the file was opened) must not be
# read as done because the verdict line after it had nothing to add: that moved the record past
# readings the copy never got (the lessons review at 5e796fc). The write is made to fail here by a
# printf that refuses only the text holding this run's reading, which only the append prints.
S_KAPPEND="$TMPROOT/state-keep-append-fails"; mkdir -p "$S_KAPPEND"
probe "$((7 * GB))" "$T0" "$S_KAPPEND"
FAIL_READING="$((T0 + 60)) $((7 * GB))"; export FAIL_READING
printf(){ if [[ "${2:-}" == *"$FAIL_READING"* ]]; then return 1; fi; builtin printf "$@"; }
export -f printf
probe "$((7 * GB))" "$((T0 + 60))" "$S_KAPPEND"
unset -f printf; unset FAIL_READING
check "an append whose readings could not be written is said, with the warning intact" \
  "$([ "$PROBE_RC" -eq 3 ] && [ "$(grep -ci 'could not add the readings' <<< "$PROBE_MSG")" = 1 ] && echo ok || echo "exit $PROBE_RC, said: $PROBE_MSG")"
probe "$((7 * GB))" "$((T0 + 120))" "$S_KAPPEND"
check "and the readings it could not add are added by the next warning" \
  "$(grep -qxF "$((T0 + 60)) $((7 * GB))" "$S_KAPPEND/warnings/$(first_copy "$S_KAPPEND/warnings")" 2>/dev/null && echo ok || echo "copy: $(cat "$S_KAPPEND/warnings/$(first_copy "$S_KAPPEND/warnings")" 2>&1)")"

# Where the copies go. Named outright, they go there; otherwise beside the readings when those were
# moved (every suite moves them, so no suite writes into the real folder), else per Mac under
# ~/.claude/state, never the temporary folder, which macOS empties at every restart.
S_KNAMED="$TMPROOT/state-keep-named"; mkdir -p "$S_KNAMED"
FREE_SPACE_WARNINGS_DIR="$TMPROOT/named-warnings" probe "$((7 * GB))" "$T0" "$S_KNAMED"
check "FREE_SPACE_WARNINGS_DIR names where the copies go" \
  "$([ "$(count_copies "$TMPROOT/named-warnings")" = 1 ] && [ ! -e "$S_KNAMED/warnings" ] && echo ok || echo "named folder: $(ls -1 "$TMPROOT/named-warnings" 2>&1 | tr '\n' ' ')")"
K_HOME="$TMPROOT/keep-home"; mkdir -p "$K_HOME" "$TMPROOT/keep-tmpdir"
env -u FREE_SPACE_STATE_DIR -u FREE_SPACE_WARNINGS_DIR HOME="$K_HOME" TMPDIR="$TMPROOT/keep-tmpdir/" \
  FREE_SPACE_BYTES="$((7 * GB))" FREE_SPACE_NOW="$T0" FREE_SPACE_PATH=/fixture bash "$CHECK" > /dev/null 2>&1
check "with nothing named, the copies are kept per Mac under ~/.claude/state, not in the temporary folder" \
  "$([ "$(count_copies "$K_HOME/.claude/state/free-space-warnings")" = 1 ] && echo ok || echo "home: $(ls -R "$K_HOME" 2>&1 | tr '\n' ' ')")"

# --report on a warning says where its copy is, so a person triaging can find it (L546).
S_KREPORT="$TMPROOT/state-keep-report"; mkdir -p "$S_KREPORT"
rprobe "$((7 * GB))" "$T0" "$S_KREPORT"
check "--report on a warning names the copy of its readings and how long it is kept" \
  "$(grep -qF "$S_KREPORT/warnings/free-space-warning-_fixture-$T0-exit3.readings" <<< "$PROBE_MSG" && grep -q '14 days' <<< "$PROBE_MSG" && echo ok || echo "said: $PROBE_MSG")"

# ---- falling fast, while still above the floor ----
# 240 GB now, 300 GB three hours ago: 20 GB an hour, so zero is twelve hours out. That is outside
# the six hour horizon, so it must NOT fire: a warning that fires on any fall at all is the noise
# this is trying to avoid.
S_SLOW="$TMPROOT/state-slow"; mkdir -p "$S_SLOW"
probe "$((300 * GB))" "$((T0 - 10800))" "$S_SLOW"
probe "$((240 * GB))" "$T0" "$S_SLOW"; slow_msg="$PROBE_MSG"
check "a fall that does not reach zero inside the horizon stays quiet" \
  "$([ "$PROBE_RC" -eq 0 ] && echo ok || echo "exit $PROBE_RC, said: $slow_msg")"

# 60 GB now, 300 GB three hours ago: 80 GB an hour, so zero is 45 minutes out. Every number in
# this section is set by the fixture beside it and not measured from anything.
S_FAST="$TMPROOT/state-fast"; mkdir -p "$S_FAST"
probe "$((300 * GB))" "$((T0 - 10800))" "$S_FAST"
probe "$((60 * GB))" "$T0" "$S_FAST"; fast_msg="$PROBE_MSG"
check "a fall that reaches zero inside the horizon exits 4" \
  "$([ "$PROBE_RC" -eq 4 ] && echo ok || echo "exit $PROBE_RC, said: $fast_msg")"
check "and reports the RATE it measured, not just the number left" \
  "$(grep -qi 'per hour' <<< "$fast_msg" && echo ok || echo "said: $fast_msg")"
# A rate is only a measurement if the reader can tell what it was measured over (L11, L316).
check "and says over how long it measured that rate" \
  "$(grep -qiE 'over .*(hour|minute)' <<< "$fast_msg" && echo ok || echo "said: $fast_msg")"
# The words the swap verdict below must never say (#2559), seen here where they are said.
check "and says it is above the floor but not for long" \
  "$(grep -q 'not for long' <<< "$fast_msg" && echo ok || echo "said: $fast_msg")"

# ---- two readings too close together are not a rate ----
# The same 240 GB fall, over four minutes instead of three hours. Extrapolated it is a catastrophe;
# measured, it is one prompt following another while something wrote a file. Refusing here is what
# keeps the warning worth reading.
S_TWITCH="$TMPROOT/state-twitch"; mkdir -p "$S_TWITCH"
probe "$((300 * GB))" "$((T0 - 240))" "$S_TWITCH"
probe "$((60 * GB))" "$T0" "$S_TWITCH"; twitch_msg="$PROBE_MSG"
check "a fall measured over minutes is not reported as a rate" \
  "$([ "$PROBE_RC" -eq 0 ] && echo ok || echo "exit $PROBE_RC, said: $twitch_msg")"

# ---- a disk both low AND falling fast reports the floor, and still carries the rate ----
S_BOTH="$TMPROOT/state-both"; mkdir -p "$S_BOTH"
probe "$((100 * GB))" "$((T0 - 10800))" "$S_BOTH"
probe "$((5 * GB))" "$T0" "$S_BOTH"; both_msg="$PROBE_MSG"
check "a disk that is low and falling reports the more urgent of the two" \
  "$([ "$PROBE_RC" -eq 3 ] && echo ok || echo "exit $PROBE_RC, said: $both_msg")"
check "and still carries the rate, so the reader knows how long they have" \
  "$(grep -qi 'per hour' <<< "$both_msg" && echo ok || echo "said: $both_msg")"

# ---- space going back UP is not a warning ----
S_UP="$TMPROOT/state-up"; mkdir -p "$S_UP"
probe "$((100 * GB))" "$((T0 - 10800))" "$S_UP"
probe "$((250 * GB))" "$T0" "$S_UP"; up_msg="$PROBE_MSG"
check "space being freed is not reported as a fall" \
  "$([ "$PROBE_RC" -eq 0 ] && echo ok || echo "exit $PROBE_RC, said: $up_msg")"

# ---- readings older than the window are not used ----
# 300 GB two days ago and 240 GB now is a fall of 60 GB, but across a window nothing here claims to
# describe. The old reading is pruned, which leaves one reading and therefore no rate at all.
S_OLD="$TMPROOT/state-old"; mkdir -p "$S_OLD"
probe "$((300 * GB))" "$((T0 - 172800))" "$S_OLD"
probe "$((10 * GB))" "$T0" "$S_OLD"; old_msg="$PROBE_MSG"
check "a reading from outside the window is not used as the other end of a rate" \
  "$(grep -q 'GB free on' <<< "$old_msg" && ! grep -qi 'per hour' <<< "$old_msg" && echo ok || echo "said: $old_msg")"
check "and the floor is still reported from the reading it does have" \
  "$([ "$PROBE_RC" -eq 3 ] && echo ok || echo "exit $PROBE_RC, said: $old_msg")"

# ---- the state file does not grow without bound ----
S_MANY="$TMPROOT/state-many"; mkdir -p "$S_MANY"
i=0
while [ "$i" -lt 60 ]; do
  probe "$((200 * GB))" "$((T0 - 172800 + i * 60))" "$S_MANY"
  i=$((i + 1))
done
probe "$((200 * GB))" "$T0" "$S_MANY"
# The readings file by name: the daily swap record beside it is bounded by a case of its own.
many_lines="$(grep -c . "$S_MANY/_fixture" 2>/dev/null || true)"
check "readings outside the window are pruned rather than accumulating for ever" \
  "$([ "${many_lines:-0}" -ge 1 ] && [ "${many_lines:-999}" -le 5 ] && echo ok || echo "$many_lines line(s) kept")"

# ---- the check is what takes the reading, so running it records one ----
S_REC="$TMPROOT/state-rec"; mkdir -p "$S_REC"
probe "$((200 * GB))" "$T0" "$S_REC"
rec_lines="$(cat "$S_REC"/* 2>/dev/null | grep -c . || true)"
check "a run records the reading it took, so the next run has something to compare against" \
  "$([ "${rec_lines:-0}" -ge 1 ] && echo ok || echo "$rec_lines line(s) recorded")"

# ---- the reading itself, which every check above deliberately supplies rather than takes ----
# Every scenario above hands the check a number, so none of them exercises the one line that turns
# a real filesystem into one (L3, L535: the branch that ships is the branch nothing ran). This does
# run df, against `/`, which exists on this Mac and on every Linux runner, and it is still not a
# test about how full this machine happens to be: with a floor of 0 nothing can be under it, and
# with an absurd floor everything is. What is actually asserted is that the parse produced a
# number at all, in the unit it claims.
S_DF="$TMPROOT/state-df"; mkdir -p "$S_DF"
df_ok="$(FREE_SPACE_NOW="$T0" FREE_SPACE_STATE_DIR="$S_DF" FREE_SPACE_PATH=/ FREE_SPACE_FLOOR_GB=0 \
  bash "$CHECK" 2>&1)"; df_ok_rc=$?
check "a real df reading parses, and nothing is under a floor of zero" \
  "$([ "$df_ok_rc" -eq 0 ] && [ -z "$df_ok" ] && echo ok || echo "exit $df_ok_rc, said: $df_ok")"
S_DF2="$TMPROOT/state-df2"; mkdir -p "$S_DF2"
df_low="$(FREE_SPACE_NOW="$T0" FREE_SPACE_STATE_DIR="$S_DF2" FREE_SPACE_PATH=/ \
  FREE_SPACE_FLOOR_GB=99999999 bash "$CHECK" 2>&1)"; df_low_rc=$?
check "and the same reading is reported against a floor nothing can clear" \
  "$([ "$df_low_rc" -eq 3 ] && echo ok || echo "exit $df_low_rc, said: $df_low")"
# The positive control on the two above: a floor test passes whatever df said, including nothing,
# so this is what actually proves a NUMBER came out of the parse (L171, L98).
check "and that reading really is a number of GB, which is what proves df was parsed" \
  "$(grep -qE '^claude-sync: only [0-9]+(\.[0-9])? (GB|MB|KB) free on /,' <<< "$df_low" && echo ok || echo "said: $df_low")"

# ---- --report: the disk-full skill's rate step reads this, rather than measuring again (#683) ----
# The skill's step 2 used to compute a rate itself, with awk strftime (macOS awk has no such
# function, so it failed on the Mac it was written for) and a five minute foreground sleep (which
# the Bash tool refuses). This check already measures the rate, with refusals that keep a twitch
# from reading as a trend, so the skill asks it. But the quiet default prints NOTHING on a healthy
# disk, which is right for a warning on every prompt and useless to somebody triaging: so --report
# always says how much is left, and either the rate or exactly why there is none (L11, L540).
# The exit codes are the same in both modes, because callers judge by those (L184).
# (rprobe, the --report form of probe, is defined beside probe at the top.)

# The quiet default stays quiet: the nudge relies on exit 0 saying nothing (claude-config#363).
S_QUIET="$TMPROOT/state-quiet"; mkdir -p "$S_QUIET"
probe "$((200 * GB))" "$T0" "$S_QUIET"
check "without --report a disk with room still prints nothing" \
  "$([ "$PROBE_RC" -eq 0 ] && [ -z "$PROBE_MSG" ] && echo ok || echo "exit $PROBE_RC, said: $PROBE_MSG")"

# First reading in the window: room, no rate, and the reason is that there is nothing to compare.
rprobe "$((200 * GB))" "$T0" "$TMPROOT/state-r-first"
check "--report on a disk with room exits 0, the same answer as the quiet mode" \
  "$([ "$PROBE_RC" -eq 0 ] && echo ok || echo "exit $PROBE_RC, said: $PROBE_MSG")"
check "--report says how much is left even when there is room" \
  "$(grep -q '^claude-sync: 214.7 GB free on /fixture' <<< "$PROBE_MSG" && echo ok || echo "said: $PROBE_MSG")"
check "--report on a first reading states no rate, and says it is the first reading" \
  "$(! grep -qi 'per hour' <<< "$PROBE_MSG" && grep -qi 'first reading' <<< "$PROBE_MSG" && echo ok || echo "said: $PROBE_MSG")"

# A slow fall over three hours: exit 0 (zero is outside the horizon) and the quiet mode says
# nothing, which is exactly the case somebody triaging needs the number for.
S_RSLOW="$TMPROOT/state-r-slow"
rprobe "$((300 * GB))" "$((T0 - 10800))" "$S_RSLOW"
rprobe "$((240 * GB))" "$T0" "$S_RSLOW"
check "--report states the rate of a fall the quiet mode keeps to itself" \
  "$([ "$PROBE_RC" -eq 0 ] && grep -q 'about 21.5 GB per hour' <<< "$PROBE_MSG" && echo ok || echo "exit $PROBE_RC, said: $PROBE_MSG")"

# Two readings minutes apart: no rate, and the reason is the span, with the minimum named.
S_RSHORT="$TMPROOT/state-r-short"
rprobe "$((300 * GB))" "$((T0 - 240))" "$S_RSHORT"
rprobe "$((280 * GB))" "$T0" "$S_RSHORT"
check "--report over a span too short states no rate and says the span is the reason" \
  "$([ "$PROBE_RC" -eq 0 ] && ! grep -qi 'per hour' <<< "$PROBE_MSG" && grep -q 'span only 4 minute(s)' <<< "$PROBE_MSG" && grep -q 'at least 10 minutes' <<< "$PROBE_MSG" && echo ok || echo "exit $PROBE_RC, said: $PROBE_MSG")"

# Free space went up across the window: not falling, said in those words.
S_RUP="$TMPROOT/state-r-up"
rprobe "$((100 * GB))" "$((T0 - 10800))" "$S_RUP"
rprobe "$((101 * GB))" "$T0" "$S_RUP"
check "--report on a disk that is not falling says so rather than stating a rate" \
  "$([ "$PROBE_RC" -eq 0 ] && ! grep -qi 'per hour' <<< "$PROBE_MSG" && grep -qi 'not falling' <<< "$PROBE_MSG" && echo ok || echo "exit $PROBE_RC, said: $PROBE_MSG")"

# A sawtooth: no rate, and the reason is the recovery, not a missing history.
S_RSAW="$TMPROOT/state-r-saw"
rprobe "$((150 * GB))" "$((T0 - 3600))" "$S_RSAW"
rprobe "$((35 * GB))"  "$((T0 - 2400))" "$S_RSAW"
rprobe "$((150 * GB))" "$((T0 - 1200))" "$S_RSAW"
rprobe "$((86 * GB))"  "$T0" "$S_RSAW"
check "--report after a recovery states no rate and names the recovery as the reason" \
  "$(! grep -qi 'per hour' <<< "$PROBE_MSG" && grep -qi 'went back up' <<< "$PROBE_MSG" && echo ok || echo "exit $PROBE_RC, said: $PROBE_MSG")"

# Under the floor with no rate: still exit 3, and the reason travels with it.
rprobe "$((7 * GB))" "$T0" "$TMPROOT/state-r-low"
check "--report under the floor still exits 3 and still says why there is no rate" \
  "$([ "$PROBE_RC" -eq 3 ] && grep -q '7.5 GB free on /fixture' <<< "$PROBE_MSG" && grep -qi 'first reading' <<< "$PROBE_MSG" && echo ok || echo "exit $PROBE_RC, said: $PROBE_MSG")"

# A mistyped flag must not fall back to the quiet mode, which on a healthy disk prints nothing and
# would read as a report with nothing in it (L320).
S_RTYPO="$TMPROOT/state-r-typo"; mkdir -p "$S_RTYPO"
typo_msg="$(FREE_SPACE_BYTES="$((200 * GB))" FREE_SPACE_NOW="$T0" FREE_SPACE_STATE_DIR="$S_RTYPO" \
  FREE_SPACE_PATH=/fixture bash "$CHECK" --reprot 2>&1)"; typo_rc=$?
check "an argument it does not know is refused by name, never run as the quiet mode" \
  "$([ "$typo_rc" -eq 2 ] && grep -q -- '--reprot' <<< "$typo_msg" && echo ok || echo "exit $typo_rc, said: $typo_msg")"

# And the report against a real df, which on this Mac is BSD df: the reading parses into GB.
S_RDF="$TMPROOT/state-r-df"; mkdir -p "$S_RDF"
rdf_msg="$(FREE_SPACE_NOW="$T0" FREE_SPACE_STATE_DIR="$S_RDF" FREE_SPACE_PATH=/ FREE_SPACE_FLOOR_GB=0 \
  bash "$CHECK" --report 2>&1)"; rdf_rc=$?
check "--report against a real df parses a number of GB" \
  "$([ "$rdf_rc" -eq 0 ] && grep -qE '^claude-sync: [0-9]+(\.[0-9])? (GB|MB|KB) free on /,' <<< "$rdf_msg" && echo ok || echo "exit $rdf_rc, said: $rdf_msg")"

# ---- the macOS symbol cache, named as a known cause on a low or falling verdict ----
# Measured 2026-10-04: the disk fell from 25 GB to 8 GB free, more than once, while Overture agents
# built and crash tested, and this warning said only that nothing here knew what was using it.
# The cause was /System/Library/Caches/com.apple.coresymbolicationd at 194 GB, filled by macOS
# whenever a crash report is written or a process is sampled. Only root can read inside it, so the
# check cannot size it, and the message has to say so rather than imply a size (L11). What it CAN
# read is when a file was last added to or removed from it.
SYMDIR="$TMPROOT/symbol-cache"; mkdir -p "$SYMDIR"
sym_mtime="$(stat -c %Y "$SYMDIR" 2>/dev/null || stat -f %m "$SYMDIR" 2>/dev/null)"
sym_probe(){   # sym_probe <free bytes> <epoch> <state dir> [cache dir]
  local out="$TMPROOT/sym-out"
  FREE_SPACE_BYTES="$1" FREE_SPACE_NOW="$2" FREE_SPACE_STATE_DIR="$3" FREE_SPACE_PATH=/fixture \
    FREE_SPACE_SYMBOL_CACHE="${4:-$SYMDIR}" bash "$CHECK" > "$out" 2>&1
  PROBE_RC=$?
  PROBE_MSG="$(cat "$out" 2>/dev/null || true)"
}
check "the suite could read the fixture folder's own change time" \
  "$([ -n "$sym_mtime" ] && echo ok || echo "stat gave nothing for $SYMDIR")"

S_SYM="$TMPROOT/state-sym-low"; mkdir -p "$S_SYM"
sym_probe "$((7 * GB))" "$((sym_mtime + 1800))" "$S_SYM"; sym_low="$PROBE_MSG"; sym_low_rc=$PROBE_RC
check "a low verdict still exits 3 with the symbol cache named" \
  "$([ "$sym_low_rc" -eq 3 ] && echo ok || echo "exit $sym_low_rc, said: $sym_low")"
check "a low verdict names the macOS symbol cache folder as a known cause" \
  "$(grep -q '/System/Library/Caches/com.apple.coresymbolicationd' <<< "$sym_low" && echo ok || echo "said: $sym_low")"
check "and says it is a cache macOS rebuilds" \
  "$(grep -qi 'rebuilds' <<< "$sym_low" && echo ok || echo "said: $sym_low")"
check "and says reading its size needs an administrator, rather than claiming one" \
  "$(grep -qi 'administrator' <<< "$sym_low" && grep -qi 'cannot say how big' <<< "$sym_low" && echo ok || echo "said: $sym_low")"
check "and gives the command that sizes it" \
  "$(grep -qxF 'sudo du -sh /System/Library/Caches/com.apple.coresymbolicationd' <<< "$sym_low" && echo ok || echo "said: $sym_low")"
check "and the command that clears it, emptying the folder rather than removing it" \
  "$(grep -qxF 'sudo find /System/Library/Caches/com.apple.coresymbolicationd -mindepth 1 -delete' <<< "$sym_low" && echo ok || echo "said: $sym_low")"
# A suspect, never a finding: the check measured no cause and must not read as if it had (L11).
check "and calls it a suspect nothing measured, not the cause" \
  "$(grep -q 'Nothing measured it' <<< "$sym_low" && grep -q 'or whether it is the cause' <<< "$sym_low" && echo ok || echo "said: $sym_low")"
# Sizing comes before clearing, and clearing is conditional on what the size shows (L9).
check "and puts sizing before clearing, with clearing left as Dan's decision" \
  "$(awk '/sudo du -sh/ { d = NR } /sudo find/ { f = NR } END { exit !(d && f && d < f) }' <<< "$sym_low" && grep -q 'you decide to clear it' <<< "$sym_low" && echo ok || echo "said: $sym_low")"
# One copy paste command per block, so Dan never has to pick a line out of a block (global rule).
sym_blocks="$(awk '/^```/ { if (inb) { print n; inb=0 } else { inb=1; n=0 }; next } inb { n++ }' <<< "$sym_low")"
check "each command sits alone in its own code block" \
  "$([ "$sym_blocks" = "$(printf '1\n1')" ] && echo ok || echo "block line counts: $(tr '\n' ' ' <<< "$sym_blocks"), said: $sym_low")"
check "and the change time it read is stated, as an age" \
  "$(grep -q '30 minute(s) ago' <<< "$sym_low" && echo ok || echo "said: $sym_low")"
check "and the folder is named only after the free space sentence, so the nudge still reads its figure" \
  "$(grep -q '^claude-sync: only 7.5 GB free on /fixture' <<< "${sym_low%%$'\n'*}" && echo ok || echo "first line: ${sym_low%%$'\n'*}")"

# Falling fast, above the floor, is the other verdict that names it.
S_SYMF="$TMPROOT/state-sym-fast"; mkdir -p "$S_SYMF"
sym_probe "$((300 * GB))" "$((sym_mtime - 10800))" "$S_SYMF"
sym_probe "$((60 * GB))" "$sym_mtime" "$S_SYMF"; sym_fast="$PROBE_MSG"
check "a falling fast verdict names the symbol cache too" \
  "$([ "$PROBE_RC" -eq 4 ] && grep -q 'com.apple.coresymbolicationd' <<< "$sym_fast" && echo ok || echo "exit $PROBE_RC, said: $sym_fast")"

# A healthy disk says nothing at all, the folder included, however recently it changed.
S_SYMH="$TMPROOT/state-sym-healthy"; mkdir -p "$S_SYMH"
sym_probe "$((200 * GB))" "$((sym_mtime + 60))" "$S_SYMH"; sym_ok="$PROBE_MSG"
check "a healthy verdict does not mention the symbol cache" \
  "$([ "$PROBE_RC" -eq 0 ] && [ -z "$sym_ok" ] && echo ok || echo "exit $PROBE_RC, said: $sym_ok")"

# Where the folder does not exist (a Linux runner, a later macOS) it cannot be the cause, so it is
# not named.
S_SYMN="$TMPROOT/state-sym-none"; mkdir -p "$S_SYMN"
sym_probe "$((7 * GB))" "$T0" "$S_SYMN" "$TMPROOT/absent-symbol-cache"; sym_none="$PROBE_MSG"
check "a low verdict on a machine without the folder does not name it" \
  "$([ "$PROBE_RC" -eq 3 ] && ! grep -q 'coresymbolicationd' <<< "$sym_none" && echo ok || echo "exit $PROBE_RC, said: $sym_none")"

# ---- swap, and the processes holding the memory, named when swap is filling the disk (#1770) ----
# On 2026-10-26 the disk on Daniels-MacBook-Pro-2 reached 1.1 GB free and the cause was 95 GB of
# swap, held by two processes leaking memory (Backblaze's bzserv at 117 GB and fseventsd at 105 GB
# by top's MEM). Swap lives on its own volume, /System/Volumes/VM, which shares the disk and which no
# folder size reaches, and the warning named only the symbol cache, which did not exist that day.
# The readers below print what sysctl and top printed that day, shaped as they print it; the suite
# never runs either (L2).
swap_reader(){   # swap_reader <file> <used, as sysctl prints it, e.g. 94658.81M>
  printf '#!/bin/sh\necho "vm.swapusage: total = 95232.00M  used = %s  free = 573.19M  (encrypted)"\n' "$2" > "$1"
  chmod +x "$1"
}
SWAP_BIG="$TMPROOT/swap-big"; swap_reader "$SWAP_BIG" 94658.81M
SWAP_SMALL="$TMPROOT/swap-small"; swap_reader "$SWAP_SMALL" 136.25M
TOP_BUSY="$TMPROOT/top-busy"
cat > "$TOP_BUSY" <<TOP
#!/bin/sh
: >> "$TOP_CALLED"
cat <<'OUT'
Processes: 812 total, 4 running, 808 sleeping, 4210 threads
2026/10/26 15:58:01
Load Avg: 5.10, 4.80, 4.62
PhysMem: 95G used (6100M wired, 39G compressor), 849M unused.

PID    COMMAND          MEM
612    bzserv           117G
377    fseventsd        105G
1290   Google Chrome He 2310M+
OUT
TOP
chmod +x "$TOP_BUSY"
swap_probe(){   # swap_probe <free bytes> <state dir> <swap reader> [top] [VAR=value...]
  local free="$1" state="$2" swap="$3" top="${4:-$TOP_BUSY}" out="$TMPROOT/swap-out"
  shift 3; [ "$#" -gt 0 ] && shift
  mkdir -p "$state"; rm -f "$TOP_CALLED"
  env FREE_SPACE_BYTES="$free" FREE_SPACE_NOW="$T0" FREE_SPACE_STATE_DIR="$state" FREE_SPACE_PATH=/fixture \
    FREE_SPACE_SWAP_CMD="$swap" FREE_SPACE_TOP_CMD="$top" "$@" bash "$CHECK" > "$out" 2>&1
  PROBE_RC=$?
  PROBE_MSG="$(cat "$out" 2>/dev/null || true)"
}

swap_probe "$((1 * GB))" "$TMPROOT/state-swap-big" "$SWAP_BIG"; swap_big="$PROBE_MSG"
check "a low disk with swap above its share still exits 3" \
  "$([ "$PROBE_RC" -eq 3 ] && echo ok || echo "exit $PROBE_RC, said: $swap_big")"
check "and says how much swap there is, read from sysctl" \
  "$(grep -q 'Swap holds 99.3 GB' <<< "$swap_big" && echo ok || echo "said: $swap_big")"
check "and names the processes holding the most memory, with what top measured" \
  "$(grep -q 'bzserv (pid 612): 117G' <<< "$swap_big" && grep -q 'fseventsd (pid 377): 105G' <<< "$swap_big" && echo ok || echo "said: $swap_big")"
check "and keeps a command name that has a space in it whole" \
  "$(grep -q 'Google Chrome He (pid 1290): 2310M' <<< "$swap_big" && echo ok || echo "said: $swap_big")"
check "and says a restart gives the space back, and deleting files does not" \
  "$(grep -qi 'restart' <<< "$swap_big" && grep -qi 'deleting files does not' <<< "$swap_big" && echo ok || echo "said: $swap_big")"
check "and the swap is said only after the free space sentence, so the nudge still reads its figure" \
  "$(grep -q '^claude-sync: only 1.1 GB free on /fixture' <<< "${swap_big%%$'\n'*}" && echo ok || echo "first line: ${swap_big%%$'\n'*}")"
check "and the first line no longer says nothing measured a cause, since swap was measured" \
  "$(grep -q 'Swap is measured below' <<< "${swap_big%%$'\n'*}" && ! grep -q 'Nothing here says what is using it' <<< "$swap_big" && echo ok || echo "first line: ${swap_big%%$'\n'*}")"
check "and hands over the top command that lists them, alone in its block" \
  "$(grep -qxF 'top -l 1 -o mem -n 10 -stats pid,command,mem,time' <<< "$swap_big" && echo ok || echo "said: $swap_big")"

# Below the share, on the same low disk: no memory holders, and top is never run. The two readings
# sit either side of the line (L497: shift the input both ways).
swap_probe "$((1 * GB))" "$TMPROOT/state-swap-small" "$SWAP_SMALL"; swap_small="$PROBE_MSG"
check "a low disk with ordinary swap names no memory holders" \
  "$([ "$PROBE_RC" -eq 3 ] && ! grep -q 'bzserv' <<< "$swap_small" && ! grep -qi 'Swap holds' <<< "$swap_small" && echo ok || echo "exit $PROBE_RC, said: $swap_small")"
check "and its first line still says nothing here measured what is using the disk" \
  "$(grep -q 'Nothing here says what is using it' <<< "${swap_small%%$'\n'*}" && echo ok || echo "first line: ${swap_small%%$'\n'*}")"
check "and never runs top, which costs a second on every warning" \
  "$([ ! -e "$TOP_CALLED" ] && echo ok || echo "top was run")"
SWAP_19="$TMPROOT/swap-19"; swap_reader "$SWAP_19" 1945.60M   # 1.9 GB of a 100 GB disk
SWAP_21="$TMPROOT/swap-21"; swap_reader "$SWAP_21" 2150.40M   # 2.1 GB of it
swap_probe "$((1 * GB))" "$TMPROOT/state-swap-19" "$SWAP_19" "" FREE_SPACE_DISK_BYTES=$((100 * GB))
check "swap just under 2% of the disk is not named" \
  "$(! grep -qi 'Swap holds' <<< "$PROBE_MSG" && echo ok || echo "said: $PROBE_MSG")"
swap_probe "$((1 * GB))" "$TMPROOT/state-swap-21" "$SWAP_21" "" FREE_SPACE_DISK_BYTES=$((100 * GB))
check "and just over 2% of it is" \
  "$(grep -qi 'Swap holds 2.3 GB' <<< "$PROBE_MSG" && echo ok || echo "said: $PROBE_MSG")"

# A disk with room says nothing about swap that is not near its own total, however much of the disk
# it holds: macOS adds swap files as it needs them, so a large swap with room in its files is paging.
SWAP_ROOMY="$TMPROOT/swap-roomy"
printf '#!/bin/sh\necho "vm.swapusage: total = 200704.00M  used = 94658.81M  free = 106045.19M  (encrypted)"\n' > "$SWAP_ROOMY"; chmod +x "$SWAP_ROOMY"
swap_probe "$((200 * GB))" "$TMPROOT/state-swap-room" "$SWAP_ROOMY"
check "a disk with room says nothing about swap well short of its own total, and runs no top" \
  "$([ "$PROBE_RC" -eq 0 ] && [ -z "$PROBE_MSG" ] && [ ! -e "$TOP_CALLED" ] && echo ok || echo "exit $PROBE_RC, said: $PROBE_MSG")"

# ---- swap nearly full, with the disk to spare (#2559) ----
# On 2026-11-09 the personal MacBook had 54 GB of its 55 GB swap in use, held by fseventsd and
# Backblaze's bzserv, with the disk far from its floor, so nothing said so (#1770 named the holders
# only on a low disk) and every gate timing out for an hour was read as slow CI. Swap past
# FREE_SPACE_SWAP_FULL_PCT of its own total, and past its 2% share of the disk, is now a verdict of its
# own, exit 5. The readings come from the suite's own reader, as sysctl prints them (L2).
SWAP_NEAR_FULL="$TMPROOT/swap-near-full"
printf '#!/bin/sh\necho "vm.swapusage: total = 56320.00M  used = 55296.00M  free = 1024.00M  (encrypted)"\n' > "$SWAP_NEAR_FULL"; chmod +x "$SWAP_NEAR_FULL"
swap_probe "$((200 * GB))" "$TMPROOT/state-swap-full" "$SWAP_NEAR_FULL"; swap_full="$PROBE_MSG"
check "#2559 swap nearly full of its own total, on a disk with room, exits 5" \
  "$([ "$PROBE_RC" -eq 5 ] && echo ok || echo "exit $PROBE_RC, said: $swap_full")"
check "#2559 and says so on its first line, with how much of its total is used" \
  "$(grep -q '^claude-sync: swap is nearly full: 58.0 GB used of 59.1 GB (98%)' <<< "${swap_full%%$'\n'*}" && echo ok || echo "first line: ${swap_full%%$'\n'*}")"
check "#2559 and names the processes holding the memory, from top" \
  "$(grep -q 'bzserv (pid 612): 117G' <<< "$swap_full" && grep -q 'fseventsd (pid 377): 105G' <<< "$swap_full" && echo ok || echo "said: $swap_full")"
check "#2559 and names the restart that gives it back, and that a root service needs Dan's password" \
  "$(grep -qi 'restarting the process holding it' <<< "$swap_full" && grep -qi "needs Dan's password" <<< "$swap_full" && echo ok || echo "said: $swap_full")"
check "#2559 and never says the disk is low, since it is not" \
  "$(! grep -q 'under the' <<< "$swap_full" && ! grep -q 'not for long' <<< "$swap_full" && echo ok || echo "said: $swap_full")"
# Both sides of the share of its total (L497): 89% says nothing, 91% speaks.
SWAP_89="$TMPROOT/swap-89"
printf '#!/bin/sh\necho "vm.swapusage: total = 100000.00M  used = 89000.00M  free = 11000.00M  (encrypted)"\n' > "$SWAP_89"; chmod +x "$SWAP_89"
SWAP_91="$TMPROOT/swap-91"
printf '#!/bin/sh\necho "vm.swapusage: total = 100000.00M  used = 91000.00M  free = 9000.00M  (encrypted)"\n' > "$SWAP_91"; chmod +x "$SWAP_91"
swap_probe "$((200 * GB))" "$TMPROOT/state-swap-89" "$SWAP_89"
check "#2559 swap at 89% of its total says nothing" \
  "$([ "$PROBE_RC" -eq 0 ] && [ -z "$PROBE_MSG" ] && echo ok || echo "exit $PROBE_RC, said: $PROBE_MSG")"
swap_probe "$((200 * GB))" "$TMPROOT/state-swap-91" "$SWAP_91"
check "#2559 and at 91% of it speaks" \
  "$([ "$PROBE_RC" -eq 5 ] && echo ok || echo "exit $PROBE_RC, said: $PROBE_MSG")"
# A small swap full of its own files is ordinary paging on a Mac that has only just started to swap:
# the 2% share of the disk, measured for #1770, still has to be passed (L36).
SWAP_TINY_FULL="$TMPROOT/swap-tiny-full"
printf '#!/bin/sh\necho "vm.swapusage: total = 1024.00M  used = 1000.00M  free = 24.00M  (encrypted)"\n' > "$SWAP_TINY_FULL"; chmod +x "$SWAP_TINY_FULL"
swap_probe "$((200 * GB))" "$TMPROOT/state-swap-tiny" "$SWAP_TINY_FULL"
check "#2559 a small swap full of its own files says nothing, and runs no top" \
  "$([ "$PROBE_RC" -eq 0 ] && [ -z "$PROBE_MSG" ] && [ ! -e "$TOP_CALLED" ] && echo ok || echo "exit $PROBE_RC, said: $PROBE_MSG")"
# On a low disk the verdict stays 3, and the nearly full swap is said beside the holders.
swap_probe "$((1 * GB))" "$TMPROOT/state-swap-full-low" "$SWAP_NEAR_FULL"
check "#2559 on a low disk the verdict is still 3, saying swap is nearly full too" \
  "$([ "$PROBE_RC" -eq 3 ] && grep -q 'nearly full' <<< "$PROBE_MSG" && echo ok || echo "exit $PROBE_RC, said: $PROBE_MSG")"
check "#2559 the setting that sets the share is validated like the others" \
  "$(env FREE_SPACE_BYTES=$((200 * GB)) FREE_SPACE_NOW="$T0" FREE_SPACE_STATE_DIR="$TMPROOT/state-swap-bad" FREE_SPACE_PATH=/fixture FREE_SPACE_SWAP_FULL_PCT=abc bash "$CHECK" > /dev/null 2>&1; [ $? -eq 2 ] && echo ok || echo "not refused")"

# Swap that cannot be read is said to be unread, never taken as none (L98, L11).
SWAP_BROKEN="$TMPROOT/swap-broken"
printf '#!/bin/sh\necho "sysctl: unknown oid vm.swapusage" >&2\nexit 1\n' > "$SWAP_BROKEN"; chmod +x "$SWAP_BROKEN"
swap_probe "$((1 * GB))" "$TMPROOT/state-swap-broken" "$SWAP_BROKEN"
check "swap that cannot be read is said to be unread on a low disk, and the verdict still stands" \
  "$([ "$PROBE_RC" -eq 3 ] && grep -qi 'could not read swap' <<< "$PROBE_MSG" && grep -qF 'sysctl vm.swapusage' <<< "$PROBE_MSG" && echo ok || echo "exit $PROBE_RC, said: $PROBE_MSG")"

# Swap read but the disk's size not: the share cannot be judged, and that is what is said, never
# that swap went unread.
swap_probe "$((1 * GB))" "$TMPROOT/state-swap-nosize" "$SWAP_BIG" "" FREE_SPACE_DISK_BYTES=
check "swap read with no disk size says how much swap and that its share is not known" \
  "$([ "$PROBE_RC" -eq 3 ] && grep -q 'Swap holds 99.3 GB' <<< "$PROBE_MSG" && grep -qi 'size could not be read' <<< "$PROBE_MSG" && ! grep -qi 'could not read swap' <<< "$PROBE_MSG" && [ ! -e "$TOP_CALLED" ] && echo ok || echo "exit $PROBE_RC, said: $PROBE_MSG")"

# A top that prints nothing, or that hangs, still leaves the swap said and the command handed over.
swap_probe "$((1 * GB))" "$TMPROOT/state-swap-top-empty" "$SWAP_BIG" "$TOP_SILENT"
check "a top that names nobody is said, never read as nobody holding memory" \
  "$([ "$PROBE_RC" -eq 3 ] && grep -q 'Swap holds 99.3 GB' <<< "$PROBE_MSG" && grep -qi 'top named no process' <<< "$PROBE_MSG" && echo ok || echo "exit $PROBE_RC, said: $PROBE_MSG")"
TOP_HANG="$TMPROOT/top-hang"
cat > "$TOP_HANG" <<TOP
#!/bin/sh
n=0; while [ ! -e "$TMPROOT/release-top" ] && [ "\$n" -lt $((HANG_S * 10)) ]; do sleep 0.1; n=\$((n + 1)); done
echo "612 bzserv 117G"
TOP
chmod +x "$TOP_HANG"
swap_probe "$((1 * GB))" "$TMPROOT/state-swap-top-hang" "$SWAP_BIG" "$TOP_HANG" FREE_SPACE_TOP_SECONDS=1
: > "$TMPROOT/release-top"
check "a top that hangs is stopped at its bound, and the warning still arrives saying so" \
  "$([ "$PROBE_RC" -eq 3 ] && grep -qF 'did not answer within 1s' <<< "$PROBE_MSG" && ! grep -q 'bzserv' <<< "$PROBE_MSG" && echo ok || echo "exit $PROBE_RC, said: $PROBE_MSG")"

# ---- the swap readings are recorded, one maximum per day, so the 2% can be recalibrated ----
# The threshold rests on eight readings found in transcripts (see the check's header). Recalibrating
# it needs the healthy days' readings, which nothing kept: the readings file holds six hours.
S_SWD="$TMPROOT/state-swap-days"
swap_probe "$((200 * GB))" "$S_SWD" "$SWAP_BIG"
swap_probe "$((200 * GB))" "$S_SWD" "$SWAP_SMALL"
swd_day="$(date -u -r "$T0" +%F 2>/dev/null || date -u -d "@$T0" +%F)"
check "a day's swap record keeps that day's highest reading and the disk size" \
  "$(grep -qxF "$swd_day 99256956355 $FREE_SPACE_DISK_BYTES" "$S_SWD/_fixture.swap-days" 2>/dev/null && echo ok || echo "record: $(cat "$S_SWD/_fixture.swap-days" 2>/dev/null)")"
check "and one line per day, not one per reading" \
  "$([ "$(grep -c . "$S_SWD/_fixture.swap-days" 2>/dev/null)" = 1 ] && echo ok || echo "record: $(cat "$S_SWD/_fixture.swap-days" 2>/dev/null)")"
S_SWD2="$TMPROOT/state-swap-days-many"; mkdir -p "$S_SWD2"
awk 'BEGIN { for (i = 0; i < 200; i++) printf "2020-01-%03d 0 1\n", i }' > "$S_SWD2/_fixture.swap-days"
swap_probe "$((200 * GB))" "$S_SWD2" "$SWAP_SMALL"
check "and the record keeps a bounded number of days" \
  "$([ "$(grep -c . "$S_SWD2/_fixture.swap-days")" -le 120 ] && grep -q "^$swd_day " <<< "$(tail -n 1 "$S_SWD2/_fixture.swap-days")" && echo ok || echo "$(grep -c . "$S_SWD2/_fixture.swap-days") line(s), last: $(tail -n 1 "$S_SWD2/_fixture.swap-days")")"

# ---- the swap record outlives a restart (claude-config#1781) ----
# The record needs a month of days, and the temporary folder beside the readings is emptied at every
# restart, so it is kept per Mac under ~/.claude/state, as the warning copies are. These cases run with nothing moved
# and HOME and TMPDIR the suite's own, so the default folders are the ones measured and neither real
# one is touched (L2).
sd_run(){   # sd_run <home> <tmpdir> <swap reader> <epoch> [VAR=value...] -> sets PROBE_RC and PROBE_MSG
  local home="$1" tmpd="$2" swap="$3" at="$4" out
  out="$(mktemp "$TMPROOT/sd-out.XXXXXXXX")" || { PROBE_RC=99; PROBE_MSG="mktemp failed"; return 0; }
  shift 4
  mkdir -p "$home" "$tmpd"
  env -u FREE_SPACE_STATE_DIR -u FREE_SPACE_WARNINGS_DIR -u FREE_SPACE_SWAP_DAYS_DIR HOME="$home" TMPDIR="$tmpd" \
    FREE_SPACE_BYTES="$((200 * GB))" FREE_SPACE_NOW="$at" FREE_SPACE_PATH=/fixture \
    FREE_SPACE_SWAP_CMD="$swap" FREE_SPACE_TOP_CMD="$TOP_BUSY" "$@" bash "$CHECK" > "$out" 2>&1
  PROBE_RC=$?
  PROBE_MSG="$(cat "$out" 2>/dev/null || true)"
}
SMALL_B=142868480   # 136.25M, as SWAP_SMALL prints it
SD_HOME="$TMPROOT/sd-home"; SD_TMP="$TMPROOT/sd-tmpdir"
SD_NEW="$SD_HOME/.claude/state/free-space-swap-days/_fixture.swap-days"
SD_OLD="$SD_TMP/claude-free-space/_fixture.swap-days"
swd_next="$(date -u -r "$((T0 + 86400))" +%F 2>/dev/null || date -u -d "@$((T0 + 86400))" +%F)"
sd_run "$SD_HOME" "$SD_TMP" "$SWAP_SMALL" "$T0"
check "with nothing moved, a Mac with no record starts one per Mac under ~/.claude/state, holding only today" \
  "$([ "$(cat "$SD_NEW" 2>/dev/null)" = "$swd_day $SMALL_B $FREE_SPACE_DISK_BYTES" ] && [ ! -e "$SD_OLD" ] && echo ok || echo "new: $(cat "$SD_NEW" 2>&1 | tr '\n' ' '); old: $(cat "$SD_OLD" 2>&1 | tr '\n' ' ')")"
rm -rf "$SD_TMP"   # a restart: macOS empties the temporary folder
sd_run "$SD_HOME" "$SD_TMP" "$SWAP_SMALL" "$((T0 + 86400))"
check "and a restart, which empties the temporary folder, does not take the days already recorded" \
  "$([ "$(cat "$SD_NEW" 2>/dev/null)" = "$swd_day $SMALL_B $FREE_SPACE_DISK_BYTES"$'\n'"$swd_next $SMALL_B $FREE_SPACE_DISK_BYTES" ] && echo ok || echo "record: $(cat "$SD_NEW" 2>&1 | tr '\n' ' ')")"

# A Mac that ran the version before holds its days in the temporary folder. They are carried into
# the per Mac record, a day both hold keeping the higher reading (each line is that day's highest),
# and the old record is removed only by a later run that finds every one of its days already there,
# so a write racing the carry cannot lose them (L5).
SC_HOME="$TMPROOT/sc-home"; SC_TMP="$TMPROOT/sc-tmpdir"
SC_NEW="$SC_HOME/.claude/state/free-space-swap-days/_fixture.swap-days"
SC_OLD="$SC_TMP/claude-free-space/_fixture.swap-days"
mkdir -p "${SC_NEW%/*}" "${SC_OLD%/*}"
printf '2025-09-01 500 7\n2025-09-02 700 7\n2025-09-04 800 7\n' > "$SC_OLD"
printf '2025-09-02 900 8\n2025-09-03 100 8\n2025-09-04 300 8\n' > "$SC_NEW"
sc_want="2025-09-01 500 7
2025-09-02 900 8
2025-09-03 100 8
2025-09-04 800 7
$swd_day $SMALL_B $FREE_SPACE_DISK_BYTES"
sd_run "$SC_HOME" "$SC_TMP" "$SWAP_SMALL" "$T0"
check "a record the version before left in the temporary folder is carried into the per Mac one, the higher reading kept where both hold a day" \
  "$([ "$(cat "$SC_NEW" 2>/dev/null)" = "$sc_want" ] && echo ok || echo "record: $(cat "$SC_NEW" 2>&1 | tr '\n' ' ')")"
sd_run "$SC_HOME" "$SC_TMP" "$SWAP_SMALL" "$((T0 + 60))"
sd_run "$SC_HOME" "$SC_TMP" "$SWAP_SMALL" "$((T0 + 120))"
check "and carried once: later runs add no day twice, and the old record goes once the new one holds all of it" \
  "$([ "$(cat "$SC_NEW" 2>/dev/null)" = "$sc_want" ] && [ ! -e "$SC_OLD" ] && echo ok || echo "record: $(cat "$SC_NEW" 2>&1 | tr '\n' ' '); old: $(cat "$SC_OLD" 2>&1 | tr '\n' ' ')")"

# An old record at its 120 day cap: the carry keeps the newest 120 days, so its oldest day is dropped,
# and that day must not keep the old record alive to be merged again on every prompt.
SK_STATE="$TMPROOT/state-sk"; SK_DIR="$TMPROOT/sk-kept"; mkdir -p "$SK_STATE"
awk 'BEGIN { for (m = 1; m <= 4; m++) for (d = 1; d <= 30; d++) printf "2025-%02d-%02d 500 7\n", m, d }' > "$SK_STATE/_fixture.swap-days"
swap_probe "$((200 * GB))" "$SK_STATE" "$SWAP_SMALL" "" FREE_SPACE_SWAP_DAYS_DIR="$SK_DIR"
swap_probe "$((200 * GB))" "$SK_STATE" "$SWAP_SMALL" "" FREE_SPACE_SWAP_DAYS_DIR="$SK_DIR"
check "an old record at its 120 day cap is carried and then removed, not merged again on every prompt" \
  "$([ ! -e "$SK_STATE/_fixture.swap-days" ] && [ "$(grep -c . "$SK_DIR/_fixture.swap-days")" -eq 120 ] && echo ok || echo "old: $([ -e "$SK_STATE/_fixture.swap-days" ] && echo still there || echo gone), new: $(grep -c . "$SK_DIR/_fixture.swap-days" 2>&1) line(s)")"

# Assume it runs at once in several sessions: six runs in the same instant, with an old record still
# to carry, leave every old day once, today once, and nothing else in the file.
SP_HOME="$TMPROOT/sp-home"; SP_TMP="$TMPROOT/sp-tmpdir"
SP_NEW="$SP_HOME/.claude/state/free-space-swap-days/_fixture.swap-days"
mkdir -p "$SP_TMP/claude-free-space"
printf '2025-09-01 500 7\n2025-09-02 700 7\n' > "$SP_TMP/claude-free-space/_fixture.swap-days"
sp_pids=()
for _i in 1 2 3 4 5 6; do sd_run "$SP_HOME" "$SP_TMP" "$SWAP_SMALL" "$T0" & sp_pids+=("$!"); done
for _p in "${sp_pids[@]}"; do wait "$_p"; done
check "six sessions writing the same day at once, with a carry pending, leave each day once and nothing torn" \
  "$([ "$(cat "$SP_NEW" 2>/dev/null)" = "2025-09-01 500 7"$'\n'"2025-09-02 700 7"$'\n'"$swd_day $SMALL_B $FREE_SPACE_DISK_BYTES" ] && echo ok || echo "record: $(cat "$SP_NEW" 2>&1 | tr '\n' ' ')")"

# A record that cannot be kept is said, and never changes the verdict or its exit code. The warning
# copies go to a folder of each run's own, so the swap record's folder is the only difference.
: > "$TMPROOT/sd-blocked"   # a file where the folder would be, so the folder cannot be made
SD_NOTE="could not keep today's swap reading"
sd_pair(){   # sd_pair <name> <free bytes> <swap reader> -> sets SD_BASE_RC/MSG and PROBE_RC/MSG for the blocked run
  swap_probe "$2" "$TMPROOT/state-sd-$1-a" "$3" "" FREE_SPACE_SWAP_DAYS_DIR="$TMPROOT/sd-$1-folder" FREE_SPACE_WARNINGS_DIR="$TMPROOT/sd-$1-warn-a"
  SD_BASE_RC=$PROBE_RC; SD_BASE_MSG="$PROBE_MSG"
  swap_probe "$2" "$TMPROOT/state-sd-$1-b" "$3" "" FREE_SPACE_SWAP_DAYS_DIR="$TMPROOT/sd-blocked/swap-days" FREE_SPACE_WARNINGS_DIR="$TMPROOT/sd-$1-warn-b"
}
sd_same(){   # the blocked run said the base's words, plus one line naming the folder, with the base's exit code
  [ "$PROBE_RC" -eq "$SD_BASE_RC" ] && [ "$(grep -vF "$SD_NOTE" <<< "$PROBE_MSG")" = "$SD_BASE_MSG" ] \
    && grep -qF "$SD_NOTE in $TMPROOT/sd-blocked/swap-days (" <<< "$PROBE_MSG" && echo ok \
    || echo "base exit $SD_BASE_RC, blocked exit $PROBE_RC, said: $PROBE_MSG"
}
sd_pair low "$((7 * GB))" "$SWAP_SMALL"
check "a swap record folder that cannot be made is said on a low disk warning, which keeps its exit 3 and its words" \
  "$([ "$SD_BASE_RC" -eq 3 ] && sd_same || echo "base exit $SD_BASE_RC")"
sd_pair full "$((200 * GB))" "$SWAP_BIG"
check "and on a swap nearly full warning, which keeps its exit 5 and its words" \
  "$([ "$SD_BASE_RC" -eq 5 ] && sd_same || echo "base exit $SD_BASE_RC")"
sd_pair room "$((200 * GB))" "$SWAP_SMALL"
check "and a disk with room still exits 0 and prints nothing on a prompt" \
  "$([ "$PROBE_RC" -eq 0 ] && [ -z "$PROBE_MSG" ] && [ "$SD_BASE_RC" -eq 0 ] && echo ok || echo "exit $PROBE_RC, said: $PROBE_MSG")"
sd_report="$(env FREE_SPACE_BYTES="$((200 * GB))" FREE_SPACE_NOW="$T0" FREE_SPACE_STATE_DIR="$TMPROOT/state-sd-report" FREE_SPACE_PATH=/fixture \
  FREE_SPACE_SWAP_CMD="$SWAP_SMALL" FREE_SPACE_SWAP_DAYS_DIR="$TMPROOT/sd-blocked/swap-days" bash "$CHECK" --report 2>&1)"; sd_report_rc=$?
check "while --report on a disk with room says it, and still exits 0" \
  "$([ "$sd_report_rc" -eq 0 ] && grep -qF "$SD_NOTE in $TMPROOT/sd-blocked/swap-days (the folder could not be made)" <<< "$sd_report" && echo ok || echo "exit $sd_report_rc, said: $sd_report")"
SU_DIR="$TMPROOT/sd-unreadable"; mkdir -p "$SU_DIR"
printf '2025-09-01 500 7\n' > "$SU_DIR/_fixture.swap-days"; chmod 000 "$SU_DIR/_fixture.swap-days"
su_report="$(env FREE_SPACE_BYTES="$((200 * GB))" FREE_SPACE_NOW="$T0" FREE_SPACE_STATE_DIR="$TMPROOT/state-su-report" FREE_SPACE_PATH=/fixture \
  FREE_SPACE_SWAP_CMD="$SWAP_SMALL" FREE_SPACE_SWAP_DAYS_DIR="$SU_DIR" bash "$CHECK" --report 2>&1)"; su_report_rc=$?
chmod 600 "$SU_DIR/_fixture.swap-days"
check "a record that cannot be read is said, exits 0, and is left as it was rather than replaced by today alone" \
  "$([ "$su_report_rc" -eq 0 ] && grep -qF "$SD_NOTE in $SU_DIR/_fixture.swap-days (the record there could not be read" <<< "$su_report" && [ "$(cat "$SU_DIR/_fixture.swap-days")" = "2025-09-01 500 7" ] && echo ok || echo "exit $su_report_rc, record: $(cat "$SU_DIR/_fixture.swap-days"), said: $su_report")"
# An old record that cannot be carried is said and left where it is, today is still kept, and the
# low disk warning keeps its exit 3.
SF_HOME="$TMPROOT/sf-home"; SF_TMP="$TMPROOT/sf-tmpdir"
SF_OLD="$SF_TMP/claude-free-space/_fixture.swap-days"
SF_NEW="$SF_HOME/.claude/state/free-space-swap-days/_fixture.swap-days"
mkdir -p "${SF_OLD%/*}"; printf '2025-09-01 500 7\n' > "$SF_OLD"; chmod 000 "$SF_OLD"
sd_run "$SF_HOME" "$SF_TMP" "$SWAP_SMALL" "$T0" FREE_SPACE_BYTES="$((7 * GB))"
chmod 600 "$SF_OLD"
check "an old record that cannot be carried is said and left in place, today is still kept, and the warning keeps exit 3" \
  "$([ "$PROBE_RC" -eq 3 ] && grep -qF "could not carry the daily swap readings kept in $SF_OLD" <<< "$PROBE_MSG" && [ "$(cat "$SF_OLD")" = "2025-09-01 500 7" ] && [ "$(cat "$SF_NEW" 2>/dev/null)" = "$swd_day $SMALL_B $FREE_SPACE_DISK_BYTES" ] && echo ok || echo "exit $PROBE_RC, new: $(cat "$SF_NEW" 2>&1), said: $PROBE_MSG")"

# The readings folder named as the record's folder in another spelling is the same folder, so the
# record there is this run's own and never an old one to carry and then remove.
SE_STATE="$TMPROOT/state-se"; mkdir -p "$SE_STATE"; ln -s "$SE_STATE" "$TMPROOT/se-link"
se_real="$(cd -P "$SE_STATE" && pwd -P)"
se_want="2025-09-01 500 7"$'\n'"2025-09-02 700 7"$'\n'"2025-09-03 900 7"$'\n'"$swd_day $SMALL_B $FREE_SPACE_DISK_BYTES"
for se_case in "with a trailing slash|$SE_STATE/" "through a link to it|$TMPROOT/se-link" "by its real path|$se_real"; do
  printf '2025-09-01 500 7\n2025-09-02 700 7\n2025-09-03 900 7\n' > "$SE_STATE/_fixture.swap-days"
  swap_probe "$((200 * GB))" "$SE_STATE" "$SWAP_SMALL" "" FREE_SPACE_SWAP_DAYS_DIR="${se_case#*|}"
  swap_probe "$((200 * GB))" "$SE_STATE" "$SWAP_SMALL" "" FREE_SPACE_SWAP_DAYS_DIR="${se_case#*|}"
  check "the readings folder named as the record's folder ${se_case%%|*} keeps every day, not today alone" \
    "$([ "$(cat "$SE_STATE/_fixture.swap-days" 2>/dev/null)" = "$se_want" ] && echo ok || echo "record: $(cat "$SE_STATE/_fixture.swap-days" 2>&1 | tr '\n' ' ')")"
done

# A run cut short between writing its temporary copy and moving it into place leaves the copy in a
# folder no restart empties, so a later run removes each one whose writer is no longer running.
SL_DIR="$TMPROOT/sl-kept"; mkdir -p "$SL_DIR"
sh -c 'exit 0' & sl_dead=$!; wait "$sl_dead"
: > "$SL_DIR/_fixture.swap-days.$sl_dead"; : > "$SL_DIR/_fixture.swap-days.carry$sl_dead"
: > "$SL_DIR/_fixture.swap-days.$$"; : > "$SL_DIR/_fixture.swap-days.carry$$"; : > "$SL_DIR/_fixture.swap-days.notes"
swap_probe "$((200 * GB))" "$TMPROOT/state-sl" "$SWAP_SMALL" "" FREE_SPACE_SWAP_DAYS_DIR="$SL_DIR"
check "a temporary copy of the swap record left by a run no longer running is removed by a later run" \
  "$([ ! -e "$SL_DIR/_fixture.swap-days.$sl_dead" ] && [ ! -e "$SL_DIR/_fixture.swap-days.carry$sl_dead" ] && echo ok || echo "left: $(ls "$SL_DIR" | tr '\n' ' ')")"
check "while a copy whose writer is still running, and any other file there, is left" \
  "$([ -e "$SL_DIR/_fixture.swap-days.$$" ] && [ -e "$SL_DIR/_fixture.swap-days.carry$$" ] && [ -e "$SL_DIR/_fixture.swap-days.notes" ] && [ "$(cat "$SL_DIR/_fixture.swap-days")" = "$swd_day $SMALL_B $FREE_SPACE_DISK_BYTES" ] && echo ok || echo "left: $(ls "$SL_DIR" | tr '\n' ' ')")"

# Another session can remove the old record, once the new one holds every day of it, between this
# run finding it and merging it. Its days are already kept, so none is said to be lost. An awk that
# removes the old record the first time it is handed it stands in for that session.
SV_HOME="$TMPROOT/sv-home"; SV_TMP="$TMPROOT/sv-tmpdir"; SV_BIN="$TMPROOT/sv-bin"
SV_OLD="$SV_TMP/claude-free-space/_fixture.swap-days"
SV_NEW="$SV_HOME/.claude/state/free-space-swap-days/_fixture.swap-days"
mkdir -p "${SV_OLD%/*}" "${SV_NEW%/*}" "$SV_BIN"
printf '2025-09-01 500 7\n' > "$SV_OLD"; printf '2025-09-01 500 7\n2025-09-02 300 8\n' > "$SV_NEW"
printf '#!/bin/sh\nfor a in "$@"; do [ "$a" = "%s" ] && rm -f "%s"; done\nexec "%s" "$@"\n' "$SV_OLD" "$SV_OLD" "$(command -v awk)" > "$SV_BIN/awk"
chmod +x "$SV_BIN/awk"
sd_run "$SV_HOME" "$SV_TMP" "$SWAP_SMALL" "$T0" FREE_SPACE_BYTES="$((7 * GB))" PATH="$SV_BIN:$PATH"
check "an old record another session removed mid carry is not said to be lost, and the warning keeps exit 3" \
  "$([ "$PROBE_RC" -eq 3 ] && [ ! -e "$SV_OLD" ] && ! grep -qF "could not carry" <<< "$PROBE_MSG" && [ "$(cat "$SV_NEW" 2>/dev/null)" = "2025-09-01 500 7"$'\n'"2025-09-02 300 8"$'\n'"$swd_day $SMALL_B $FREE_SPACE_DISK_BYTES" ] && echo ok || echo "exit $PROBE_RC, old: $([ -e "$SV_OLD" ] && echo still there || echo gone), new: $(cat "$SV_NEW" 2>&1 | tr '\n' ' '), said: $PROBE_MSG")"

# ---- the disk-clean scan's remaining total, added to a low or falling warning (#1809) ----
# A warning that says the disk is nearly full, while a scan from two days ago already found 14 GB
# that could go, leaves Dan to rediscover it. So on verdict 3 or 4 the warning adds one line: what
# that scan offered and disk-clean has not removed yet, and how old the scan is. The record belongs
# to disk-clean, so the fixtures are written by its own writer, lib/disk-clean-record.sh, rather
# than typed here (L370), and every way the record can be absent or wrong must leave the warning
# exactly as it was, exit code included (L5: the line is an extra, never a condition).
. "$DIR/lib/disk-clean-record.sh" || { echo "FAIL: lib/disk-clean-record.sh is missing"; printf 'SUITE-RESULT passed=0 failed=1\n'; exit 1; }
SCANS="$TMPROOT/scans"; mkdir -p "$SCANS"
US=$'\037'
DAY=86400
EMDASH="$(printf '\xe2\x80\x94')"; ENDASH="$(printf '\xe2\x80\x93')"
# The fixture sizes below are in GB as this suite defines it (1024^3 bytes), while the total is
# worded by dcu_human, which writes decimal GB as Finder does (#1807): 10 of these GB reads 10.7 GB.
# scan_record <file> <scanned_at> <item line>...   each item line: id|category|method|target|bytes|state|size[|flags]
scan_record(){
  local f="$1" at="$2" items="$SCANS/items-$RANDOM"; shift 2
  : > "$items"
  local line
  for line in "$@"; do
    IFS='|' read -r _id _cat _m _t _b _st _sz _fl <<< "$line"
    printf '%s\n' "$_id$US$_cat$US$_m$US$_t$US$_b$US$_st$US$US$_sz$US$_fl" >> "$items"
  done
  dcr_write "$f" "scan-$RANDOM" "$at" "$items" || echo "FAIL: the fixture writer refused $f"
}
# scan_probe <record> <free bytes> [state dir] -> PROBE_RC and PROBE_MSG, from a reading of its own
scan_probe(){
  local state="${3:-$TMPROOT/state-scan-$RANDOM}"
  FREE_SPACE_SCAN_RECORD="$1" probe "$2" "$T0" "$state"
}

# The warning as it reads with no scan at all, which every refusal below must reproduce exactly.
# Each of those probes reuses this state folder, so the reading history (and so the rate clause)
# is the same first reading every time: the probe at T0 is dropped as a reading not before now.
scan_probe "$TMPROOT/no-scan-here/last-scan.json" "$((7 * GB))" "$TMPROOT/state-scan-base"
base_rc="$PROBE_RC"; base_msg="$PROBE_MSG"
check "with no scan record a low warning still exits 3" "$([ "$base_rc" -eq 3 ] && echo ok || echo "exit $base_rc")"
check "and says nothing about disk-clean" "$(! grep -q 'disk-clean' <<< "$base_msg" && echo ok || echo "said: $base_msg")"

# Two offerable items (10 GiB and 4.5 GiB), one already removed, one refused, one unmeasured. Only the
# first two are what is left to offer.
SC_FRESH="$SCANS/fresh.json"
scan_record "$SC_FRESH" "$((T0 - 2 * DAY - 3600))" \
  "a1|caches|trash|/x/caches|$((10 * GB))|offerable|measured" \
  "a2|xcode|trash|/x/derived|$((9 * GB / 2))|offerable|measured" \
  "a3|trash|empty|/x/.Trash|$((50 * GB))|removed|measured" \
  "a4|worktrees|trash|/x/wt|$((20 * GB))|not offerable: it has uncommitted work|measured" \
  "a5|docker|prune|images|$((30 * GB))|unmeasured: docker did not answer|unread"
scan_probe "$SC_FRESH" "$((7 * GB))" "$TMPROOT/state-scan-base"; fresh_msg="$PROBE_MSG"
check "a fresh scan leaves the low verdict's exit code at 3" "$([ "$PROBE_RC" -eq 3 ] && echo ok || echo "exit $PROBE_RC")"
check "and the warning's first line exactly as it was" \
  "$([ "$(head -n 1 <<< "$fresh_msg")" = "$(head -n 1 <<< "$base_msg")" ] && echo ok || echo "first line: $(head -n 1 <<< "$fresh_msg")")"
check "and adds exactly one line, the rest of the warning untouched" \
  "$([ "$(grep -vF 'disk-clean' <<< "$fresh_msg")" = "$base_msg" ] && [ "$(grep -cF 'disk-clean' <<< "$fresh_msg")" = 1 ] && echo ok || echo "said: $fresh_msg")"
fresh_line="$(grep -F 'disk-clean' <<< "$fresh_msg")"
check "the line totals only what is offerable and not yet removed (10 + 4.5 GiB, which is 15.6 decimal GB)" \
  "$(grep -qF ' 15.6 GB ' <<< "$fresh_line" && ! grep -qF 'at least' <<< "$fresh_line" && echo ok || echo "said: $fresh_line")"
check "and says how old the scan is" "$(grep -qF 'taken 2 day(s) ago' <<< "$fresh_line" && echo ok || echo "said: $fresh_line")"
check "and suggests /disk-clean" "$(grep -qF 'run /disk-clean' <<< "$fresh_line" && echo ok || echo "said: $fresh_line")"
check "and holds no dash as punctuation" \
  "$(! grep -qE "[[:space:]]-[[:space:]]|$EMDASH|$ENDASH" <<< "$fresh_line" && echo ok || echo "said: $fresh_line")"
printf '%s\n' "$fresh_line" > "$SCANS/line-exact"

# Falling fast (exit 4) carries the same line.
S_SCF="$TMPROOT/state-scan-falling"; mkdir -p "$S_SCF"
FREE_SPACE_SCAN_RECORD="$SC_FRESH" probe "$((300 * GB))" "$((T0 - 10800))" "$S_SCF"
FREE_SPACE_SCAN_RECORD="$SC_FRESH" probe "$((60 * GB))" "$T0" "$S_SCF"
check "a falling verdict keeps exit 4 and adds the same line" \
  "$([ "$PROBE_RC" -eq 4 ] && grep -qxF "$fresh_line" <<< "$PROBE_MSG" && echo ok || echo "exit $PROBE_RC, said: $PROBE_MSG")"

# A disk with room says nothing, report or not: the line belongs to a warning.
scan_probe "$SC_FRESH" "$((200 * GB))"
check "a disk with room adds no line, even with a fresh scan" "$([ "$PROBE_RC" -eq 0 ] && [ -z "$PROBE_MSG" ] && echo ok || echo "exit $PROBE_RC, said: $PROBE_MSG")"
FREE_SPACE_SCAN_RECORD="$SC_FRESH" rprobe "$((200 * GB))" "$T0" "$TMPROOT/state-scan-report"
check "nor does --report on a disk with room" "$([ "$PROBE_RC" -eq 0 ] && ! grep -q 'disk-clean' <<< "$PROBE_MSG" && echo ok || echo "exit $PROBE_RC, said: $PROBE_MSG")"

# Every record that cannot be trusted adds nothing and changes nothing: the output is byte for
# byte the no scan warning, and the exit code is still 3.
same_as_base(){ [ "$PROBE_RC" -eq "$base_rc" ] && [ "$PROBE_MSG" = "$base_msg" ] && echo ok || echo "exit $PROBE_RC, said: $PROBE_MSG"; }
SC_STALE="$SCANS/stale.json"
scan_record "$SC_STALE" "$((T0 - 8 * DAY))" "s1|caches|trash|/x/c|$((10 * GB))|offerable|measured"
scan_probe "$SC_STALE" "$((7 * GB))" "$TMPROOT/state-scan-base"
check "a scan 8 days old adds nothing" "$(same_as_base)"
SC_EDGE="$SCANS/seven.json"
scan_record "$SC_EDGE" "$((T0 - 7 * DAY))" "s1|caches|trash|/x/c|$((10 * GB))|offerable|measured"
scan_probe "$SC_EDGE" "$((7 * GB))" "$TMPROOT/state-scan-base"
check "a scan exactly 7 days old adds nothing (under 7 days, not up to)" "$(same_as_base)"
SC_INSIDE="$SCANS/inside.json"
scan_record "$SC_INSIDE" "$((T0 - 7 * DAY + 60))" "s1|caches|trash|/x/c|$((10 * GB))|offerable|measured"
scan_probe "$SC_INSIDE" "$((7 * GB))" "$TMPROOT/state-scan-base"
check "a scan a minute under 7 days old is still used, and said to be 6 days old" \
  "$(grep -qF 'taken 6 day(s) ago' <<< "$PROBE_MSG" && echo ok || echo "said: $PROBE_MSG")"
SC_FUTURE="$SCANS/future.json"
scan_record "$SC_FUTURE" "$((T0 + 3600))" "s1|caches|trash|/x/c|$((10 * GB))|offerable|measured"
scan_probe "$SC_FUTURE" "$((7 * GB))" "$TMPROOT/state-scan-base"
check "a scan dated in the future adds nothing, since its age cannot be stated" "$(same_as_base)"
scan_probe "$SCANS/absent.json" "$((7 * GB))" "$TMPROOT/state-scan-base"
check "a missing scan file adds nothing" "$(same_as_base)"
SC_CUT="$SCANS/cut.json"
sed '$d' "$SC_FRESH" > "$SC_CUT"
scan_probe "$SC_CUT" "$((7 * GB))" "$TMPROOT/state-scan-base"
check "a scan file cut off before its closing line adds nothing" "$(same_as_base)"
SC_JUNK="$SCANS/junk.json"
printf 'not a record at all\n]}\n' > "$SC_JUNK"
scan_probe "$SC_JUNK" "$((7 * GB))" "$TMPROOT/state-scan-base"
check "a file that is not a scan record adds nothing" "$(same_as_base)"
SC_NOAT="$SCANS/noat.json"
{ printf '{"version":1,"scan_id":"x","items":[\n'; sed -n '2,$p' "$SC_FRESH"; } > "$SC_NOAT"
scan_probe "$SC_NOAT" "$((7 * GB))" "$TMPROOT/state-scan-base"
check "a record with no scanned_at adds nothing" "$(same_as_base)"
SC_BADITEM="$SCANS/baditem.json"
awk 'NR == 3 { print "{\"id\":\"broken\",\"category\":\"caches\",\"bytes\":5}," ; next } { print }' "$SC_FRESH" > "$SC_BADITEM"
scan_probe "$SC_BADITEM" "$((7 * GB))" "$TMPROOT/state-scan-base"
check "a record holding an item line it cannot read adds nothing, rather than a total missing that item" "$(same_as_base)"
: > "$SCANS/empty.json"
scan_probe "$SCANS/empty.json" "$((7 * GB))" "$TMPROOT/state-scan-base"
check "an empty scan file adds nothing" "$(same_as_base)"
mkdir -p "$SCANS/dir.json"
scan_probe "$SCANS/dir.json" "$((7 * GB))" "$TMPROOT/state-scan-base"
check "a folder where the scan file should be adds nothing" "$(same_as_base)"
SC_LOCKED="$SCANS/locked.json"
cp "$SC_FRESH" "$SC_LOCKED"; chmod 000 "$SC_LOCKED"
if cat "$SC_LOCKED" >/dev/null 2>&1; then
  check "an unreadable scan file adds nothing" "UNMEASURED: this user can read a mode 000 file (root?), so unreadability cannot be set up here"
else
  scan_probe "$SC_LOCKED" "$((7 * GB))" "$TMPROOT/state-scan-base"
  check "an unreadable scan file adds nothing" "$(same_as_base)"
fi
chmod 600 "$SC_LOCKED"

# Sizes that were not read in full are never counted as 0, and the total is said to be a floor.
# The rule is lib/disk-clean-units.sh's tally (DCU_AWK_TALLY and dcu_total_kind), shared with the
# disk-clean scan's closing summary; its cases, and that both callers use it and nothing else holds
# a copy, are in skills/disk-clean/test-disk-clean-scan.sh section 6c (#1866). These drive it
# through the warning.
SC_PART="$SCANS/partial.json"
scan_record "$SC_PART" "$((T0 - DAY))" \
  "p1|caches|trash|/x/c|$((10 * GB))|offerable|measured" \
  "p2|large-files|trash|/x/big|$((3 * GB))|offerable|partial"
scan_probe "$SC_PART" "$((7 * GB))"
check "a partly read size makes the total 'at least' that much" \
  "$([ "$PROBE_RC" -eq 3 ] && grep -qF 'at least 14.0 GB' <<< "$PROBE_MSG" && echo ok || echo "exit $PROBE_RC, said: $PROBE_MSG")"
printf '%s\n' "$(grep -F 'disk-clean' <<< "$PROBE_MSG")" > "$SCANS/line-at-least"
SC_UNREAD="$SCANS/unread.json"
scan_record "$SC_UNREAD" "$((T0 - DAY))" \
  "u1|caches|trash|/x/c|$((10 * GB))|offerable|measured" \
  "u2|playwright|trash|/x/pw||offerable|unread"
scan_probe "$SC_UNREAD" "$((7 * GB))"
check "an offerable item with no size read makes the total 'at least', never a 0 added in" \
  "$(grep -qF 'at least 10.7 GB' <<< "$PROBE_MSG" && echo ok || echo "said: $PROBE_MSG")"
SC_ALLUNREAD="$SCANS/allunread.json"
scan_record "$SC_ALLUNREAD" "$((T0 - DAY))" "v1|playwright|trash|/x/pw||offerable|unread" "v2|caches|trash|/x/c|$((5 * GB))|removed|measured"
scan_probe "$SC_ALLUNREAD" "$((7 * GB))"
check "offerable items whose sizes were all unread are said to be unsized, never '0 GB'" \
  "$(grep -qF '1 item(s)' <<< "$PROBE_MSG" && grep -qF 'could not read' <<< "$PROBE_MSG" && ! grep -qE ' 0(\.0)? ?[KMG]B' <<< "$PROBE_MSG" && echo ok || echo "said: $PROBE_MSG")"
printf '%s\n' "$(grep -F 'disk-clean' <<< "$PROBE_MSG")" > "$SCANS/line-unsized"

# PART OF A FOLDER KEPT ONLY IN iCLOUD (the PR #1857 review, 2026-10-28). The scan never reads a
# folder iCloud keeps only in the cloud, since reading it makes iCloud download it, so an item with
# one beneath it is sized from what is stored on this Mac alone and flagged icloud-only-part
# (lib/disk-clean-record.sh). The total is then right about this Mac and silent about the rest, so
# the line says so, in the review page's words ("kept only in iCloud", L118), without a figure for
# the part nobody measured. The flag is one entry of a comma list, never the icloud flag beside it.
SC_CLOUD="$SCANS/cloud.json"
scan_record "$SC_CLOUD" "$((T0 - DAY))" \
  "c1|caches|trash|/x/c|$((10 * GB))|offerable|measured" \
  "c2|build-folders|trash|/x/nm|$((3 * GB))|offerable|measured|icloud-only-part" \
  "c3|build-folders|trash|/x/nm2|$GB|offerable|measured|icloud,icloud-only-part" \
  "c4|build-folders|trash|/x/nm3|$GB|removed|measured|icloud-only-part" \
  "c5|build-folders|trash|/x/nm4|$GB|not offerable: in use|measured|icloud-only-part"
scan_probe "$SC_CLOUD" "$((7 * GB))" "$TMPROOT/state-scan-base"
cloud_line="$(grep -F 'disk-clean' <<< "$PROBE_MSG")"
check "an offered item partly kept only in iCloud leaves the low verdict's exit code at 3" "$([ "$PROBE_RC" -eq 3 ] && echo ok || echo "exit $PROBE_RC")"
check "and still adds exactly one line, the rest of the warning untouched" \
  "$([ "$(grep -vF 'disk-clean' <<< "$PROBE_MSG")" = "$base_msg" ] && [ "$(grep -cF 'disk-clean' <<< "$PROBE_MSG")" = 1 ] && echo ok || echo "said: $PROBE_MSG")"
check "the total is what is stored on this Mac (10 + 3 + 1 GiB, which is 15.0 decimal GB), not made 'at least' by the flag" \
  "$(grep -qF ' 15.0 GB ' <<< "$cloud_line" && ! grep -qF 'at least' <<< "$cloud_line" && echo ok || echo "said: $cloud_line")"
check "and the line says part of the offered items is kept only in iCloud, counting only those still offered" \
  "$(grep -qF 'Part of 2 item(s) it found is kept only in iCloud' <<< "$cloud_line" && echo ok || echo "said: $cloud_line")"
check "and that the part in iCloud was not measured and is not in the total, with no figure for it" \
  "$(grep -qF 'that part was not measured and is not in the total.' <<< "$cloud_line" && echo ok || echo "said: $cloud_line")"
check "and still ends by suggesting /disk-clean" "$(grep -qE 'run /disk-clean\.$' <<< "$cloud_line" && echo ok || echo "said: $cloud_line")"
check "and holds no dash as punctuation" \
  "$(! grep -qE "[[:space:]]-[[:space:]]|$EMDASH|$ENDASH" <<< "$cloud_line" && echo ok || echo "said: $cloud_line")"
printf '%s\n' "$cloud_line" > "$SCANS/line-icloud"
# Only the item flag icloud-only-part says so: the icloud flag (removing it removes it from iCloud
# on every device) is a different fact, and a flagged item no longer offered is not in the total.
SC_ICLOUDONLY="$SCANS/icloud-flag.json"
scan_record "$SC_ICLOUDONLY" "$((T0 - DAY))" \
  "i1|caches|trash|/x/c|$((10 * GB))|offerable|measured|icloud" \
  "i2|build-folders|trash|/x/nm|$GB|removed|measured|icloud-only-part" \
  "i3|build-folders|trash|/x/nm2|$GB|not offerable: in use|measured|icloud-only-part"
scan_probe "$SC_ICLOUDONLY" "$((7 * GB))"
check "an item flagged icloud alone, or a flagged one no longer offered, adds no iCloud note" \
  "$(grep -qF ' 10.7 GB ' <<< "$PROBE_MSG" && ! grep -qF 'kept only in iCloud' <<< "$PROBE_MSG" && echo ok || echo "said: $PROBE_MSG")"
# With a size read only in part as well, the total stays "at least" and the note is still said.
SC_CLOUDPART="$SCANS/cloud-partial.json"
scan_record "$SC_CLOUDPART" "$((T0 - DAY))" \
  "q1|caches|trash|/x/c|$((10 * GB))|offerable|partial" \
  "q2|build-folders|trash|/x/nm|$((3 * GB))|offerable|measured|icloud-only-part"
scan_probe "$SC_CLOUDPART" "$((7 * GB))"
check "with a partly read size as well, the total stays 'at least' and the iCloud note is still said" \
  "$(grep -qF 'at least 14.0 GB' <<< "$PROBE_MSG" && grep -qF 'Part of 1 item(s) it found is kept only in iCloud' <<< "$PROBE_MSG" && echo ok || echo "said: $PROBE_MSG")"
# The note qualifies the total, so a flagged item with no size, which is not in the total at all,
# is not counted in it: the total's own "at least" already covers that item.
SC_CLOUDUNSIZED="$SCANS/cloud-unsized.json"
scan_record "$SC_CLOUDUNSIZED" "$((T0 - DAY))" \
  "w1|caches|trash|/x/c|$((10 * GB))|offerable|measured" \
  "w2|build-folders|trash|/x/nm||offerable|unread|icloud-only-part" \
  "w3|build-folders|trash|/x/nm2|$GB|offerable|measured|icloud-only-part"
scan_probe "$SC_CLOUDUNSIZED" "$((7 * GB))"
check "a flagged item with no size is left out of the iCloud count, which covers only what the total holds" \
  "$(grep -qF 'at least 11.8 GB' <<< "$PROBE_MSG" && grep -qF 'Part of 1 item(s) it found is kept only in iCloud' <<< "$PROBE_MSG" && echo ok || echo "said: $PROBE_MSG")"

# Everything already removed: the scan has nothing left, which is said rather than a total of 0.
SC_DONE="$SCANS/done.json"
scan_record "$SC_DONE" "$((T0 - 3 * 3600))" "d1|caches|trash|/x/c|$((10 * GB))|removed|measured" "d2|trash|empty|/x/t|$((2 * GB))|trashed|measured"
scan_probe "$SC_DONE" "$((7 * GB))"
check "a scan with everything removed says nothing is left, in hours when under a day old" \
  "$([ "$PROBE_RC" -eq 3 ] && grep -qF 'taken 3 hour(s) ago' <<< "$PROBE_MSG" && grep -qF 'nothing left' <<< "$PROBE_MSG" && echo ok || echo "exit $PROBE_RC, said: $PROBE_MSG")"
printf '%s\n' "$(grep -F 'disk-clean' <<< "$PROBE_MSG")" > "$SCANS/line-nothing-left"
# A scan that offered nothing at all is not one whose offers were taken, and one that could not
# judge some of what it found says so (L540: no answer without its measured reason). Measured on
# 2026-10-28: a real claude-temp scan found 376 folders and judged none, because the session map
# was empty while Claude Code ran.
SC_NONE="$SCANS/none.json"
scan_record "$SC_NONE" "$((T0 - 3600))" "n1|claude-temp|trash|/x/t1|4096|unmeasured: the session map is empty|measured" \
  "n2|claude-temp|trash|/x/t2|4096|unmeasured: the session map is empty|measured" "n3|caches|trash|/x/c|$GB|not offerable: in use|measured"
scan_probe "$SC_NONE" "$((7 * GB))"
check "a scan that offered nothing says it found nothing it could remove, and how many it could not judge" \
  "$(grep -qF 'found nothing it could remove' <<< "$PROBE_MSG" && grep -qF 'could not judge 2 item(s)' <<< "$PROBE_MSG" && ! grep -qF 'nothing left' <<< "$PROBE_MSG" && echo ok || echo "said: $PROBE_MSG")"
printf '%s\n' "$(grep -F 'disk-clean' <<< "$PROBE_MSG")" > "$SCANS/line-found-nothing"

# THE TALLY IS KEPT BETWEEN PROMPTS. Reading a record costs about 0.14 ms an item (0.76 s for 5,264
# items, measured 2026-10-28), and this runs on every prompt while the disk is low, so the tally is
# kept beside the readings, keyed on the record's inode, modification time, size and path, and read again
# only when one of them moves. Every writer of the record (the scan, disk-remove's marks) renames a
# new file into place, so each write is a new inode even inside one second at one size.
S_TALLY="$TMPROOT/state-scan-tally"; mkdir -p "$S_TALLY"
SC_MARK="$SCANS/mark.json"; cp "$SC_FRESH" "$SC_MARK"
scan_probe "$SC_MARK" "$((7 * GB))" "$S_TALLY"
check "the first warning reads the record and keeps its tally" \
  "$(grep -qF ' 15.6 GB ' <<< "$PROBE_MSG" && [ -s "$S_TALLY/disk-clean-tally" ] && echo ok || echo "tally file: $(ls "$S_TALLY"), said: $PROBE_MSG")"
mark_sid="$(dcr_header "$SC_MARK" scan_id)"
printf 'a2%sremoved\n' "$US" > "$SCANS/marks-1"; dcr_mark "$SC_MARK" "$mark_sid" "$SCANS/marks-1"
scan_probe "$SC_MARK" "$((7 * GB))" "$S_TALLY"
check "a removal marked in the record after that is in the next warning's total" \
  "$(grep -qF ' 10.7 GB ' <<< "$PROBE_MSG" && echo ok || echo "said: $PROBE_MSG")"
# "truncated" is as long as "offerable", so this mark leaves the record the same size, and it lands
# inside the same second: only the new file's inode tells the two apart.
printf 'a1%struncated\n' "$US" > "$SCANS/marks-2"; dcr_mark "$SC_MARK" "$mark_sid" "$SCANS/marks-2"
scan_probe "$SC_MARK" "$((7 * GB))" "$S_TALLY"
check "and a mark that leaves the record the same size is seen too" \
  "$(grep -qF 'has nothing left to offer' <<< "$PROBE_MSG" && echo ok || echo "said: $PROBE_MSG")"
# The kept tally is what a matching warning reads: one planted with the record's own key is believed,
# which is the proof the read is skipped, and one that is not a tally is read past, never shown.
SC_KEEP="$SCANS/keep.json"; cp "$SC_FRESH" "$SC_KEEP"
S_KEEP="$TMPROOT/state-scan-keep"; mkdir -p "$S_KEEP"
scan_probe "$SC_KEEP" "$((7 * GB))" "$S_KEEP"
keep_key="$(sed -n 1p "$S_KEEP/disk-clean-tally")"
printf '%s\n%s 2 0 %s 0 0 0 0 1\n' "$keep_key" "$((T0 - DAY))" "$((99 * 1024 * 1024))" > "$S_KEEP/disk-clean-tally"
scan_probe "$SC_KEEP" "$((7 * GB))" "$S_KEEP"
check "a kept tally whose key matches the record is used without reading the record again" \
  "$(grep -qF ' 106.3 GB ' <<< "$PROBE_MSG" && grep -qF 'taken 1 day(s) ago' <<< "$PROBE_MSG" && grep -qF 'Part of 1 item(s)' <<< "$PROBE_MSG" && echo ok || echo "said: $PROBE_MSG")"
# A tally kept before the iCloud count was added holds eight numbers. Believed, it would hide the
# note until the record next changed, so it is read past like any other tally that is not one.
SC_OLDTALLY="$SCANS/old-tally.json"; cp "$SC_CLOUD" "$SC_OLDTALLY"
S_OLDTALLY="$TMPROOT/state-scan-oldtally"; mkdir -p "$S_OLDTALLY"
scan_probe "$SC_OLDTALLY" "$((7 * GB))" "$S_OLDTALLY"
old_key="$(sed -n 1p "$S_OLDTALLY/disk-clean-tally")"
printf '%s\n%s 3 0 %s 0 0 1 0\n' "$old_key" "$((T0 - DAY))" "$((14 * 1024 * 1024))" > "$S_OLDTALLY/disk-clean-tally"
scan_probe "$SC_OLDTALLY" "$((7 * GB))" "$S_OLDTALLY"
check "a tally kept in the eight number form from before the iCloud count is read past, so the note is said" \
  "$(grep -qxF "$cloud_line" <<< "$PROBE_MSG" && echo ok || echo "said: $PROBE_MSG")"
printf '%s\nnot a tally at all\n' "$keep_key" > "$S_KEEP/disk-clean-tally"
scan_probe "$SC_KEEP" "$((7 * GB))" "$S_KEEP"
check "a kept tally that is not one is read past, and the record read again" \
  "$(grep -qxF "$fresh_line" <<< "$PROBE_MSG" && echo ok || echo "said: $PROBE_MSG")"

# Unset, the record is read where disk-clean's scan writes it, under HOME (scan-lib.sh's DCS_RECORD).
FAKE_HOME="$TMPROOT/fake-home"; mkdir -p "$FAKE_HOME/.claude/state/disk-clean"
cp "$SC_FRESH" "$FAKE_HOME/.claude/state/disk-clean/last-scan.json"
FREE_SPACE_BYTES="$((7 * GB))" FREE_SPACE_NOW="$T0" FREE_SPACE_STATE_DIR="$TMPROOT/state-scan-home" FREE_SPACE_PATH=/fixture \
  HOME="$FAKE_HOME" FREE_SPACE_SCAN_RECORD= bash "$CHECK" > "$TMPROOT/scan-home-out" 2>&1
check "with no seam set, the record is read from ~/.claude/state/disk-clean/last-scan.json" \
  "$(grep -qxF "$fresh_line" "$TMPROOT/scan-home-out" && echo ok || echo "said: $(cat "$TMPROOT/scan-home-out")")"
check "and the /disk-clean skill the line suggests is there to run (L111)" \
  "$([ -f "$DIR/../skills/disk-clean/SKILL.md" ] && grep -q '^name: disk-clean$' "$DIR/../skills/disk-clean/SKILL.md" && echo ok || echo "no disk-clean skill beside $DIR")"
check "which is where disk-clean's scan writes it" \
  "$(grep -qF 'DCS_RECORD="$DCS_STATE/last-scan.json"' "$DIR/../skills/disk-clean/scan-lib.sh" && grep -qF 'DCS_STATE="$HOME/.claude/state/disk-clean"' "$DIR/../skills/disk-clean/scan-lib.sh" && echo ok || echo "scan-lib.sh no longer names that path")"

# One unit in one warning (#1807): the free space figure, the floor and the scan's total are all
# worded by dcu_human, so 10 GiB free and a 10 GiB scan total read alike, never as "10 GB free"
# beside "10.7 GB" found. Only the words change: the floor is still FREE_SPACE_FLOOR_GB GiB.
. "$DIR/lib/disk-clean-units.sh" || { echo "FAIL: lib/disk-clean-units.sh is missing"; printf 'SUITE-RESULT passed=0 failed=1\n'; exit 1; }
SC_UNIT="$SCANS/unit.json"
scan_record "$SC_UNIT" "$((T0 - DAY))" "u1|caches|trash|/x/c|$((10 * GB))|offerable|measured"
scan_probe "$SC_UNIT" "$((10 * GB))"
unit_words="$(dcu_human $((10 * GB / 1024)))"
check "10 GiB free and a 10 GiB scan total are worded alike, by the one size rule ($unit_words)" \
  "$([ "$PROBE_RC" -eq 3 ] && grep -qF "only $unit_words free on /fixture" <<< "$PROBE_MSG" && grep -qF "found $unit_words that it could remove" <<< "$PROBE_MSG" && echo ok || echo "exit $PROBE_RC, said: $PROBE_MSG")"
check "which is the figure Finder shows for 10 GiB, 10.7 GB" \
  "$(grep -qF 'only 10.7 GB free on /fixture' <<< "$PROBE_MSG" && echo ok || echo "said: $PROBE_MSG")"
check "and the floor it is under is worded by the same rule ($(dcu_human $((20 * GB / 1024))))" \
  "$(grep -qF "under the $(dcu_human $((20 * GB / 1024))) floor" <<< "$PROBE_MSG" && echo ok || echo "said: $PROBE_MSG")"
scan_probe "$TMPROOT/no-scan-here/last-scan.json" "$((20 * GB))"
check "the floor itself is unchanged: 20 GiB free is not under it (exit 0)" "$([ "$PROBE_RC" -eq 0 ] && echo ok || echo "exit $PROBE_RC, said: $PROBE_MSG")"
scan_probe "$TMPROOT/no-scan-here/last-scan.json" "$((20 * GB - 1))"
check "and one byte less is (exit 3)" "$([ "$PROBE_RC" -eq 3 ] && echo ok || echo "exit $PROBE_RC, said: $PROBE_MSG")"
scan_probe "$TMPROOT/no-scan-here/last-scan.json" "$((500 * 1024 * 1024))"
check "under a GB the free space is worded in MB by the same rule, never as 0 GB" \
  "$([ "$PROBE_RC" -eq 3 ] && grep -qF "only $(dcu_human $((500 * 1024))) free on /fixture" <<< "$PROBE_MSG" && echo ok || echo "exit $PROBE_RC, said: $PROBE_MSG")"

# ---- a process left running with no parent, named on a low or falling verdict (#3561) ----
# On 2026-11-24 19 shells a builder agent's commands had started ran on with no parent for about 90
# minutes and filled the disk at up to 24 GB an hour, and no folder size showed them. No process
# table from that day survives, so these tables are NOT copies of it. Each row is shaped from a
# reading of this Mac's own table on 2026-11-26 (the personal MacBook, load average 34 to 385):
#   - the long runner from two self ending stand in shells started the way the 11-24 harness was
#     (bash -c from a Bash tool shell that then ended): parent 1, the group of the shell that had
#     gone, 28% of one processor for one that wrote its here string files itself and 0.43% for one
#     that ran cat for each, both read 37 seconds after they started;
#   - the idle one from that table's four processes whose group leader had gone, every one a
#     crashpad handler at 0 seconds of processor time after about 30 hours;
#   - the daemon from launchd's jobs, which lead their own group (fseventsd at 35%);
#   - the service from Backblaze's bztransmit, parent 1 but its group's leader bzserv alive (38%).
# The columns are the ones the check asks ps for: pid, ppid, pgid, etime, time, ucomm (L48). The
# names are what ps -o ucomm= printed for those programs on this Mac on 2026-11-29 (chrome_crashpad_
# is the crashpad handler's name cut at 16 characters).
ps_table(){   # ps_table <name> <rows...> -> prints the path of an executable printing those rows
  local f="$TMPROOT/ps-table-$1" exe="$TMPROOT/ps-cmd-$1"
  shift
  printf '%s\n' "    1     0     1 1-05:48:00   625:26.22 launchd" "$@" > "$f"
  printf '#!/bin/sh\n: >> "%s.called"\ncat "%s"\n' "$exe" "$f" > "$exe"; chmod +x "$exe"
  printf '%s' "$exe"
}
ps_probe(){   # ps_probe <ps command> <free bytes> [VAR=value...] -> sets PROBE_RC and PROBE_MSG
  local cmd="$1" free="$2" out="$TMPROOT/ps-probe-out" state="$TMPROOT/state-ps-$RANDOM"
  shift 2; mkdir -p "$state"
  env FREE_SPACE_BYTES="$free" FREE_SPACE_NOW="$T0" FREE_SPACE_STATE_DIR="$state" FREE_SPACE_PATH=/fixture \
    FREE_SPACE_PS_CMD="$cmd" "$@" bash "$CHECK" > "$out" 2>&1
  PROBE_RC=$?
  PROBE_MSG="$(cat "$out" 2>/dev/null || true)"
}
ROW_RUNNER=" 7001     1  6990    01:30:00    25:12.00 bash"
ROW_RUNNER_CHILDREN=" 7002     1  6990    01:30:00     0:23.22 zsh"
ROW_IDLE=" 5001     1  4990 1-05:47:55     0:00.00 chrome_crashpad_"
ROW_DAEMON="  401     1   401 1-05:48:45   625:30.11 fseventsd"
ROW_SERVICE_LEAD=" 3001     1  3001    01:05:00    10:00.00 bzserv"
ROW_SERVICE=" 3002     1  3001    01:04:46    24:40.00 bztransmit"
ROW_PARENT=" 8000     1  8000    02:00:00     0:01.00 zsh"
ROW_PARENTED=" 8001  8000  8000    01:30:00    25:12.00 bash"
ROW_YOUNG=" 9001     1  8990       05:00     1:30.00 bash"
ORPHAN_HEAD='no parent'

PS_RUNNER="$(ps_table runner "$ROW_RUNNER")"
ps_probe "$PS_RUNNER" "$((1 * GB))"; runner_msg="$PROBE_MSG"
check "a low disk with a parentless long runner still exits 3" "$([ "$PROBE_RC" -eq 3 ] && echo ok || echo "exit $PROBE_RC, said: $runner_msg")"
check "and the warning names it, by program and process id" \
  "$(grep -qF 'bash (pid 7001)' <<< "$runner_msg" && grep -qF "$ORPHAN_HEAD" <<< "$runner_msg" && echo ok || echo "said: $runner_msg")"
check "and says how long it has run, with its units, and its share of one processor" \
  "$(grep -qxF '  bash (pid 7001): running 1h 30m, 28.0% of one processor on average' <<< "$runner_msg" && echo ok || echo "said: $runner_msg")"
check "and hands over a command that only reads, naming the process ids it found" \
  "$(grep -qxF 'ps -o pid,ppid,etime,time,ucomm -p 7001' <<< "$runner_msg" && echo ok || echo "said: $runner_msg")"
# A session that runs the handed command copies what it prints into its transcript, so it asks for
# the short name, never the command line whose arguments can hold a secret.
handed_ps="$(grep -E '^ps -o ' <<< "$runner_msg")"
handed_fields="${handed_ps#ps -o }"; handed_fields="${handed_fields%% *}"
check "and the handed command asks ps for the short name, never the command line with its arguments" \
  "$([ "$handed_ps" = 'ps -o pid,ppid,etime,time,ucomm -p 7001' ] && [ "$handed_fields" = pid,ppid,etime,time,ucomm ] && echo ok || echo "handed: '$handed_ps', fields: '$handed_fields'")"
# The warning names; whether to stop a process is Dan's decision, so no stopping command is handed
# over and no sentence tells anybody to stop one (#3561's second open question).
check "and hands over no command that stops or signals a process" \
  "$(! grep -qE '(^|[^a-z])(kill|pkill|killall)([^a-z]|$)' <<< "$runner_msg" && echo ok || echo "said: $runner_msg")"
check "and calls it a suspect, never a measured cause" \
  "$(grep -qF 'suspect' <<< "$runner_msg" && echo ok || echo "said: $runner_msg")"

PS_IDLE="$(ps_table idle "$ROW_IDLE")"
ps_probe "$PS_IDLE" "$((1 * GB))"
check "a parentless process idle at zero processor is not named (control)" \
  "$([ "$PROBE_RC" -eq 3 ] && ! grep -qF "$ORPHAN_HEAD" <<< "$PROBE_MSG" && ! grep -qF '5001' <<< "$PROBE_MSG" && echo ok || echo "exit $PROBE_RC, said: $PROBE_MSG")"

PS_PARENTED="$(ps_table parented "$ROW_PARENT" "$ROW_PARENTED")"
ps_probe "$PS_PARENTED" "$((1 * GB))"
check "a long runner whose parent is alive is not named (control)" \
  "$([ "$PROBE_RC" -eq 3 ] && ! grep -qF "$ORPHAN_HEAD" <<< "$PROBE_MSG" && ! grep -qF '8001' <<< "$PROBE_MSG" && echo ok || echo "exit $PROBE_RC, said: $PROBE_MSG")"
# The case the parent term alone decides: a busy child of the parentless runner is in the same gone
# group, but its parent is alive (the runner), so only the runner is named. Without the parent
# term, the gone group alone would name the child too.
ROW_ORPHAN_CHILD=" 7003  7001  6990    01:30:00    25:12.00 python3"
PS_ORPHAN_CHILD="$(ps_table orphan-child "$ROW_RUNNER" "$ROW_ORPHAN_CHILD")"
ps_probe "$PS_ORPHAN_CHILD" "$((1 * GB))"
check "a long runner whose parent is alive is not named even when its group's leader is gone (control)" \
  "$([ "$PROBE_RC" -eq 3 ] && grep -qF 'bash (pid 7001)' <<< "$PROBE_MSG" && ! grep -qF '7003' <<< "$PROBE_MSG" && ! grep -qF 'python3' <<< "$PROBE_MSG" && echo ok || echo "exit $PROBE_RC, said: $PROBE_MSG")"

PS_DAEMONS="$(ps_table daemons "$ROW_DAEMON" "$ROW_SERVICE_LEAD" "$ROW_SERVICE")"
ps_probe "$PS_DAEMONS" "$((1 * GB))"
check "busy launchd jobs and a service whose group leader lives are not named (control)" \
  "$([ "$PROBE_RC" -eq 3 ] && ! grep -qF "$ORPHAN_HEAD" <<< "$PROBE_MSG" && echo ok || echo "exit $PROBE_RC, said: $PROBE_MSG")"

PS_YOUNG="$(ps_table young "$ROW_YOUNG")"
ps_probe "$PS_YOUNG" "$((1 * GB))"
check "a busy parentless process younger than the shortest span a fall is judged over is not named (control)" \
  "$([ "$PROBE_RC" -eq 3 ] && ! grep -qF "$ORPHAN_HEAD" <<< "$PROBE_MSG" && echo ok || echo "exit $PROBE_RC, said: $PROBE_MSG")"

PS_MIXED="$(ps_table mixed "$ROW_DAEMON" "$ROW_SERVICE_LEAD" "$ROW_SERVICE" "$ROW_IDLE" "$ROW_RUNNER" "$ROW_RUNNER_CHILDREN" "$ROW_PARENT" "$ROW_PARENTED" "$ROW_YOUNG")"
ps_probe "$PS_MIXED" "$((1 * GB))"; mixed_msg="$PROBE_MSG"
check "in a whole table only the two parentless long runners are named, the slow one at its own share" \
  "$([ "$(grep -cE '^  [^ ].* \(pid [0-9]+\): ' <<< "$mixed_msg")" -eq 2 ] && grep -qxF '  zsh (pid 7002): running 1h 30m, 0.4% of one processor on average' <<< "$mixed_msg" && echo ok || echo "said: $mixed_msg")"
# The printed name is the only text of a process the warning shows, and the warning goes into the
# session's transcript, so no argument may ever reach it. ps's comm on macOS is argv[0] as the
# process left it, and a process that sets its own title (node under npm exec, so an MCP server a
# dead session left behind) has its whole command line there. These name fields are made up; the
# secrets in them are plain made up text.
name_of(){   # name_of <message> <pid> -> the name printed before "(pid <pid>)"
  local line
  line="$(grep -F "(pid $2)" <<< "$1")"
  line="${line%%$'\n'*}"; line="${line#  }"
  printf '%s' "${line% (pid $2)*}"
}
ESC="$(printf '\033')"; BEL="$(printf '\007')"
ROW_TITLE=" 7005     1  6990    01:30:00    25:12.00 npm exec made-up-server --api-key=MADEUPSECRET123"
ROW_TITLE_PATH=" 7006     1  6990    01:30:00    25:12.00 /usr/local/bin/node /opt/made-up/server.js --token=MADEUP/SECRET456"
ROW_ESCAPES=" 7007     1  6990    01:30:00    25:12.00 ba${ESC}[31msh${BEL}"
ROW_LONG=" 7008     1  6990    01:30:00    25:12.00 made-up-program-name-that-runs-on"
ROW_UNPRINTABLE=" 7009     1  6990    01:30:00    25:12.00 ${ESC}${BEL}"
PS_TITLES="$(ps_table titles "$ROW_TITLE" "$ROW_TITLE_PATH" "$ROW_ESCAPES" "$ROW_LONG" "$ROW_UNPRINTABLE")"
ps_probe "$PS_TITLES" "$((1 * GB))"; titles_msg="$PROBE_MSG"
check "a process whose name field holds its command line is named by its program alone, never an argument" \
  "$([ "$PROBE_RC" -eq 3 ] && [ "$(name_of "$titles_msg" 7005)" = npm ] && ! grep -qF 'MADEUPSECRET123' <<< "$titles_msg" && ! grep -qF 'made-up-server' <<< "$titles_msg" && echo ok || echo "exit $PROBE_RC, said: $titles_msg")"
check "and a command line whose argument holds a slash is named by its program, never the piece after that slash" \
  "$([ "$(name_of "$titles_msg" 7006)" = node ] && ! grep -qF 'SECRET456' <<< "$titles_msg" && ! grep -qF 'server.js' <<< "$titles_msg" && echo ok || echo "said: $titles_msg")"
check "and a name holding an escape sequence or a control character is printed without them" \
  "$([ "$(name_of "$titles_msg" 7007)" = ba31msh ] && ! grep -qF "$ESC" <<< "$titles_msg" && ! grep -qF "$BEL" <<< "$titles_msg" && echo ok || echo "said: $titles_msg")"
check "and a name longer than ps's own 16 characters is cut at 16" \
  "$([ "$(name_of "$titles_msg" 7008)" = made-up-program- ] && echo ok || echo "said: $titles_msg")"
check "and a name with nothing printable in it is said as unprintable, never left blank" \
  "$([ "$(name_of "$titles_msg" 7009)" = 'unprintable name' ] && echo ok || echo "said: $titles_msg")"
# ps's ucomm can hold a space (it printed "Slack Helper (Re" here on 2026-11-29), and a space is
# where an argument would start, so only the first word is printed.
PS_SPACED="$(ps_table spaced " 7004     1  6990    01:30:00    25:12.00 Slack Helper (Re")"
ps_probe "$PS_SPACED" "$((1 * GB))"
check "a parentless runner whose program name holds a space is named by its first word, never what follows" \
  "$(grep -qF '  Slack (pid 7004): running 1h 30m' <<< "$PROBE_MSG" && ! grep -qF 'Helper' <<< "$PROBE_MSG" && echo ok || echo "said: $PROBE_MSG")"

# The 11-24 night had 19 shells, so the cap is the path it would take: 10 named, the rest counted,
# every one of them in the command that reads them.
cap_rows=(); cap_pids=""
for cap_i in $(seq 7101 7119); do
  cap_rows+=(" $cap_i     1  6990    01:30:00    25:12.00 bash")
  cap_pids="${cap_pids:+$cap_pids,}$cap_i"
done
PS_CAP="$(ps_table cap "${cap_rows[@]}")"
ps_probe "$PS_CAP" "$((1 * GB))"; cap_msg="$PROBE_MSG"
cap_named="$(grep -E '^  [^ ].* \(pid [0-9]+\): ' <<< "$cap_msg" | sed -E 's/.*\(pid ([0-9]+)\).*/\1/' | paste -sd, -)"
check "19 parentless runners name the first 10 and say how many more there are" \
  "$([ "$PROBE_RC" -eq 3 ] && [ "$cap_named" = "$(seq 7101 7110 | paste -sd, -)" ] && grep -qxF '  and 9 more, listed by the command below.' <<< "$cap_msg" && echo ok || echo "exit $PROBE_RC, named: $cap_named, said: $cap_msg")"
check "and the command that reads them names all 19" \
  "$(grep -qxF "ps -o pid,ppid,etime,time,ucomm -p $cap_pids" <<< "$cap_msg" && echo ok || echo "said: $cap_msg")"

# A falling verdict names it too: that is the warning the 11-24 disk would have raised first.
S_PS_FALL="$TMPROOT/state-ps-fall"; mkdir -p "$S_PS_FALL"
FREE_SPACE_PS_CMD="$PS_RUNNER" probe "$((300 * GB))" "$((T0 - 10800))" "$S_PS_FALL"
FREE_SPACE_PS_CMD="$PS_RUNNER" probe "$((60 * GB))" "$T0" "$S_PS_FALL"
check "a falling verdict names a parentless long runner as well" \
  "$([ "$PROBE_RC" -eq 4 ] && grep -qF 'bash (pid 7001)' <<< "$PROBE_MSG" && echo ok || echo "exit $PROBE_RC, said: $PROBE_MSG")"

# A disk with room says nothing and does not even read the table, so an ordinary prompt pays nothing.
rm -f "$PS_RUNNER.called"
ps_probe "$PS_RUNNER" "$((200 * GB))"
check "a disk with room says nothing about it and never reads the process table" \
  "$([ "$PROBE_RC" -eq 0 ] && [ -z "$PROBE_MSG" ] && [ ! -e "$PS_RUNNER.called" ] && echo ok || echo "exit $PROBE_RC, read: $([ -e "$PS_RUNNER.called" ] && echo yes || echo no), said: $PROBE_MSG")"

# A table that cannot be read is said as not looked, never as nothing found (L11, L98).
PS_FAIL="$TMPROOT/ps-fail"
printf '#!/bin/sh\necho "ps: not permitted" >&2\nexit 1\n' > "$PS_FAIL"; chmod +x "$PS_FAIL"
ps_probe "$PS_FAIL" "$((1 * GB))"
check "a process table that cannot be read is said, with what ps said, and the verdict still stands" \
  "$([ "$PROBE_RC" -eq 3 ] && grep -qF 'Could not read the process table' <<< "$PROBE_MSG" && ! grep -qF 'bash (pid' <<< "$PROBE_MSG" && grep -qF 'not permitted' <<< "$PROBE_MSG" && echo ok || echo "exit $PROBE_RC, said: $PROBE_MSG")"
PS_JUNK="$TMPROOT/ps-junk"
printf '#!/bin/sh\necho "nothing like a table"\n' > "$PS_JUNK"; chmod +x "$PS_JUNK"
ps_probe "$PS_JUNK" "$((1 * GB))"
check "a table with no row that can be read is said as not read, never as nothing found" \
  "$([ "$PROBE_RC" -eq 3 ] && grep -qF 'Could not read the process table (ps printed no row' <<< "$PROBE_MSG" && echo ok || echo "exit $PROBE_RC, said: $PROBE_MSG")"
PS_HANG="$TMPROOT/ps-hang"
printf '#!/bin/sh\nsleep 5\n' > "$PS_HANG"; chmod +x "$PS_HANG"
# The words come only from bounded_run's 124, the bound running out, so no wall clock is judged here
# (a loaded Mac reaches any few seconds ceiling with nothing broken, L290).
ps_probe "$PS_HANG" "$((1 * GB))" FREE_SPACE_PS_SECONDS=1
check "a process table that does not answer is given up on at its bound and said" \
  "$([ "$PROBE_RC" -eq 3 ] && grep -qF 'did not answer within 1s' <<< "$PROBE_MSG" && echo ok || echo "exit $PROBE_RC, said: $PROBE_MSG")"
ps_probe "$PS_RUNNER" "$((1 * GB))" FREE_SPACE_PS_SECONDS=soon
check "a bound that is not a whole number is said, and the table is not read unbounded" \
  "$([ "$PROBE_RC" -eq 3 ] && grep -qF 'FREE_SPACE_PS_SECONDS' <<< "$PROBE_MSG" && ! grep -qF 'bash (pid 7001)' <<< "$PROBE_MSG" && echo ok || echo "exit $PROBE_RC, said: $PROBE_MSG")"
ps_probe "$PS_RUNNER" "$((1 * GB))" FREE_SPACE_PS_SECONDS=0
check "a bound of 0 turns the reading off and says so" \
  "$([ "$PROBE_RC" -eq 3 ] && grep -qF 'FREE_SPACE_PS_SECONDS=0' <<< "$PROBE_MSG" && ! grep -qF 'bash (pid 7001)' <<< "$PROBE_MSG" && echo ok || echo "exit $PROBE_RC, said: $PROBE_MSG")"

# ================== the nudge: WHEN the answer is spoken ==================
# The check answers the question; the nudge decides when to say it. Same split as
# project-list-nudge.sh, so there is one implementation of the question (L107).
NSTATE="$TMPROOT/nudge-state"; mkdir -p "$NSTATE"
payload(){ printf '{"session_id": "%s", "prompt": "hello"}' "${1:-sess-a}"; }
nudge(){   # nudge <free bytes> <epoch> <check state dir> [session] -> prints all output
  payload "${4:-sess-a}" | FREE_SPACE_BYTES="$1" FREE_SPACE_NOW="$2" FREE_SPACE_STATE_DIR="$3" \
    FREE_SPACE_PATH=/fixture FREE_SPACE_NUDGE_STATE_DIR="$NSTATE" bash "$NUDGE" 2>&1
}

NS1="$TMPROOT/ns1"; mkdir -p "$NS1"
n_fine="$(nudge "$((200 * GB))" "$T0" "$NS1" sess-fine)"; n_fine_rc=$?
check "a healthy disk gets no notice at all" \
  "$([ -z "$n_fine" ] && echo ok || echo "said: $n_fine")"
check "and the prompt is never blocked" "$([ "$n_fine_rc" -eq 0 ] && echo ok || echo "exit $n_fine_rc")"

NS2="$TMPROOT/ns2"; mkdir -p "$NS2"
n_first="$(nudge "$((7 * GB))" "$T0" "$NS2" sess-low)"
check "a low disk is said unprompted" \
  "$(grep -q 'GB free on' <<< "$n_first" && echo ok || echo "said: $n_first")"
check "and the notice names the skill that knows what to do next" \
  "$(grep -q 'disk-full' <<< "$n_first" && echo ok || echo "said: $n_first")"
NS_SYM="$TMPROOT/ns-sym"; mkdir -p "$NS_SYM"
n_sym="$(payload sess-sym | FREE_SPACE_BYTES="$((7 * GB))" FREE_SPACE_NOW="$T0" FREE_SPACE_STATE_DIR="$NS_SYM" \
  FREE_SPACE_PATH=/fixture FREE_SPACE_SYMBOL_CACHE="$SYMDIR" FREE_SPACE_NUDGE_STATE_DIR="$NSTATE" bash "$NUDGE" 2>&1)"
check "the notice carries the symbol cache commands through to the session" \
  "$(grep -qxF 'sudo du -sh /System/Library/Caches/com.apple.coresymbolicationd' <<< "$n_sym" && echo ok || echo "said: $n_sym")"
n_again="$(nudge "$((7 * GB))" "$((T0 + 60))" "$NS2" sess-low)"
check "the same answer is not repeated on the next prompt" \
  "$([ -z "$n_again" ] && echo ok || echo "said: $n_again")"
# Quiet while nothing changes, and loud again when it gets worse: a disk that goes on falling is
# not the same answer as one that has stopped (L152).
n_worse="$(nudge "$((1 * GB))" "$((T0 + 120))" "$NS2" sess-low)"
check "but a materially worse answer is said again" \
  "$(grep -q 'GB free on' <<< "$n_worse" && echo ok || echo "said: $n_worse")"
# The figure is worded by the one size rule (#1807), "1.1 GB" or "524 MB", and the bands are whole
# GB: the nudge must read both forms, or an answer it cannot read keys on the verdict alone and is
# said again on a change no band records.
NS_MB="$TMPROOT/ns-mb"; mkdir -p "$NS_MB"
n_mb1="$(nudge "$((1 * GB))" "$T0" "$NS_MB" sess-mb)"
n_mb2="$(nudge "$((500 * 1024 * 1024))" "$((T0 + 60))" "$NS_MB" sess-mb)"
check "1.1 GB and then 524 MB free are both read as band 0, so the second is not repeated" \
  "$(grep -qF '1.1 GB free on' <<< "$n_mb1" && [ -z "$n_mb2" ] && echo ok || echo "first said: $n_mb1; second said: $n_mb2")"
# A new session loaded nothing and has been told nothing, so it hears it too.
n_other="$(nudge "$((7 * GB))" "$((T0 + 180))" "$NS2" sess-other)"
check "a different session is told as well, having heard nothing itself" \
  "$(grep -q 'GB free on' <<< "$n_other" && echo ok || echo "said: $n_other")"

# Swap crossing its share is a new answer even when the free space has not moved, so the memory
# holders are named once when it appears, and then not again on every prompt (#1770).
NS_SWAP="$TMPROOT/ns-swap"; mkdir -p "$NS_SWAP"
swap_nudge(){   # swap_nudge <epoch> <swap reader>
  payload sess-swap | FREE_SPACE_BYTES="$((7 * GB))" FREE_SPACE_NOW="$1" FREE_SPACE_STATE_DIR="$NS_SWAP" \
    FREE_SPACE_PATH=/fixture FREE_SPACE_NUDGE_STATE_DIR="$NSTATE" FREE_SPACE_SWAP_CMD="$2" \
    FREE_SPACE_TOP_CMD="$TOP_BUSY" FREE_SPACE_DERIVED_DATA_SECONDS=0 bash "$NUDGE" 2>&1
}
swap_nudge "$T0" "$SWAP_SMALL" > /dev/null
n_swap="$(swap_nudge "$((T0 + 60))" "$SWAP_BIG")"
check "swap crossing its share is said, holders and all, though the free space has not moved" \
  "$(grep -q 'bzserv (pid 612)' <<< "$n_swap" && echo ok || echo "said: $n_swap")"
n_swap_again="$(swap_nudge "$((T0 + 120))" "$SWAP_BIG")"
check "and the holders are not named again on the next prompt" \
  "$([ -z "$n_swap_again" ] && echo ok || echo "said: $n_swap_again")"

# Swap nearly full on a disk with room (#2559) is said once, and is about memory, not the disk: no
# Xcode cache sweep is started and the disk-full skill is not offered, since deleting files frees
# none of it.
NS_SWAPFULL="$TMPROOT/ns-swapfull"; mkdir -p "$NS_SWAPFULL"
SWEEP_SPY="$TMPROOT/sweep-spy"
printf '#!/bin/sh\necho "$*" >> "%s"\n' "$TMPROOT/sweep-spy-calls" > "$SWEEP_SPY"; chmod +x "$SWEEP_SPY"
full_nudge(){   # full_nudge <epoch>
  payload sess-swapfull | FREE_SPACE_BYTES="$((200 * GB))" FREE_SPACE_NOW="$1" FREE_SPACE_STATE_DIR="$NS_SWAPFULL" \
    FREE_SPACE_PATH=/fixture FREE_SPACE_NUDGE_STATE_DIR="$NSTATE" FREE_SPACE_SWAP_CMD="$SWAP_NEAR_FULL" \
    FREE_SPACE_TOP_CMD="$TOP_BUSY" FREE_SPACE_DERIVED_DATA_SWEEP="$SWEEP_SPY" bash "$NUDGE" 2>&1
}
n_full="$(full_nudge "$T0")"
check "#2559 the nudge says swap is nearly full on a disk with room, holders and all" \
  "$(grep -q 'swap is nearly full' <<< "$n_full" && grep -q 'bzserv (pid 612)' <<< "$n_full" && echo ok || echo "said: $n_full")"
check "#2559 and starts no Xcode cache sweep and offers no disk-full skill" \
  "$([ ! -e "$TMPROOT/sweep-spy-calls" ] && ! grep -q 'disk-full skill' <<< "$n_full" && echo ok || echo "sweep calls: $(cat "$TMPROOT/sweep-spy-calls" 2>/dev/null); said: $n_full")"
n_full_again="$(full_nudge "$((T0 + 60))")"
check "#2559 and is not said again on the next prompt" \
  "$([ -z "$n_full_again" ] && echo ok || echo "said: $n_full_again")"
# Said once each time the state changes, not once per session (#2635, as #2559 asked): swap that
# recovers and then fills again is a new state, so the same session hears it again. The recovery
# itself is a healthy answer, said nowhere, but it must still be remembered.
recover_nudge(){   # recover_nudge <epoch>: the same session, swap back to small on a disk with room
  payload sess-swapfull | FREE_SPACE_BYTES="$((200 * GB))" FREE_SPACE_NOW="$1" FREE_SPACE_STATE_DIR="$NS_SWAPFULL" \
    FREE_SPACE_PATH=/fixture FREE_SPACE_NUDGE_STATE_DIR="$NSTATE" FREE_SPACE_SWAP_CMD="$SWAP_SMALL" \
    FREE_SPACE_TOP_CMD="$TOP_BUSY" FREE_SPACE_DERIVED_DATA_SWEEP="$SWEEP_SPY" bash "$NUDGE" 2>&1
}
n_recovered="$(recover_nudge "$((T0 + 120))")"
check "#2635 swap back to normal says nothing" \
  "$([ -z "$n_recovered" ] && echo ok || echo "said: $n_recovered")"
n_full_refilled="$(full_nudge "$((T0 + 180))")"
check "#2635 and swap filling again in the same session is said again" \
  "$(grep -q 'swap is nearly full' <<< "$n_full_refilled" && echo ok || echo "said: ${n_full_refilled:-nothing}")"
n_full_refilled_again="$(full_nudge "$((T0 + 240))")"
check "#2635 and then not on the next prompt" \
  "$([ -z "$n_full_refilled_again" ] && echo ok || echo "said: $n_full_refilled_again")"

# When the warning speaks it clears Xcode's build caches whose project folder is gone, on its own:
# Dan's decision on claude-config#1369, 2026-10-20. Which folders those are is decided by
# derived-data-sweep.sh, the one copy of the orphan rule, never a second reading here (L370). The
# deletion runs DETACHED, so a slow sweep can neither slow the warning nor be killed with it at the
# hook's 10 second timeout, and what it did reaches the next warning through its record (L13, L98).
dd_folder() {   # dd_folder <root> <name> <workspace>: one build folder, written long ago
  mkdir -p "$1/$2/Build"
  head -c 40000 /dev/zero > "$1/$2/Build/a.o"
  cat > "$1/$2/info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>WorkspacePath</key>
	<string>$3</string>
</dict>
</plist>
PLIST
  find "$1/$2" -exec touch -t 202601011200 {} +
}
# Waits on the condition (a finished record and nothing marked in progress), never a fixed time
# (L290), with lib/hang-wait.sh's ceiling, which only a sweep that never finishes reaches. It was 30
# s, the ceiling that failed 16 of 16 loaded copies of test-derived-data-sweep.sh (#1577, on 2026-10-23; #1620).
sweep_finished() {   # sweep_finished <state dir>
  local _sf_dir="$1"   # read when the condition is evaluated: one built from a value is unreadable to the Slack drafts gate (#2538)
  hang_wait '[ -f "$_sf_dir/last-result" ] && [ ! -e "$_sf_dir/in-progress" ]'
}
run_logs() { find "$1" -name 'run-*.log' 2>/dev/null | wc -l | tr -d ' '; }
dd_nudge() {   # dd_nudge <session> <derived data root> <sweep state> [VAR=value...] -> prints all output
  local sess="$1" root="$2" state="$3"; shift 3
  mkdir -p "$TMPROOT/fs-$sess"
  payload "$sess" | env FREE_SPACE_BYTES="$((7 * GB))" FREE_SPACE_NOW="$T0" FREE_SPACE_STATE_DIR="$TMPROOT/fs-$sess" \
    FREE_SPACE_PATH=/fixture XCODE_DERIVED_DATA_ROOT="$root" DERIVED_DATA_SWEEP_STATE_DIR="$state" \
    FREE_SPACE_NUDGE_STATE_DIR="$NSTATE" FREE_SPACE_DERIVED_DATA_SECONDS="$HANG_S" "$@" bash "$NUDGE" 2>&1
}

DD_ROOT="$TMPROOT/nudge-derived-data"; SW1="$TMPROOT/sweep-1"
mkdir -p "$DD_ROOT/ModuleCache.noindex" "$TMPROOT/live-checkout/App.xcodeproj"
dd_folder "$DD_ROOT" App-orphan "$TMPROOT/removed-worktree/App.xcodeproj"
dd_folder "$DD_ROOT" App-live "$TMPROOT/live-checkout/App.xcodeproj"
dd_folder "$DD_ROOT" App-fresh "$TMPROOT/removed-fresh/App.xcodeproj"
printf 'new' > "$DD_ROOT/App-fresh/Build/b.o"
n_dd="$(dd_nudge sess-dd "$DD_ROOT" "$SW1")"; n_dd_rc=$?
check "a low disk notice says it started clearing the orphaned Xcode build caches" \
  "$(grep -qF 'Started clearing Xcode build caches whose project folder is gone' <<< "$n_dd" && echo ok || echo "said: $n_dd")"
check "and names the switch that turns that off on one Mac" \
  "$(grep -qF 'FREE_SPACE_DERIVED_DATA_AUTO_DELETE=0' <<< "$n_dd" && echo ok || echo "said: $n_dd")"
check "and still does not block the prompt" "$([ "$n_dd_rc" -eq 0 ] && echo ok || echo "exit $n_dd_rc")"
check "the sweep it started finishes and records what it did" \
  "$(sweep_finished "$SW1" && echo ok || echo "no finished record in $SW1")"
check "and it deleted the orphan" "$([ ! -d "$DD_ROOT/App-orphan" ] && echo ok || echo "App-orphan is still there")"
check "and kept the cache whose project is still on disk" "$([ -d "$DD_ROOT/App-live" ] && echo ok || echo "App-live was removed")"
check "and kept the orphan written in the last hour" "$([ -d "$DD_ROOT/App-fresh" ] && echo ok || echo "App-fresh was removed")"
check "and never touched the shared cache" "$([ -d "$DD_ROOT/ModuleCache.noindex" ] && echo ok || echo "ModuleCache.noindex was removed")"
n_dd_next="$(dd_nudge sess-dd-next "$DD_ROOT" "$SW1")"
check "the next warning reports what the last sweep deleted and the df gain" \
  "$(grep -qF 'deleted 1 of 1 orphaned folder(s)' <<< "$n_dd_next" && grep -qF 'df measured' <<< "$n_dd_next" && echo ok || echo "said: $n_dd_next")"
sweep_finished "$SW1" || true

# A slow sweep never slows the warning, and a second warning while it runs starts no second sweep.
# The process list blocks until the suite releases it, so the first sweep is still running, by
# construction, when the second warning arrives.
DD2="$TMPROOT/nudge-derived-data-slow"; SW2="$TMPROOT/sweep-2"; RELEASE2="$TMPROOT/release-2"
dd_folder "$DD2" Slow-orphan "$TMPROOT/removed-slow/App.xcodeproj"
BLOCKING_PS="$TMPROOT/blocking-ps"
cat > "$BLOCKING_PS" <<PS
#!/bin/sh
n=0
while [ ! -e "$RELEASE2" ] && [ "\$n" -lt $((HANG_S * 10)) ]; do sleep 0.1; n=\$((n + 1)); done
echo "  77 /usr/bin/login -f someone"
PS
chmod +x "$BLOCKING_PS"
# Judged by the STATE the warning leaves, never by seconds (L290): the sweep's process list is held
# until the suite releases it, so when the warning returns the sweep it started must still be marked
# in progress with no record, which is untrue only if the warning waited for it. This was "within 5
# s", which a loaded Mac reaches with nothing broken (#1620; 5 s was a setting, not a measurement).
n_slow1="$(dd_nudge sess-slow1 "$DD2" "$SW2" DERIVED_DATA_PS="$BLOCKING_PS")"
slow1_state="$([ -e "$SW2/in-progress" ] && echo in-progress || echo "in-progress absent"), $([ -f "$SW2/last-result" ] && echo "record present" || echo "no record")"
n_slow2="$(dd_nudge sess-slow2 "$DD2" "$SW2" DERIVED_DATA_PS="$BLOCKING_PS")"
: > "$RELEASE2"
check "a warning whose sweep is slow still arrives, without waiting for the sweep" \
  "$(grep -q 'GB free on' <<< "$n_slow1" && [ "$slow1_state" = "in-progress, no record" ] && echo ok || echo "when it returned the sweep it started was $slow1_state though its process list was held, said: $n_slow1")"
check "and says it started the sweep" "$(grep -qF 'Started clearing' <<< "$n_slow1" && echo ok || echo "said: $n_slow1")"
check "a second warning while that sweep runs says one is already running" \
  "$(grep -qF 'already running' <<< "$n_slow2" && ! grep -qF 'Started clearing' <<< "$n_slow2" && echo ok || echo "said: $n_slow2")"
check "the one sweep finishes" "$(sweep_finished "$SW2" && echo ok || echo "no finished record in $SW2")"
check "and only one sweep ran" "$([ "$(run_logs "$SW2")" = 1 ] && echo ok || echo "$(run_logs "$SW2") sweeps ran")"
check "and it deleted the orphan" "$([ ! -d "$DD2/Slow-orphan" ] && echo ok || echo "Slow-orphan is still there")"

# A sweep that fails is reported by the next warning as failing, never as one that freed nothing.
DD3="$TMPROOT/nudge-derived-data-stuck"; SW3="$TMPROOT/sweep-3"
dd_folder "$DD3" Stuck-orphan "$TMPROOT/removed-stuck/App.xcodeproj"
chmod 500 "$DD3/Stuck-orphan/Build"
dd_nudge sess-stuck1 "$DD3" "$SW3" >/dev/null
check "a failing sweep still records" "$(sweep_finished "$SW3" && echo ok || echo "no finished record in $SW3")"
n_stuck="$(dd_nudge sess-stuck2 "$DD3" "$SW3")"
sweep_finished "$SW3" || true
chmod 700 "$DD3/Stuck-orphan/Build"
check "the next warning says the last sweep FAILED and what it could not delete" \
  "$(grep -qF 'FAILED' <<< "$n_stuck" && grep -qF 'could not delete 1 of 1' <<< "$n_stuck" && echo ok || echo "said: $n_stuck")"

# The off switch, for one Mac: nothing is started and nothing deleted, and the warning falls back to
# the count and the commands, saying the automatic delete is off so the switch is never forgotten
# (L523).
DD4="$TMPROOT/nudge-derived-data-off"; SW4="$TMPROOT/sweep-4"
dd_folder "$DD4" Off-orphan "$TMPROOT/removed-off/App.xcodeproj"
n_off="$(dd_nudge sess-off "$DD4" "$SW4" FREE_SPACE_DERIVED_DATA_AUTO_DELETE=0)"
check "with the off switch the warning says automatic deletion is off on this Mac" \
  "$(grep -qF 'is off on this Mac' <<< "$n_off" && echo ok || echo "said: $n_off")"
check "and falls back to the count" \
  "$(grep -qF 'Xcode build caches whose project folder is gone: 1 folder(s)' <<< "$n_off" && echo ok || echo "said: $n_off")"
check "and hands over the command that deletes them" \
  "$(grep -qxF 'bash ~/.claude/hooks/derived-data-sweep.sh --delete' <<< "$n_off" && echo ok || echo "said: $n_off")"
check "and started no sweep" "$([ ! -e "$SW4/in-progress" ] && [ "$(run_logs "$SW4")" = 0 ] && echo ok || echo "a sweep was started in $SW4")"
check "and deleted nothing" "$([ -d "$DD4/Off-orphan" ] && echo ok || echo "Off-orphan was removed")"
# A value that is neither 0 nor 1 keeps the caches (L50): an unreadable switch never deletes.
n_odd="$(dd_nudge sess-odd "$DD4" "$SW4" FREE_SPACE_DERIVED_DATA_AUTO_DELETE=maybe)"
check "a switch that is neither 0 nor 1 is said and treated as off" \
  "$(grep -qF "FREE_SPACE_DERIVED_DATA_AUTO_DELETE is set to 'maybe'" <<< "$n_odd" && [ "$(run_logs "$SW4")" = 0 ] && [ -d "$DD4/Off-orphan" ] && echo ok || echo "said: $n_odd")"
# The whole count is bounded, not only the sizing inside it: reading every folder's info.plist forks
# a reader per folder, so a DerivedData with hundreds of folders could otherwise carry the hook past
# its 10 second timeout (a setting, not a measurement) and lose the free space warning with it.
#
# Judged by STATE, never by seconds (claude-config#1620, L290). These were "returned within 5 s",
# which a loaded Mac reaches with nothing broken. The stand in sweep logs each call (its pid and its
# argument) and then HOLDS until the suite releases it, with a ceiling only a hang reaches, so it can
# end on its own only if nothing stopped it. When the warning returns, every call the bound stopped
# must be GONE (killed, its group with it), which is untrue only if the warning waited for it; and
# which calls were made says whether the bound was one for the whole step or one per call.
SLOW_SWEEP="$TMPROOT/slow-sweep.sh"
cat > "$SLOW_SWEEP" <<SH
#!/usr/bin/env bash
printf '%s %s\n' "\$\$" "\${1:-}" >> "\$SWEEP_CALLS"
n=0; while [ ! -e "\$SWEEP_RELEASE" ] && [ "\$n" -lt $((HANG_S * 10)) ]; do sleep 0.1; n=\$((n + 1)); done
echo "should never be printed"
SH
# One that answers --last at once and holds only on --start.
STALL_START="$TMPROOT/stall-start-sweep.sh"
cat > "$STALL_START" <<SH
#!/usr/bin/env bash
printf '%s %s\n' "\$\$" "\${1:-}" >> "\$SWEEP_CALLS"
if [ "\${1:-}" = --start ]; then
  n=0; while [ ! -e "\$SWEEP_RELEASE" ] && [ "\$n" -lt $((HANG_S * 10)) ]; do sleep 0.1; n=\$((n + 1)); done
fi
echo "should never be printed"
SH
calls_of(){ awk '{ print $2 }' "$1" 2>/dev/null | tr '\n' ' ' | sed 's/ $//'; }
# The calls still RUNNING (a stopped one not yet reaped runs nothing), or nothing.
calls_running(){
  local p r=""
  for p in $(awk '{ print $1 }' "$1" 2>/dev/null); do
    kill -0 "$p" 2>/dev/null || continue
    case "$(ps -o stat= -p "$p" 2>/dev/null)" in *Z*|'') ;; *) r="$r $p" ;; esac
  done
  printf '%s' "${r# }"
}
bound_nudge(){   # bound_nudge <session> <sweep> <seconds> [VAR=value...] -> prints all output
  local sess="$1" sw="$2" secs="$3"; shift 3
  mkdir -p "$TMPROOT/ns-$sess"
  payload "$sess" | env FREE_SPACE_BYTES="$((7 * GB))" FREE_SPACE_NOW="$T0" FREE_SPACE_STATE_DIR="$TMPROOT/ns-$sess" \
    FREE_SPACE_PATH=/fixture FREE_SPACE_DERIVED_DATA_SWEEP="$sw" FREE_SPACE_DERIVED_DATA_SECONDS="$secs" \
    FREE_SPACE_NUDGE_STATE_DIR="$NSTATE" SWEEP_CALLS="$TMPROOT/calls-$sess" SWEEP_RELEASE="$TMPROOT/release-$sess" "$@" bash "$NUDGE" 2>&1
}
n_slow="$(bound_nudge sess-slow "$SLOW_SWEEP" 1 FREE_SPACE_DERIVED_DATA_AUTO_DELETE=0)"
left_running="$(calls_running "$TMPROOT/calls-sess-slow")"; : > "$TMPROOT/release-sess-slow"
check "a count that runs past its bound is stopped, and the warning still arrives" \
  "$(grep -q 'GB free on' <<< "$n_slow" && [ "$(calls_of "$TMPROOT/calls-sess-slow")" = --summary ] && [ -z "$left_running" ] && echo ok || echo "calls: $(calls_of "$TMPROOT/calls-sess-slow"), still running when it returned: '${left_running}', said: $n_slow")"
check "and the notice says the count did not finish rather than saying nothing" \
  "$(grep -qF 'did not finish within 1s' <<< "$n_slow" && ! grep -qF 'should never be printed' <<< "$n_slow" && echo ok || echo "said: $n_slow")"
# The same bound holds the steps that report the last sweep and start the next one, which normally
# answer at once: a sweep script that hangs there must not carry the hook past its timeout either.
n_slow_auto="$(bound_nudge sess-slow-auto "$SLOW_SWEEP" 1)"
left_running="$(calls_running "$TMPROOT/calls-sess-slow-auto")"; : > "$TMPROOT/release-sess-slow-auto"
check "a sweep script that hangs when asked to start is stopped, and the warning still arrives" \
  "$(grep -q 'GB free on' <<< "$n_slow_auto" && [ -z "$left_running" ] && ! grep -qF 'should never be printed' <<< "$n_slow_auto" && echo ok || echo "still running when it returned: '${left_running}', said: $n_slow_auto")"
check "and the notice says reading the last sweep did not answer rather than saying nothing" \
  "$(grep -qF 'did not answer within 1s' <<< "$n_slow_auto" && ! grep -qF 'Started clearing' <<< "$n_slow_auto" && echo ok || echo "said: $n_slow_auto")"
# A sweep script that answers --last at once but hangs on --start reaches the start's own bound.
n_stall="$(bound_nudge sess-stall "$STALL_START" 2)"
left_running="$(calls_running "$TMPROOT/calls-sess-stall")"; : > "$TMPROOT/release-sess-stall"
check "a start that hangs is stopped at the bound, and the notice says whether it started is not known" \
  "$([ "$(calls_of "$TMPROOT/calls-sess-stall")" = "--last --start" ] && [ -z "$left_running" ] && grep -qF 'Starting the automatic sweep of Xcode build caches did not answer within' <<< "$n_stall" && ! grep -qF 'Started clearing' <<< "$n_stall" && echo ok || echo "calls: $(calls_of "$TMPROOT/calls-sess-stall"), still running when it returned: '${left_running}', said: $n_stall")"
# The bound is for the whole Xcode step, not for each call in it: reading the last result and
# starting the next sweep are two calls, and two full bounds back to back (12 seconds at the default
# of 6) would carry the hook past its 10 second timeout (settings, not measurements). With a 3 second
# bound and a --last that hangs, the step must end inside one bound: --last spends all of it, so
# --start is never called. One bound per call would call it.
n_slow_sum="$(bound_nudge sess-slow-sum "$SLOW_SWEEP" 3)"
left_running="$(calls_running "$TMPROOT/calls-sess-slow-sum")"; : > "$TMPROOT/release-sess-slow-sum"
check "the bound covers the whole Xcode step, so two hanging calls cannot add up past it" \
  "$([ "$(calls_of "$TMPROOT/calls-sess-slow-sum")" = --last ] && [ -z "$left_running" ] && grep -q 'GB free on' <<< "$n_slow_sum" && echo ok || echo "calls: $(calls_of "$TMPROOT/calls-sess-slow-sum"), still running when it returned: '${left_running}', said: $n_slow_sum")"
check "and a sweep it had no time left to start is said, never claimed" \
  "$(grep -qF 'no time was left to start' <<< "$n_slow_sum" && ! grep -qF 'Started clearing' <<< "$n_slow_sum" && echo ok || echo "said: $n_slow_sum")"
# Zero turns the count off. Handed to perl's alarm it would mean no bound at all, the opposite of
# what a zero reads as. Off means the sweep is never called.
n_zero="$(bound_nudge sess-zero "$SLOW_SWEEP" 0)"
: > "$TMPROOT/release-sess-zero"
check "a bound of 0 turns the count off rather than leaving it unbounded" \
  "$(grep -q 'GB free on' <<< "$n_zero" && [ -z "$(calls_of "$TMPROOT/calls-sess-zero")" ] && ! grep -qF 'should never be printed' <<< "$n_zero" && echo ok || echo "calls: $(calls_of "$TMPROOT/calls-sess-zero"), said: $n_zero")"
NS_DD="$TMPROOT/ns-dd"; mkdir -p "$NS_DD"
n_dd_fine="$(payload sess-dd-fine | FREE_SPACE_BYTES="$((200 * GB))" FREE_SPACE_NOW="$T0" FREE_SPACE_STATE_DIR="$NS_DD" \
  FREE_SPACE_PATH=/fixture XCODE_DERIVED_DATA_ROOT="$DD_ROOT" FREE_SPACE_NUDGE_STATE_DIR="$NSTATE" bash "$NUDGE" 2>&1)"
check "a disk with room says nothing about Xcode caches either" \
  "$([ -z "$n_dd_fine" ] && echo ok || echo "said: $n_dd_fine")"

# A check that could not run must reach the person too, or the one state where the warning matters
# most is the one that says nothing (L98).
NS3="$TMPROOT/ns3"; mkdir -p "$NS3"
n_blind="$(payload sess-blind | FREE_SPACE_BYTES=nonsense FREE_SPACE_NOW="$T0" \
  FREE_SPACE_STATE_DIR="$NS3" FREE_SPACE_PATH=/fixture FREE_SPACE_NUDGE_STATE_DIR="$NSTATE" \
  bash "$NUDGE" 2>&1)"; n_blind_rc=$?
check "a check that could not measure is reported rather than passed over" \
  "$(grep -qi 'could not' <<< "$n_blind" && echo ok || echo "said: $n_blind")"
check "and still does not block the prompt" "$([ "$n_blind_rc" -eq 0 ] && echo ok || echo "exit $n_blind_rc")"

NSTATE_T="$TMPROOT/nudge-tool-state"; mkdir -p "$NSTATE_T"
tool_payload(){
  if [ -n "${2:-}" ]; then
    printf '{"session_id": "%s", "agent_id": "%s", "hook_event_name": "%s", "tool_name": "Bash", "tool_input": {"command": "ls"}}' "$1" "$2" "${TOOL_EVENT:-PostToolUse}"
  else
    printf '{"session_id": "%s", "hook_event_name": "%s", "tool_name": "Bash", "tool_input": {"command": "ls"}}' "$1" "${TOOL_EVENT:-PostToolUse}"
  fi
}
tool_nudge(){
  tool_payload "$4" "${5:-}" | FREE_SPACE_BYTES="$1" FREE_SPACE_NOW="$2" FREE_SPACE_STATE_DIR="$3" \
    FREE_SPACE_PATH=/fixture FREE_SPACE_NUDGE_STATE_DIR="$NSTATE_T" bash "$TOOL_NUDGE" 2>&1
}
tool_context(){
  printf '%s' "$1" | python3 -c '
import json, sys
raw = sys.stdin.read()
try:
    d = json.loads(raw)
    h = d["hookSpecificOutput"]
    assert h["hookEventName"] == sys.argv[1]
    print(h["additionalContext"])
except Exception as e:
    print("NOT A %s ANSWER (%s): %r" % (sys.argv[1], type(e).__name__, raw[:300]))' "${TOOL_EVENT:-PostToolUse}"
}
NT1="$TMPROOT/nt1"; mkdir -p "$NT1"
t_fine="$(tool_nudge "$((200 * GB))" "$((T0 - 1000))" "$NT1" sess-tool a1)"; t_fine_rc=$?
check "a tool call on a healthy disk is told nothing" "$([ -z "$t_fine" ] && echo ok || echo "said: $t_fine")"
check "and the tool call is never blocked" "$([ "$t_fine_rc" -eq 0 ] && echo ok || echo "exit $t_fine_rc")"
NT2="$TMPROOT/nt2"; mkdir -p "$NT2"
t_low="$(tool_nudge "$((7 * GB))" "$T0" "$NT2" sess-tool a1)"; t_low_rc=$?
t_ctx="$(tool_context "$t_low")"
check "an agent's tool call on a low disk is told, as context the agent reads" \
  "$(grep -q '^claude-sync: .*GB free on' <<< "$t_ctx" && echo ok || echo "said: $t_low")"
check "and the agent is told to make no new copy and hand back if it needs more room" \
  "$(grep -q 'no new copy' <<< "$t_ctx" && grep -q 'hand back' <<< "$t_ctx" && echo ok || echo "said: $t_ctx")"
check "and that tool call is not blocked" "$([ "$t_low_rc" -eq 0 ] && echo ok || echo "exit $t_low_rc")"
t_again="$(tool_nudge "$((7 * GB))" "$((T0 + 90))" "$NT2" sess-tool a1)"
check "the same agent is not told the same answer again" "$([ -z "$t_again" ] && echo ok || echo "said: $t_again")"
t_other="$(tool_nudge "$((7 * GB))" "$((T0 + 95))" "$NT2" sess-tool a2)"
check "but a second agent of the same session is told" \
  "$(grep -q 'GB free on' <<< "$(tool_context "$t_other")" && echo ok || echo "said: $t_other")"
t_main="$(tool_nudge "$((7 * GB))" "$((T0 + 100))" "$NT2" sess-tool)"
t_main_ctx="$(tool_context "$t_main")"
check "and so is the session itself on its own next tool call" \
  "$(grep -q 'GB free on' <<< "$t_main_ctx" && echo ok || echo "said: $t_main")"
check "which is told to remove only the folders a report's Scratchpad line lists as finished" \
  "$(grep -q 'remove only the folders .*Scratchpad: line .*lists as finished' <<< "$t_main_ctx" && echo ok || echo "said: $t_main_ctx")"
check "and to ask Dan about any other folder there" \
  "$(grep -q 'ask Dan' <<< "$t_main_ctx" && echo ok || echo "said: $t_main_ctx")"
check "and is never told a round that handed back is finished" \
  "$(grep -q 'handed back' <<< "$t_main_ctx" && echo "said: $t_main_ctx" || echo ok)"
NSTATE_TP="$TMPROOT/nudge-tool-prompt-state"; mkdir -p "$NSTATE_TP"
TP_SPY="$TMPROOT/tp-sweep-spy"; TP_CALLS="$TMPROOT/tp-sweep-calls"
printf '#!/bin/sh\necho "$*" >> "%s"\n' "$TP_CALLS" > "$TP_SPY"; chmod +x "$TP_SPY"
tp_run(){
  local hook="$NUDGE"; [ "$1" = tool ] && hook="$TOOL_NUDGE"
  { if [ "$1" = tool ]; then tool_payload "$5"; else payload "$5"; fi; } \
    | FREE_SPACE_BYTES="$2" FREE_SPACE_NOW="$3" FREE_SPACE_STATE_DIR="$4" FREE_SPACE_PATH=/fixture \
      FREE_SPACE_NUDGE_STATE_DIR="${TP_STATE:-$NSTATE_TP}" FREE_SPACE_DERIVED_DATA_SWEEP="$TP_SPY" bash "$hook" 2>&1
}
NT5="$TMPROOT/nt5"; mkdir -p "$NT5"
tp_tool="$(tp_run tool "$((7 * GB))" "$T0" "$NT5" sess-tp)"
tp_calls_tool="$(cat "$TP_CALLS" 2>/dev/null)"
tp_prompt="$(tp_run prompt "$((7 * GB))" "$((T0 + 5))" "$NT5" sess-tp)"
check "a warning first said on the session's own tool call is said again on its next prompt" \
  "$(grep -q 'GB free on' <<< "$(tool_context "$tp_tool")" && grep -q '^claude-sync: .*GB free on' <<< "$tp_prompt" && echo ok || echo "tool call said: $tp_tool; prompt said: $tp_prompt")"
check "and that prompt starts the Xcode sweep, which the tool call did not" \
  "$([ -z "$tp_calls_tool" ] && [ "$(tr '\n' ' ' < "$TP_CALLS" 2>/dev/null)" = "--last --start " ] && echo ok || echo "sweep calls after the tool call: '$tp_calls_tool', after the prompt: '$(tr '\n' ' ' < "$TP_CALLS" 2>/dev/null)'")"
check "and names the disk-full skill" \
  "$(grep -q 'disk-full skill' <<< "$tp_prompt" && echo ok || echo "said: $tp_prompt")"
tp_prompt_again="$(tp_run prompt "$((7 * GB))" "$((T0 + 10))" "$NT5" sess-tp)"
check "the prompt after that is not told the same answer again" \
  "$([ -z "$tp_prompt_again" ] && echo ok || echo "said: $tp_prompt_again")"
tp_tool_again="$(tp_run tool "$((7 * GB))" "$((T0 + 90))" "$NT5" sess-tp)"
check "nor is the session's next tool call" "$([ -z "$tp_tool_again" ] && echo ok || echo "said: $tp_tool_again")"
NT6="$TMPROOT/nt6"; mkdir -p "$NT6"
tp_run prompt "$((7 * GB))" "$((T0 + 200))" "$NT6" sess-tp2 >/dev/null
tp_after_prompt="$(tp_run tool "$((7 * GB))" "$((T0 + 290))" "$NT6" sess-tp2)"
check "a tool call is quiet about an answer the session's prompt already said" \
  "$([ -z "$tp_after_prompt" ] && echo ok || echo "said: $tp_after_prompt")"
tp_run tool "$((200 * GB))" "$((T0 + 400))" "$NT6" sess-tp2 >/dev/null
tp_back_prompt="$(tp_run prompt "$((7 * GB))" "$((T0 + 500))" "$NT6" sess-tp2)"
tp_run prompt "$((200 * GB))" "$((T0 + 600))" "$NT5" sess-tp >/dev/null
tp_back_tool="$(tp_run tool "$((7 * GB))" "$((T0 + 700))" "$NT5" sess-tp)"
check "a recovery seen on a tool call lets the next prompt say the warning again" \
  "$(grep -q 'GB free on' <<< "$tp_back_prompt" && echo ok || echo "said: $tp_back_prompt")"
check "and a recovery seen on a prompt lets the next tool call say it again" \
  "$(grep -q 'GB free on' <<< "$(tool_context "$tp_back_tool")" && echo ok || echo "said: $tp_back_tool")"
NSTATE_TC="$TMPROOT/nudge-tool-cache-state"; mkdir -p "$NSTATE_TC"
NT7="$TMPROOT/nt7"; mkdir -p "$NT7"
TP_STATE="$NSTATE_TC" tp_run tool "$((200 * GB))" "$T0" "$NT7" sess-tc >/dev/null
tc_prompt="$(TP_STATE="$NSTATE_TC" tp_run prompt "$((7 * GB))" "$((T0 + 10))" "$NT7" sess-tc)"
tc_tool="$(TP_STATE="$NSTATE_TC" tp_run tool "$((7 * GB))" "$((T0 + 20))" "$NT7" sess-tc)"
tc_prompt_again="$(TP_STATE="$NSTATE_TC" tp_run prompt "$((7 * GB))" "$((T0 + 30))" "$NT7" sess-tc)"
check "a prompt that finds the disk low says so whatever a tool call read before it" \
  "$(grep -q '^claude-sync: .*GB free on' <<< "$tc_prompt" && echo ok || echo "said: $tc_prompt")"
check "a tool call just after it is quiet, the prompt having said that answer" \
  "$([ -z "$tc_tool" ] && echo ok || echo "said: $tc_tool")"
check "and does not clear what the prompt said from an older healthy reading, so the next prompt is quiet too" \
  "$([ -z "$tc_prompt_again" ] && echo ok || echo "said: $tc_prompt_again")"
NSTATE_TC2="$TMPROOT/nudge-tool-cache-state-2"; mkdir -p "$NSTATE_TC2"
NT8="$TMPROOT/nt8"; mkdir -p "$NT8"
tc2_low="$(TP_STATE="$NSTATE_TC2" tp_run tool "$((7 * GB))" "$T0" "$NT8" sess-tc2)"
TP_STATE="$NSTATE_TC2" tp_run prompt "$((200 * GB))" "$((T0 + 10))" "$NT8" sess-tc2 >/dev/null
tc2_tool="$(TP_STATE="$NSTATE_TC2" tp_run tool "$((200 * GB))" "$((T0 + 20))" "$NT8" sess-tc2)"
check "a tool call that finds the disk low says so" \
  "$(grep -q 'GB free on' <<< "$(tool_context "$tc2_low")" && echo ok || echo "said: $tc2_low")"
check "and a tool call after a prompt saw the disk recover does not say the older low reading again" \
  "$([ -z "$tc2_tool" ] && echo ok || echo "said: $tc2_tool")"
NT3="$TMPROOT/nt3"; mkdir -p "$NT3"
tool_nudge "$((200 * GB))" "$T0" "$NT3" sess-reuse a1 >/dev/null
t_reuse="$(tool_nudge "$((7 * GB))" "$((T0 + 30))" "$NT3" sess-reuse a1)"
check "within a minute of the last check a tool call uses its answer again" \
  "$([ -z "$t_reuse" ] && echo ok || echo "said: $t_reuse")"
t_fresh="$(tool_nudge "$((7 * GB))" "$((T0 + 61))" "$NT3" sess-reuse a1)"
check "and after a minute the check runs again and the low disk is said" \
  "$(grep -q 'GB free on' <<< "$(tool_context "$t_fresh")" && echo ok || echo "said: $t_fresh")"
NT9="$TMPROOT/nt9"; mkdir -p "$NT9"
t_failed="$(TOOL_EVENT=PostToolUseFailure tool_nudge "$((7 * GB))" "$((T0 + 2000))" "$NT9" sess-failed a1)"
check "an agent's command that failed is told of the low disk too, in the failure event's own answer" \
  "$(grep -q '^claude-sync: .*GB free on' <<< "$(TOOL_EVENT=PostToolUseFailure tool_context "$t_failed")" && echo ok || echo "said: $t_failed")"
check "and only once, a command that then succeeds being told the same answer already" \
  "$([ -z "$(tool_nudge "$((7 * GB))" "$((T0 + 2005))" "$NT9" sess-failed a1)" ] && echo ok || echo "said it again")"
NSTATE_MV="$TMPROOT/nudge-tool-mv-state"; mkdir -p "$NSTATE_MV" "$TMPROOT/no-mv"
printf '#!/bin/sh\nexit 1\n' > "$TMPROOT/no-mv/mv"; chmod +x "$TMPROOT/no-mv/mv"
NSTATE_T="$NSTATE_MV" PATH="$TMPROOT/no-mv:$PATH" tool_nudge "$((200 * GB))" "$T0" "$NT9" sess-mv a1 >/dev/null
check "a reading that could not be kept leaves no file behind for every call of a full disk" \
  "$([ -z "$(ls -A "$NSTATE_MV")" ] && echo ok || echo "left: $(ls -A "$NSTATE_MV")")"
NSTATE_EP="$TMPROOT/nudge-episode-state"; mkdir -p "$NSTATE_EP"
hearer_payload(){
  if [ "$2" = prompt ]; then payload "$1"; elif [ "$2" = tool ]; then tool_payload "$1"; else tool_payload "$1" "$2"; fi
}
hears(){
  local hook="$TOOL_NUDGE" who="$2" said
  [ "$who" = prompt ] && hook="$NUDGE"
  EP_N="$(( $(cat "$TMPROOT/ep-n" 2>/dev/null || echo 0) + 1 ))"; printf '%s' "$EP_N" > "$TMPROOT/ep-n"
  mkdir -p "$TMPROOT/ep/$EP_N"
  said="$(hearer_payload "$1" "$who" | FREE_SPACE_BYTES="$3" FREE_SPACE_NOW="$((T0 + EP_N * 100))" FREE_SPACE_STATE_DIR="$TMPROOT/ep/$EP_N" FREE_SPACE_PATH=/fixture \
      FREE_SPACE_NUDGE_STATE_DIR="$NSTATE_EP" FREE_SPACE_DERIVED_DATA_SWEEP="$TP_SPY" FREE_SPACE_SWAP_CMD="${EP_SWAP:-$SWAP_SMALL}" \
      bash "$hook" 2>&1)"
  grep -q ' free on\|[Ss]wap' <<< "$said" && echo told || echo "quiet$said"
}
LOW=$((7 * GB)); ROOM=$((200 * GB))
for sees in prompt tool a1; do
  for who in prompt tool a1 a2; do hears "sess-ep-$sees" "$who" "$LOW" >/dev/null; done
  hears "sess-ep-$sees" "$sees" "$ROOM" >/dev/null
  for who in a2 a1 tool prompt; do
    check "a recovery seen by $sees lets a second fall be told to $who" \
      "$([ "$(hears "sess-ep-$sees" "$who" "$LOW")" = told ] && echo ok || echo quiet)"
  done
done
for who in prompt tool a1; do
  hover=""
  for bytes in 10300000000 9700000000 10300000000 9700000000 10300000000 4000000000 9700000000; do
    hover="$hover $(hears "sess-hover-$who" "$who" "$bytes")"
  done
  check "a figure that hovers on a 5 GB line is told to $who once on each side, then only when it falls lower" \
    "$([ "$hover" = " told told quiet quiet quiet told quiet" ] && echo ok || echo "$hover")"
done
GIB=$((1024 * 1024 * 1024))
UNDER=$((19 * GIB)); OVER=$((21 * GIB)); CLEAR=$((25 * GIB))
ep_later(){ printf '%s' "$(( $(cat "$TMPROOT/ep-n") + $1 / 100 ))" > "$TMPROOT/ep-n"; }
for who in prompt tool a1; do
  cross="$(hears "sess-cross-$who" "$who" "$UNDER")"
  for bytes in "$OVER" "$UNDER" "$OVER" "$UNDER"; do
    cross="$cross $(hears "sess-cross-$who" "$who" "$bytes")"
  done
  check "a disk moving back and forth across the floor is told to $who once" \
    "$([ "$cross" = "told quiet quiet quiet quiet" ] && echo ok || echo "$cross")"
  hears "sess-cross-$who" "$who" "$CLEAR" >/dev/null
  check "and again to $who once it has risen 5 GB above the floor and fallen back" \
    "$([ "$(hears "sess-cross-$who" "$who" "$UNDER")" = told ] && echo ok || echo quiet)"
  hears "sess-cross-$who" "$who" "$OVER" >/dev/null
  ep_later 1700
  hears "sess-cross-$who" "$who" "$OVER" >/dev/null
  check "and again to $who once it has stayed above the floor for 30 minutes and fallen back" \
    "$([ "$(hears "sess-cross-$who" "$who" "$UNDER")" = told ] && echo ok || echo quiet)"
done
hears sess-idle tool "$UNDER" >/dev/null
hears sess-idle tool "$OVER" >/dev/null
ep_later 7200
check "a session that ran nothing while the disk stayed healthy is told when it fills again" \
  "$([ "$(hears sess-idle tool "$UNDER")" = told ] && echo ok || echo quiet)"
hears sess-idle tool "$OVER" >/dev/null
hears sess-idle tool "$UNDER" >/dev/null
ep_later 1700
hears sess-idle tool "$OVER" >/dev/null
check "a low reading starts the 30 minutes again" \
  "$([ "$(hears sess-idle tool "$UNDER")" = quiet ] && echo ok || echo told)"
hears sess-else tool "$UNDER" >/dev/null
hears sess-idle tool "$CLEAR" >/dev/null
check "a recovery one session saw lets the next fall be told to another" \
  "$([ "$(hears sess-else tool "$UNDER")" = told ] && echo ok || echo quiet)"
printf 'not a time' > "$NSTATE_EP/healthy-since"
hears sess-else tool "$OVER" >/dev/null
check "a record of when the disk became healthy that cannot be read starts again and clears nothing" \
  "$([ "$(hears sess-else tool "$UNDER")" = quiet ] && echo ok || echo told)"
swap_fall="$(hears sess-swapfall a1 "$LOW") $(EP_SWAP="$SWAP_NEAR_FULL" hears sess-swapfall a1 "$ROOM") $(EP_SWAP="$SWAP_NEAR_FULL" hears sess-swapfall a1 "$ROOM") $(hears sess-swapfall a1 "$LOW")"
check "a disk with room again whose swap is nearly full is a recovery of the disk, so a second fall is told" \
  "$([ "$swap_fall" = "told told quiet told" ] && echo ok || echo "$swap_fall")"
printf '5 4' > "$NSTATE_EP/sess_band5-agent-a1"
band5="$(EP_SWAP="$SWAP_NEAR_FULL" hears sess-band5 a1 "$ROOM")"
check "a fall told with 25 to 30 GB free, band 5, is never read as the swap warning, answer 5, already said" \
  "$([ "$band5" = told ] && echo ok || echo "$band5")"
swap_hears(){ EP_SWAP="$SWAP_NEAR_FULL" hears "$@"; }
for who in prompt tool a1; do
  swap_again="$(swap_hears "sess-swapagain-$who" "$who" "$OVER") $(hears "sess-swapagain-$who" "$who" "$OVER") $(swap_hears "sess-swapagain-$who" "$who" "$OVER")"
  check "swap that filled, recovered and filled again is told to $who each time, with the disk less than 5 GB above the floor" \
    "$([ "$swap_again" = "told quiet told" ] && echo ok || echo "$swap_again")"
done
swap_hears sess-swapelse a1 "$OVER" >/dev/null
hears sess-swapagain-tool tool "$OVER" >/dev/null
check "a swap recovery one session saw lets the next filling be told to another" \
  "$([ "$(swap_hears sess-swapelse a1 "$OVER")" = told ] && echo ok || echo quiet)"
swap_disk="$(hears sess-swapdisk a1 "$UNDER") $(swap_hears sess-swapdisk a1 "$OVER") $(hears sess-swapdisk a1 "$OVER") $(hears sess-swapdisk a1 "$UNDER") $(swap_hears sess-swapdisk a1 "$OVER")"
check "and that recovery clears the swap warning alone: a disk still near the floor is not told again" \
  "$([ "$swap_disk" = "told told quiet quiet told" ] && echo ok || echo "$swap_disk")"
NT4="$TMPROOT/nt4"; mkdir -p "$NT4"
t_blind="$(tool_payload sess-tblind a1 | FREE_SPACE_BYTES=nonsense FREE_SPACE_NOW="$T0" FREE_SPACE_STATE_DIR="$NT4" \
  FREE_SPACE_PATH=/fixture FREE_SPACE_NUDGE_STATE_DIR="$NSTATE_T" bash "$TOOL_NUDGE" 2>&1)"
check "a check that could not measure is said on a tool call too" \
  "$(grep -qi 'could not' <<< "$(tool_context "$t_blind")" && echo ok || echo "said: $t_blind")"

mkdir -p "$TMPROOT/lone-hooks"
cp "$NUDGE" "$TOOL_NUDGE" "$CHECK" "$TMPROOT/lone-hooks/"
lone_tool="$(tool_payload sess-lone a1 | bash "$TMPROOT/lone-hooks/free-space-tool-nudge.sh" 2>/dev/null)"
check "without its library the tool call warning says it did not run" \
  "$(python3 -c 'import json, sys; sys.exit("LOW DISK WARNING DID NOT RUN" not in json.loads(sys.argv[1])["systemMessage"])' "$lone_tool" 2>/dev/null && echo ok || echo "said: $lone_tool")"
lone_prompt="$(payload sess-lone | bash "$TMPROOT/lone-hooks/free-space-nudge.sh" 2>/dev/null)"
check "and so does the prompt's" \
  "$(python3 -c 'import json, sys; sys.exit("LOW DISK WARNING DID NOT RUN" not in json.loads(sys.argv[1])["systemMessage"])' "$lone_prompt" 2>/dev/null && echo ok || echo "said: $lone_prompt")"
mkdir -p "$TMPROOT/lone-hooks/lib"
python3 "$DIR/lib/install-hook-libs.py" "$DIR/lib" "$TMPROOT/lone-hooks/lib" free-space-answer.sh >/dev/null
lone_with="$(tool_payload sess-lone-with a1 | FREE_SPACE_BYTES=nonsense FREE_SPACE_STATE_DIR="$TMPROOT/lone-state" \
  FREE_SPACE_NUDGE_STATE_DIR="$TMPROOT/lone-state" bash "$TMPROOT/lone-hooks/free-space-tool-nudge.sh" 2>/dev/null)"
check "with it, the same copy runs the check and says its answer" \
  "$([ -n "$lone_with" ] && ! grep -q 'DID NOT RUN' <<< "$lone_with" && grep -q 'could not' <<< "$lone_with" && echo ok || echo "said: $lone_with")"

# ================== Claude Code's share of the disk (claude-config#3235) ==================
# When the warning speaks it asks claude-share.sh --warn, which says the last figure and starts the
# next measure in the background. The stub records what it was asked and answers as the real one
# would; a stub that hangs until released stands in for one that does not answer.
SHARE_STUB="$TMPROOT/share-stub"
cat > "$SHARE_STUB" <<'EOF'
#!/bin/bash
printf '%s\n' "$*" >> "$SHARE_CALLS"
[ -n "${SHARE_HANG:-}" ] && until [ -e "$SHARE_HANG" ]; do sleep 0.05; done
echo "Claude Code's own files took 20.5 GB, 25% of the 81.9 GB in use, when measured 2 hour(s) ago."
EOF
chmod +x "$SHARE_STUB"
share_nudge(){   # share_nudge <session> <free bytes> [VAR=value...] -> prints all output
  local sess="$1" free="$2"; shift 2
  mkdir -p "$TMPROOT/ns-$sess"
  payload "$sess" | env FREE_SPACE_BYTES="$free" FREE_SPACE_NOW="$T0" FREE_SPACE_STATE_DIR="$TMPROOT/ns-$sess" \
    FREE_SPACE_PATH=/fixture FREE_SPACE_NUDGE_STATE_DIR="$NSTATE" FREE_SPACE_CLAUDE_SHARE="$SHARE_STUB" \
    SHARE_CALLS="$TMPROOT/share-calls-$sess" "$@" bash "$NUDGE" 2>&1
}
n_share="$(share_nudge sess-share "$((7 * GB))")"
check "a low disk warning says Claude Code's share, from claude-share.sh" \
  "$(grep -qF "Claude Code's own files took 20.5 GB" <<< "$n_share" && echo ok || echo "said: $n_share")"
check "asking it for the warning's words, which also starts the next measure" \
  "$([ "$(cat "$TMPROOT/share-calls-sess-share" 2>/dev/null)" = --warn ] && echo ok || echo "calls: $(cat "$TMPROOT/share-calls-sess-share" 2>/dev/null)")"
n_share_ok="$(share_nudge sess-share-ok "$((200 * GB))")"
check "a disk with room starts no measure and says nothing about it" \
  "$([ -z "$n_share_ok" ] && [ ! -e "$TMPROOT/share-calls-sess-share-ok" ] && echo ok || echo "said: $n_share_ok")"
n_share_hang="$(share_nudge sess-share-hang "$((7 * GB))" SHARE_HANG="$TMPROOT/share-release" FREE_SPACE_CLAUDE_SHARE_SECONDS=1)"
: > "$TMPROOT/share-release"
check "a claude-share.sh that does not answer is stopped at its bound, and the warning still arrives" \
  "$(grep -q 'GB free on' <<< "$n_share_hang" && echo ok || echo "said: $n_share_hang")"
check "and says Claude Code's share is not known here, rather than saying nothing" \
  "$(grep -qF "did not answer within 1s, so Claude Code's share of the disk is not known here" <<< "$n_share_hang" && echo ok || echo "said: $n_share_hang")"
n_share_none="$(share_nudge sess-share-none "$((7 * GB))" FREE_SPACE_CLAUDE_SHARE="$TMPROOT/no-claude-share-here")"
check "without claude-share.sh the warning still arrives, naming no figure" \
  "$(grep -q 'GB free on' <<< "$n_share_none" && ! grep -qF "Claude Code's own files" <<< "$n_share_none" && echo ok || echo "said: $n_share_none")"

# The hook is wired, not merely written: built is not wired (L3).
#
# WHERE the hooks block lives depends on which copy of the tree this is running from. In the repo
# it is payload/settings.hooks.json. Installed under ~/.claude it is the hooks section of
# settings.json, which is the file Claude Code actually reads and the only copy that makes the hook
# fire. The first version of this named the repo's spelling alone, so it passed in the checkout and
# failed on the machine the config was installed on, which is the side where wired actually means
# something. Caught by the hook suite claude-sync runs after a pull.
. "$DIR/lib/settings-file.sh"
SETTINGS="$(hook_settings_file "$DIR/..")"
# Neither being there is NOT a pass. A check with no file to read would otherwise answer exactly as
# one that found the hook properly wired (L98).
check "there is a settings file holding the hooks block to read" \
  "$([ -n "$SETTINGS" ] && echo ok || echo "neither settings.hooks.json nor settings.json beside $DIR")"
check "the nudge is named in the hooks block that is actually loaded" \
  "$([ -n "$SETTINGS" ] && grep -q 'free-space-nudge.sh' "$SETTINGS" 2>/dev/null && echo ok || echo "not in ${SETTINGS:-<no settings file>}")"
for event in PostToolUse PostToolUseFailure; do
  check "and it runs after every Bash call too, on $event (claude-config#4056)" \
    "$([ -n "$SETTINGS" ] && python3 -c '
import json, sys
s = json.load(open(sys.argv[1]))
s = s.get("hooks", s)
for g in s.get(sys.argv[2], []):
    if "Bash" in (g.get("matcher") or "").split("|"):
        for h in g.get("hooks", []):
            if h.get("command", "").endswith("/hooks/free-space-tool-nudge.sh") and h.get("timeout"):
                sys.exit(0)
sys.exit(1)' "$SETTINGS" "$event" && echo ok || echo "no $event Bash entry for free-space-tool-nudge.sh with a timeout in ${SETTINGS:-<no settings file>}")"
done

# The skill the notice points at has to exist, or the remedy names nothing (L111).
SKILL="$DIR/../skills/disk-full/SKILL.md"
check "the disk-full skill the notice names is actually there" \
  "$([ -f "$SKILL" ] && echo ok || echo "no skill at $SKILL")"
check "and it holds the triage sequence rather than a heading and a promise" \
  "$(grep -q 'df -h' "$SKILL" 2>/dev/null && grep -q 'du -x' "$SKILL" 2>/dev/null && echo ok || echo "no measured sequence in $SKILL")"
check "and it names the macOS symbol cache with the command that sizes it" \
  "$(grep -qF 'sudo du -sh /System/Library/Caches/com.apple.coresymbolicationd' "$SKILL" 2>/dev/null && echo ok || echo "no symbol cache step in $SKILL")"
# The one deleting command must be the same in both places, so the skill cannot drift from what
# the warning hands Dan (L41). Read from the warning's own output rather than typed again here.
sym_clear="$(grep -F 'sudo find ' <<< "$sym_low")"
check "and its clearing command is the very one the warning prints" \
  "$([ -n "$sym_clear" ] && grep -qxF "$sym_clear" "$SKILL" 2>/dev/null && echo ok || echo "warning prints '$sym_clear', not found as a line in $SKILL")"

# And the top command the warning hands over for swap is the very one the skill's swap step runs,
# read from the warning's own output (claude-config#1769, #1770).
swap_top="$(grep -F 'top -l 1 ' <<< "$swap_big")"
check "and the skill's swap step runs the very top command the warning prints" \
  "$([ -n "$swap_top" ] && grep -qxF "$swap_top" "$SKILL" 2>/dev/null && echo ok || echo "warning prints '$swap_top', not found as a line in $SKILL")"

# And the skill names a process left running with no parent, with the same read only ps the warning
# hands over, read from the warning's own output with its process ids taken off (claude-config#3561).
orphan_ps="$(grep -F 'ps -o pid,ppid,etime,time,ucomm -p ' <<< "$runner_msg" | sed 's/ -p .*/ -p/')"
check "and the skill's step for a process with no parent reads it with the very ps the warning prints" \
  "$([ -n "$orphan_ps" ] && grep -qF "$orphan_ps" "$SKILL" 2>/dev/null && echo ok || echo "warning prints '$orphan_ps', not found in $SKILL")"

echo ""
echo "passed: $pass, failed: $fail"
echo "SUITE-RESULT passed=$pass failed=$fail"
[ "$fail" -eq 0 ]
