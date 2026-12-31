#!/usr/bin/env bash
set -uo pipefail
_p2_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
_p2_part="${BASH_SOURCE[0]##*/}"; _p2_part="${_p2_part#test-claude-sync-part}"; _p2_part="${_p2_part%.sh}"
case "$_p2_part" in
  [2-9]|[1-9][0-9]) ;;
  *) echo "FAIL: $(basename "$0"): its name does not end in -part<n>.sh with n of 2 or more, so which part of the suite it runs is not decided. Refusing to run a set nobody chose."
     printf 'SUITE-RESULT passed=0 failed=1\n'
     exit 1 ;;
esac

. "$_p2_dir/../payload/hooks/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
_p2_scale="$(suite_deadline_scale)" || exit $?
suite_deadline_arm 0 || exit $?
[ "$_p2_scale" -eq 1 ] || export SUITE_WALL_SCALE="$_p2_scale"
suite_deadline_record_goes_to "$_p2_dir/test-claude-sync.sh"

SUITE_PART="$_p2_part" exec bash "$_p2_dir/test-claude-sync.sh" "$@"
