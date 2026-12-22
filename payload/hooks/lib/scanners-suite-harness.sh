#!/usr/bin/env bash
_SCANNERS_HARNESS_LIB="${BASH_SOURCE[0]%/*}"; [ "$_SCANNERS_HARNESS_LIB" != "${BASH_SOURCE[0]}" ] || _SCANNERS_HARNESS_LIB=.
_SCANNERS_HARNESS_LIB="$(cd "${_SCANNERS_HARNESS_LIB:-/}" && pwd)"

pass=0; fail=0
check(){ if [[ "$2" == "ok" ]]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: $1 ($2)"; fi; }

TMPROOT="$(mktemp -d "${TMPDIR:-/tmp}/claude-config-scanner-gate.XXXXXXXX")" || TMPROOT=""
case "${TMPROOT%/}" in
  ''|/|"${HOME%/}"|"${TMPDIR:-/tmp}"|"${TMPDIR:-/tmp}"/)
    echo "$(basename "$0"): refusing to run: throwaway directory came back as '${TMPROOT}'." >&2
    exit 2 ;;
esac
trap 'rm -rf "$TMPROOT"' EXIT

# Every run of the gate in this suite keeps its record of passed scans in the throwaway, never in
# the real ~/.claude/state/scanners-passed, where a test's pass would be trusted by a later real
# push (claude-config#789, L2). Exported once, here, so no case can forget it; the guard at the end
# checks no fixture's record reached the real folder anyway.
export SCANNERS_STATE_DIR="$TMPROOT/scanners-state"

# The messages of the commits a push adds are checked against the work repository list, read live
# through gh (claude-config#2111), so every push in a fixture with a commit to judge reads it. CI
# cannot read the real list, and no case may depend on what it holds, so gh is a fake for the whole
# suite, exported once here: it answers only the list, from $WN_FAKE_LIST, whose names are invented
# and are not the acme/widget the fixtures' messages name. A case points WN_FAKE_LIST elsewhere to
# make the list unreadable.
mkdir -p "$TMPROOT/ghbin"
cat > "$TMPROOT/ghbin/gh" <<'SH'
#!/usr/bin/env bash
case "$*" in
  *contents/repos.json*)
    [ -f "${WN_FAKE_LIST:-}" ] || { echo "HTTP 404: Not Found" >&2; exit 1; }
    cat "$WN_FAKE_LIST"; exit 0 ;;
esac
echo "fake gh in lib/scanners-suite-harness.sh: unexpected call: $*" >&2
exit 1
SH
chmod +x "$TMPROOT/ghbin/gh"
printf '{"repos":[{"owner":"Globex-Corp","name":"halcyon"}]}\n' > "$TMPROOT/wn-list.json"
export WN_FAKE_LIST="$TMPROOT/wn-list.json"
export PATH="$TMPROOT/ghbin:$PATH"
# The work MacBook's project list the message check also reads (claude-config#2184), one invented
# project on it, since the hooks this suite copies elsewhere have no CLAUDE.md two folders above.
printf '## Projects\n\nOn Dans-MacBook-Pro:\n- `~/Apps/Quillfeather`\n' > "$TMPROOT/wn-projects.md"
# The scanner reads a list named here only under the test marker (claude-config#2231), which the
# runner exports; it is set here too, so this suite run on its own reads the same list.
export HOOK_TESTS_RUNNING=1 WORK_NAMES_PROJECT_LIST="$TMPROOT/wn-projects.md"

state_rel=".claude/state/scanners-passed"


# A repository shaped like this one: the marker the hook keys on, plus whatever scanners the test
# wants. Everything happens in a throwaway git repo, never against the real one (L2).
mkrepo(){            # $1 = name  -> prints the repo path
  local r="$TMPROOT/$1"
  mkdir -p "$r/payload/hooks" "$r/tests"
  git -C "$r" init -q
  git -C "$r" config user.email t@t; git -C "$r" config user.name t
  printf '#!/usr/bin/env bash\necho runner\n' > "$r/payload/hooks/run-all-tests.sh"
  chmod +x "$r/payload/hooks/run-all-tests.sh"
  printf '%s' "$r"
}

# A scanner suite: one that reads the repository's own tracked files, which is the property that
# makes it invisible to a gate reading the diff.
add_scanner(){       # $1 = repo  $2 = name  $3 = exit code
  cat > "$1/payload/hooks/test-$2.sh" <<EOF
#!/usr/bin/env bash
git ls-files '*.sh' >/dev/null
echo "scanner $2 ran"
exit $3
EOF
  chmod +x "$1/payload/hooks/test-$2.sh"
}

# A suite that reads only what it was given, so it is NOT a scanner and must not be run here.
add_plain(){         # $1 = repo  $2 = name
  printf '#!/usr/bin/env bash\necho "plain %s ran"\nexit 0\n' "$2" > "$1/payload/hooks/test-$2.sh"
  chmod +x "$1/payload/hooks/test-$2.sh"
}

commit_all(){ git -C "$1" add -A >/dev/null 2>&1; git -C "$1" commit -q -m "fixture" >/dev/null 2>&1; }

# The hook reads a Claude Code PreToolUse payload on stdin.
#
# The exit code comes back as this function's OWN status, never through a variable: every call
# below is inside a command substitution, which is a subshell, so a variable set in here never
# reaches the caller and every exit code read that way was the previous one (measured: three
# checks passed against a stale 0).
#
# EVERY CALL HAS A DEADLINE OF ITS OWN (claude-config#1889). The gate starts and stops processes
# of its own, and on 2026-10-29 one of them outlived its kill on Linux CI, so a gate call waited out
# the gate's whole 150 second budget instead of about one second. Nothing failed: each call was
# merely slow, the suite ran into its 1200 second wall clock, and the flake recheck then ate the
# rest of the 40 minute CI job, so the only thing anybody saw was a cancelled job naming no test
# (L240, L313). So the gate runs in a process group of its own (lib/bounded-run.sh) and is killed,
# with everything it started, at FIRE_DEADLINE seconds. That call then exits 124, which every
# check on its exit code names, and it is written to FIRE_DEADLINE_LOG, which a check at the end
# names by fixture and command, so a hang fails by name rather than eating the job.
#
# 60 seconds, a setting rather than a measurement: well clear of a call that takes about a second
# on a quiet machine, and well inside the gate's own budget of 150, so a call that waits out that
# budget is caught here first.
. "$_SCANNERS_HARNESS_LIB/bounded-run.sh" || {
  echo "FAIL: $(basename "$0"): lib/bounded-run.sh is missing, so the gate calls cannot be bounded. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
FIRE_DEADLINE="${SCANNERS_TEST_FIRE_DEADLINE:-60}"
# shellcheck source=lib/whole-number.sh
. "$_SCANNERS_HARNESS_LIB/whole-number.sh"
if _wn_got="$(whole_above_zero "$FIRE_DEADLINE")"; then FIRE_DEADLINE="$_wn_got"; else
  echo "$(basename "$0"): SCANNERS_TEST_FIRE_DEADLINE='$FIRE_DEADLINE' is not a whole number of seconds above zero. Refusing to run the gate calls unbounded." >&2
  exit 2
fi
FIRE_DEADLINE_LOG="$TMPROOT/fire-deadlines"
fire(){              # $1 = repo  $2 = the command  -> prints the hook's output, exits with its code
  local payload
  payload="$(printf '{"tool_name":"Bash","tool_input":{"command":"%s"},"cwd":"%s"}' "$2" "$1")"
  bounded_run "$FIRE_DEADLINE" bash "$H" <<< "$payload"
  printf '%s' "$BOUNDED_OUT"
  if [ "$BOUNDED_RC" -eq 124 ]; then
    printf '%s: %s\n' "$(basename "$1")" "$2" >> "$FIRE_DEADLINE_LOG"
    printf '\nFIRE-DEADLINE: the gate did not return within %s seconds, so it and everything it started were killed\n' "$FIRE_DEADLINE"
  fi
  return "$BOUNDED_RC"
}

# The work names the commit message check reads (claude-config#1995), and the gate call that hands
# them over. Defined here, beside fire, because the parts that read the checkout use them too (their
# pretend push is handed WN_READER, claude-config#3312): the organisation is an invented one, handed
# to the scanner by hash, and the registry reader is a stub, so what this Mac's own registry holds
# cannot decide a case.
WN_HASH="$(printf '%s' "acme-hq" | shasum -a 256 | cut -d' ' -f1)"
WN_READER="$TMPROOT/wn-registry-missing.js"
printf 'console.log(JSON.stringify({state: "missing", file: "/nowhere/repos.local.json"}))\n' > "$WN_READER"
wn_fire(){           # $1 = repo  $2 = command  [$3 = registry reader] -> output, the gate's exit code
  ( export HOOK_TESTS_RUNNING=1 WORK_NAMES_EXTRA_HASHES="$WN_HASH" WORK_NAMES_REGISTRY_READER="${3:-$WN_READER}"; fire "$1" "$2" )
}
. "$_SCANNERS_HARNESS_LIB/hook-notice.sh"
fire_stdout(){       # $1 = repo  $2 = the command  [$3 = env assignment]  -> sets FS_OUT and FS_RC
  local payload
  payload="$(printf '{"tool_name":"Bash","tool_input":{"command":"%s"},"cwd":"%s"}' "$2" "$1")"
  bounded_run "$FIRE_DEADLINE" env -- ${3:+"$3"} bash -c 'bash "$0" 2>/dev/null' "$H" <<< "$payload"
  FS_OUT="$BOUNDED_OUT"; FS_RC="$BOUNDED_RC"
}
add_locked_scanner(){   # $1 = repo  $2 = name  $3 = refusals before it runs  $4 = exit code once it runs
  cat > "$1/payload/hooks/test-$2.sh" <<EOF
#!/usr/bin/env bash
git ls-files '*.sh' >/dev/null
n="\$(cat "$TMPROOT/$2.tries" 2>/dev/null || echo 0)"; n=\$((n + 1)); echo "\$n" > "$TMPROOT/$2.tries"
if [ "\$n" -le $3 ]; then
  echo "test suite: another run is already going: a suite run, process 4242 on here, started 30s ago. Refusing rather than queueing behind it." >&2
  exit 5
fi
echo "scanner $2 ran"
[ $4 -eq 0 ] || echo "FAIL: scanner $2 found something"
exit $4
EOF
  chmod +x "$1/payload/hooks/test-$2.sh"
}
budget_ready(){   # $1 = repo -> the file its held scanner writes once holding
  printf '%s' "$TMPROOT/$(basename "$1").budget-ready"
}
add_held_scanner(){   # $1 = repo  $2 = name  $3 = the hold file  $4 = exit code once released  [$5 = siblings it waits for, by name]
  # The record of runs and the process id are kept by name, so a name given twice adds one case's
  # runs to another's count.
  grep -q -x -F -e "$2" "$TMPROOT/held-names" 2>/dev/null \
    && check "every held scanner in this suite has a name of its own" "$2 is already another case's held scanner, whose record of runs and process id this one would add to"
  printf '%s\n' "$2" >> "$TMPROOT/held-names"
  cat > "$1/payload/hooks/test-$2.sh" <<EOF
#!/usr/bin/env bash
[ -z "\${HELD_STARTS_LATE:-}" ] || sleep "\$HELD_STARTS_LATE"
git ls-files '*.sh' >/dev/null
echo ran >> "$TMPROOT/$2.runs"
echo "scanner $2 started"
echo \$\$ > "$TMPROOT/$2.pid"
runs="\${SCANNERS_STATE_DIR:-}/runs/\$(printf '%s' "\$(pwd -P)" | shasum -a 256 | awk '{print \$1}')"
sibling_done(){ local o; for o in "\$runs"/*/out; do grep -q -x "scanner \$1 ran" "\$o" 2>/dev/null && [ -f "\${o%/out}/rc" ] && return 0; done; return 1; }
for sib in ${5:-}; do
  n=0
  until sibling_done "\$sib" || [ "\$n" -ge 600 ]; do sleep 0.1; n=\$((n+1)); done
done
: > "$(budget_ready "$1")"
n=0
while [ -e "$3" ] && [ "\$n" -lt 600 ]; do sleep 0.1; n=\$((n+1)); done
rm -f "$(budget_ready "$1")"
echo "scanner $2 finished"
exit ${4:-0}
EOF
  chmod +x "$1/payload/hooks/test-$2.sh"
}
# The runs a held scanner has made, counted from its own record.
held_runs(){ grep -c . "$TMPROOT/$1.runs" 2>/dev/null || true; }
# Waits until the held scanner's recorded process has gone, with the shared ceiling only a hang
# reaches (lib/hang-wait.sh), never a short one a loaded Mac would. 0 when it has gone.
. "$_SCANNERS_HARNESS_LIB/hang-wait.sh" || {
  echo "FAIL: $(basename "$0"): lib/hang-wait.sh is missing, so the waits on a released scanner cannot be bounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
held_gone(){   # $1 = name
  local p
  p="$(cat "$TMPROOT/$1.pid" 2>/dev/null)"
  [ -n "$p" ] || return 1
  hang_wait '! kill -0 "$p" 2>/dev/null'
}
# Every held scanner this suite started, ended whatever state a failed case left it in, so none
# outlives the suite (L235). Called at the end and from the exit trap.
HELD_PIDS="$TMPROOT/held-pids"
note_held(){ cat "$TMPROOT/$1.pid" >> "$HELD_PIDS" 2>/dev/null; }
reap_held(){
  local p
  [ -f "$HELD_PIDS" ] || return 0
  for p in $(cat "$HELD_PIDS" 2>/dev/null); do kill -9 "$p" 2>/dev/null; done
  return 0
}
trap 'reap_held; rm -rf "$TMPROOT"' EXIT
BUDGETSTATE="$TMPROOT/budget-state"
budgetfire(){ SCANNERS_STATE_DIR="$BUDGETSTATE" SCANNERS_BUDGET_SECONDS=20 SCANNERS_BUDGET_ENDS_WHEN="$(budget_ready "$1")" SCANNERS_BUDGET_ENDS_NOT_BEFORE=2 fire "$@"; }
# --- WHAT A GATE KILLED AT ITS CALL DEADLINE LEFT BEHIND, printed (claude-config#3333, L177). On
#     2026-11-21 the case further down for a run without a key ended at its 50 second call deadline
#     on GitHub's runner with nothing printed, and passed when run again, so nothing said where the
#     gate had been for the 27 seconds past its stop. A gate that ends by itself removes its own
#     folder; one killed from outside leaves it, holding what its supervising process was doing,
#     what its run was doing, and the run's output and errors so far. gate_left prints that folder,
#     for a call given a temporary folder of its own, so the next such failure names the step.
gate_left(){   # $1 = the TMPDIR the call was given -> what the gate's leftover folder holds, on one line
  local d f any=""
  for d in "$1"/scanners-gate.*; do
    [ -d "$d" ] || continue
    any=1
    for f in supervisor phase age out err; do
      if [ -f "$d/$f" ]; then printf ' [%s: %s]' "$f" "$(head -c 1500 "$d/$f" | tr '\n' '|')"
      else printf ' [%s: no such file]' "$f"; fi
    done
  done
  [ -n "$any" ] || printf ' [the gate left no folder, so it ended by itself and removed it]'
}
# How the gate names a repository in its state folder: its origin, or its path when it has none. The
# fixtures below that are given an origin are given their own path as one, so this names them too.
fx_key(){ printf '%s' "$(cd "$1" && pwd -P)" | shasum -a 256 | awk '{print $1}'; }
add_counting_scanner(){  # $1 = repo  $2 = name  $3 = the file each run appends a line to
  cat > "$1/payload/hooks/test-$2.sh" <<EOF
#!/usr/bin/env bash
git ls-files '*.sh' >/dev/null
echo ran >> "$3"
exit 0
EOF
  chmod +x "$1/payload/hooks/test-$2.sh"
}
counted(){ grep -c . "$1" 2>/dev/null || true; }

scanners_harness_result(){
REAL_STATE="$HOME/$state_rel"
_leaked=""
for _fx in "$TMPROOT"/*/; do
  [ -e "$_fx/.git" ] || continue
  _fx_key="$(fx_key "$_fx")"
  # The folder a record is kept in since #1910, and the single file it was before, both looked for.
  [ -e "$REAL_STATE/$_fx_key.txt" ] && { _leaked="$_leaked $(basename "$_fx")"; rm -f "$REAL_STATE/$_fx_key.txt"; }
  [ -d "$REAL_STATE/$_fx_key" ] && { _leaked="$_leaked $(basename "$_fx")"; rm -rf "${REAL_STATE:?}/${_fx_key:?}"; }
done
[ -z "$_leaked" ] && check "no fixture wrote a pass record into the real state folder" ok \
  || check "no fixture wrote a pass record into the real state folder" "these did, and were removed:$_leaked"

# --- no gate call ran into its call deadline (claude-config#1889). Each one that did has already
#     failed its own exit code check; this names them together, by fixture and command, so a gate
#     that has started to hang is one line to read rather than a scatter of exit=124.
[ ! -s "$FIRE_DEADLINE_LOG" ] && check "no gate call ran past its ${FIRE_DEADLINE} second call deadline" ok \
  || check "no gate call ran past its ${FIRE_DEADLINE} second call deadline" "these were stopped there: $(tr '\n' ';' < "$FIRE_DEADLINE_LOG")"

reap_held
echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
}
