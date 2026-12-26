#!/usr/bin/env bash

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

HOOK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LIB="$HOOK_DIR/lib/shared-turn.sh"
. "$HOOK_DIR/lib/wall-yardstick.sh" || { echo "FAIL: $HOOK_DIR/lib/wall-yardstick.sh could not be read, so the timed rows have no yardstick"; printf 'SUITE-RESULT passed=0 failed=1\n'; exit 1; }
WORK="$(mktemp -d "${TMPDIR:-/tmp}/shared-turn-test.XXXXXX")"
WORK="$(cd "$WORK" && pwd -P)"
trap 'rm -rf "$WORK"' EXIT
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_PREFIX GIT_COMMON_DIR GIT_OBJECT_DIRECTORY \
  GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_QUARANTINE_PATH GIT_NAMESPACE GIT_CONFIG_PARAMETERS \
  GIT_CONFIG_COUNT
export GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL="$WORK/gitconfig"
printf '[init]\n\tdefaultBranch = main\n' > "$GIT_CONFIG_GLOBAL"
export SHARED_TURN_HOST=test-mac

passed=0; failed=0
fail(){ echo "  FAIL: $1"; failed=$((failed + 1)); }
pass(){ passed=$((passed + 1)); }
check_eq(){ if [ "$2" = "$3" ]; then pass; else fail "$1 (expected '$2', got '$3')"; fi; }
check_has(){ case "$3" in *"$2"*) pass ;; *) fail "$1 (expected to contain '$2', got '${3:0:400}')" ;; esac; }

echo "shared-turn: the turn to merge both Macs share (#5018 phase 4)"

[ -f "$LIB" ] || fail "lib/shared-turn.sh is missing, so every case below fails"

REMOTE="$WORK/github/acme/widget.git"
fresh_remote(){ rm -rf "$REMOTE"; git init -q --bare "$REMOTE"; rm -rf "$WORK/mac-a" "$WORK/mac-b" "$WORK/mac-c"; }
tip(){ git -C "$REMOTE" rev-parse -q --verify refs/merge-turn/lease 2>/dev/null || true; }
holder_of_tip(){ git -C "$REMOTE" cat-file commit "$(tip)" 2>/dev/null | sed -n 's/^holder //p'; }
mac(){
  local m="$1"; shift
  ( . "$LIB"
    st_open acme/widget "$REMOTE" "$WORK/mac-$m" || { echo "open: $ST_ERR"; exit 9; }
    st_load "$WORK/mac-$m/held" 2>/dev/null || true
    eval "$*"; rc=$?
    st_save "$WORK/mac-$m/held"
    st_close
    exit "$rc" )
}

echo "R1. two takers racing for a free turn never both hold it"
fresh_remote
mac a 'st_take 1000 "#1 from mac a" 600 3600'; check_eq "R1: a free turn is taken" "0" "$?"
check_eq "R1: the lease names its holder" "#1 from mac a" "$(holder_of_tip)"
mac b 'st_take 1000 "#2 from mac b" 600 3600'; check_eq "R1: a turn another holds is not taken" "1" "$?"
check_eq "R1: and the lease still names the first" "#1 from mac a" "$(holder_of_tip)"
out="$(mac b 'st_read 1000 3600; echo "$ST_HOLDER|$ST_HOST|$ST_TTL|$ST_EXPIRED|$ST_MINE"')"
check_eq "R1: a reader sees who holds it, on which Mac, its lease time, not lapsed, not its own" "#1 from mac a|test-mac|600||" "$out"
fresh_remote
mac b 'st_read 1000 0; echo "$ST_SHA" > "'"$WORK"'/b-read"'
mac a 'st_take 1000 "#1 from mac a" 600 3600' >/dev/null
out="$(mac b 'ST_MY_HOLDER="#2 from mac b"; ST_MY_TTL=600; ST_MY_SINCE=1000; ST_MY_KEY=k2; n="$(st__commit 1000)"; st__move "$(cat "'"$WORK"'/b-read")" "$n"; echo "rc=$?"')"
check_eq "R1: a push expecting the turn free after another took it is refused as lost" "rc=1" "$out"
check_eq "R1: and the first holder's lease stands" "#1 from mac a" "$(holder_of_tip)"
both=0; none=0; rounds=20
for i in $(seq 1 "$rounds"); do
  fresh_remote
  ( mac a 'st_take 1000 "#1 from mac a" 600 3600'; echo "$?" > "$WORK/race-a" ) &
  ( mac b 'st_take 1000 "#2 from mac b" 600 3600'; echo "$?" > "$WORK/race-b" ) &
  wait
  ra="$(cat "$WORK/race-a")"; rb="$(cat "$WORK/race-b")"; h="$(holder_of_tip)"
  if [ "$ra" = 0 ] && [ "$rb" = 0 ]; then both=$((both + 1)); fi
  if [ "$ra" != 0 ] && [ "$rb" != 0 ]; then none=$((none + 1)); fi
  if [ "$ra" = 0 ] && [ "$h" != "#1 from mac a" ]; then both=$((both + 1)); fi
  if [ "$rb" = 0 ] && [ "$h" != "#2 from mac b" ]; then both=$((both + 1)); fi
done
check_eq "R1: in $rounds races of two takers, none where both believed they held it" "0" "$both"
check_eq "R1: and none where neither took a free turn" "0" "$none"

echo "R2. a lease nobody renews ends by itself"
fresh_remote
mac a 'st_take 1000 "#1 from mac a" 600 3600' >/dev/null
mac b 'st_take 1000 "#2 from mac b" 600 3600'; check_eq "R2: seen at 1000, held" "1" "$?"
mac b 'st_take 1599 "#2 from mac b" 600 3600'; check_eq "R2: 599 s unchanged is not lapsed" "1" "$?"
out="$(mac b 'st_read 1599 3600; echo "$ST_SEEN_AT $ST_LAPSE_AT"')"
check_eq "R2: the reader's own first sight and the lapse it gives" "1000 1600" "$out"
mac b 'st_take 1600 "#2 from mac b" 600 3600'; check_eq "R2: 600 s unchanged has lapsed, and is taken over" "0" "$?"
check_eq "R2: the lease now names the taker" "#2 from mac b" "$(holder_of_tip)"
mac a 'st_renew 1601'; check_eq "R4: the old holder's renewal finds it is no longer its own" "1" "$?"
check_eq "R4: and leaves the new holder's lease alone" "#2 from mac b" "$(holder_of_tip)"
fresh_remote
mac a 'st_take 1000 "#1 from mac a" 600 3600' >/dev/null
mac b 'st_read 1000 0' >/dev/null
out="$(mac b 'st_read 1500 0; echo "$ST_SEEN_AT $ST_EXPIRED"')"
check_eq "R2: a later reader on the same Mac keeps the first sight" "1000 " "$out"
out="$(mac c 'st_read 1500 0; echo "$ST_SEEN_AT"')"
check_eq "R2: a reader on another Mac counts from its own first sight" "1500" "$out"
fresh_remote
mac a 'st_take 1000 "sync from mac a" 1800 3600' >/dev/null
mac b 'st_read 1000 0' >/dev/null
mac b 'st_take 2799 "#2" 600 3600'; check_eq "R2: a declared 1800 s is not lapsed at 1799" "1" "$?"
mac b 'st_take 2800 "#2" 600 3600'; check_eq "R2: and is at 1800" "0" "$?"
fresh_remote
mac a 'st_take 1000 "#1" 99999 0' >/dev/null
out="$(mac b 'st_read 1000 0; echo "$ST_TTL"')"
check_eq "R2: a lease time past the most is held to an hour" "3600" "$out"

echo "R3. a holder that keeps renewing keeps the turn, up to the hold bound"
fresh_remote
mac a 'st_take 1000 "#1 from mac a" 600 3600' >/dev/null
mac b 'st_read 1000 3600' >/dev/null
mac a 'st_renew 1300'; check_eq "R3: a renewal succeeds" "0" "$?"
mac b 'st_take 1650 "#2" 600 3600'; check_eq "R3: a renewed lease is not lapsed 650 s after it was taken" "1" "$?"
mac b 'st_take 2249 "#2" 600 3600'; check_eq "R3: nor 599 s after this Mac saw the renewal" "1" "$?"
fresh_remote
mac a 'st_take 1000 "#1 from mac a" 600 3600' >/dev/null
mac b 'st_read 1000 3600' >/dev/null
t=1000; while [ "$t" -lt 4500 ]; do t=$((t + 300)); mac a "st_renew $t" >/dev/null; mac b "st_read $t 3600" >/dev/null; done
mac b 'st_take 4599 "#2" 600 3600'; check_eq "R3: renewing for 3599 s keeps it" "1" "$?"
mac a 'st_renew 4600' >/dev/null
out="$(mac b 'st_read 4600 3600; echo "$ST_OVER|$ST_EXPIRED|$ST_KEY_AT"')"
check_eq "R3: held 3600 s by one holder is past the hold bound, though not lapsed" "1||1000" "$out"
mac b 'st_take 4600 "#2" 600 3600'; check_eq "R3: and a waiter passes it over" "0" "$?"
mac a 'st_renew 4601'; check_eq "R3: the holder passed over learns it at its renewal" "1" "$?"

echo "R7. the turn is given back only while it is still the holder's own"
fresh_remote
mac a 'st_take 1000 "#1" 600 3600' >/dev/null
mac a 'st_leave'; check_eq "R7: giving back the turn" "0" "$?"
check_eq "R7: removes the lease" "" "$(tip)"
mac b 'st_take 1001 "#2" 600 3600'; check_eq "R7: and the next taker holds it at once" "0" "$?"
fresh_remote
mac a 'st_take 1000 "#1" 600 3600' >/dev/null
mac b 'st_read 1000 0' >/dev/null
mac b 'st_take 1600 "#2" 600 3600' >/dev/null
mac a 'st_leave'; check_eq "R7: a holder taken over gives back nothing" "1" "$?"
check_eq "R7: and the new holder's lease stands" "#2" "$(holder_of_tip)"
mac a 'st_leave'; check_eq "R7: a run that holds nothing has nothing to give back" "0" "$?"

fresh_remote
mac a 'eval "real_move() $(declare -f st__move | tail -n +2)"; st__move(){ real_move "$@"; return 2; }; st_take 1000 "#1" 600 3600' >/dev/null; m1rc=$?
check_eq "m1: (fixture) the take was told it failed to write, though its push landed" "2 #1" "$m1rc $(holder_of_tip)"
mac a 'st_take 1001 "#1" 600 3600'; check_eq "m1: the next look recognizes the lease it made as its own" "0" "$?"
mac a 'st_renew 1002'; check_eq "m1: and renews it" "0" "$?"

fresh_remote
mac a 'st_take 1000 "#1" 600 3600' >/dev/null
mac a 'eval "real_move() $(declare -f st__move | tail -n +2)"; st__move(){ real_move "$@"; return 2; }; st_renew 1060' >/dev/null; s1rc=$?
check_eq "S1: (fixture) a renewal whose push landed was told it failed to write" "2" "$s1rc"
mac a 'st_renew 1120'; check_eq "S1: the next renewal finds the commit it made and renews it" "0" "$?"
mac b 'st_read 1130 0' >/dev/null
mac b 'st_take 1700 "#9" 600 3600'; check_eq "S1: and the other Mac still waits on the lease kept renewed" "1" "$?"
mac a 'st_leave'; check_eq "S1: which its holder gives back" "0" "$?"
fresh_remote
mac a 'eval "real_move() $(declare -f st__move | tail -n +2)"; st__move(){ real_move "$@"; return 2; }; st_take 1000 "#7" 600 3600' >/dev/null
n1out="$(mac a 'early(){ echo "early: $*"; exit 1; }; num_or_get(){ num_r="${1:-$2}"; }; say(){ printf "%s\n" "$*"; }; mins(){ echo "$1 s"; }; dur(){ echo "$1 s"; }
  slug=acme/widget; pr=7; TURN_HOLD=3600; st_close; . "$HOOK_DIR/lib/merge-shared-turn.sh"
  st_open acme/widget "$REMOTE" "$WORK/mac-a" && st_load "$WORK/mac-a/held"
  st_take 1010 "#7" 600 3600 && sh_took 1010')"
check_has "n1: the helper says its earlier take had reached GitHub" "could not confirm then, had reached GitHub" "$n1out"
case "$n1out" in *"Took the turn"*|*"past the"*) fail "n1: and never that it took the turn from itself (got '$n1out')" ;; *) pass ;; esac
fresh_remote
mac a 'eval "real_move() $(declare -f st__move | tail -n +2)"; st__move(){ real_move "$@"; return 2; }; st_take 1000 "#7" 600 3600' >/dev/null
leaveout="$(mac a 'early(){ echo "early: $*"; exit 1; }; num_or_get(){ num_r="${1:-$2}"; }; say(){ printf "%s\n" "$*"; }; mins(){ echo "$1 s"; }; dur(){ echo "$1 s"; }
  slug=acme/widget; pr=7; TURN_HOLD=3600; st_close; . "$HOOK_DIR/lib/merge-shared-turn.sh"
  st_open acme/widget "$REMOTE" "$WORK/mac-a" && st_load "$WORK/mac-a/held"; sh_on=on; sh_leave')"
check_eq "m2: a run stopping with a take that landed unconfirmed gives that lease back" "" "$(tip)"
check_has "m2: and says so" "Gave back the turn both Macs share" "$leaveout"
fresh_remote
mac a 'st__move(){ return 2; }; st_take 1000 "#7" 600 3600' >/dev/null
mac b 'st_take 1010 "#9" 600 3600' >/dev/null
leaveout="$(mac a 'early(){ echo "early: $*"; exit 1; }; num_or_get(){ num_r="${1:-$2}"; }; say(){ printf "%s\n" "$*"; }; mins(){ echo "$1 s"; }; dur(){ echo "$1 s"; }
  slug=acme/widget; pr=7; TURN_HOLD=3600; st_close; . "$HOOK_DIR/lib/merge-shared-turn.sh"
  st_open acme/widget "$REMOTE" "$WORK/mac-a" && st_load "$WORK/mac-a/held"; sh_on=on; sh_leave')"
check_eq "m2: one whose take never landed leaves the other holder's lease alone" "#9" "$(holder_of_tip)"
case "$leaveout" in *"Gave back"*) fail "m2: and never says it gave back a turn it did not hold (got '$leaveout')" ;; *) pass ;; esac
fresh_remote
raceout="$(mac a 'early(){ echo "early: $*"; exit 1; }; num_or_get(){ num_r="${1:-$2}"; }; say(){ printf "%s\n" "$*"; }; mins(){ echo "$1 s"; }; dur(){ echo "$1 s"; }
  slug=acme/widget; pr=7; head=abcdef0123; TURN_HOLD=3600; st_close; . "$HOOK_DIR/lib/merge-shared-turn.sh"
  sh_wait(){ printf "%s%s\n" "$1" "$2"; }; line_spare(){ :; }
  st_open acme/widget "$REMOTE" "$WORK/mac-a" || exit 9
  eval "real_move() $(declare -f st__move | tail -n +2)"; st__move(){ mac b "st_take 2000 \"#9\" 600 3600" >/dev/null; real_move "$@"; }
  st_take 2000 "#7" 600 3600; rc=$?; echo "rc $rc"; [ "$rc" -ne 1 ] || sh_waiting 2000')"
check_has "a: a take that loses the race for a free turn waits" "rc 1" "$raceout"
check_has "a: and names the holder that won it" "which #9 on test-mac holds" "$raceout"
case "$raceout" in *"stopped renewing"*) fail "a: and never calls a holder that just took it stalled (got '$raceout')" ;; *) pass ;; esac
fresh_remote
mac a 'st_take 1000 "#1" 600 3600' >/dev/null
mac a 'st__move(){ return 2; }; st_renew 1060' >/dev/null
mac a 'st_renew 1120'; check_eq "S1: after a renewal that never landed, the next renews the lease it holds" "0" "$?"

fresh_remote
mac a 'st_take 1000 "#1" 600 3600 && a="$ST_MY_SHA" && st_renew 1000 && [ "$ST_MY_SHA" != "$a" ] && [ "$(git ls-remote "$REMOTE" refs/merge-turn/lease | cut -f1)" = "$ST_MY_SHA" ]'
check_eq "R4: a renewal in the same second as the take writes a new lease commit" "0" "$?"

echo "R5. a lease that cannot be read or written is said, never read as free"
fresh_remote
rm -rf "$REMOTE"
out="$(mac a 'st_read 1000 0; echo "rc=$? $ST_ERR"')"
check_has "R5: a remote that cannot be reached is unread, not free" "rc=2" "$out"
check_has "R5: and says what git said" "git exited" "$out"
mac a 'st_take 1000 "#1" 600 3600' >/dev/null; check_eq "R5: nor taken" "2" "$?"
git init -q --bare "$REMOTE"
mac a 'st_take 1000 "#1" 600 3600' >/dev/null
mv "$REMOTE" "$REMOTE.away"
out="$(mac a 'st_renew 1100; echo "rc=$? $ST_MY_SHA"')"
check_has "R5: a renewal that cannot be written is a failure to write, not a loss" "rc=2 " "$out"
case "$out" in *"rc=2 "????????????????????????????????????????) pass ;; *) fail "R5: and the holder still believes the turn is its own ($out)" ;; esac
mv "$REMOTE.away" "$REMOTE"
printf '#!/bin/sh\nsleep 20\n' > "$WORK/hang.sh"; chmod +x "$WORK/hang.sh"
wall_begin shared-turn-hung-remote
out="$( . "$LIB"; SHARED_TURN_GIT_SECONDS=1; ST_GIT_SECONDS=1
  st_open acme/widget "ext::$WORK/hang.sh" "$WORK/mac-a" >/dev/null
  export GIT_CONFIG_PARAMETERS="'protocol.ext.allow=always'"; st_read 1000 0; echo "rc=$? $ST_ERR"; st_close )"
wall_within 5 20; took_rc=$?
check_has "R5: a remote that does not answer is unread" "rc=2" "$out"
check_has "R5: and names the bound" "did not answer within 1s" "$out"
if [ "$took_rc" = 0 ]; then pass; else fail "R5: the read was not stopped at its bound ($WALL_SAID)"; fi

echo "the times said are US Eastern"
out="$( . "$LIB"; st_et 1766422800 )"
check_has "st_et says ET" "ET" "$out"

echo
echo "passed: $passed, failed: $failed"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$passed" "$failed"
[ "$failed" -eq 0 ]
