#!/usr/bin/env bash
# Tests for stale-worktree-nudge.sh and the run it starts, lib/stale-worktree-run.py.
#
# The nudge decides WHEN a cleanup run starts and when its answer is said; the runner holds the
# lock, records the run and writes the answer down. What the answer SAYS is check-stale-worktrees.sh's,
# tested on its own in test-check-stale-worktrees.sh, so here the check is replaced by a stub whose
# verdict and output the test sets, except in the last section, which drives the real check end to
# end against a fixture repository.
#
# No fixed sleeps (L290, L524). A run is held part way by a GATE, a file the stub waits for, and the
# test waits on conditions: the stub reaching its gate, the runner's process ending. Every wait has
# the hang ceiling (lib/hang-wait.sh, #1679), so a stub this suite forgets is gone within it rather
# than for ever, and a loaded Mac does not reach it with nothing broken.
set -uo pipefail

# Its own wall clock, and whatever it starts stopped with it however it ends (claude-config#465).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

# Every wait on a condition gives up at the one ceiling only a hang reaches (lib/hang-wait.sh,
# claude-config#1679), handed to the stand ins this suite writes as FAKE_HANG_S, since they run as
# processes of their own.
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/hang-wait.sh" || {
  echo "FAIL: $(basename "$0"): lib/hang-wait.sh is missing, so this suite's waits have no ceiling."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
export FAKE_HANG_S="$HANG_S"

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPT="$DIR/stale-worktree-nudge.sh"
# The hooks block beside this copy of the hooks, the shipped or the installed one (claude-config#1237).
. "$DIR/lib/settings-file.sh"
SETTINGS="$(hook_settings_file "$DIR/..")"
TMP="$(mktemp -d)"
case "${TMP%/}" in
  ''|/|"${HOME%/}") echo "refusing to run: throwaway directory came back as '$TMP'." >&2; exit 2 ;;
esac
TMP="$(cd "$TMP" && pwd -P)"
# The runners this suite starts are in sessions of their own, so the deadline's process tree kill
# cannot reach them. Opening every gate lets each one finish on its own in a moment.
trap 'touch "$TMP"/gate* 2>/dev/null; rm -rf "$TMP"' EXIT
# The real check asks where each open session is working, and a registry it cannot read keeps every
# worktree. Empty fixture folders give the same answer on a Mac and on CI, and never read this Mac's.
export CLAUDE_SESSION_REGISTRY_DIR="$TMP/sessions" CLAUDE_PROCESS_SESSIONS_DIR="$TMP/process-sessions" CLAUDE_PROJECTS_DIR="$TMP/projects"
mkdir -p "$CLAUDE_SESSION_REGISTRY_DIR" "$CLAUDE_PROJECTS_DIR" "$CLAUDE_PROCESS_SESSIONS_DIR"

pass=0; fail=0
ok(){ pass=$((pass + 1)); }
bad(){ fail=$((fail + 1)); echo "FAIL: $1"; }
check(){ if [[ "$3" == *"$2"* ]]; then ok; else bad "$1"; echo "  expected: $2"; echo "  actual: $3"; fi }
check_eq(){ if [[ "$3" == "$2" ]]; then ok; else bad "$1 (expected '$2', got '$3')"; fi }
# sid_among <sid> <ids, one per line>: true when one of the lines IS the id, compared whole, never
# a line merely holding it, since a short id is a substring of many others (#1959).
sid_among(){
  local line
  while IFS= read -r line; do [ "$line" = "$1" ] && return 0; done <<<"$2"
  return 1
}
G(){ git -c user.name=t -c user.email=t@t -c commit.gpgsign=false "$@"; }

# The settings that install this hook give it a timeout, Claude Code's bound on every prompt. The
# suite no longer runs the hook under it (claude-config#2429: a wall clock bound measures the
# Mac's load); it checks only that one is given.
TIMEOUT="$(python3 -c '
import json, sys
for m in json.load(open(sys.argv[1]))["hooks"]["UserPromptSubmit"]:
    for h in m.get("hooks", []):
        if "stale-worktree-nudge.sh" in h.get("command", ""):
            print(h.get("timeout", 60))
' "$SETTINGS" 2>/dev/null)"
[ -n "$TIMEOUT" ] && ok || bad "${SETTINGS:-no settings file beside $DIR} names a timeout for stale-worktree-nudge.sh"

# The stub check. Its verdict, output and stderr are set from outside. It RECORDS every call and
# the session it ran in, and with STUB_GATE set it marks that it has started, waits for the gate,
# which is how a run is held part way, and marks that it has left the gate.
STUB="$TMP/check.sh"
cat >"$STUB" <<'EOS'
#!/usr/bin/env bash
printf 'ran %s\n' "$*" >>"$STUB_CALLS"
python3 -c 'import os; print(os.getsid(0))' >>"$STUB_SIDS" 2>/dev/null
if [ -n "${STUB_GATE:-}" ]; then
  : >"$STUB_GATE.reached"
  t0=$SECONDS; while [ ! -e "$STUB_GATE" ] && [ $((SECONDS - t0)) -lt "${FAKE_HANG_S:-300}" ]; do sleep 0.05; done
  : >"$STUB_GATE.left"
fi
printf '%s\n' "${STUB_SAYS:-}"
[ -z "${STUB_ERR:-}" ] || printf '%s\n' "$STUB_ERR" >&2
exit "${STUB_RC:-0}"
EOS
chmod +x "$STUB"
export STUB_CALLS="$TMP/check-calls.log" STUB_SIDS="$TMP/check-sids.log"
: >"$STUB_CALLS"; : >"$STUB_SIDS"
calls(){ grep -c . "$STUB_CALLS" 2>/dev/null || true; }

PROJ="$TMP/proj"; mkdir -p "$PROJ"; G -C "$PROJ" init -q -b main
STATE_DIR="$TMP/state"
export STALE_WT_STATE_DIR="$STATE_DIR"
OUT=""; RC=0; ERR=""
fire(){ # fire <session id> [env assignments...]: one prompt in $PROJ
  local s="$1"; shift
  OUT="$(cd "$PROJ" && printf '{"session_id":"%s"}' "$s" \
    | env STALE_WT_CHECK="$STUB" "$@" bash "$SCRIPT" 2>"$TMP/err")"
  RC=$?; ERR="$(cat "$TMP/err")"
}
skey(){ printf '%s' "${1//[^A-Za-z0-9_.-]/_}"; }   # the session's record is named after its id (#2453)
# Wait for every run a session started to end, judged by the runner's own process, never a sleep.
settle(){ # settle <session id>
  local f="$STATE_DIR/claude-stale-worktrees-$(skey "$1").state" pid
  for pid in $(sed -n 's/^runner //p' "$f" 2>/dev/null); do
    # Each condition is written out, its values read when it is evaluated, never pasted into it: the
    # Slack drafts gate cannot read a condition built from a value (#2538).
    hang_wait '! kill -0 "$pid" 2>/dev/null' 0.05
    kill -0 "$pid" 2>/dev/null && bad "the run session $1 started (process $pid) finished within the hang ceiling, ${HANG_S}s"
  done
  return 0
}
reached(){ # reached <gate>: wait for the stub to reach it
  local _rc_gate="$1"
  hang_wait '[ -e "$_rc_gate.reached" ]' 0.05
}
last_record(){ cat "$STATE_DIR"/claude-stale-worktrees-repo-*.last 2>/dev/null; }

export STUB_SAYS="  removed agent-x [fix/1-x]: PR #1 merged and nothing in it was newer (its branch is kept)"

# --- the defect: the check ran inside the prompt, past the hook's timeout (claude-config#1247) ---
# With 46 worktrees the check took 3.9 to 4.8 seconds before removing anything (measured
# 2026-10-16), so Claude Code killed the hook at 5 and threw its output away, every session. The
# stub here does not finish until the test opens its gate, so a hook that waits for the check
# returns only after the stub has left its gate, which the stub marks. Captured through a pipe, so
# a run that kept the hook's stdout open would hold the capture too (L235).
#
# Judged by that order, never by the clock (claude-config#2429): it used to be run under the
# settings' own 5 second timeout, and the hook's own start (bash, python3, git) took 5.2 to 10.5 s
# in 11 of 24 runs under tools/load-window.sh with 48 process launching workers, so the suite failed
# inside a full suite run with nothing wrong. The ceiling here is the hang ceiling, which only a
# hang reaches. What the hook costs on every prompt is counted, not timed, by
# test-per-prompt-hook-cost.sh (L224).
run_hook_held(){ # run_hook_held <session id> <gate>: the hook's exit, and whether the check had left its gate
  python3 -c '
import os, subprocess, sys
try:
    r = subprocess.run(["bash", sys.argv[1]], input=("{\"session_id\":\"%s\"}" % sys.argv[3]).encode(),
                       capture_output=True, timeout=float(sys.argv[2]))
    print(r.returncode, "check-left" if os.path.exists(sys.argv[4] + ".left") else "check-held")
except subprocess.TimeoutExpired:
    print("timed out")
' "$SCRIPT" "$HANG_S" "$1" "$2"
}
HOOK_RC="$(cd "$PROJ" && STUB_GATE="$TMP/gate-slow" STUB_RC=1 STALE_WT_CHECK="$STUB" run_hook_held slow "$TMP/gate-slow")"
check_eq "the hook returns while the check is still held at its gate, never waiting for it" "0 check-held" "$HOOK_RC"
if reached "$TMP/gate-slow"; then ok; else bad "the check was started at all, rather than skipped to return quickly"; fi
# It runs in a session of its own, so nothing aimed at the session the prompt came from (the
# terminal closing, Ctrl+C, a kill of the hook's group) reaches a removal part way through (L617).
prompt_sid="$(python3 -c 'import os; print(os.getsid(0))')"
run_sids="$(cat "$STUB_SIDS")"
[ -n "$run_sids" ] && ok || bad "the run recorded the session it ran in, so the next check has something to compare"
if sid_among "$prompt_sid" "$run_sids"; then
  bad "the run is in a session of its own, not the prompt's (prompt $prompt_sid, run $run_sids)"
else ok; fi
# Session ids are compared whole (#1959). Under launchd the prompt's session is 1, and a run in
# session 51697 was taken for it because its id holds a 1, so the suite failed with nothing wrong.
if sid_among 1 "51697"; then
  bad "#1959 a prompt in session 1 is not taken for a run in session 51697"
else ok; fi
# And the comparison still catches the fault it exists for: the run left in the prompt's session.
if sid_among 51697 "$(printf '4\n51697')"; then ok; else
  bad "#1959 a run in the prompt's own session, 51697, is still caught"
fi
: >"$TMP/gate-slow"; settle slow
fire slow
check "and the answer it could not give in time is given on the next prompt" "removed agent-x" "$OUT"

# --- nothing to say -------------------------------------------------------
STUB_RC=0 fire s1
check_eq "a first prompt says nothing, since the run has only just started" "" "$OUT"
check_eq "and never blocks the prompt" 0 "$RC"
settle s1
STUB_RC=0 fire s1
check_eq "a run that found nothing says nothing on the next prompt either" "" "$OUT"
check "and its outcome is recorded for anybody looking" '"verdict": 0' "$(last_record)"

# --- could not tell is not the person's problem ---------------------------
# Exit 2 means gh could not be read or this is not a repository. Putting that in front of the
# person is an alert nobody can act on (L36, L112), so it is recorded instead, stderr included.
STUB_RC=2 STUB_ERR="check-stale-worktrees: could not read the merged pull requests" fire s2
settle s2
STUB_RC=2 fire s2
check_eq "a check that could not tell says nothing to the person" "" "$OUT"
check "but its verdict is recorded" '"verdict": 2' "$(last_record)"
check "and so is what it said on stderr" "could not read the merged pull requests" "$(last_record)"

# --- something to say -----------------------------------------------------
STUB_RC=1 fire s3
check_eq "a run with something to say is not waited for" "" "$OUT"
settle s3
STUB_RC=1 fire s3
check "what it removed is said on the next prompt" "removed agent-x" "$OUT"
check "saying where and when it ran, since it is said later than it happened" "Agent worktree cleanup in $PROJ" "$OUT"
check_eq "and even then it does not block the prompt" 0 "$RC"
# Dan's decision on 2026-10-14 (#1199): finished worktrees are removed, not just named.
check_eq "every run of the check is asked to remove, not only to report" "$(calls)" "$(grep -c -- '^ran --remove' "$STUB_CALLS")"
STUB_RC=1 fire s3
check_eq "the same answer is not said twice" "" "$OUT"

# --- once per session, not once per prompt --------------------------------
# The cost bound: the record is read BEFORE a run is started, so a session starts one run however
# many prompts it has. Asserted on the exact number of runs, because "it only spoke once" is true
# either way.
before="$(calls)"
STUB_RC=1 fire s3; STUB_RC=1 fire s3; settle s3
check_eq "a session that has started its run starts no other, at any price" "$before" "$(calls)"

# --- and again within a long session, every three hours (claude-config#1521) ---
# One coordinator session ran for three days, dispatched over 60 builders, and never started the
# sweep after its first prompt, so 63 merged worktrees piled up. A session now starts it again once
# three hours have passed since its last start, on the injected clock (L524), and not before.
T0="$(date +%s)"
STUB_RC=0 fire r1 STALE_WT_NOW="$T0"; settle r1
before="$(calls)"
STUB_RC=0 fire r1 STALE_WT_NOW="$((T0 + 179 * 60))"; settle r1
check_eq "#1521 a prompt under three hours after the session's run starts no other" "$before" "$(calls)"
STUB_RC=0 fire r1 STALE_WT_NOW="$((T0 + 181 * 60))"; settle r1
check_eq "#1521 the first prompt past three hours starts the sweep again" "$((before + 1))" "$(calls)"
STUB_RC=0 fire r1 STALE_WT_NOW="$((T0 + 182 * 60))"; settle r1
check_eq "#1521 and the three hours count from that run, not the first" "$((before + 1))" "$(calls)"
STUB_RC=0 fire r1 STALE_WT_NOW="$((T0 + 362 * 60))"; settle r1
check_eq "#1521 so the next starts three hours after it" "$((before + 2))" "$(calls)"
# A record the earlier nudge wrote holds no start time, so its age cannot be read: the next prompt
# starts a run and records one, rather than never running again in a session open across the change.
: >"$STATE_DIR/claude-stale-worktrees-$(skey r2).state"
before="$(calls)"
STUB_RC=0 fire r2 STALE_WT_NOW="$T0"; settle r2
check_eq "#1521 a session record with no start time starts a run" "$((before + 1))" "$(calls)"
STUB_RC=0 fire r2 STALE_WT_NOW="$((T0 + 60))"; settle r2
check_eq "#1521 and records one, so the prompt after it starts none" "$((before + 1))" "$(calls)"

# --- the next session hears what the last one never came back for ---------
STUB_RC=1 fire s4; settle s4
before="$(calls)"
STUB_RC=0 fire s5
check "a session's answer is said to the next session when it had no later prompt" "removed agent-x" "$OUT"
settle s5
check_eq "and that next session still starts its own run" "$((before + 1))" "$(calls)"
STUB_RC=0 fire s4
check_eq "an answer said once is not said again to the session that started it" "" "$OUT"

# --- two sessions at once run the check once -------------------------------
STUB_GATE="$TMP/gate-two" STUB_RC=0 fire s6
reached "$TMP/gate-two" || bad "the first run reached its gate"
before="$(calls)"
STUB_RC=0 fire s7; settle s7
check_eq "a second session starting while a run holds the lock does not run the check too" "$before" "$(calls)"
: >"$TMP/gate-two"; settle s6

# --- a run that never ends is said, not waited on in silence ---------------
# A run holding the lock for ever stops every later one, which is the failure #1247 was: nothing
# removed, for days, and nothing said why (L13, L98).
STUB_GATE="$TMP/gate-stuck" STUB_RC=0 fire s8
reached "$TMP/gate-stuck" || bad "the stuck run reached its gate"
STUB_RC=0 fire s9; settle s9; STUB_RC=0 fire s9
check_eq "a run that has held the lock a moment is not called stuck" "" "$OUT"
LATE="$(( $(date +%s) + 31 * 60 ))"
STUB_RC=0 fire s10 STALE_WT_NOW="$LATE"; settle s10
# A second session meeting the same stuck run says nothing more: one hang is one notice, however
# many sessions start while it lasts.
# Counted across every prompt, since the second session's own first prompt says what is waiting.
STUB_RC=0 fire s10b STALE_WT_NOW="$LATE"; SAID="$OUT"; settle s10b
STUB_RC=0 fire s10; SAID="$SAID"$'\n'"$OUT"
check "a run that has held the lock past its limit is said to be still running" "still running" "$SAID"
check "naming the process, so it can be looked at" "process " "$SAID"
check_eq "and said once, not once per session that met it" 1 "$(printf '%s\n' "$SAID" | grep -c 'still running' || true)"
: >"$TMP/gate-stuck"; settle s8

# --- a run that died part way is said -------------------------------------
# A record with a start and no finish, and the lock free, is a run that was stopped part way, which
# is exactly what a kill at the hook's timeout used to leave (L617).
for f in "$STATE_DIR"/claude-stale-worktrees-repo-*.last; do printf '{"started": 1700000000, "pid": 4242}\n' >"$f"; done
STUB_RC=0 fire s11; settle s11; STUB_RC=0 fire s11
check "a run before this one that never finished is said, although this one found nothing" "never recorded finishing" "$OUT"
check "naming the process it was" "4242" "$OUT"

# --- a check that broke is said --------------------------------------------
STUB_RC=3 STUB_ERR="line 9: syntax error" fire s12; settle s12; STUB_RC=0 fire s12
check "an exit the check never returns on purpose is said" "exit 3" "$OUT"
check "with what it said on stderr" "syntax error" "$OUT"

# --- no session id --------------------------------------------------------
# Said twice is a smaller failure than never said, so with nothing to key the record on it starts a
# run on every prompt, and says on stderr that it could not hold itself to once per session (L622).
nosession_settle(){ # wait until the check has run $1 times and the run holding the lock has ended
  local _ns_runs="$1"
  hang_wait '[ "$(calls)" -ge "$_ns_runs" ]' 0.05
  python3 -c '
import fcntl, glob, os, signal, sys
signal.alarm(30)
for p in glob.glob(os.path.join(sys.argv[1], "claude-stale-worktrees-repo-*.lock")):
    fd = os.open(p, os.O_RDWR)
    fcntl.flock(fd, fcntl.LOCK_EX)
    os.close(fd)
' "$STATE_DIR"
}
fire_bare(){ OUT="$(cd "$PROJ" && printf '{}' | STALE_WT_CHECK="$STUB" STUB_RC=1 bash "$SCRIPT" 2>"$TMP/err")"; ERR="$(cat "$TMP/err")"; }
before="$(calls)"
fire_bare
check "with no session it says on stderr that it could not hold itself to once per session" "once per session" "$ERR"
nosession_settle "$((before + 1))"
fire_bare
check "and goes on speaking rather than falling silent" "removed agent-x" "$OUT"
nosession_settle "$((before + 2))"
check_eq "starting a run on every prompt" "$((before + 2))" "$(calls)"

# --- what cannot start a run says nothing and blocks nothing ----------------
before="$(calls)"
OUT="$(cd "$PROJ" && printf '{"session_id":"s13"}' | STALE_WT_CHECK="$TMP/not-there.sh" bash "$SCRIPT" 2>/dev/null)"; RC=$?
check_eq "a check that is not installed says nothing" "" "$OUT"
check_eq "and exits 0 rather than stopping the turn" 0 "$RC"
mkdir -p "$TMP/notarepo"
OUT="$(cd "$TMP/notarepo" && printf '{"session_id":"s14"}' | STALE_WT_CHECK="$STUB" bash "$SCRIPT" 2>/dev/null)"; RC=$?
settle s14
check_eq "outside any repository it says nothing" "" "$OUT"
check_eq "and starts no run" "$before" "$(calls)"

# Without python3 there is no way to start a run in a session of its own, and running the check
# inline is the defect itself, so it starts nothing and says why: to the person, as a systemMessage
# with no context for the session (claude-config#1906). It used to say it on stderr only, which
# Claude Code discards on exit 0, so nobody heard it.
. "$DIR/lib/no-python-path.sh"
. "$DIR/lib/hook-notice.sh"
NOPY="$TMP/nopy"; npp_build_bin "$NOPY"
if npp_reaches_python3 "$NOPY"; then
  bad "the premise: the bare PATH reaches no python3"
else
  OUT="$(cd "$PROJ" && printf '{"session_id":"s15"}' | PATH="$NOPY" STALE_WT_CHECK="$STUB" STUB_RC=1 \
    "$NOPY/bash" "$SCRIPT" 2>"$TMP/err")"; RC=$?
  check_eq "with no python3 it tells the person why, as a systemMessage" "" "$(hook_notice_verdict "$OUT" 'python3 is not on PATH')"
  case "$OUT" in *hookSpecificOutput*) bad "and hands the session nothing (it did: $OUT)" ;; *) ok ;; esac
  check_eq "and exits 0" 0 "$RC"
  check "and says on stderr that python3 is why" "python3" "$(cat "$TMP/err")"
  check_eq "and never runs the check inside the prompt instead" "$before" "$(calls)"
fi

# --- end to end: the real check, with a GitHub that answers slowly ----------
# The exact shape #1247 measured: the merged pull request list is the slow part. A fixture repo
# with one landed worktree, and a gh that does not answer until its gate opens.
REPO="$TMP/repo"; mkdir -p "$REPO"; G -C "$REPO" init -q -b main
printf 'x\n' >"$REPO/f.txt"; G -C "$REPO" add f.txt; G -C "$REPO" commit -qm base
WT="$REPO/.claude/worktrees"; mkdir -p "$WT"
G -C "$REPO" worktree add -q -b fix/415-landed "$WT/agent-landed" >/dev/null 2>&1
find "$WT/agent-landed" -exec touch -t 202601010000 {} + 2>/dev/null
mkdir -p "$TMP/bin"
cat >"$TMP/bin/gh" <<'STUB'
#!/usr/bin/env bash
: >"$GH_GATE.reached"
t0=$SECONDS; while [ ! -e "$GH_GATE" ] && [ $((SECONDS - t0)) -lt "${FAKE_HANG_S:-300}" ]; do sleep 0.05; done
: >"$GH_GATE.left"
# The open pull requests (#2943): none, so the landed worktree is judged by its merged PR alone.
case " $* " in *" --state open "*) exit 0 ;; esac
cat "$GH_MERGED"
STUB
chmod +x "$TMP/bin/gh"
export GH_GATE="$TMP/gate-gh" GH_MERGED="$TMP/merged.tsv"
# The real check asks whether the Mac is asleep (#2943); never this Mac's own record.
export CLAUDE_SLEEP_RECORD="$TMP/no-sleep/current.json"
printf 'fix/415-landed\t%s\t415\n' "$(G -C "$WT/agent-landed" rev-parse HEAD)" >"$GH_MERGED"
E2E_STATE="$TMP/e2e-state"
# Judged by order, not the clock, as in the first section (claude-config#2429).
HOOK_RC="$(cd "$REPO" && STALE_WT_GH="$TMP/bin/gh" STALE_WT_STATE_DIR="$E2E_STATE" run_hook_held e2e "$GH_GATE")"
check_eq "with the real check and a slow GitHub, the hook returns while GitHub has not answered" "0 check-held" "$HOOK_RC"
reached "$GH_GATE" || bad "the real check reached GitHub"
check_eq "and the landed worktree is still there while GitHub has not answered" yes "$([ -d "$WT/agent-landed" ] && echo yes || echo no)"
: >"$GH_GATE"
STATE_DIR="$E2E_STATE" settle e2e
OUT="$(cd "$REPO" && printf '{"session_id":"e2e"}' | STALE_WT_STATE_DIR="$E2E_STATE" bash "$SCRIPT" 2>/dev/null)"
check "once it has answered, the removal is said on the next prompt" "removed agent-landed [fix/415-landed]: PR #415 merged" "$OUT"
check_eq "and the landed worktree is gone" no "$([ -d "$WT/agent-landed" ] && echo yes || echo no)"

# --- every prompt path fits inside the hook's timeout on a loaded Mac (claude-config#2453) ---
# The hook took 5.2 to 10.5 s in 11 of 24 runs under tools/load-window.sh (measured 2026-11-07),
# past its 5 s timeout, and Claude Code goes on without a hook it kills, so the reminder was lost.
# What a loaded Mac makes slow is STARTING A PROCESS: under a 48 spawner window a bash forking a
# subshell cost nothing measurable while each program it started cost 0.17 to 0.23 s, and python3
# 0.47 (measured 2026-11-07, load average 41 to 48). The run that took 10.5 s started 11 (bash and
# ten programs), so each start is charged the worst that implies, 0.96 s, injected here rather than
# waited for (L290, L524). The processes each prompt path starts are COUNTED through PATH shims
# (L224), and the charge for them is held against the timeout the settings give the hook (L188).
LAUNCH_CS=96   # hundredths of a second per process started: 10.5 s over 11, rounded up
LIMIT_CS=$(( ${TIMEOUT:-5} * 100 ))
CB="$TMP/count-bin"; mkdir -p "$CB"
for c in cat date mkdir touch git cut python3 shasum perl openssl md5 cksum mv cp rm ln sed grep \
         awk head tail tr wc sort uniq dirname basename readlink realpath stat ls find jq xargs tee; do
  real="$(command -v "$c" 2>/dev/null)" || continue
  printf '#!/bin/sh\nprintf "%%s\\n" %s >>"$SHIM_LOG"\nexec %s "$@"\n' "$c" "$real" >"$CB/$c"
  chmod +x "$CB/$c"
done
# The run the hook starts is detached and never waited for, so what it starts is not on the prompt
# path; its nohup stops here, so it neither runs nor lands in a count.
printf '#!/bin/sh\nexit 0\n' >"$CB/nohup"; chmod +x "$CB/nohup"
REAL_BASH="$(command -v bash)"
CPROJ="$TMP/count-proj"; mkdir -p "$CPROJ"; G -C "$CPROJ" init -q -b main
CSTATE="$TMP/count-state"
COUNT_LOG=""; STARTED=0
count_prompt(){ # count_prompt <session id> [dir]: sets STARTED, the processes one prompt starts, the bash running the hook included
  COUNT_LOG="$TMP/count.$1.$RANDOM"; : >"$COUNT_LOG"
  ( cd "${2:-$CPROJ}" && printf '{"session_id":"%s"}' "$1" | PATH="$CB:$PATH" SHIM_LOG="$COUNT_LOG" \
      STALE_WT_CHECK="$STUB" STALE_WT_STATE_DIR="$CSTATE" "$REAL_BASH" "$SCRIPT" >/dev/null 2>&1 )
  STARTED=$(( 1 + $(grep -c . "$COUNT_LOG") ))
}
held_to_timeout(){ # held_to_timeout <path>: STARTED, charged at the worst cost of each, against the timeout
  if [ $(( STARTED * LAUNCH_CS )) -lt "$LIMIT_CS" ]; then ok; else
    bad "#2453 $1: $STARTED processes started, $(( STARTED * LAUNCH_CS ))/100 s at the worst measured cost of each, is not inside the ${LIMIT_CS}/100 s timeout ($(tr '\n' ' ' <"$COUNT_LOG"))"
  fi
}
count_prompt k1
# git, never date, as the premise: a run due always asks git which repository this is, while date
# is started only by a bash without EPOCHSECONDS (macOS's 3.2 has none, a bash 5 has it).
case "$(cat "$COUNT_LOG")" in *git*) ok ;; *) bad "#2453 the premise: the shims see the programs the hook starts (it logged: $(tr '\n' ' ' <"$COUNT_LOG"))" ;; esac
held_to_timeout "a session's first prompt, which starts a run"
count_prompt k1
held_to_timeout "a later prompt, with no run due"
printf 'removed elsewhere\n' >"$CSTATE/claude-stale-worktrees-repo-0123456789ab.result.1700000000.1"
count_prompt k1
held_to_timeout "a later prompt while another repository's answer waits to be said"
count_prompt k2
held_to_timeout "a first prompt while another repository's answer waits"
case "$(cat "$COUNT_LOG")" in *git*) bad "#2453 the repository a directory is in is remembered, not asked of git on every prompt ($(tr '\n' ' ' <"$COUNT_LOG"))" ;; *) ok ;; esac
# The prompt that says an answer: the most valuable one, and it claims the answer by a rename.
CKEY="$(printf '%s' "$CPROJ" | shasum | cut -c1-12)"
printf 'removed here\n' >"$CSTATE/claude-stale-worktrees-repo-$CKEY.result.1700000000.2"
count_prompt k1
held_to_timeout "a prompt saying this repository's answer"
check_eq "#2453 and the answer is claimed" "" "$(cd "$CSTATE" && ls -- *"$CKEY".result.* 2>/dev/null)"
case "$(cd "$CSTATE" && ls -- *"$CKEY".shown.* 2>/dev/null)" in '') bad "#2453 and kept as said, a .shown file" ;; *) ok ;; esac
# The same in a directory no prompt has been in before, which must ask git and shasum first.
mkdir -p "$CPROJ/sub"
printf 'removed here again\n' >"$CSTATE/claude-stale-worktrees-repo-$CKEY.result.1700000000.3"
count_prompt k1 "$CPROJ/sub"
held_to_timeout "a first prompt in a new directory saying its repository's answer"

# A remembered repository that is no longer one is not believed: a prompt there starts no run.
GONE="$TMP/gone-repo"; mkdir -p "$GONE"; G -C "$GONE" init -q -b main
(cd "$GONE" && printf '{"session_id":"g1"}' | STALE_WT_CHECK="$STUB" bash "$SCRIPT" >/dev/null 2>&1); settle g1
before="$(calls)"
rm -rf "$GONE/.git"
(cd "$GONE" && printf '{"session_id":"g2"}' | STALE_WT_CHECK="$STUB" bash "$SCRIPT" >/dev/null 2>&1); settle g2
check_eq "#2453 a remembered repository whose .git is gone is asked again, and starts no run" "$before" "$(calls)"

# Said answers are kept, and a run deletes those over a day old, always keeping the newest.
PKEY="$(printf '%s' "$PROJ" | shasum | cut -c1-12)"
SHOWN="$STATE_DIR/claude-stale-worktrees-repo-$PKEY.shown"
# The answers this suite's earlier prompts said, and the one the no session section left waiting,
# which this section's first prompt would say, so these two are the only said answers.
rm -f "$SHOWN".* "$STATE_DIR/claude-stale-worktrees-repo-$PKEY".result.*
: >"$SHOWN.91"; : >"$SHOWN.92"
python3 -c 'import os, sys, time; os.utime(sys.argv[1], (time.time() - 3 * 86400,) * 2); os.utime(sys.argv[2], (time.time() - 2 * 86400,) * 2)' "$SHOWN.91" "$SHOWN.92"
STUB_RC=0 fire p1; settle p1
check_eq "#2453 a run deletes a said answer over a day old" no "$([ -e "$SHOWN.91" ] && echo yes || echo no)"
check_eq "#2453 but keeps the newest, however old" yes "$([ -e "$SHOWN.92" ] && echo yes || echo no)"
: >"$SHOWN.93"
STUB_RC=0 fire p2; settle p2
check_eq "#2453 and deletes it once a newer one is kept" no "$([ -e "$SHOWN.92" ] && echo yes || echo no)"
check_eq "#2453 keeping the newer" yes "$([ -e "$SHOWN.93" ] && echo yes || echo no)"
# The session id is read by bash's own pattern match now, with python3 only for what that cannot
# read, so each kind of payload is still keyed on the session it came from.
key_of(){ # key_of <payload>: the session record one prompt with it leaves behind
  local d="$TMP/key-state.$RANDOM"
  ( cd "$CPROJ" && printf '%s' "$1" | PATH="$CB:$PATH" SHIM_LOG=/dev/null STALE_WT_CHECK="$STUB" \
      STALE_WT_STATE_DIR="$d" "$REAL_BASH" "$SCRIPT" >/dev/null 2>&1 )
  ( cd "$d" 2>/dev/null && ls -- *.state 2>/dev/null )
}
check_eq "#2453 a session id is read wherever it sits in the payload" "claude-stale-worktrees-k3.state" \
  "$(key_of '{"prompt": "say \"session_id\": \"not-me\"", "session_id": "k3"}')"
check_eq "#2453 an id holding an escape is read by python3, decoded" "claude-stale-worktrees-k_4.state" \
  "$(key_of '{"session_id":"k\"4"}')"
check_eq "#2453 with no id, the transcript path keys the record" "claude-stale-worktrees-_t_k5.jsonl.state" \
  "$(key_of '{"transcript_path":"/t/k5.jsonl"}')"

echo
echo "passed: $pass, failed: $fail"
echo "SUITE-RESULT passed=$pass failed=$fail"
[ "$fail" -eq 0 ]
