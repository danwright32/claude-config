#!/usr/bin/env bash
#
# skill-python-tests-harness.sh: what every piece of the real skills' Python tests runs through
# (claude-config#5435). Each piece is a suite, test-skill-python-tests-<piece>.sh, and the files it
# runs are the ones lib/skill-python-tests-pieces.tsv deals to it by their measured cost. That list,
# and the rule that every test file on disk is in exactly one piece, are checked by
# test-skill-python-tests.sh, which also proves the runner and this harness can fail.
#
# Sourced, never run, after the suite has armed its own deadline (lib/suite-deadline.sh) and set:
#   DIR                   the hooks folder
#   SKILL_PY_RUNNER       the runner, lib/skill-python-tests.py
#   SKILL_PY_PIECES_FILE  the list, lib/skill-python-tests-pieces.tsv
#   SKILL_PY_SKILLS       left unset: the repository's payload/skills, found from DIR. Only
#                         test-skill-python-tests.sh sets it, to run fixture pieces.
# Then `skill_py_run_piece <piece>` runs the piece and prints its FILE lines, the totals and the
# SUITE-RESULT line, returning 1 on any failure.

if [ -z "${SKILL_PY_RUNNER:-}" ] || [ -z "${SKILL_PY_PIECES_FILE:-}" ]; then
  echo "FAIL: $(basename "$0"): SKILL_PY_RUNNER and SKILL_PY_PIECES_FILE must be set before lib/skill-python-tests-harness.sh is sourced."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
fi
SKILL_PY_PIECES_PY="$DIR/lib/skill-python-tests-pieces.py"
# The repository's skills, never an installed ~/.claude/skills: that folder also holds skills no send
# carries, whose tests these suites have no say over (L36). An installed copy says so in the shape
# the runner reads as NOT RUN, and the runner re-runs it from the checkout (claude-config#155, #237).
if [ -z "${SKILL_PY_SKILLS:-}" ]; then
  _skill_py_root="$(bash "$DIR/lib/checkout-root.sh" "$DIR/.." 2>/dev/null || true)"
  SKILL_PY_SKILLS="$_skill_py_root/payload/skills"
  if [ -z "$_skill_py_root" ] || [ ! -d "$SKILL_PY_SKILLS" ]; then
    printf 'SUITE-NOT-RUN %s\n' "runs the repository's payload/skills tests, and $DIR is not in a claude-config checkout"
    exit 2
  fi
fi
if ! command -v python3 >/dev/null 2>&1; then
  echo "FAIL: python3 is not on PATH, so no skill's Python tests could be run. Refusing to report them as passing."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
fi
# Written the way the runner prints a file's path (absolute, no `..`), which the piece's own list is
# compared against.
SKILL_PY_SKILLS="$(cd "$SKILL_PY_SKILLS" 2>/dev/null && pwd)" || SKILL_PY_SKILLS=""
if [ -z "$SKILL_PY_SKILLS" ]; then
  echo "FAIL: $(basename "$0"): the skills folder these tests run from could not be entered."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
fi

skill_py_run_piece() { # <piece>
  local piece="$1" listed out rc rel real rp rf ru="" stopped="" pass=0 fail=0 want got
  local -a files=()
  _skill_py_bad() { fail=$((fail + 1)); echo "FAIL: $1"; [ -n "${2:-}" ] && printf '%s\n' "$2" | sed 's/^/    /' | awk 'NR <= 30'; return 0; }
  if listed="$(python3 "$SKILL_PY_PIECES_PY" files "$SKILL_PY_PIECES_FILE" "$piece" 2>&1)"; then
    while IFS= read -r rel; do
      [ -n "$rel" ] && files+=("$SKILL_PY_SKILLS/$rel")
    done <<< "$listed"
  else
    _skill_py_bad "piece $piece could not be read from $SKILL_PY_PIECES_FILE" "$listed"
  fi
  if [ "${#files[@]}" -gt 0 ]; then
    out="$(python3 "$SKILL_PY_RUNNER" "${files[@]}" 2>&1)"; rc=$?
    printf '%s\n' "$out" | grep '^FILE '
    want="$(printf '%s\n' "${files[@]}" | LC_ALL=C sort)"
    got="$(printf '%s\n' "$out" | sed -n 's/ unmeasured=1$//; s/^FILE \(.*\) passed=[0-9]* failed=[0-9]*$/\1/p' | LC_ALL=C sort)"
    if [ "$want" != "$got" ]; then
      _skill_py_bad "piece $piece names ${#files[@]} test file(s), and the runner did not report exactly those (rc=$rc). Not reported: $(comm -23 <(printf '%s\n' "$want") <(printf '%s\n' "$got") | tr '\n' ' ')" "$out"
    else
      pass=$((pass + 1))
    fi
    ru="$(printf '%s\n' "$out" | sed -n 's/^PY-TESTS-RESULT .* unmeasured=\([1-9][0-9]*\)$/\1/p' | tail -n 1)"
    stopped="$(printf '%s\n' "$out" | sed -n 's/^STOPPED, UNMEASURED: //p')"
    real="$(printf '%s\n' "$out" | sed -n 's/ unmeasured=[1-9][0-9]*$//; s/^PY-TESTS-RESULT passed=\([0-9]*\) failed=\([0-9]*\)$/\1 \2/p' | tail -n 1)"
    if [ -z "$real" ]; then
      _skill_py_bad "the run of piece $piece printed no result line (rc=$rc)" "$out"
    else
      rp="${real% *}"; rf="${real#* }"
      pass=$((pass + rp))
      fail=$((fail + rf))
      [ -z "$stopped" ] || printf '%s\n' "$stopped" | sed 's/^/STOPPED, UNMEASURED: /'
      [ "$rf" -eq 0 ] || printf '%s\n' "$out" | tail -n 80
      if [ "${ru:-0}" -ne "$(printf '%s' "$stopped" | grep -c '' || true)" ]; then
        _skill_py_bad "the run of piece $piece counted ${ru:-0} unmeasured file(s) and did not name exactly those (rc=$rc)" "$out"
      elif [ "$rc" -ne 0 ] && [ "$rf" -eq 0 ] && [ -z "$ru" ]; then
        _skill_py_bad "the run of piece $piece exited $rc with no failure counted" "$out"
      fi
    fi
  fi
  echo
  if [ -n "$stopped" ] && [ "$fail" -eq 0 ]; then
    echo "passed: $pass, failed: 0, stopped and unmeasured: $ru"
    stopped="${stopped%%$'\n'*}"
    printf 'SUITE-DEADLINE-UNMEASURED held %s skill test file(s) stopped at their limit, the first: %s\n' "$ru" "${stopped%.}"
    return 1
  fi
  echo "passed: $pass, failed: $fail"
  printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
  [ "$fail" -eq 0 ]
}
