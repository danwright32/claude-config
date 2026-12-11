#!/usr/bin/env bash
# A whole tree scan: a send touching these paths runs this suite (claude-config#809).
# send-gate: scans hooks/ mods/
# No hook's first filter over the whole payload is a glob with two working stars (claude-config#4570).
#
# Most calls leave a hook at its first filter, so that filter runs on every call, on payloads that
# reach megabytes. A glob like *review*branch* is retried from every match of its first part and
# costs time in the square of the payload's size; one regular expression anchored with ^.* reads it
# once. lib/payload-filter-shape.py says what it judges and what it cannot see. This fails the next
# such filter on the day it lands, with no list of hooks excused from it.
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCAN="$DIR/lib/payload-filter-shape.py"
ROOT="${PAYLOAD_FILTER_SHAPE_ROOT:-$(bash "$DIR/lib/checkout-root.sh" "$DIR/.." 2>/dev/null || true)}"

pass=0
fail=0
check() { if [[ "$2" == "ok" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 ($2)" | sed '2,$s/^/  /'; fi; }

if [ -z "$ROOT" ] || [ ! -d "$ROOT" ]; then
  echo "test-payload-filter-shape: $DIR/.. is not the payload of a claude-config checkout, so there were no files of this repository to read." >&2
  printf 'SUITE-NOT-RUN %s\n' "needs the repository to read its files, and $DIR/.. is not the payload of a claude-config checkout"
  exit 2
fi

TMPROOT="$(mktemp -d "${TMPDIR:-/tmp}/payload-filter-shape.XXXXXXXX")" || TMPROOT=""
case "${TMPROOT%/}" in
  ''|/|"${HOME%/}") echo "test-payload-filter-shape: refusing to run: throwaway directory came back as '$TMPROOT'." >&2; exit 2 ;;
esac
trap 'rm -rf "$TMPROOT"' EXIT
mkdir -p "$TMPROOT/payload/hooks"

scan() { # <file under payload/hooks> -> out, rc
  out="$(printf 'payload/hooks/%s\n' "$1" | python3 "$SCAN" --root "$TMPROOT")"; rc=$?
}
lines_of() { printf '%s\n' "$1" | awk -F: 'NF { printf "%s ", $2 }'; }

# ---------------------------------------------------------------------------------------------
# The shapes, in the first filter of a hook, before the tree is asked (L1).
# ---------------------------------------------------------------------------------------------
cat > "$TMPROOT/payload/hooks/shapes.sh" <<'EOF'
#!/usr/bin/env bash
payload="$(cat)"
named() { case "$payload" in *one*two*) return 0 ;; esac; return 1; }
case "$payload" in
  *[Rr][Ee][Vv][Ii][Ee][Ww]*[Bb][Rr][Aa][Nn][Cc][Hh]*) ;;
  *'"agent_id"'*scratchpad*|*push*) ;;
  *a**b) ;;
  *push*|*'\\\n'*|*'a*b'*|*[*]x*|*"$X"*) ;;
  *"$X"*"$Y"*) ;;
  push*) ;;
  *) exit 0 ;;
esac
case "$payload" in *three*four*) ;; esac
EOF
scan shapes.sh
[ "$rc" = 1 ] && [ "$(lines_of "$out")" = "3 5 6 7 9 " ] \
  && check "two working stars are reported in the first filter and a function above it, and one star, a quoted or bracketed star are not" ok \
  || check "two working stars are reported in the first filter and a function above it, and one star, a quoted or bracketed star are not" "exit $rc, lines '$(lines_of "$out")' where 3 5 6 7 9 were wanted:
$out"
case "$out" in
  *'*three*four*'*) check "a filter after the first is not judged" "it was: $out" ;;
  *) check "a filter after the first is not judged" ok ;;
esac

# The other spellings of reading the payload and of testing it.
cat > "$TMPROOT/payload/hooks/spellings.sh" <<'EOF'
#!/usr/bin/env bash
input="$(cat 2>/dev/null || true)"
if [[ "$input" == *alpha*beta* ]]; then :; fi
EOF
cat > "$TMPROOT/payload/hooks/library-read.sh" <<'EOF'
#!/usr/bin/env bash
. lib/push-scope.sh
payload="$(ps_read_payload)"
[[ $payload != *gamma*delta ]] || exit 0
EOF
scan spellings.sh
[ "$rc" = 1 ] && [ "$(lines_of "$out")" = "3 " ] \
  && check "a read with its errors dropped, and a [[ == ]] test, are judged" ok \
  || check "a read with its errors dropped, and a [[ == ]] test, are judged" "exit $rc: $out"
scan library-read.sh
[ "$rc" = 1 ] && [ "$(lines_of "$out")" = "4 " ] \
  && check "a read through ps_read_payload, and a [[ != ]] test, are judged" ok \
  || check "a read through ps_read_payload, and a [[ != ]] test, are judged" "exit $rc: $out"

# What it leaves alone: a filter only some calls reach, a file read rather than stdin, a suite, and
# a first filter that is clean.
cat > "$TMPROOT/payload/hooks/branch-only.sh" <<'EOF'
#!/usr/bin/env bash
payload="$(cat)"
if ! command -v python3 >/dev/null; then
  case "$payload" in *one*two*) exit 2 ;; esac
fi
EOF
cat > "$TMPROOT/payload/hooks/file-read.sh" <<'EOF'
#!/usr/bin/env bash
state="$(cat "$HOME/state")"
case "$state" in *one*two*) ;; esac
EOF
cp "$TMPROOT/payload/hooks/shapes.sh" "$TMPROOT/payload/hooks/test-shapes.sh"
cat > "$TMPROOT/payload/hooks/clean.sh" <<'EOF'
#!/usr/bin/env bash
payload="$(cat)"
RE='^.*[Rr][Ee][Vv][Ii][Ee][Ww].*[Bb][Rr][Aa][Nn][Cc][Hh]'
case "$payload" in *push*) ;; *) exit 0 ;; esac
case "$payload" in *one*two*) ;; esac
EOF
for f in branch-only.sh file-read.sh test-shapes.sh clean.sh; do
  scan "$f"
  [ "$rc" = 0 ] && [ -z "$out" ] \
    && check "$f is not reported" ok \
    || check "$f is not reported" "exit $rc: $out"
done
scan gone.sh
case "$rc:$out" in
  1:*gone.sh*"could not be read"*) check "a listed hook it cannot read fails the scan rather than passing it" ok ;;
  *) check "a listed hook it cannot read fails the scan rather than passing it" "exit $rc: $out" ;;
esac
unread="$(printf 'payload/hooks/clean.sh\npayload/hooks/gone.sh\n' | python3 "$SCAN" --root "$TMPROOT" --judged)"; unread_rc=$?
case "$unread_rc:$unread" in
  1:*gone.sh*"could not be read"*) check "--judged says a listed hook it cannot read and exits 1, rather than dropping it" ok ;;
  *) check "--judged says a listed hook it cannot read and exits 1, rather than dropping it" "exit $unread_rc: $unread" ;;
esac
judged="$(printf 'payload/hooks/clean.sh\npayload/hooks/branch-only.sh\n' | python3 "$SCAN" --root "$TMPROOT" --judged)"
[ "$judged" = "payload/hooks/clean.sh:4" ] \
  && check "--judged names the first filter it read, and nothing for a hook with none at its own level" ok \
  || check "--judged names the first filter it read, and nothing for a hook with none at its own level" "it said: $judged"

# ---------------------------------------------------------------------------------------------
# The real tree: none at all.
# ---------------------------------------------------------------------------------------------
FILES="$(bash "$DIR/lib/repo-files.sh" "$ROOT" 2>/dev/null || true)"
judged="$(printf '%s\n' "$FILES" | python3 "$SCAN" --root "$ROOT" --judged)"; judged_rc=$?
[ "$judged_rc" = 0 ] \
  && check "every hook listed in the tree could be read" ok \
  || check "every hook listed in the tree could be read" "exit $judged_rc: $judged"
# A scan that read no filter would pass over everything (L98), so a hook whose first filter is a
# case pattern must be among those read: review-before-pr-gate.sh's, around its anchored expression.
case "$judged" in
  *payload/hooks/review-before-pr-gate.sh:*) check "the scan read the first filter of review-before-pr-gate.sh" ok ;;
  *) check "the scan read the first filter of review-before-pr-gate.sh" "it read: $judged" ;;
esac
found="$(printf '%s\n' "$FILES" | python3 "$SCAN" --root "$ROOT")"; found_rc=$?
[ "$found_rc" = 0 ] && [ -z "$found" ] \
  && check "no hook's first filter over the whole payload has two working stars" ok \
  || check "no hook's first filter over the whole payload has two working stars" "exit $found_rc; these do, and bash may try the second star again from every match of the first part, which on a large payload missing the second part costs time in the square of its size:
$found
  Ask it as one regular expression anchored with ^.* and read under LC_ALL=C, as
  review-after-pr-nudge.sh does."

echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
