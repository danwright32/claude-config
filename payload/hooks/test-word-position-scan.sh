#!/usr/bin/env bash
# lib/word-position-scan.py over the real hooks: no hook reads which gh or git subcommand a command
# runs by word position, and the scan read every hook the repository lists (claude-config#5161).
#
# This is the scan's run over the real tree, which test-gh-reader.sh also holds beside the fixtures
# that watch the scan fail. Here it asks lib/repo-files.sh for the repository's own list, and that
# line is what makes scanners-before-push.sh run this suite before every push: pull request #4887 was
# sent back by CI alone for a hook this scan refused. Timed when it was given its own
# suite, the scan took 0.32 to 0.33 seconds alone (7 runs at load 10 to 18, 2026-12-15).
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

out="$(python3 -B "$SCAN" "$DIR" 2>&1)"; rc=$?
[ "$rc" -eq 0 ] && check "no hook reads a gh or git subcommand by word position" ok \
  || check "no hook reads a gh or git subcommand by word position" "exit $rc: $out"
case "$out" in *"findings=0"*) check "and the scan says how many hooks it read" ok ;; *) check "and the scan says how many hooks it read" "$out" ;; esac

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
    unread="$(printf '%s\n' "$repo_list" | awk -v pre="$rel/" -v skip="$skip" '
      BEGIN { n = split(skip, s, " "); for (i = 1; i <= n; i++) skipped[s[i]] = 1 }
      FILENAME == "-" && index($0, pre) == 1 {
        r = substr($0, length(pre) + 1); m = split(r, p, "/")
        if (p[m] ~ /^test-/) next
        for (i = 1; i < m; i++) if (p[i] in skipped) next
        listed++; if (!(r in seen)) print r; next }
      FILENAME != "-" { seen[$0] = 1 }
      END { print "LISTED " listed + 0 }' <(grep -v '^SKIP ' <<< "$walked") -)"
    n_listed="$(sed -n 's/^LISTED //p' <<< "$unread")"
    unread="$(grep -v '^LISTED ' <<< "$unread" || true)"
    [ -n "$skip" ] && [ "${n_listed:-0}" -ge 100 ] && check "the repository lists the hooks under $rel, and the scan's walk was read" ok \
      || check "the repository lists the hooks under $rel, and the scan's walk was read" "it lists ${n_listed:-no} hooks there; the walk said: $(tail -n 3 <<< "$walked")"
    [ -z "$unread" ] && check "the scan read every hook the repository lists under $rel" ok \
      || check "the scan read every hook the repository lists under $rel" "it did not read these, so it cannot vouch for them:
$(printf '%s\n' "$unread" | sed 's/^/    /')"
  else
    check "the scan read every hook the repository lists" "lib/repo-files.sh could not list $ROOT, so whether it did is not known: $repo_list"
  fi
fi

echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
