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
. "$DIR/lib/scanners-suite-harness.sh" || {
  echo "FAIL: $(basename "$0"): lib/scanners-suite-harness.sh is missing, so there are no fixtures or gate calls to run the cases with. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}

unset HOOK_TIME_OFF _SC_SUPERVISED PS_READING; export HOOK_TIME_TESTED=1
INSTALLED="$TMPROOT/installed"
mkdir -p "$INSTALLED/hooks"
if ! cp -RL "$DIR/lib" "$INSTALLED/hooks/lib" || ! cp "$DIR/scanners-before-push.sh" "$INSTALLED/hooks/" \
  || [ ! -f "$INSTALLED/hooks/lib/hook-time.sh" ] || [ ! -f "$INSTALLED/hooks/lib/hook-time.pl" ] \
  || [ ! -f "$INSTALLED/hooks/lib/gate-budget.sh" ] || [ ! -f "$INSTALLED/hooks/lib/own-group.sh" ]; then
  echo "FAIL: $(basename "$0"): the hooks could not be copied beside a settings.json, so no run here would be timed. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
fi
printf '%s\n' '{"hooks": {"PreToolUse": []}}' > "$INSTALLED/settings.json"
RECORD="$INSTALLED/state/hook-times.tsv"

cat > "$INSTALLED/hooks/budgeted-gate.sh" <<'GATE'
#!/usr/bin/env bash
. "${BASH_SOURCE[0]%/*}/lib/hook-time.sh" 2>/dev/null || true
set -uo pipefail
GB_NAME=budgeted-gate.sh; GB_LIMIT=60; GB_STOP="${D_STOP:-45}"; GB_BUDGET=40
. "${BASH_SOURCE[0]%/*}/lib/gate-budget.sh" || exit 9
gb_test_settings BUDGETED
run() {
  case "$D_MODE" in
    pass) echo "said on out"; echo "said on err" >&2; exit 0 ;;
    refuse) echo "Refusing: the run's own refusal" >&2; exit 2 ;;
    held) gb_phase "holding a step"; echo "held" >&2; sleep 90; exit 0 ;;
  esac
  exit 7
}
at_stop() { gb_run_printed; echo "AT STOP: $GB_SAID" >&2; }
gb_supervise run at_stop
GATE

cat > "$INSTALLED/hooks/later-gate.sh" <<'GATE'
#!/usr/bin/env bash
. "${BASH_SOURCE[0]%/*}/lib/hook-time.sh" 2>/dev/null || true
exit 0
GATE

recorded() { local n; n="$(grep -c "	$1	" "$RECORD" 2>/dev/null)"; printf '%s' "${n:-0}"; }
plain() { sed -e "s#$TMPROOT#TMP#g" -e 's/[0-9][0-9]*/N/g' -e 's/^When it stopped it was .*/When it stopped it was STEP/' <<< "$1"; }

compare() {
  local label="$1" gate="$2" want_rc="$3" want_words="$4" before later on on_rc off off_rc
  shift 4
  before="$(recorded "$gate")"
  on="$(HOOK_TIME_OFF='' "$@")"; on_rc=$?
  hang_wait '[ "$(recorded "$gate")" -gt "$before" ]'
  [ "$(recorded "$gate")" -eq $((before + 1)) ] \
    && check "#5688 $label: with the recorder on, the run is timed once" ok \
    || check "#5688 $label: with the recorder on, the run is timed once" "$before lines before, $(recorded "$gate") after"
  before="$(recorded "$gate")"
  off="$(HOOK_TIME_OFF=1 "$@")"; off_rc=$?
  later="$(recorded later-gate.sh)"
  bash "$INSTALLED/hooks/later-gate.sh" < /dev/null
  hang_wait '[ "$(recorded later-gate.sh)" -gt "$later" ]'
  [ "$(recorded later-gate.sh)" -eq $((later + 1)) ] \
    && check "#5688 $label: a run started after the unrecorded one is timed, so its line would be there" ok \
    || check "#5688 $label: a run started after the unrecorded one is timed, so its line would be there" "$later lines before, $(recorded later-gate.sh) after"
  [ "$(recorded "$gate")" -eq "$before" ] \
    && check "#5688 $label: with the recorder off, the run is not timed" ok \
    || check "#5688 $label: with the recorder off, the run is not timed" "$before lines before, $(recorded "$gate") after"
  [ "$on_rc" -eq "$want_rc" ] && [ "$off_rc" -eq "$want_rc" ] \
    && check "#5688 $label: the gate returns, with exit $want_rc, recorder on and off" ok \
    || check "#5688 $label: the gate returns, with exit $want_rc, recorder on and off" "on=$on_rc off=$off_rc on said: $on"
  [ "$(plain "$on")" = "$(plain "$off")" ] \
    && check "#5688 $label: the gate says the same, recorder on and off" ok \
    || check "#5688 $label: the gate says the same, recorder on and off" "on=[$on] off=[$off]"
  grep -q -F -e "$want_words" <<< "$on" \
    && check "#5688 $label: the gate took the route this case is about" ok \
    || check "#5688 $label: the gate took the route this case is about" "no '$want_words' in: $on"
}

CALL_KILL="$(wall_deadline "${SCANNERS_TEST_FIRE_DEADLINE:-60}")"
budgeted() {
  local rc
  D_MODE="$1" D_STOP="$2" bounded_run "$CALL_KILL" bash "$INSTALLED/hooks/budgeted-gate.sh" < /dev/null
  rc="$BOUNDED_RC"
  printf '%s' "$BOUNDED_OUT"
  return "$rc"
}

compare "lib/gate-budget.sh, a run that passes" budgeted-gate.sh 0 "said on out" budgeted pass 45
compare "lib/gate-budget.sh, a run that refuses" budgeted-gate.sh 2 "the run's own refusal" budgeted refuse 45
compare "lib/gate-budget.sh, a run stopped at its stop" budgeted-gate.sh 2 "AT STOP: budgeted-gate.sh stopped itself" budgeted held 3

H="$INSTALLED/hooks/scanners-before-push.sh"
pushed() { SCANNERS_STATE_DIR="$(mktemp -d "$TMPROOT/state.XXXXXX")" fire "$1" "git push"; }
R_FINDS="$(mkrepo recorderfinds)"; add_scanner "$R_FINDS" alpha 1; commit_all "$R_FINDS"
compare "scanners-before-push.sh, a scanner that finds something" scanners-before-push.sh 2 "scanner alpha ran" pushed "$R_FINDS"

SLOWBIN="$TMPROOT/slowbin"; mkdir -p "$SLOWBIN"
printf '#!/usr/bin/env bash\nexec sleep 90\n' > "$SLOWBIN/shasum"
chmod +x "$SLOWBIN/shasum"
stopped_push() {
  PATH="$SLOWBIN:$PATH" SCANNERS_STATE_DIR="$(mktemp -d "$TMPROOT/state.XXXXXX")" SCANNERS_BUDGET_SECONDS=2 \
    SCANNERS_STOP_GRACE_SECONDS=2 fire "$1" "git push"
}
R_STOPS="$(mkrepo recorderstops)"; add_scanner "$R_STOPS" alpha 0; commit_all "$R_STOPS"
compare "scanners-before-push.sh, stopped at its hard stop" scanners-before-push.sh 2 "stopped itself" stopped_push "$R_STOPS"

sed 's/ & )$/ )/' "$DIR/lib/hook-time.sh" > "$INSTALLED/hooks/lib/hook-time.sh"
if cmp -s "$DIR/lib/hook-time.sh" "$INSTALLED/hooks/lib/hook-time.sh"; then
  check "#5688 a recorder the gate waits for is seen as a hang by this suite" "the recorder's line was not changed, so nothing was tried"
else
  CALL_KILL=8 budgeted pass 45 > /dev/null; held_rc=$?
  [ "$held_rc" -eq 124 ] \
    && check "#5688 a recorder the gate waits for is seen as a hang by this suite" ok \
    || check "#5688 a recorder the gate waits for is seen as a hang by this suite" "exit=$held_rc"
fi

scanners_harness_result
