#!/usr/bin/env bash
# Tests for the merge helper's part of the turn to merge that both Macs share (claude-config#5018,
# phase 4): lib/merge-shared-turn.sh, over lib/shared-turn.sh.
#
# The helper runs in lib/merge-when-ready-harness.sh's world. Its git sends every GitHub address to a
# folder of bare repositories, so the lease the helper pushes lands in a bare repository standing in
# for acme/widget on GitHub, which checks each conditioned push under its ref lock as GitHub does.
# The other Mac is played by other.sh below, the same library with a state folder of its own, run
# from the injected sleep's queued steps, so it takes, renews, takes over and gives back the turn at
# chosen moments of the injected clock. Nothing reaches the network (L2), and no wait is real (L290).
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
# other.sh <take|renew|steal|leave> [holder]: the other Mac, at the injected clock's time.
cat > "$WORKDIR/other.sh" <<EOS
#!/usr/bin/env bash
. "$DIR/lib/shared-turn.sh"
SHARED_TURN_HOST=other-mac
st_open acme/widget "$LEASE_REPO" "$WORKDIR/other-mac" || exit 9
st_load "$WORKDIR/other-mac/held" 2>/dev/null || true
now=\$(cat "$ST/clock")
case "\$1" in
  take) st_take "\$now" "\${2:-#9 from the other Mac}" 600 3600; rc=\$? ;;
  renew) st_renew "\$now"; rc=\$? ;;
  steal) st_read "\$now" 0; ST_MY_HOLDER="\${2:-#9 from the other Mac}"; ST_MY_TTL=600; ST_MY_SINCE="\$now"; ST_MY_KEY="stolen.\$now"
    n="\$(st__commit "\$now")"; st__move "\$ST_SHA" "\$n"; rc=\$?; [ "\$rc" -ne 0 ] || { ST_MY_SHA="\$n"; ST_RENEWED="\$now"; } ;;
  leave) st_leave; rc=\$? ;;
esac
printf '%s %s %s\n' "\$1" "\$now" "\$rc" >> "$ST/other-log"
st_save "$WORKDIR/other-mac/held"; st_close
exit "\$rc"
EOS
chmod +x "$WORKDIR/other.sh"
OTHER="bash $WORKDIR/other.sh"
other_fresh(){ rm -rf "$WORKDIR/other-mac"; }
on_sleep(){ printf '%s\n' "$@" >> "$ST/on-sleep"; }
first_merge_at(){ head -1 "$ST/merge-times" 2>/dev/null; }

# =================================================================================================
# S1. Where drafts do not wait for their turn, nothing changes (R8): no lease is read or written.
# =================================================================================================
fresh "$OLD" 0 "$GREEN"; other_fresh
out="$(run 7 --squash)"; rc=$?
check_eq "R8: with no drafts switch the helper merges as before" "0 1" "$rc $(count gh-calls 'pr merge')"
check_eq "R8: and never reads the lease" "no" "$([ -e "$MWR_SHARED_TURN_DIR/acme/widget/seen" ] && echo yes || echo no)"
check_not "R8: nor says anything of a turn both Macs share" "both Macs share" "$out"
fresh "$OLD" 0 "$GREEN"; other_fresh; printf '%s' '{"enabled": false}' > "$ST/dut"
out="$(run 7 --squash)"; rc=$?
check_eq "R8: switched off, the same" "0 1 no" "$rc $(count gh-calls 'pr merge') $([ -e "$MWR_SHARED_TURN_DIR/acme/widget/seen" ] && echo yes || echo no)"

# =================================================================================================
# S2. Switched on, with the turn free: taken before the merge, given back after it (R1, R7).
# =================================================================================================
fresh "$OLD" 0 "$GREEN"; other_fresh; printf '%s' "$DUT_ON" > "$ST/dut"
out="$(run 7 --squash)"; rc=$?
check_eq "R1: switched on, a free turn is taken and the pull request merges" "0 1" "$rc $(count gh-calls 'pr merge')"
check "R1: it says it took the turn both Macs share" "Took the turn both Macs share to merge in acme/widget" "$out"
took_line="$(grep -n 'Took the turn both Macs share' <<< "$out" | head -1 | cut -d: -f1)"
merge_line="$(grep -n 'Merging, pinned' <<< "$out" | head -1 | cut -d: -f1)"
check_eq "R1: taken before the merge" "yes" "$([ -n "$took_line" ] && [ -n "$merge_line" ] && [ "$took_line" -lt "$merge_line" ] && echo yes || echo no)"
check_eq "R7: and given back once merged" "" "$(lease_tip)"
check "R7: saying so" "Gave back the turn both Macs share to merge in acme/widget" "$out"

# =================================================================================================
# S3. Held by the other Mac, which stopped renewing (a Mac asleep): the helper waits, says who holds
#     it and when its lease lapses, says it has stopped renewing, and takes it over once it has (R2, R6).
# =================================================================================================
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

# =================================================================================================
# S4. Held by the other Mac, which keeps renewing: never taken over within its lease, however long it
#     works, and taken at once when it gives the turn back (R3, R6).
# =================================================================================================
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

# =================================================================================================
# S5. A lease that cannot be read stops the helper before it updates, marks ready or merges (R5).
# =================================================================================================
fresh "$OLD" 2 "$GREEN"; other_fresh; printf '%s' "$DUT_ON" > "$ST/dut"
mv "$LEASE_REPO" "$LEASE_REPO.away"
out="$(run 7 --squash)"; rc=$?
mv "$LEASE_REPO.away" "$LEASE_REPO"
check_eq "R5: an unreadable lease stops the run, updating, marking ready and merging nothing" "1 0 0 0" "$rc $(count gh-calls 'pr update-branch') $(count gh-calls 'pr ready') $(count gh-calls 'pr merge')"
check "R5: the stop says the turn both Macs share could not be read, and why" "Stopped: the turn both Macs share to merge in acme/widget could not be read" "$out"
check "R5: after a bounded number of tries" "3 tries" "$out"

# =================================================================================================
# S6. Taken over while it waited for its checks (its Mac slept): it learns so at its next renewal,
#     merges nothing while the other holds it, and merges once it holds it again (R4).
# =================================================================================================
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

# =================================================================================================
# S7. A run that stops gives the turn back, and a run taken over leaves the new holder's lease (R7).
# =================================================================================================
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

# =================================================================================================
# S8. The renewal just before the merge (R4, R5): the last guard against a merge without the lease.
# The other Mac takes the lease over, or GitHub stops taking pushes, while the last gate is asked.
# =================================================================================================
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

echo; mwr_harness_result
