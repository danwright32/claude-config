#!/usr/bin/env bash
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$DIR/lib/merge-when-ready-harness.sh" || {
  echo "FAIL: $(basename "$0"): lib/merge-when-ready-harness.sh is missing, so there is no world to run the helper in. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
mwr_harness_build

LEASE_REPO="$WORKDIR/offline/acme/widget.git"
DUT_ON='{"enabled": true}'
lease_tip(){ git -C "$LEASE_REPO" rev-parse -q --verify refs/merge-turn/lease 2>/dev/null || true; }
lease_holder(){ local t; t="$(lease_tip)"; [ -n "$t" ] && git -C "$LEASE_REPO" cat-file commit "$t" | sed -n 's/^holder //p'; }
cat > "$WORKDIR/other.sh" <<EOS
#!/usr/bin/env bash
. "$DIR/lib/shared-turn.sh"
SHARED_TURN_HOST=other-mac
dir="$WORKDIR/other-mac\${OTHER_RUN:+/\$OTHER_RUN}"
st_open acme/widget "$LEASE_REPO" "\$dir" || exit 9
st_load "\$dir/held" 2>/dev/null || true
now=\$(cat "$ST/clock")
case "\$1" in
  take) st_take "\$now" "\${2:-#9 from the other Mac}" 600 3600; rc=\$? ;;
  renew) st_renew "\$now"; rc=\$? ;;
  steal) st_read "\$now" 0; ST_MY_HOLDER="\${2:-#9 from the other Mac}"; ST_MY_TTL=600; ST_MY_SINCE="\$now"; ST_MY_KEY="stolen.\$now"
    n="\$(st__commit "\$now")"; st__move "\$ST_SHA" "\$n"; rc=\$?; [ "\$rc" -ne 0 ] || { ST_MY_SHA="\$n"; ST_RENEWED="\$now"; } ;;
  leave) st_leave; rc=\$? ;;
esac
printf '%s %s %s\n' "\${OTHER_RUN:+\$OTHER_RUN-}\$1" "\$now" "\$rc" >> "$ST/other-log"
st_save "\$dir/held"; st_close
exit "\$rc"
EOS
chmod +x "$WORKDIR/other.sh"
OTHER="bash $WORKDIR/other.sh"
other_fresh(){ rm -rf "$WORKDIR/other-mac"; }
on_sleep(){ printf '%s\n' "$@" >> "$ST/on-sleep"; }
first_merge_at(){ head -1 "$ST/merge-times" 2>/dev/null; }

fresh "$OLD" 0 "$GREEN"; other_fresh
out="$(run 7 --squash)"; rc=$?
check_eq "R8: with no drafts switch the helper merges as before" "0 1" "$rc $(count gh-calls 'pr merge')"
check_eq "R8: and never reads the lease" "no" "$([ -e "$MWR_SHARED_TURN_DIR/acme/widget/seen" ] && echo yes || echo no)"
check_not "R8: nor says anything of a turn both Macs share" "both Macs share" "$out"
fresh "$OLD" 0 "$GREEN"; other_fresh; printf '%s' '{"enabled": false}' > "$ST/dut"
out="$(run 7 --squash)"; rc=$?
check_eq "R8: switched off, the same" "0 1 no" "$rc $(count gh-calls 'pr merge') $([ -e "$MWR_SHARED_TURN_DIR/acme/widget/seen" ] && echo yes || echo no)"

fresh "$OLD" 0 "$GREEN"; other_fresh; printf '%s' "$DUT_ON" > "$ST/dut"
out="$(run 7 --squash)"; rc=$?
check_eq "R1: switched on, a free turn is taken and the pull request merges" "0 1" "$rc $(count gh-calls 'pr merge')"
check "R1: it says it took the turn both Macs share" "Took the turn both Macs share to merge in acme/widget" "$out"
took_line="$(awk '/Took the turn both Macs share/ && !n { n = NR } END { print n }' <<< "$out")"
merge_line="$(awk '/Merging, pinned/ && !n { n = NR } END { print n }' <<< "$out")"
check_eq "R1: taken before the merge" "yes" "$([ -n "$took_line" ] && [ -n "$merge_line" ] && [ "$took_line" -lt "$merge_line" ] && echo yes || echo no)"
check_eq "R7: and given back once merged" "" "$(lease_tip)"
check "R7: saying so" "Gave back the turn both Macs share to merge in acme/widget" "$out"

fresh "$OLD" 0 "$GREEN"; other_fresh; printf '%s' "$DUT_ON" > "$ST/dut"
$OTHER take >/dev/null
out="$(run 7 --squash)"; rc=$?
check_eq "R2: a lease the other Mac stopped renewing is taken over, and the pull request merges" "0 1" "$rc $(count gh-calls 'pr merge')"
m="$(first_merge_at)"
check_eq "R2: never before its lease lapsed (600 s after this Mac first saw it)" "yes" "$([ -n "$m" ] && [ "$m" -ge 1000600 ] && echo yes || echo no)"
check "R6: the wait names the holder and the Mac" "waiting for the turn both Macs share to merge in acme/widget, which #9 from the other Mac on other-mac holds" "$out"
check "R6: and when its lease lapses, in ET" "lapses at" "$out"
check "R6: the stalled state is said as its own" "has stopped renewing its lease" "$out"
check "R6: the heartbeat says it is still waiting" "Still waiting" "$out"
check "R2: the take says whose lapsed lease it took over" "its lease had lapsed" "$out"
check_eq "R7: given back after the merge" "" "$(lease_tip)"

fresh "$OLD" 0 "$GREEN"; other_fresh; printf '%s' "$DUT_ON" > "$ST/dut"
$OTHER take >/dev/null
for i in $(seq 1 40); do on_sleep "$OTHER renew >/dev/null"; done
on_sleep "$OTHER leave >/dev/null"
out="$(run 7 --squash)"; rc=$?
left_at="$(awk '$1 == "leave" { print $2 }' "$ST/other-log")"
check_eq "R3: a renewing holder keeps the turn; the helper merges after it gives it back" "0 1" "$rc $(count gh-calls 'pr merge')"
m="$(first_merge_at)"
check_eq "R3: the merge comes only after the other Mac gave the turn back" "yes" "$([ -n "$m" ] && [ -n "$left_at" ] && [ "$m" -ge "$left_at" ] && echo yes || echo no)"
check_eq "R3: and the other Mac held it past one lease time without being taken over" "yes" "$([ -n "$left_at" ] && [ "$left_at" -gt 1000600 ] && echo yes || echo no)"
check "R6: the working state is said while it renews" "its lease was renewed" "$out"
check_not "R6: a renewing holder is never called stalled" "has stopped renewing its lease" "$out"

fresh "$OLD" 2 "$GREEN"; other_fresh; printf '%s' "$DUT_ON" > "$ST/dut"
mv "$LEASE_REPO" "$LEASE_REPO.away"
out="$(run 7 --squash)"; rc=$?
mv "$LEASE_REPO.away" "$LEASE_REPO"
check_eq "R5: an unreadable lease stops the run, updating, marking ready and merging nothing" "1 0 0 0" "$rc $(count gh-calls 'pr update-branch') $(count gh-calls 'pr ready') $(count gh-calls 'pr merge')"
check "R5: the stop says the turn both Macs share could not be read, and why" "Stopped: the turn both Macs share to merge in acme/widget could not be read" "$out"
check "R5: after a bounded number of tries" "3 tries" "$out"

fresh "$OLD" 0 "$PENDING"; other_fresh; printf '%s' "$DUT_ON" > "$ST/dut"
on_sleep "$OTHER steal >/dev/null" ":" ":" "printf '%s' '$GREEN' > \"\$ST/rollup\""
for i in $(seq 1 6); do on_sleep "$OTHER renew >/dev/null"; done
on_sleep "$OTHER leave >/dev/null"
out="$(run 7 --squash)"; rc=$?
left_at="$(awk '$1 == "leave" { print $2 }' "$ST/other-log")"
check_eq "R4: a run taken over merges once it holds the turn again" "0 1" "$rc $(count gh-calls 'pr merge')"
m="$(first_merge_at)"
check_eq "R4: never while the other Mac held it" "yes" "$([ -n "$m" ] && [ -n "$left_at" ] && [ "$m" -ge "$left_at" ] && echo yes || echo no)"
check "R4: it says the turn is no longer its own" "The turn both Macs share to merge in acme/widget is no longer #7's" "$out"

fresh "$OLD" 0 "$RED"; other_fresh; printf '%s' "$DUT_ON" > "$ST/dut"
printf 'tests=FAILURE' > "$ST/red-gate-deny"
out="$(run 7 --squash)"; rc=$?
check_eq "R7: a run that a merge gate stops merges nothing" "1 0" "$rc $(count gh-calls 'pr merge')"
check_eq "R7: and gives the turn back" "" "$(lease_tip)"
fresh "$OLD" 0 "$PENDING"; other_fresh; printf '%s' "$DUT_ON" > "$ST/dut"
on_sleep "$OTHER steal >/dev/null"
for i in $(seq 1 40); do on_sleep "$OTHER renew >/dev/null"; done
out="$(MWR_LINE_SECONDS=300 run 7 --squash)"; rc=$?
check_eq "R7: a run taken over that runs out of time waiting merges nothing" "3 0" "$rc $(count gh-calls 'pr merge')"
check "R7: it ran out of time waiting for the turn the other Mac holds" "Out of time" "$out"
check_eq "R7: and leaves the other Mac's lease where it stands" "#9 from the other Mac" "$(lease_holder)"

fresh "$OLD" 0 "$GREEN"; other_fresh; printf '%s' "$DUT_ON" > "$ST/dut"
printf '%s' "$OTHER steal" > "$ST/on-verify-gate"
for i in $(seq 1 40); do on_sleep "$OTHER renew >/dev/null"; done
out="$(MWR_LINE_SECONDS=300 run 7 --squash)"; rc=$?
check_eq "R4: a lease taken over just before the merge merges nothing" "0" "$(count gh-calls 'pr merge')"
check "R4: and says the renewal just before the merge found it taken over" "Did not merge #7: the turn both Macs share to merge in acme/widget is no longer its own" "$out"
check_eq "R4: and leaves the other Mac's lease where it stands" "#9 from the other Mac" "$(lease_holder)"
fresh "$OLD" 0 "$GREEN"; other_fresh; printf '%s' "$DUT_ON" > "$ST/dut"
printf '%s' "chmod 555 '$LEASE_REPO/refs/merge-turn'" > "$ST/on-verify-gate"
out="$(run 7 --squash)"; rc=$?
chmod 755 "$LEASE_REPO/refs/merge-turn" 2>/dev/null
check_eq "R5: a renewal just before the merge that cannot be written stops the run, merging nothing" "1 0" "$rc $(count gh-calls 'pr merge')"
check "R5: saying the turn could not be confirmed just before the merge" "could not be confirmed just before its merge" "$out"

cat > "$WORKDIR/local.sh" <<EOS
#!/usr/bin/env bash
. "$DIR/lib/merge-turn.sh"
. "$DIR/lib/shared-turn.sh"
SHARED_TURN_HOST=test-mac
d="$WORKDIR/local-run"; mkdir -p "\$d"
now=\$(cat "$ST/clock")
TURN_PID=1; TURN_PID_START="$LIVE_START"
turn_open acme/widget
TURN_TICKET="\$(cat "\$d/ticket" 2>/dev/null)"
case "\$1" in
  join) turn_join 8 "\$now" \${2:+"\$2"}; printf '%s' "\$TURN_TICKET" > "\$d/ticket"; exit 0 ;;
  leave) turn_leave ;;
  *) [ -n "\$TURN_TICKET" ] || exit 0; turn_look "\$now" "\$1"; printf 'look %s %s\n' "\$now" "\$TURN_MINE" >> "$ST/local-log"; [ "\$TURN_MINE" = 1 ] || exit 0 ;;
esac
st_open acme/widget "$LEASE_REPO" "\$d" || exit 9
st_load "\$d/held" 2>/dev/null || true
case "\$1" in
  leave) st_leave; rm -f "\$d/ticket" ;;
  *) if st_take "\$now" "#8 on this Mac" 600 3600; then printf 'took %s\n' "\$now" >> "$ST/local-log"
    elif declare -F turn_restart >/dev/null; then turn_restart "\$now"; fi ;;
esac
st_save "\$d/held"; st_close
EOS
chmod +x "$WORKDIR/local.sh"
LOCAL="bash $WORKDIR/local.sh"
local_fresh(){ rm -rf "$WORKDIR/local-run"; }

fresh "$OLD" 0 "$PENDING"; other_fresh; local_fresh; printf '%s' "$DUT_ON" > "$ST/dut"
on_sleep "$LOCAL join"
for i in $(seq 1 16); do on_sleep "$LOCAL 120"; done
on_sleep "$LOCAL leave; printf '%s' '$GREEN' > \"\$ST/rollup\""
out="$(MWR_TURN_HOLD_SECONDS=120 MWR_LINE_SECONDS=1200 run 7 --squash)"; rc=$?
passed_at="$(awk '$1 == "look" && $3 == 1 { print $2; exit }' "$ST/local-log")"
check_eq "#5948 a run waiting behind this one takes its place on this Mac once it has held both turns for its time, 120 s" "yes" "$([ -n "$passed_at" ] && [ "$passed_at" -ge 1000120 ] && [ "$passed_at" -le 1000210 ] && echo yes || echo "no: $passed_at")"
check "#5948 and is given the turn both Macs share, never left waiting on the run whose place it took" "took" "$(cat "$ST/local-log")"
check "#5948 the run that lost its place says it gave that turn back" "Gave back the turn both Macs share to merge in acme/widget, since #7 no longer has its place in line on this Mac" "$out"
check_eq "#5948 and merges once both turns come back to it" "0 1" "$rc $(count gh-calls 'pr merge')"

fresh "$OLD" 0 "$GREEN"; other_fresh; local_fresh; printf '%s' "$DUT_ON" > "$ST/dut"
$OTHER take >/dev/null
on_sleep "$OTHER renew >/dev/null; $LOCAL join"
for i in $(seq 1 40); do on_sleep "$OTHER renew >/dev/null; $LOCAL 300"; done
on_sleep "$OTHER leave >/dev/null"
for i in 1 2 3 4; do on_sleep "$LOCAL 300"; done
out="$(run 7 --squash)"; rc=$?
check_eq "#5935 a run that waits past its hour for the turn both Macs share keeps its place on this Mac" "0" "$(grep -c '^look .* 1$' "$ST/local-log")"
check_not "#5935 and is never told its place is gone" "is gone" "$out"
check_eq "#5935 and merges once the other Mac gives the turn back" "0 1" "$rc $(count gh-calls 'pr merge')"
check_eq "#5935 (fixture) the run behind it looked 40 times or more, 30 s apart, past its 300 s bound" "yes" "$([ "$(grep -c '^look' "$ST/local-log")" -ge 40 ] && echo yes || echo no)"

fresh "$OLD" 0 "$PENDING"; other_fresh; printf '%s' "$DUT_ON" > "$ST/dut"
printf '%s\n' '[{"number":6,"state":"OPEN","author":{"login":"active"}}]' > "$ST/base-prs"
on_sleep "printf feat/base > \"\$ST/base-ref\"" ":" "$OTHER take >/dev/null" "$OTHER leave >/dev/null; printf main > \"\$ST/base-ref\"; printf '%s' '$GREEN' > \"\$ST/rollup\""
out="$(run 7 --squash)"; rc=$?
check "#5948 (fixture) the run gave up its place on this Mac to wait for its base" "so it gives up its place in line" "$out"
check_eq "#5948 a run that waits for its base holds no turn both Macs share, so the other Mac takes it" "0" "$(awk '$1 == "take" { print $3 }' "$ST/other-log")"
check_eq "#5948 and merges once moved onto main" "0 1" "$rc $(count gh-calls 'pr merge')"

fresh "$OLD" 0 "$PENDING"; other_fresh; printf '%s' "$DUT_ON" > "$ST/dut"
on_sleep ":" "rm -f \"\$MWR_TURN_DIR/acme/widget/1\" \"\$MWR_TURN_DIR/acme/widget/1.head\"; \"$BIN/take-turn\" acme/widget 9" "git -C '$LEASE_REPO' for-each-ref --format='held %(refname)' refs/merge-turn/lease > \"\$ST/held-between-looks\"; echo read >> \"\$ST/held-between-looks\""
out="$(MWR_MAX_POLLS=3 MWR_POLL_SECONDS=600 MWR_HEARTBEAT_SECONDS=60 run 7 --squash)"; rc=$?
check_eq "#5948 a place lost between two looks gives the shared turn back at the next renewal, not the next look" "read" "$(cat "$ST/held-between-looks")"

fresh "$OLD" 0 "$PENDING"; other_fresh; local_fresh; printf '%s' "$DUT_ON" > "$ST/dut"
on_sleep ":" "rm -f \"\$MWR_TURN_DIR/acme/widget/1.head\"; $LOCAL join first; $LOCAL 3600"
for i in 1 2 3 4; do on_sleep "ls \"\$MWR_TURN_DIR/acme/widget/1\" > \"\$ST/own-ticket\" 2>/dev/null; $LOCAL 3600"; done
on_sleep "$LOCAL leave; printf '%s' '$GREEN' > \"\$ST/rollup\""
out="$(run 7 --squash)"; rc=$?
check "#5948 (fixture) another run holds this Mac's line while this run's own ticket still stands in it" "widget/1" "$(cat "$ST/own-ticket")"
check "#5948 a run no longer at the front, its ticket still in line, lets the run at the front have the shared turn" "took" "$(cat "$ST/local-log")"
check_eq "#5948 and merges once that run is done" "0 1" "$rc $(count gh-calls 'pr merge')"

fresh "$OLD" 0 "$PENDING"; other_fresh; printf '%s' "$DUT_ON" > "$ST/dut"
on_sleep ":" "$OTHER take >/dev/null; rm -rf \"\$MWR_TURN_DIR/acme/widget\"; : > \"\$MWR_TURN_DIR/acme/widget\"" "printf '%s' '$GREEN' > \"\$ST/rollup\"; $OTHER take >/dev/null"
for i in 1 2 3; do on_sleep "$OTHER renew >/dev/null"; done
on_sleep "$OTHER leave >/dev/null"
out="$(run 7 --squash)"; rc=$?
check "#5948 (fixture) the run could not join its Mac's line again" "Could not join the line to merge in acme/widget again" "$out"
check "#5948 a run that cannot join the line again gives the shared turn back" "since #7 no longer has its place in line on this Mac" "$out"
check_eq "#5948 and asks for it again, behind a run of the other Mac that asked meanwhile" "yes" "$(m="$(first_merge_at)"; l="$(awk '$1 == "leave" { print $2 }' "$ST/other-log")"; [ -n "$m" ] && [ -n "$l" ] && [ "$m" -ge "$l" ] && echo yes || echo no)"
check_eq "#5948 then merges" "0 1" "$rc $(count gh-calls 'pr merge')"

fresh "$OLD" 1 "$GREEN"; other_fresh; printf '%s' "$DUT_ON" > "$ST/dut"
: > "$WORKDIR/shared-turns-not-a-folder"
$OTHER take >/dev/null
on_sleep "cp \"\$ST/gh-calls\" \"\$ST/calls-while-held\"; $OTHER renew >/dev/null" "$OTHER leave >/dev/null"
out="$(MWR_MAX_POLLS=5 MWR_TURN_DIR="$WORKDIR/shared-turns-not-a-folder" run 7 --squash)"
check "#5948 (fixture) the run could not take a place in its Mac's line" "Could not take a turn to merge in acme/widget" "$out"
check_not "#5948 a run that cannot join its Mac's line updates nothing while the other Mac holds the shared turn" "update-branch" "$(cat "$ST/calls-while-held")"
check "#5948 (fixture) and updates the pull request once it has that turn" "update-branch" "$(cat "$ST/gh-calls")"

cat > "$WORKDIR/slow-gate.sh" <<EOS
#!/usr/bin/env bash
if [ ! -e "$ST/lost-at-gates" ]; then
  : > "$ST/lost-at-gates"
  rm -f "$MWR_TURN_DIR/acme/widget/1" "$MWR_TURN_DIR/acme/widget/1.head"
  "$BIN/take-turn" acme/widget 9
fi
exec "$MWR_RED_GATE" "\$@"
EOS
chmod +x "$WORKDIR/slow-gate.sh"
fresh "$OLD" 0 "$GREEN"; other_fresh; printf '%s' "$DUT_ON" > "$ST/dut"
out="$(MWR_MAX_POLLS=2 MWR_RED_GATE="$WORKDIR/slow-gate.sh" run 7 --squash)"; rc=$?
check_eq "#5948 (fixture) the run lost its place on this Mac while the merge gates were asked" "yes" "$([ -e "$ST/lost-at-gates" ] && echo yes || echo no)"
check_eq "#5948 a run that lost its place while the gates were asked merges nothing" "3 0" "$rc $(count gh-calls 'pr merge')"
check "#5948 and says why" "Did not merge #7: it gave back the turn both Macs share to merge in acme/widget when it lost its place in line on this Mac" "$out"
check_eq "#5948 having given that turn back" "" "$(lease_tip)"

fresh "$OLD" 0 "$GREEN"; other_fresh; local_fresh; printf '%s' "$DUT_ON" > "$ST/dut"
$OTHER take >/dev/null; $LOCAL join; $LOCAL 3600
for i in $(seq 1 12); do on_sleep "$OTHER renew >/dev/null; $LOCAL 3600"; done
on_sleep "$OTHER leave >/dev/null; $LOCAL 3600" "$LOCAL leave"
out="$(run 7 --squash)"; rc=$?
check_eq "#5948 a run waiting behind one that waits for the shared turn is told how long that one has held this Mac's turn" "yes" "$(grep -qE '#8 has held it for [3-9]m [0-9]+s\.' <<< "$out" && echo yes || echo no)"
check "#5948 and that its wait for the shared turn is not counted toward its hour" "The time it waited for the turn both Macs share is not counted, so" "$out"
check_eq "#5948 and merges after it" "0 1" "$rc $(count gh-calls 'pr merge')"

fresh "$OLD" 0 "$GREEN"; other_fresh; printf '%s' '{"enabled": false}' > "$ST/dut"
mkdir -p "$MWR_SHARED_TURN_DIR/acme/widget"
"$BIN/take-turn" acme/widget 9
on_sleep ":" ":" "$(leave 9)"
out="$(run 7 --squash)"; rc=$?
check "#5948 (fixture) the run waited behind #9" "#9 has held it for" "$out"
check_not "#5948 with drafts switched off, a folder left from before says nothing of a turn both Macs share" "both Macs share" "$out"

fresh "$OLD" 0 "$GREEN"; other_fresh; printf '%s' "$DUT_ON" > "$ST/dut"
printf '8\n' > "$ST/stacked"
out="$(run 7 --squash --delete-branch)"; rc=$?
gave_line="$(awk '/Gave back the turn both Macs share/ && !n { n = NR } END { print n }' <<< "$out")"
moved_line="$(awk '/Moved the pull request/ && !n { n = NR } END { print n }' <<< "$out")"
check_eq "#5948 a run that merged gives the shared turn back before it tidies up, as it does its place on this Mac" "0 yes" "$rc $([ -n "$gave_line" ] && [ -n "$moved_line" ] && [ "$gave_line" -lt "$moved_line" ] && echo yes || echo no)"

fresh "$OLD" 0 "$GREEN"; other_fresh; printf '%s' "$DUT_ON" > "$ST/dut"
NEXT="env OTHER_RUN=next $OTHER"
$OTHER take >/dev/null; $NEXT take "#5 on the other Mac" >/dev/null; $OTHER leave >/dev/null
on_sleep ":" "$NEXT take '#5 on the other Mac' >/dev/null" "$NEXT leave >/dev/null"
out="$(run 7 --squash)"; rc=$?
check "#5935 a run waits behind the other Mac's waiter though the turn is free" "waiting for the turn both Macs share to merge in acme/widget, which goes next to #5 on other-mac" "$out"
check_eq "#5935 the waiter gets it first" "0" "$(awk '$1 == "next-take" { rc = $3 } END { print rc }' "$ST/other-log")"
left_at="$(awk '$1 == "next-leave" { print $2 }' "$ST/other-log")"; m="$(first_merge_at)"
check_eq "#5935 and this run merges only after it" "0 1 yes" "$rc $(count gh-calls 'pr merge') $([ -n "$m" ] && [ -n "$left_at" ] && [ "$m" -ge "$left_at" ] && echo yes || echo no)"
check_eq "#5935 leaving nothing of its own in the line" "" "$(git -C "$LEASE_REPO" for-each-ref refs/merge-turn)"

fresh "$OLD" 0 "$GREEN"; other_fresh; printf '%s' "$DUT_ON" > "$ST/dut"
$OTHER take >/dev/null
for i in $(seq 1 12); do on_sleep "$OTHER renew >/dev/null"; done
on_sleep "git -C '$LEASE_REPO' for-each-ref --format='%(refname)' refs/merge-turn/line > \"\$ST/line-while-waiting\"; kill -TERM \$helper_pid"
out="$(run 7 --squash)"; rc=$?
check "#5935 a run waiting for the turn the other Mac holds has a place both Macs read" "refs/merge-turn/line/" "$(cat "$ST/line-while-waiting")"
check_eq "#5935 and one stopped while it waits takes its place out of the line" "" "$(git -C "$LEASE_REPO" for-each-ref refs/merge-turn/line)"

echo; mwr_harness_result
