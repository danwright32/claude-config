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

R1="$(mkrepo pass)"; add_scanner "$R1" alpha 0; add_plain "$R1" beta; commit_all "$R1"
o1="$(fire "$R1" "git push")"; c1=$?
[ "$c1" -eq 0 ] && check "a passing scanner lets the push through" ok \
                || check "a passing scanner lets the push through" "exit=$c1 out=$o1"

R2="$(mkrepo block)"; add_scanner "$R2" alpha 0; add_scanner "$R2" gamma 1; commit_all "$R2"
o2="$(fire "$R2" "git push")"; c2=$?
[ "$c2" -eq 2 ] && check "a failing scanner blocks the push" ok \
                || check "a failing scanner blocks the push" "exit=$c2 out=$o2"
grep -q 'gamma' <<< "$o2" \
  && check "and names the scanner that failed" ok || check "and names the scanner that failed" "out=$o2"
grep -q 'alpha' <<< "$o2" \
  && check "and does not accuse the one that passed" "it named alpha too: $o2" \
  || check "and does not accuse the one that passed" ok

o2s="$(fire "$R2/payload/hooks" "git push")"; c2s=$?
[ "$c2s" -eq 2 ] && check "#4050 a failing scanner blocks a push typed from a subfolder" ok \
                 || check "#4050 a failing scanner blocks a push typed from a subfolder" "exit=$c2s out=$o2s"
grep -q 'gamma' <<< "$o2s" \
  && check "#4050 and names the scanner that failed" ok || check "#4050 and names the scanner that failed" "out=$o2s"
printf '#!/usr/bin/env bash\necho new\n' > "$R2/payload/hooks/test-x.sh"
o2c="$(fire "$R2/payload/hooks" "git add test-x.sh && git commit -q -m suite && git push")"; c2c=$?
[ "$c2c" -eq 2 ] && grep -q -F "commits before it pushes" <<< "$o2c" \
  && check "#4050 a commit and push typed from a subfolder, adding a suite by a path written from it, is refused before the push" ok \
  || check "#4050 a commit and push typed from a subfolder, adding a suite by a path written from it, is refused before the push" "exit=$c2c out=$o2c"
rm -f "$R2/payload/hooks/test-x.sh"
. "$DIR/lib/test_push_hook_git.sh" || check "#4050 lib/test_push_hook_git.sh loads" "it is missing"
topless_git "$TMPROOT/topless-git" || check "#4050 the stand in for git is written" "it could not be"
o2t="$(PATH="$TMPROOT/topless-git:$PATH" fire "$R2" "git push")"; c2t=$?
[ "$c2t" -eq 0 ] && grep -q -F "git could not name the top of the repository" <<< "$o2t" \
  && check "#4050 a push in a work tree whose top git cannot name is let through, saying nothing was scanned" ok \
  || check "#4050 a push in a work tree whose top git cannot name is let through, saying nothing was scanned" "exit=$c2t out=$o2t"

grep -q 'plain beta ran' <<< "$o1" \
  && check "a suite that scans nothing is left alone" "it ran beta: $o1" \
  || check "a suite that scans nothing is left alone" ok

R3="$(mkrepo empty)"; add_plain "$R3" beta; commit_all "$R3"
o3="$(fire "$R3" "git push")"; c3=$?
[ "$c3" -eq 0 ] && check "no scanners does not block the push" ok \
                || check "no scanners does not block the push" "exit=$c3 out=$o3"
grep -qiE 'no scanner|found none|nothing to scan' <<< "$o3" \
  && check "but it says it found none rather than reporting a clean run" ok \
  || check "but it says it found none rather than reporting a clean run" "out=$o3"
fire_stdout "$R3" "git push"
why="$(hook_notice_verdict "$FS_OUT" 'found no scanner')"
[ "$FS_RC" -eq 0 ] && [ -z "$why" ] && check "#1906 and says so as a systemMessage" ok \
  || check "#1906 and says so as a systemMessage" "exit=$FS_RC $why"
fire_stdout "$R1" "git push"
why="$(hook_notice_verdict "$FS_OUT" 'nothing was scanned for this push. All [0-9]+ whole tree scan\(s\) had already passed')"
[ "$FS_RC" -eq 0 ] && [ -z "$why" ] && check "#1906 a push whose scans already passed says so, as a systemMessage" ok \
  || check "#1906 a push whose scans already passed says so, as a systemMessage" "exit=$FS_RC $why"
fire_stdout "$R3" "git push" SCANNERS_GATE_RUNNING=1
why="$(hook_notice_verdict "$FS_OUT" 'not gated again')"
[ "$FS_RC" -eq 0 ] && [ -z "$why" ] && check "#1906 a nested push says it was not gated, as a systemMessage" ok \
  || check "#1906 a nested push says it was not gated, as a systemMessage" "exit=$FS_RC $why"

R4="$TMPROOT/notours"; mkdir -p "$R4"; git -C "$R4" init -q
git -C "$R4" config user.email t@t; git -C "$R4" config user.name t
printf 'x\n' > "$R4/file"; commit_all "$R4"
o4="$(fire "$R4" "git push")"; c4=$?
[ "$c4" -eq 0 ] && [ -z "$o4" ] \
  && check "a repository without the marker is not touched" ok \
  || check "a repository without the marker is not touched" "exit=$c4 out=$o4"

o5="$(fire "$R2" "git status")"; c5=$?
[ "$c5" -eq 0 ] && [ -z "$o5" ] \
  && check "a command that is not a push is ignored" ok \
  || check "a command that is not a push is ignored" "exit=$c5 out=$o5"

LOCKSTATE="$TMPROOT/lockstate"
lockfire(){ HOOK_TESTS_RUNNING=1 SCANNERS_STATE_DIR="$LOCKSTATE" SCANNERS_SLEEP=true SCANNERS_LOCK_WAIT_SECONDS=6 SCANNERS_LOCK_POLL_SECONDS=2 fire "$@"; }

R30="$(mkrepo lockheld)"; add_scanner "$R30" alpha 0; add_locked_scanner "$R30" sigma 99 0; commit_all "$R30"
o30="$(lockfire "$R30" "git push")"; c30=$?
[ "$c30" -eq 2 ] && check "a scanner whose lock is held to the deadline still blocks the push" ok \
  || check "a scanner whose lock is held to the deadline still blocks the push" "exit=$c30 out=$o30"
grep -q 'another test run' <<< "$o30" \
  && check "and says another test run held the lock" ok || check "and says another test run held the lock" "out=$o30"
grep -q 'a scanner that reads the WHOLE repository fails' <<< "$o30" \
  && check "and never reports it as a failing scanner" "out=$o30" || check "and never reports it as a failing scanner" ok
grep -q 'sigma' <<< "$o30" \
  && check "and names the scanner that could not run" ok || check "and names the scanner that could not run" "out=$o30"
grep -q '6s' <<< "$o30" \
  && check "and names how long it waited" ok || check "and names how long it waited" "out=$o30"
[ "$(cat "$TMPROOT/sigma.tries" 2>/dev/null)" = "4" ] \
  && check "and it tried once, then once per poll until the deadline" ok \
  || check "and it tried once, then once per poll until the deadline" "tries=$(cat "$TMPROOT/sigma.tries" 2>/dev/null)"

R31="$(mkrepo lockfreed)"; add_scanner "$R31" alpha 0; add_locked_scanner "$R31" tau 1 0; commit_all "$R31"
o31="$(lockfire "$R31" "git push")"; c31=$?
[ "$c31" -eq 0 ] && check "a scanner whose lock frees inside the deadline runs and the push goes through" ok \
  || check "a scanner whose lock frees inside the deadline runs and the push goes through" "exit=$c31 out=$o31"

R32="$(mkrepo lockthenfail)"; add_locked_scanner "$R32" upsilon 1 1; commit_all "$R32"
o32="$(lockfire "$R32" "git push")"; c32=$?
[ "$c32" -eq 2 ] && grep -q 'a scanner that reads the WHOLE repository fails' <<< "$o32" && grep -q 'upsilon found something' <<< "$o32" \
  && check "a scanner that waits for the lock and then FAILS is reported as failing, with its detail" ok \
  || check "a scanner that waits for the lock and then FAILS is reported as failing, with its detail" "exit=$c32 out=$o32"

_slot_of(){ printf 'payload/hooks/test-%s.sh\n\n' "$1" | shasum -a 256 | awk '{ print substr($1, 1, 20) }'; }
_sigma_last="$(ls "$LOCKSTATE"/runs/*/"$(_slot_of sigma)-last" 2>/dev/null)"
_alpha_last="$(ls "$LOCKSTATE"/runs/*/"$(_slot_of alpha)-last" 2>/dev/null)"
[ -z "$_sigma_last" ] \
  && check "#2033 a run that only refused on the lock records no duration for its scanner" ok \
  || check "#2033 a run that only refused on the lock records no duration for its scanner" "recorded $(cat "$_sigma_last" 2>/dev/null)s in $_sigma_last"
[ -n "$_alpha_last" ] \
  && check "#2033 and a run that scanned still records one" ok \
  || check "#2033 and a run that scanned still records one" "nothing under $LOCKSTATE/runs"


SLEEPBIN="$TMPROOT/sleepbin"; mkdir -p "$SLEEPBIN"
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$1" >> "%s"\n' "$TMPROOT/path-sleeps" > "$SLEEPBIN/sleep"
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$1" >> "%s"\n' "$TMPROOT/decoy-sleeps" > "$TMPROOT/decoy-sleep"
chmod +x "$SLEEPBIN/sleep" "$TMPROOT/decoy-sleep"
sleep_case(){
  rm -f "$TMPROOT/path-sleeps" "$TMPROOT/decoy-sleeps"
  local r; r="$(mkrepo "locksleep$2")"; add_locked_scanner "$r" "chi$2" 1 0; commit_all "$r"
  o2399="$(HOOK_TESTS_RUNNING="$1" PATH="$SLEEPBIN:$PATH" SCANNERS_STATE_DIR="$TMPROOT/locksleep-state$2" \
           SCANNERS_SLEEP="$TMPROOT/decoy-sleep" SCANNERS_LOCK_WAIT_SECONDS=6 SCANNERS_LOCK_POLL_SECONDS=2 fire "$r" "git push")"; c2399=$?
}
for m in unset 0; do
  [ "$m" = unset ] && sleep_case "" "$m" || sleep_case "$m" "$m"
  [ "$c2399" -eq 0 ] \
    && check "#2399 outside a test run (marker $m) a scanner whose lock frees still runs and the push goes" ok \
    || check "#2399 outside a test run (marker $m) a scanner whose lock frees still runs and the push goes" "exit=$c2399 out=$o2399"
  [ ! -s "$TMPROOT/decoy-sleeps" ] \
    && check "#2399 outside a test run (marker $m) the sleep named in SCANNERS_SLEEP is never run" ok \
    || check "#2399 outside a test run (marker $m) the sleep named in SCANNERS_SLEEP is never run" "it ran for $(tr '\n' ' ' < "$TMPROOT/decoy-sleeps")"
  [ "$(cat "$TMPROOT/path-sleeps" 2>/dev/null)" = "2" ] \
    && check "#2399 outside a test run (marker $m) the sleep on the PATH waits the poll" ok \
    || check "#2399 outside a test run (marker $m) the sleep on the PATH waits the poll" "path sleeps: $(cat "$TMPROOT/path-sleeps" 2>/dev/null)"
done
sleep_case 1 marked
[ "$c2399" -eq 0 ] && [ "$(cat "$TMPROOT/decoy-sleeps" 2>/dev/null)" = "2" ] && [ ! -s "$TMPROOT/path-sleeps" ] \
  && check "#2399 control: under the test marker the sleep named in SCANNERS_SLEEP is the one run" ok \
  || check "#2399 control: under the test marker the sleep named in SCANNERS_SLEEP is the one run" "exit=$c2399 decoy=$(cat "$TMPROOT/decoy-sleeps" 2>/dev/null) path=$(cat "$TMPROOT/path-sleeps" 2>/dev/null) out=$o2399"

add_unmeasured_scanner(){
  cat > "$1/payload/hooks/test-$2.sh" <<EOF
#!/usr/bin/env bash
git ls-files '*.sh' >/dev/null
echo "scanner $2 ran"
[ $3 -eq 0 ] || echo "FAIL: scanner $2 found something"
echo "SUITE-UNMEASURED scanner $2 could not copy the tree: tar: payload/gone.txt: Cannot stat"
exit 3
EOF
  chmod +x "$1/payload/hooks/test-$2.sh"
}
R33="$(mkrepo unmeasured)"; add_scanner "$R33" alpha 0; add_unmeasured_scanner "$R33" omega 0; commit_all "$R33"
o33="$(fire "$R33" "git push")"; c33=$?
[ "$c33" -eq 2 ] && check "#1146 a scanner that could not read the tree still holds the push" ok \
  || check "#1146 a scanner that could not read the tree still holds the push" "exit=$c33 out=$o33"
grep -q 'a scanner that reads the WHOLE repository fails' <<< "$o33" \
  && check "#1146 and never reports it as a failing scanner" "out=$o33" || check "#1146 and never reports it as a failing scanner" ok
grep -q 'measured nothing' <<< "$o33" && grep -q "fault in this gate's own run" <<< "$o33" \
  && check "#1146 and says it measured nothing, as a fault in the gate's own run" ok \
  || check "#1146 and says it measured nothing, as a fault in the gate's own run" "out=$o33"
grep -q 'omega could not copy the tree: tar: payload/gone.txt: Cannot stat' <<< "$o33" \
  && check "#1146 and gives the scanner's own reason" ok || check "#1146 and gives the scanner's own reason" "out=$o33"
grep -q 'alpha' <<< "$o33" \
  && check "#1146 and does not name the scanner that passed" "out=$o33" || check "#1146 and does not name the scanner that passed" ok
R34="$(mkrepo unmeasuredandfail)"; add_scanner "$R34" gamma 1; add_unmeasured_scanner "$R34" omega 0; add_unmeasured_scanner "$R34" psi 1; commit_all "$R34"
o34="$(fire "$R34" "git push")"; c34=$?
[ "$c34" -eq 2 ] && grep -q 'a scanner that reads the WHOLE repository fails' <<< "$o34" \
  && check "#1146 a real failure beside an unmeasured scanner is still reported as failing" ok \
  || check "#1146 a real failure beside an unmeasured scanner is still reported as failing" "exit=$c34 out=$o34"
fail_part="$(sed -n '/WHOLE repository fails/,/measured nothing/p' <<< "$o34")"
grep -q 'gamma' <<< "$fail_part" && grep -q 'psi found something' <<< "$fail_part" && ! grep -q 'omega' <<< "$fail_part" \
  && check "#1146 and the failing part names the failures, a FAIL line outranking SUITE-UNMEASURED" ok \
  || check "#1146 and the failing part names the failures, a FAIL line outranking SUITE-UNMEASURED" "out=$o34"
grep -q 'omega could not copy the tree' <<< "$o34" && grep -q 'measured nothing' <<< "$o34" \
  && check "#1146 and the unmeasured one is named apart, with its reason" ok \
  || check "#1146 and the unmeasured one is named apart, with its reason" "out=$o34"

add_deadline_scanner(){
  cat > "$1/payload/hooks/test-$2.sh" <<EOF
#!/usr/bin/env bash
git ls-files '*.sh' >/dev/null
echo "scanner $2 ran"
[ $3 -eq 0 ] || echo "FAIL: scanner $2 found something"
echo "STOPPED, UNMEASURED: test-$2.sh ran past its own wall clock of 600s and was stopped, at a load average of 30.12 on 12 cores (1 of it this suite's own share), more than the machine has cores beyond that share (claude-config#1330)."
echo "  Run it again on its own on a quieter machine to judge it."
echo "SUITE-DEADLINE-UNMEASURED stopped at its 600s wall clock at a load average of 30.12 on 12 cores, more than the machine has cores beyond its own share of 1"
exit 124
EOF
  chmod +x "$1/payload/hooks/test-$2.sh"
}
R37="$(mkrepo deadlineunmeasured)"; add_scanner "$R37" alpha 0; add_deadline_scanner "$R37" chi 0; commit_all "$R37"
o37="$(fire "$R37" "git push")"; c37=$?
[ "$c37" -eq 2 ] && check "#1333 a scanner stopped at its deadline under load still holds the push" ok \
  || check "#1333 a scanner stopped at its deadline under load still holds the push" "exit=$c37 out=$o37"
if grep -q 'a scanner that reads the WHOLE repository fails' <<< "$o37" || grep -q 'exited 124' <<< "$o37"; then
  check "#1333 and is never reported as a failing scanner that exited 124" "out=$o37"
else
  check "#1333 and is never reported as a failing scanner that exited 124" ok
fi
grep -q 'measured nothing' <<< "$o37" && grep -q "fault in this gate's own run" <<< "$o37" \
  && check "#1333 and says it measured nothing, in the gate's own words" ok \
  || check "#1333 and says it measured nothing, in the gate's own words" "out=$o37"
grep -q '^stopped at its 600s wall clock at a load average of 30.12 on 12 cores, more than the machine has cores beyond its own share of 1$' <<< "$o37" \
  && check "#1333 and gives the reason whole, without the marker" ok \
  || check "#1333 and gives the reason whole, without the marker" "out=$o37"
grep -q 'retry the push when the machine is quieter' <<< "$o37" \
  && check "#1333 and says to retry on a quieter machine, the remedy for load" ok \
  || check "#1333 and says to retry on a quieter machine, the remedy for load" "out=$o37"
grep -q 'retry the push when the machine is quieter' <<< "$o33" \
  && check "#1333 and a scanner that could not read the tree is not told the machine was busy" "out=$o33" \
  || check "#1333 and a scanner that could not read the tree is not told the machine was busy" ok
printf '#!/bin/sh\necho 30.5\n' > "$TMPROOT/load-busy"; chmod +x "$TMPROOT/load-busy"
R39="$(mkrepo deadlinereal)"
cat > "$R39/payload/hooks/test-psi.sh" <<EOF
#!/usr/bin/env bash
. "$DIR/lib/suite-deadline.sh" || exit 1
suite_deadline_arm 60 || exit \$?
git ls-files '*.sh' >/dev/null
out="\$(sleep 30)"
echo "FAIL: scanner psi was never stopped"
EOF
chmod +x "$R39/payload/hooks/test-psi.sh"; commit_all "$R39"
o39="$(unset HOOK_TESTS_SLOTS
  export LOAD_AVERAGE_CMD="$TMPROOT/load-busy" LOAD_AVERAGE_CORES=12 \
    SUITE_WALL_STARTED=$(( $(date +%s) - 1000 )) SUITE_WALL_POLL=0.05
  fire "$R39" "git push")"; c39=$?
[ "$c39" -eq 2 ] && grep -q 'measured nothing' <<< "$o39" && grep -q '^stopped at its 60s wall clock at a load average of 30.5 on 12 cores' <<< "$o39" \
  && ! grep -q 'a scanner that reads the WHOLE repository fails' <<< "$o39" \
  && check "#1333 a scanner the real library stopped under load is held as measuring nothing, with its reason" ok \
  || check "#1333 a scanner the real library stopped under load is held as measuring nothing, with its reason" "exit=$c39 out=$o39"

add_slot_scanner(){
  cat > "$1/payload/hooks/test-$2.sh" <<EOF
#!/usr/bin/env bash
git ls-files '*.sh' >/dev/null
printf '%s' "\${HOOK_TESTS_SLOTS:-unset}" > "$TMPROOT/slots-$2"
exit 0
EOF
  chmod +x "$1/payload/hooks/test-$2.sh"
}
R40="$(mkrepo slots)"; add_slot_scanner "$R40" s1; add_slot_scanner "$R40" s2; add_slot_scanner "$R40" s3; commit_all "$R40"
o40="$(unset HOOK_TESTS_SLOTS; fire "$R40" "git push")"; c40=$?
[ "$c40" -eq 0 ] && [ "$(cat "$TMPROOT/slots-s1" "$TMPROOT/slots-s2" "$TMPROOT/slots-s3" 2>/dev/null)" = "333" ] \
  && check "#1333 each of three scanners run at once is handed a share of 3" ok \
  || check "#1333 each of three scanners run at once is handed a share of 3" "exit=$c40 handed=$(cat "$TMPROOT"/slots-s* 2>/dev/null) out=$o40"
printf '#!/bin/sh\necho 15\n' > "$TMPROOT/load-fifteen"; chmod +x "$TMPROOT/load-fifteen"
R41="$(mkrepo deadlinesiblings)"; cp "$R39/payload/hooks/test-psi.sh" "$R41/payload/hooks/test-psi.sh"
add_slot_scanner "$R41" t1; add_slot_scanner "$R41" t2; add_slot_scanner "$R41" t3; commit_all "$R41"
o41="$(unset HOOK_TESTS_SLOTS
  export LOAD_AVERAGE_CMD="$TMPROOT/load-fifteen" LOAD_AVERAGE_CORES=12 \
    SUITE_WALL_STARTED=$(( $(date +%s) - 1000 )) SUITE_WALL_POLL=0.05
  fire "$R41" "git push")"; c41=$?
[ "$c41" -eq 2 ] && grep -q 'a scanner that reads the WHOLE repository fails' <<< "$o41" && grep -q 'ran past its own wall clock of 60s' <<< "$o41" \
  && ! grep -q 'measured nothing' <<< "$o41" \
  && check "#1333 a stop whose load is the push's own scanners is a FAIL, not excused as a busy machine" ok \
  || check "#1333 a stop whose load is the push's own scanners is a FAIL, not excused as a busy machine" "exit=$c41 out=$o41"
R42="$(mkrepo deadlinealone)"; cp "$R39/payload/hooks/test-psi.sh" "$R42/payload/hooks/test-psi.sh"; commit_all "$R42"
o42="$(unset HOOK_TESTS_SLOTS
  export LOAD_AVERAGE_CMD="$TMPROOT/load-fifteen" LOAD_AVERAGE_CORES=12 \
    SUITE_WALL_STARTED=$(( $(date +%s) - 1000 )) SUITE_WALL_POLL=0.05
  fire "$R42" "git push")"; c42=$?
[ "$c42" -eq 2 ] && grep -q 'measured nothing' <<< "$o42" && grep -q 'load average of 15 on 12 cores' <<< "$o42" \
  && check "#1333 and the same stop alone at the same load is held as UNMEASURED" ok \
  || check "#1333 and the same stop alone at the same load is held as UNMEASURED" "exit=$c42 out=$o42"
R38="$(mkrepo deadlineafterfail)"; add_deadline_scanner "$R38" phi 1; commit_all "$R38"
o38="$(fire "$R38" "git push")"; c38=$?
[ "$c38" -eq 2 ] && grep -q 'a scanner that reads the WHOLE repository fails' <<< "$o38" && grep -q 'phi found something' <<< "$o38" \
  && check "#1333 a FAIL printed before the deadline stop is still reported as failing" ok \
  || check "#1333 a FAIL printed before the deadline stop is still reported as failing" "exit=$c38 out=$o38"
FAKEHOOKS="$TMPROOT/fakehooks"; mkdir -p "$FAKEHOOKS/lib"
cp "$H" "$FAKEHOOKS/scanners-before-push.sh"
python3 "$DIR/lib/install-hook-libs.py" "$DIR/lib" "$FAKEHOOKS/lib" push-scope.sh whole-number.sh work-names-messages.sh work-names.py dev-update-registry.js push-changes.sh suite-arms-check.sh || check "the install of the fake hooks' helpers" "the install refused"
cat > "$FAKEHOOKS/lib/repo-files.sh" <<EOF
#!/usr/bin/env bash
case "\$1" in --uncommitted|--changed) echo "repo-files: git could not list the files under \$2 that are not committed." >&2; exit 1 ;; esac
exec bash "$DIR/lib/repo-files.sh" "\$@"
EOF
R36="$(mkrepo uncommittedunread)"; add_scanner "$R36" alpha 0; commit_all "$R36"
UNREAD_STATE="$TMPROOT/unread-state"
o36="$(H="$FAKEHOOKS/scanners-before-push.sh" SCANNERS_STATE_DIR="$UNREAD_STATE" fire "$R36" "git push")"; c36=$?
[ "$c36" -eq 0 ] && grep -q 'reading an unknown number of uncommitted file(s)' <<< "$o36" \
  && check "#1146 an uncommitted listing that fails is counted as unknown, never as zero" ok \
  || check "#1146 an uncommitted listing that fails is counted as unknown, never as zero" "exit=$c36 out=$o36"
[ -z "$(ls -A "$UNREAD_STATE" 2>/dev/null | grep -v -x unkeyed)" ] \
  && check "#1146 and no pass is remembered while the uncommitted files went unread" ok \
  || check "#1146 and no pass is remembered while the uncommitted files went unread" "it wrote: $(cat "$UNREAD_STATE"/* 2>/dev/null)"

R35="$(mkrepo nofailline)"
printf '#!/usr/bin/env bash\ngit ls-files >/dev/null\necho "kappa broke: tar: x: Cannot stat" >&2\nexit 1\n' > "$R35/payload/hooks/test-kappa.sh"
commit_all "$R35"
o35="$(fire "$R35" "git push")"; c35=$?
[ "$c35" -eq 2 ] && grep -q 'a scanner that reads the WHOLE repository fails' <<< "$o35" && grep -q 'kappa broke: tar: x: Cannot stat' <<< "$o35" \
  && check "#1146 a scanner failing with no FAIL line shows the end of what it printed" ok \
  || check "#1146 a scanner failing with no FAIL line shows the end of what it printed" "exit=$c35 out=$o35"

o6="$(fire "$R2" "SKIP_SCANNERS_CHECK=1 git push")"; c6=$?
[ "$c6" -eq 0 ] \
  && check "the override lets a blocked push through" ok \
  || check "the override lets a blocked push through" "exit=$c6 out=$o6"
grep -qi 'SKIP_SCANNERS_CHECK' <<< "$o2" \
  && check "and the block names the override" ok || check "and the block names the override" "out=$o2"

R5="$(mkrepo fresh)"; add_scanner "$R5" delta 1; commit_all "$R5"
o7="$(fire "$R5" "git push")"; c7=$?
[ "$c7" -eq 2 ] && grep -q 'delta' <<< "$o7" \
  && check "a newly committed scanner is run like any other" ok \
  || check "a newly committed scanner is run like any other" "exit=$c7 out=$o7"

R7="$(mkrepo uncommitted)"; add_scanner "$R7" alpha 0; commit_all "$R7"
add_scanner "$R7" epsilon 1
o9="$(fire "$R7" "git push")"; c9=$?
[ "$c9" -eq 2 ] && grep -q 'epsilon' <<< "$o9" \
  && check "a scanner not yet committed is run like any other" ok \
  || check "a scanner not yet committed is run like any other" "exit=$c9 out=$o9"
grep -q 'a scanner that reads the WHOLE repository fails' <<< "$o9" && ! grep -q -i 'out of time' <<< "$o9" \
  && check "#4359 a failing scanner is still refused as a finding, with nothing about time" ok \
  || check "#4359 a failing scanner is still refused as a finding, with nothing about time" "out=$o9"

R8="$(mkrepo lister)"
printf '#!/usr/bin/env bash\nbash "$LIB/repo-files.sh" . >/dev/null\necho "scanner zeta ran"\nexit 1\n' > "$R8/payload/hooks/test-zeta.sh"
commit_all "$R8"
o10="$(fire "$R8" "git push")"; c10=$?
[ "$c10" -eq 2 ] && grep -q 'zeta' <<< "$o10" \
  && check "a scanner that lists through repo-files.sh is recognised" ok \
  || check "a scanner that lists through repo-files.sh is recognised" "exit=$c10 out=$o10"

grep -q '0 uncommitted' <<< "$o1" \
  && check "a clean tree's pass line says no uncommitted file was read" ok \
  || check "a clean tree's pass line says no uncommitted file was read" "out=$o1"
R9="$(mkrepo counted)"; add_scanner "$R9" alpha 0; commit_all "$R9"
printf 'x\n' > "$R9/draft.sh"; printf 'x\n' > "$R9/draft2.sh"
o11="$(fire "$R9" "git push")"; c11=$?
[ "$c11" -eq 0 ] && grep -q '2 uncommitted' <<< "$o11" \
  && check "and says how many it read when there are some" ok \
  || check "and says how many it read when there are some" "exit=$c11 out=$o11"
grep -q '2 uncommitted' <<< "$o9" \
  && check "and a block says it too, so a draft can be told from committed work" "out=$o9" \
  || { grep -q '1 uncommitted' <<< "$o9" \
       && check "and a block says it too, so a draft can be told from committed work" ok \
       || check "and a block says it too, so a draft can be told from committed work" "out=$o9"; }

R11="$(mkrepo mentions)"
printf '#!/usr/bin/env bash\n# written after %s went in\ngit ls-files >/dev/null\necho "scanner theta ran"\nexit 1\n' "$(basename "$H")" > "$R11/payload/hooks/test-theta.sh"
commit_all "$R11"
o12="$(fire "$R11" "git push")"; c12=$?
[ "$c12" -eq 2 ] && grep -q 'theta' <<< "$o12" \
  && check "a scanner that only mentions this gate in a comment is still run" ok \
  || check "a scanner that only mentions this gate in a comment is still run" "exit=$c12 out=$o12"

RMC="$(mkrepo markcode)"
printf '#!/usr/bin/env bash\n# the scan beside this one lists with lib/repo-files.sh\n  # and it used to ask: git ls-files\necho "quoted ran"\nexit 1\n' > "$RMC/payload/hooks/test-quoted.sh"
printf '#!/usr/bin/env bash\n# lists through lib/repo-files.sh\nbash "$LIB/repo-files.sh" . >/dev/null\necho "called ran"\nexit 0\n' > "$RMC/payload/hooks/test-called.sh"
commit_all "$RMC"
omc="$(fire "$RMC" "git push")"; cmc=$?
[ "$cmc" -eq 0 ] \
  && check "#3409 a suite that names the lister only in comments is not run before a push" ok \
  || check "#3409 a suite that names the lister only in comments is not run before a push" "exit=$cmc out=$omc"
printf '#!/usr/bin/env bash\ncount=0   # as git ls-files would count them\nexit 0\n' > "$RMC/payload/hooks/test-trailing.sh"
printf '#!/usr/bin/env bash\ncat > "$T/fake-git" <<FAKE\ncase "\\$1" in ls-files) exit 128 ;; esac\nFAKE\nexit 0\n' > "$RMC/payload/hooks/test-heredoc.sh"
printf '#!/usr/bin/env bash\necho "lib/repo-files.sh gave nothing, so nothing was read"\nexit 0\n' > "$RMC/payload/hooks/test-instring.sh"
printf '#!/usr/bin/env bash\nsep="\000"\ngit ls-files >/dev/null\nexit 0\n' > "$RMC/payload/hooks/test-nulbyte.sh"
# The one reading that leans the other way, said here so it is a decision somebody can see: a line
# beginning with a hash INSIDE a heredoc is read as a comment, exactly as the two other recognisers
# read it. In the shell, Python and awk the heredocs here hold, such a line is a comment too.
printf '#!/usr/bin/env bash\ncat > "$T/notes" <<NOTES\n# git ls-files\nNOTES\nexit 0\n' > "$RMC/payload/hooks/test-hashdoc.sh"
# A suite whose comment names the lister and whose code walks its checkout is a walker, run when a
# push changes a suite, and no longer a scanner every push runs.
printf '#!/usr/bin/env bash\n# git ls-files would miss the drafts\nROOT="$(bash "$DIR/lib/checkout-root.sh" "$DIR/..")"\npython3 -c "import os, sys; list(os.walk(sys.argv[1]))" "$ROOT"\nexit 0\n' > "$RMC/payload/hooks/test-walknote.sh"
# Inside a suite that runs by section, a section is picked by the same code lines: the first holds
# the globbed listing only in a comment, the second really makes it. The variable is written in two
# pieces so this suite's own text does not hold it.
printf '#!/usr/bin/env bash\nonly="${SECTION_%s:-}"\nsection "talks about a scan"\n# it used to run: git ls-files '"'"'*.sh'"'"'\nsection "really scans"\ngit ls-files '"'"'*.sh'"'"' >/dev/null\nexit 0\n' ONLY > "$RMC/payload/hooks/test-parts.sh"
# Whether a suite runs by section is read from its code lines too. A scanner whose comment names
# that variable was taken for one that runs by section, and with no section making a globbed
# listing it was neither listed nor run, while the floor went on counting it as selected.
printf '#!/usr/bin/env bash\n# not run by section: SECTION_%s is only named here\ngit ls-files >/dev/null\nexit 0\n' ONLY > "$RMC/payload/hooks/test-secnote.sh"
commit_all "$RMC"
_ml="$(printf '{"tool_name":"Bash","tool_input":{"command":"git push"},"cwd":"%s"}' "$RMC" | SCANNERS_LIST=1 bash "$H" 2>&1)"
grep -q 'test-quoted[.]sh' <<< "$_ml" \
  && check "#3409 and the listing does not name it, as a scanner or as anything else" "got=$_ml" \
  || check "#3409 and the listing does not name it, as a scanner or as anything else" ok
grep -q -x 'SUITE payload/hooks/test-called.sh' <<< "$_ml" \
  && check "#3409 a suite whose code calls the lister is still selected, a comment beside the call or not" ok \
  || check "#3409 a suite whose code calls the lister is still selected, a comment beside the call or not" "got=$_ml"
for _mb in "trailing:a comment after code on the same line" "heredoc:the body of a heredoc" "instring:a quoted string" "nulbyte:a real call in a file holding a NUL byte"; do
  grep -q -x "SUITE payload/hooks/test-${_mb%%:*}.sh" <<< "$_ml" \
    && check "#3409 the lister named in ${_mb#*:} selects the suite" ok \
    || check "#3409 the lister named in ${_mb#*:} selects the suite" "got=$_ml"
done
grep -q 'test-hashdoc[.]sh' <<< "$_ml" \
  && check "#3409 a line beginning with a hash inside a heredoc is read as a comment, as the other recognisers read it" "got=$_ml" \
  || check "#3409 a line beginning with a hash inside a heredoc is read as a comment, as the other recognisers read it" ok
[ "$(grep 'test-walknote[.]sh' <<< "$_ml")" = 'WHEN-A-SUITE-CHANGES payload/hooks/test-walknote.sh' ] \
  && check "#3409 a suite naming the lister in a comment and walking its checkout in code is a walker, not a scanner" ok \
  || check "#3409 a suite naming the lister in a comment and walking its checkout in code is a walker, not a scanner" "got=$_ml"
grep -q -x 'SECTION payload/hooks/test-parts.sh really scans' <<< "$_ml" \
  && check "#3409 a section whose code makes the globbed listing is selected" ok \
  || check "#3409 a section whose code makes the globbed listing is selected" "got=$_ml"
grep -q 'talks about a scan' <<< "$_ml" \
  && check "#3409 and a section that holds the listing only in a comment is not" "got=$_ml" \
  || check "#3409 and a section that holds the listing only in a comment is not" ok
grep -q -x 'SUITE payload/hooks/test-secnote.sh' <<< "$_ml" \
  && check "#3409 a scanner whose comment names the section variable is listed as a whole suite" ok \
  || check "#3409 a scanner whose comment names the section variable is listed as a whole suite" "got=$_ml"
# And on a real push, since the listing and the run decide it in two places: it fails when run.
RSN="$(mkrepo secnote)"
printf '#!/usr/bin/env bash\n# not run by section: SECTION_%s is only named here\ngit ls-files >/dev/null\necho "secnote ran"\nexit 1\n' ONLY > "$RSN/payload/hooks/test-secnote.sh"
commit_all "$RSN"
osn="$(fire "$RSN" "git push")"; csn=$?
[ "$csn" -eq 2 ] && grep -q 'secnote' <<< "$osn" \
  && check "#3409 and it is run whole before a push, so its failure blocks" ok \
  || check "#3409 and it is run whole before a push, so its failure blocks" "exit=$csn out=$osn"

# --- listing the selection runs NONE of it. It used to be read after every scanner had already
#     run, so asking what the gate covers cost exactly what the gate costs (L102).
R10="$(mkrepo listonly)"
printf '#!/usr/bin/env bash\ngit ls-files >/dev/null\n: > "%s/ran"\nexit 0\n' "$R10" > "$R10/payload/hooks/test-eta.sh"
commit_all "$R10"
_l="$(printf '{"tool_name":"Bash","tool_input":{"command":"git push"},"cwd":"%s"}' "$R10" | SCANNERS_LIST=1 bash "$H" 2>&1)"
[ ! -e "$R10/ran" ] && grep -q '^SUITE payload/hooks/test-eta.sh$' <<< "$_l" \
  && check "listing the selection names it without running it" ok \
  || check "listing the selection names it without running it" "ran=$( [ -e "$R10/ran" ] && echo yes || echo no) out=$_l"

scanners_harness_result
