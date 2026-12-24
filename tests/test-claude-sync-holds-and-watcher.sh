#!/usr/bin/env bash
export GIT_ALLOW_PROTOCOL=file
set -uo pipefail
_suite_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
. "$_suite_root/payload/hooks/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?
. "$_suite_root/tests/claude-sync-suite-alone.sh" || {
  echo "FAIL: $(basename "$0"): tests/claude-sync-suite-alone.sh is missing, so this suite cannot run its checks. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
SCRIPT="$_suite_root/claude-sync"
export SCRIPT

section "== a held suite's output is kept, and a standing hold is said once (claude-config#3176, #3179) =="
# #3176. The gate removed the file a suite's output was captured in whatever the verdict was, so a
# suite judged red left nothing behind but the word fail in .send-suite-verdicts, and the hold said
# "Run it to see why", which helps only when a hand run fails too. On 2026-11-17 a suite was red in
# the watcher on every run and green by hand on every run (#3175), and the cause had to be measured.
# #3179. That day the watcher wrote the same hold to its log 227 times, and notified each time, for
# one held file whose inputs never changed: the once per run guard covers one run, and each watcher
# pass is a new run. The suite here fails, passes or stalls as the mode file says.
# The hook suite switch is cleared in each of this section's own claude-sync calls instead.
SYNC_NO_SEND_TESTS=0
KOB="$WORK/keptout-bare.git"; git init -q --bare "$KOB"
KOR="$WORK/keptout-repo"; git clone -q "$KOB" "$KOR"
KOH="$WORK/keptout-home"; mkdir -p "$KOH/hooks"
echo '{"hooks":{}}' > "$KOH/settings.json"
printf '# rules\n' > "$KOH/CLAUDE.md"
KOMODE="$WORK/keptout-mode"; KOMARK="$WORK/keptout-stalled"; KOPID="$WORK/keptout-stall.pid"
KOKEPT="$KOR/.send-suite-output/test-ko.sh.log"
printf 'fail one\n' > "$KOMODE"
printf '#!/usr/bin/env bash\necho ko one\n' > "$KOH/hooks/ko.sh"
cat > "$KOH/hooks/test-ko.sh" <<EOS
#!/usr/bin/env bash
# covers ko.sh
m="\$(cat '$KOMODE')"
case "\$m" in
  fail*) echo "KO-DIAG \$m"; echo "SUITE-RESULT passed=0 failed=1"; exit 1 ;;
  stall) echo "KO-STALL printed before the deadline"; sleep 40 & echo \$! > '$KOPID'; : > '$KOMARK'; wait; exit 0 ;;
esac
echo "SUITE-RESULT passed=1 failed=0"
EOS
# The deadline's clock stands still until the stalled suite has printed, then jumps past it, so the
# stop comes after the output it must keep and never races it (L290).
KOCLOCK="$WORK/keptout-clock"
printf '#!/usr/bin/env bash\nif [ -e %s ]; then echo 1000; else echo 0; fi\n' "'$KOMARK'" > "$KOCLOCK"
chmod +x "$KOCLOCK"
KOREC="$WORK/keptout-notify.rec"; KON="$WORK/keptout-notifier"; : > "$KOREC"
cat > "$KON" <<EOS
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "$KOREC"
EOS
chmod +x "$KON"
KONOW=1900000000
ko_send(){   # the watcher's send, with any extra assignments given -> its output
  env -u SYNC_NO_SEND_TESTS -u SYNC_NO_HOOK_TESTS CLAUDE_HOME="$KOH" SYNC_REPO="$KOR" SYNC_IN_WATCH=1 \
    SYNC_NO_NOTIFY=0 SYNC_NOTIFIER="$KON" SYNC_SEND_HOLD_NOW="$KONOW" "$@" bash "$SCRIPT" send 2>&1 || true
}
ko_notes(){ grep -c 'held back' "$KOREC" 2>/dev/null || true; }

out_ko1="$(ko_send)"
dbg "#3176 watcher send with a red suite: $out_ko1"
check "#3176 the fixture's suite failed and its hook was held back (else the checks below prove nothing)" \
  "line_has \"\$out_ko1\" 'NOT publishing' 'test-ko\\.sh fails here' && [ ! -e '$KOR/payload/hooks/ko.sh' ]"
check "#3176 what the failed suite printed is kept" "grep -q 'KO-DIAG fail one' '$KOKEPT'"
check "#3176 and the hold names where, on the same line as the suite" \
  "line_has \"\$out_ko1\" 'NOT publishing' 'test-ko\\.sh fails here' '\\.send-suite-output/test-ko\\.sh\\.log'"
check "#3179 the hold was notified once" "[ \"\$(ko_notes)\" = 1 ]"
check "#3179 and recorded as told in the clone's own state" "grep -q 'test-ko' '$KOR/.send-holds-told'"

out_ko2="$(ko_send)"
dbg "#3179 the next watcher pass, nothing changed: $out_ko2"
check "#3179 the next pass reused the verdict and still held the hook (else the next checks prove nothing)" \
  "line_has \"\$out_ko2\" 'reused the remembered verdict' '1 suite' && grep -q '^SEND-OUTCOME withheld ' <<< \"\$out_ko2\" && [ ! -e '$KOR/payload/hooks/ko.sh' ]"
check "#3179 a watcher pass whose hold has not changed does not say it again" "out_lacks \"\$out_ko2\" 'NOT publishing'"
check "#3179 nor notify it again" "[ \"\$(ko_notes)\" = 1 ]"

# A send a person runs answers them, so it is told what holds its edits whatever the watcher said.
out_ko3="$(env -u SYNC_NO_SEND_TESTS -u SYNC_NO_HOOK_TESTS CLAUDE_HOME="$KOH" SYNC_REPO="$KOR" \
  SYNC_NO_NOTIFY=1 bash "$SCRIPT" send 2>&1 || true)"
dbg "#3179 a typed send over the standing hold: $out_ko3"
check "#3179 a send a person runs is still told the standing hold" \
  "line_has \"\$out_ko3\" 'NOT publishing' 'test-ko\\.sh fails here'"
check "#3176 and a reused verdict still names the output of the run that reached it" \
  "line_has \"\$out_ko3\" 'NOT publishing' '\\.send-suite-output/test-ko\\.sh\\.log' && grep -q 'KO-DIAG fail one' '$KOKEPT'"

# A hold nobody acts on is said again once a day, so it is never silenced for good (L523).
out_ko4="$(KONOW=$(( KONOW + 86399 )); ko_send)"
check "#3179 a hold standing for less than a day stays quiet" "out_lacks \"\$out_ko4\" 'NOT publishing'"
KONOW=$(( KONOW + 86400 ))
out_ko5="$(ko_send)"
dbg "#3179 a day later: $out_ko5"
check "#3179 a hold still standing a day after it was said is said again" \
  "line_has \"\$out_ko5\" 'NOT publishing' 'test-ko\\.sh fails here'"
check "#3179 and notified again" "[ \"\$(ko_notes)\" = 2 ]"
out_ko6="$(KONOW=$(( KONOW + 1 )); ko_send)"
check "#3179 and is then quiet for another day" "out_lacks \"\$out_ko6\" 'NOT publishing'"

# New inputs are a new measurement: a fix tried and still red is news.
printf 'fail two\n' > "$KOMODE"
printf '#!/usr/bin/env bash\necho ko two\n' > "$KOH/hooks/ko.sh"
out_ko7="$(ko_send)"
dbg "#3179 the held hook edited and still red: $out_ko7"
check "#3179 a hold whose inputs changed is said again" \
  "line_has \"\$out_ko7\" 'NOT publishing' 'test-ko\\.sh fails here'"
check "#3176 and the kept output is the new run's, replacing the old one" \
  "grep -q 'KO-DIAG fail two' '$KOKEPT' && ! grep -q 'KO-DIAG fail one' '$KOKEPT'"

# A suite stopped at its deadline keeps what it printed before it was stopped.
printf 'stall\n' > "$KOMODE"
printf '#!/usr/bin/env bash\necho ko three\n' > "$KOH/hooks/ko.sh"
out_ko8="$(ko_send SYNC_TEST_SUITE_CLOCK="$KOCLOCK" SYNC_SEND_TESTS_TIMEOUT=30 SYNC_POLL_INTERVAL=0.1)"
dbg "#3176 a suite stopped at its deadline: $out_ko8"
ko_p="$(cat "$KOPID" 2>/dev/null)"
case "$ko_p" in ''|*[!0-9]*) ;; *) case "$(ps -o command= -p "$ko_p" 2>/dev/null)" in *'sleep 40'*) kill -9 "$ko_p" 2>/dev/null ;; esac ;; esac
check "#3176 the fixture's suite was stopped at its deadline (else the next check proves nothing)" \
  "line_has \"\$out_ko8\" 'NOT publishing' 'test-ko\\.sh did not finish within SYNC_SEND_TESTS_TIMEOUT'"
check "#3176 what a suite stopped at its deadline printed is kept, and the hold names where" \
  "grep -q 'KO-STALL printed before the deadline' '$KOKEPT' && line_has \"\$out_ko8\" 'did not finish' '\\.send-suite-output/test-ko\\.sh\\.log'"

# The hold clears: said once, and the kept output goes with it.
printf 'pass\n' > "$KOMODE"
printf '#!/usr/bin/env bash\necho ko four\n' > "$KOH/hooks/ko.sh"
out_ko9="$(ko_send)"
dbg "#3179 the suite passes: $out_ko9"
ko_pub="$(git -C "$KOB" show HEAD:payload/hooks/ko.sh 2>/dev/null || true)"
check "#3179 the hook goes out once its suite passes (else the next checks prove nothing)" \
  "case \"\$ko_pub\" in *'ko four'*) true ;; *) false ;; esac"
check "#3179 a hold that clears says so, naming the files and the suite" \
  "line_has \"\$out_ko9\" 'no longer holding back' 'ko\\.sh' 'test-ko\\.sh passes here now'"
check "#3176 and a green verdict removes the kept output" "[ ! -e '$KOKEPT' ]"
check "#3179 and the record of told holds no longer names the suite" \
  "! grep -q 'test-ko' '$KOR/.send-holds-told' 2>/dev/null"
# Judged green again, so a hold cleared but still remembered would be said to clear again.
printf '#!/usr/bin/env bash\necho ko five\n' > "$KOH/hooks/ko.sh"
out_ko10="$(ko_send)"
dbg "#3179 the suite passes again: $out_ko10"
check "#3179 and a later pass that judges the suite green again says nothing more about it" \
  "line_has \"\$out_ko10\" 'ran 1 suite' 'covering' && out_lacks \"\$out_ko10\" 'no longer holding back|NOT publishing'"

# Both are this Mac's own bookkeeping and never travel. Asserted against the SHIPPED .gitignore, since
# the fixtures here have none.
_KOGI="$(dirname "$SCRIPT")/.gitignore"
check "#3176 #3179 the shipped gitignore covers the kept output and the record of told holds" \
  "grep -qx '\\.send-suite-output/' '$_KOGI' && grep -qx '\\.send-holds-told' '$_KOGI'"
SYNC_NO_SEND_TESTS=1


section "== a burst of edits is one send, and a session can hold the watcher off (#262) =="
# Two costs with one cause: the watcher commits and pushes on every fswatch event. It takes the
# commit message out of a session's hands (twice on 2026-09-02 a change was written up with its
# reasoning and the watcher had already committed the same files as "sync from <host>", so
# `git commit` found a clean tree and the explanation survives only in code comments), and it
# cancels CI (six consecutive commits on 2026-09-02, five runs cancelled by cancel-in-progress,
# one survivor, so during active work there is no build signal at all).
#
# The debounce is measured through the watch loop's own send step rather than through a real
# do_send, because what is under test is the SHAPE of the loop: how many times it acts on a burst.
WT="$WORK/watch-debounce"; mkdir -p "$WT"
WT_FS="$WT/fake-fswatch"; WT_HITS="$WT/hits"
# A burst: one event, then four more that arrive WHILE the first send is being handled. That
# separation is what makes this a test of the drain rather than of end-of-input, because with all
# five already sitting in the pipe a loop with no debounce at all would read them together.
#
# It waits on the CONDITION (the first send has happened, so the loop is now in its drain window)
# rather than on a fixed pause. A `sleep 0.3` here would have been a bet that the machine gets
# round to the send inside the drain window, which is a bet about load, and it is judged hardest
# exactly when the machine is busiest (L290).
# The path is baked in when this is WRITTEN (claude-config#341). It is a separate process, so it
# used to read the name from the environment, which meant exporting it, and an export made in a
# section is inherited by every section after it in the same worker. Removing that export without
# this left the loop below comparing against an empty name, which is always true, so it spun for
# ever: the export was load bearing in a way nothing said out loud.
cat > "$WT_FS" <<FSEOF
#!/usr/bin/env bash
echo one
# Poll granularity, not a wait for a duration: the loop below ends the moment the send lands.
while [ ! -s "$WT_HITS" ]; do sleep 0.02; done
echo two
echo three
echo four
echo five
FSEOF
chmod +x "$WT_FS"
WT_HOME="$WT/home"; mkdir -p "$WT_HOME/hooks"
: > "$WT_HITS"
SYNC_FSWATCH="$WT_FS" SYNC_WATCH_SEND="printf 'x\n' >> '$WT_HITS'" \
  CLAUDE_HOME="$WT_HOME" SYNC_REPO="$WORK/watch-repo-unused" SYNC_NO_NOTIFY=1 \
  bash "$SCRIPT" watch >/dev/null 2>&1 || true
wt_burst="$(grep -c . "$WT_HITS" 2>/dev/null || true)"
dbg "#262 sends for a five event burst: $wt_burst"
# One send for the event that woke the loop, and ONE more covering everything that arrived while
# it was running. Never five, and never one: dropping the drained events would lose the last edit,
# which is a worse defect than the one being fixed (L368).
check "#262 a five event burst becomes two sends, not five" "[ \"\$wt_burst\" = '2' ]"

# The control. A debounce that costs an extra send on every single event has moved the cost rather
# than removed it, and the count above cannot tell that apart from a working drain.
cat > "$WT_FS" <<'FSEOF'
#!/usr/bin/env bash
echo only
FSEOF
chmod +x "$WT_FS"
: > "$WT_HITS"
SYNC_FSWATCH="$WT_FS" SYNC_WATCH_SEND="printf 'x\n' >> '$WT_HITS'" \
  CLAUDE_HOME="$WT_HOME" SYNC_REPO="$WORK/watch-repo-unused" SYNC_NO_NOTIFY=1 \
  bash "$SCRIPT" watch >/dev/null 2>&1 || true
check "#262 a single event is still exactly one send" \
  "[ \"\$(grep -c . '$WT_HITS' 2>/dev/null || true)\" = '1' ]"

# ---- the hold ----
# The marker lives outside every clone on purpose: the watcher runs from a different clone than the
# one a session works in, so a file inside either of them reaches only itself.
HOLD="$WT/hold-marker"
HRB="$WORK/hold-bare.git"; git init -q --bare "$HRB"
HRR="$WORK/hold-repo"; git clone -q "$HRB" "$HRR"
HRH="$WORK/hold-home"; mkdir -p "$HRH/hooks"
echo '{"hooks":{}}' > "$HRH/settings.json"
printf '# held rules\n' > "$HRH/CLAUDE.md"
# Through `env`, so a caller can add its OWN assignment in front of the command. A bare "$@" runs
# a leading VAR=1 as a command name rather than as an assignment, which fails silently enough to
# look like the behaviour under test: the send never runs, nothing is committed, and the check
# that nothing was committed passes for the wrong reason (L159).
hold_env(){ CLAUDE_HOME="$HRH" SYNC_REPO="$HRR" SYNC_HOLD_FILE="$HOLD" SYNC_NO_NOTIFY=1 SYNC_NO_SEND_TESTS=1 env "$@"; }
out_262h="$(hold_env bash "$SCRIPT" hold 5 "committing by hand" 2>&1)"
dbg "#262 hold: $out_262h"
check "#262 hold writes a marker" "[ -f '$HOLD' ]"
check "#262 and says how long it lasts" \
  "case \"\$out_262h\" in *minute*) true ;; *) false ;; esac"

out_262w="$(hold_env SYNC_IN_WATCH=1 bash "$SCRIPT" send 2>&1)"
dbg "#262 watcher send while held: $out_262w"
check "#262 the watcher does not commit while a hold is in force" \
  "[ -z \"\$(git -C '$HRR' log --oneline 2>/dev/null)\" ]"
check "#262 and it says why, naming how to lift it" \
  "case \"\$out_262w\" in *release*) true ;; *) false ;; esac"

# A hold silences the AUTOMATIC send only. A person who asks for one explicitly is not the thing
# being held off, and a command that refuses the person who set the hold is a dead control (L109).
out_262e="$(hold_env bash "$SCRIPT" send 2>&1)"
dbg "#262 explicit send while held: $out_262e"
check "#262 an explicit send is not blocked by the hold" \
  "[ -n \"\$(git -C '$HRR' log --oneline 2>/dev/null)\" ]"

# Captured, then matched. `status | grep -q` is a short-circuiting consumer under pipefail, so the
# producer is killed and the pipeline reports a failure that never happened (L183).
out_262s="$(hold_env bash "$SCRIPT" status 2>&1)"
check "#262 status reports the hold while it is live" \
  "case \"\$out_262s\" in *'watcher hold'*) true ;; *) false ;; esac"
out_262r="$(hold_env bash "$SCRIPT" release 2>&1)"
check "#262 release clears the marker" "[ ! -f '$HOLD' ]"

# An expiry, and it has to fail OPEN: a hold that outlives the session that took it silently stops
# the sync, which is the failure #196 exists to make visible, and a suppression set by hand needs
# an expiry and somewhere visible to be listed (L523).
printf '%s %s %s hand written and long expired\n' "$(( $(date +%s) - 60 ))" "$(( $(date +%s) - 3600 ))" "somehost" > "$HOLD"
printf '# held rules again\n' > "$HRH/CLAUDE.md"
out_262x="$(hold_env SYNC_IN_WATCH=1 bash "$SCRIPT" send 2>&1)"
dbg "#262 watcher send with an expired hold: $out_262x"
check "#262 an expired hold is cleared" "[ ! -f '$HOLD' ]"
check "#262 and the watcher sends again" \
  "grep -q 'held rules again' '$HRR/payload/CLAUDE.md'"
check "#262 and it says the hold expired rather than staying silent" \
  "case \"\$out_262x\" in *expired*) true ;; *) false ;; esac"

# A marker nothing can read is neither "no hold" nor "held for ever". Reading it as a hold stops
# the sync until somebody finds the file; reading it as absent hides that somebody meant to stop it.
printf 'this is not a marker\n' > "$HOLD"
printf '# held rules a third time\n' > "$HRH/CLAUDE.md"
out_262u="$(hold_env SYNC_IN_WATCH=1 bash "$SCRIPT" send 2>&1)"
dbg "#262 watcher send with an unreadable hold: $out_262u"
check "#262 an unreadable hold marker is cleared rather than obeyed" "[ ! -f '$HOLD' ]"
check "#262 and it is reported in its own words, not as an expiry" \
  "case \"\$out_262u\" in *'could not be read'*) true ;; *) false ;; esac"


section "== a hold reports only a pause that is actually in force (#1854) =="
# On 2026-10-28 `claude-sync hold 90` printed "Watcher held off for 2 hours", a release ten minutes
# later found no hold at all, and in between the watcher published a half built skill to main. The
# person read the success line and believed the watcher was paused. So the line is now earned: hold
# writes its record, reads it back as the watcher will, and says it is in force only when it is,
# with an exit code that agrees. And it says the length it was asked for, not a rounding of it.
H54="$WORK/h1854"; mkdir -p "$H54/home/hooks"
echo '{"hooks":{}}' > "$H54/home/settings.json"
git init -q --bare "$H54/bare.git"; git clone -q "$H54/bare.git" "$H54/repo" 2>/dev/null
H54_HOLD="$H54/hold-marker"
h54_env(){ CLAUDE_HOME="$H54/home" SYNC_REPO="$H54/repo" SYNC_HOLD_FILE="$H54_HOLD" SYNC_NO_NOTIFY=1 SYNC_NO_SEND_TESTS=1 env "$@"; }

# The length, said exactly. Rounded to the nearest hour, `hold 90` was the "2 hours" printed on 2026-10-28.
DW54_FN="$WORK/h1854-duration.sh"
sed -n '/^duration_in_words(){/,/^}/p' "$SCRIPT" > "$DW54_FN"
dw54(){ fn_drive '. "$1"; duration_in_words "$2" "$3"' "$DW54_FN" "$1" "${2:-}"; }
check "#1854 an exact length of 90 minutes is 1 hour 30 minutes" "[ \"\$(dw54 5400 exact)\" = '1 hour 30 minutes' ]"
check "#1854 and a part minute left counts as a whole one, never as none" "[ \"\$(dw54 5399 exact)\" = '1 hour 30 minutes' ]"
check "#1854 and a whole number of hours says no minutes" "[ \"\$(dw54 7200 exact)\" = '2 hours' ]"
check "#1854 and under an hour is minutes alone" "[ \"\$(dw54 300 exact)\" = '5 minutes' ]"
check "#1854 and a few seconds is one minute" "[ \"\$(dw54 30 exact)\" = '1 minute' ]"
check "#1854 and the rounded form other messages use is unchanged" "[ \"\$(dw54 5400)\" = '2 hours' ]"

out_54h=""; rc_54h=0
out_54h="$(h54_env bash "$SCRIPT" hold 90 "building the nudge skill" 2>&1)" || rc_54h=$?
dbg "#1854 hold 90: rc=$rc_54h $out_54h"
check "#1854 hold 90 succeeds" "[ '$rc_54h' = 0 ]"
check "#1854 and says 1 hour 30 minutes" "line_has \"\$out_54h\" 'Watcher held off for 1 hour 30 minutes' 'building the nudge skill'"
check "#1854 and never 2 hours" "case \"\$out_54h\" in *'2 hours'*) false ;; *) true ;; esac"
check "#1854 and leaves no half written copy beside the record" \
  "[ -z \"\$(find '$H54' -maxdepth 1 -name 'hold-marker?*' 2>/dev/null)\" ]"
out_54s="$(h54_env bash "$SCRIPT" status 2>&1 || true)"
check "#1854 status reads the same record and says the same length" \
  "line_has \"\$out_54s\" 'watcher hold' '1 hour 30 minutes' 'building the nudge skill'"

# A SHORTER renewal must not cut the hold short: that is a hold somebody was promised being lifted
# early, with nothing said. A renewal is --extend under the same label, because that is the same
# hold (#2452, #2468); the same label without --extend is refused, which the #2452 section tests.
until_54a="$(awk 'NR==1{print $1}' "$H54_HOLD" 2>/dev/null)"
out_54k=""; rc_54k=0
out_54k="$(h54_env bash "$SCRIPT" hold --extend 5 "building the nudge skill" 2>&1)" || rc_54k=$?
dbg "#1854 shorter hold over a longer one: rc=$rc_54k $out_54k"
check "#1854 a shorter renewal of a longer hold succeeds" "[ '$rc_54k' = 0 ]"
check "#1854 and keeps the longer hold's expiry" "[ \"\$(awk 'NR==1{print \$1}' '$H54_HOLD')\" = '$until_54a' ]"
check "#1854 and says it kept the longer one, naming it" \
  "line_has \"\$out_54k\" 'already' 'building the nudge skill'"

# Release says WHICH hold it lifted, so a session lifting a hold another session took sees that.
out_54r="$(h54_env bash "$SCRIPT" release 2>&1)"
check "#1854 release clears the record" "[ ! -e '$H54_HOLD' ]"
check "#1854 and names the hold it lifted" "line_has \"\$out_54r\" 'released' 'building the nudge skill'"
out_54n="$(h54_env bash "$SCRIPT" release 2>&1)"
check "#1854 a release with nothing held still says so" "line_has \"\$out_54n\" 'No watcher hold' 'nothing was released'"

# THE FAILURE PATHS. A record that cannot be written, and one that does not read back, must each
# end with no success line and a non-zero exit, because a person reads the line and not the code.
out_54w=""; rc_54w=0
out_54w="$(CLAUDE_HOME="$H54/home" SYNC_REPO="$H54/repo" SYNC_HOLD_FILE="$H54/no-such-dir/hold" SYNC_NO_NOTIFY=1 bash "$SCRIPT" hold 90 "unwritable" 2>&1)" || rc_54w=$?
dbg "#1854 unwritable record: rc=$rc_54w $out_54w"
check "#1854 a record that cannot be written fails" "[ '$rc_54w' != 0 ]"
check "#1854 and prints no success line" "case \"\$out_54w\" in *'held off'*) false ;; *) true ;; esac"
check "#1854 and says the watcher is not held" "line_has \"\$out_54w\" 'no hold was taken' 'NOT held'"

# Written somewhere that swallows it: /dev/null takes the write and reads back as nothing. Today's
# code printed success over exactly this.
out_54d=""; rc_54d=0
out_54d="$(CLAUDE_HOME="$H54/home" SYNC_REPO="$H54/repo" SYNC_HOLD_FILE=/dev/null SYNC_NO_NOTIFY=1 bash "$SCRIPT" hold 90 "swallowed" 2>&1)" || rc_54d=$?
dbg "#1854 swallowed record: rc=$rc_54d $out_54d"
check "#1854 a record that is not there afterwards fails" "[ '$rc_54d' != 0 ]"
check "#1854 and prints no success line either" "case \"\$out_54d\" in *'held off'*) false ;; *) true ;; esac"

# Written, but read back as something else: a directory where the record should be takes the
# rename INTO it, so the write succeeds and the record the watcher reads is not there.
mkdir -p "$H54/a-directory"
out_54x=""; rc_54x=0
out_54x="$(CLAUDE_HOME="$H54/home" SYNC_REPO="$H54/repo" SYNC_HOLD_FILE="$H54/a-directory" SYNC_NO_NOTIFY=1 bash "$SCRIPT" hold 90 "misdirected" 2>&1)" || rc_54x=$?
dbg "#1854 record that does not read back: rc=$rc_54x $out_54x"
check "#1854 a record that does not read back fails" "[ '$rc_54x' != 0 ]"
check "#1854 and a record that does not read back prints no success line" "case \"\$out_54x\" in *'held off'*) false ;; *) true ;; esac"
check "#1854 and says it did not read back" "line_has \"\$out_54x\" 'no hold was taken' 'read back'"
check "#1854 and leaves nothing of its own behind" "[ -z \"\$(ls -A '$H54/a-directory')\" ]"

# A length typed with a leading zero is still that many minutes, not an octal error after the fact.
out_54z=""; rc_54z=0
out_54z="$(h54_env bash "$SCRIPT" hold 090 "leading zero" 2>&1)" || rc_54z=$?
check "#1854 hold 090 is 90 minutes" "[ '$rc_54z' = 0 ] && line_has \"\$out_54z\" 'held off for 1 hour 30 minutes' 'leading zero'"
h54_env bash "$SCRIPT" release >/dev/null 2>&1 || true
# A length of 0, or none, is the configured default rather than a constant written into hold.
out_54o=""; rc_54o=0
out_54o="$(h54_env SYNC_HOLD_MINUTES=45 bash "$SCRIPT" hold 0 "zero asked" 2>&1)" || rc_54o=$?
check "#1854 hold 0 takes SYNC_HOLD_MINUTES" "[ '$rc_54o' = 0 ] && line_has \"\$out_54o\" 'held off for 45 minutes' 'zero asked'"
h54_env bash "$SCRIPT" release >/dev/null 2>&1 || true
out_54e=""; rc_54e=0
out_54e="$(h54_env SYNC_HOLD_MINUTES=45 bash "$SCRIPT" hold 2>&1)" || rc_54e=$?
check "#1854 and so does a hold with no length at all" "[ '$rc_54e' = 0 ] && line_has \"\$out_54e\" 'held off for 45 minutes' 'committing by hand'"
h54_env bash "$SCRIPT" release >/dev/null 2>&1 || true


section "== hold --help prints the usage and takes no hold (#3152) =="
# On 2026-11-17 `claude-sync hold --help` took a 30 minute hold: hold read any first word that was
# not a number as "no length given", so the default length was used and the word itself dropped. A
# session asking how to hold paused the sync, and `hold "a label"` held under the default label
# rather than the one typed. A first word is now one of three things: a length, a request for the
# usage, or the start of the label.
H52H="$WORK/h3152"; mkdir -p "$H52H/home/hooks"
echo '{"hooks":{}}' > "$H52H/home/settings.json"
git init -q "$H52H/repo" 2>/dev/null
H52H_HOLD="$H52H/hold-marker"
h52h_env(){ CLAUDE_HOME="$H52H/home" SYNC_REPO="$H52H/repo" SYNC_HOLD_FILE="$H52H_HOLD" SYNC_NO_NOTIFY=1 SYNC_NO_SEND_TESTS=1 env "$@"; }

for h52h_ask in --help -h help; do
  out_52hh=""; rc_52hh=0
  out_52hh="$(h52h_env bash "$SCRIPT" hold "$h52h_ask" 2>&1)" || rc_52hh=$?
  dbg "#3152 hold $h52h_ask: rc=$rc_52hh $out_52hh"
  check "#3152 hold $h52h_ask succeeds" "[ '$rc_52hh' = 0 ]"
  check "#3152 and prints the hold usage" "line_has \"\$out_52hh\" 'claude-sync hold' 'minutes'"
  check "#3152 and takes no hold" "[ ! -e '$H52H_HOLD' ]"
  check "#3152 and says nothing of holding off" "case \"\$out_52hh\" in *'held off'*) false ;; *) true ;; esac"
  rm -f "$H52H_HOLD"
done

out_52hx=""; rc_52hx=0
out_52hx="$(h52h_env bash "$SCRIPT" hold --extend --help 2>&1)" || rc_52hx=$?
check "#3152 hold --extend --help prints the usage too" "[ '$rc_52hx' = 0 ] && line_has \"\$out_52hx\" 'claude-sync hold --extend' 'renew'"
check "#3152 and takes no hold either" "[ ! -e '$H52H_HOLD' ]"

# An option hold does not know is refused, never read as a label: `--hepl` held under the label
# "--hepl" would pause the sync for a typo.
out_52ho=""; rc_52ho=0
out_52ho="$(h52h_env bash "$SCRIPT" hold --hepl 2>&1)" || rc_52ho=$?
check "#3152 an unknown option fails" "[ '$rc_52ho' != 0 ]"
check "#3152 and takes no hold" "[ ! -e '$H52H_HOLD' ]"
check "#3152 and names the option and the usage" "line_has \"\$out_52ho\" 'no hold was taken' '--hepl'"

# A label beginning with a dash goes after --, as release takes one.
out_52hd=""; rc_52hd=0
out_52hd="$(h52h_env SYNC_HOLD_MINUTES=45 bash "$SCRIPT" hold -- "-fix" 2>&1)" || rc_52hd=$?
check "#3152 hold -- with a dash label holds under that label" "[ '$rc_52hd' = 0 ] && line_has \"\$out_52hd\" 'held off for 45 minutes' '[(]-fix[)]'"
h52h_env bash "$SCRIPT" release -- "-fix" >/dev/null 2>&1 || true
# A label with no length is that label, at the default length.
out_52hl=""; rc_52hl=0
out_52hl="$(h52h_env SYNC_HOLD_MINUTES=45 bash "$SCRIPT" hold "fixing the gate" 2>&1)" || rc_52hl=$?
dbg "#3152 hold with a label only: rc=$rc_52hl $out_52hl"
check "#3152 a hold given only a label succeeds" "[ '$rc_52hl' = 0 ]"
check "#3152 and holds under that label at the default length" "line_has \"\$out_52hl\" 'held off for 45 minutes' 'fixing the gate'"
check "#3152 and the record carries the label" "grep -q 'fixing the gate' '$H52H_HOLD'"
h52h_env bash "$SCRIPT" release >/dev/null 2>&1 || true
# The control: a length and a label are still read as they always were.
out_52hc=""; rc_52hc=0
out_52hc="$(h52h_env bash "$SCRIPT" hold 5 "a length and a label" 2>&1)" || rc_52hc=$?
check "#3152 a length and a label still hold" "[ '$rc_52hc' = 0 ] && line_has \"\$out_52hc\" 'held off for 5 minutes' 'a length and a label'"
h52h_env bash "$SCRIPT" release >/dev/null 2>&1 || true


section "== each hold belongs to the session that took it, and release lifts only its own (#1863) =="
# Before this a hold was one record for the whole Mac with no owner, so any session's release lifted
# a pause another session had taken, and the watcher then sent that session's half finished work.
# Now every hold records the session that took it (CLAUDE_CODE_SESSION_ID, which every tool call a
# session makes carries, its subagents' included), several can be in force at once, each with its
# own end, the watcher is held while ANY is live, and a plain release lifts only the caller's own.
# Another session's hold is lifted only by naming it: release --other <session>.
H63="$WORK/h1863"; mkdir -p "$H63/home/hooks"
echo '{"hooks":{}}' > "$H63/home/settings.json"
printf '# rules before any hold\n' > "$H63/home/CLAUDE.md"
git init -q --bare "$H63/bare.git"; git clone -q "$H63/bare.git" "$H63/repo" 2>/dev/null
H63_HOLD="$H63/hold-marker"
H63_A="aaaaaaaa-1111-4111-8111-111111111111"
H63_B="bbbbbbbb-2222-4222-8222-222222222222"
h63_env(){ CLAUDE_HOME="$H63/home" SYNC_REPO="$H63/repo" SYNC_HOLD_FILE="$H63_HOLD" SYNC_NO_NOTIFY=1 SYNC_NO_SEND_TESTS=1 env "$@"; }
h63_a(){ h63_env CLAUDE_CODE_SESSION_ID="$H63_A" "$@"; }
h63_b(){ h63_env CLAUDE_CODE_SESSION_ID="$H63_B" "$@"; }
# Whether the watcher would send right now, judged by what it DID: a held watcher commits nothing.
h63_commits(){ git -C "$H63/repo" rev-list --count HEAD 2>/dev/null || echo 0; }

# TWO SESSIONS HOLDING AT ONCE. B's short hold is its own, so it is taken, not "kept" under A's.
out_63a=""; rc_63a=0
out_63a="$(h63_a bash "$SCRIPT" hold 90 "session A builds a skill" 2>&1)" || rc_63a=$?
out_63b=""; rc_63b=0
out_63b="$(h63_b bash "$SCRIPT" hold 5 "session B commits a fix" 2>&1)" || rc_63b=$?
dbg "#1863 A holds: rc=$rc_63a $out_63a"
dbg "#1863 B holds: rc=$rc_63b $out_63b"
check "#1863 session A's hold is taken" "[ '$rc_63a' = 0 ] && line_has \"\$out_63a\" 'held off for 1 hour 30 minutes' 'session A builds a skill'"
# And says when it ends. #1854 passed date a format with no leading +, which date refuses, so the
# "until" clause it was written to print had never once appeared.
check "#1863 and says the clock time it ends, in Eastern time" "line_has \"\$out_63a\" 'held off for 1 hour 30 minutes, until [0-9]{1,2}:[0-9]{2} [AP]M ET' 'session A builds a skill'"
check "#1863 and session B's shorter hold is taken as its own, not folded into A's" \
  "[ '$rc_63b' = 0 ] && line_has \"\$out_63b\" 'held off for 5 minutes' 'session B commits a fix'"
check "#1863 and B is told A's hold is also in force" "line_has \"\$out_63b\" 'also' 'session A builds a skill'"
check "#1863 the record holds both, each naming its session" \
  "grep -q 'session=$H63_A .*session A builds a skill' '$H63_HOLD' && grep -q 'session=$H63_B .*session B commits a fix' '$H63_HOLD'"
# The longest hold is written FIRST, so a claude-sync or hook from before this change, which reads
# only the first line, still sees the Mac held for as long as any hold lasts.
check "#1863 and its first line is the hold that lasts longest" \
  "case \"\$(awk 'NR==1' '$H63_HOLD')\" in *'session A builds a skill'*) true ;; *) false ;; esac"
out_63s="$(h63_b bash "$SCRIPT" status 2>&1 || true)"
check "#1863 status lists A's hold" "line_has \"\$out_63s\" 'watcher hold' 'session A builds a skill' 'release --other aaaaaaaa'"
check "#1863 and B's, which B lifts with a plain release" "line_has \"\$out_63s\" 'watcher hold' 'session B commits a fix' 'this session'"

# RELEASE FROM ONE LEAVES THE OTHER'S HOLD IN FORCE.
out_63r=""; rc_63r=0
out_63r="$(h63_b bash "$SCRIPT" release 2>&1)" || rc_63r=$?
dbg "#1863 B releases: rc=$rc_63r $out_63r"
check "#1863 B's release lifts B's hold, naming it" "[ '$rc_63r' = 0 ] && line_has \"\$out_63r\" 'released' 'session B commits a fix'"
check "#1863 and leaves A's hold in the record" "grep -q 'session A builds a skill' '$H63_HOLD' && ! grep -q 'session B commits a fix' '$H63_HOLD'"
check "#1863 and says the watcher is still held by A, and how to lift that" \
  "line_has \"\$out_63r\" 'still held' 'session A builds a skill' 'release --other aaaaaaaa'"
check "#1863 and never says the next edit sends" "case \"\$out_63r\" in *'sends normally'*) false ;; *) true ;; esac"
printf '# rules edited during A s hold\n' > "$H63/home/CLAUDE.md"
c63_before="$(h63_commits)"
out_63w="$(h63_b SYNC_IN_WATCH=1 bash "$SCRIPT" send 2>&1 || true)"
dbg "#1863 watcher while A still holds: $out_63w"
check "#1863 and the watcher still sends nothing" "[ \"\$(h63_commits)\" = '$c63_before' ]"

# A second plain release from B finds nothing of its own, and says so without touching A's.
out_63n=""; rc_63n=0
out_63n="$(h63_b bash "$SCRIPT" release 2>&1)" || rc_63n=$?
check "#1863 a release with no hold of its own lifts nothing" \
  "[ '$rc_63n' = 0 ] && line_has \"\$out_63n\" 'nothing was released' 'session A builds a skill' && grep -q 'session A builds a skill' '$H63_HOLD'"

# Naming a session nobody holds for refuses, and lifts nothing.
out_63m=""; rc_63m=0
out_63m="$(h63_b bash "$SCRIPT" release --other cccccccc 2>&1)" || rc_63m=$?
check "#1863 release --other naming no hold fails" "[ '$rc_63m' != 0 ] && grep -q 'session A builds a skill' '$H63_HOLD'"
check "#1863 and says nothing was released, naming what is held" "line_has \"\$out_63m\" 'nothing was released' 'cccccccc'"
out_63q=""; rc_63q=0
out_63q="$(h63_b bash "$SCRIPT" release --other 2>&1)" || rc_63q=$?
check "#1863 release --other with no session named fails and lifts nothing" \
  "[ '$rc_63q' != 0 ] && grep -q 'session A builds a skill' '$H63_HOLD'"

# RELEASE --OTHER LIFTS IT, by the short name status shows.
out_63o=""; rc_63o=0
out_63o="$(h63_b bash "$SCRIPT" release --other aaaaaaaa 2>&1)" || rc_63o=$?
dbg "#1863 B lifts A's hold by name: rc=$rc_63o $out_63o"
check "#1863 release --other lifts the named session's hold" "[ '$rc_63o' = 0 ] && [ ! -e '$H63_HOLD' ]"
check "#1863 and names whose hold it lifted" "line_has \"\$out_63o\" 'released' 'session A builds a skill'"
check "#1863 and says the next edit sends" "line_has \"\$out_63o\" 'next edit' 'sends normally'"

# AN OLD FORMAT RECORD, one line with no session, written by the claude-sync before this, is still
# honoured as one hold nobody owns, which any session may lift (L1010).
printf '%s %s %s an old hold from before sessions\n' "$(( $(date +%s) + 3600 ))" "$(date +%s)" "somehost" > "$H63_HOLD"
printf '# rules edited during the old hold\n' > "$H63/home/CLAUDE.md"
c63_before="$(h63_commits)"
out_63ow="$(h63_a SYNC_IN_WATCH=1 bash "$SCRIPT" send 2>&1 || true)"
dbg "#1863 watcher under an old format hold: $out_63ow"
check "#1863 an old format record still holds the watcher" "[ \"\$(h63_commits)\" = '$c63_before' ] && [ -f '$H63_HOLD' ]"
out_63os="$(h63_a bash "$SCRIPT" status 2>&1 || true)"
check "#1863 and status lists it as a hold with no session recorded" "line_has \"\$out_63os\" 'watcher hold' 'an old hold from before sessions' 'no session'"
out_63oh=""; rc_63oh=0
out_63oh="$(h63_a bash "$SCRIPT" hold 10 "A beside the old one" 2>&1)" || rc_63oh=$?
check "#1863 and a session's hold beside it keeps the old record" \
  "[ '$rc_63oh' = 0 ] && grep -q 'an old hold from before sessions' '$H63_HOLD' && grep -q 'session=$H63_A .*A beside the old one' '$H63_HOLD'"
out_63or=""; rc_63or=0
out_63or="$(h63_b bash "$SCRIPT" release 2>&1)" || rc_63or=$?
check "#1863 and any session's plain release lifts the old record" \
  "[ '$rc_63or' = 0 ] && line_has \"\$out_63or\" 'released' 'an old hold from before sessions' && ! grep -q 'an old hold from before sessions' '$H63_HOLD'"
check "#1863 but not another session's hold beside it" "grep -q 'A beside the old one' '$H63_HOLD'"
h63_a bash "$SCRIPT" release >/dev/null 2>&1 || true

# A run with no session id records "unknown", and that hold is anyone's.
out_63u=""; rc_63u=0
out_63u="$(h63_env -u CLAUDE_CODE_SESSION_ID bash "$SCRIPT" hold 15 "taken from a plain terminal" 2>&1)" || rc_63u=$?
check "#1863 a hold with no session id records unknown" "[ '$rc_63u' = 0 ] && grep -q 'session=unknown .*taken from a plain terminal' '$H63_HOLD'"
out_63ur="$(h63_a bash "$SCRIPT" release 2>&1 || true)"
check "#1863 and a session's plain release lifts it" "[ ! -e '$H63_HOLD' ] && line_has \"\$out_63ur\" 'released' 'taken from a plain terminal'"
# And a terminal with no session id cannot lift a session's hold without naming it.
h63_a bash "$SCRIPT" hold 20 "A works on" >/dev/null 2>&1 || true
out_63ut="$(h63_env -u CLAUDE_CODE_SESSION_ID bash "$SCRIPT" release 2>&1 || true)"
check "#1863 and a plain terminal's release leaves a session's hold alone" \
  "grep -q 'A works on' '$H63_HOLD' && line_has \"\$out_63ut\" 'nothing was released' 'release --other aaaaaaaa'"
h63_a bash "$SCRIPT" release >/dev/null 2>&1 || true

# EXPIRY OF ONE HOLD WHILE THE OTHER STAYS: the expired one is cleared on its own and said, and the
# watcher stays held by the live one.
{
  printf '%s %s %s session=%s A ran out\n' "$(( $(date +%s) - 60 ))" "$(( $(date +%s) - 3600 ))" "somehost" "$H63_A"
  printf '%s %s %s session=%s B still working\n' "$(( $(date +%s) + 3600 ))" "$(date +%s)" "somehost" "$H63_B"
} > "$H63_HOLD"
printf '# rules edited while one hold expired\n' > "$H63/home/CLAUDE.md"
c63_before="$(h63_commits)"
out_63x="$(h63_a SYNC_IN_WATCH=1 bash "$SCRIPT" send 2>&1 || true)"
dbg "#1863 one hold expired, one live: $out_63x"
check "#1863 an expired hold beside a live one is cleared on its own" \
  "! grep -q 'A ran out' '$H63_HOLD' && grep -q 'B still working' '$H63_HOLD'"
check "#1863 and its expiry is said, naming it" "line_has \"\$out_63x\" 'expired' 'A ran out'"
check "#1863 and the watcher stays held by the live one" "[ \"\$(h63_commits)\" = '$c63_before' ]"

# An unreadable line beside a live hold is cleared in its own words, and the live hold kept.
printf 'this is not a hold\n' >> "$H63_HOLD"
out_63y="$(h63_a SYNC_IN_WATCH=1 bash "$SCRIPT" send 2>&1 || true)"
check "#1863 an unreadable line beside a live hold is cleared, and the live hold kept" \
  "! grep -q 'this is not a hold' '$H63_HOLD' && grep -q 'B still working' '$H63_HOLD'"
check "#1863 and it is reported as unreadable" "line_has \"\$out_63y\" 'could not be read' 'cleared'"

# Once the last live hold ends, the watcher sends again.
printf '%s %s %s session=%s B ran out too\n' "$(( $(date +%s) - 5 ))" "$(( $(date +%s) - 3600 ))" "somehost" "$H63_B" > "$H63_HOLD"
out_63z="$(h63_a SYNC_IN_WATCH=1 bash "$SCRIPT" send 2>&1 || true)"
check "#1863 once every hold has expired the record is gone and the watcher sends" \
  "[ ! -e '$H63_HOLD' ] && grep -q 'rules edited while one hold expired' '$H63/repo/payload/CLAUDE.md'"
check "#1863 and no lock is left beside the record" "[ -z \"\$(find '$H63' -maxdepth 1 -name 'hold-marker?*' 2>/dev/null)\" ]"

# Two sessions holding in the same instant each read, change and rewrite the one record, so without
# the lock the second rename drops the first session's hold after it printed success. Both started
# together, and both must be in the record afterwards. A race can pass by luck, so this proves the
# lock is not broken outright rather than that it is needed; the lock itself is #1148's, tested there.
h63_a bash "$SCRIPT" hold 30 "A at the same instant" >/dev/null 2>&1 &
h63_pa=$!
h63_b bash "$SCRIPT" hold 30 "B at the same instant" >/dev/null 2>&1 &
h63_pb=$!
wait "$h63_pa" || true; wait "$h63_pb" || true
check "#1863 two holds taken at the same instant are both in the record" \
  "grep -q 'A at the same instant' '$H63_HOLD' && grep -q 'B at the same instant' '$H63_HOLD'"
h63_a bash "$SCRIPT" release >/dev/null 2>&1 || true
h63_b bash "$SCRIPT" release >/dev/null 2>&1 || true
check "#1863 and each session's release lifts its own" "[ ! -e '$H63_HOLD' ]"

# Status is never meant to block, and clearing an expired line takes the lock. With the lock held by
# a live process (this suite) and a lock wait of a minute, status must still answer, leaving the
# expired line for a later reading rather than waiting out the minute for it.
{
  printf '%s %s %s session=%s A ran out again\n' "$(( $(date +%s) - 60 ))" "$(( $(date +%s) - 3600 ))" "somehost" "$H63_A"
  printf '%s %s %s session=%s B holds on\n' "$(( $(date +%s) + 3600 ))" "$(date +%s)" "somehost" "$H63_B"
} > "$H63_HOLD"
printf '%s\n' "$$" > "$H63_HOLD.lock"
t63_0="$(date +%s)"
out_63l="$(h63_a SYNC_HOLD_LOCK_WAIT=60 bash "$SCRIPT" status 2>&1 || true)"
t63_1="$(date +%s)"
rm -f "$H63_HOLD.lock"
dbg "#1863 status under a held lock took $(( t63_1 - t63_0 ))s"
check "#1863 status under a held hold lock does not wait out the lock's minute" "[ $(( t63_1 - t63_0 )) -lt 60 ]"
check "#1863 and still lists the live hold" "line_has \"\$out_63l\" 'watcher hold' 'B holds on'"
check "#1863 and leaves the expired line for a later reading to clear" "grep -q 'A ran out again' '$H63_HOLD'"
h63_b bash "$SCRIPT" release >/dev/null 2>&1 || true

# THE SHARED READER MISSING (claude-config#1886). The record is parsed in hooks/lib/hold-record.sh,
# which the payload write gate reads through too, so the two cannot disagree about whose hold a line
# is. A claude-sync that cannot load it must neither read an existing record as no hold (the watcher
# would send somebody's half finished work) nor clear it (somebody's decision): it reads it as held
# and says why. hold_rows is cut out of the script by name and run with no reader defined.
H63_ROWS_FN="$(sed -n -e '/^hold_reader_loaded(){.*}$/p' -e '/^hold_reader_missing_why(){/,/^}/p' -e '/^hold_rows(){/,/^}/p' "$SCRIPT")"
case "$H63_ROWS_FN" in *hold_record_rows*) h63_cut=whole ;; *) h63_cut=missing ;; esac
check "#1886 hold_rows was cut from claude-sync whole" "[ '$h63_cut' = whole ]"
h63_rows_no_reader(){
  local SYNC_HOLD_FILE="$H63_HOLD" SYNC_SELF_PAYLOAD="$H63/no-payload" CLAUDE_HOME="$H63/no-home"
  ( unset -f hold_record_rows hold_record_session hold_record_short 2>/dev/null
    eval "$H63_ROWS_FN"
    hold_rows "$(date +%s)" ) 2>&1
}
printf '%s %s %s session=%s B holds on\n' "$(( $(date +%s) + 3600 ))" "$(date +%s)" somehost "$H63_B" > "$H63_HOLD"
out_63r="$(h63_rows_no_reader)"
dbg "#1886 hold_rows with no reader: $out_63r"
case "$out_63r" in live*|*"
live"*) h63_held=yes ;; *) h63_held=no ;; esac
check "#1886 with the shared reader missing, an existing record reads as held, not as no hold" "[ '$h63_held' = yes ]"
check "#1886 and says the reader is missing, and how to restore it" "line_has \"\$out_63r\" 'cannot be read' 'git checkout -- payload/hooks/lib/hold-record.sh'"
check "#1886 and leaves the record as it was" "grep -q 'B holds on' '$H63_HOLD'"
rm -f "$H63_HOLD"
out_63n="$(h63_rows_no_reader)"
check "#1886 and with no record there is nothing to read and nothing said" "[ -z \"\$out_63n\" ]"

# THE SAME, END TO END, FOR EVERY COMMAND THAT REWRITES THE RECORD (claude-config#1886, the lessons
# review of #1894). The held row hold_rows makes up without the reader answers only "is the watcher
# held". Taking, lifting or clearing a hold reads the rows and writes them back, so working from the
# made up row would write it over the real holds, destroying two sessions' decisions (L5). Each must
# refuse, change nothing, exit non-zero and name the file and how to restore it. A copy of the
# script with no payload beside it, under a home whose hooks hold no lib, is a claude-sync whose
# reader cannot be found.
H63_NOLIB="$H63/no-reader"; mkdir -p "$H63_NOLIB"
cp "$SCRIPT" "$H63_NOLIB/claude-sync"
{
  printf '%s %s %s session=%s A keeps building\n' "$(( $(date +%s) + 7200 ))" "$(date +%s)" somehost "$H63_A"
  printf '%s %s %s session=%s B keeps committing\n' "$(( $(date +%s) + 3600 ))" "$(date +%s)" somehost "$H63_B"
  printf '%s %s %s session=%s A ran out long ago\n' "$(( $(date +%s) - 600 ))" "$(( $(date +%s) - 4200 ))" somehost "$H63_A"
} > "$H63_HOLD"
cp "$H63_HOLD" "$H63/hold-before-no-reader"
h63_nolib_try(){   # $1 = label  $2.. = command words, run as session A -> one check per promise
  local label="$1" rc=0
  shift
  H63_NL_OUT="$(h63_a bash "$H63_NOLIB/claude-sync" "$@" 2>&1)" || rc=$?
  dbg "#1886 $label with no reader: rc=$rc $H63_NL_OUT"
  check "#1886 $label with the reader missing refuses and exits non-zero" "[ '$rc' != 0 ]"
  check "#1886 and names the missing file and how to restore it" \
    "line_has \"\$H63_NL_OUT\" 'hold-record.sh' 'git checkout -- payload/hooks/lib/hold-record.sh'"
  check "#1886 and leaves the record byte for byte as it was" "cmp -s '$H63_HOLD' '$H63/hold-before-no-reader'"
}
h63_nolib_try "hold" hold 30 "with no reader"
h63_nolib_try "release" release
h63_nolib_try "release --other" release --other bbbbbbbb
# Status reads through the same made up row and would clear the expired line. It still answers that
# the watcher is held, and clears nothing.
out_63s="$(h63_a bash "$H63_NOLIB/claude-sync" status 2>&1 || true)"
dbg "#1886 status with no reader: $out_63s"
check "#1886 status with the reader missing still says the watcher is held" "line_has \"\$out_63s\" 'watcher hold' 'hold-record.sh'"
check "#1886 and clears nothing, the expired line included" "cmp -s '$H63_HOLD' '$H63/hold-before-no-reader'"
rm -f "$H63_HOLD" "$H63/hold-before-no-reader"


section "== a hold is named by its session AND its label, and release frees only the one its caller took (#2452) =="
# #1863 gave each SESSION one hold, but every subagent a session dispatches carries that session's
# id. On 2026-11-07 three builders from one session each took `hold 60 "build #N"`: each hold
# replaced the last, and each builder's plain release lifted the hold a sibling was still working
# under. Now a hold is one line per session AND label, a second hold with a new label is counted
# beside the first, release "<label>" lifts only that one, and a plain release that would have to
# pick between several refuses, naming each with its end and the command that lifts it.
H52="$WORK/h2452"; mkdir -p "$H52/home/hooks"
echo '{"hooks":{}}' > "$H52/home/settings.json"
printf '# rules before any hold\n' > "$H52/home/CLAUDE.md"
git init -q --bare "$H52/bare.git"; git clone -q "$H52/bare.git" "$H52/repo" 2>/dev/null
H52_HOLD="$H52/hold-marker"
H52_S="ssssssss-1111-4111-8111-111111111111"
H52_T="tttttttt-2222-4222-8222-222222222222"
h52_env(){ CLAUDE_HOME="$H52/home" SYNC_REPO="$H52/repo" SYNC_HOLD_FILE="$H52_HOLD" SYNC_NO_NOTIFY=1 SYNC_NO_SEND_TESTS=1 env "$@"; }
h52_s(){ h52_env CLAUDE_CODE_SESSION_ID="$H52_S" "$@"; }
h52_t(){ h52_env CLAUDE_CODE_SESSION_ID="$H52_T" "$@"; }
h52_commits(){ git -C "$H52/repo" rev-list --count HEAD 2>/dev/null || echo 0; }
h52_lines(){ grep -c -- "$1" "$H52_HOLD" 2>/dev/null || true; }

# TWO BUILDERS OF ONE SESSION, each with its own label: both holds are kept.
out_52a=""; rc_52a=0
out_52a="$(h52_s bash "$SCRIPT" hold 60 "build #2442" 2>&1)" || rc_52a=$?
out_52b=""; rc_52b=0
out_52b="$(h52_s bash "$SCRIPT" hold 30 "build #2445" 2>&1)" || rc_52b=$?
dbg "#2452 first builder holds: rc=$rc_52a $out_52a"
dbg "#2452 second builder holds: rc=$rc_52b $out_52b"
check "#2452 a second hold from the same session with another label is taken, not kept under the first" \
  "[ '$rc_52b' = 0 ] && line_has \"\$out_52b\" 'held off for 30 minutes' 'build #2445'"
check "#2452 and the record holds both, each under the session" \
  "grep -q 'session=$H52_S build #2442\$' '$H52_HOLD' && grep -q 'session=$H52_S build #2445\$' '$H52_HOLD'"
check "#2452 and the second builder is told the first hold is also in force" "line_has \"\$out_52b\" 'also held' 'build #2442'"
check "#2452 and is told to lift its own by its label, since a plain release would have to choose" \
  "line_has \"\$out_52b\" 'held off' 'claude-sync release \"build #2445\"'"
# The same label again, from the same session, is REFUSED (#2468). Sibling builders share a session
# id, so a second builder that picked the label a sibling holds would otherwise replace the
# sibling's line silently and shorten or end its hold. The refusal changes nothing in the record and
# names --extend, which is how a builder renews its OWN hold.
cp "$H52_HOLD" "$H52/hold-before-same-label"
out_52dup=""; rc_52dup=0
out_52dup="$(h52_s bash "$SCRIPT" hold 5 "build #2445" 2>&1)" || rc_52dup=$?
dbg "#2468 same session and label again: rc=$rc_52dup $out_52dup"
check "#2468 a second hold with the same session and label is refused with a non-zero exit" "[ '$rc_52dup' != 0 ]"
check "#2468 and the refusal names --extend as the way to renew" "line_has \"\$out_52dup\" 'build #2445' 'hold --extend'"
check "#2468 and says no hold was taken, naming the hold it would have replaced" "line_has \"\$out_52dup\" 'no hold was taken' 'already holds'"
check "#2468 and the record is left exactly as it was" "cmp -s '$H52_HOLD' '$H52/hold-before-same-label'"
rm -f "$H52/hold-before-same-label"
# --extend renews the caller's own line of that label: lengthened in place, never a second line.
until_52e0="$(grep -- 'build #2445$' "$H52_HOLD" | awk '{print $1}')"
out_52e=""; rc_52e=0
out_52e="$(h52_s bash "$SCRIPT" hold --extend 45 "build #2445" 2>&1)" || rc_52e=$?
dbg "#2468 extend own hold: rc=$rc_52e $out_52e"
until_52e1="$(grep -- 'build #2445$' "$H52_HOLD" | awk '{print $1}')"
check "#2468 --extend renews the caller's own hold" "[ '$rc_52e' = 0 ] && line_has \"\$out_52e\" 'held off for 45 minutes' 'build #2445'"
check "#2468 and the record keeps one line of that label" "[ \"\$(h52_lines 'build #2445')\" = 1 ]"
check "#2468 and its end moved later" "[ -n '$until_52e0' ] && [ '$until_52e1' -gt '$until_52e0' ]"
check "#2468 and the other label's hold is untouched" "grep -q 'session=$H52_S build #2442\$' '$H52_HOLD'"
# --extend with no hold of that label renews nothing: the hold it meant to renew has already lapsed.
out_52en=""; rc_52en=0
out_52en="$(h52_s bash "$SCRIPT" hold --extend 20 "build #9999" 2>&1)" || rc_52en=$?
dbg "#2468 extend with nothing to renew: rc=$rc_52en $out_52en"
check "#2468 --extend with no hold of that label is refused" "[ '$rc_52en' != 0 ] && line_has \"\$out_52en\" 'no hold was taken' 'build #9999'"
check "#2468 and writes no line for it" "[ \"\$(h52_lines 'build #9999')\" = 0 ]"
# A label holding a backslash compares equal to itself read back: awk -v would read the backslash
# as an escape, so the hold failed its own read back and the same label renewed added a line.
out_52bs=""; rc_52bs=0
out_52bs="$(h52_s bash "$SCRIPT" hold 10 'edits C:\temp' 2>&1)" || rc_52bs=$?
h52_s bash "$SCRIPT" hold --extend 20 'edits C:\temp' >/dev/null 2>&1 || true
dbg "#2452 backslash label: rc=$rc_52bs $out_52bs"
check "#2452 a label with a backslash is taken and read back" "[ '$rc_52bs' = 0 ] && line_has \"\$out_52bs\" 'held off for 10 minutes' 'temp'"
check "#2452 and renewed under the same label stays one line" "[ \"\$(grep -c -F 'edits C:\\temp' '$H52_HOLD')\" = 1 ]"
h52_s bash "$SCRIPT" release 'edits C:\temp' >/dev/null 2>&1 || true
check "#2452 and release by that label lifts it" "! grep -q -F 'edits C:' '$H52_HOLD'"
out_52st="$(h52_s bash "$SCRIPT" status 2>&1 || true)"
check "#2452 status names each of the session's holds with the label that lifts it" \
  "line_has \"\$out_52st\" 'watcher hold' 'release \"build #2442\"' && line_has \"\$out_52st\" 'watcher hold' 'release \"build #2445\"'"

# A PLAIN RELEASE that would have to pick between them refuses and lifts nothing.
out_52p=""; rc_52p=0
out_52p="$(h52_s bash "$SCRIPT" release 2>&1)" || rc_52p=$?
dbg "#2452 plain release among two of the session's holds: rc=$rc_52p $out_52p"
check "#2452 a plain release among two of the session's own holds fails" "[ '$rc_52p' != 0 ]"
check "#2452 and lifts neither" "[ \"\$(h52_lines 'build #2442')\" = 1 ] && [ \"\$(h52_lines 'build #2445')\" = 1 ]"
check "#2452 and names each hold, when it ends, and the label that lifts it" \
  "line_has \"\$out_52p\" 'build #2442' 'until [0-9]{1,2}:[0-9]{2} [AP]M ET' 'release \"build #2442\"' && line_has \"\$out_52p\" 'build #2445' 'until [0-9]{1,2}:[0-9]{2} [AP]M ET' 'release \"build #2445\"'"
check "#2452 and says how to lift them all at once" "line_has \"\$out_52p\" 'release --force' 'every'"
check "#2452 and never says it released anything" "case \"\$out_52p\" in *'hold released'*) false ;; *) true ;; esac"

# The watcher stays held while both are in force.
printf '# rules edited under two holds\n' > "$H52/home/CLAUDE.md"
c52_before="$(h52_commits)"
h52_s SYNC_IN_WATCH=1 bash "$SCRIPT" send >/dev/null 2>&1 || true
check "#2452 the watcher sends nothing while the session's two holds are in force" "[ \"\$(h52_commits)\" = '$c52_before' ]"

# A LABEL NOBODY HOLDS lifts nothing and names what is in force, with its end.
out_52n=""; rc_52n=0
out_52n="$(h52_s bash "$SCRIPT" release "build #9999" 2>&1)" || rc_52n=$?
dbg "#2452 release of a label nobody holds: rc=$rc_52n $out_52n"
check "#2452 release naming a label nobody holds lifts nothing" \
  "[ \"\$(h52_lines 'build #2442')\" = 1 ] && [ \"\$(h52_lines 'build #2445')\" = 1 ]"
check "#2452 and says so, naming the holds in force and when each ends" \
  "line_has \"\$out_52n\" 'nothing was released' 'build #9999' && line_has \"\$out_52n\" 'build #2442' 'until [0-9]{1,2}:[0-9]{2} [AP]M ET'"
# A mistyped or already lifted label is a failure, never a success: a builder reading the exit code
# would otherwise believe its hold gone while it stays in force (L98), as --other with a missing
# label already does.
check "#2452 and exits non-zero, saying this session holds no hold by that label" \
  "[ '$rc_52n' != 0 ] && line_has \"\$out_52n\" 'this session holds no watcher hold labelled' 'build #9999'"
check "#2452 and names the holds this session does hold, with the command that lifts each" \
  "line_has \"\$out_52n\" 'build #2445' 'release \"build #2445\"'"

# THE MATCHING LABEL lifts that hold only.
out_52r=""; rc_52r=0
out_52r="$(h52_s bash "$SCRIPT" release "build #2445" 2>&1)" || rc_52r=$?
dbg "#2452 release by label: rc=$rc_52r $out_52r"
check "#2452 release by its label lifts that hold, naming it" "[ '$rc_52r' = 0 ] && line_has \"\$out_52r\" 'released' 'build #2445'"
check "#2452 and leaves the sibling's hold in the record" "[ \"\$(h52_lines 'build #2442')\" = 1 ] && [ \"\$(h52_lines 'build #2445')\" = 0 ]"
check "#2452 and says the watcher is still held by it, until when" "line_has \"\$out_52r\" 'still held' 'build #2442' 'until [0-9]{1,2}:[0-9]{2} [AP]M ET'"
check "#2452 and never says the next edit sends" "case \"\$out_52r\" in *'sends normally'*) false ;; *) true ;; esac"
c52_before="$(h52_commits)"
h52_s SYNC_IN_WATCH=1 bash "$SCRIPT" send >/dev/null 2>&1 || true
check "#2452 and the watcher still sends nothing" "[ \"\$(h52_commits)\" = '$c52_before' ]"

# ANOTHER SESSION'S LABEL is not the caller's to lift, even named.
h52_t bash "$SCRIPT" hold 20 "T works on a skill" >/dev/null 2>&1 || true
out_52o=""; rc_52o=0
out_52o="$(h52_s bash "$SCRIPT" release "T works on a skill" 2>&1)" || rc_52o=$?
dbg "#2452 release of another session's label: rc=$rc_52o $out_52o"
check "#2452 release naming another session's label leaves that hold in place" "[ \"\$(h52_lines 'T works on a skill')\" = 1 ]"
check "#2452 and says whose it is, until when, and how to lift it" \
  "line_has \"\$out_52o\" 'session tttttttt' 'T works on a skill' 'until [0-9]{1,2}:[0-9]{2} [AP]M ET' 'release --other tttttttt'"
check "#2452 and exits non-zero, since this session holds nothing by that label" "[ '$rc_52o' != 0 ]"
# A session holding nothing at all says so, and still names whose holds are in force.
out_52u=""; rc_52u=0
out_52u="$(h52_env CLAUDE_CODE_SESSION_ID=uuuuuuuu-3333-4333-8333-333333333333 bash "$SCRIPT" release "build #2442" 2>&1)" || rc_52u=$?
dbg "#2452 release by a session holding nothing: rc=$rc_52u $out_52u"
check "#2452 a labelled release from a session holding nothing fails, lifts nothing, and says it holds none" \
  "[ '$rc_52u' != 0 ] && [ \"\$(h52_lines 'build #2442')\" = 1 ] && line_has \"\$out_52u\" 'this session holds no watcher hold' 'at all'"
check "#2452 and names the hold by that label as another session's, with how to lift it" \
  "line_has \"\$out_52u\" 'session ssssssss' 'build #2442' 'release --other ssssssss'"

# RELEASE --OTHER on a session holding two refuses until the label is named.
h52_t bash "$SCRIPT" hold 20 "T second job" >/dev/null 2>&1 || true
out_52q=""; rc_52q=0
out_52q="$(h52_s bash "$SCRIPT" release --other tttttttt 2>&1)" || rc_52q=$?
dbg "#2452 --other on a session with two holds: rc=$rc_52q $out_52q"
check "#2452 release --other on a session holding two fails and lifts neither" \
  "[ '$rc_52q' != 0 ] && [ \"\$(h52_lines 'T works on a skill')\" = 1 ] && [ \"\$(h52_lines 'T second job')\" = 1 ]"
check "#2452 and names each with the command that lifts it" \
  "line_has \"\$out_52q\" 'T second job' 'release --other tttttttt \"T second job\"'"
out_52ql=""; rc_52ql=0
out_52ql="$(h52_s bash "$SCRIPT" release --other tttttttt "T second job" 2>&1)" || rc_52ql=$?
check "#2452 and release --other with the label lifts only that one" \
  "[ '$rc_52ql' = 0 ] && [ \"\$(h52_lines 'T second job')\" = 0 ] && [ \"\$(h52_lines 'T works on a skill')\" = 1 ]"

# A PERSON AT THE KEYBOARD (no session id): a plain release leaves the sessions' holds, naming them,
# and --force lifts every hold, naming each one it lifted.
out_52k=""; rc_52k=0
out_52k="$(h52_env -u CLAUDE_CODE_SESSION_ID bash "$SCRIPT" release 2>&1)" || rc_52k=$?
dbg "#2452 terminal plain release: rc=$rc_52k $out_52k"
check "#2452 a terminal's plain release leaves every session's hold in place" \
  "[ \"\$(h52_lines 'build #2442')\" = 1 ] && [ \"\$(h52_lines 'T works on a skill')\" = 1 ]"
check "#2452 and names each, with --force as the way to lift them all" \
  "line_has \"\$out_52k\" 'nothing was released' 'build #2442' 'until' && line_has \"\$out_52k\" 'every hold' 'release --force'"
out_52x=""; rc_52x=0
out_52x="$(h52_env -u CLAUDE_CODE_SESSION_ID bash "$SCRIPT" release --force extra 2>&1)" || rc_52x=$?
check "#2452 release --force with anything after it refuses and lifts nothing" \
  "[ '$rc_52x' != 0 ] && [ \"\$(h52_lines 'build #2442')\" = 1 ]"
out_52f=""; rc_52f=0
out_52f="$(h52_env -u CLAUDE_CODE_SESSION_ID bash "$SCRIPT" release --force 2>&1)" || rc_52f=$?
dbg "#2452 terminal release --force: rc=$rc_52f $out_52f"
check "#2452 release --force lifts every hold in force" "[ '$rc_52f' = 0 ] && [ ! -e '$H52_HOLD' ]"
check "#2452 and names each one it lifted" \
  "line_has \"\$out_52f\" 'released' 'build #2442' && line_has \"\$out_52f\" 'released' 'T works on a skill'"

# ONE OF THE SESSION'S HOLDS EXPIRES: only that one is cleared, and the watcher stays held.
{
  printf '%s %s %s session=%s build #2442\n' "$(( $(date +%s) + 3600 ))" "$(date +%s)" "somehost" "$H52_S"
  printf '%s %s %s session=%s build #2445\n' "$(( $(date +%s) - 60 ))" "$(( $(date +%s) - 3600 ))" "somehost" "$H52_S"
} > "$H52_HOLD"
printf '# rules edited while a sibling hold expired\n' > "$H52/home/CLAUDE.md"
c52_before="$(h52_commits)"
out_52e="$(h52_s SYNC_IN_WATCH=1 bash "$SCRIPT" send 2>&1 || true)"
dbg "#2452 one of the session's holds expired: $out_52e"
check "#2452 an expired hold beside a live one of the same session is cleared alone" \
  "[ \"\$(h52_lines 'build #2445')\" = 0 ] && [ \"\$(h52_lines 'build #2442')\" = 1 ]"
check "#2452 and the watcher stays held by the live one" "[ \"\$(h52_commits)\" = '$c52_before' ]"
# With one hold of its own left, a plain release lifts it as before.
out_52l=""; rc_52l=0
out_52l="$(h52_s bash "$SCRIPT" release 2>&1)" || rc_52l=$?
check "#2452 a plain release with one hold of the session's own lifts it" \
  "[ '$rc_52l' = 0 ] && [ ! -e '$H52_HOLD' ] && line_has \"\$out_52l\" 'released' 'build #2442'"
# Releasing that label AGAIN, with no record left at all, is the already lifted case: it fails and
# says so, while a plain release with nothing held stays a quiet success.
out_52a2=""; rc_52a2=0
out_52a2="$(h52_s bash "$SCRIPT" release "build #2442" 2>&1)" || rc_52a2=$?
dbg "#2452 labelled release with no record: rc=$rc_52a2 $out_52a2"
check "#2452 a labelled release with no hold in force at all exits non-zero and says so" \
  "[ '$rc_52a2' != 0 ] && line_has \"\$out_52a2\" 'this session holds no watcher hold labelled' 'build #2442'"
out_52p2=""; rc_52p2=0
out_52p2="$(h52_s bash "$SCRIPT" release 2>&1)" || rc_52p2=$?
check "#2452 and a plain release with nothing held still succeeds, saying nothing was released" \
  "[ '$rc_52p2' = 0 ] && line_has \"\$out_52p2\" 'No watcher hold' 'nothing was released'"
# A label beginning with a dash is told to be lifted after --, and release takes it there, rather
# than refusing it as an unknown option so that only --force could lift it.
h52_s bash "$SCRIPT" hold 20 "-fix" >/dev/null 2>&1 || true
h52_s bash "$SCRIPT" hold 20 "build #2460" >/dev/null 2>&1 || true
out_52d=""; rc_52d=0
out_52d="$(h52_s bash "$SCRIPT" release 2>&1)" || rc_52d=$?
check "#2452 a label beginning with a dash is named with -- before it" "line_has \"\$out_52d\" '-fix' 'release -- \"-fix\"'"
out_52dl=""; rc_52dl=0
out_52dl="$(h52_s bash "$SCRIPT" release -- "-fix" 2>&1)" || rc_52dl=$?
dbg "#2452 release -- -fix: rc=$rc_52dl $out_52dl"
check "#2452 and release -- lifts it, and only it" \
  "[ '$rc_52dl' = 0 ] && [ \"\$(h52_lines '-fix')\" = 0 ] && [ \"\$(h52_lines 'build #2460')\" = 1 ]"
rm -f "$H52_HOLD"


section "== a watch daemon older than the claude-sync on disk refuses to send (#420) =="
# `do_watch` runs `watch_tick` as a FUNCTION inside one long lived bash process, so every send the
# watcher makes executes the copy of claude-sync that process parsed when it started, whatever the
# clone holds now. A guard shipped into the script is inert in that process until it restarts, and
# nothing said so: the log records what each tick DID and never which version did it, so every line
# a stale daemon writes reads exactly like a current one (L400, L175).
#
# Measured, on 2026-09-17: the #413 send guard merged at 12:39:31, and at 13:40:19 the watcher on
# Dans-MacBook-Pro, running since 15:24:22 the previous day, published a collapsed hooks block and
# turned main red for the fourth time, which stops BOTH Macs receiving config. Run by hand against
# that same block the guard reported all six faults and exited 1. The guard was correct and absent.
#
# So the daemon records the script it loaded, as a content hash rather than an mtime (L40), and
# every tick compares that record against the file on disk.
WS="$WORK/watch-stale"; mkdir -p "$WS"
WS_HOME="$WS/home"; mkdir -p "$WS_HOME/hooks"
WS_HITS="$WS/hits"
# A COPY of the tool, run as itself, because what is under test is a property of the file the
# running process was started from. Driving the suite's own $SCRIPT would make the fixture rewrite
# the tool this whole file is testing.
WS_SELF="$WS/claude-sync"; cp "$SCRIPT" "$WS_SELF"; chmod +x "$WS_SELF"
WS_FS="$WS/fake-fswatch"

# THE POSITIVE CONTROL FIRST, or a fixture where nothing could have sent is indistinguishable from
# the guard working (L159). Same copy, same loop, nothing touching the file.
cat > "$WS_FS" <<'FSEOF'
#!/usr/bin/env bash
echo one
FSEOF
chmod +x "$WS_FS"
: > "$WS_HITS"
out_ws_ok="$(SYNC_FSWATCH="$WS_FS" SYNC_WATCH_SEND="printf 'x\n' >> '$WS_HITS'" \
  CLAUDE_HOME="$WS_HOME" SYNC_REPO="$WORK/watch-stale-repo-unused" SYNC_NO_NOTIFY=1 \
  bash "$WS_SELF" watch 2>&1 || true)"
dbg "#420 watcher whose file has not moved: $out_ws_ok"
check "#420 a watcher running the file on disk sends normally" \
  "[ \"\$(grep -c . '$WS_HITS' 2>/dev/null || true)\" = '1' ]"
check "#420 and neither restarts nor says it is stale" \
  "! grep -q -e 'claude-sync watch: restarting' -e 'NOT sent' <<< \"\$out_ws_ok\""

# THE DEFECT. The file is REPLACED rather than appended to, because that is how it really moves: a
# pull writes a new file and renames it over the old one, so the running process keeps reading its
# original inode and carries on with no error of any kind. Appending would edit the very bytes the
# running bash is still reading, which is a different fault and not this one.
cat > "$WS_FS" <<FSEOF
#!/usr/bin/env bash
cp "$WS_SELF" "$WS/replacement"
printf '\n# a later version of the tool\n' >> "$WS/replacement"
mv "$WS/replacement" "$WS_SELF"
echo one
FSEOF
chmod +x "$WS_FS"
: > "$WS_HITS"
# A clone directory that EXISTS, because since #1569 a stale daemon takes the sync lock in it before
# it restarts, and a lock that cannot be made in a missing directory is waited on for the whole
# lock deadline.
mkdir -p "$WS/repo"
out_ws="$(SYNC_FSWATCH="$WS_FS" SYNC_WATCH_SEND="printf 'x\n' >> '$WS_HITS'" \
  CLAUDE_HOME="$WS_HOME" SYNC_REPO="$WS/repo" SYNC_NO_NOTIFY=1 \
  bash "$WS_SELF" watch 2>&1 || true)"
dbg "#420 watcher whose file moved under it: $out_ws"
# The fixture is checked for having actually moved the file, because a replacement that did not
# happen leaves the copies identical and the refusal below would then be satisfied by a tick that
# had nothing to refuse (L100).
check "#420 the fixture really replaced the tool under the running daemon" \
  "! cmp -s '$SCRIPT' '$WS_SELF'"
check "#420 a daemon older than the file on disk sends nothing" \
  "[ \"\$(grep -c . '$WS_HITS' 2>/dev/null || true)\" = '0' ]"
# Naming BOTH versions is the whole point: "something is stale" cannot be acted on, and the two
# hashes are what say which way round it is (L11). Since #1569 the newer copy here runs, so the
# daemon restarts onto it rather than refusing for ever, and the same two hashes are on that line.
check "#420 and it names the version it loaded and the one on disk, each in its own place" \
  "line_has \"\$out_ws\" 'restarting from claude-sync [0-9a-f]{12}' ' to [0-9a-f]{12}'"
# A refusal that looked like an ordinary quiet tick would be the defect again in another form: the
# log has to carry its own outcome, or a daemon that stopped sending reads like one with nothing to
# send (L98, L622).
check "#420 the watch log carries its own outcome for it" \
  "grep -q 'claude-sync watch: restarting from claude-sync' <<< \"\$out_ws\""
# The positive first, in this same fixture, or the absence below is a needle that
# appears nowhere and passes however the wording moves (L159, and the absence needle
# scan is what caught exactly that here). A tick that really had nothing to send is
# what the refusal must not be mistaken for, so it is the one to establish.
cat > "$WS_FS" <<'FSEOF'
#!/usr/bin/env bash
echo one
FSEOF
chmod +x "$WS_FS"
out_ws_none="$(SYNC_FSWATCH="$WS_FS" SYNC_WATCH_SEND="printf 'SEND-OUTCOME nothing\n'" \
  CLAUDE_HOME="$WS_HOME" SYNC_REPO="$WORK/watch-stale-repo-unused" SYNC_NO_NOTIFY=1 \
  bash "$WS_SELF" watch 2>&1 || true)"
check "#420 a tick with nothing to send is logged as exactly that" \
  "grep -q 'watch: nothing to send' <<< \"\$out_ws_none\""
check "#420 and never reports it as nothing to send" \
  "! grep -q 'watch: nothing to send' <<< \"\$out_ws\""


section "== a watch daemon older than the claude-sync on disk restarts onto it, or says why it cannot (#1569) =="
# #420 made a stale daemon refuse to send, and left recovery to the daily timer or a pull by hand.
# From 2026-10-22 16:44 to 2026-10-23 08:22 ET the personal MacBook logged that refusal 84 times and
# sent and received nothing, with a log line as the only signal (L13, L357). Dan decided on
# 2026-10-23: "Restart itself". So a stale daemon whose newer copy RUNS exits cleanly, after
# releasing the sync lock, and launchd starts it again on the newer one; one whose newer copy is
# broken keeps refusing, because exiting into it would crash loop, and says so where a person looks.
#
# No clock is involved anywhere below and nothing waits on time: the only deadline the tick reaches
# is the sync lock's, set to zero where a held lock is the point (L290, L524).
WR="$WORK/watch-restart"; mkdir -p "$WR/home/hooks" "$WR/clone" "$WR/agents"
WR_SELF="$WR/clone/claude-sync"; WR_HITS="$WR/hits"; WR_FS="$WR/fake-fswatch"
WR_NOTES="$WR/notes"; WR_NOTIFIER="$WR/notifier"
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$*" >> "%s"\n' "$WR_NOTES" > "$WR_NOTIFIER"; chmod +x "$WR_NOTIFIER"
wr_sha(){ { shasum -a 256 "$1" 2>/dev/null || sha256sum "$1"; } | awk 'NR==1{print substr($1,1,12)}'; }
# Every case starts from the tool as it ships, a free lock, no hold and no records.
wr_fresh(){
  cp "$SCRIPT" "$WR_SELF"; chmod +x "$WR_SELF"
  rm -rf "$WR/clone/.sync-lock" "$WR/clone/.watch-restarted" "$WR/clone/.watch-stale" \
    "$WR/hold" "$WR/watch.pid" "$WR/fs.pid" "$WR/next"
  : > "$WR_HITS"; : > "$WR_NOTES"
}
# How the file under the running daemon moves before an event, written by REPLACING it, which is how
# a pull really moves it (#420's fixture says why appending would be a different fault).
#   $1 newer | unparseable | failing | none     $2 exit | linger | two
# linger leaves the stand in for fswatch running after its one event, as the real one does, so a
# daemon that waited for fswatch's next write to end it would sit here until the stand in's own
# sleep ran out. two sends a second event straight after the first.
wr_fake(){
  local move=""
  case "$1" in
    newer)       move="cp '$WR_SELF' '$WR/next'; printf '\\n# a later version of the tool\\n' >> '$WR/next'; mv '$WR/next' '$WR_SELF'" ;;
    unparseable) move="cp '$WR_SELF' '$WR/next'; printf '\\nif then\\n' >> '$WR/next'; mv '$WR/next' '$WR_SELF'" ;;
    failing)     move="awk 'NR==2{print \"exit 7\"} {print}' '$WR_SELF' > '$WR/next'; mv '$WR/next' '$WR_SELF'" ;;
  esac
  {
    printf '#!/usr/bin/env bash\n'
    printf 'echo "$$" > "%s"\n' "$WR/fs.pid"
    [ -n "$move" ] && printf '%s\n' "$move"
    case "$1" in none) ;; *) printf 'echo one\n' ;; esac
    case "$2" in
      linger) printf 'exec sleep 20\n' ;;
      two)    printf 'echo two\n' ;;
    esac
  } > "$WR_FS"
  chmod +x "$WR_FS"
}
wr_watch(){
  SYNC_FSWATCH="$WR_FS" SYNC_WATCH_SEND="printf 'x\n' >> '$WR_HITS'" CLAUDE_HOME="$WR/home" \
    SYNC_REPO="$WR/clone" SYNC_NO_NOTIFY=1 SYNC_NOTIFIER="$WR_NOTIFIER" SYNC_HOSTNAME=wr-mac \
    SYNC_WATCH_PID_FILE="$WR/watch.pid" SYNC_HOLD_FILE="$WR/hold" env "$@" bash "$WR_SELF" watch 2>&1
}
# grep -c prints 0 AND fails on an empty file, so a `|| echo 0` would print a second zero.
wr_lines(){ local n; n="$(grep -c . "$1" 2>/dev/null)"; printf '%s' "${n:-0}"; }

# A NEWER COPY THAT RUNS: exit cleanly, after the lock, and without waiting on fswatch.
wr_fresh; WR_OLD="$(wr_sha "$WR_SELF")"
wr_fake newer linger
wr_t0="$(date +%s)"
out_wr_a="$(wr_watch)"; rc_wr_a=$?
wr_secs=$(( $(date +%s) - wr_t0 ))
WR_NEW="$(wr_sha "$WR_SELF")"
dbg "#1569 restart: rc=$rc_wr_a secs=$wr_secs: $out_wr_a"
check "#1569 the fixture really moved the file under the running daemon" "[ '$WR_OLD' != '$WR_NEW' ]"
check "#1569 a daemon older than a working claude-sync on disk exits, and exits cleanly" "[ '$rc_wr_a' = 0 ]"
check "#1569 and sends nothing on its old code on the way out" "[ \"\$(wr_lines '$WR_HITS')\" = 0 ]"
check "#1569 the log says it is restarting, from which script to which" \
  "line_has \"\$out_wr_a\" 'claude-sync watch: restarting' 'from claude-sync $WR_OLD to $WR_NEW'"
check "#1569 it released the sync lock before it exited" "[ ! -e '$WR/clone/.sync-lock' ]"
check "#1569 and removed its pid file, so the watcher launchd starts next is not refused" "[ ! -e '$WR/watch.pid' ]"
# The real fswatch writes only when a file changes, so a daemon that left fswatch to die of its next
# write would sit there, exited in its own log and running in fact, until somebody saved something.
check "#1569 it ends fswatch itself rather than waiting for its next event" "[ '$wr_secs' -lt 15 ]"
check "#1569 and the stand in for fswatch is no longer running" \
  "! kill -0 \"\$(cat '$WR/fs.pid' 2>/dev/null || echo 999999)\" 2>/dev/null"
check "#1569 it leaves a record for the next watcher of what it restarted from" "[ -s '$WR/clone/.watch-restarted' ]"

# THE WATCHER LAUNCHD STARTS NEXT. The edit that revealed the stale daemon was refused, not sent, and
# fswatch reports only changes made after it starts, so without a send of its own on the way up that
# edit would wait for the next one (L368).
wr_fake none exit
out_wr_b="$(wr_watch)"
dbg "#1569 next watcher: $out_wr_b"
check "#1569 the next watcher says it restarted, onto which script and from which" \
  "line_has \"\$out_wr_b\" 'claude-sync watch: restarted' 'onto claude-sync $WR_NEW from $WR_OLD'"
check "#1569 and sends what changed while it was down, with no edit to prompt it" "[ \"\$(wr_lines '$WR_HITS')\" = 1 ]"
check "#1569 the record of the restart is consumed" "[ ! -e '$WR/clone/.watch-restarted' ]"
# The control: a watcher started any other way (a login, a pull's kickstart) does not send on its own.
: > "$WR_HITS"
out_wr_b2="$(wr_watch)"
check "#1569 a watcher started with no restart behind it sends nothing until an edit" "[ \"\$(wr_lines '$WR_HITS')\" = 0 ]"
check "#1569 and does not claim to have restarted" "! grep -q 'claude-sync watch: restarted' <<< \"\$out_wr_b2\""

# A NEWER COPY THAT DOES NOT PARSE. Exiting into it would leave launchd starting a script that dies at
# once, every ten seconds, so the daemon keeps refusing and the case is reported where people look.
wr_fresh; WR_OLD="$(wr_sha "$WR_SELF")"
wr_fake unparseable two
out_wr_c="$(wr_watch SYNC_NO_NOTIFY=0)"; rc_wr_c=$?
WR_BAD="$(wr_sha "$WR_SELF")"
dbg "#1569 unparseable: rc=$rc_wr_c: $out_wr_c"
check "#1569 the fixture's newer copy really does not parse" "! bash -n '$WR_SELF' 2>/dev/null"
check "#1569 a daemon whose newer claude-sync does not parse does not restart onto it" \
  "! grep -q 'claude-sync watch: restarting' <<< \"\$out_wr_c\""
check "#1569 and leaves no restart record behind" "[ ! -e '$WR/clone/.watch-restarted' ]"
check "#1569 it still refuses to send on its old code" "[ \"\$(wr_lines '$WR_HITS')\" = 0 ]"
check "#1569 the log says why, naming both scripts" \
  "line_has \"\$out_wr_c\" 'NOT sent and NOT restarted' 'does not parse' '$WR_OLD' '$WR_BAD'"
check "#1569 it released the lock it tested under" "[ ! -e '$WR/clone/.sync-lock' ]"
check "#1569 it is recorded, for status and the session notice" "[ -s '$WR/clone/.watch-stale' ]"
check "#1569 the record counts both refused ticks" \
  "[ \"\$(awk 'NR==1{print \$2}' '$WR/clone/.watch-stale')\" = 2 ]"
check "#1569 a desktop notification is posted once for the stretch, not on every tick" \
  "[ \"\$(wr_lines '$WR_NOTES')\" = 1 ]"
stuck_wr_c="$(CLAUDE_HOME="$WR/home" SYNC_REPO="$WR/clone" SYNC_NO_NOTIFY=1 bash "$SCRIPT" stuck 2>&1)"
dbg "#1569 stuck: $stuck_wr_c"
check "#1569 claude-sync stuck reports it as its own kind, in words" \
  "line_has \"\$stuck_wr_c\" '^watcher-stale' 'does not parse' '$WR_BAD'"
wr_sentence="$(printf '%s\n' "$stuck_wr_c" | awk -F'\t' '$1=="watcher-stale"{print $4}')"
st_wr_c="$(CLAUDE_HOME="$WR/home" SYNC_REPO="$WR/clone" SYNC_NO_GIT=1 SYNC_NO_NOTIFY=1 \
  SYNC_CLONE_REGISTRY="$WR/noreg" bash "$SCRIPT" status 2>&1)"
check "#1569 and status prints exactly that sentence" \
  "[ -n \"\$wr_sentence\" ] && grep -qF -- \"\$wr_sentence\" <<< \"\$st_wr_c\""

# A NEWER COPY THAT PARSES BUT CANNOT RUN: its own words, because the cause is different (L11).
wr_fresh
wr_fake failing exit
out_wr_d="$(wr_watch)"
dbg "#1569 failing: $out_wr_d"
check "#1569 a newer claude-sync that exits on a harmless run is not restarted onto either" \
  "! grep -q 'claude-sync watch: restarting' <<< \"\$out_wr_d\""
check "#1569 and the log says it parses but exited, and with what" \
  "line_has \"\$out_wr_d\" 'NOT sent and NOT restarted' 'exited 7'"

# THE STRETCH ENDS IN THE SAME DAEMON: the broken copy is replaced by one that runs, and the next tick
# restarts and clears the record. The stand in waits for the record the first tick writes, rather
# than for a length of time (L290), and gives up after its own bound so a fault cannot hang the run.
wr_fresh
cat > "$WR_FS" <<FSEOF
#!/usr/bin/env bash
cp '$WR_SELF' '$WR/good'
cp '$WR_SELF' '$WR/next'; printf '\\nif then\\n' >> '$WR/next'; mv '$WR/next' '$WR_SELF'
echo one
n=0
while [ ! -s '$WR/clone/.watch-stale' ] && [ "\$n" -lt $((HANG_S * 10)) ]; do sleep 0.1; n=\$((n+1)); done
cp '$WR/good' '$WR/next'; printf '\\n# fixed\\n' >> '$WR/next'; mv '$WR/next' '$WR_SELF'
echo two
FSEOF
chmod +x "$WR_FS"
out_wr_e="$(wr_watch)"; rc_wr_e=$?
dbg "#1569 recovery: rc=$rc_wr_e: $out_wr_e"
check "#1569 set up: the first tick refused onto the broken copy" "grep -q 'NOT sent and NOT restarted' <<< \"\$out_wr_e\""
check "#1569 once a copy that runs is on disk the same daemon restarts onto it" \
  "grep -q 'claude-sync watch: restarting' <<< \"\$out_wr_e\" && [ '$rc_wr_e' = 0 ]"
check "#1569 and the record of the stuck stretch is gone" "[ ! -e '$WR/clone/.watch-stale' ]"

# MID APPLY IT WAITS. Another run on this Mac holds the sync lock, which is what a pull applying a
# newer claude-sync looks like, so the daemon neither exits under it nor breaks the lock.
wr_fresh
mkdir -p "$WR/clone/.sync-lock"
printf '%s\n' "$$" > "$WR/clone/.sync-lock/pid"
printf 'wr-mac\n' > "$WR/clone/.sync-lock/host"
printf 'a claude-sync pull\n' > "$WR/clone/.sync-lock/command"
wr_fake newer exit
out_wr_f="$(wr_watch SYNC_LOCK_WAIT=0)"
dbg "#1569 lock held: $out_wr_f"
check "#1569 a daemon that finds the sync lock held does not restart" "! grep -q 'claude-sync watch: restarting' <<< \"\$out_wr_f\""
check "#1569 and says it waits, naming the run holding the lock" \
  "line_has \"\$out_wr_f\" 'restart onto it waits' 'a claude-sync pull \\(process $$'"
check "#1569 it left the other run's lock exactly as it found it" \
  "[ \"\$(cat '$WR/clone/.sync-lock/pid' 2>/dev/null)\" = '$$' ]"
check "#1569 it sends nothing meanwhile" "[ \"\$(wr_lines '$WR_HITS')\" = 0 ]"
check "#1569 and leaves no restart record" "[ ! -e '$WR/clone/.watch-restarted' ]"
rm -rf "$WR/clone/.sync-lock"

# A HOLD IN FORCE. A hold is taken while somebody commits by hand, often in this very clone, so the
# file on disk may be mid change; a held daemon sends nothing anyway, so it restarts once it lifts.
wr_fresh
printf '%s %s %s %s\n' "$(( $(date +%s) + 3600 ))" "$(date +%s)" wr-mac "committing by hand" > "$WR/hold"
wr_fake newer exit
out_wr_g="$(wr_watch)"
dbg "#1569 held: $out_wr_g"
check "#1569 a held daemon does not restart while the hold lasts" "! grep -q 'claude-sync watch: restarting' <<< \"\$out_wr_g\""
check "#1569 and says the restart waits for the hold" "line_has \"\$out_wr_g\" 'NOT sent' 'once the hold lifts'"
check "#1569 the hold is left in place" "[ -f '$WR/hold' ]"
check "#1569 and nothing is sent" "[ \"\$(wr_lines '$WR_HITS')\" = 0 ]"

# LAUNCHD STARTS IT AGAIN. A clean exit is only a restart if the installed agent keeps the job alive
# UNCONDITIONALLY: a KeepAlive dictionary with SuccessfulExit false would leave an exit 0 dead. No
# ThrottleInterval is set, so launchd's default of ten seconds applies, which delays a respawn only
# for a job that ran under ten seconds; a daemon old enough to be stale has run far longer.
SYNC_LAUNCHAGENTS="$WR/agents" SYNC_NO_LAUNCHCTL=1 SYNC_FSWATCH="$WR_FS" CLAUDE_HOME="$WR/home" \
  SYNC_ZSHRC="$WR/zshrc" bash "$SCRIPT" install-autosync >/dev/null 2>&1
WR_PL="$WR/agents/com.claudesync.watch.plist"
check "#1569 the watch agent keeps the job alive unconditionally, so a clean exit is restarted" \
  "grep -q '<key>KeepAlive</key><true/>' '$WR_PL'"
if command -v plutil >/dev/null 2>&1; then
  check "#1569 and launchd's own parser reads KeepAlive as the boolean true" \
    "[ \"\$(plutil -extract KeepAlive raw -o - '$WR_PL' 2>/dev/null)\" = true ]"
fi
check "#1569 with no SuccessfulExit condition and no ThrottleInterval of its own" \
  "! grep -q -e SuccessfulExit -e ThrottleInterval '$WR_PL'"
check "#1569 and it starts at load, so a login brings it up too" "grep -q '<key>RunAtLoad</key><true/>' '$WR_PL'"


section "== a watcher that keeps ending as soon as it starts stops being restarted, and says so (#1594) =="
# #1569 made a stale watcher exit so that launchd starts it again on the newer claude-sync, guarded
# by the self test a pull uses: the newer copy must parse and finish `status`. A copy that passes
# that and fails only as the watcher exits again at once, and the watch agent's unconditional
# KeepAlive has launchd start it again every ten seconds, for ever, with one dying line in the log
# each time as the only trace; a pull's own restart of the watcher had the same exposure. So every
# start is recorded in the clone against the copy it runs, and a start that finds that same copy
# started more than three times in five minutes stops there: it stays up, so launchd has nothing to
# restart, sends nothing, records the stretch in .watch-stale for stuck, status and the session
# notice, notifies once, and hands over to the next claude-sync that runs once one is on disk.
#
# Nothing here waits on the real clock. The start times are injected (SYNC_WATCH_NOW), so the window
# is crossed by setting the clock (L290, L524); the parked watcher's poll is a tenth of a second; and
# every wait is on a condition, bounded, and stops at once if the process it waits on has gone.
WL="$WORK/watch-loop"; mkdir -p "$WL/home/hooks" "$WL/clone"
WL_SELF="$WL/clone/claude-sync"; WL_HITS="$WL/hits"; WL_FS="$WL/fake-fswatch"
WL_NOTES="$WL/notes"; WL_NOTIFIER="$WL/notifier"
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$*" >> "%s"\n' "$WL_NOTES" > "$WL_NOTIFIER"; chmod +x "$WL_NOTIFIER"
printf '#!/usr/bin/env bash\necho one\n' > "$WL_FS"; chmod +x "$WL_FS"
wl_sha(){ { shasum -a 256 "$1" 2>/dev/null || sha256sum "$1"; } | awk 'NR==1{print substr($1,1,12)}'; }
# grep -c prints 0 AND fails on an empty file, so a `|| echo 0` would print a second zero.
wl_lines(){ local n; n="$(grep -c . "$1" 2>/dev/null)"; printf '%s' "${n:-0}"; }
# A copy that fails ONLY as the watcher: it exits 7 where a watcher starts watching, after everything
# a start does first, and nowhere else. $1 is appended, so two such copies can differ. Written by
# REPLACING the file, which is how a pull moves it.
wl_looping(){
  awk -v tag="$1" '/^  local paths=\(\) d$/ && !done { print "  exit 7"; done = 1 } { print } END { print "# " tag }' \
    "$SCRIPT" > "$WL/next"
  chmod +x "$WL/next"; mv "$WL/next" "$WL_SELF"
}
wl_fresh(){
  rm -rf "$WL/clone/.sync-lock" "$WL/clone/.watch-restarted" "$WL/clone/.watch-stale" \
    "$WL/clone/.watch-starts" "$WL/watch.pid" "$WL/log"
  : > "$WL_HITS"; : > "$WL_NOTES"
}
wl_watch(){   # $1 = the clock, as an epoch
  # The bound at the tool's own default: the lift the top of this file applies to every other
  # section is removed, so what is tested is what ships.
  env -u SYNC_WATCH_LOOP_MAX -u SYNC_WATCH_LOOP_WINDOW SYNC_WATCH_NOW="$1" SYNC_WATCH_PARK_POLL=0.1 \
    SYNC_FSWATCH="$WL_FS" SYNC_WATCH_SEND="printf 'x\n' >> '$WL_HITS'" CLAUDE_HOME="$WL/home" \
    SYNC_REPO="$WL/clone" SYNC_NO_NOTIFY=0 SYNC_NOTIFIER="$WL_NOTIFIER" SYNC_HOSTNAME=wl-mac \
    SYNC_WATCH_PID_FILE="$WL/watch.pid" SYNC_HOLD_FILE="$WL/hold" bash "$WL_SELF" watch
}
# Waits until $2 holds, up to the hang ceiling (#1679), and no longer than process $1 lives: a
# watcher that exits rather than park fails the checks below at once instead of after the bound.
wl_wait(){   # $1 = a pid   $2 = a condition
  hang_wait "{ $2; } || ! kill -0 $1 2>/dev/null"
  return 0
}
wl_field(){ awk -v f="$1" 'NR==1{print $f}' "$WL/clone/.watch-stale" 2>/dev/null; }

# THE FIXTURE IS THE FAULT THE ISSUE DESCRIBES, or every check below is about some other fault (L48):
# it passes the very self test a restart is guarded by, and it fails as the watcher.
wl_fresh; wl_looping one; WL_LOOP="$(wl_sha "$WL_SELF")"
mkdir -p "$WL/selftest/home" "$WL/selftest/repo/payload"
printf '{"hooks":{}}\n' > "$WL/selftest/home/settings.json"
CLAUDE_HOME="$WL/selftest/home" SYNC_REPO="$WL/selftest/repo" SYNC_NO_GIT=1 SYNC_NO_NOTIFY=1 \
  SYNC_LOCK="$WL/selftest/lock" bash "$WL_SELF" status >/dev/null 2>&1; rc_wl_st=$?
check "#1594 the fixture passes the self test a restart onto it is guarded by" "[ '$rc_wl_st' = 0 ]"
out_wl_1="$(wl_watch 1000 2>&1)"; rc_wl_1=$?
out_wl_2="$(wl_watch 1010 2>&1)"; rc_wl_2=$?
out_wl_3="$(wl_watch 1020 2>&1)"; rc_wl_3=$?
dbg "#1594 starts 1 to 3: $rc_wl_1 $rc_wl_2 $rc_wl_3: $out_wl_3"
check "#1594 and it fails as the watcher, every time it is started" "[ '$rc_wl_1 $rc_wl_2 $rc_wl_3' = '7 7 7' ]"
check "#1594 three starts of one copy in twenty seconds are not yet called a loop" "[ ! -e '$WL/clone/.watch-stale' ]"
check "#1594 and nobody is notified about them" "[ \"\$(wl_lines '$WL_NOTES')\" = 0 ]"

# THE FOURTH START OF THE SAME COPY INSIDE FIVE MINUTES STOPS THERE.
wl_watch 1030 > "$WL/log" 2>&1 &
wl_job=$!
wl_wait "$wl_job" "[ -s '$WL/clone/.watch-stale' ] && grep -q 'NOT watching' '$WL/log'"
WL_PID="$(head -1 "$WL/watch.pid" 2>/dev/null || true)"
out_wl_4="$(cat "$WL/log" 2>/dev/null)"
dbg "#1594 fourth start: $out_wl_4"
check "#1594 the fourth start stays up rather than end, so launchd has nothing to restart" "kill -0 '$wl_job' 2>/dev/null"
check "#1594 it is the watcher of record: the pid file names it, so no second one starts beside it" \
  "[ -n '$WL_PID' ] && kill -0 '$WL_PID' 2>/dev/null"
check "#1594 it sends nothing" "[ \"\$(wl_lines '$WL_HITS')\" = 0 ]"
check "#1594 the log says it is not watching, which copy, and why" \
  "line_has \"\$out_wl_4\" 'claude-sync watch: NOT watching' '$WL_LOOP' 'started 4 times'"
check "#1594 it records the stretch, for stuck, status and the session notice" "[ -s '$WL/clone/.watch-stale' ]"
check "#1594 the record names the copy, on disk and running" \
  "[ \"\$(wl_field 3) \$(wl_field 4)\" = '$WL_LOOP $WL_LOOP' ]"
check "#1594 and says why: four starts inside the five minute window" "[ \"\$(wl_field 5)\" = loop:4:300 ]"
check "#1594 one desktop notification is posted" "[ \"\$(wl_lines '$WL_NOTES')\" = 1 ]"
stuck_wl="$(CLAUDE_HOME="$WL/home" SYNC_REPO="$WL/clone" SYNC_NO_NOTIFY=1 bash "$SCRIPT" stuck 2>&1)"
dbg "#1594 stuck: $stuck_wl"
check "#1594 claude-sync stuck reports it as its own kind, in words" \
  "line_has \"\$stuck_wl\" '^watcher-looping' '$WL_LOOP' 'started 4 times'"
check "#1594 and not as a watcher stuck on an older copy, which is a different fault" \
  "! grep -q '^watcher-stale' <<< \"\$stuck_wl\""
wl_sentence="$(printf '%s\n' "$stuck_wl" | awk -F'\t' '$1=="watcher-looping"{print $4}')"
st_wl="$(CLAUDE_HOME="$WL/home" SYNC_REPO="$WL/clone" SYNC_NO_GIT=1 SYNC_NO_NOTIFY=1 \
  SYNC_CLONE_REGISTRY="$WL/noreg" bash "$SCRIPT" status 2>&1)"
check "#1594 and status prints exactly that sentence" \
  "[ -n \"\$wl_sentence\" ] && grep -qF -- \"\$wl_sentence\" <<< \"\$st_wl\""

# ENDED AND STARTED AGAIN INSIDE THE WINDOW (somebody ends it, the Mac restarts): it stops at once
# again, as the same stretch, and the desktop is not told twice.
[ -n "$WL_PID" ] && kill "$WL_PID" 2>/dev/null
wl_wait "$wl_job" "false"
wl_watch 1040 > "$WL/log" 2>&1 &
wl_job=$!
wl_wait "$wl_job" "[ \"\$(wl_field 2)\" = 2 ]"
WL_PID="$(head -1 "$WL/watch.pid" 2>/dev/null || true)"
dbg "#1594 fifth start: $(cat "$WL/log" 2>/dev/null)"
check "#1594 a fifth start in the window stays up too" "kill -0 '$wl_job' 2>/dev/null"
check "#1594 as the same stretch, counted again" "[ \"\$(wl_field 2)\" = 2 ]"
check "#1594 and with no second desktop notification" "[ \"\$(wl_lines '$WL_NOTES')\" = 1 ]"

# A CLAUDE-SYNC THAT RUNS LANDS ON DISK: the stopped watcher hands over to it, by the same restart a
# stale watcher makes, so launchd starts it on the new copy and the stretch ends.
cp "$SCRIPT" "$WL/next"; printf '\n# fixed\n' >> "$WL/next"; mv "$WL/next" "$WL_SELF"
WL_FIXED="$(wl_sha "$WL_SELF")"
wl_wait "$wl_job" "false"
wait "$wl_job"; rc_wl_5=$?
out_wl_5="$(cat "$WL/log" 2>/dev/null)"
dbg "#1594 handover: rc=$rc_wl_5: $out_wl_5"
check "#1594 once a copy that runs is on disk, the stopped watcher exits cleanly for launchd to restart" \
  "[ '$rc_wl_5' = 0 ]"
check "#1594 and says it is restarting, from which copy to which" \
  "line_has \"\$out_wl_5\" 'claude-sync watch: restarting' 'from claude-sync $WL_LOOP to $WL_FIXED'"
check "#1594 the record of the stretch is gone" "[ ! -e '$WL/clone/.watch-stale' ]"
check "#1594 the next watcher is told what it restarted from" "[ -s '$WL/clone/.watch-restarted' ]"
check "#1594 and it removed its pid file, so the next watcher is not refused" "[ ! -e '$WL/watch.pid' ]"
check "#1594 it sent nothing on the way out" "[ \"\$(wl_lines '$WL_HITS')\" = 0 ]"

# NOT A LOOP: the same copy started four times, each more than five minutes after the last.
wl_fresh; wl_looping one
wl_watch 1000 >/dev/null 2>&1; wl_watch 1400 >/dev/null 2>&1; wl_watch 1800 >/dev/null 2>&1
out_wl_6="$(wl_watch 2200 2>&1)"; rc_wl_6=$?
check "#1594 starts spread wider than the window are each restarted as usual" "[ '$rc_wl_6' = 7 ]"
check "#1594 and nothing is recorded as stuck" "[ ! -e '$WL/clone/.watch-stale' ]"

# NOT A LOOP: four starts in a minute of DIFFERENT copies, which is a run of updates landing, each
# started once, rather than one copy started again and again.
wl_fresh; wl_looping one
wl_watch 1000 >/dev/null 2>&1; wl_watch 1010 >/dev/null 2>&1; wl_watch 1020 >/dev/null 2>&1
wl_looping two
out_wl_7="$(wl_watch 1030 2>&1)"; rc_wl_7=$?
check "#1594 a start of a different copy is not counted with the starts of the last one" "[ '$rc_wl_7' = 7 ]"
check "#1594 and nothing is recorded as stuck for it" "[ ! -e '$WL/clone/.watch-stale' ]"
wl_fresh


section "== the index generator, against the wrap shapes it actually meets (#192, #194, #195) =="
# LESSONS-INDEX.md is imported by CLAUDE.md into every session in every project, and the generator
# that writes it had no test of its own. #192's word-gluing defect was found by reading the awk by
# eye, not by anything failing, and it had already shipped into the generated index: L517 rendered
# as "across everycombination of inputs".
#
# The mechanism was `sub(/^[[:space:]]+/, " ", nxt)` followed by `rest = rest nxt`. That replaces
# LEADING whitespace with a single space, so it does the right thing for an INDENTED continuation
# line and nothing at all for an unindented one, which then joins with no separator. That is why
# it was intermittent: it depended on how each author happened to wrap.
LWH="$WORK/lesswrap-home"; LWR="$WORK/lesswrap-repo"
mkdir -p "$LWH" "$LWR/payload"
echo '{"hooks":{}}' > "$LWH/settings.json"
printf '# rules\n' > "$LWH/CLAUDE.md"
# Every shape that actually occurs in the file, including the two the old code told apart by
# accident. The unindented wrap is the one that must fail before the fix and pass after (L1).
cat > "$LWH/LESSONS.md" <<'LWEOF'
# Build-time lessons

## Proof over green

- **L1. A one line rule.** Its body.
  (someproject#1)
- **L2. A rule wrapping with an indented
  continuation line.** Its body.
  (someproject#2)
- **L3. A rule wrapping with an unindented
continuation line.** Its body.
  (someproject#3)

## Data safety

- **L4. A rule whose bold marker never closes and runs to the end of the entry.
  (someproject#4)
- **L5. The rule after the unclosed one still gets its own line.** Its body.
  (someproject#5)
LWEOF
CLAUDE_HOME="$LWH" SYNC_REPO="$LWR" SYNC_NO_GIT=1 SYNC_NO_NOTIFY=1 bash "$SCRIPT" push >/dev/null 2>&1
# One file per section now (claude-config#473), so the two sections of this fixture are two
# files, and every check names the one whose section the entry is in.
LWI="$LWH/LESSONS-INDEX-proof-over-green.md"
LWD="$LWH/LESSONS-INDEX-data-safety.md"
dbg "#194 generated index: $(cat "$LWH"/LESSONS-INDEX-*.md 2>/dev/null)"
check "#194 a one line rule is carried whole" \
  "grep -qF -- '- L1. A one line rule.' '$LWI'"
check "#194 an indented wrap joins with exactly one space" \
  "grep -qF -- '- L2. A rule wrapping with an indented continuation line.' '$LWI'"
# The defect. Written out in full rather than as "no double space anywhere", because the failure
# is two WORDS fused and a check on spacing in general would pass on a line that lost a word.
check "#192 an UNINDENTED wrap joins with a space rather than gluing the words" \
  "grep -qF -- '- L3. A rule wrapping with an unindented continuation line.' '$LWI'"
check "#192 and the glued form is not what it wrote" \
  "! grep -qF -- 'unindentedcontinuation' '$LWI'"
check "#194 every entry gets a line, including the one after an unclosed marker" \
  "[ \"\$(cat $LWH/LESSONS-INDEX-*.md | grep -c '^- L[0-9]')\" = '5' ]"
check "#194 each section becomes its own file, named for the section" \
  "grep -q '^# Lessons index: Data safety' '$LWD'"
check "#194 and the entries land in the file for their own section" \
  "grep -q '^- L5\.' '$LWD' && ! grep -q '^- L5\.' '$LWI'"
check "#194 and the bodies are not" "! grep -q 'Its body' $LWH/LESSONS-INDEX-*.md"

# ---- the index and the lessons file are checked against each other (#195) ----
# Every failure path in write_lesson_index returns 0 silently, so a generation that failed or
# truncated left whatever stale index was already on disk and every session went on loading it.
# An index that is stale and one that is correct look identical to a reader (L98). The check reads
# the two FILES rather than trusting the writer, because a check living only inside the writer
# cannot see an index that was right when written and has gone stale since (L225).
printf -- '- **L6. A lesson the index has never been told about.** body\n  (someproject#6)\n' >> "$LWH/LESSONS.md"
# The index is made unwritable, so the rewrite CANNOT land and the disagreement is real rather
# than staged by editing the index into a shape the generator would never produce.
chmod 444 "$LWD"
out_lw195="$(CLAUDE_HOME="$LWH" SYNC_REPO="$LWR" SYNC_NO_GIT=1 SYNC_NO_NOTIFY=1 bash "$SCRIPT" push 2>&1 || true)"
chmod 644 "$LWD"
dbg "#195 push with an unwritable index: $out_lw195"
check "#195 an index that does not match its lessons file is reported" \
  "case \"\$out_lw195\" in *'lessons index files'*) true ;; *) false ;; esac"
# It has to name the numbers, or the reader is told the two disagree and has to diff them by hand
# to learn which lesson is missing (L11, L80).
check "#195 and it names the lesson the index is missing" \
  "case \"\$out_lw195\" in *L6*) true ;; *) false ;; esac"

# The control, and it is what keeps the check from being a permanent complaint: a healthy pair
# says nothing at all. A warning printed on every run is one nobody reads (L36).
out_lw195b="$(CLAUDE_HOME="$LWH" SYNC_REPO="$LWR" SYNC_NO_GIT=1 SYNC_NO_NOTIFY=1 bash "$SCRIPT" push 2>&1 || true)"
dbg "#195 push once the index can be written: $out_lw195b"
check "#195 a matching pair is silent" \
  "case \"\$out_lw195b\" in *'does not match'*|*'disagree'*) false ;; *) true ;; esac"
check "#195 and the missing lesson is in the index now" \
  "grep -qF -- '- L6. A lesson the index has never been told about.' '$LWD'"


section "== an unreadable lesson entry is reported where it IS, not where it came from (#248, #249) =="
# The message said "a lesson entry that ARRIVED is not written as ...", and the comment above it
# stated the assumption outright: "this is the path such an entry actually arrives on, since the
# other Mac is where somebody wrote it". On 2026-08-31 a pull on Dans-MacBook-Pro reported L530
# that way, and git history shows L530 was never in the shared payload: it was written on that
# same Mac and had been held back unsent. Anyone acting on the message goes and investigates a
# Mac that had nothing wrong with it.
#
# It was also reported only on the sync paths, so a locally written entry was invisible until one
# happened to run: absent from the index that loads into every session, unreachable by
# `claude-sync lesson`, by the duplicate check and by the number minter, with nothing saying so
# (#249). There is ONE reporter now, called from the place that regenerates the index, so it
# speaks whenever the lessons file is next read at all and says all three consequences at once.
MLB="$WORK/mallesson-bare.git"; git init -q --bare -b main "$MLB"
MLA="$WORK/mallesson-A"; git clone -q "$MLB" "$MLA" 2>/dev/null
MLHA="$WORK/mallesson-homeA"; mkdir -p "$MLHA"
echo '{"hooks":{}}' > "$MLHA/settings.json"
printf '# rules\n' > "$MLHA/CLAUDE.md"
printf '# Lessons\n\n## Proof over green\n\n- **L1. A readable one.** body\n' > "$MLHA/LESSONS.md"

# Mac A publishes a clean file, Mac B receives it, and then B writes a bad entry of its OWN and
# pulls. That is the exact shape of the 2026-08-31 report: the entry is local and unsent, and the
# PULL is what reported it, claiming it arrived.
CLAUDE_HOME="$MLHA" SYNC_REPO="$MLA" SYNC_NO_NOTIFY=1 SYNC_NO_SEND_TESTS=1 bash "$SCRIPT" send >/dev/null 2>&1
MLBB="$WORK/mallesson-B"; git clone -q "$MLB" "$MLBB" 2>/dev/null
MLHB="$WORK/mallesson-homeB"; mkdir -p "$MLHB"
echo '{"hooks":{}}' > "$MLHB/settings.json"
CLAUDE_HOME="$MLHB" SYNC_REPO="$MLBB" SYNC_NO_NOTIFY=1 SYNC_NO_HOOK_TESTS=1 bash "$SCRIPT" pull >/dev/null 2>&1
printf -- '- L2. Written on this Mac in a shape nothing can read.\n' >> "$MLHB/LESSONS.md"
out_ml_local="$(CLAUDE_HOME="$MLHB" SYNC_REPO="$MLBB" SYNC_NO_NOTIFY=1 SYNC_NO_HOOK_TESTS=1 bash "$SCRIPT" pull 2>&1 || true)"
dbg "#248 pull with a locally written bad entry: $out_ml_local"
check "#248 an entry written here is reported" \
  "case \"\$out_ml_local\" in *'LESSONS.md'*) true ;; *) false ;; esac"
check "#248 and it is NOT described as having arrived" \
  "case \"\$out_ml_local\" in *ARRIVED*) false ;; *) true ;; esac"
check "#248 and it says the entry was written on this Mac" \
  "case \"\$out_ml_local\" in *'ON THIS MAC'*) true ;; *) false ;; esac"
# All three consequences in the one message, because they have one remedy and three separate
# sentences in three places is how the same fault gets fixed once and reported twice (#249, L11).
check "#249 and it says the entry is missing from the index every session loads" \
  "case \"\$out_ml_local\" in *index*) true ;; *) false ;; esac"

# Now the other direction, which is the case the old wording assumed was the only one. The bad
# entry goes up from A with the check overridden, exactly as a real one would if somebody used the
# documented escape hatch, and then lands on B.
printf '# Lessons\n\n## Proof over green\n\n- **L1. A readable one.** body\n' > "$MLHB/LESSONS.md"
printf -- '- L3. Published from the other Mac in a shape nothing can read.\n' >> "$MLHA/LESSONS.md"
CLAUDE_HOME="$MLHA" SYNC_REPO="$MLA" SYNC_NO_NOTIFY=1 SYNC_NO_SEND_TESTS=1 SYNC_SKIP_LESSON_CHECK=1 bash "$SCRIPT" send >/dev/null 2>&1
out_ml_arrived="$(CLAUDE_HOME="$MLHB" SYNC_REPO="$MLBB" SYNC_NO_NOTIFY=1 SYNC_NO_HOOK_TESTS=1 bash "$SCRIPT" pull 2>&1 || true)"
dbg "#248 pull that received a bad entry: $out_ml_arrived"
check "#248 an entry that really did arrive is reported as having arrived" \
  "case \"\$out_ml_arrived\" in *ARRIVED*) true ;; *) false ;; esac"
check "#248 and it names the entry" \
  "case \"\$out_ml_arrived\" in *L3.*) true ;; *) false ;; esac"
# The mirror of the check above. Without it "arrived" could be a word the message always carries,
# which is exactly what it was, and a check for its presence would pass on the broken version too
# (L159).
check "#248 and it does not also call that one locally written" \
  "case \"\$out_ml_arrived\" in *'ON THIS MAC'*) false ;; *) true ;; esac"

# The control. A readable file says nothing at all, or the message is printed on every run and
# stops being read (L36).
printf '# Lessons\n\n## Proof over green\n\n- **L1. A readable one.** body\n' > "$MLHB/LESSONS.md"
out_ml_clean="$(CLAUDE_HOME="$MLHB" SYNC_REPO="$MLBB" SYNC_NO_NOTIFY=1 SYNC_NO_SEND_TESTS=1 bash "$SCRIPT" send 2>&1 || true)"
check "#248 a readable lessons file is silent" \
  "case \"\$out_ml_clean\" in *'nothing can read'*) false ;; *) true ;; esac"


section "== the kept-edits line says what it measured, and old backups expire (#227, #240) =="
# The pull printed "kept local edits the shared repo has not seen yet ... they go up on the next
# send" with a file list, and the sentence reads as the COMPLETE set of what is waiting to be
# sent. On 2026-08-30 it named three files while a status dry run moments later showed five
# differing, including two skills, which change behaviour in every session. What it actually
# measures is narrower and deliberately so: the paths this apply would otherwise have reverted.
# So it says that, and points at the command that does answer the wider question (L287, L11).
KEH="$WORK/keptline-home"; KER="$WORK/keptline-repo"
KEB="$WORK/keptline-bare.git"; git init -q --bare -b main "$KEB"
git clone -q "$KEB" "$KER" 2>/dev/null
mkdir -p "$KEH/hooks"
echo '{"hooks":{}}' > "$KEH/settings.json"
printf '# rules\n' > "$KEH/CLAUDE.md"
CLAUDE_HOME="$KEH" SYNC_REPO="$KER" SYNC_NO_NOTIFY=1 SYNC_NO_SEND_TESTS=1 bash "$SCRIPT" send >/dev/null 2>&1
printf '# rules edited locally\n' > "$KEH/CLAUDE.md"
out_ke="$(CLAUDE_HOME="$KEH" SYNC_REPO="$KER" SYNC_NO_NOTIFY=1 SYNC_NO_HOOK_TESTS=1 bash "$SCRIPT" pull 2>&1 || true)"
dbg "#227 pull holding back a local edit: $out_ke"
ke_line="$(printf '%s\n' "$out_ke" | sed -n '/would have reverted/p')"
check "#227 the line still names the file it held back" \
  "case \"\$ke_line\" in *CLAUDE.md*) true ;; *) false ;; esac"
# Both facts on ONE line, because a sentence naming the files and a different sentence somewhere
# else saying where to get the full set cannot answer between them (L178).
check "#227 and the same line points at status for the whole pending set" \
  "case \"\$ke_line\" in *status*) true ;; *) false ;; esac"

# ---- backups expire on their own (#240) ----
# Every pull that overwrites a file leaves a .syncbak, and every later run reminded the user about
# all of them for ever, in the words "Nothing here removes them, so an old one stays until you do".
# The safety net is right and the only exit was deleting files by hand, so the reminder became
# permanent noise: two backups from 2026-08-31 were still being announced on every pull.
KEO="$KEH/CLAUDE.md.syncbak"; printf 'an old backup\n' > "$KEO"
KEN="$KEH/settings.json.syncbak"; printf 'a fresh backup\n' > "$KEN"
# Aged by SETTING its mtime rather than by waiting, so the test is instant and pins both ends of
# the comparison rather than betting on the clock (L130, L290).
touch -t "$(date_minus_days_stamp 120)" "$KEO" 2>/dev/null || touch -t 202501010000 "$KEO"
out_ke240="$(CLAUDE_HOME="$KEH" SYNC_REPO="$KER" SYNC_NO_NOTIFY=1 SYNC_NO_HOOK_TESTS=1 SYNC_BACKUP_KEEP_DAYS=30 bash "$SCRIPT" pull 2>&1 || true)"
dbg "#240 pull with one aged backup: $out_ke240"
check "#240 a backup past the age is removed" "[ ! -f '$KEO' ]"
check "#240 and its removal is announced rather than silent" \
  "case \"\$out_ke240\" in *CLAUDE.md.syncbak*) true ;; *) false ;; esac"
check "#240 a backup inside the age is kept" "[ -f '$KEN' ]"

# The command, for the person who wants them gone now rather than in a month.
out_ke240b="$(CLAUDE_HOME="$KEH" SYNC_REPO="$KER" SYNC_NO_NOTIFY=1 bash "$SCRIPT" clean-backups 2>&1 || true)"
dbg "#240 clean-backups: $out_ke240b"
check "#240 clean-backups removes the rest" "[ ! -f '$KEN' ]"
check "#240 and says how many it removed" \
  "case \"\$out_ke240b\" in *1*) true ;; *) false ;; esac"
# Run again with nothing to do. "Removed none" and "removed some" must not read the same (L98).
out_ke240c="$(CLAUDE_HOME="$KEH" SYNC_REPO="$KER" SYNC_NO_NOTIFY=1 bash "$SCRIPT" clean-backups 2>&1 || true)"
check "#240 and a run with nothing to remove says so in its own words" \
  "case \"\$out_ke240c\" in *'no '*|*none*) true ;; *) false ;; esac"


section "== status, the checkout's position, and one watcher (#258, #266, #196, #251) =="
# ---- #258: a payload subtree that does not exist yet ----
# The dry run reports every file under a MISSING destination as `>f.......`, whose flags mean
# nothing about this file differs, on the openrsync macOS ships. rsync 3.4.1, which the other Mac
# and the CI runner have, marks the same files `>f+++++++`, newly created. A whole directory that
# is new in the payload is exactly the case where every file in it is new, and that is the run
# where status can describe them as unchanged. status must NOT create the directory to make rsync
# happy: it is an inspection command and creating anything in the payload from it is L206.
# ONE status, carrying both answers. The fixture has two subtrees locally and only one of them in
# the payload, so the line has to name the missing one and leave the present one alone, and both
# facts come from the same measurement rather than from two runs that could differ for reasons
# nothing here controls (L159).
STH="$WORK/statusnew-home"; mkdir -p "$STH/hooks" "$STH/agents"
echo '{"hooks":{}}' > "$STH/settings.json"
printf '#!/usr/bin/env bash\n' > "$STH/hooks/brand-new.sh"
printf 'an agent\n' > "$STH/agents/already-there.md"
STR="$WORK/statusnew-repo"; mkdir -p "$STR/payload/agents"
out_258="$(CLAUDE_HOME="$STH" SYNC_REPO="$STR" SYNC_NO_GIT=1 SYNC_NO_NOTIFY=1 bash "$SCRIPT" status 2>&1)"
dbg "#258 status with no payload/hooks: $out_258"
check "#258 status says the payload has no such subtree yet" \
  "case \"\$out_258\" in *'the payload has no hooks yet'*) true ;; *) false ;; esac"
check "#258 and it did not create the directory to find that out" \
  "[ ! -d '$STR/payload/hooks' ]"
# The control, from the same run: a subtree that IS there must not carry the line, or it is
# printed on every status and stops being read (L36).
check "#258 and it says nothing about a subtree that is already there" \
  "case \"\$out_258\" in *'the payload has no agents yet'*) false ;; *) true ;; esac"

# ---- #266: the development checkout's position, reported by the pull ----
# `pull` reports what changed under ~/.claude, and nothing reported that the checkout the config
# is actually EDITED in had fallen behind. On 2026-09-02 it was 40 commits behind immediately
# after a pull. An edit made in a stale checkout looks correct locally, and pushing it builds on
# work already in the shared repo but absent there.
dbg "#266 starting"
CKB="$WORK/checkout-bare.git"; git init -q --bare -b main "$CKB"
CKA="$WORK/checkout-A"; git clone -q "$CKB" "$CKA" 2>/dev/null
CKHA="$WORK/checkout-homeA"; mkdir -p "$CKHA/hooks"
echo '{"hooks":{}}' > "$CKHA/settings.json"
printf '# rules\n' > "$CKHA/CLAUDE.md"
CKENV="SYNC_NO_NOTIFY=1 SYNC_NO_SEND_TESTS=1 SYNC_NO_HOOK_TESTS=1"
CLAUDE_HOME="$CKHA" SYNC_REPO="$CKA" SYNC_NO_NOTIFY=1 SYNC_NO_SEND_TESTS=1 bash "$SCRIPT" send >/dev/null 2>&1
# The stale checkout: a second clone taken now, then left behind while A publishes more.
CKDEV="$WORK/checkout-dev"; git clone -q "$CKB" "$CKDEV" 2>/dev/null
printf '# rules again\n' > "$CKHA/CLAUDE.md"
# A's later publishes land through fixture_land, not sends of its own (claude-config#2460).
fixture_land "$CKA" CLAUDE.md "$CKHA/CLAUDE.md"
CKB2="$WORK/checkout-B"; git clone -q "$CKB" "$CKB2" 2>/dev/null
CKHB="$WORK/checkout-homeB"; mkdir -p "$CKHB"
echo '{"hooks":{}}' > "$CKHB/settings.json"
CKREG="$WORK/checkout-clones"; printf '%s\n%s\n' "$CKB2" "$CKDEV" > "$CKREG"
# ---- claude-config#375: the stale checkout's own record of the remote ----
# Measured BEFORE the pull, because that is the state the issue is about: the dev checkout is
# genuinely behind, and git asked inside it says level, because its own origin/main was never
# fetched. The check and the thing it checks come from the same stale local ref, so it can only
# confirm it is self consistent, never that it is correct (L70).
ck375_before="$(git -C "$CKDEV" rev-list --left-right --count 'origin/main...HEAD' 2>/dev/null || echo unreadable)"
check "#375 the stale checkout really does report itself level before the pull" \
  "[ \"\$ck375_before\" = \"$(printf '0\t0')\" ]"
dbg "#266 about to pull"
out_266="$(CLAUDE_HOME="$CKHB" SYNC_REPO="$CKB2" SYNC_CLONE_REGISTRY="$CKREG" SYNC_NO_NOTIFY=1 SYNC_NO_HOOK_TESTS=1 bash "$SCRIPT" pull 2>&1 || true)"
dbg "#266 pull with a stale checkout registered: $out_266"
# Both facts on ONE line: the path and how far behind it is. A count with no path, or a path with
# no count, sends the reader to work out the other half (L178, L80).
line_266="$(printf '%s\n' "$out_266" | sed -n "\|$CKDEV|p" | sed -n '/behind/p')"
check "#266 the pull says the other checkout is behind, and by how much" \
  "case \"\$line_266\" in *'1 commit'*) true ;; *) false ;; esac"
# And the checkout's OWN record now agrees with that warning. Before this the sync script's
# sentence was the sole truthful signal, and it is only seen on a run of the script: a session that
# opens the checkout and asks git directly got a green light and then edited shared config against
# an old copy (claude-config#375).
ck375_after="$(git -C "$CKDEV" rev-list --left-right --count 'origin/main...HEAD' 2>/dev/null || echo unreadable)"
check "#375 and the checkout's own origin ref was refreshed, so git asked inside it agrees" \
  "[ \"\$ck375_after\" = \"$(printf '1\t0')\" ]"
check "#375 and that count really changed, so the refresh is what moved it" \
  "[ \"\$ck375_after\" != \"\$ck375_before\" ]"
# The control. A checkout that is level says nothing, or the line is on every pull (L36).
git -C "$CKDEV" pull -q 2>/dev/null || true
out_266b="$(CLAUDE_HOME="$CKHB" SYNC_REPO="$CKB2" SYNC_CLONE_REGISTRY="$CKREG" SYNC_NO_NOTIFY=1 SYNC_NO_HOOK_TESTS=1 bash "$SCRIPT" pull 2>&1 || true)"
check "#266 a checkout that is level is not reported" \
  "case \"\$out_266b\" in *\"$CKDEV is\"*) false ;; *) true ;; esac"
# A registered clone that has GONE is unresolvable, not up to date (L98).
CKREG2="$WORK/checkout-clones2"; printf '%s\n%s\n' "$CKB2" "$WORK/checkout-that-left" > "$CKREG2"
out_266c="$(CLAUDE_HOME="$CKHB" SYNC_REPO="$CKB2" SYNC_CLONE_REGISTRY="$CKREG2" SYNC_NO_NOTIFY=1 SYNC_NO_HOOK_TESTS=1 bash "$SCRIPT" pull 2>&1 || true)"
check "#266 a clone that has gone is reported as unanswerable, not as up to date" \
  "case \"\$out_266c\" in *'is not there any more'*) true ;; *) false ;; esac"

# A refresh that CANNOT run must not leave the checkout reading as level with nothing said. The
# count this run reports is measured here and is right either way, but the checkout's own record
# stays stale, and a session working in it would still get a green light from git (L98, L11).
CKGONE="$WORK/checkout-dev-unreachable"; git clone -q "$CKB" "$CKGONE" 2>/dev/null
git -C "$CKGONE" remote set-url origin "$WORK/no-such-bare.git"
printf '# rules a third time\n' > "$CKHA/CLAUDE.md"
fixture_land "$CKA" CLAUDE.md "$CKHA/CLAUDE.md"
CKREG3="$WORK/checkout-clones3"; printf '%s\n%s\n' "$CKB2" "$CKGONE" > "$CKREG3"
out_375="$(CLAUDE_HOME="$CKHB" SYNC_REPO="$CKB2" SYNC_CLONE_REGISTRY="$CKREG3" SYNC_NO_NOTIFY=1 SYNC_NO_HOOK_TESTS=1 bash "$SCRIPT" pull 2>&1 || true)"
line_375="$(printf '%s\n' "$out_375" | sed -n "\|$CKGONE|p" | sed -n '/behind/p')"
check "#375 a checkout whose remote cannot be reached is still reported as behind" \
  "[ -n \"\$line_375\" ]"
check "#375 and the same line says its own record could not be refreshed" \
  "case \"\$line_375\" in *'could not be refreshed'*) true ;; *) false ;; esac"

# ---- #196: every send outcome reaches the log, not only the failures ----
# Local config changes sat unsent for 29 hours on 2026-08-23 while the watch daemon was running,
# and nothing reported it. The watch loop wrote a line ONLY when a send failed, so the log could
# not tell a watcher sending normally from one that had stopped: in 22 KB covering weeks there was
# exactly one line, a network blip. That is L98 exactly.
WOB="$WORK/watchout-bare.git"; git init -q --bare -b main "$WOB"
WOR="$WORK/watchout-repo"; git clone -q "$WOB" "$WOR" 2>/dev/null
WOH="$WORK/watchout-home"; mkdir -p "$WOH/hooks"
echo '{"hooks":{}}' > "$WOH/settings.json"
printf '# rules\n' > "$WOH/CLAUDE.md"
out_196="$(CLAUDE_HOME="$WOH" SYNC_REPO="$WOR" SYNC_IN_WATCH=1 SYNC_NO_NOTIFY=1 SYNC_NO_SEND_TESTS=1 env bash "$SCRIPT" send 2>&1)"
dbg "#196 a watcher send that published: $out_196"
check "#196 a send that published says so in a shape the watcher can read" \
  "case \"\$out_196\" in *'SEND-OUTCOME sent'*) true ;; *) false ;; esac"
out_196b="$(CLAUDE_HOME="$WOH" SYNC_REPO="$WOR" SYNC_IN_WATCH=1 SYNC_NO_NOTIFY=1 SYNC_NO_SEND_TESTS=1 env bash "$SCRIPT" send 2>&1)"
check "#196 and a send with nothing to publish says THAT, distinctly" \
  "case \"\$out_196b\" in *'SEND-OUTCOME nothing'*) true ;; *) false ;; esac"
# The control, and it is the reason the marker is conditional: a person running send by hand has
# the sentences and does not need a token in their output.
out_196c="$(CLAUDE_HOME="$WOH" SYNC_REPO="$WOR" SYNC_NO_NOTIFY=1 SYNC_NO_SEND_TESTS=1 bash "$SCRIPT" send 2>&1)"
check "#196 and a send run by hand carries no marker" \
  "case \"\$out_196c\" in *SEND-OUTCOME*) false ;; *) true ;; esac"

# ---- #251: one watcher at a time ----
# status showed THREE watch processes on 2026-08-31 where one is expected, one started
# independently and nested two deep. They all react to the same edit, which is a concurrency
# hazard rather than clutter, and the report told the reader to fix it by hand.
WPID="$WORK/watch-pid"
WFS="$WORK/watch-fake-fswatch"
printf '#!/usr/bin/env bash\necho one\n' > "$WFS"; chmod +x "$WFS"
# A LIVE process whose command line really does look like a watcher, because the guard confirms
# what the pid IS rather than trusting the number: a stale pid is reused constantly, and a guard
# that trusts it refuses to start because something unrelated inherited it (L237, L70).
WFAKE="$WORK/claude-sync"
# A single foreground sleep, deliberately: a `while :; do sleep 3600 & wait; done` body leaves an
# hour long orphan behind the moment the parent is killed, and this suite is not allowed to leave
# processes on the machine. Its own sleep bounds it, so even a run that never reaches the kill
# below cannot leave anything for long.
printf '#!/usr/bin/env bash\nsleep 120\n' > "$WFAKE"; chmod +x "$WFAKE"
bash "$WFAKE" watch >/dev/null 2>&1 &
w_pid=$!
printf '%s\n' "$w_pid" > "$WPID"
out_251="$(CLAUDE_HOME="$WOH" SYNC_REPO="$WOR" SYNC_FSWATCH="$WFS" SYNC_WATCH_PID_FILE="$WPID" SYNC_NO_NOTIFY=1 SYNC_WATCH_SEND=true bash "$SCRIPT" watch 2>&1 || true)"
dbg "#251 a second watcher: $out_251"
check "#251 a second watcher refuses to start while one is live" \
  "case \"\$out_251\" in *'already running'*) true ;; *) false ;; esac"
check "#251 and it names the process so it can be ended" \
  "case \"\$out_251\" in *$w_pid*) true ;; *) false ;; esac"
# SIGKILL, which nothing can block, and then `wait` only to reap it. The process-tree helper was
# tried here and the run hung: it stops a process before walking it, and a wait on a process the
# walk did not finish killing blocks for ever, which is a worse failure than the one under test
# (L110). There is one process to end here and no tree to walk.
kill -9 "$w_pid" 2>/dev/null || true
wait "$w_pid" 2>/dev/null || true
# The control, and it is what stops the guard being a way to never start at all: a pid file left
# by a watcher that has GONE must not refuse the next one (L214).
printf '%s\n' "$w_pid" > "$WPID"
out_251b="$(CLAUDE_HOME="$WOH" SYNC_REPO="$WOR" SYNC_FSWATCH="$WFS" SYNC_WATCH_PID_FILE="$WPID" SYNC_NO_NOTIFY=1 SYNC_WATCH_SEND=true bash "$SCRIPT" watch 2>&1 || true)"
check "#251 a pid file left by a watcher that has gone does not refuse the next one" \
  "case \"\$out_251b\" in *'already running'*) false ;; *) true ;; esac"


section "== the pull hands the runner the checkout it can re-run from (#237) =="
# #237 gave run-all-tests.sh a branch that re-runs a repository-audit suite from the checkout when
# it cannot run in the deployed copy, and that branch has its own tests in
# test-run-all-tests.sh. NOTHING asserted the other half: that claude-sync actually TELLS the
# runner where the checkout is. Built is not wired, and wired is not proven (L3).
#
# Without this, removing or renaming that variable on the sync side leaves the runner's branch
# green in its own suite while the feature silently stops, and the pull goes quietly back to
# announcing an unverified gap on every run. The two halves are in different files, so nothing
# else compares them.
SYNC_NO_HOOK_TESTS=0
CKR_HOME="$WORK/checkoutvar-home"; mkdir -p "$CKR_HOME/hooks"
echo '{"hooks":{}}' > "$CKR_HOME/settings.json"
CKR_REPO="$WORK/checkoutvar-repo"; mkdir -p "$CKR_REPO/payload/hooks"
# A stub runner that reports what it was HANDED, which is the one fact under test. It prints a
# passing verdict too, so the pull takes its ordinary path and this measures the normal case.
CKR_SEEN="$WORK/checkoutvar-seen"
{ printf '#!/usr/bin/env bash\n'
  printf 'printf "%%s" "${RUN_ALL_TESTS_CHECKOUT:-<unset>}" > "%s"\n' "$CKR_SEEN"
  printf 'echo "ALL 1 SUITES PASSED"\n'
  printf 'exit 0\n'; } > "$CKR_REPO/payload/hooks/run-all-tests.sh"
chmod +x "$CKR_REPO/payload/hooks/run-all-tests.sh"
printf '# marker\n' > "$CKR_REPO/payload/hooks/ckr-marker.sh"
CLAUDE_HOME="$CKR_HOME" SYNC_REPO="$CKR_REPO" SYNC_NO_GIT=1 bash "$SCRIPT" pull >/dev/null 2>&1
ckr_seen="$(cat "$CKR_SEEN" 2>/dev/null || true)"
dbg "#237 the runner was handed: ${ckr_seen:-<nothing>}"
# The exact repo, not merely "something": a value that is set but wrong sends the re-run at a
# directory with no payload in it, where it finds no suite and changes nothing, which reads
# exactly like the variable never having been passed (L98).
check "#237 the pull tells the runner which checkout to re-run from" \
  "[ \"\$ckr_seen\" = '$CKR_REPO' ]"
# And the runner really did get a chance to report, or the check above is satisfied by a pull that
# never launched it at all (L100).
check "#237 and the runner was actually launched" "[ -f '$CKR_SEEN' ]"

SYNC_NO_HOOK_TESTS=1

section "== the runner a pull starts does not inherit the re-exec's own variables (claude-config#411) =="
# A pull re-execs claude-sync with SYNC_REEXECED, SYNC_PULL_BASE, SYNC_REPO and SYNC_LOCK exported,
# and the hook suite it then starts inherited all four. Two suites failed after every pull on
# 2026-09-17 while passing on their own: a fixture clone's `claude-sync stuck` read the REAL clone's
# record through the inherited SYNC_REPO, and a held lock check saw the inherited SYNC_LOCK (L439).
# So the variables are exported here BEFORE the pull, which is the state the runner is started in,
# and the stub reports what it can see.
SYNC_NO_HOOK_TESTS=0
IEV_HOME="$WORK/inheritenv-home"; mkdir -p "$IEV_HOME/hooks"
echo '{"hooks":{}}' > "$IEV_HOME/settings.json"
IEV_REPO="$WORK/inheritenv-repo"; mkdir -p "$IEV_REPO/payload/hooks"
IEV_SEEN="$WORK/inheritenv-seen"
{ printf '#!/usr/bin/env bash\n'
  printf 'for v in SYNC_REEXECED SYNC_PULL_BASE SYNC_REPO SYNC_LOCK; do\n'
  printf '  if [ -n "${!v+set}" ]; then printf "%%s " "$v"; fi\n'
  printf 'done > "%s"\n' "$IEV_SEEN"
  printf 'echo "ALL 1 SUITES PASSED"\n'
  printf 'exit 0\n'; } > "$IEV_REPO/payload/hooks/run-all-tests.sh"
chmod +x "$IEV_REPO/payload/hooks/run-all-tests.sh"
printf '# marker\n' > "$IEV_REPO/payload/hooks/iev-marker.sh"
CLAUDE_HOME="$IEV_HOME" SYNC_REPO="$IEV_REPO" SYNC_NO_GIT=1 \
  SYNC_REEXECED=1 SYNC_PULL_BASE=0000000 SYNC_LOCK="$WORK/inheritenv.lock" \
  bash "$SCRIPT" pull >/dev/null 2>&1
iev_seen="$(cat "$IEV_SEEN" 2>/dev/null || printf '<runner never ran>')"
dbg "#411 the runner could see: ${iev_seen:-<none of them>}"
# Launched at all, or the check below is satisfied by a pull that never started the runner (L100).
check "#411 the pull really launched the runner" "[ -f '$IEV_SEEN' ]"
check "#411 and the runner sees none of the re-exec's variables" "[ -z \"\$iev_seen\" ]"

SYNC_NO_HOOK_TESTS=1

section "== status says which automatic jobs this Mac runs, and which of them is gated (#280) =="
# claude-config#221 gates the automatic receive on CI, and the answer to "is THIS Mac gated" was a
# plist somebody had to read by hand. Two Macs could sit in different states with nothing able to
# tell them apart.
#
# The issue was filed believing the gate travelled in the plist as a SYNC_AUTOMATIC variable. It
# does not: writeplist puts only PATH in the plist's environment, and the gate turns on because
# watch_tick sets SYNC_IN_WATCH itself, inside whichever claude-sync the job runs (L61: a decision
# recorded on an issue is only true as of its date). So the divergence that can actually happen is
# a plist naming a claude-sync in a clone that has not been updated, and that is what is reported.
AJ="$WORK/autojobs"; mkdir -p "$AJ/agents-none" "$AJ/gated" "$AJ/ungated" "$AJ/gone"
AJH="$AJ/home"; mkdir -p "$AJH/hooks"; echo '{"hooks":{}}' > "$AJH/settings.json"
# writeplist records `cd <dir> && pwd`, which collapses the doubled slash the suite's temp root
# can carry, so every assertion below uses the spelling of the side it reads: the plist holds the
# normalised one (the same care the #187 section takes over a symlinked root).
AJ_GATED_PROG="$(cd "$AJ/gated" && pwd)/claude-sync"
AJ_UNGATED_PROG="$(cd "$AJ/ungated" && pwd)/claude-sync"
AJ_GONE_PROG="$(cd "$AJ/gone" && pwd)/claude-sync"
AJFS="$AJ/fake-fswatch"; printf '#!/usr/bin/env bash\nexit 0\n' > "$AJFS"; chmod +x "$AJFS"

ajstatus(){   # status with a given launch agent directory
  SYNC_LAUNCHAGENTS="$1" SYNC_CLONE_REGISTRY="$AJ/registry" CLAUDE_HOME="$AJH" SYNC_REPO="$AJ/gated" \
    SYNC_NO_GIT=1 SYNC_NO_NOTIFY=1 bash "$SCRIPT" status 2>&1
}

# THE CONTROL FOR THE WHOLE SECTION, and it is not optional. The report decides whether a copy has
# the gate by looking for the gate function's own name. Rename that function and every copy reads
# as ungated, which is the report going quietly wrong in the direction that raises a false alarm
# on a Mac that is correctly gated (L96, L103). Asserted against the script under test, so the
# rename breaks this instead.
check "#280 the script under test really does carry the marker the report looks for" \
  "grep -q 'ci_gate_blocks_pull' '$SCRIPT'"

# Neither agent installed is its own answer, not silence (L11, L98).
out_aj0="$(ajstatus "$AJ/agents-none")"
dbg "#280 no agents: $out_aj0"
check "#280 with no launch agents at all status says nothing here syncs on its own" \
  "line_has \"\$out_aj0\" 'automatic sync' 'neither launch agent'"
check "#280 and it names the command that installs them" \
  "line_has \"\$out_aj0\" 'automatic sync' 'claude-sync install-autosync'"

# A gated clone: a real copy of the script under test, with the plists written by that copy through
# the real install-autosync, so what is read is the shape that actually ships (L52).
cp "$SCRIPT" "$AJ/gated/claude-sync"; chmod +x "$AJ/gated/claude-sync"
SYNC_LAUNCHAGENTS="$AJ/agents-gated" SYNC_NO_LAUNCHCTL=1 SYNC_FSWATCH="$AJFS" \
  SYNC_INTERVAL=604800 CLAUDE_HOME="$AJH" bash "$AJ/gated/claude-sync" install-autosync >/dev/null 2>&1
check "#280 the fixture really wrote both plists" \
  "[ -f '$AJ/agents-gated/com.claudesync.timer.plist' ] && [ -f '$AJ/agents-gated/com.claudesync.watch.plist' ]"
out_aj1="$(ajstatus "$AJ/agents-gated")"
dbg "#280 gated: $out_aj1"
check "#280 the receive timer is named, with the copy it runs and how often" \
  "line_has \"\$out_aj1\" 'receive timer' '$AJ_GATED_PROG' '7 days'"
# The timer being ungated is a DELIBERATE scope decision, not a fault, so it is stated as one.
check "#280 and the timer's receive is said to be ungated" \
  "line_has \"\$out_aj1\" 'receive timer' 'not gated on CI'"
check "#280 the change watcher is named, and its receive waits for CI" \
  "line_has \"\$out_aj1\" 'change watcher' '$AJ_GATED_PROG' 'waits for CI'"

# The divergence the issue is actually about: the job points at a clone whose claude-sync predates
# the gate. The copy is real, with the gate function renamed out of it, standing in for that clone.
cp "$SCRIPT" "$AJ/ungated/claude-sync.tmp"
sed 's/ci_gate_blocks_pull/ci_gate_from_before_that_change/g' "$AJ/ungated/claude-sync.tmp" > "$AJ/ungated/claude-sync"
rm -f "$AJ/ungated/claude-sync.tmp"; chmod +x "$AJ/ungated/claude-sync"
SYNC_LAUNCHAGENTS="$AJ/agents-ungated" SYNC_NO_LAUNCHCTL=1 SYNC_FSWATCH="$AJFS" \
  CLAUDE_HOME="$AJH" bash "$AJ/ungated/claude-sync" install-autosync >/dev/null 2>&1
out_aj2="$(ajstatus "$AJ/agents-ungated")"
dbg "#280 ungated: $out_aj2"
check "#280 a watcher running a copy with no CI gate is reported as ungated" \
  "line_has \"\$out_aj2\" 'change watcher' '$AJ_UNGATED_PROG' 'NO CI gate'"
check "#280 and that line names the command that repoints it" \
  "line_has \"\$out_aj2\" 'change watcher' 'claude-sync install-autosync'"
# The two states must not read alike, or the report cannot answer the question it exists for (L11).
check "#280 and the gated wording is not also present for the ungated copy" \
  "out_lacks \"\$out_aj2\" 'waits for CI'"

# A plist naming a script that is not there is a job that cannot run at all, which is a third
# answer and not a quieter spelling of ungated (L11).
mkdir -p "$AJ/agents-gone"
cp "$AJ/agents-gated"/com.claudesync.*.plist "$AJ/agents-gone/" 2>/dev/null
sed -i.bak "s|$AJ_GATED_PROG|$AJ_GONE_PROG|g" "$AJ/agents-gone"/com.claudesync.*.plist
rm -f "$AJ/agents-gone"/*.bak
out_aj3="$(ajstatus "$AJ/agents-gone")"
dbg "#280 missing script: $out_aj3"
check "#280 a job naming a claude-sync that is not there says the job cannot run" \
  "line_has \"\$out_aj3\" 'change watcher' '$AJ_GONE_PROG' 'cannot run'"
check "#280 and a missing script is not reported as a missing gate" \
  "out_lacks \"\$out_aj3\" 'no CI gate'"

# One installed and one not: each job is answered for separately, so a Mac with only the timer is
# not reported as having no automatic sync at all.
mkdir -p "$AJ/agents-timeronly"
cp "$AJ/agents-gated/com.claudesync.timer.plist" "$AJ/agents-timeronly/"
out_aj4="$(ajstatus "$AJ/agents-timeronly")"
dbg "#280 timer only: $out_aj4"
check "#280 with only the timer installed the timer is still reported" \
  "line_has \"\$out_aj4\" 'receive timer' '7 days'"
check "#280 and the absent watcher is said to be absent" \
  "line_has \"\$out_aj4\" 'change watcher' 'not installed'"
check "#280 and that is not reported as neither agent being installed" \
  "out_lacks \"\$out_aj4\" 'neither launch agent'"

suite_alone_result
