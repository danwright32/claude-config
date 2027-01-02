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

section "== this Mac's own commit is not the shared repo's change after an offline sync (claude-config#855) =="
# A sync that cannot reach the shared repo commits this Mac's edit into its clone and dies before
# the apply, so the applied marker stays behind HEAD. Reading every commit between the two as the
# shared repo's then held back the NEXT edit to the same file, with a message blaming the shared
# repo for a change this Mac made (L111). Only commits that came from the shared repo count. The
# control is a real change from the other Mac in the same run, which must still be held back.
unset SYNC_NO_GIT
UOB="$WORK/ownunapplied-bare.git"; git init -q --bare "$UOB"
UORA="$WORK/ownunapplied-repoA"; git clone -q "$UOB" "$UORA" 2>/dev/null
UOHA="$WORK/ownunapplied-homeA"; mkdir -p "$UOHA/hooks"
echo '{"hooks":{}}' > "$UOHA/settings.json"
printf '# rules\n' > "$UOHA/CLAUDE.md"
printf '#!/bin/sh\necho own base\n' > "$UOHA/hooks/uo-own.sh"
printf '#!/bin/sh\necho theirs base\n' > "$UOHA/hooks/uo-theirs.sh"
# Executable from the start: the sync marks hooks executable, and a mode change published by the
# other Mac is a real change to this file, which would make the check below measure the mode.
chmod +x "$UOHA/hooks/uo-own.sh" "$UOHA/hooks/uo-theirs.sh"
uorun(){ # uorun <home> <repo> <command>
  env CLAUDE_HOME="$1" SYNC_REPO="$2" SYNC_HOSTNAME="$(basename "$1")" SYNC_NO_NOTIFY=1 SYNC_NO_HOOK_TESTS=1 bash "$SCRIPT" "$3" 2>&1
}
uorun "$UOHA" "$UORA" sync >/dev/null
UORB="$WORK/ownunapplied-repoB"; git clone -q "$UOB" "$UORB" 2>/dev/null
UOHB="$WORK/ownunapplied-homeB"; mkdir -p "$UOHB"; echo '{"hooks":{}}' > "$UOHB/settings.json"
uorun "$UOHB" "$UORB" pull >/dev/null
uo_branch="$(git -C "$UORA" symbolic-ref --short HEAD)"
check "#855 the fixture: both Macs start from the same published hooks" \
  "grep -q 'own base' '$UOHB/hooks/uo-own.sh' && grep -q 'theirs base' '$UOHB/hooks/uo-theirs.sh'"
# Mac A edits its own hook while the shared repo cannot be reached, so the commit stays here.
printf '#!/bin/sh\necho own first edit\n' > "$UOHA/hooks/uo-own.sh"
git -C "$UORA" remote set-url origin "$WORK/ownunapplied-unreachable.git"
uorun "$UOHA" "$UORA" sync >/dev/null
git -C "$UORA" remote set-url origin "$UOB"
check "#855 the fixture: the offline edit is committed here and the marker stayed behind it" \
  "grep -q 'own first edit' <<< \"\$(git -C '$UORA' show HEAD:payload/hooks/uo-own.sh)\" && [ \"\$(cat '$UORA/.last-applied')\" != \"\$(git -C '$UORA' rev-parse HEAD)\" ]"
# Mac B changes the other hook and publishes it: a genuine change from the shared repo.
printf '#!/bin/sh\necho theirs from B\n' > "$UOHB/hooks/uo-theirs.sh"
uorun "$UOHB" "$UORB" sync >/dev/null
# Mac A's clone takes B's commit underneath its own, with no apply after it, which is the state a
# sync interrupted between its rebase and its apply leaves.
git -C "$UORA" fetch -q origin
git -C "$UORA" -c user.name=t -c user.email=t@t rebase -q "origin/$uo_branch" >/dev/null 2>&1
check "#855 the fixture: B's change is in A's clone and not applied on A" \
  "grep -q 'theirs from B' <<< \"\$(git -C '$UORA' show HEAD:payload/hooks/uo-theirs.sh)\" && grep -q 'theirs base' '$UOHA/hooks/uo-theirs.sh'"
# Mac A edits both hooks again, then publishes.
printf '#!/bin/sh\necho own second edit\n' > "$UOHA/hooks/uo-own.sh"
printf '#!/bin/sh\necho theirs edited on A\n' > "$UOHA/hooks/uo-theirs.sh"
out_uo="$(uorun "$UOHA" "$UORA" push)"
dbg "#855 publishing after an offline sync said: $out_uo"
check "#855 this Mac's own offline commit does not hold back its next edit to that file" \
  "out_lacks \"\$out_uo\" 'NOT publishing.*uo-own'"
check "#855 and that edit reaches the shared repo" \
  "grep -q 'own second edit' <<< \"\$(git -C '$UOB' show '$uo_branch:payload/hooks/uo-own.sh')\""
# The control: the file the other Mac really changed is still held back, naming the pull.
check "#855 a file the shared repo really changed is still held back" \
  "line_has \"\$out_uo\" 'NOT publishing' 'uo-theirs'"
check "#855 and the shared repo keeps the other Mac's version of it" \
  "grep -q 'theirs from B' <<< \"\$(git -C '$UOB' show '$uo_branch:payload/hooks/uo-theirs.sh')\""
# FAILS CLOSED (L42). With no copy of the shared branch to ask, nothing can say which commits came
# from there, so every one counts as before and the file is held back rather than mirrored over.
uorun "$UOHA" "$UORA" pull >/dev/null
printf '#!/bin/sh\necho own third edit\n' > "$UOHA/hooks/uo-own.sh"
git -C "$UORA" remote set-url origin "$WORK/ownunapplied-unreachable.git"
uorun "$UOHA" "$UORA" sync >/dev/null
git -C "$UORA" update-ref -d "refs/remotes/origin/$uo_branch"
printf '#!/bin/sh\necho own fourth edit\n' > "$UOHA/hooks/uo-own.sh"
out_uo2="$(uorun "$UOHA" "$UORA" push)"
git -C "$UORA" remote set-url origin "$UOB"
dbg "#855 with no tracking ref said: $out_uo2"
check "#855 with no copy of the shared branch to ask, the file is held back as before" \
  "line_has \"\$out_uo2\" 'NOT publishing' 'uo-own'"


section "== the watch log names a file a send held back, and why (#849) =="
# Twice on 2026-10-06 the watcher held a lesson back and logged only "nothing to send". The send
# had said why, in its NOT publishing sentence (claude-config#511), but the loop kept only the
# outcome marker and threw the sentence away, so the log could not say which file waited or why
# (L98, L11). A held file is now its own outcome, and whatever a send said beside its marker
# reaches the log with the tick.
WHB="$WORK/watchheld-bare.git"; git init -q --bare -b main "$WHB"
WHR="$WORK/watchheld-repo"; git clone -q "$WHB" "$WHR" 2>/dev/null
WHH="$WORK/watchheld-home"; mkdir -p "$WHH/hooks"
echo '{"hooks":{}}' > "$WHH/settings.json"
printf '# rules\n@LESSONS.md\n' > "$WHH/CLAUDE.md"
printf '# Lessons\n\n## Proof over green\n\n- **L1. one.** body\n' > "$WHH/LESSONS.md"
WHFS="$WORK/watchheld-fswatch"
printf '#!/usr/bin/env bash\necho one\n' > "$WHFS"; chmod +x "$WHFS"
whrun(){ CLAUDE_HOME="$WHH" SYNC_REPO="$WHR" SYNC_FSWATCH="$WHFS" SYNC_NO_NOTIFY=1 SYNC_NO_SEND_TESTS=1 bash "$SCRIPT" watch 2>&1 || true; }
out_wh0="$(whrun)"
dbg "#849 first tick: $out_wh0"
check "#849 the fixture: the first tick publishes the lessons" \
  "grep -q 'watch: sent' <<< \"\$out_wh0\" && grep -q 'L1\. one' '$WHR/payload/LESSONS.md'"
# The positive first, in this same fixture (L159): a tick with genuinely nothing different still
# says exactly that, so the absence asserted further down is not a wording that appears nowhere.
out_wh1="$(whrun)"
dbg "#849 clean tick: $out_wh1"
check "#849 a tick with nothing different is still logged as nothing to send" \
  "grep -q 'watch: nothing to send' <<< \"\$out_wh1\""
# Now a lesson the send must hold back: the same number twice is a publish fault, so LESSONS.md
# waits here while every other file goes out, and nothing else differs.
printf -- '- **L1. the same number again.** body\n' >> "$WHH/LESSONS.md"
out_wh2="$(whrun)"
dbg "#849 held tick: $out_wh2"
check "#849 the fixture: the lesson really was held back" \
  "! grep -q 'the same number again' '$WHR/payload/LESSONS.md'"
check "#849 a tick that held a file back never logs nothing to send" \
  "! grep -q 'watch: nothing to send' <<< \"\$out_wh2\""
check "#849 it logs NOT sent, naming the file held back" \
  "line_has \"\$out_wh2\" 'claude-sync watch: NOT sent: ' 'LESSONS\.md' 'held back'"
check "#849 and the same line carries the send's own reason" \
  "line_has \"\$out_wh2\" 'claude-sync watch: NOT sent: ' 'the same lesson number is used twice'"
# A send run by hand still carries no marker, withheld or otherwise (#196's control).
out_wh3="$(CLAUDE_HOME="$WHH" SYNC_REPO="$WHR" SYNC_NO_NOTIFY=1 SYNC_NO_SEND_TESTS=1 bash "$SCRIPT" send 2>&1 || true)"
check "#849 a send run by hand that holds a file back carries no marker" \
  "out_lacks \"\$out_wh3\" 'SEND-OUTCOME'"
# Every hold, not only the lesson checks: the hooks block held back because this Mac's settings.json
# cannot be read is a held file too (the review of #849 found the first cut covered only four holds).
# The lesson fault is fixed first, so the hooks block is the only thing kept back.
printf '# Lessons\n\n## Proof over green\n\n- **L1. one.** body\n' > "$WHH/LESSONS.md"
whrun >/dev/null
cp "$WHH/settings.json" "$WORK/watchheld-settings-good"
printf '{ not json\n' > "$WHH/settings.json"
out_wh5="$(whrun)"
cp "$WORK/watchheld-settings-good" "$WHH/settings.json"
dbg "#849 a tick holding the hooks block: $out_wh5"
check "#849 a tick that held the hooks block back logs it as held, naming it, never nothing to send" \
  "line_has \"\$out_wh5\" 'claude-sync watch: NOT sent: ' 'settings\.hooks\.json' 'could not be read as JSON' && ! grep -q 'watch: nothing to send' <<< \"\$out_wh5\""
# Any outcome, not only this one: what a send said beside its marker reaches the log with the tick.
out_wh4="$(SYNC_FSWATCH="$WHFS" SYNC_WATCH_SEND="printf 'claude-sync: a sentence the send said\nSEND-OUTCOME sent\n'" \
  CLAUDE_HOME="$WHH" SYNC_REPO="$WHR" SYNC_NO_NOTIFY=1 bash "$SCRIPT" watch 2>&1 || true)"
dbg "#849 a sent tick with something said: $out_wh4"
check "#849 a sent tick still logs sent" \
  "grep -q 'claude-sync watch: sent' <<< \"\$out_wh4\""
check "#849 and what the send said beside its marker is in the log too" \
  "grep -q 'a sentence the send said' <<< \"\$out_wh4\""


section "== a typed receive waits its turn for the sync lock (#850) =="
# On 2026-10-06 a pull typed by hand stopped at once with "another claude-sync run is already
# running", because the watcher on the same Mac was six minutes into a send. Nothing was wrong; the
# pull just refused, and the session had to poll the lock by hand. A pull now waits for a live
# holder on this Mac, saying whose lock it is, that it is still waiting, and for how long, and
# refuses in its own words only at a named deadline (L110). While it waits it holds the place at
# the front, so a watcher tick that starts in between cannot take the lock first every time (L1012).
QWB="$WORK/qwait-bare.git"; git init -q --bare -b main "$QWB"
QWR="$WORK/qwait-repo"; git clone -q "$QWB" "$QWR" 2>/dev/null
QWH="$WORK/qwait-home"; mkdir -p "$QWH/skills/q"
mkskill "$QWH/skills/q/SKILL.md" 'Q'; echo '{"hooks":{}}' > "$QWH/settings.json"
QWLOCK="$WORK/qwait-lock"
qwenv(){ echo "CLAUDE_HOME=$QWH SYNC_REPO=$QWR SYNC_LOCK=$QWLOCK SYNC_NO_NOTIFY=1 SYNC_NO_HOOK_TESTS=1"; }
env SYNC_NO_NOTIFY=1 $(qwenv) bash "$SCRIPT" sync >/dev/null 2>&1
check "#850 the fixture: the clone has published once and holds no lock" \
  "git -C '$QWB' rev-parse -q --verify main >/dev/null && [ ! -d '$QWLOCK' ]"
# The watcher's send, as a lock a live process on THIS Mac holds and records itself in.
sleep 300 & QW_HOLDER=$!
qw_hold(){
  mkdir -p "$QWLOCK"
  printf '%s\n' "$QW_HOLDER" > "$QWLOCK/pid"
  printf '%s\n' "$(hostname -s)" > "$QWLOCK/host"
  printf '%s\n' "the change watcher's send" > "$QWLOCK/command"
}
# Waits on a CONDITION with a deadline of its own, never a fixed sleep (L290).
qw_until(){ hang_wait "$1"; }   # $1 = a command that succeeds once the state is reached
# AT THE DEADLINE: refused, in words that name the holder, the wait and the setting.
qw_hold
out_qw1="$(env SYNC_NO_NOTIFY=1 $(qwenv) SYNC_PULL_LOCK_WAIT=1 bash "$SCRIPT" pull 2>&1)"; rc_qw1=$?
dbg "#850 a pull that ran out of time: $out_qw1"
check "#850 a pull still refused at its deadline fails" "[ $rc_qw1 -ne 0 ]"
check "#850 it said, before waiting, whose lock it was waiting on" \
  "line_has \"\$out_qw1\" 'waiting' 'change watcher' \"process \$QW_HOLDER\""
check "#850 the refusal names the holder and how long it waited" \
  "line_has \"\$out_qw1\" 'waited' \"process \$QW_HOLDER\" 'SYNC_PULL_LOCK_WAIT'"
check "#850 the holder's lock is left alone" \
  "[ \"\$(cat '$QWLOCK/pid' 2>/dev/null)\" = '$QW_HOLDER' ]"
check "#850 and a pull that gave up leaves no place held" \
  "[ ! -e '$QWLOCK.next' ]"
# THE WAIT ITSELF: the pull holds the place, says it is still waiting, and goes ahead the moment
# the lock comes free, with the holder still alive throughout so nothing breaks the lock for it.
QWOUT="$WORK/qwait-out"; : > "$QWOUT"
env SYNC_NO_NOTIFY=1 $(qwenv) SYNC_PULL_LOCK_WAIT=120 SYNC_LOCK_WAIT_REPORT=1 bash "$SCRIPT" pull > "$QWOUT" 2>&1 &
QW_PULL=$!
qw_until "grep -q 'still waiting' '$QWOUT'"
check "#850 while it waits it says it is still waiting, and how long so far" \
  "line_has \"\$(cat '$QWOUT')\" 'still waiting' '[0-9]+ seconds?|less than a minute|[0-9]+ minutes?'"
check "#850 and it holds the place at the front for itself" \
  "[ \"\$(cat '$QWLOCK.next' 2>/dev/null)\" = '$QW_PULL' ]"
rm -rf "$QWLOCK"
rc_qw2=0; wait "$QW_PULL" || rc_qw2=$?
dbg "#850 a pull that waited: $(cat "$QWOUT")"
check "#850 once the lock comes free the pull goes ahead and succeeds" "[ $rc_qw2 -eq 0 ]"
check "#850 and says how long it waited" \
  "grep -q 'came free after' '$QWOUT'"
check "#850 and leaves neither the lock nor its place behind" \
  "[ ! -d '$QWLOCK' ] && [ ! -e '$QWLOCK.next' ]"
# THE PLACE IS HONOURED: a run arriving while a live pull holds the place does not take a free
# lock in front of it, and says why in its own words rather than as a lock that is held.
printf '%s\n' "$QW_HOLDER" > "$QWLOCK.next"
out_qw3="$(env SYNC_NO_NOTIFY=1 $(qwenv) SYNC_LOCK_WAIT=1 bash "$SCRIPT" sync 2>&1)"; rc_qw3=$?
dbg "#850 a sync behind a waiting pull: $out_qw3"
check "#850 a run behind a live waiting place does not jump ahead of it" "[ $rc_qw3 -ne 0 ]"
check "#850 and says it is behind a waiting run, naming its process" \
  "line_has \"\$out_qw3\" 'waiting its turn' \"process \$QW_HOLDER\""
# The control: a place held by a process that has gone is no place at all, or one crashed pull
# would stop every later sync for good.
printf '%s\n' "$(bash -c 'echo $$')" > "$QWLOCK.next"
rc_qw4=0; env SYNC_NO_NOTIFY=1 $(qwenv) SYNC_LOCK_WAIT=1 bash "$SCRIPT" sync >/dev/null 2>&1 || rc_qw4=$?
check "#850 a place held by a process that has gone is ignored" "[ $rc_qw4 -eq 0 ]"
check "#850 and removed" "[ ! -e '$QWLOCK.next' ]"
kill "$QW_HOLDER" 2>/dev/null; wait "$QW_HOLDER" 2>/dev/null

section "== status says when this Mac's mods are older than the shared repo's, and the likely cause (claude-config#1535) =="
# On 2026-10-21 the work MacBook ran a mod-kit from before #1306, merged four days earlier, and
# nothing on that Mac said so. Every session started there loads whatever ~/.claude/mods holds, so a
# Mac whose installed mods lag the shared repo runs old mod code in every new session, and the fact
# was readable only by comparing trees by hand. status now compares the installed mods with the
# shared repo's own copy, says how long the oldest missing change has been there, and names the
# causes it can read.
MLB="$WORK/modlag-bare.git"; git init -q --bare -b main "$MLB"
MLS="$WORK/modlag-sender"; git clone -q "$MLB" "$MLS" 2>/dev/null
mlcommit(){   # $1 = how many seconds ago it landed  $2 = message; commits and pushes what is staged
  local at=$(( $(date +%s) - $1 ))
  GIT_AUTHOR_DATE="@$at" GIT_COMMITTER_DATE="@$at" git -C "$MLS" -c user.name=t -c user.email=t@t commit -q -m "$2"
  git -C "$MLS" push -q origin HEAD:main 2>/dev/null
}
mkdir -p "$MLS/payload/mods/kit-mod/.claude-plugin" "$MLS/payload/mods/kit-mod/hooks" "$MLS/payload/mods/side-mod/.claude-plugin"
printf '{ "name": "kit-mod" }\n' > "$MLS/payload/mods/kit-mod/.claude-plugin/plugin.json"
printf 'export const v = 1\n' > "$MLS/payload/mods/kit-mod/hooks/branch.ts"
printf '{ "name": "side-mod" }\n' > "$MLS/payload/mods/side-mod/.claude-plugin/plugin.json"
# A mod file holding the home path placeholder, which this Mac installs with its own home path in it,
# so its installed bytes never equal any version the repo holds unless the comparison puts the
# placeholder back.
mkdir -p "$MLS/payload/mods/path-mod/hooks"
printf 'export const at = "__CLAUDE_HOME__/hooks" // 1\n' > "$MLS/payload/mods/path-mod/hooks/paths.ts"
printf '# rules\n' > "$MLS/payload/CLAUDE.md"
git -C "$MLS" add -A; mlcommit 864000 "mods v1"
# This Mac: a clone of the shared repo and a home that has applied it.
MLR="$WORK/modlag-repo"; git clone -q "$MLB" "$MLR" 2>/dev/null
MLH="$WORK/modlag-home"; mkdir -p "$MLH"; echo '{"hooks":{}}' > "$MLH/settings.json"
MLAG="$WORK/modlag-agents"; mkdir -p "$MLAG"
mlenv(){ echo "CLAUDE_HOME=$MLH SYNC_REPO=$MLR SYNC_LAUNCHAGENTS=$MLAG SYNC_HOLD_FILE=$WORK/modlag-hold SYNC_WATCH_PID_FILE=$WORK/modlag-watch.pid SYNC_CLAUDE_BIN=$WORK/no-such-claude-here SYNC_NO_NOTIFY=1 SYNC_NO_HOOK_TESTS=1"; }
env SYNC_NO_NOTIFY=1 $(mlenv) bash "$SCRIPT" pull >/dev/null 2>&1
check "#1535 the fixture: this Mac has applied the shared repo's mods" \
  "cmp -s '$MLS/payload/mods/kit-mod/hooks/branch.ts' '$MLH/mods/kit-mod/hooks/branch.ts'"
# A mod written on this Mac and not yet sent is this Mac's own work, never a lag behind the repo.
mkdir -p "$MLH/mods/own-mod/.claude-plugin"; printf '{ "name": "own-mod" }\n' > "$MLH/mods/own-mod/.claude-plugin/plugin.json"
out_ml0="$(env SYNC_NO_NOTIFY=1 $(mlenv) bash "$SCRIPT" status 2>&1 || true)"
dbg "#1535 status with mods level with the repo: $out_ml0"
check "#1535 a Mac whose mods match the shared repo hears nothing about mods lagging" \
  "! grep -q 'mods behind the shared repo' <<< \"\$out_ml0\""
# The shared repo moves on, twice: a change to kit-mod two days ago, and a newer one to side-mod an
# hour ago. This Mac receives neither.
printf 'export const v = 2\n' > "$MLS/payload/mods/kit-mod/hooks/branch.ts"
printf 'export const at = "__CLAUDE_HOME__/hooks" // 2\n' > "$MLS/payload/mods/path-mod/hooks/paths.ts"
git -C "$MLS" add -A; mlcommit 172800 "kit-mod v2"
printf '{ "name": "side-mod", "description": "two" }\n' > "$MLS/payload/mods/side-mod/.claude-plugin/plugin.json"
git -C "$MLS" add -A; mlcommit 3600 "side-mod v2"
out_ml1="$(env SYNC_NO_NOTIFY=1 $(mlenv) bash "$SCRIPT" status 2>&1 || true)"
dbg "#1535 status with mods two days behind: $out_ml1"
check "#1535 status says this Mac's mods are behind the shared repo, naming the mods" \
  "line_has \"\$out_ml1\" 'mods behind the shared repo' 'kit-mod' 'side-mod'"
check "#1535 and how long the oldest missing change has been there, not the newest" \
  "line_has \"\$out_ml1\" 'mods behind the shared repo' 'oldest change it is missing landed 2 days ago'"
check "#1535 and what that means for sessions here" \
  "line_has \"\$out_ml1\" 'mods behind the shared repo' 'Every session started on this Mac'"
check "#1535 a file installed with this Mac's home path in it is matched to the version the repo held" \
  "line_has \"\$out_ml1\" 'mods behind the shared repo' 'path-mod'"
# When it is not, what status said, the installed bytes and the history it was matched against are
# the diagnosis, so they are printed (L177). This check failed once under load on 2026-11-02
# (claude-config#2091) while the two above it passed, and the kept output held only the FAIL line.
# It has not been reproduced since: on 2026-11-10, 0 misses in 416 pulls into a fresh home each
# followed by a status read, at load 23 to 115 on 12 cores, some of it inside a load window. So
# the print also answers the two questions the next look needs. Is the INSTALLED file a version the
# repo held? Its hashes, raw and with the placeholder put back, are looked up in the history, and
# its size says whether an install left it empty. Does the miss persist? A second status read, at
# once, says whether the first one failed only that once.
if ! line_has "$out_ml1" 'mods behind the shared repo' 'path-mod'; then
  printf '%s\n' "$out_ml1" | sed 's/^/    status said: /'
  printf '    CLAUDE_HOME status was given: %s\n' "$MLH"
  sed 's/^/    installed paths.ts: /' "$MLH/mods/path-mod/hooks/paths.ts" 2>&1
  _ml_raw="$(git hash-object "$MLH/mods/path-mod/hooks/paths.ts" 2>&1)"
  _ml_tok="$(HT_FROM="$MLH" HT_TO='__CLAUDE_HOME__' perl -pe 's/\Q$ENV{HT_FROM}\E/$ENV{HT_TO}/g' < "$MLH/mods/path-mod/hooks/paths.ts" 2>&1 | git hash-object --stdin 2>&1)"
  printf '    installed paths.ts: %s bytes, blob %s, blob with the placeholder put back %s\n' \
    "$(wc -c < "$MLH/mods/path-mod/hooks/paths.ts" 2>&1 | tr -d ' ')" "$_ml_raw" "$_ml_tok"
  _ml_hist="$(git -C "$MLR" log --format='C %ct' --raw --no-abbrev origin/main -- payload/mods/path-mod/hooks/paths.ts 2>&1)"
  printf '%s\n' "$_ml_hist" | sed 's/^/    repo history: /'
  if grep -qF -e " $_ml_raw " -e " $_ml_tok " <<< "$_ml_hist"; then
    echo "    the installed file is a version the repo held, so the pull installed it correctly and status failed to match it"
  else
    echo "    the installed file is no version the repo held, so the pull installed something wrong"
  fi
  if line_has "$(env SYNC_NO_NOTIFY=1 $(mlenv) bash "$SCRIPT" status 2>&1 || true)" 'mods behind the shared repo' 'path-mod'; then
    echo "    a second status read at once named path-mod, so the first read failed only that once"
  else
    echo "    a second status read at once missed path-mod too, so the miss persists"
  fi
fi
check "#1535 a mod this Mac wrote and has not sent is not called a lag" \
  "! line_has \"\$out_ml1\" 'mods behind the shared repo' 'own-mod'"
# The causes it can read, each in its own words. Here neither launch agent is installed.
check "#1535 it names a missing launch agent as the likely cause" \
  "line_has \"\$out_ml1\" 'likely cause' 'neither launch agent is installed'"
check "#1535 and says what brings the mods level" \
  "line_has \"\$out_ml1\" 'mods behind the shared repo' 'claude-sync pull'"
# A lag shorter than the window is ordinary: the receive timer runs daily, so a Mac with no edits
# of its own can be a day behind and healthy. The same fixture with a wider window is silent, which
# is what shows the line above answers to the age rather than to any difference at all (L159).
out_ml2="$(env SYNC_NO_NOTIFY=1 $(mlenv) SYNC_MODS_LAG_AFTER=604800 bash "$SCRIPT" status 2>&1 || true)"
check "#1535 a lag inside the window is not reported" \
  "! grep -q 'mods behind the shared repo' <<< \"\$out_ml2\""
out_mlbad="$(env SYNC_NO_NOTIFY=1 $(mlenv) SYNC_MODS_LAG_AFTER=soon bash "$SCRIPT" status 2>&1 || true)"
check "#1535 a window that is not a whole number of seconds is refused in words, not guessed at" \
  "line_has \"\$out_mlbad\" 'SYNC_MODS_LAG_AFTER' 'not a whole number'"
# Each readable cause, said when it is true and only then.
printf '%s %s\n' "$(( $(date +%s) + 3600 ))" "$(date +%s)" > "$WORK/modlag-hold"
printf '%s 3\n' "$(( $(date +%s) - 7200 ))" > "$MLR/.ci-red-since"
printf '<plist><string>%s</string></plist>\n' "$SCRIPT" > "$MLAG/com.claudesync.watch.plist"
printf '<plist><string>%s</string></plist>\n' "$SCRIPT" > "$MLAG/com.claudesync.timer.plist"
out_ml3="$(env SYNC_NO_NOTIFY=1 $(mlenv) bash "$SCRIPT" status 2>&1 || true)"
dbg "#1535 status with every cause present: $out_ml3"
check "#1535 a held watcher is named as a cause" \
  "line_has \"\$out_ml3\" 'likely cause' 'held'"
check "#1535 a shared repo failing its tests is named as a cause" \
  "line_has \"\$out_ml3\" 'likely cause' 'failed its tests' 'failed results read: 3' && ! line_has \"\$out_ml3\" 'likely cause' 'in a row'"
check "#1535 an installed watcher that is not running is named as a cause" \
  "line_has \"\$out_ml3\" 'likely cause' 'watcher is installed but not running'"
check "#1535 and a cause that is no longer true is no longer named" \
  "! line_has \"\$out_ml3\" 'likely cause' 'neither launch agent is installed'"
printf '%s 3\nunreadable\n' "$(( $(date +%s) - 7200 ))" > "$MLR/.ci-red-since"
out_ml3u="$(env SYNC_NO_NOTIFY=1 $(mlenv) bash "$SCRIPT" status 2>&1 || true)"
check "#5746 a stuck receive whose newest result cannot be read is a cause, and is not called failed tests in a row" \
  "line_has \"\$out_ml3u\" 'likely cause' 'no shared commit has been applied here since' && ! line_has \"\$out_ml3u\" 'likely cause' 'in a row'"
rm -f "$WORK/modlag-hold" "$MLR/.ci-red-since"
# Once this Mac receives, the line goes away.
env SYNC_NO_NOTIFY=1 $(mlenv) bash "$SCRIPT" pull >/dev/null 2>&1
out_ml4="$(env SYNC_NO_NOTIFY=1 $(mlenv) bash "$SCRIPT" status 2>&1 || true)"
check "#1535 the fixture: the pull brought this Mac level" \
  "cmp -s '$MLS/payload/mods/kit-mod/hooks/branch.ts' '$MLH/mods/kit-mod/hooks/branch.ts'"
check "#1535 and status stops saying the mods are behind" \
  "! grep -q 'mods behind the shared repo' <<< \"\$out_ml4\""
# A mod REMOVED from the shared repo and still installed here is a lag too.
git -C "$MLS" rm -q -r payload/mods/side-mod; mlcommit 172800 "remove side-mod"
out_ml5="$(env SYNC_NO_NOTIFY=1 $(mlenv) bash "$SCRIPT" status 2>&1 || true)"
dbg "#1535 status with a removal not received: $out_ml5"
check "#1535 a mod the shared repo removed and this Mac still runs is named" \
  "line_has \"\$out_ml5\" 'mods behind the shared repo' 'side-mod'"

section "== status names a mod file it could not compare, rather than counting it as unsent (claude-config#2673) =="
# The comparison above hashed each installed mod file, and the files holding this Mac's home path
# again with the placeholder put back, with every error discarded and no exit read. A hash that
# failed left an empty or wrong value, so the file matched no version the repo held, read as this
# Mac's own unsent work, and dropped out of the lag line with nothing said. One failed placeholder
# swap reproduces the #1535 failure of 2026-11-02 exactly (Refs #2091): kit-mod and side-mod named,
# path-mod silently missing. So a file status could not compare is now named, with the step that
# failed, and counted neither as behind nor as level (L11, L184). The failures are made by a perl
# and a git standing in front of the real ones on PATH, so the script under test is unchanged.
MCB="$WORK/modcmp-bare.git"; git init -q --bare -b main "$MCB"
MCS="$WORK/modcmp-sender"; git clone -q "$MCB" "$MCS" 2>/dev/null
mccommit(){   # $1 = how many seconds ago it landed  $2 = message; commits and pushes what is staged
  local at=$(( $(date +%s) - $1 ))
  GIT_AUTHOR_DATE="@$at" GIT_COMMITTER_DATE="@$at" git -C "$MCS" -c user.name=t -c user.email=t@t commit -q -m "$2"
  git -C "$MCS" push -q origin HEAD:main 2>/dev/null
}
mkdir -p "$MCS/payload/mods/kit-mod/hooks" "$MCS/payload/mods/side-mod/.claude-plugin" "$MCS/payload/mods/path-mod/hooks" \
  "$MCS/payload/mods/gone-mod" "$MCS/payload/mods/plain-mod"
printf 'export const v = 1\n' > "$MCS/payload/mods/kit-mod/hooks/branch.ts"
printf '{ "name": "side-mod" }\n' > "$MCS/payload/mods/side-mod/.claude-plugin/plugin.json"
printf 'export const at = "__CLAUDE_HOME__/hooks" // 1\n' > "$MCS/payload/mods/path-mod/hooks/paths.ts"
printf 'gone 1\n' > "$MCS/payload/mods/gone-mod/index.ts"
printf 'plain 1\n' > "$MCS/payload/mods/plain-mod/index.ts"
printf '# rules\n' > "$MCS/payload/CLAUDE.md"
git -C "$MCS" add -A; mccommit 864000 "mods v1"
MCR="$WORK/modcmp-repo"; git clone -q "$MCB" "$MCR" 2>/dev/null
MCH="$WORK/modcmp-home"; mkdir -p "$MCH"; echo '{"hooks":{}}' > "$MCH/settings.json"
MCAG="$WORK/modcmp-agents"; mkdir -p "$MCAG"
mcenv(){ echo "CLAUDE_HOME=$MCH SYNC_REPO=$MCR SYNC_LAUNCHAGENTS=$MCAG SYNC_HOLD_FILE=$WORK/modcmp-hold SYNC_WATCH_PID_FILE=$WORK/modcmp-watch.pid SYNC_CLAUDE_BIN=$WORK/no-such-claude-here SYNC_NO_NOTIFY=1 SYNC_NO_HOOK_TESTS=1"; }
env SYNC_NO_NOTIFY=1 $(mcenv) bash "$SCRIPT" pull >/dev/null 2>&1
check "#2673 the fixture: path-mod is installed with this Mac's home path in it" \
  "grep -qF '$MCH/hooks' '$MCH/mods/path-mod/hooks/paths.ts'"
# The shared repo moves on two days ago: four files change, one mod is removed and one added. This
# Mac receives none of it, so all six are behind.
printf 'export const v = 2\n' > "$MCS/payload/mods/kit-mod/hooks/branch.ts"
printf '{ "name": "side-mod", "description": "two" }\n' > "$MCS/payload/mods/side-mod/.claude-plugin/plugin.json"
printf 'export const at = "__CLAUDE_HOME__/hooks" // 2\n' > "$MCS/payload/mods/path-mod/hooks/paths.ts"
printf 'plain 2\n' > "$MCS/payload/mods/plain-mod/index.ts"
mkdir -p "$MCS/payload/mods/new-mod"; printf 'new 1\n' > "$MCS/payload/mods/new-mod/index.ts"
git -C "$MCS" rm -q -r payload/mods/gone-mod
git -C "$MCS" add -A; mccommit 172800 "mods v2"
# THE NORMAL PATH, unchanged: every lagging file is compared and named, and nothing is called
# uncomparable.
rc_mc0=0; out_mc0="$(env SYNC_NO_NOTIFY=1 $(mcenv) bash "$SCRIPT" status 2>&1)" || rc_mc0=$?
dbg "#2673 status with nothing failing: $out_mc0"
check "#2673 with nothing failing, all six lagging files are compared and their mods named" \
  "line_has \"\$out_mc0\" 'mods behind the shared repo: 6 file' 'gone-mod' 'kit-mod' 'new-mod' 'path-mod' 'plain-mod' 'side-mod'"
check "#2673 and no file is said to be one status could not compare" \
  "! grep -q 'could not compare' <<< \"\$out_mc0\""
# THE #2091 REPRODUCTION: the placeholder swap fails once, for the one tokenized file.
MCSHIM="$WORK/modcmp-shim"; mkdir -p "$MCSHIM/perl-bin" "$MCSHIM/git-bin"
cat > "$MCSHIM/perl-bin/perl" <<EOS
#!/bin/sh
# Fails the first swap TO the placeholder it is asked for (claude-sync's tok), then is the real perl.
if [ "\${HT_TO:-}" = "__CLAUDE_HOME__" ] && [ ! -e "$MCSHIM/perl-failed" ]; then : > "$MCSHIM/perl-failed"; exit 2; fi
exec "$(command -v perl)" "\$@"
EOS
chmod +x "$MCSHIM/perl-bin/perl"
rc_mc1=0; out_mc1="$(env SYNC_NO_NOTIFY=1 $(mcenv) PATH="$MCSHIM/perl-bin:$PATH" bash "$SCRIPT" status 2>&1)" || rc_mc1=$?
dbg "#2673 status with the placeholder swap failing once: $out_mc1"
check "#2673 the fixture: the stand in perl did fail a placeholder swap" \
  "[ -e '$MCSHIM/perl-failed' ]"
check "#2673 a file whose placeholder swap failed is named, with the step and its exit status" \
  "line_has \"\$out_mc1\" 'could not compare path-mod/hooks/paths.ts' 'placeholder' 'exit 2'"
check "#2673 under a heading saying how many files and that they are counted neither way" \
  "line_has \"\$out_mc1\" 'mods not compared with the shared repo: status could not compare 1 file' 'neither as behind'"
check "#2673 and it is not counted as behind, since it was never compared" \
  "! line_has \"\$out_mc1\" 'mods behind the shared repo' 'path-mod'"
check "#2673 while every file it could compare is still named as behind" \
  "line_has \"\$out_mc1\" 'mods behind the shared repo: 5 file' 'kit-mod' 'side-mod' 'plain-mod'"
check "#2673 and status exits as it does when nothing failed" \
  "[ $rc_mc1 -eq $rc_mc0 ]"
# EVERY OTHER STEP: the batch hash, one file's own hash, a hash that prints nothing, and each of the
# three history reads. plain-mod is left alone, so it shows the rest are still compared.
cat > "$MCSHIM/git-bin/git" <<EOS
#!/bin/sh
case "\$*" in
  *"hash-object --stdin-paths"*) exit 128 ;;
  *"hash-object -- "*"/mods/kit-mod/hooks/branch.ts") exit 128 ;;
  *"hash-object -- "*"/mods/path-mod/hooks/paths.ts") exit 128 ;;
  *"hash-object --stdin") cat >/dev/null; exit 0 ;;
  *" log "*"--raw"*"payload/mods/side-mod/"*) exit 128 ;;
  *" log "*"--diff-filter=A"*"payload/mods/new-mod/"*) exit 128 ;;
  *" log "*"--diff-filter=D"*"payload/mods/gone-mod/"*) exit 128 ;;
esac
exec "$(command -v git)" "\$@"
EOS
chmod +x "$MCSHIM/git-bin/git"
rc_mc2=0; out_mc2="$(env SYNC_NO_NOTIFY=1 $(mcenv) PATH="$MCSHIM/git-bin:$PATH" bash "$SCRIPT" status 2>&1)" || rc_mc2=$?
dbg "#2673 status with git failing at every step: $out_mc2"
check "#2673 a file git could not hash is named, with git's exit status" \
  "line_has \"\$out_mc2\" 'could not compare kit-mod/hooks/branch.ts' 'hashing it failed' 'exit 128'"
check "#2673 a hash that printed nothing is named as that" \
  "line_has \"\$out_mc2\" 'could not compare path-mod/hooks/paths.ts' 'printed no hash'"
check "#2673 a changed file whose history could not be read is named" \
  "line_has \"\$out_mc2\" 'could not compare side-mod/.claude-plugin/plugin.json' 'reading its history' 'exit 128'"
check "#2673 a file this Mac lacks, when the repo's add could not be read, is named" \
  "line_has \"\$out_mc2\" 'could not compare new-mod/index.ts' 'added it' 'exit 128'"
check "#2673 a file the repo removed, when the removal could not be read, is named" \
  "line_has \"\$out_mc2\" 'could not compare gone-mod/index.ts' 'removed it' 'exit 128'"
# path-mod fails two steps (its own hash and the hash with the placeholder put back), so it has two
# lines and is still one file.
check "#2673 a file failing two steps has a line for each" \
  "line_has \"\$out_mc2\" 'could not compare path-mod/hooks/paths.ts' 'hashing it failed' 'exit 128'"
check "#2673 the heading counts all five files, not their lines" \
  "line_has \"\$out_mc2\" 'mods not compared with the shared repo: status could not compare 5 file' 'neither as behind'"
check "#2673 and the one file every step could read is still compared one by one and named as behind" \
  "line_has \"\$out_mc2\" 'mods behind the shared repo: 1 file' 'plain-mod'"
check "#2673 and none of the five is counted as behind" \
  "! line_has \"\$out_mc2\" 'mods behind the shared repo' 'kit-mod|path-mod|side-mod|new-mod|gone-mod'"
check "#2673 and status exits as it does when nothing failed, even then" \
  "[ $rc_mc2 -eq $rc_mc0 ]"
# THE REMOVED VERSION: the removal was read, but the version it removed could not be, so whether
# this Mac still runs that version is unknown (found by the push's lessons review).
mkdir -p "$MCSHIM/rp-bin"
cat > "$MCSHIM/rp-bin/git" <<EOS
#!/bin/sh
case "\$*" in
  *"rev-parse -q --verify "*"^:payload/mods/gone-mod/"*) exit 128 ;;
esac
exec "$(command -v git)" "\$@"
EOS
chmod +x "$MCSHIM/rp-bin/git"
out_mc3="$(env SYNC_NO_NOTIFY=1 $(mcenv) PATH="$MCSHIM/rp-bin:$PATH" bash "$SCRIPT" status 2>&1 || true)"
dbg "#2673 status with the removed version unreadable: $out_mc3"
check "#2673 a removed file whose removed version could not be read is named" \
  "line_has \"\$out_mc3\" 'could not compare gone-mod/index.ts' 'version origin/main removed' 'exit 128'"
check "#2673 and the rest are still named as behind" \
  "line_has \"\$out_mc3\" 'mods behind the shared repo: 5 file' 'kit-mod' 'path-mod'"

section "== status names config it could not compare, rather than saying the shared repo changed it (claude-config#2682) =="
# Whether this Mac has applied a path the repo changed was a yes or a no, so a step that failed while
# asking (putting this Mac's home path into the repo's settings.hooks.json, the jq comparing its
# hooks block, the copy of a tokenized file as this Mac should hold it) answered no, and status
# listed the file as one "the shared repo changed and this Mac has not applied", which nothing had
# measured (L11). It now says it could not compare the file and which step failed, in the same
# words the mods comparison uses (#2673). The failures are made by a perl standing in front of the
# real one on PATH, failing only the home path swap of the content it is told to, so the script
# under test is unchanged.
CCB="$WORK/cfgcmp-bare.git"; git init -q --bare -b main "$CCB"
CCS="$WORK/cfgcmp-sender"; git clone -q "$CCB" "$CCS" 2>/dev/null
mkdir -p "$CCS/payload/hooks"
printf '{"hooks":{"Stop":[{"hooks":[{"type":"command","command":"__CLAUDE_HOME__/hooks/demo.sh"}]}]}}\n' > "$CCS/payload/settings.hooks.json"
printf '#!/bin/sh\n# lives at __CLAUDE_HOME__/hooks, version 1\n' > "$CCS/payload/hooks/demo.sh"
printf '# rules\n' > "$CCS/payload/CLAUDE.md"
git -C "$CCS" add -A; git -C "$CCS" -c user.name=t -c user.email=t@t commit -q -m "config v1"; git -C "$CCS" push -q origin HEAD:main 2>/dev/null
CCR="$WORK/cfgcmp-repo"; git clone -q "$CCB" "$CCR" 2>/dev/null
CCH="$WORK/cfgcmp-home"; mkdir -p "$CCH"; echo '{"hooks":{}}' > "$CCH/settings.json"
CCAG="$WORK/cfgcmp-agents"; mkdir -p "$CCAG"
ccenv(){ echo "CLAUDE_HOME=$CCH SYNC_REPO=$CCR SYNC_LAUNCHAGENTS=$CCAG SYNC_HOLD_FILE=$WORK/cfgcmp-hold SYNC_WATCH_PID_FILE=$WORK/cfgcmp-watch.pid SYNC_CLAUDE_BIN=$WORK/no-such-claude-here SYNC_NO_NOTIFY=1 SYNC_NO_HOOK_TESTS=1 SYNC_HOSTNAME=MacCfgCmp"; }
env SYNC_NO_NOTIFY=1 $(ccenv) bash "$SCRIPT" pull >/dev/null 2>&1
check "#2682 the fixture: the pull applied the hooks block with this Mac's home path in it" \
  "grep -qF '$CCH/hooks/demo.sh' '$CCH/settings.json'"
check "#2682 the fixture: and the tokenized hook with this Mac's home path in it" \
  "grep -qF '$CCH/hooks, version 1' '$CCH/hooks/demo.sh'"
# The shared repo changes both, and this clone fetches that with plain git and never applies it.
printf '{"hooks":{"Stop":[{"hooks":[{"type":"command","command":"__CLAUDE_HOME__/hooks/demo.sh --two"}]}]}}\n' > "$CCS/payload/settings.hooks.json"
printf '#!/bin/sh\n# lives at __CLAUDE_HOME__/hooks, version 2\n' > "$CCS/payload/hooks/demo.sh"
git -C "$CCS" add -A; git -C "$CCS" -c user.name=t -c user.email=t@t commit -q -m "config v2"; git -C "$CCS" push -q origin HEAD:main 2>/dev/null
git -C "$CCR" pull -q --ff-only >/dev/null 2>&1
check "#2682 the fixture: this clone holds the change and has not applied it" \
  "grep -q -- '--two' '$CCR/payload/settings.hooks.json' && ! grep -q -- '--two' '$CCH/settings.json'"
# THE NORMAL PATH, unchanged: both files really were compared, and both are said to be unapplied.
rc_cc0=0; out_cc0="$(env SYNC_NO_NOTIFY=1 $(ccenv) bash "$SCRIPT" status 2>&1)" || rc_cc0=$?
dbg "#2682 status with nothing failing: $out_cc0"
check "#2682 with nothing failing, settings.hooks.json is compared and said to be unapplied" \
  "line_has \"\$out_cc0\" 'settings\.hooks\.json: the shared repo changed it' 'not applied'"
check "#2682 and so is the tokenized hook" \
  "line_has \"\$out_cc0\" 'hooks/demo\.sh: the shared repo changed it' 'not applied'"
check "#2682 and no file is said to be one status could not compare" \
  "! grep -q 'could not compare' <<< \"\$out_cc0\""
CCSHIM="$WORK/cfgcmp-shim"; mkdir -p "$CCSHIM/perl-bin"
cat > "$CCSHIM/perl-bin/perl" <<EOS
#!/bin/sh
# Fails a swap FROM the placeholder (claude-sync's detok) of any content holding CC_FAIL_ON, and is
# the real perl for everything else.
if [ "\${HT_FROM:-}" = "__CLAUDE_HOME__" ] && [ -n "\${CC_FAIL_ON:-}" ]; then
  t="$CCSHIM/held-input.\$\$"; cat > "\$t"
  if grep -qF -- "\$CC_FAIL_ON" "\$t"; then rm -f "\$t"; : > "$CCSHIM/perl-failed"; exit 2; fi
  "$(command -v perl)" "\$@" < "\$t"; rc=\$?; rm -f "\$t"; exit \$rc
fi
exec "$(command -v perl)" "\$@"
EOS
chmod +x "$CCSHIM/perl-bin/perl"
# THE ISSUE: the home path swap of settings.hooks.json fails.
rc_cc1=0; out_cc1="$(env SYNC_NO_NOTIFY=1 $(ccenv) PATH="$CCSHIM/perl-bin:$PATH" CC_FAIL_ON='"hooks"' bash "$SCRIPT" status 2>&1)" || rc_cc1=$?
dbg "#2682 status with the hooks block's home path swap failing: $out_cc1"
check "#2682 the fixture: the stand in perl did fail a home path swap" \
  "[ -e '$CCSHIM/perl-failed' ]"
check "#2682 a config file whose home path swap failed is named, with the step and its exit status" \
  "line_has \"\$out_cc1\" 'could not compare settings\.hooks\.json' 'home path' 'exit 2'"
check "#2682 under a heading saying how many files, in the words the mods comparison uses" \
  "line_has \"\$out_cc1\" 'config not compared with the shared repo: status could not compare 1 file' 'applied'"
check "#2682 and settings.hooks.json is no longer said to be changed by the shared repo" \
  "! line_has \"\$out_cc1\" 'settings\.hooks\.json: the shared repo changed it' 'not applied'"
check "#2682 while the file it could compare is still said to be unapplied" \
  "line_has \"\$out_cc1\" 'hooks/demo\.sh: the shared repo changed it' 'not applied'"
check "#2682 and status exits as it does when nothing failed" \
  "[ $rc_cc1 -eq $rc_cc0 ]"
# THE SAME CLASS, the other caller step: the tokenized hook's copy as this Mac should hold it.
rm -f "$CCSHIM/perl-failed"
out_cc2="$(env SYNC_NO_NOTIFY=1 $(ccenv) PATH="$CCSHIM/perl-bin:$PATH" CC_FAIL_ON='version 2' bash "$SCRIPT" status 2>&1 || true)"
dbg "#2682 status with the tokenized hook's home path swap failing: $out_cc2"
check "#2682 a tokenized file whose copy for this Mac could not be made is named, with the step" \
  "line_has \"\$out_cc2\" 'could not compare hooks/demo\.sh' 'exit 2'"
check "#2682 and the tokenized hook is no longer said to be changed by the shared repo" \
  "! line_has \"\$out_cc2\" 'hooks/demo\.sh: the shared repo changed it' 'not applied'"
# AND THE JQ STEP: a settings.json jq cannot read is a comparison that failed, not a difference.
cp "$CCH/settings.json" "$WORK/cfgcmp-settings.keep"
printf 'not json\n' > "$CCH/settings.json"
out_cc3="$(env SYNC_NO_NOTIFY=1 $(ccenv) bash "$SCRIPT" status 2>&1 || true)"
cp "$WORK/cfgcmp-settings.keep" "$CCH/settings.json"
dbg "#2682 status with settings.json unreadable to jq: $out_cc3"
check "#2682 a hooks block jq could not compare is named, with the step and its exit status" \
  "line_has \"\$out_cc3\" 'could not compare settings\.hooks\.json' 'jq exit'"
check "#2682 and a hooks block jq could not read is no longer said to be changed by the shared repo" \
  "! line_has \"\$out_cc3\" 'settings\.hooks\.json: the shared repo changed it' 'not applied'"
# THE SEND asks the same question to decide what to hold back. A file it could not compare is still
# held back, but no longer said to be one the shared repo changed.
out_cc4="$(env SYNC_NO_NOTIFY=1 $(ccenv) PATH="$CCSHIM/perl-bin:$PATH" CC_FAIL_ON='version 2' bash "$SCRIPT" push 2>&1 || true)"
dbg "#2682 a push with the tokenized hook's home path swap failing: $out_cc4"
check "#2682 a send holds back a file it could not compare, naming the step" \
  "line_has \"\$out_cc4\" 'NOT publishing hooks/demo\.sh' 'exit 2' 'could not be compared'"
check "#2682 and does not say the shared repo changed it" \
  "! line_has \"\$out_cc4\" 'NOT publishing' 'hooks/demo\.sh' 'because the shared repo has changed'"
check "#2682 and this Mac's copy did not go up over the repo's" \
  "[ \"\$(git -C '$CCB' show main:payload/hooks/demo.sh 2>/dev/null | grep -c 'version 2')\" = 1 ]"

section "== status names a mod file its home path search could not read, rather than reading the failure as none (claude-config#2688) =="
# The mods comparison finds the installed files holding this Mac's home path with grep, and read
# grep's exit 2 (a file it could not read) as no match. A file the search missed got no hash with
# the placeholder put back, so it matched no version the repo held and read as this Mac's own work,
# dropped from the lag line with nothing said: the class #2673 fixed one step later. grep -r exits 2
# when one file is unreadable and the rest matched, so a failed search is now named per file it
# could not read, and the matches it did print are still used.
MSB="$WORK/modsearch-bare.git"; git init -q --bare -b main "$MSB"
MSS="$WORK/modsearch-sender"; git clone -q "$MSB" "$MSS" 2>/dev/null
mscommit(){   # $1 = how many seconds ago it landed  $2 = message; commits and pushes what is staged
  local at=$(( $(date +%s) - $1 ))
  GIT_AUTHOR_DATE="@$at" GIT_COMMITTER_DATE="@$at" git -C "$MSS" -c user.name=t -c user.email=t@t commit -q -m "$2"
  git -C "$MSS" push -q origin HEAD:main 2>/dev/null
}
mkdir -p "$MSS/payload/mods/path-mod/hooks" "$MSS/payload/mods/lock-mod" "$MSS/payload/mods/plain-mod"
printf 'export const at = "__CLAUDE_HOME__/hooks" // 1\n' > "$MSS/payload/mods/path-mod/hooks/paths.ts"
printf 'lock 1\n' > "$MSS/payload/mods/lock-mod/index.ts"
printf 'plain 1\n' > "$MSS/payload/mods/plain-mod/index.ts"
printf '# rules\n' > "$MSS/payload/CLAUDE.md"
git -C "$MSS" add -A; mscommit 864000 "mods v1"
MSR="$WORK/modsearch-repo"; git clone -q "$MSB" "$MSR" 2>/dev/null
MSH="$WORK/modsearch-home"; mkdir -p "$MSH"; echo '{"hooks":{}}' > "$MSH/settings.json"
MSAG="$WORK/modsearch-agents"; mkdir -p "$MSAG"
msenv(){ echo "CLAUDE_HOME=$MSH SYNC_REPO=$MSR SYNC_LAUNCHAGENTS=$MSAG SYNC_HOLD_FILE=$WORK/modsearch-hold SYNC_WATCH_PID_FILE=$WORK/modsearch-watch.pid SYNC_CLAUDE_BIN=$WORK/no-such-claude-here SYNC_NO_NOTIFY=1 SYNC_NO_HOOK_TESTS=1"; }
env SYNC_NO_NOTIFY=1 $(msenv) bash "$SCRIPT" pull >/dev/null 2>&1
check "#2688 the fixture: path-mod is installed with this Mac's home path in it" \
  "grep -qF '$MSH/hooks' '$MSH/mods/path-mod/hooks/paths.ts'"
# The shared repo changes all three two days ago, and this Mac receives none of it.
printf 'export const at = "__CLAUDE_HOME__/hooks" // 2\n' > "$MSS/payload/mods/path-mod/hooks/paths.ts"
printf 'lock 2\n' > "$MSS/payload/mods/lock-mod/index.ts"
printf 'plain 2\n' > "$MSS/payload/mods/plain-mod/index.ts"
git -C "$MSS" add -A; mscommit 172800 "mods v2"
git -C "$MSR" fetch -q origin 2>/dev/null
# THE CONTROL: nothing is unreadable, so all three are compared and named, and no search failed.
rc_ms0=0; out_ms0="$(env SYNC_NO_NOTIFY=1 $(msenv) bash "$SCRIPT" status 2>&1)" || rc_ms0=$?
dbg "#2688 status with nothing unreadable: $out_ms0"
check "#2688 with nothing unreadable, all three lagging files are compared and their mods named" \
  "line_has \"\$out_ms0\" 'mods behind the shared repo: 3 file' 'lock-mod' 'path-mod' 'plain-mod'"
check "#2688 and no file is said to be one status could not compare" \
  "! grep -q 'could not compare' <<< \"\$out_ms0\""
# ONE FILE UNREADABLE: grep exits 2 for it, and still prints path-mod, which it could read.
chmod 000 "$MSH/mods/lock-mod/index.ts"
rc_ms1=0; out_ms1="$(env SYNC_NO_NOTIFY=1 $(msenv) bash "$SCRIPT" status 2>&1)" || rc_ms1=$?
chmod 644 "$MSH/mods/lock-mod/index.ts"
dbg "#2688 status with one mod file unreadable: $out_ms1"
check "#2688 the file the search could not read is named, with the step and grep's exit status" \
  "line_has \"\$out_ms1\" 'could not compare lock-mod/index\.ts' 'searching it' 'grep exit 2'"
check "#2688 and the match the search did print is still used: path-mod is still named as behind" \
  "line_has \"\$out_ms1\" 'mods behind the shared repo: 2 file' 'path-mod' 'plain-mod'"
check "#2688 and status exits as it does when nothing failed" \
  "[ $rc_ms1 -eq $rc_ms0 ]"
# THE HARM ITSELF: the search fails on the tokenized file, which every other step can read. A grep
# standing in front of the real one runs the search and then drops path-mod from it with an error,
# as an unreadable file does, so path-mod gets no hash with the placeholder put back.
MSSHIM="$WORK/modsearch-shim"; mkdir -p "$MSSHIM/drop-bin" "$MSSHIM/none-bin"
cat > "$MSSHIM/drop-bin/grep" <<EOS
#!/bin/sh
case "\$*" in
  *"-rIlF --exclude-dir=types"*)
    "$(command -v grep)" "\$@" | "$(command -v grep)" -v 'path-mod/'
    echo "grep: $MSH/mods/path-mod/hooks/paths.ts: Input/output error" >&2; exit 2 ;;
esac
exec "$(command -v grep)" "\$@"
EOS
cat > "$MSSHIM/none-bin/grep" <<EOS
#!/bin/sh
case "\$*" in
  *"-rIlF --exclude-dir=types"*) echo "grep: something went wrong" >&2; exit 2 ;;
esac
exec "$(command -v grep)" "\$@"
EOS
chmod +x "$MSSHIM/drop-bin/grep" "$MSSHIM/none-bin/grep"
out_ms2="$(env SYNC_NO_NOTIFY=1 $(msenv) PATH="$MSSHIM/drop-bin:$PATH" bash "$SCRIPT" status 2>&1 || true)"
dbg "#2688 status with the search failing on the tokenized file: $out_ms2"
check "#2688 a tokenized file the search failed on is named, with the reason grep gave" \
  "line_has \"\$out_ms2\" 'could not compare path-mod/hooks/paths\.ts' 'searching it' 'grep exit 2' 'Input/output error'"
check "#2688 and it is not counted as behind, since it was never compared" \
  "! line_has \"\$out_ms2\" 'mods behind the shared repo' 'path-mod'"
check "#2688 while the files it could compare are still named as behind" \
  "line_has \"\$out_ms2\" 'mods behind the shared repo: 2 file' 'lock-mod' 'plain-mod'"
# A SEARCH THAT FAILED NAMING NO FILE: which files hold the home path is unknown, so a tokenized file
# compared without the placeholder would read as this Mac's own work, or a plain one be counted
# while status said it could not compare it. So each file is searched on its own, and a file that
# search answers for is compared as usual.
out_ms_none="$(env SYNC_NO_NOTIFY=1 $(msenv) PATH="$MSSHIM/none-bin:$PATH" bash "$SCRIPT" status 2>&1 || true)"
dbg "#2688 status with the whole search failing naming no file: $out_ms_none"
check "#2688 when the whole search fails naming no file, each file is searched alone and path-mod is still compared" \
  "line_has \"\$out_ms_none\" 'mods behind the shared repo: 3 file' 'lock-mod' 'path-mod' 'plain-mod'"
check "#2688 and with every file answered for one by one, nothing is called uncomparable" \
  "! grep -q 'could not compare' <<< \"\$out_ms_none\""
# AND WHEN EVERY SEARCH FAILS: no file is known not to hold the home path, so each is named and none
# is counted, neither as behind nor as this Mac's own work.
mkdir -p "$MSSHIM/all-bin"
cat > "$MSSHIM/all-bin/grep" <<EOS
#!/bin/sh
case "\$*" in
  *"-rIlF --exclude-dir=types"*|*"-IlF -- $MSH "*) echo "grep: something went wrong" >&2; exit 2 ;;
esac
exec "$(command -v grep)" "\$@"
EOS
chmod +x "$MSSHIM/all-bin/grep"
out_ms_all="$(env SYNC_NO_NOTIFY=1 $(msenv) PATH="$MSSHIM/all-bin:$PATH" bash "$SCRIPT" status 2>&1 || true)"
dbg "#2688 status with every home path search failing: $out_ms_all"
check "#2688 when every search fails, each file is named with grep's exit status and its words" \
  "line_has \"\$out_ms_all\" 'could not compare lock-mod/index\.ts' 'searching it' 'grep exit 2' 'something went wrong' && line_has \"\$out_ms_all\" 'could not compare path-mod/hooks/paths\.ts' 'searching it' && line_has \"\$out_ms_all\" 'could not compare plain-mod/index\.ts' 'searching it'"
check "#2688 under a heading counting all three files" \
  "line_has \"\$out_ms_all\" 'mods not compared with the shared repo: status could not compare 3 file' 'neither as behind'"
check "#2688 and none of them is in the lag line" \
  "! grep -q 'mods behind the shared repo' <<< \"\$out_ms_all\""
# A WHOLE FOLDER UNREADABLE (#2716): grep names the folder, not its files, and find, whose errors
# are discarded, lists none of them, so each file the shared repo holds there would read as missing
# here and be counted as behind. Each is named as not compared, with the folder as the reason.
chmod 000 "$MSH/mods/plain-mod"
out_ms_dir="$(env SYNC_NO_NOTIFY=1 $(msenv) bash "$SCRIPT" status 2>&1 || true)"
chmod 755 "$MSH/mods/plain-mod"
dbg "#2716 status with one mod folder unreadable: $out_ms_dir"
check "#2716 a file the shared repo holds in an unreadable folder is named as not compared, with the folder as the reason" \
  "line_has \"\$out_ms_dir\" 'could not compare plain-mod/index\.ts' 'plain-mod'"
check "#2716 and it is not in the lag line, while the files status could read still are" \
  "line_has \"\$out_ms_dir\" 'mods behind the shared repo: 2 file' 'lock-mod' 'path-mod' && ! line_has \"\$out_ms_dir\" 'mods behind the shared repo' 'plain-mod'"
# The count is what proves the folder's own entry went: the check above requires the file's entry, so
# a folder entry kept beside it would make the count 2.
check "#2716 and the folder itself is not counted as a file" \
  "line_has \"\$out_ms_dir\" 'mods not compared with the shared repo: status could not compare 1 file' 'neither as behind'"

section "== a run asks each question once where the answer cannot change (claude-config#2472) =="
# Most of what a sync or pull costs is the programs it starts: a profile on 2026-11-09 counted 266
# for a sync that publishes a change and 162 for the pull receiving it, git being about half the
# cost. Some of them asked a question whose answer could not have changed since the last time the
# same run asked it. These hold the run to asking once, and the controls hold the answers to what
# they were. The counts come from a git that records each call before running the real one.
unset SYNC_NO_GIT
FPBARE="$WORK/fewer-bare.git"; git init -q --bare "$FPBARE"
FPRA="$WORK/fewer-repoA"; git clone -q "$FPBARE" "$FPRA" 2>/dev/null
FPHA="$WORK/fewer-homeA"; mkdir -p "$FPHA/skills/s"
mkskill "$FPHA/skills/s/SKILL.md" 'one'; echo '{"hooks":{}}' > "$FPHA/settings.json"
fprun(){ # fprun <home> <repo> <command>
  env CLAUDE_HOME="$1" SYNC_REPO="$2" SYNC_HOSTNAME="$(basename "$1")" SYNC_NO_NOTIFY=1 SYNC_NO_HOOK_TESTS=1 bash "$SCRIPT" "$3" 2>&1
}
fprun "$FPHA" "$FPRA" sync >/dev/null
FPRB="$WORK/fewer-repoB"; git clone -q "$FPBARE" "$FPRB" 2>/dev/null
FPHB="$WORK/fewer-homeB"; mkdir -p "$FPHB"; echo '{"hooks":{}}' > "$FPHB/settings.json"
fprun "$FPHB" "$FPRB" pull >/dev/null
FPGIT="$WORK/fewer-gitcalls"; mkdir -p "$FPGIT/bin"
printf '#!/bin/sh\nprintf "%%s\\n" "$*" >> "%s/calls"\nexec "%s" "$@"\n' "$FPGIT" "$(command -v git)" > "$FPGIT/bin/git"
chmod +x "$FPGIT/bin/git"
mkskill "$FPHA/skills/s/SKILL.md" 'two'
fprun "$FPHA" "$FPRA" sync >/dev/null
: > "$FPGIT/calls"
out_fp="$(PATH="$FPGIT/bin:$PATH" fprun "$FPHB" "$FPRB" pull)"
dbg "#2472 the counted pull said: $out_fp"
check "#2472 the fixture: the pull received the other Mac's change" \
  "grep -q 'two' '$FPHB/skills/s/SKILL.md'"
check "#2472 the fixture: the counting git saw the pull (else the counts below prove nothing)" \
  "[ \"\$(grep -c 'rev-parse' '$FPGIT/calls')\" -gt 3 ]"
# The paths the shared repo changed that this Mac has not applied are read by three steps of one
# apply, and nothing in between moves HEAD, the applied marker or the shared branch.
check "#2472 a receiving pull works out what it has not applied once, not once per step that reads it" \
  "[ \"\$(grep -c 'merge-base --all' '$FPGIT/calls')\" -eq 1 ]"
# Where an unfinished rebase would be is two paths, and git answers both in one call.
check "#2472 the fixture: the pull did ask where a rebase would be" \
  "grep -q -- '--git-path rebase-merge' '$FPGIT/calls'"
check "#2472 and asks for both places a rebase can be in one call" \
  "[ \"\$(grep -c -- '--git-path' '$FPGIT/calls')\" -eq \"\$(grep -c -- '--git-path rebase-merge --git-path rebase-apply' '$FPGIT/calls')\" ]"
# The control for the answer: a rebase the apply backend left unfinished lives in rebase-apply, the
# second of the two, and is still found there.
FPRAP="$WORK/fewer-rebase-apply"; git init -q -b main "$FPRAP"
printf 'base\n' > "$FPRAP/f.txt"; git -C "$FPRAP" add f.txt; git -C "$FPRAP" -c user.name=t -c user.email=t@e commit -q -m base
git -C "$FPRAP" checkout -q -b side
printf 'side\n' > "$FPRAP/f.txt"; git -C "$FPRAP" -c user.name=t -c user.email=t@e commit -q -am side
git -C "$FPRAP" checkout -q main
printf 'main\n' > "$FPRAP/f.txt"; git -C "$FPRAP" -c user.name=t -c user.email=t@e commit -q -am main
git -C "$FPRAP" checkout -q side
git -C "$FPRAP" -c user.name=t -c user.email=t@e rebase --apply main >/dev/null 2>&1 || true
check "#2472 the fixture: the apply backend left its rebase in rebase-apply, not rebase-merge" \
  "[ -d '$FPRAP/.git/rebase-apply' ] && [ ! -d '$FPRAP/.git/rebase-merge' ]"
out_fprap="$(CLAUDE_HOME="$FPHB" SYNC_REPO="$FPRAP" SYNC_HOSTNAME=fewer-rap SYNC_NO_NOTIFY=1 bash "$SCRIPT" status 2>&1 || true)"
dbg "#2472 status over a rebase-apply rebase: $out_fprap"
check "#2472 a rebase left in rebase-apply is still reported as stopping the clone" \
  "grep -q 'left mid rebase by an earlier run' <<< \"\$out_fprap\""
# The record of which unloadable skills a notice already named is rewritten by every run, even
# when nothing is refused and nothing was recorded, which is the same file written back.
FPREC="$FPRB/.unloadable-notified"
fprun "$FPHB" "$FPRB" pull >/dev/null
check "#2472 the fixture: the notice record exists" "[ -f '$FPREC' ] && [ ! -s '$FPREC' ]"
fp_ino1="$(ls -i "$FPREC" | awk '{print $1}')"
fprun "$FPHB" "$FPRB" pull >/dev/null
fp_ino2="$(ls -i "$FPREC" | awk '{print $1}')"
check "#2472 a run with nothing refused and nothing recorded leaves the notice record as it was" \
  "[ -n '$fp_ino1' ] && [ '$fp_ino1' = '$fp_ino2' ]"
# The control: an entry for a folder that is no longer refused is still cleared, and an entry under
# another notice's key is still kept.
printf 'applied to this Mac\t/ghost/\nsome other notice\t/kept/\n' > "$FPREC"
fprun "$FPHB" "$FPRB" pull >/dev/null
check "#2472 an entry for a folder no longer refused is still cleared from the record" \
  "! grep -q 'ghost' '$FPREC'"
check "#2472 and another notice's entry is still kept" \
  "grep -q 'some other notice' '$FPREC'"

section "== a pull's hook suite waits for the full suite slot only as long as its deadline allows, and says so (claude-config#2758) =="
# The pull runs the whole hook suite after hooks land, under SYNC_HOOK_TESTS_TIMEOUT (1800s). That
# run is a whole run, so it queues for this Mac's one full suite slot (#2012), whose wait was sized
# for a person's run: HOOK_TESTS_SLOT_WAIT, 3600s. Builders' full runs waited 18 to 45 minutes for
# the slot on 2026-11-10 and 11, so the pull could spend its whole deadline in the queue, run
# nothing, and be reported as "still running after 1800s and was stopped": 17 of the 34 pulls that
# landed hooks in one session ended that way.
#
# The REAL runner and the REAL slot library are installed by the pull, and a stand in holder keeps
# the slot. Time is one clock both sides read: the runner's slot wait moves it on 120 seconds a
# look, and the pull only reads it, so both judge their bounds against the same seconds however
# loaded this Mac is, and the order in which the two bounds are reached is set here, not raced
# (L290, L524). The slot wait looks every fifth of a real second, so the runner's own 3600 second
# bound, were it in force, would arrive three real seconds after the pull's 1800 had.
SYNC_NO_HOOK_TESTS=0
SWH="$WORK/slotwait-home"; mkdir -p "$SWH/hooks"; echo '{"hooks":{}}' > "$SWH/settings.json"
SWR="$WORK/slotwait-repo"; mkdir -p "$SWR/payload/hooks"
SWLOCK="$WORK/slotwait-lock"
SWSLOT="$WORK/slotwait-slot"
SWT="$WORK/slotwait-t"; mkdir -p "$SWT"
SWPAY="$(cd "$(dirname "$SCRIPT")" && pwd)/payload/hooks"
cp "$SWPAY/run-all-tests.sh" "$SWR/payload/hooks/run-all-tests.sh"
cp -R "$SWPAY/lib" "$SWR/payload/hooks/lib"
# One suite. It marks that it ran, and when SW_HANG names a file it marks that it started and then
# never ends, which is a suite still running at the pull's deadline.
cat > "$SWR/payload/hooks/test-sw-a.sh" <<'SWSUITE'
#!/usr/bin/env bash
[ -n "${SW_RAN:-}" ] && : > "$SW_RAN"
if [ -n "${SW_HANG:-}" ]; then
  : > "$SW_HANG"
  while :; do sleep 3600 & wait "$!" || true; done
fi
echo "SUITE-RESULT passed=1 failed=0"
SWSUITE
chmod +x "$SWR/payload/hooks/test-sw-a.sh"
sw_arrive(){ printf '# marker %s\n' "$1" > "$SWR/payload/hooks/sw-marker.sh"; }
# The shared clock. The runner's reads move it on, and log whether the sync lock is held at that
# moment, which asks the lock question while the wait is actually happening. The pull's reads move
# it only once the suite has started (the SW_HANG file exists), when the slot is no longer read.
printf '1000000\n' > "$SWT/now"
# The pull and the runner's slot wait are separate processes reading this one file while either may
# be moving it on. A plain `> now` empties the file before it writes the number, and a read in that
# gap got nothing: claude-sync then used the real clock, so the pull's deadline was long past and
# the run was stopped and recorded incomplete, and a slot clock reading it empty set the time back
# to 120 (claude-config#2765, which failed in CI at a load of 1.99 and in 2 of 9 runs here). So the
# new number is written beside it and renamed over it, which a reader sees whole or not at all, and
# any read that is still not a number is written to empty-reads for the check at the end.
cat > "$SWT/clock-move" <<SWCLK
#!/usr/bin/env bash
printf '%s\n' "\$1" > "$SWT/now.\$\$" && mv -f "$SWT/now.\$\$" "$SWT/now"
SWCLK
cat > "$SWT/slot-clock" <<SWCLK
#!/usr/bin/env bash
n="\$(cat "$SWT/now")"
case "\$n" in ''|*[!0-9]*) echo "slot-clock read '\$n'" >> "$SWT/empty-reads" ;; esac
"$SWT/clock-move" "\$(( n + 120 ))"
if [ -d "$SWLOCK" ]; then echo held >> "$SWT/lock-log"; else echo free >> "$SWT/lock-log"; fi
printf '%s\n' "\$n"
SWCLK
cat > "$SWT/pull-clock" <<SWCLK
#!/usr/bin/env bash
n="\$(cat "$SWT/now")"
case "\$n" in ''|*[!0-9]*) echo "pull-clock read '\$n'" >> "$SWT/empty-reads" ;; esac
[ -f "$SWT/move" ] && "$SWT/clock-move" "\$(( n + 120 ))"
printf '%s\n' "\$n"
SWCLK
chmod +x "$SWT/clock-move" "$SWT/slot-clock" "$SWT/pull-clock"
# A process standing in for a builder's full run, detached so a dead one is gone rather than a
# zombie, and its ticket written through the queue's own writer, holding the turn from the clock's
# present.
sw_holder(){ ( sleep 900 > /dev/null 2>&1 < /dev/null & printf '%s\n' "$!" > "$SWT/holder" ) </dev/null >/dev/null 2>&1; cat "$SWT/holder"; }
# The turn is held by a driver written in this section's scratch and run as its own process, handed
# the library, the holder, the slot and the clock: sourced here by its path, made from SCRIPT past
# where the drafts gate can follow this file's variables, it is a path the gate refuses (#2538).
sw_hold(){
  printf '%s\n' '. "$1" || exit 1; TURN_PID="$2"; TURN_PID_START=""' \
    'MWR_TURN_DIR="$3" turn_open "full-run"; turn_join "/work/trees/a-builder" "$(cat "$4")" || exit 1' \
    'turn_look "$(cat "$4")" 999999' > "$SWT/hold.drive"
  bash "$SWT/hold.drive" "$SWPAY/lib/merge-turn.sh" "$1" "$SWSLOT" "$SWT/now" >/dev/null 2>&1
}
# Run as a pull from a terminal or launchd is: without the marks this suite inherits from a full run
# around it (HOOK_TESTS_RUNNING and that run's deadline), under which the fixture runner refused a
# whole run outright as recursion, and with no HOOK_TESTS_SLOT, so the runner decides for itself that
# this is a whole run and queues. The hold bound is lifted because the clock here only moves forward across pulls, and past its
# 2700 seconds (the library's default, set and not measured) the stand in would be passed over as
# stuck, which is the slot working, not this case.
sw_pull(){ # sw_pull [env assignments...] -> the pull's output
  env -u HOOK_TESTS_SLOT_WAIT -u HOOK_TESTS_SLOT_HOLD -u HOOK_TESTS_SLOT_SLEEP -u CI \
    -u HOOK_TESTS_RUNNING -u HOOK_TESTS_ROOT -u HOOK_TESTS_SLOT -u HOOK_TESTS_DEADLINE \
    -u HOOK_TESTS_DEADLINE_RESERVE -u HOOK_TESTS_JOB_STARTED -u HOOK_TESTS_NOW \
    CLAUDE_HOME="$SWH" SYNC_REPO="$SWR" SYNC_LOCK="$SWLOCK" SYNC_NO_GIT=1 SYNC_NO_NOTIFY=1 \
    SYNC_POLL_INTERVAL=0.1 SYNC_HOOK_TESTS_TIMEOUT=1800 SYNC_TEST_SUITE_CLOCK="$SWT/pull-clock" \
    HOOK_TESTS_SLOT_DIR="$SWSLOT" HOOK_TESTS_TIMINGS= HOOK_TESTS_SLOT_NOW="$SWT/slot-clock" \
    HOOK_TESTS_SLOT_POLL=0.2 HOOK_TESTS_SLOT_SAY_EVERY=600 HOOK_TESTS_SLOT_HOLD=999999 "$@" bash "$SCRIPT" pull 2>&1
}
# A first pull with the slot free installs the runner, its library and the suite, and passes.
sw_arrive one
out_sw0="$(sw_pull SW_RAN="$SWT/ran0")"
dbg "#2758 first pull: $out_sw0"
check "#2758 the fixture: with the slot free the real runner ran the suite and the pull passed" \
  "[ -f '$SWT/ran0' ] && grep -q '^outcome=passed' '$SWR/.hook-tests'"

# ---- the slot held for the whole deadline: the pull's run waits, runs nothing, and says so ----
SWHP="$(sw_holder)"; sw_hold "$SWHP"
check "#2758 the fixture: the stand in holder's ticket is in the queue" \
  "ls '$SWSLOT/full-run' 2>/dev/null | grep -q -E '^[0-9]+\$'"
sw_arrive two; rm -f "$SWT/lock-log" "$SWT/move"
out_sw1="$(sw_pull SW_RAN="$SWT/ran1")"
sw_end1="$(cat "$SWT/now")"
dbg "#2758 a pull with the slot held: $out_sw1"
check "#2758 the fixture: the suite did not run while the slot was held" "[ ! -f '$SWT/ran1' ]"
check "#2758 a pull whose suite only waited for the slot is not reported as a suite still running" \
  "! grep -q 'still running after' <<< \"\$out_sw1\""
check "#2758 it says in its own words that the suite waited for the full suite slot and ran nothing" \
  "line_has \"\$out_sw1\" 'hook suite did NOT run here' 'full suite slot' 'ran nothing'"
check "#2758 and it names the run holding the slot" \
  "line_has \"\$out_sw1\" 'hook suite did NOT run here' \"pid $SWHP\""
check "#2758 the wait ended inside the pull's deadline (clock at $sw_end1, deadline at 1001800)" \
  "[ '$sw_end1' -lt 1001800 ]"
check "#2758 it is recorded as a run that waited for the slot, not as one that was stopped" \
  "grep -q '^outcome=slotwait' '$SWR/.hook-tests'"
check "#2758 the sync lock was looked at during the wait, and never held while the suite waited" \
  "[ -s '$SWT/lock-log' ] && ! grep -q held '$SWT/lock-log'"
out_sw1s="$(CLAUDE_HOME="$SWH" SYNC_REPO="$SWR" SYNC_NO_GIT=1 SYNC_NO_NOTIFY=1 bash "$SCRIPT" status 2>&1)"
dbg "#2758 status after the wait: $out_sw1s"
check "#2758 status says the landed hooks are unverified because the suite waited for the slot" \
  "line_has \"\$out_sw1s\" 'did NOT run' 'full suite slot, which another large run held' 'Nothing that landed has been verified'"

# ---- the change watcher does not rerun it: every tick would block behind the same queue ----
out_sw2w="$(sw_pull SYNC_IN_WATCH=1 SW_RAN="$SWT/ran2w")"
check "#2758 a receive in the change watcher that landed no hook leaves the record for a pull" \
  "[ ! -f '$SWT/ran2w' ] && grep -q '^outcome=slotwait' '$SWR/.hook-tests'"

# ---- the slot wait setting: honoured below the deadline, said and replaced at or above it ----
# These pulls land no hook: the slotwait record alone is what makes them run the suite.
out_sw5="$(sw_pull SYNC_HOOK_TESTS_SLOT_WAIT=300 SW_RAN="$SWT/ran5")"
dbg "#2758 a 300s slot wait: $out_sw5"
check "#2758 a pull owed a run by the last slot wait runs it, and a slot wait set below the deadline is the one used" \
  "line_has \"\$out_sw5\" 'hook suite did NOT run here' 'waited 6m for' 'the most this pull allows'"
out_sw6="$(sw_pull SYNC_HOOK_TESTS_SLOT_WAIT=1800 SW_RAN="$SWT/ran6")"
dbg "#2758 a slot wait as long as the deadline: $out_sw6"
check "#2758 a slot wait as long as the deadline is named as refused, and half the deadline used instead" \
  "line_has \"\$out_sw6\" \"SYNC_HOOK_TESTS_SLOT_WAIT='1800'\" 'not shorter than the 1800s deadline' 'at most 900s'"
check "#2758 and that run still ended inside its deadline, saying it waited for the slot" \
  "line_has \"\$out_sw6\" 'hook suite did NOT run here' 'waited 16m for'"
out_sw7="$(sw_pull SYNC_HOOK_TESTS_SLOT_WAIT=soon SW_RAN="$SWT/ran7")"
check "#2758 a slot wait that is not a number is named, and half the deadline used instead" \
  "line_has \"\$out_sw7\" \"SYNC_HOOK_TESTS_SLOT_WAIT='soon'\" 'not a whole number' 'at most 900s'"
check "#2758 (fixture) none of those runs reached the suite while the slot was held" \
  "[ ! -f '$SWT/ran5' ] && [ ! -f '$SWT/ran6' ] && [ ! -f '$SWT/ran7' ]"

# ---- the runner's other refusal: the line stood still (claude-config#2835) ----
# Since #2835 the runner also refuses, exit 75, once the line has not moved for
# HOOK_TESTS_SLOT_STILL, in its own words. Set here below the pull's own bound, that refusal comes
# first, and the pull must report it as what it was (how long the line stood still, and who held
# the slot), not as a wait of "its whole bound" naming nobody. The clock moves 120 seconds a look, so
# a 240 second bound is reached on the third look, at 4 minutes (all set here, not measured).
out_sw8="$(sw_pull HOOK_TESTS_SLOT_STILL=240 SYNC_HOOK_TESTS_SLOT_WAIT=600 SW_RAN="$SWT/ran8")"
dbg "#2835 a pull whose run refused because the line stood still: $out_sw8"
check "#2835 the pull says the line stood still, for how long, and that the suite ran nothing" \
  "line_has \"\$out_sw8\" 'hook suite did NOT run here' 'waited 4m for' 'the line stood still for the last 4m' 'ran nothing'"
check "#2835 and it names the run holding the slot" \
  "line_has \"\$out_sw8\" 'hook suite did NOT run here' \"pid $SWHP\""
check "#2835 and it never says the run waited its whole bound" \
  "! grep -q 'its whole bound' <<< \"\$out_sw8\""
check "#2835 it is recorded as a run that waited for the slot, and the suite did not run" \
  "[ ! -f '$SWT/ran8' ] && grep -q '^outcome=slotwait' '$SWR/.hook-tests'"

# ---- the next pull reruns it although no hook arrived, and the record is replaced ----
kill "$SWHP" 2>/dev/null || true
out_sw2="$(sw_pull SW_RAN="$SWT/ran2")"
dbg "#2758 the next pull, no hook landing, slot free: $out_sw2"
check "#2758 the next pull reruns the suite a slot wait left unrun, though no hook arrived with it" \
  "[ -f '$SWT/ran2' ] && grep -q '^outcome=passed' '$SWR/.hook-tests'"
check "#2758 and its closing line says the suite passed" \
  "line_has \"\$out_sw2\" 'hook suite passed here' 'all 1 of its suites'"
# The control: with the record passed, a pull landing nothing runs nothing, as before (L1).
out_sw3="$(sw_pull SW_RAN="$SWT/ran3")"
check "#2758 (control) a pull landing no hook after a pass runs no suite" "[ ! -f '$SWT/ran3' ]"

# ---- the slot frees partway, then the suite outruns the deadline: the wait is named ----
SWHP2="$(sw_holder)"; sw_hold "$SWHP2"
cat "$SWT/now" > "$SWT/t0"
# The holder ends once the clock passes ten minutes, so the run waits that long and then takes it.
cat > "$SWT/slot-clock" <<SWCLK
#!/usr/bin/env bash
n="\$(cat "$SWT/now")"
case "\$n" in ''|*[!0-9]*) echo "slot-clock read '\$n'" >> "$SWT/empty-reads" ;; esac
"$SWT/clock-move" "\$(( n + 120 ))"
[ "\$n" -ge "\$(( \$(cat "$SWT/t0") + 600 ))" ] && kill "$SWHP2" 2>/dev/null
printf '%s\n' "\$n"
SWCLK
sw_arrive three; rm -f "$SWT/move"
out_sw4="$(sw_pull SW_HANG="$SWT/move")"
dbg "#2758 the slot freed after ten minutes, then a suite that never ends: $out_sw4"
check "#2758 the fixture: the suite started once the holder ended" "[ -f '$SWT/move' ]"
check "#2758 a suite stopped at the deadline after waiting for the slot says how long it waited" \
  "line_has \"\$out_sw4\" 'could NOT be completed here' 'still running after 1800s' 'waited' 'full suite slot'"
kill "$SWHP2" 2>/dev/null || true
# Every outcome above depends on the fixture's clock answering every read (claude-config#2765).
dbg "#2765 clock reads that were not a number: $(cat "$SWT/empty-reads" 2>/dev/null)"
check "#2765 (fixture) the shared clock answered every read with a number, so no pull fell back to the real clock" \
  "[ ! -s '$SWT/empty-reads' ] && ! grep -q 'SYNC_TEST_SUITE_CLOCK .* not a whole number' <<< \"\$out_sw0\$out_sw1\$out_sw2w\$out_sw5\$out_sw6\$out_sw7\$out_sw8\$out_sw2\$out_sw3\$out_sw4\""
SYNC_NO_HOOK_TESTS=1

suite_alone_result
