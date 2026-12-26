#!/usr/bin/env bash
# A merge to main reaches a Mac whether or not a file changes on it, and status says when the clone
# is behind main's newest tested commit (claude-config#3396).
#
# On 2026-11-21 on the personal MacBook two merges with green checks (#3381 at 7:54 AM ET, #3382 at
# 8:11 AM ET) sat uninstalled: the change watcher wakes only when fswatch reports a local change, its
# last tick was 7:29 AM ET, and the receive timer runs once a day. A pull typed at about 8:22 AM ET
# installed both. Nothing said the clone was behind.
#
# This suite holds:
#   1. A watcher with no local change asks the shared repo on its timer, and a clone level with main
#      does nothing more: no tick, no send.
#   2. A new commit on main whose tests passed is installed by the next timer wake, through the
#      same locked and CI gated tick an edit runs.
#   3. A head still being tested is ticked once, never installed, and then only asked about; a
#      commit below it that passes later is taken in, and the head is once it passes.
#   4. A head that failed is never installed and is not ticked again.
#   5. A held lock, a hold and an unreachable shared repo each skip the wake, recorded and said.
#   6. Two watchers waking at once install the commit once and fail nothing (assume it runs twice).
#   7. status says when the clone is behind main's newest tested commit, by how many commits and
#      since when; says nothing when it is level with it or behind only untested commits; and says
#      when it could not read the verdicts.
#   8. A wake on a clone an unfinished rebase left on no branch concludes it, tried again after a
#      tick that met the lock; a rebase that cannot be concluded, a conflict and a person's
#      interactive rebase are each reported once and left for a person (#5043).
#   9. A receive that exits as if it worked but leaves the clone on no branch stops before applying.
#
# Everything is a fixture: CLAUDE_HOME and SYNC_REPO are throwaways, the shared repo is a bare repo
# on disk, gh is a stand in answering per commit, and every seam that could reach the Mac's own
# files is pointed into WORK. No test waits on a duration: the watcher's timer is one second (the
# shortest bash 3.2's read accepts), and each run ends on the CONDITION it is waiting for, read from
# the record the watcher writes, with a bound only as a guard against a run that never gets there
# (L290, L524).
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPT="$HERE/../claude-sync"
. "$HERE/../payload/hooks/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

pass=0; fail=0
check(){   # $1 = name  $2 = a command string that succeeds when the check holds  [$3 = output to show]
  if eval "$2"; then pass=$((pass + 1)); else
    fail=$((fail + 1)); echo "FAIL: $1"
    [ -n "${3:-}" ] && printf '%s\n' "$3" | sed -n '1,25p' | sed 's/^/    /'
  fi
  return 0
}
# Every pattern on ONE line of the output, so two halves of different sentences cannot pass it.
line_has(){   # $1 = output  $2.. = fixed strings
  local cur="$1" p
  [ -n "$cur" ] || return 1
  shift
  for p in "$@"; do cur="$(printf '%s\n' "$cur" | grep -F -- "$p")" || return 1; done
  [ -n "$cur" ]
}

# A setup step that fails stops the suite before any fixture exists, and says so as a failure.
w_setup_refused(){   # $1 = what could not be done
  echo "FAIL: $(basename "$0"): $1, so the suite cannot stand inside a fixture of its own. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
WORK="$(mktemp -d "${TMPDIR:-/tmp}/watch-timer.XXXXXX")" || w_setup_refused "no throwaway folder could be made under ${TMPDIR:-/tmp}"
WORK="$(cd "$WORK" && pwd -P)" || w_setup_refused "the throwaway folder $WORK could not be entered"
HOLDER_PID=""
trap '[ -n "$HOLDER_PID" ] && kill "$HOLDER_PID" 2>/dev/null; rm -rf "$WORK"' EXIT
# Every git command here names its fixture repository. One run in a folder under WORK that is no
# repository stops at WORK rather than walking up into whatever checkout holds it. git walks up
# past a ceiling started from the ceiling itself, so the suite stands in a folder below it.
export GIT_CEILING_DIRECTORIES="$WORK"
mkdir -p "$WORK/cwd" && cd "$WORK/cwd" || w_setup_refused "the folder $WORK/cwd it stands in could not be made or entered"

export SYNC_SCRATCH_ROOT="$WORK/scratch-root"; mkdir -p "$SYNC_SCRATCH_ROOT"
export SYNC_MANAGED_SETTINGS="$WORK/managed-settings.json"
printf '{"prependPlugins": []}\n' > "$SYNC_MANAGED_SETTINGS"
export SYNC_CLAUDE_BIN="$WORK/no-such-claude" SYNC_RTK_BIN="$WORK/no-such-rtk"
export SYNC_TEMP_ROOTS="/no-such-temp-root-exists-here"
export SYNC_LOG_FILE="$WORK/sync.log"
export SYNC_CLONE_REGISTRY="$WORK/clone-registry"; : > "$SYNC_CLONE_REGISTRY"
export SYNC_ZSHRC="$WORK/zshrc" SYNC_HOLD_FILE="$WORK/hold" SYNC_RETIRED_FILE="$WORK/retired"
export SYNC_WATCH_PID_FILE="$WORK/watch.pid"
# This suite starts one copy of claude-sync as the watcher many times in a few minutes, which is what
# a copy that keeps ending as soon as it starts looks like (#1594), and the fifth start would park.
export SYNC_WATCH_LOOP_MAX=100000
# A refused catch up is held off this long by the send; 0 here, and one case sets it (see case 4).
export SYNC_RECONCILE_RETRY=0
export SYNC_NO_HOOK_TESTS=1 SYNC_NO_SEND_TESTS=1 SYNC_NO_NOTIFY=1
export SYNC_REPO_SLUG="acme/widgets"

# A gh that answers each commit with the state recorded for it (the last line for a commit wins), and
# in_progress for a commit nothing was recorded for, as the #2230 section of test-claude-sync.sh does.
# Its paths are written in, never read from the environment, so nothing has to be exported for it.
WBIN="$WORK/bin"; mkdir -p "$WBIN"
WSTATES="$WORK/ci-states"; : > "$WSTATES"
WCALLS="$WORK/ci-calls"; : > "$WCALLS"
cat > "$WBIN/gh" <<STUB
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "$WCALLS"
sha=""
for a in "\$@"; do
  case "\$a" in repos/*/commits/*/check-runs) sha="\${a#*/commits/}"; sha="\${sha%%/*}" ;; esac
done
st="\$(awk -v s="\$sha" '\$1 == s { v = \$2 } END { print v }' "$WSTATES" 2>/dev/null)"
printf '%s\n' "\${st:-in_progress}"
STUB
chmod +x "$WBIN/gh"
export SYNC_GH="$WBIN/gh"
w_ci(){ printf '%s %s\n' "$1" "$2" >> "$WSTATES"; }   # $1 = commit  $2 = its check state

WB="$WORK/bare.git"; git init -q --bare -b main "$WB"
WA="$WORK/repoA"; git clone -q "$WB" "$WA" 2>/dev/null
WR="$WORK/repoB"; git clone -q "$WB" "$WR" 2>/dev/null
WHA="$WORK/homeA"; mkdir -p "$WHA/skills/base"; echo '{"hooks":{}}' > "$WHA/settings.json"
WHB="$WORK/homeB"; mkdir -p "$WHB/skills"; echo '{"hooks":{}}' > "$WHB/settings.json"
printf -- '---\nname: base\ndescription: base\n---\nbase\n' > "$WHA/skills/base/SKILL.md"
w_sync(){   # $1 = A or B -> a sync typed on that Mac, as the fixture's setup
  if [ "$1" = A ]; then
    CLAUDE_HOME="$WHA" SYNC_REPO="$WA" SYNC_HOSTNAME=mac-wt-A bash "$SCRIPT" sync >/dev/null 2>&1 || true
  else
    CLAUDE_HOME="$WHB" SYNC_REPO="$WR" SYNC_HOSTNAME=mac-wt-B bash "$SCRIPT" sync >/dev/null 2>&1 || true
  fi
}
w_sync A; w_sync B
# A merge on main, made with git alone, the way a pull request lands: prints the new head.
w_publish(){   # $1 = skill  $2 = body
  git -C "$WA" fetch -q origin 2>/dev/null
  git -C "$WA" reset -q --hard origin/main
  mkdir -p "$WA/payload/skills/$1"
  printf -- '---\nname: %s\ndescription: %s\n---\n%s\n' "$1" "$1" "$2" > "$WA/payload/skills/$1/SKILL.md"
  git -C "$WA" add "payload/skills/$1/SKILL.md"
  git -C "$WA" -c user.name=fixture -c user.email=fixture@example.invalid commit -q -m "merge the $1 skill"
  # The shared repo takes the merge by fetching it, not by a push from repoA: a push here stands
  # behind a folder the merge gates cannot place before the suite runs, so they refuse the suite.
  git -C "$WB" fetch -q "$WA" HEAD:main 2>/dev/null
  git -C "$WB" rev-parse main
}
w_has(){ grep -q "$2" "$WHB/skills/$1/SKILL.md" 2>/dev/null; }   # $1 = skill  $2 = text Mac B runs
# Mac B's clone at rest: on main, no rebase in progress, no sync lock held. w_clone_state says which
# of the three is not so, in git's own words, for the check that fails.
w_settled(){
  [ "$(git -C "$WR" symbolic-ref -q HEAD 2>/dev/null)" = refs/heads/main ] \
    && [ ! -d "$WR/.git/rebase-merge" ] && [ ! -d "$WR/.git/rebase-apply" ] && [ ! -e "$WR/.sync-lock" ]
}
w_clone_state(){
  git -C "$WR" status -sb 2>&1 | sed -n '1,8p'
  ls -d "$WR/.git/rebase-merge" "$WR/.git/rebase-apply" "$WR/.sync-lock" 2>/dev/null
}
w_field(){ awk -F '\t' -v f="$1" 'NR == 1 { print $f }' "$WR/.watch-idle" 2>/dev/null; }   # 1 at 2 verdict 3 remote 4 handed

# The watcher, with a stand in fswatch that reports no change at all and ends once the record the
# watcher writes on a timer wake satisfies the condition given, or after 600 looks (a guard, not a
# wait: every case below ends on its condition in a few wakes).
w_watch(){   # $1 = the verdict to wait for  $2 = output file  [env assignments...]
  local want="$1" out="$2" fs="$WORK/fswatch.$RANDOM" since
  shift 2
  since="$(date +%s)"
  cat > "$fs" <<FS
#!/usr/bin/env bash
n=0
while [ "\$n" -lt ${WATCH_TIMER_GUARD:-600} ]; do
  if awk -F '\t' -v w="$want" -v s="$since" 'NR == 1 && \$2 == w && \$1 > s { f = 1 } END { exit !f }' "$WR/.watch-idle" 2>/dev/null; then exit 0; fi
  sleep 0.1; n=\$((n + 1))
done
FS
  chmod +x "$fs"
  env SYNC_FSWATCH="$fs" SYNC_WATCH_POLL=1 CLAUDE_HOME="$WHB" SYNC_REPO="$WR" SYNC_HOSTNAME=mac-wt-B "$@" \
    bash "$SCRIPT" watch > "$out" 2>&1 || true
}
w_wakes(){ grep -c 'woke on its timer' "$1" 2>/dev/null || true; }

# ---- 1. level with main: the timer asks, and nothing more happens ----
: > "$WORK/hits"
: > "$WCALLS"
w_watch level "$WORK/w1.out" SYNC_WATCH_SEND="printf 'x\n' >> '$WORK/hits'"
w1="$(cat "$WORK/w1.out")"
check "(fixture) Mac B starts level with the shared repo, running its base skill" "w_has base base" "$w1"
check "a watcher with no local change asks the shared repo on its timer, and records that it is level" \
  "[ \"\$(w_field 2)\" = level ] && [ \"\$(w_field 3)\" = \"\$(git -C '$WB' rev-parse main)\" ]" "$w1"
check "and a level clone runs no tick at all" "[ ! -s '$WORK/hits' ] && [ \"\$(w_wakes '$WORK/w1.out')\" = 0 ]" "$w1"
check "and asks GitHub nothing, since there is nothing to judge" "[ ! -s '$WCALLS' ]" "$(cat "$WCALLS")"
check "its start line says how often it asks" "line_has \"\$w1\" 'asks the shared repo every 1 second'" "$w1"

# ---- 2. a merge whose tests passed arrives with no local change ----
c1="$(w_publish first 'C1, tests passed')"; w_ci "$c1" success
w_watch level "$WORK/w2.out"
w2="$(cat "$WORK/w2.out")"
check "a merge whose tests passed is installed by the timer, with nothing changed on this Mac" "w_has first 'C1, tests passed'" "$w2"
check "the log says the timer woke it, naming the commit main has" "line_has \"\$w2\" 'woke on its timer' '${c1:0:8}'" "$w2"
check "and the tick then said what it did, as an edit's tick does" "line_has \"\$w2\" 'claude-sync watch:' 'nothing to send'" "$w2"
check "and asked the CI verdict for it, through the gate" "grep -q \"commits/$c1/check-runs\" '$WCALLS'" "$(cat "$WCALLS")"

# ---- 3. a head still being tested: one tick, nothing installed, then only asked about ----
c2="$(w_publish second 'C2, passes later')"
c3="$(w_publish third 'C3, newest, still being tested')"
w_watch waiting "$WORK/w3.out"
w3="$(cat "$WORK/w3.out")"
check "while every new commit is still being tested nothing of them is installed" \
  "[ ! -e '$WHB/skills/second/SKILL.md' ] && [ ! -e '$WHB/skills/third/SKILL.md' ]" "$w3"
check "a new head is handed to one tick, and later wakes only ask about it" \
  "[ \"\$(w_wakes '$WORK/w3.out')\" = 1 ] && [ \"\$(w_field 4)\" = '$c3' ]" "$w3"
check "the record says it is waiting on the head's tests" "[ \"\$(w_field 2)\" = waiting ]" "$(head -1 "$WR/.watch-idle")"
w_ci "$c2" success
w_watch waiting "$WORK/w3b.out"
w3b="$(cat "$WORK/w3b.out")"
check "a commit below the head that passes later is taken in by the next wake" "w_has second 'C2, passes later'" "$w3b"
check "and the head, still being tested, is not" "[ ! -e '$WHB/skills/third/SKILL.md' ]" "$w3b"
check "and the wake says why it ticked" "line_has \"\$w3b\" 'woke on its timer' '${c2:0:8}' 'passed its tests'" "$w3b"
w_ci "$c3" success
w_watch level "$WORK/w3c.out"
w3c="$(cat "$WORK/w3c.out")"
check "the head is installed by the wake after it passes" "w_has third 'C3, newest'" "$w3c"

# ---- 4. a head that failed: never installed, and not ticked again ----
c4="$(w_publish fourth 'C4, failed')"; w_ci "$c4" failure
w_watch waiting "$WORK/w4.out"
w4="$(cat "$WORK/w4.out")"
check "a head that failed its tests is never installed" "[ ! -e '$WHB/skills/fourth/SKILL.md' ]" "$w4"
check "and is handed to one tick only" "[ \"\$(w_wakes '$WORK/w4.out')\" = 1 ]" "$w4"
c5="$(w_publish fifth 'C5, the fix')"; w_ci "$c5" success
# The send holds off a catch up for SYNC_RECONCILE_RETRY after one is refused, and the wake honours
# that rather than counting one more skipped send on every wake. The rest of this suite sets it to
# 0, because its one second timer is far inside the 300 second default (set in the code, not
# measured); the real timer is not.
w_watch waiting "$WORK/w4h.out" SYNC_RECONCILE_RETRY=3600
check "a wake inside the hold off after a refused catch up runs no tick, and says why" \
  "[ \"\$(w_wakes '$WORK/w4h.out')\" = 0 ] && [ ! -e '$WHB/skills/fifth/SKILL.md' ] && grep -q 'SYNC_RECONCILE_RETRY' '$WR/.watch-idle'" \
  "$(cat "$WORK/w4h.out" "$WR/.watch-idle")"
w_watch level "$WORK/w4b.out"
check "(control) the fix that lands after it is installed, the failed commit's change with it" \
  "w_has fifth 'C5, the fix' && w_has fourth 'C4, failed'" "$(cat "$WORK/w4b.out")"

# ---- 5. a held lock, a hold, an unreachable shared repo: the wake does nothing, and says why ----
c6="$(w_publish sixth 'C6, waits for the lock')"; w_ci "$c6" success
sleep 300 & HOLDER_PID=$!
mkdir -p "$WR/.sync-lock"; printf '%s\n' "$HOLDER_PID" > "$WR/.sync-lock/pid"; printf 'mac-wt-B\n' > "$WR/.sync-lock/host"
w_watch busy "$WORK/w5.out"
w5="$(cat "$WORK/w5.out")"
check "a wake while another run holds the sync lock runs no tick and installs nothing" \
  "[ ! -e '$WHB/skills/sixth/SKILL.md' ] && [ \"\$(w_wakes '$WORK/w5.out')\" = 0 ]" "$w5"
check "and its record names the run that holds the lock" "[ \"\$(w_field 2)\" = busy ] && grep -q \"$HOLDER_PID\" '$WR/.watch-idle'" "$(head -1 "$WR/.watch-idle")"
rm -rf "$WR/.sync-lock"; kill "$HOLDER_PID" 2>/dev/null; wait "$HOLDER_PID" 2>/dev/null; HOLDER_PID=""
CLAUDE_HOME="$WHB" SYNC_REPO="$WR" bash "$SCRIPT" hold 5 "committing by hand" >/dev/null 2>&1
w_watch held "$WORK/w5b.out"
check "a wake while a hold is in force runs no tick and installs nothing" \
  "[ ! -e '$WHB/skills/sixth/SKILL.md' ] && [ \"\$(w_wakes '$WORK/w5b.out')\" = 0 ] && [ \"\$(w_field 2)\" = held ]" "$(cat "$WORK/w5b.out")"
CLAUDE_HOME="$WHB" SYNC_REPO="$WR" bash "$SCRIPT" release --force >/dev/null 2>&1
git -C "$WR" remote set-url origin "$WORK/no-such-remote.git"
w_watch unreachable "$WORK/w5c.out"
w5c="$(cat "$WORK/w5c.out")"
check "a wake that cannot reach the shared repo installs nothing and stays up" \
  "[ ! -e '$WHB/skills/sixth/SKILL.md' ] && [ \"\$(w_field 2)\" = unreachable ]" "$w5c"
check "and does not log every failed look, which status and the record carry" "[ \"\$(w_wakes '$WORK/w5c.out')\" = 0 ] && ! grep -q 'FAILED' '$WORK/w5c.out'" "$w5c"
# An ask the shared repo never answers moved to the (#3396) section of tests/test-claude-sync.sh.
git -C "$WR" remote set-url origin "$WB"

# ---- 6. assume it runs twice: two watchers wake at once ----
w_watch level "$WORK/w6a.out" SYNC_WATCH_PID_FILE="$WORK/watch-a.pid" &
w6a_pid=$!
w_watch level "$WORK/w6b.out" SYNC_WATCH_PID_FILE="$WORK/watch-b.pid"
wait "$w6a_pid" 2>/dev/null
check "two watchers waking together install the commit" "w_has sixth 'C6, waits for the lock'" "$(cat "$WORK/w6a.out" "$WORK/w6b.out")"
check "and neither fails" "! grep -q 'FAILED' '$WORK/w6a.out' '$WORK/w6b.out'" "$(cat "$WORK/w6a.out" "$WORK/w6b.out")"
check "and the shared repo is untouched by either: main is still the merge" \
  "[ \"\$(git -C '$WB' rev-parse main)\" = '$c6' ]"
check "and the clone ends on its branch, with no rebase and no lock left behind" "w_settled" \
  "$(w_clone_state; echo '--- watcher a'; cat "$WORK/w6a.out"; echo '--- watcher b'; cat "$WORK/w6b.out")"

# ---- 7. status: behind main's newest tested commit, by how many and since when ----
w_status(){ env CLAUDE_HOME="$WHB" SYNC_REPO="$WR" SYNC_HOSTNAME=mac-wt-B "$@" bash "$SCRIPT" status 2>&1; }
s0="$(w_status)"
check "status says nothing about being behind when the clone is level with main" \
  "! printf '%s\n' \"\$s0\" | grep -q 'newest tested commit'" "$s0"
c7="$(w_publish seventh 'C7, passed')"; w_ci "$c7" success
c8="$(w_publish eighth 'C8, passed')"; w_ci "$c8" success
c9="$(w_publish ninth 'C9, still being tested')"
s1="$(w_status)"
check "status says the clone is behind main's newest tested commit, by how many commits" \
  "line_has \"\$s1\" '2 commits behind' 'newest tested commit' '${c8:0:8}'" "$s1"
check "and since when" "line_has \"\$s1\" 'newest tested commit' 'since'" "$s1"
s1u="$(w_status SYNC_GH="$WORK/no-such-gh")"
check "status says so when it could not read which commits passed, rather than nothing" \
  "line_has \"\$s1u\" 'behind' 'could not be read'" "$s1u"
w_watch waiting "$WORK/w7.out"
s2="$(w_status)"
check "(fixture) the next wake took in everything that passed" "w_has eighth 'C8, passed' && [ ! -e '$WHB/skills/ninth/SKILL.md' ]" "$(cat "$WORK/w7.out")"
check "status says nothing when the clone is behind only commits still being tested" \
  "! printf '%s\n' \"\$s2\" | grep -q 'newest tested commit'" "$s2"
# A commit that passed, under a head that FAILED: the gate takes nothing in below a red head, so
# status must not promise the watcher will take it in (the receiving stuck line says why).
c10="$(w_publish tenth 'C10, passed')"; w_ci "$c10" success
c11="$(w_publish eleventh 'C11, failed')"; w_ci "$c11" failure
s3="$(w_status)"
check "status does not offer a passed commit under a failed head as one the watcher will take in" \
  "! printf '%s\n' \"\$s3\" | grep -q 'newest tested commit'" "$s3"

# ---- 8. a clone left on no branch by an unfinished rebase: the timer wake concludes or reports it ----
# A rebase a run never finished leaves the clone on no branch, where it takes nothing in (#5043).
# A timer wake on it runs the locked tick, whose recover_unfinished_rebase concludes a rebase with
# nothing outstanding, or refuses, naming the path, on a real conflict. A conclusion that failed,
# and a person's own rebase, are said once and left; so is a conflict after its first report.
# Mac B commits its own line to a file outside the payload, main changes the same line, and Mac B's
# rebase onto main stops on it. Prints the new head of main.
w_midrebase(){   # $1 = resolve|leave  $2 = a word for this round
  local c
  printf 'mine %s\n' "$2" > "$WR/notes-$2.txt"
  git -C "$WR" add "notes-$2.txt"
  git -C "$WR" -c user.name=fixture -c user.email=fixture@example.invalid commit -q -m "Mac B's own $2"
  git -C "$WA" fetch -q origin 2>/dev/null
  git -C "$WA" reset -q --hard origin/main
  printf 'theirs %s\n' "$2" > "$WA/notes-$2.txt"
  git -C "$WA" add "notes-$2.txt"
  git -C "$WA" -c user.name=fixture -c user.email=fixture@example.invalid commit -q -m "main's $2"
  git -C "$WB" fetch -q "$WA" HEAD:main 2>/dev/null
  c="$(git -C "$WB" rev-parse main)"
  w_ci "$c" success
  git -C "$WR" fetch -q origin 2>/dev/null
  git -C "$WR" -c user.name=fixture -c user.email=fixture@example.invalid rebase -q origin/main >/dev/null 2>&1
  if [ "$1" = resolve ]; then
    printf 'resolved %s\n' "$2" > "$WR/notes-$2.txt"; git -C "$WR" add "notes-$2.txt"
  fi
  printf '%s' "$c"
}
c12="$(w_midrebase resolve r8)"
check "(fixture) Mac B's clone is on no branch, mid rebase, with nothing left to settle" \
  "! git -C '$WR' symbolic-ref -q HEAD >/dev/null && [ -d '$WR/.git/rebase-merge' ] && [ -z \"\$(git -C '$WR' diff --name-only --diff-filter=U)\" ]" \
  "$(w_clone_state)"
# git marks a plain rebase as interactive too (rebase-merge/interactive), so the wake tells a
# person's rebase by the steps it ran; a plain one runs only picks.
check "(fixture) and the plain rebase's steps so far are picks alone, which the wake reads as no person's" \
  "[ -s '$WR/.git/rebase-merge/done' ] && ! grep -v -E '^(pick|p) ' '$WR/.git/rebase-merge/done' | grep -q ." \
  "$(ls "$WR/.git/rebase-merge"; echo '--- done'; cat "$WR/.git/rebase-merge/done" 2>&1)"
w_watch level "$WORK/w8.out"
w8="$(cat "$WORK/w8.out")"
check "a timer wake on a clone left mid rebase runs the locked tick, which concludes it" "w_settled" \
  "$(w_clone_state; echo '--- watcher'; printf '%s\n' "$w8"; echo '--- record'; cat "$WR/.watch-idle")"
check "and says so in the log, rather than recording only that no branch could be read" \
  "line_has \"\$w8\" 'concluded an unfinished rebase'" "$w8"
check "and the tick then took in main's merge, onto main itself" "git -C '$WR' merge-base --is-ancestor '$c12' refs/heads/main" "$w8"
# Each round below starts from main as the shared repo has it, whatever the one before it left.
w_back_on_main(){
  git -C "$WR" rebase --abort >/dev/null 2>&1
  rm -rf "$WR/.git/rebase-merge"
  git -C "$WR" checkout -q main 2>/dev/null
  git -C "$WR" reset -q --hard origin/main
}
w_back_on_main
# A tick that met the lock held never tried to conclude, so the next wake ticks again. The lock is a
# folder with no pid yet, which a wake does not count as held and a tick waits on for as long as
# SYNC_LOCK_WAIT, which this case sets.
w_midrebase resolve r8l >/dev/null
mkdir "$WR/.sync-lock"
w_watch off-branch "$WORK/w8l.out" SYNC_LOCK_WAIT=1
w8l="$(cat "$WORK/w8l.out")"
check "(fixture) a wake handed the rebase to a tick that met the lock and failed on it" \
  "[ \"\$(w_wakes '$WORK/w8l.out')\" = 1 ] && line_has \"\$w8l\" 'FAILED' && [ -d '$WR/.git/rebase-merge' ]" "$w8l"
rmdir "$WR/.sync-lock"
w_watch level "$WORK/w8l2.out"
check "a concludable rebase whose tick met the lock is concluded by the next wake" "w_settled" \
  "$(w_clone_state; echo '--- watcher'; cat "$WORK/w8l2.out")"
w_back_on_main
# A rebase folder git cannot continue from, as a git stopped while starting a rebase leaves it: it
# reads as nothing outstanding, and concluding it fails. One tick tries and says so; later wakes at
# the same commit leave it, so it is not a failure and a notification every ten minutes.
git -C "$WR" checkout -q --detach
mkdir "$WR/.git/rebase-merge"
w_watch off-branch "$WORK/w8p.out"
w_watch off-branch "$WORK/w8p2.out"
w8p="$(cat "$WORK/w8p.out" "$WORK/w8p2.out")"
check "a rebase that cannot be concluded is tried by one tick, which says why" \
  "line_has \"\$w8p\" 'FAILED' 'concluding that rebase failed'" "$w8p"
check "and is not tried again by the next wake at the same commit" \
  "[ \"\$(cat '$WORK/w8p.out' '$WORK/w8p2.out' | grep -c 'FAILED')\" = 1 ] && [ \"\$(w_wakes '$WORK/w8p2.out')\" = 0 ]" \
  "$(printf '%s\n' "$w8p"; cat "$WR/.watch-idle")"
w_back_on_main
# A person's own interactive rebase, paused at an edit with nothing left to apply, made by real git:
# the step list is edited by sed, which runs no git and ends by itself. The timer never finishes it:
# one line in the log, and it is left as it was.
printf 'mine r8i\n' > "$WR/notes-r8i.txt"
git -C "$WR" add notes-r8i.txt
git -C "$WR" -c user.name=fixture -c user.email=fixture@example.invalid commit -q -m "Mac B's own r8i"
GIT_SEQUENCE_EDITOR='sed -i.bak -e 1s/^pick/edit/' git -C "$WR" -c user.name=fixture -c user.email=fixture@example.invalid rebase -q -i HEAD~1 >/dev/null 2>&1
check "(fixture) Mac B's clone is paused at a person's edit, on no branch, with nothing left to apply" \
  "! git -C '$WR' symbolic-ref -q HEAD >/dev/null && grep -q '^edit ' '$WR/.git/rebase-merge/done' && ! grep -q '^[a-z]' '$WR/.git/rebase-merge/git-rebase-todo'" \
  "$(w_clone_state; echo '--- done'; cat "$WR/.git/rebase-merge/done" 2>&1)"
w_watch off-branch "$WORK/w8i.out"
w_watch off-branch "$WORK/w8i2.out"
w8i="$(cat "$WORK/w8i.out")"
check "a timer wake leaves a person's interactive rebase alone, and says so once" \
  "line_has \"\$w8i\" 'interactive rebase somebody started' 'rebase --continue' && [ \"\$(w_wakes '$WORK/w8i.out')\" = 0 ] && [ -d '$WR/.git/rebase-merge' ] && ! grep -q 'interactive rebase' '$WORK/w8i2.out'" \
  "$(printf '%s\n' "$w8i"; echo '--- next wake'; cat "$WORK/w8i2.out"; w_clone_state)"
w_back_on_main
c13="$(w_midrebase leave r8b)"
check "(fixture) Mac B's clone is mid rebase with a conflict waiting" \
  "[ -n \"\$(git -C '$WR' diff --name-only --diff-filter=U)\" ]" "$(w_clone_state)"
w_watch off-branch "$WORK/w8b.out"
w8b="$(cat "$WORK/w8b.out")"
check "a timer wake on a rebase with a real conflict reports it in the log, naming the path" \
  "line_has \"\$w8b\" 'FAILED' 'still waiting on a conflict in: notes-r8b.txt'" "$w8b"
w_watch off-branch "$WORK/w8c.out"
check "and a later wake in the same stretch records it without ticking or logging it again" \
  "[ \"\$(w_wakes '$WORK/w8c.out')\" = 0 ] && ! grep -q 'FAILED' '$WORK/w8c.out' && [ \"\$(w_field 2)\" = off-branch ]" \
  "$(cat "$WORK/w8c.out" "$WR/.watch-idle")"
check "and leaves the conflict where it was, for a person to settle" \
  "[ -n \"\$(git -C '$WR' diff --name-only --diff-filter=U)\" ] && [ -d '$WR/.git/rebase-merge' ]" "$(w_clone_state)"
# Back to main as the shared repo has it, Mac B's own conflicting commit dropped, for the cases below.
w_back_on_main

# ---- 9. a receive that exits as if it worked but leaves the clone on no branch stops, and says so ----
# A git that runs the real one, then leaves the clone on no branch after the receive's rebase or fast
# forward succeeds: the state case 6 is checked for, made on purpose. It calls the real git by its
# path, so it never runs itself.
REAL_GIT="$(command -v git)"
mkdir -p "$WORK/detach-bin"
cat > "$WORK/detach-bin/git" <<DETACH
#!/usr/bin/env bash
"$REAL_GIT" "\$@"; rc=\$?
case " \$* " in
  *" rebase "*"--autostash"*|*" merge --ff-only "*)
    if [ "\$rc" -eq 0 ]; then
      repo="."; prev=""
      for a in "\$@"; do [ "\$prev" = -C ] && repo="\$a"; prev="\$a"; done
      "$REAL_GIT" -C "\$repo" checkout -q --detach
    fi ;;
esac
exit "\$rc"
DETACH
chmod +x "$WORK/detach-bin/git"
w_detached(){   # $1 = sync|pull -> its output, then a line with its exit code
  local rc=0 out
  out="$(env PATH="$WORK/detach-bin:$PATH" CLAUDE_HOME="$WHB" SYNC_REPO="$WR" SYNC_HOSTNAME=mac-wt-B bash "$SCRIPT" "$1" 2>&1)" || rc=$?
  printf '%s\nexit=%s\n' "$out" "$rc"
}
c14="$(w_publish fourteenth 'C14, arrives on no branch')"; w_ci "$c14" success
o9="$(w_detached sync)"
check "a sync whose rebase leaves the clone on no branch fails, rather than closing as a receive" \
  "[ \"\$(printf '%s\\n' \"\$o9\" | tail -1)\" != exit=0 ] && line_has \"\$o9\" 'this receive began on main' 'left the clone on no branch'" "$o9"
check "and applies nothing it took in" "[ ! -e '$WHB/skills/fourteenth/SKILL.md' ]" "$o9"
# No rebase is in progress now, so no run can safely do anything: a timer wake says so and ticks not.
w_watch off-branch "$WORK/w9.out"
w9="$(cat "$WORK/w9.out")"
check "a timer wake on a clone on no branch with no rebase says so in the log, and runs no tick" \
  "line_has \"\$w9\" 'a timer wake found that this clone has no branch checked out and no rebase in progress' && [ \"\$(w_wakes '$WORK/w9.out')\" = 0 ]" "$w9"
check "and names the branch to go back to, and how" "line_has \"\$w9\" 'until it is back on main' 'switch main'" "$w9"
w_watch off-branch "$WORK/w9b.out"
check "and a later wake on the same commit says nothing more" \
  "! grep -q 'timer wake found' '$WORK/w9b.out' && [ \"\$(w_field 2)\" = off-branch ]" "$(cat "$WORK/w9b.out" "$WR/.watch-idle")"
git -C "$WR" checkout -q main
c15="$(w_publish fifteenth 'C15, fast forwarded onto no branch')"; w_ci "$c15" success
o9b="$(w_detached pull)"
check "a pull whose fast forward leaves the clone on no branch fails the same way" \
  "[ \"\$(printf '%s\\n' \"\$o9b\" | tail -1)\" != exit=0 ] && line_has \"\$o9b\" 'the fast forward onto the shared repo' 'left the clone on no branch'" "$o9b"
check "and applies nothing it took in" "[ ! -e '$WHB/skills/fifteenth/SKILL.md' ]" "$o9b"
git -C "$WR" checkout -q main
o9c="$(env CLAUDE_HOME="$WHB" SYNC_REPO="$WR" SYNC_HOSTNAME=mac-wt-B bash "$SCRIPT" pull 2>&1)"
check "(control) the same pull with the real git applies it" "w_has fifteenth 'C15, fast forwarded'" "$o9c"
# An uncommitted copy in the clone of a file the shared repo changes is set aside before the fast
# forward. The refusal says so and where it is, since the apply that would have taken it up never runs.
c16="$(w_publish sixteenth 'C16, main')"; w_ci "$c16" success
mkdir -p "$WHB/skills/sixteenth" "$WR/payload/skills/sixteenth"
printf -- '---\nname: sixteenth\ndescription: mine\n---\nmine 16\n' > "$WHB/skills/sixteenth/SKILL.md"
cp "$WHB/skills/sixteenth/SKILL.md" "$WR/payload/skills/sixteenth/SKILL.md"
o9d="$(w_detached pull)"
check "a refused receive names the edits it set aside first, and where they are now" \
  "line_has \"\$o9d\" 'left the clone on no branch' 'Set aside' 'still in this Mac' 'sixteenth'" "$o9d"
check "and this Mac's own copy is still its own" "w_has sixteenth 'mine 16'" "$o9d"
git -C "$WR" checkout -q main

# ---- where the writes landed (L322): the fixture, and nothing of this Mac's ----
check "the record the wakes write is inside the fixture clone, never this checkout" \
  "[ -f '$WR/.watch-idle' ] && [ ! -e '$HERE/../.watch-idle' ]"

echo ""
echo "PASS=$pass FAIL=$fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
