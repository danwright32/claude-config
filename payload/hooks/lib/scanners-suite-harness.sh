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

export SCANNERS_STATE_DIR="$TMPROOT/scanners-state"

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
printf '## Projects\n\nOn Dans-MacBook-Pro:\n- `~/Apps/Quillfeather`\n' > "$TMPROOT/wn-projects.md"
export HOOK_TESTS_RUNNING=1 WORK_NAMES_PROJECT_LIST="$TMPROOT/wn-projects.md"

state_rel=".claude/state/scanners-passed"


mkrepo(){
  local r="$TMPROOT/$1"
  mkdir -p "$r/payload/hooks" "$r/tests"
  git -C "$r" init -q
  git -C "$r" config user.email t@t; git -C "$r" config user.name t
  printf '#!/usr/bin/env bash\necho runner\n' > "$r/payload/hooks/run-all-tests.sh"
  chmod +x "$r/payload/hooks/run-all-tests.sh"
  printf '%s' "$r"
}

add_scanner(){
  cat > "$1/payload/hooks/test-$2.sh" <<EOF
#!/usr/bin/env bash
git ls-files '*.sh' >/dev/null
echo "scanner $2 ran"
exit $3
EOF
  chmod +x "$1/payload/hooks/test-$2.sh"
}

add_plain(){
  printf '#!/usr/bin/env bash\necho "plain %s ran"\nexit 0\n' "$2" > "$1/payload/hooks/test-$2.sh"
  chmod +x "$1/payload/hooks/test-$2.sh"
}

commit_all(){ git -C "$1" add -A >/dev/null 2>&1; git -C "$1" commit -q -m "fixture" >/dev/null 2>&1; }

. "$_SCANNERS_HARNESS_LIB/bounded-run.sh" || {
  echo "FAIL: $(basename "$0"): lib/bounded-run.sh is missing, so the gate calls cannot be bounded. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
FIRE_DEADLINE="${SCANNERS_TEST_FIRE_DEADLINE:-60}"
# shellcheck source=lib/whole-number.sh
. "$_SCANNERS_HARNESS_LIB/whole-number.sh" || {
  echo "FAIL: $(basename "$0"): lib/whole-number.sh is missing, so the gate's deadline cannot be read."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
if _wn_got="$(whole_above_zero "$FIRE_DEADLINE")"; then FIRE_DEADLINE="$_wn_got"; else
  echo "$(basename "$0"): SCANNERS_TEST_FIRE_DEADLINE='$FIRE_DEADLINE' is not a whole number of seconds above zero. Refusing to run the gate calls unbounded." >&2
  exit 2
fi
. "$_SCANNERS_HARNESS_LIB/wall-yardstick.sh" || {
  echo "FAIL: $(basename "$0"): lib/wall-yardstick.sh is missing, so the gate's deadline cannot be scaled to this run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
FIRE_DEADLINE="$(wall_deadline "$FIRE_DEADLINE")"
FIRE_DEADLINE_LOG="$TMPROOT/fire-deadlines"
fire(){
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

WN_HASH="$(printf '%s' "acme-hq" | shasum -a 256 | cut -d' ' -f1)"
WN_READER="$TMPROOT/wn-registry-missing.js"
printf 'console.log(JSON.stringify({state: "missing", file: "/nowhere/repos.local.json"}))\n' > "$WN_READER"
wn_fire(){
  ( export HOOK_TESTS_RUNNING=1 WORK_NAMES_EXTRA_HASHES="$WN_HASH" WORK_NAMES_REGISTRY_READER="${3:-$WN_READER}"; fire "$1" "$2" )
}
. "$_SCANNERS_HARNESS_LIB/hook-notice.sh" || {
  echo "FAIL: $(basename "$0"): lib/hook-notice.sh is missing, so the gate's notices cannot be judged."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
fire_stdout(){
  local payload
  payload="$(printf '{"tool_name":"Bash","tool_input":{"command":"%s"},"cwd":"%s"}' "$2" "$1")"
  bounded_run "$FIRE_DEADLINE" env -- ${3:+"$3"} bash -c 'bash "$0" 2>/dev/null' "$H" <<< "$payload"
  FS_OUT="$BOUNDED_OUT"; FS_RC="$BOUNDED_RC"
}
add_locked_scanner(){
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
budget_ready(){
  printf '%s' "$TMPROOT/$(basename "$1").budget-ready"
}
add_held_scanner(){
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
held_runs(){ grep -c . "$TMPROOT/$1.runs" 2>/dev/null || true; }
. "$_SCANNERS_HARNESS_LIB/hang-wait.sh" || {
  echo "FAIL: $(basename "$0"): lib/hang-wait.sh is missing, so the waits on a released scanner cannot be bounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
held_gone(){
  local p
  p="$(cat "$TMPROOT/$1.pid" 2>/dev/null)"
  [ -n "$p" ] || return 1
  hang_wait '! kill -0 "$p" 2>/dev/null'
}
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
gate_left(){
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
fx_key(){ printf '%s' "$(cd "$1" && pwd -P)" | shasum -a 256 | awk '{print $1}'; }
add_counting_scanner(){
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
  [ -e "$REAL_STATE/$_fx_key.txt" ] && { _leaked="$_leaked $(basename "$_fx")"; rm -f "$REAL_STATE/$_fx_key.txt"; }
  [ -d "$REAL_STATE/$_fx_key" ] && { _leaked="$_leaked $(basename "$_fx")"; rm -rf "${REAL_STATE:?}/${_fx_key:?}"; }
done
[ -z "$_leaked" ] && check "no fixture wrote a pass record into the real state folder" ok \
  || check "no fixture wrote a pass record into the real state folder" "these did, and were removed:$_leaked"

[ ! -s "$FIRE_DEADLINE_LOG" ] && check "no gate call ran past its ${FIRE_DEADLINE} second call deadline" ok \
  || check "no gate call ran past its ${FIRE_DEADLINE} second call deadline" "these were stopped there: $(tr '\n' ';' < "$FIRE_DEADLINE_LOG")"

reap_held
echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
}
