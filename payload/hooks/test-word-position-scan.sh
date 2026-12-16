#!/usr/bin/env bash
# lib/word-position-scan.py over the real hooks: no hook reads which gh or git subcommand a command
# runs by word position, and the scan read every hook the repository lists (claude-config#5161).
#
# This is the scan's run over the real tree, which test-gh-reader.sh also holds beside the fixtures
# that watch the scan fail. Here it asks lib/repo-files.sh for the repository's own list, and that
# line is what makes scanners-before-push.sh select this suite and run it before every push.
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCAN="$DIR/lib/word-position-scan.py"

pass=0; fail=0
check(){ if [[ "$2" == "ok" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 ($2)"; fi; }

TMPROOT="$(mktemp -d "${TMPDIR:-/tmp}/claude-config-word-position.XXXXXXXX")" || TMPROOT=""
_tmp="${TMPDIR:-/tmp}"
case "${TMPROOT%/}" in
  ''|.|/|"${HOME%/}"|"${_tmp%/}")
    echo "test-word-position-scan: refusing to run: throwaway directory came back as '${TMPROOT}'." >&2
    exit 2 ;;
esac
trap 'rm -rf "$TMPROOT"' EXIT

# unread_hooks <folder in the repository> <folder names the scan skips> <the repository's list>
#   <the scan's walk> -> each hook the repository lists under the folder that the walk lacks, one
#   to a line, then "LISTED <how many it lists there>".
# The walk goes to awk as a file in this run's own scratch: a process substitution inside a command
# substitution can cut the capture short on macOS bash 3.2. With no file it answers nothing and
# returns 1, so its caller fails rather than passing on a walk nobody read. The LISTED line is
# last, so an answer without it was cut short.
WALK_TMP="$TMPROOT"
unread_hooks(){
  local walkfile
  walkfile="$(mktemp "$WALK_TMP/walk.XXXXXXXX" 2>/dev/null)" || return 1
  printf '%s\n' "$4" > "$walkfile" || return 1
  printf '%s\n' "$3" | awk -v pre="$1/" -v skip="$2" '
    BEGIN { n = split(skip, s, " "); for (i = 1; i <= n; i++) skipped[s[i]] = 1 }
    FILENAME == "-" && index($0, pre) == 1 {
      r = substr($0, length(pre) + 1); m = split(r, p, "/")
      if (p[m] ~ /^test-/) next
      for (i = 1; i < m; i++) if (p[i] in skipped) next
      listed++; if (!(r in seen)) print r; next }
    FILENAME != "-" { seen[$0] = 1 }
    END { print "LISTED " listed + 0 }' "$walkfile" -
}

out="$(python3 -B "$SCAN" "$DIR" 2>&1)"; rc=$?
[ "$rc" -eq 0 ] && check "no hook reads a gh or git subcommand by word position" ok \
  || check "no hook reads a gh or git subcommand by word position" "exit $rc: $out"
case "$out" in *"findings=0"*) check "and the scan says how many hooks it read" ok ;; *) check "and the scan says how many hooks it read" "$out" ;; esac

# The comparison itself, on a list and walks made here. A walk that reaches it short or empty must
# read as hooks left unread, and an answer cut short must not read as none unread.
fx_list=$'x/hooks/a.sh\nx/hooks/b.sh\nx/hooks/lib/c.py\nx/hooks/test-d.sh\nx/hooks/skipme/e.sh\nother/f.sh'
got="$(unread_hooks "x/hooks" "skipme" "$fx_list" $'a.sh\nb.sh\nlib/c.py' 2>&1)"; rc=$?
[ "$rc" -eq 0 ] && [ "$got" = "LISTED 3" ] && check "a walk that holds every listed hook leaves none unread, of the 3 listed" ok \
  || check "a walk that holds every listed hook leaves none unread, of the 3 listed" "rc=$rc got=$got"
got="$(unread_hooks "x/hooks" "skipme" "$fx_list" $'a.sh\nlib/c.py' 2>&1)"; rc=$?
[ "$rc" -eq 0 ] && [ "$got" = $'b.sh\nLISTED 3' ] && check "a walk with one hook missing reports that hook unread" ok \
  || check "a walk with one hook missing reports that hook unread" "rc=$rc got=$got"
got="$(unread_hooks "x/hooks" "skipme" "$fx_list" "" 2>&1)"; rc=$?
[ "$rc" -eq 0 ] && [ "$got" = $'a.sh\nb.sh\nlib/c.py\nLISTED 3' ] && check "an empty walk reports every listed hook unread" ok \
  || check "an empty walk reports every listed hook unread" "rc=$rc got=$got"
got="$(WALK_TMP="$TMPROOT/not-there" unread_hooks "x/hooks" "skipme" "$fx_list" $'a.sh\nb.sh\nlib/c.py' 2>/dev/null)"; rc=$?
[ "$rc" -ne 0 ] && [ -z "$got" ] && check "with no file to hand the walk over in, the comparison fails and answers nothing" ok \
  || check "with no file to hand the walk over in, the comparison fails and answers nothing" "rc=$rc got=$got"

# The scan read every hook the repository lists. Its walk is asked of the scan itself, so this
# comparison and the walk cannot come to leave out different things.
ROOT="$(bash "$DIR/lib/checkout-root.sh" "$DIR/.." 2>/dev/null || true)"
if [ -z "$ROOT" ]; then
  echo "test-word-position-scan: not in a checkout, so what the scan read was not compared with a repository's list"
else
  # Where this folder sits in the repository, cut from the two paths with their links resolved.
  dir_real="$(cd "$DIR" && pwd -P)"; root_real="$(cd "$ROOT" && pwd -P)"
  rel="${dir_real#"$root_real"/}"
  if repo_list="$(bash "$DIR/lib/repo-files.sh" "$ROOT" "$rel/*.sh" "$rel/*.py" 2>&1)"; then
    walked="$(python3 -B -c '
import importlib.util, os, sys
spec = importlib.util.spec_from_file_location("word_position_scan", sys.argv[1])
scan = importlib.util.module_from_spec(spec); spec.loader.exec_module(scan)
for path in scan.hooks_in(sys.argv[2]):
    print(os.path.relpath(path, sys.argv[2]))
skip = sorted(scan.SKIP_DIRS)
print("SKIP " + " ".join(skip))' "$SCAN" "$dir_real" 2>&1)"
    skip="$(sed -n 's/^SKIP //p' <<< "$walked")"
    walk_lines="$(grep -v '^SKIP ' <<< "$walked" || true)"
    if unread="$(unread_hooks "$rel" "$skip" "$repo_list" "$walk_lines")"; then
      n_listed="$(sed -n 's/^LISTED //p' <<< "$unread")"
      unread="$(grep -v '^LISTED ' <<< "$unread" || true)"
      [ -n "$skip" ] && [ "${n_listed:-0}" -ge 100 ] && check "the repository lists the hooks under $rel, and the scan's walk was read" ok \
        || check "the repository lists the hooks under $rel, and the scan's walk was read" "it lists ${n_listed:-no} hooks there; the walk said: $(tail -n 3 <<< "$walked")"
      if [ -z "$n_listed" ]; then
        check "the scan read every hook the repository lists under $rel" "the comparison's answer came back without its last line, so it was cut short and whether the scan did is not known"
      elif [ -n "$unread" ]; then
        check "the scan read every hook the repository lists under $rel" "it did not read these, so it cannot vouch for them:
$(printf '%s\n' "$unread" | sed 's/^/    /')"
      else
        check "the scan read every hook the repository lists under $rel" ok
      fi
    else
      check "the scan read every hook the repository lists under $rel" "no file could be made in this run's scratch ($WALK_TMP) to hand the scan's walk to the comparison, so whether it did is not known"
    fi
  else
    check "the scan read every hook the repository lists" "lib/repo-files.sh could not list $ROOT, so whether it did is not known: $repo_list"
  fi
fi

echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
