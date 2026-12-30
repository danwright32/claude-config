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

mwr_other_mac "$WORKDIR/offline/acme/widget.git"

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
on_sleep "git -C '$LEASE_REPO' for-each-ref --format='%(refname)' refs/merge-turn/lease > \"\$ST/held-before\"" "rm -f \"\$MWR_TURN_DIR/acme/widget/1\" \"\$MWR_TURN_DIR/acme/widget/1.head\"; \"$BIN/take-turn\" acme/widget 9" "git -C '$LEASE_REPO' for-each-ref --format='held %(refname)' refs/merge-turn/lease > \"\$ST/held-between-looks\"; echo read >> \"\$ST/held-between-looks\""
out="$(MWR_MAX_POLLS=3 MWR_POLL_SECONDS=600 MWR_HEARTBEAT_SECONDS=60 run 7 --squash)"; rc=$?
check_eq "#6018 (fixture) the run held the shared turn before its place was lost" "refs/merge-turn/lease" "$(cat "$ST/held-before")"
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

for g in red review design verify; do
  printf '#!/usr/bin/env bash\n%s; %s take >/dev/null\nexec "%s/%s-gate.sh" "$@"\n' "$(clock_on 250)" "$OTHER" "$STUBS" "$g" > "$WORKDIR/long-$g-gate.sh"
  chmod +x "$WORKDIR/long-$g-gate.sh"
done
fresh "$OLD" 0 "$GREEN"; other_fresh; printf '%s' "$DUT_ON" > "$ST/dut"
out="$(MWR_MAX_POLLS=2 MWR_RED_GATE="$WORKDIR/long-red-gate.sh" MWR_REVIEW_GATE="$WORKDIR/long-review-gate.sh" MWR_DESIGN_GATE="$WORKDIR/long-design-gate.sh" MWR_VERIFY_GATE="$WORKDIR/long-verify-gate.sh" run 7 --squash)"; rc=$?
check_eq "#6032 R1: merge gates that take 1000 s between them never cost the run its turn, with the other Mac asking after each" "1 1 1 1" "$(other_got take)"
check_eq "#6032 R1: and it merges at once" "0 1" "$rc $(count gh-calls 'pr merge')"

fresh "$OLD" 0 "$GREEN"; other_fresh; printf '%s' "$DUT_ON" > "$ST/dut"
printf '%s' "$OTHER take; $(clock_on 700); $OTHER take" > "$ST/on-verify-gate"
for i in 1 2 3 4; do on_sleep "$OTHER renew >/dev/null"; done
on_sleep "$OTHER leave >/dev/null"
out="$(run 7 --squash)"; rc=$?
check_eq "#6032 a helper stuck in one step for 700 s, past its 600 s lease, loses the turn it held" "1 0" "$(other_got take)"
m="$(first_merge_at)"; left_at="$(awk '$1 == "leave" { print $2 }' "$ST/other-log")"
check_eq "#6032 R2: and merges only once it holds the turn again" "0 1 yes" "$rc $(count gh-calls 'pr merge') $([ -n "$m" ] && [ -n "$left_at" ] && [ "$m" -ge "$left_at" ] && echo yes || echo no)"

printf '#!/usr/bin/env bash\nif [ ! -e "%s/stolen" ]; then : > "%s/stolen"; %s steal >/dev/null; %s; fi\nexec "%s/review-gate.sh" "$@"\n' "$ST" "$ST" "$OTHER" "$(clock_on 70)" "$STUBS" > "$WORKDIR/stolen-review-gate.sh"
chmod +x "$WORKDIR/stolen-review-gate.sh"
fresh "$OLD" 0 "$GREEN"; other_fresh; rm -f "$ST/stolen"; printf '%s' "$DUT_ON" > "$ST/dut"
on_sleep "$OTHER leave >/dev/null"
out="$(MWR_REVIEW_GATE="$WORKDIR/stolen-review-gate.sh" run 7 --squash)"; rc=$?
check "#6032 a turn found gone between two gates stops the merge those gates allow" "Did not merge #7: it no longer holds the turn both Macs share" "$out"
m="$(first_merge_at)"; left_at="$(awk '$1 == "leave" { print $2 }' "$ST/other-log")"
check_eq "#6032 R2: and it merges once, after the other Mac gave the turn back" "0 1 yes" "$rc $(count gh-calls 'pr merge') $([ -n "$m" ] && [ -n "$left_at" ] && [ "$m" -ge "$left_at" ] && echo yes || echo no)"

fresh "$OLD" 0 "$PENDING"; other_fresh; printf '%s' "$DUT_ON" > "$ST/dut"
on_sleep "$OTHER take >/dev/null" "$(clock_on 700); $OTHER take >/dev/null" "printf '%s' '$GREEN' > \"\$ST/rollup\"" "$OTHER leave >/dev/null"
out="$(run 7 --squash)"; rc=$?
check_eq "#6032 (fixture) the run held the turn, and lost it while its Mac did nothing for 700 s" "1 0" "$(other_got take)"
check "#6032 a lost turn is said with how long the run had gone without renewing it, and how long a lease lasts" "This run had last renewed it 12m 40s before, and a lease lasts 10m without a renewal" "$out"
check "#6032 and who has it now" "another holder has it" "$out"
check_not "#6032 and never guesses that the Mac was asleep" "asleep" "$out"
check_eq "#6032 and it merges once it holds the turn again" "0 1" "$rc $(count gh-calls 'pr merge')"

fresh "$OLD" 0 "$PENDING"; other_fresh; printf '%s' "$DUT_ON" > "$ST/dut"
on_sleep "$OTHER take >/dev/null" "$(clock_on 700); $OTHER take >/dev/null; $OTHER leave >/dev/null; printf '%s' '$GREEN' > \"\$ST/rollup\""
out="$(run 7 --squash)"; rc=$?
check "#6032 a turn taken over and already given back is said as gone from GitHub, with no holder claimed" "its lease is no longer on GitHub" "$out"
check_eq "#6032 and it merges" "0 1" "$rc $(count gh-calls 'pr merge')"

fresh "$OLD" 0 "$PENDING"; other_fresh; printf '%s' "$DUT_ON" > "$ST/dut"
on_sleep ":" "mv '$LEASE_REPO' '$LEASE_REPO.away'"
for i in 1 2 3; do on_sleep ":"; done
on_sleep "mv '$LEASE_REPO.away' '$LEASE_REPO'; printf '%s' '$GREEN' > \"\$ST/rollup\""
out="$(MWR_POLL_SECONDS=20 run 7 --squash)"; rc=$?
[ ! -d "$LEASE_REPO.away" ] || mv "$LEASE_REPO.away" "$LEASE_REPO"
check_eq "#6032 a renewal that fails is tried again a renewal later, so GitHub out of reach for 80 s, well inside the lease, stops nothing" "0 1" "$rc $(count gh-calls 'pr merge')"

fresh "$OLD" 0 "$GREEN"; other_fresh; printf '%s' "$DUT_ON" > "$ST/dut"
printf '%s\n' "$LIMITED" > "$ST/limited"
places_now(){ printf 'git -C %q for-each-ref --format="%%(refname:lstrip=3)" refs/merge-turn/line | cut -d_ -f3 | tr "\\n" " " > "$ST/%s"' "$LEASE_REPO" "$1"; }
$OTHER take >/dev/null
on_sleep "$OTHER renew >/dev/null; $NEXT take '#5 on the other Mac' >/dev/null; $(places_now places-before); cp \"\$ST/limited\" \"\$ST/view-fails\""
printf 'HTTP/2.0 200 OK\r\nContent-Type: application/json\r\n\r\n{"resources":{"core":{"limit":5000,"remaining":4989,"reset":1003600},"graphql":{"limit":5000,"remaining":0,"reset":1001200}}}\n' > "$ST/probe"
for i in $(seq 1 9); do on_sleep "$OTHER renew >/dev/null; $NEXT take '#5 on the other Mac' >/dev/null"; done
on_sleep "$OTHER leave >/dev/null; $NEXT take '#5 on the other Mac' >/dev/null; $(places_now places-after)"
for i in 1 2 3 4 5 6; do on_sleep "$NEXT take '#5 on the other Mac' >/dev/null"; done
on_sleep "$NEXT leave >/dev/null"
out="$(MWR_LINE_LOOK_SECONDS=30 run 7 --squash)"; rc=$?
check "#6032 (fixture) the run was paused for GitHub's rate limit while it waited for the turn both Macs share" "Still paused for GitHub's rate limit" "$out"
check_eq "#6032 (fixture) with its place ahead of #5's before the pause" "7 5 " "$(cat "$ST/places-before")"
check_eq "#6032 a run paused for a rate limit longer than its place lasts keeps that place" "7 5 " "$(cat "$ST/places-after")"
check_not "#6032 so the run that asked after it is never given the turn first" "0" "$(other_got next-take)"
check_eq "#6032 and it merges" "0 1" "$rc $(count gh-calls 'pr merge')"

fresh "$OLD" 0 "$GREEN"; other_fresh; printf '%s' "$DUT_ON" > "$ST/dut"
printf '%s\n' "$LIMITED" > "$ST/limited"
$OTHER take >/dev/null
on_sleep "$OTHER leave >/dev/null; cp \"\$ST/limited\" \"\$ST/view-fails\"; mv '$LEASE_REPO' '$LEASE_REPO.away'"
printf 'HTTP/2.0 200 OK\r\nContent-Type: application/json\r\n\r\n{"resources":{"core":{"limit":5000,"remaining":4989,"reset":1003600},"graphql":{"limit":5000,"remaining":0,"reset":1001200}}}\n' > "$ST/probe"
for i in 1 2 3 4 5 6; do on_sleep ":"; done
on_sleep "mv '$LEASE_REPO.away' '$LEASE_REPO'"
out="$(MWR_LINE_LOOK_SECONDS=30 run 7 --squash)"; rc=$?
[ ! -d "$LEASE_REPO.away" ] || mv "$LEASE_REPO.away" "$LEASE_REPO"
check_eq "#6032 a place in line that cannot be renewed is said once, however many tries fail" "1" "$(grep -c "Could not renew #7's place in line for the turn both Macs share" <<< "$out")"
check_eq "#6032 and stops nothing: it merges once GitHub answers" "0 1" "$rc $(count gh-calls 'pr merge')"

cat > "$WORKDIR/outages.sh" <<EOS
#!/usr/bin/env bash
now=\$(cat "$ST/clock"); read -r stage until < "$ST/outage" 2>/dev/null || stage=0
away(){
  cp "$ST/limited" "$ST/view-fails"; mv "$LEASE_REPO" "$LEASE_REPO.away"
  printf 'HTTP/2.0 200 OK\r\nContent-Type: application/json\r\n\r\n{"resources":{"core":{"limit":5000,"remaining":4989,"reset":%s},"graphql":{"limit":5000,"remaining":0,"reset":%s}}}\n' "\$((now + 3600))" "\$((now + 400))" > "$ST/probe"
  echo "\$1 \$((now + 400))" > "$ST/outage"
}
case "\$stage" in
  0) away 1 ;;
  1) [ "\$now" -lt "\$until" ] || { mv "$LEASE_REPO.away" "$LEASE_REPO"; $OTHER renew; echo "2 0" > "$ST/outage"; } ;;
  2) away 3 ;;
  3) [ "\$now" -lt "\$until" ] || { mv "$LEASE_REPO.away" "$LEASE_REPO"; $OTHER leave; echo "4 0" > "$ST/outage"; } ;;
esac
EOS
fresh "$OLD" 0 "$GREEN"; other_fresh; rm -f "$ST/outage"; printf '%s' "$DUT_ON" > "$ST/dut"
printf '%s\n' "$LIMITED" > "$ST/limited"
$OTHER take >/dev/null
for i in $(seq 1 60); do on_sleep "bash '$WORKDIR/outages.sh' >/dev/null"; done
out="$(MWR_LINE_LOOK_SECONDS=30 run 7 --squash)"; rc=$?
[ ! -d "$LEASE_REPO.away" ] || mv "$LEASE_REPO.away" "$LEASE_REPO"
check_eq "#6032 (fixture) two outages came, with a look that GitHub answered between them" "4 0" "$(cat "$ST/outage")"
check_eq "#6032 a second outage is said too, though the look between them is what renewed the place" "2" "$(grep -c "Could not renew #7's place in line for the turn both Macs share" <<< "$out")"
check_eq "#6032 and it merges" "0 1" "$rc $(count gh-calls 'pr merge')"

HOOK_RAN="$WORKDIR/pre-push-ran"
printf '#!/bin/sh\necho ran >> "%s"\n' "$HOOK_RAN" > "$REPO/.git/hooks/pre-push"; chmod +x "$REPO/.git/hooks/pre-push"
line_refused(){ printf '#!/bin/sh\ncase "$1" in refs/merge-turn/line/*) echo "no line here" >&2; exit 1 ;; esac\n' > "$LEASE_REPO/hooks/update"; chmod +x "$LEASE_REPO/hooks/update"; }
fresh "$OLD" 0 "$GREEN"; other_fresh; printf '%s' "$DUT_ON" > "$ST/dut"
$OTHER take >/dev/null
line_refused; mv "$LEASE_REPO/hooks/update" "$WORKDIR/line-refused"
on_sleep "cp '$WORKDIR/line-refused' '$LEASE_REPO/hooks/update'; $OTHER leave >/dev/null"
out="$(run 7 --squash)"; rc=$?
rm -f "$LEASE_REPO/hooks/update" "$REPO/.git/hooks/pre-push"
check_eq "#6032 (fixture) a run whose place in the shared line could not be removed still merges" "0 1" "$rc $(count gh-calls 'pr merge')"
check_eq "#6032 it gives up the shared turn once, never again as it exits" "1" "$(grep -c "Could not take #7 out of the line" <<< "$out")"
check_eq "#6032 and pushes nothing from the session's own checkout" "no" "$([ -e "$HOOK_RAN" ] && echo yes || echo no)"

fresh "$OLD" 0 "$GREEN"; other_fresh; printf '%s' "$DUT_ON" > "$ST/dut"
$OTHER take >/dev/null
line_refused
out="$(run 7 --squash)"; rc=$?
rm -f "$LEASE_REPO/hooks/update"
check_eq "#6018 (fixture) a run whose place in line cannot be written stops, merging nothing" "1 0" "$rc $(count gh-calls 'pr merge')"
check "#6018 it says the turn could not be read or written" "could not be read or written (try 1 of 3): its place in line for it could not be written" "$out"
check "#6018 and so does the sentence it stops with" "Stopped: the turn both Macs share to merge in acme/widget could not be read or written on 3 tries in a row" "$out"
check_not "#6018 and never that it could only not be read" "could not be read (" "$out"
check_not "#6018 nor in the stop" "could not be read on" "$out"

fresh "$OLD" 0 "$GREEN"; other_fresh; local_fresh; printf '%s' "$DUT_ON" > "$ST/dut"
$OTHER take >/dev/null; $LOCAL join; $LOCAL 3600
for i in $(seq 1 14); do on_sleep "$OTHER renew >/dev/null; $LOCAL 3600"; done
out="$(MWR_LINE_SECONDS=300 run 7 --squash)"; rc=$?
check_eq "#6018 (fixture) a run ran out of time behind one that waits for the turn both Macs share" "3 0" "$rc $(count gh-calls 'pr merge')"
check "#6018 its stop allows for that" "so the holder may still be waiting for the turn both Macs share, or be stuck, or the line is not working" "$out"
fresh "$OLD" 0 "$GREEN"; other_fresh
"$BIN/take-turn" acme/widget 9
out="$(MWR_LINE_SECONDS=300 run 7 --squash)"; rc=$?
check "#6018 behind a holder that never waited for it, the stop names the two causes it did" "so the holder is stuck or the line is not working" "$out"

echo; mwr_harness_result
