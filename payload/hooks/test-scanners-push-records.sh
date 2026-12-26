#!/usr/bin/env bash
export GIT_ALLOW_PROTOCOL=file
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
H="$DIR/scanners-before-push.sh"
. "$DIR/lib/scanners-suite-harness.sh" || {
  echo "FAIL: $(basename "$0"): lib/scanners-suite-harness.sh is missing, so there are no fixtures or gate calls to run the cases with. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}


TREESTATE="$TMPROOT/tree-state"
treefire(){ SCANNERS_STATE_DIR="$TREESTATE" fire "$@"; }
R1910="$(mkrepo pertree)"; RAN1910="$TMPROOT/pertree-ran"
add_counting_scanner "$R1910" lambda "$RAN1910"; commit_all "$R1910"
git -C "$R1910" remote add origin "$(cd "$R1910" && pwd -P)"
W1910="$TMPROOT/pertree-wt"
git -C "$R1910" worktree add -q -b other "$W1910" >/dev/null 2>&1
echo "other" > "$W1910/other.txt"; commit_all "$W1910"
treefire "$R1910" "git push" >/dev/null
treefire "$W1910" "git push" >/dev/null
o1910="$(treefire "$R1910" "git push")"; c1910=$?
o1910w="$(treefire "$W1910" "git push")"; c1910w=$?
[ "$c1910" -eq 0 ] && [ "$c1910w" -eq 0 ] && [ "$(counted "$RAN1910")" = "2" ] \
  && grep -q 'had already passed' <<< "$o1910" && grep -q 'had already passed' <<< "$o1910w" \
  && check "#1910 two worktrees pushing different trees in turn keep each other's passes" ok \
  || check "#1910 two worktrees pushing different trees in turn keep each other's passes" "exits=$c1910,$c1910w lambda runs=$(counted "$RAN1910") out=$o1910"
R1910m="$(mkrepo pertreemerge)"; RAN1910m="$TMPROOT/pertreemerge-ran"
add_counting_scanner "$R1910m" mu "$RAN1910m"; commit_all "$R1910m"
git -C "$R1910m" remote add origin "$(cd "$R1910m" && pwd -P)"
W1910m="$TMPROOT/pertreemerge-wt"
git -C "$R1910m" worktree add -q --detach "$W1910m" HEAD >/dev/null 2>&1
echo "a" > "$R1910m/draft-a.txt"; echo "b" > "$W1910m/draft-b.txt"
treefire "$R1910m" "git push" >/dev/null
treefire "$W1910m" "git push" >/dev/null
o1910m="$(treefire "$R1910m" "git push")"; c1910m=$?
[ "$c1910m" -eq 0 ] && [ "$(counted "$RAN1910m")" = "2" ] && grep -q 'had already passed' <<< "$o1910m" \
  && check "#1910 a pass on one tree is merged into its record, beside another checkout's pass on it" ok \
  || check "#1910 a pass on one tree is merged into its record, beside another checkout's pass on it" "exit=$c1910m mu runs=$(counted "$RAN1910m") record: $(cat "$TREESTATE/$(fx_key "$R1910m")"/*.txt 2>/dev/null | tr '\n' ';')"
R1910l="$(mkrepo recordlock)"; RAN1910l="$TMPROOT/recordlock-ran"
add_counting_scanner "$R1910l" nu "$RAN1910l"; commit_all "$R1910l"
LOCK1910="$TMPROOT/recordlock-state"
_rec1910="$LOCK1910/$(fx_key "$R1910l")"; mkdir -p "$_rec1910"
printf '%s\n' "$$" > "$_rec1910/pidlock"
fire_stdout "$R1910l" "git push" "SCANNERS_STATE_DIR=$LOCK1910"
why1910l="$(hook_notice_verdict "$FS_OUT" 'The scanners that passed were not remembered, because another push held its lock')"
[ "$FS_RC" -eq 0 ] && [ -z "$(cat "$_rec1910"/*.txt 2>/dev/null)" ] && [ -z "$why1910l" ] \
  && check "#1910 the record is written only under its lock, and a pass that could not be written is said, as a systemMessage (#1931)" ok \
  || check "#1910 the record is written only under its lock, and a pass that could not be written is said, as a systemMessage (#1931)" "exit=$FS_RC record: $(cat "$_rec1910"/*.txt 2>/dev/null | tr '\n' ';') $why1910l"
rm -f "$_rec1910/pidlock"
SCANNERS_STATE_DIR="$LOCK1910" fire "$R1910l" "git push" >/dev/null
o1910l3="$(SCANNERS_STATE_DIR="$LOCK1910" fire "$R1910l" "git push")"; c1910l3=$?
[ "$c1910l3" -eq 0 ] && [ "$(counted "$RAN1910l")" = "2" ] && grep -q 'had already passed' <<< "$o1910l3" \
  && check "#1910 and once the lock is free the pass is remembered" ok \
  || check "#1910 and once the lock is free the pass is remembered" "exit=$c1910l3 nu runs=$(counted "$RAN1910l") out=$o1910l3"
_old1910="$TREESTATE/$(fx_key "$R1910")/0000000000000000000000000000000000000000.txt"
printf 'old line\n' > "$_old1910"; touch -t 202001010000 "$_old1910"
printf 'old layout\n' > "$TREESTATE/$(fx_key "$R1910").txt"
echo "again" > "$W1910/again.txt"; commit_all "$W1910"
treefire "$W1910" "git push" >/dev/null
[ ! -e "$_old1910" ] && [ ! -e "$TREESTATE/$(fx_key "$R1910").txt" ] \
  && [ -s "$TREESTATE/$(fx_key "$R1910")/$(git -C "$R1910" rev-parse 'HEAD^{tree}').txt" ] \
  && check "#1910 a record left a day ago, and the old single record, are removed; a recent one is kept" ok \
  || check "#1910 a record left a day ago, and the old single record, are removed; a recent one is kept" "left: $(ls "$TREESTATE" "$TREESTATE/$(fx_key "$R1910")" 2>/dev/null | tr '\n' ' ')"

R1910e="$(mkrepo trackededit)"; RAN1910e="$TMPROOT/trackededit-ran"
add_counting_scanner "$R1910e" xi "$RAN1910e"; printf 'one\n' > "$R1910e/tracked.sh"; commit_all "$R1910e"
treefire "$R1910e" "git push" >/dev/null
treefire "$R1910e" "git push" >/dev/null
_xi_control="$(counted "$RAN1910e")"
printf 'two\n' > "$R1910e/tracked.sh"
o1910e="$(treefire "$R1910e" "git push")"; c1910e=$?
_xi_edited="$(counted "$RAN1910e")"
treefire "$R1910e" "git push" >/dev/null
_xi_again="$(counted "$RAN1910e")"
[ "$_xi_control" = "1" ] && [ "$c1910e" -eq 0 ] && [ "$_xi_edited" = "2" ] && [ "$_xi_again" = "2" ] \
  && check "#1910 a tracked file edited after a pass makes the next push scan again, and that pass is then kept" ok \
  || check "#1910 a tracked file edited after a pass makes the next push scan again, and that pass is then kept" "xi runs: unchanged=$_xi_control edited=$_xi_edited again=$_xi_again exit=$c1910e out=$o1910e"
printf 'one\n' > "$R1910e/tracked.sh"
treefire "$R1910e" "git push" >/dev/null
_xi_back="$(counted "$RAN1910e")"
rm -f "$R1910e/tracked.sh"
treefire "$R1910e" "git push" >/dev/null
[ "$_xi_back" = "2" ] && [ "$(counted "$RAN1910e")" = "3" ] \
  && check "#1910 the key follows what is on disk: put back it skips, deleted it scans" ok \
  || check "#1910 the key follows what is on disk: put back it skips, deleted it scans" "xi runs: put back=$_xi_back deleted=$(counted "$RAN1910e")"

nokey_hooks(){
  mkdir -p "$1/lib"
  cp "$H" "$1/scanners-before-push.sh"
  python3 "$DIR/lib/install-hook-libs.py" "$DIR/lib" "$1/lib" push-scope.sh load-average.sh whole-number.sh work-names-messages.sh work-names.py dev-update-registry.js pid-lock.sh recorded-pid.sh repo-files.sh push-changes.sh suite-arms-check.sh || check "the install of the nokey hooks' helpers" "the install refused"
  [ "$2" = pidlock ] && rm -f "$1/lib/pid-lock.sh"
  [ "$2" = recorded ] && rm -f "$1/lib/recorded-pid.sh"
  if [ "$2" = listing ]; then
    cat > "$1/lib/repo-files.sh" <<EOF
#!/usr/bin/env bash
case "\$1" in --uncommitted|--changed) echo "repo-files: git could not list the files under \$2 that are not committed." >&2; exit 1 ;; esac
exec bash "$DIR/lib/repo-files.sh" "\$@"
EOF
  fi
}
NOKEY_MARKS="repo-files.sh --changed
lib/pid-lock.sh could not be loaded
lib/recorded-pid.sh could not be loaded
could not be made"
nokey_case(){
  local hooks="$TMPROOT/nokey-$1-hooks" repo hold out rc pid mark others="" t0 took late=""
  nokey_hooks "$hooks" "$2"
  repo="$(mkrepo "nokey$1")"; hold="$TMPROOT/hold-nokey-$1"; : > "$hold"
  add_held_scanner "$repo" "nk$1" "$hold" 0; commit_all "$repo"
  [ -z "${HELD_STARTS_LATE:-}" ] || late=", its scanner starting ${HELD_STARTS_LATE} seconds late"
  t0="$(date +%s)"
  out="$(H="$hooks/scanners-before-push.sh" SCANNERS_STATE_DIR="${4:-$TMPROOT/nokey-$1-state}" SCANNERS_BUDGET_SECONDS=40 \
         SCANNERS_BUDGET_ENDS_WHEN="$(budget_ready "$repo")" SCANNERS_BUDGET_ENDS_NOT_BEFORE=2 fire "$repo" "git push")"; rc=$?
  took=$(( $(date +%s) - t0 ))
  note_held "nk$1"
  pid="$(cat "$TMPROOT/nk$1.pid" 2>/dev/null)"
  while IFS= read -r mark; do
    case "$3" in *"$mark"*) continue ;; esac
    grep -q -F "$mark" <<< "$out" && others="$others [$mark]"
  done <<< "$NOKEY_MARKS"
  if [ "$rc" -eq 2 ] && [ -n "$pid" ] && hang_wait '! kill -0 "$pid" 2>/dev/null' \
     && grep -q 'stopped rather than left running' <<< "$out" && grep -q -F "$3" <<< "$out" \
     && grep -q 'a retry stops them' <<< "$out" && [ -z "$others" ] \
     && { [ -z "${4:-}" ] || grep -q -F "$4/runs/" <<< "$out"; } \
     && grep -q -E 'did not finish in ([2-9]|[1-3][0-9]) seconds and were stopped' <<< "$out"; then
    check "#1910 when a run cannot be left running ($2$late), it is stopped at the budget and the refusal says why, naming $3 and no other cause" ok
  else
    check "#1910 when a run cannot be left running ($2$late), it is stopped at the budget and the refusal says why, naming $3 and no other cause" "exit=$rc pid=${pid:-none} took=${took}s other causes named:${others:- none} out=$out"
  fi
  rm -f "$hold"
}
HELD_STARTS_LATE=3 nokey_case late pidlock 'lib/pid-lock.sh could not be loaded'
REE="$(mkrepo earlyend)"; add_held_scanner "$REE" eta "$TMPROOT/earlyend-never-held" 0; commit_all "$REE"
CLOCK2231="$TMPROOT/clock2231"; mkdir -p "$CLOCK2231"
printf '#!/bin/sh\n[ "$#" -eq 1 ] && [ "$1" = +%%s ] && { echo %s; exit 0; }\nexec /bin/date "$@"\n' "$(( $(date +%s) + 86400 ))" > "$CLOCK2231/date"
chmod +x "$CLOCK2231/date"
: > "$TMPROOT/earlyend-ready"
oEE1="$(PATH="$CLOCK2231:$PATH" HOOK_TESTS_RUNNING=1 HELD_STARTS_LATE=2 SCANNERS_STATE_DIR="$TMPROOT/earlyend-state" SCANNERS_BUDGET_SECONDS=20 \
        SCANNERS_BUDGET_ENDS_WHEN="$TMPROOT/earlyend-ready" fire "$REE" "git push")"; cEE1=$?
[ "$cEE1" -eq 2 ] && grep -q 'did not finish in' <<< "$oEE1" \
  && check "#2206 under the test marker, the early end is honoured and the budget ends once its file exists" ok \
  || check "#2206 under the test marker, the early end is honoured and the budget ends once its file exists" "exit=$cEE1 out=$oEE1"
hang_wait 'ls "$TMPROOT"/earlyend-state/runs/*/*/rc >/dev/null 2>&1'
: > "$TMPROOT/earlyend-ready"
oEE2="$(PATH="$CLOCK2231:$PATH" HOOK_TESTS_RUNNING= HELD_STARTS_LATE=2 SCANNERS_STATE_DIR="$TMPROOT/earlyend-state-unmarked" SCANNERS_BUDGET_SECONDS=20 \
         SCANNERS_BUDGET_ENDS_WHEN="$TMPROOT/earlyend-ready" fire "$REE" "git push")"; cEE2=$?
[ "$cEE2" -eq 0 ] \
  && check "#2231 outside a test run, the early end is ignored and the scanner gets its whole budget, whatever record of passes is named" ok \
  || check "#2231 outside a test run, the early end is ignored and the scanner gets its whole budget, whatever record of passes is named" "exit=$cEE2 out=$oEE2"
nokey_case listing listing 'repo-files.sh --changed'
nokey_case pidlock pidlock 'lib/pid-lock.sh could not be loaded'
nokey_case recorded recorded 'lib/recorded-pid.sh could not be loaded'
: > "$TMPROOT/nokey-notafolder"
nokey_case state state 'could not be made' "$TMPROOT/nokey-notafolder/state"

NK3357="$TMPROOT/nokey-3357-hooks"; nokey_hooks "$NK3357" pidlock
PSBIN="$TMPROOT/psbin"; mkdir -p "$PSBIN"
REALPS="$(command -v ps)"
cat > "$PSBIN/ps" <<EOF
#!/usr/bin/env bash
echo \$\$ >> "$TMPROOT/psshim.pids"
case " \$* " in *" etime= "*)
  asked="\${@: -1}"; verdict=child; n=0
  while [ "\$n" -lt 100 ]; do
    p=\$\$; found=""; hops=0
    while [ "\$hops" -lt 8 ]; do
      p="\$("$REALPS" -o ppid= -p "\$p" 2>/dev/null | tr -d ' ')"
      [ "\$p" -gt 1 ] 2>/dev/null || break
      [ "\$p" = "\$asked" ] && { found=1; break; }
      hops=\$((hops + 1))
    done
    [ -z "\$found" ] && { verdict=apart; break; }
    sleep 0.1; n=\$((n + 1))
  done
  echo "\$verdict" >> "$TMPROOT/psshim.age" ;;
esac
exec sleep 120
EOF
chmod +x "$PSBIN/ps"
R3357k="$(mkrepo hardstopnokey)"; HOLD3357k="$TMPROOT/hold3357k"; : > "$HOLD3357k"
add_held_scanner "$R3357k" lam3357 "$HOLD3357k" 0; commit_all "$R3357k"
TMP3357k="$TMPROOT/tmp3357k"; mkdir -p "$TMP3357k"
kill3357k="$(wall_deadline 50)"
_t0="$(date +%s)"
o3357k="$(TMPDIR="$TMP3357k" H="$NK3357/scanners-before-push.sh" PATH="$PSBIN:$PATH" SCANNERS_STATE_DIR="$TMPROOT/nokey-3357-state" \
           SCANNERS_BUDGET_SECONDS=20 SCANNERS_BUDGET_ENDS_WHEN="$(budget_ready "$R3357k")" SCANNERS_BUDGET_ENDS_NOT_BEFORE=2 \
           SCANNERS_STOP_GRACE_SECONDS=3 FIRE_DEADLINE="$kill3357k" FIRE_DEADLINE_LOG="$TMPROOT/hardstop-deadlines" \
           fire "$R3357k" "git push")"; c3357k=$?
_took3357k=$(( $(date +%s) - _t0 ))
echo "MEASURED #3357: a gate stuck stopping a run without a key, with a stop at 23 seconds, returned in ${_took3357k}s (exit $c3357k)"
note_held lam3357
_pid3357k="$(cat "$TMPROOT/lam3357.pid" 2>/dev/null)"
if [ "$c3357k" -eq 2 ] && [ -n "$_pid3357k" ] && hang_wait '! kill -0 "$_pid3357k" 2>/dev/null' \
   && grep -q 'were stopped too' <<< "$o3357k" && ! grep -q 'goes on in the background' <<< "$o3357k"; then
  check "#3357 a run without a key is stopped at the hard stop, and the refusal says so" ok
else
  check "#3357 a run without a key is stopped at the hard stop, and the refusal says so" "exit=$c3357k took=${_took3357k}s scanner pid=${_pid3357k:-none} left behind:$(gate_left "$TMP3357k") out=$o3357k"
fi
_age3357k="$(tr '\n' ' ' < "$TMPROOT/psshim.age" 2>/dev/null)"
[ "$_age3357k" = "apart " ] \
  && check "#3333 the reader of the gate's age is no child of the gate, so no wait of the gate's can be held by it" ok \
  || check "#3333 the reader of the gate's age is no child of the gate, so no wait of the gate's can be held by it" "the stand in for ps recorded: ${_age3357k:-nothing, so the gate never asked its age}"
rm -f "$HOLD3357k"
_pids3357="$(cat "$TMPROOT/psshim.pids" 2>/dev/null)"
while IFS= read -r _p; do [ -n "$_p" ] && kill -9 "$_p" 2>/dev/null; done <<PIDS
$_pids3357
PIDS

_lost3333="$(bash -c '
  trap ":" USR1; lost=0; cut=0; i=0
  while [ "$i" -lt 40 ]; do
    i=$((i + 1))
    perl -e "select(undef, undef, undef, 0.02); kill q(USR1), getppid; exit 7" </dev/null >/dev/null 2>&1 &
    t=$!
    wait "$t" 2>/dev/null; r1=$?
    wait "$t" 2>/dev/null; r2=$?
    [ "$r1" -gt 128 ] && { cut=$((cut + 1)); [ "$r2" -eq 127 ] && lost=$((lost + 1)); }
  done
  echo "$lost of $cut"' 2>/dev/null)"
echo "SUITE-NOTE bash ${BASH_VERSION%%(*} on $(uname -s) dropped the exit of ${_lost3333:-an unread number} children that signalled it and exited at once (#3333)"

scanners_harness_result
