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

# --- a repository with a passing scanner: the push goes through, and the gate says what it ran,
#     because a gate nobody can see the coverage of is one nobody can trust (L400, L557).
R1="$(mkrepo pass)"; add_scanner "$R1" alpha 0; add_plain "$R1" beta; commit_all "$R1"
o1="$(fire "$R1" "git push")"; c1=$?
[ "$c1" -eq 0 ] && check "a passing scanner lets the push through" ok \
                || check "a passing scanner lets the push through" "exit=$c1 out=$o1"

# --- a failing scanner blocks it, and says which one.
R2="$(mkrepo block)"; add_scanner "$R2" alpha 0; add_scanner "$R2" gamma 1; commit_all "$R2"
o2="$(fire "$R2" "git push")"; c2=$?
[ "$c2" -eq 2 ] && check "a failing scanner blocks the push" ok \
                || check "a failing scanner blocks the push" "exit=$c2 out=$o2"
grep -q 'gamma' <<< "$o2" \
  && check "and names the scanner that failed" ok || check "and names the scanner that failed" "out=$o2"
grep -q 'alpha' <<< "$o2" \
  && check "and does not accuse the one that passed" "it named alpha too: $o2" \
  || check "and does not accuse the one that passed" ok

# --- the same push typed from a subfolder is this repository's push too (claude-config#4050): the
#     marker is looked for at the top of the repository, not in the folder the command runs in.
o2s="$(fire "$R2/payload/hooks" "git push")"; c2s=$?
[ "$c2s" -eq 2 ] && check "#4050 a failing scanner blocks a push typed from a subfolder" ok \
                 || check "#4050 a failing scanner blocks a push typed from a subfolder" "exit=$c2s out=$o2s"
grep -q 'gamma' <<< "$o2s" \
  && check "#4050 and names the scanner that failed" ok || check "#4050 and names the scanner that failed" "out=$o2s"
# A commit and push typed there, adding a suite by a path written from that folder, is refused as it
# is at the top: the message of a commit the command has not made yet cannot be read. That refusal
# comes before the gate lists the push's files, so a path a git add names is never resolved by this
# gate; test-push-hooks-read-from-top.sh holds the gate to the folder it would be resolved in.
printf '#!/usr/bin/env bash\necho new\n' > "$R2/payload/hooks/test-x.sh"
o2c="$(fire "$R2/payload/hooks" "git add test-x.sh && git commit -q -m suite && git push")"; c2c=$?
[ "$c2c" -eq 2 ] && grep -q -F "commits before it pushes" <<< "$o2c" \
  && check "#4050 a commit and push typed from a subfolder, adding a suite by a path written from it, is refused before the push" ok \
  || check "#4050 a commit and push typed from a subfolder, adding a suite by a path written from it, is refused before the push" "exit=$c2c out=$o2c"
rm -f "$R2/payload/hooks/test-x.sh"
# A work tree whose top git cannot name: whether it is the repository whose scanners run cannot be
# told, so the push is let through and that is said. It read as some other repository, in silence.
. "$DIR/lib/test_push_hook_git.sh" || check "#4050 lib/test_push_hook_git.sh loads" "it is missing"
topless_git "$TMPROOT/topless-git" || check "#4050 the stand in for git is written" "it could not be"
o2t="$(PATH="$TMPROOT/topless-git:$PATH" fire "$R2" "git push")"; c2t=$?
[ "$c2t" -eq 0 ] && grep -q -F "git could not name the top of the repository" <<< "$o2t" \
  && check "#4050 a push in a work tree whose top git cannot name is let through, saying nothing was scanned" ok \
  || check "#4050 a push in a work tree whose top git cannot name is let through, saying nothing was scanned" "exit=$c2t out=$o2t"

# --- a suite that reads only its own fixtures is not a scanner and must not be run, or this gate
#     becomes the whole suite and costs what the whole suite costs.
grep -q 'plain beta ran' <<< "$o1" \
  && check "a suite that scans nothing is left alone" "it ran beta: $o1" \
  || check "a suite that scans nothing is left alone" ok

# --- a repository with the marker and NO scanners has measured nothing. It must say so rather
#     than pass silently, because reading nothing and reading everything green look identical
#     otherwise (L98).
R3="$(mkrepo empty)"; add_plain "$R3" beta; commit_all "$R3"
o3="$(fire "$R3" "git push")"; c3=$?
[ "$c3" -eq 0 ] && check "no scanners does not block the push" ok \
                || check "no scanners does not block the push" "exit=$c3 out=$o3"
grep -qiE 'no scanner|found none|nothing to scan' <<< "$o3" \
  && check "but it says it found none rather than reporting a clean run" ok \
  || check "but it says it found none rather than reporting a clean run" "out=$o3"
# ...and says it where the person sees it: Claude Code discards a PreToolUse hook's stderr on exit 0,
# so the notice is the systemMessage on stdout (claude-config#1906). stdout alone is read here.
fire_stdout "$R3" "git push"
why="$(hook_notice_verdict "$FS_OUT" 'found no scanner')"
[ "$FS_RC" -eq 0 ] && [ -z "$why" ] && check "#1906 and says so as a systemMessage" ok \
  || check "#1906 and says so as a systemMessage" "exit=$FS_RC $why"
# A passing push says what it covered (L400), which only reaches the person as a systemMessage. $R1
# already passed above and the gate remembers it, so this push is the one that says every scan had
# already passed on this tree: the coverage line of a remembered pass.
fire_stdout "$R1" "git push"
why="$(hook_notice_verdict "$FS_OUT" 'nothing was scanned for this push. All [0-9]+ whole tree scan\(s\) had already passed')"
[ "$FS_RC" -eq 0 ] && [ -z "$why" ] && check "#1906 a push whose scans already passed says so, as a systemMessage" ok \
  || check "#1906 a push whose scans already passed says so, as a systemMessage" "exit=$FS_RC $why"
# A push started underneath the gate is not gated again, and says so the same way.
fire_stdout "$R3" "git push" SCANNERS_GATE_RUNNING=1
why="$(hook_notice_verdict "$FS_OUT" 'not gated again')"
[ "$FS_RC" -eq 0 ] && [ -z "$why" ] && check "#1906 a nested push says it was not gated, as a systemMessage" ok \
  || check "#1906 a nested push says it was not gated, as a systemMessage" "exit=$FS_RC $why"

# --- a repository that is not this one is left entirely alone, with nothing to say about it.
R4="$TMPROOT/notours"; mkdir -p "$R4"; git -C "$R4" init -q
git -C "$R4" config user.email t@t; git -C "$R4" config user.name t
printf 'x\n' > "$R4/file"; commit_all "$R4"
o4="$(fire "$R4" "git push")"; c4=$?
[ "$c4" -eq 0 ] && [ -z "$o4" ] \
  && check "a repository without the marker is not touched" ok \
  || check "a repository without the marker is not touched" "exit=$c4 out=$o4"

# --- anything that is not a push is none of this hook's business.
o5="$(fire "$R2" "git status")"; c5=$?
[ "$c5" -eq 0 ] && [ -z "$o5" ] \
  && check "a command that is not a push is ignored" ok \
  || check "a command that is not a push is ignored" "exit=$c5 out=$o5"

# --- a scanner that never RAN because another suite run held its lock is not a failing scanner
#     (claude-config#642). Twice on 2026-10-04 the gate blocked with "a scanner that reads the
#     WHOLE repository fails" and an empty detail, when tests/test-claude-sync.sh had refused to
#     start; alone a minute later it passed 71/0. The gate now waits for the lock, holding its
#     place, to a named deadline (L1012), and if the lock is still held it says THAT (L11).
#     The fixture prints the suite's own refusal line and exits 5, as the suite does. The sleep is
#     injected, so no test waits for real (L524).
LOCKSTATE="$TMPROOT/lockstate"
# The injected sleep is honoured only under the test marker (claude-config#2399), so the cases that
# use it set the marker themselves rather than leaning on the export at the top.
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

# A run that only REFUSED on the lock scanned nothing, so its seconds are not the scanner's time
# (claude-config#2033). They were written over the scanner's last duration all the same, so on
# 2026-11-01 a refusal for time quoted "its last run took 2s" for a scan that takes 12 to 18. sigma
# above refused on every try, so nothing may be recorded for it, while alpha, which scanned, is.
_slot_of(){ printf 'payload/hooks/test-%s.sh\n\n' "$1" | shasum -a 256 | awk '{ print substr($1, 1, 20) }'; }
_sigma_last="$(ls "$LOCKSTATE"/runs/*/"$(_slot_of sigma)-last" 2>/dev/null)"
_alpha_last="$(ls "$LOCKSTATE"/runs/*/"$(_slot_of alpha)-last" 2>/dev/null)"
[ -z "$_sigma_last" ] \
  && check "#2033 a run that only refused on the lock records no duration for its scanner" ok \
  || check "#2033 a run that only refused on the lock records no duration for its scanner" "recorded $(cat "$_sigma_last" 2>/dev/null)s in $_sigma_last"
[ -n "$_alpha_last" ] \
  && check "#2033 and a run that scanned still records one" ok \
  || check "#2033 and a run that scanned still records one" "nothing under $LOCKSTATE/runs"

# The budget running out while a scanner waits its turn on the lock (claude-config#2033) is checked
# further down, after the held scanners, whose hold and budget file its stand in shares (#3541).

# The lock wait's sleep names a command the gate runs, so it is honoured only under the test marker
# (claude-config#2399, the class #2317 closed for the gate settings): outside a test run the sleep
# on the PATH runs, whatever SCANNERS_SLEEP says. A sleep put first on the PATH records its seconds
# and returns at once, and the setting names a decoy that does the same, so neither waits for real
# (L524). The scanner refuses on the lock once and then passes, so the gate sleeps exactly once.
SLEEPBIN="$TMPROOT/sleepbin"; mkdir -p "$SLEEPBIN"
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$1" >> "%s"\n' "$TMPROOT/path-sleeps" > "$SLEEPBIN/sleep"
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$1" >> "%s"\n' "$TMPROOT/decoy-sleeps" > "$TMPROOT/decoy-sleep"
chmod +x "$SLEEPBIN/sleep" "$TMPROOT/decoy-sleep"
sleep_case(){   # $1 = the marker  $2 = its label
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
# Control: under the marker the setting is the test's own, so the seam every case above uses works.
sleep_case 1 marked
[ "$c2399" -eq 0 ] && [ "$(cat "$TMPROOT/decoy-sleeps" 2>/dev/null)" = "2" ] && [ ! -s "$TMPROOT/path-sleeps" ] \
  && check "#2399 control: under the test marker the sleep named in SCANNERS_SLEEP is the one run" ok \
  || check "#2399 control: under the test marker the sleep named in SCANNERS_SLEEP is the one run" "exit=$c2399 decoy=$(cat "$TMPROOT/decoy-sleeps" 2>/dev/null) path=$(cat "$TMPROOT/path-sleeps" 2>/dev/null) out=$o2399"

# --- a scanner that RAN but could not read what it judges measured nothing, which is a fault in
#     this gate's run and not a finding about the push (claude-config#1146). On 2026-10-13 the
#     secret scan, run here, could not copy the tree it scans (a file listed and gone before tar
#     reached it), and the gate blocked with "a scanner that reads the WHOLE repository fails" over
#     "(0 files)". Such a scanner now prints SUITE-UNMEASURED with its reason and exits 3; the push
#     is still held, since nothing was checked, but the block says what happened, with the reason.
add_unmeasured_scanner(){   # $1 = repo  $2 = name  $3 = also print a FAIL line (1) or not (0)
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
# Beside a scanner that really failed, each is reported as what it is, and a scanner printing a
# FAIL line is judged by it even if it also said it could not measure something.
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

# --- a scanner STOPPED AT ITS DEADLINE on a machine busier than its cores measured nothing either
#     (claude-config#1333). Since #1330, lib/suite-deadline.sh says so in its own agreed line,
#     SUITE-DEADLINE-UNMEASURED, and exits 124 with no FAIL line. This gate matched only
#     SUITE-UNMEASURED, so such a scanner blocked the push under "exited 124 with no FAIL line" and
#     the tail of its output, a failure heading for a run that judged nothing (L11, L683). The push
#     is still held, since nothing was scanned; what changes is that the block says why. The lines
#     below are the ones the library prints, with figures of the 2026-10-18 run (load about 30 on 12).
add_deadline_scanner(){   # $1 = repo  $2 = name  $3 = also print a FAIL line first (1) or not (0)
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
# The gate's own sentence, never the scanner's, whose tail also says "quieter machine".
grep -q 'retry the push when the machine is quieter' <<< "$o37" \
  && check "#1333 and says to retry on a quieter machine, the remedy for load" ok \
  || check "#1333 and says to retry on a quieter machine, the remedy for load" "out=$o37"
grep -q 'retry the push when the machine is quieter' <<< "$o33" \
  && check "#1333 and a scanner that could not read the tree is not told the machine was busy" "out=$o33" \
  || check "#1333 and a scanner that could not read the tree is not told the machine was busy" ok
# The same, end to end through the REAL library rather than lines copied from it (L48): a scanner
# that arms lib/suite-deadline.sh, starts past its deadline (SUITE_WALL_STARTED, the library's own
# seam, L524) and blocks on a child, on a load SET through lib/load-average.sh's seams to the
# 2026-10-18 figures rather than read off whatever this Mac is doing (L290).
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

# --- each scanner is told its share of the machine, as run-all-tests.sh tells every suite
#     (claude-config#1333). The gate runs its scanners side by side and used to hand them no
#     HOOK_TESTS_SLOTS, so lib/suite-deadline.sh took a scanner's share as 1 and counted the
#     scanners this same push started beside it as load from elsewhere, which could excuse a stop as
#     a busy machine. Nothing bounds the gate's runs by a budget, so the share is every run in
#     flight at once. First what each one is handed: a scanner that records it.
add_slot_scanner(){   # $1 = repo  $2 = name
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
# Then what the share decides, through the real library: a load of 15 on 12 cores is busy for a
# suite whose own share is 1 (15 less 1 is more than 12) and not busy for one of four scanners run
# at once (15 less 4 is not). So the stop beside three siblings is the FAIL it is, and the push is
# held either way.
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
# The control, so the case above is the share at work and not a load the library never excuses:
# the same scanner alone, at the same load, is UNMEASURED.
R42="$(mkrepo deadlinealone)"; cp "$R39/payload/hooks/test-psi.sh" "$R42/payload/hooks/test-psi.sh"; commit_all "$R42"
o42="$(unset HOOK_TESTS_SLOTS
  export LOAD_AVERAGE_CMD="$TMPROOT/load-fifteen" LOAD_AVERAGE_CORES=12 \
    SUITE_WALL_STARTED=$(( $(date +%s) - 1000 )) SUITE_WALL_POLL=0.05
  fire "$R42" "git push")"; c42=$?
[ "$c42" -eq 2 ] && grep -q 'measured nothing' <<< "$o42" && grep -q 'load average of 15 on 12 cores' <<< "$o42" \
  && check "#1333 and the same stop alone at the same load is held as UNMEASURED" ok \
  || check "#1333 and the same stop alone at the same load is held as UNMEASURED" "exit=$c42 out=$o42"
# A FAIL line printed before the stop outranks the deadline line, as it does SUITE-UNMEASURED: a
# scanner that found something is judged by what it found.
R38="$(mkrepo deadlineafterfail)"; add_deadline_scanner "$R38" phi 1; commit_all "$R38"
o38="$(fire "$R38" "git push")"; c38=$?
[ "$c38" -eq 2 ] && grep -q 'a scanner that reads the WHOLE repository fails' <<< "$o38" && grep -q 'phi found something' <<< "$o38" \
  && check "#1333 a FAIL printed before the deadline stop is still reported as failing" ok \
  || check "#1333 a FAIL printed before the deadline stop is still reported as failing" "exit=$c38 out=$o38"
# The gate's OWN listing of the uncommitted files is the same kind of read: when it fails, the count
# is unknown, never zero, and with the uncommitted files unread there is no key a pass can be
# remembered on, or a later push would skip a scan over files nobody had read (#1146, L90). Run from
# a copy of the gate whose repo-files.sh refuses the listings of what is not committed, the count's
# and, since #1910, the key's, and nothing else.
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
# The record of runs without a key (#4809) is no pass, so its folder is left out of the look.
[ -z "$(ls -A "$UNREAD_STATE" 2>/dev/null | grep -v -x unkeyed)" ] \
  && check "#1146 and no pass is remembered while the uncommitted files went unread" ok \
  || check "#1146 and no pass is remembered while the uncommitted files went unread" "it wrote: $(cat "$UNREAD_STATE"/* 2>/dev/null)"

# A scanner that fails with no FAIL line and neither unmeasured line (SUITE-UNMEASURED, or
# SUITE-DEADLINE-UNMEASURED since #1333) is a failure, and its detail is the end of what it printed, never an empty one: the block over #642 had nothing under the name.
R35="$(mkrepo nofailline)"
printf '#!/usr/bin/env bash\ngit ls-files >/dev/null\necho "kappa broke: tar: x: Cannot stat" >&2\nexit 1\n' > "$R35/payload/hooks/test-kappa.sh"
commit_all "$R35"
o35="$(fire "$R35" "git push")"; c35=$?
[ "$c35" -eq 2 ] && grep -q 'a scanner that reads the WHOLE repository fails' <<< "$o35" && grep -q 'kappa broke: tar: x: Cannot stat' <<< "$o35" \
  && check "#1146 a scanner failing with no FAIL line shows the end of what it printed" ok \
  || check "#1146 a scanner failing with no FAIL line shows the end of what it printed" "exit=$c35 out=$o35"

# --- the override, which exists for the same one time reason as every other gate here.
o6="$(fire "$R2" "SKIP_SCANNERS_CHECK=1 git push")"; c6=$?
[ "$c6" -eq 0 ] \
  && check "the override lets a blocked push through" ok \
  || check "the override lets a blocked push through" "exit=$c6 out=$o6"
grep -qi 'SKIP_SCANNERS_CHECK' <<< "$o2" \
  && check "and the block names the override" ok || check "and the block names the override" "out=$o2"

# --- a scanner that is TRACKED but only just written is still run: a gate that enumerates from
#     what git tracked at some earlier moment cannot see the file being added, which is the file
#     most likely to be wrong (L456).
R5="$(mkrepo fresh)"; add_scanner "$R5" delta 1; commit_all "$R5"
o7="$(fire "$R5" "git push")"; c7=$?
[ "$c7" -eq 2 ] && grep -q 'delta' <<< "$o7" \
  && check "a newly committed scanner is run like any other" ok \
  || check "a newly committed scanner is run like any other" "exit=$c7 out=$o7"

# --- a scanner that has NOT been committed is run too (claude-config#522). The gate used to pick its
#     subjects from what git tracks, so a scanner just written was not run until the push after the
#     one that added it, and a file just written was not read by the scanners that did run (L456).
R7="$(mkrepo uncommitted)"; add_scanner "$R7" alpha 0; commit_all "$R7"
add_scanner "$R7" epsilon 1
o9="$(fire "$R7" "git push")"; c9=$?
[ "$c9" -eq 2 ] && grep -q 'epsilon' <<< "$o9" \
  && check "a scanner not yet committed is run like any other" ok \
  || check "a scanner not yet committed is run like any other" "exit=$c9 out=$o9"
# A failing scanner is refused as a finding, in a finding's words, with nothing about time
# (claude-config#4359).
grep -q 'a scanner that reads the WHOLE repository fails' <<< "$o9" && ! grep -q -i 'out of time' <<< "$o9" \
  && check "#4359 a failing scanner is still refused as a finding, with nothing about time" ok \
  || check "#4359 a failing scanner is still refused as a finding, with nothing about time" "out=$o9"

# --- a scanner that lists the repository through lib/repo-files.sh, the one way scanners here do
#     it now, is recognised as a scanner. Keyed only on the git command, the gate would stop seeing
#     every suite that was converted.
R8="$(mkrepo lister)"
printf '#!/usr/bin/env bash\nbash "$LIB/repo-files.sh" . >/dev/null\necho "scanner zeta ran"\nexit 1\n' > "$R8/payload/hooks/test-zeta.sh"
commit_all "$R8"
o10="$(fire "$R8" "git push")"; c10=$?
[ "$c10" -eq 2 ] && grep -q 'zeta' <<< "$o10" \
  && check "a scanner that lists through repo-files.sh is recognised" ok \
  || check "a scanner that lists through repo-files.sh is recognised" "exit=$c10 out=$o10"

# --- and it says how many uncommitted files it read, because none and some are different
#     situations that a bare pass line would make look the same.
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

# --- a scanner whose COMMENT mentions this gate is still one of its subjects. Only a suite whose
#     code names the gate drives it; a mention in prose used to drop the scanner silently.
R11="$(mkrepo mentions)"
printf '#!/usr/bin/env bash\n# written after %s went in\ngit ls-files >/dev/null\necho "scanner theta ran"\nexit 1\n' "$(basename "$H")" > "$R11/payload/hooks/test-theta.sh"
commit_all "$R11"
o12="$(fire "$R11" "git push")"; c12=$?
[ "$c12" -eq 2 ] && grep -q 'theta' <<< "$o12" \
  && check "a scanner that only mentions this gate in a comment is still run" ok \
  || check "a scanner that only mentions this gate in a comment is still run" "exit=$c12 out=$o12"

# --- THE MARK IS READ FROM A SUITE'S CODE LINES, never from a comment (claude-config#3409). The gate
#     read the lister's name anywhere in a suite's text, so one comment quoting another suite's
#     command put a suite that lists nothing on every push (claude-config#3270), while the walker
#     rule and the exclusion above already read code lines only. A code line is what those two call
#     one: a line that does not begin, after any blanks, with a hash.
#
#     On a real push first. The quoted suite fails if it is run, and names the lister only in
#     comments, one of them indented; the called suite passes and really lists.
RMC="$(mkrepo markcode)"
printf '#!/usr/bin/env bash\n# the scan beside this one lists with lib/repo-files.sh\n  # and it used to ask: git ls-files\necho "quoted ran"\nexit 1\n' > "$RMC/payload/hooks/test-quoted.sh"
printf '#!/usr/bin/env bash\n# lists through lib/repo-files.sh\nbash "$LIB/repo-files.sh" . >/dev/null\necho "called ran"\nexit 0\n' > "$RMC/payload/hooks/test-called.sh"
commit_all "$RMC"
omc="$(fire "$RMC" "git push")"; cmc=$?
[ "$cmc" -eq 0 ] \
  && check "#3409 a suite that names the lister only in comments is not run before a push" ok \
  || check "#3409 a suite that names the lister only in comments is not run before a push" "exit=$cmc out=$omc"
# Every boundary, read from the listing, which runs none of them. Whatever is not plainly a comment
# line SELECTS the suite, because a scanner that is missed says nothing and one run needlessly costs
# seconds: a comment after code on the same line, the body of a heredoc, a quoted string, and a file
# holding a byte grep takes for binary (a NUL makes this Mac's grep print one line saying the file
# matched in place of its lines, L329, measured 2026-11-22, so the code lines are read as text).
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
