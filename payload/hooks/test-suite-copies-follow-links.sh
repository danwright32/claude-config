#!/usr/bin/env bash
# A suite run from a folder whose entries are links to the real hooks folder (a folder of links
# handed to run-all-tests.sh to run a few suites) must never change the real checkout
# (claude-config#5173). BSD cp -R copies a link as a link, so a suite that copied "$DIR/lib" and then
# wrote a stand in, or removed a file, in its copy did it to the real lib. This suite runs the merge
# suites' harness from such a folder and checks the folder it points at is unchanged, checks the
# harness refuses a stand in whose path leads outside its own copy, and holds every suite to copying
# its own folder, or anything in it, as files (lib/linked-copy-scan.py).
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TMPROOT="$(mktemp -d "${TMPDIR:-/tmp}/suite-copies-follow-links.XXXXXXXX")" || TMPROOT=""
[ -n "$TMPROOT" ] && [ -d "$TMPROOT" ] || { echo "FAIL: could not make a scratch folder"; printf 'SUITE-RESULT passed=0 failed=1\n'; exit 1; }
trap 'rm -rf "$TMPROOT"' EXIT

pass=0
fail=0
check_eq() { if [[ "$3" == "$2" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 (expected '$2', got '$3')" | sed '2,$s/^/  /'; fi; }

# ---- the merge suites' harness, run from a folder of links (#5173) ----
# The links point at a copy of this hooks folder, never at the folder itself, so a harness that still
# writes through a link damages only the copy, and the copy is then compared with this folder.
REAL="$TMPROOT/real-hooks"
LINKS="$TMPROOT/links"
mkdir -p "$REAL" "$LINKS"
cp -RL "$DIR/." "$REAL/" || { echo "FAIL: could not copy $DIR"; printf 'SUITE-RESULT passed=0 failed=1\n'; exit 1; }
for entry in "$REAL"/* "$REAL"/.[!.]*; do
  [ -e "$entry" ] || continue
  ln -s "$entry" "$LINKS/${entry##*/}"
done
built="$(cd "$TMPROOT" && DIR="$LINKS" bash -c '. "$DIR/lib/merge-when-ready-harness.sh" && mwr_harness_build && printf "%s" "$FAKE_HOOKS"' 2>&1)"; built_rc=$?
changed="$(diff -rq -x __pycache__ "$DIR" "$REAL" 2>&1)"
check_eq "#5173 the merge harness built from a folder whose lib is a link leaves the folder the links point at unchanged" \
  "0|" "$built_rc|$changed"

# The harness writes a stand in only where its path resolves inside its own copy: through a linked
# folder, or over a file that is itself a link, it refuses with exit 2 and the target is unchanged.
OUTSIDE="$TMPROOT/outside"
mkdir -p "$OUTSIDE"
printf 'real lib\n' > "$OUTSIDE/pr-review.sh"
printf 'real gate\n' > "$OUTSIDE/gate.sh"
refused="$(cd "$TMPROOT" && DIR="$DIR" OUTSIDE="$OUTSIDE" bash -c '
  . "$DIR/lib/merge-when-ready-harness.sh" && mwr_harness_build || exit 9
  rm -rf "$FAKE_HOOKS/lib" && ln -s "$OUTSIDE" "$FAKE_HOOKS/lib" || exit 9
  rm -f "$FAKE_HOOKS/block-red-merge.sh" && ln -s "$OUTSIDE/gate.sh" "$FAKE_HOOKS/block-red-merge.sh" || exit 9
  said="$( (installed lib/pr-review.sh "$STUBS/pr-review.sh") 2>&1)"; rc=$?
  case "$said" in *"refusing to write the stand in $FAKE_HOOKS/lib/pr-review.sh"*"SUITE-RESULT passed=0 failed=1"*) said=named ;; esac
  printf "folder %s %s|" "$rc" "$said"
  said="$( (installed block-red-merge.sh "$STUBS/red-gate.sh") 2>&1)"; rc=$?
  case "$said" in *"refusing to write the stand in $FAKE_HOOKS/block-red-merge.sh"*"SUITE-RESULT passed=0 failed=1"*) said=named ;; esac
  printf "file %s %s|" "$rc" "$said"
  said="$( (FAKE_HOOKS_REAL=""; installed lib/pr-review.sh "$STUBS/pr-review.sh") 2>&1)"; rc=$?
  case "$said" in *"could not read where the installed copy $FAKE_HOOKS is"*"SUITE-RESULT passed=0 failed=1"*) said=named ;; esac
  printf "unread %s %s" "$rc" "$said"
' 2>&1)"
check_eq "#5173 the harness refuses a stand in through a linked folder, over a linked file, or when where its copy is could not be read, naming why and saying the suite failed, and writes none" \
  "folder 2 named|file 2 named|unread 2 named|real lib|real gate" "$refused|$(cat "$OUTSIDE/pr-review.sh")|$(cat "$OUTSIDE/gate.sh")"

# ---- the scan: no suite copies its own folder, or anything in it, keeping links ----
SCAN="$DIR/lib/linked-copy-scan.py"
mkdir -p "$TMPROOT/scan/payload/hooks/lib" "$TMPROOT/scan/tests"
cat > "$TMPROOT/scan/payload/hooks/test-probe.sh" <<'PROBE'
#!/usr/bin/env bash
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HOOK="$DIR/gate.sh"
GATE="$DIR/other.sh"
LIB="$(cd "$DIR/lib" && pwd)"
ROOT="$(cd "$DIR/.." && pwd)"
cp -R "$DIR/lib" "$T/lib"; rm -f "$T/lib/x.sh"
cp -r "$DIR" "$T/copy"
cp -a "$DIR/." "$T/all/"
cp -R "${HOOK%/*}/lib" "$T/lib2"
cp -R "$(dirname "$GATE")/lib" "$T/lib3"
cp -R "$LIB" "$T/lib4"
cp -RL "$DIR/lib" "$T/lib5"
cp -R -L "$DIR/lib" "$T/lib6"
cp -R "$ROOT/payload" "$T/payload"
cp -R "$DIR/../tools" "$T/tools"
cp -R "$WORK/fixture" "$T/fixture"
cp "$DIR/lib/x.sh" "$T/x.sh"
# cp -R "$DIR/lib" "$T/lib" is what this used to say
printf 'cp -R "$DIR/lib" x\n' > "$T/fixture.sh"
cat > "$T/stand-in.sh" <<'IN'
cp -R "$DIR/lib" "$T/lib"
IN
/bin/cp -R "$DIR/lib" "$T/lib7"
cp -RLP "$DIR/lib" "$T/lib8"
cp -RPL "$DIR/lib" "$T/lib9"
cp -R \
  "$DIR/lib" "$T/lib10"
find "$DIR/lib" -mindepth 1 -exec cp -R {} "$T/lib11/" \;
find -H "$DIR/lib" -mindepth 1 -exec cp -RL {} "$T/lib12/" \;
DEF="${OVERRIDE:-$DIR}"
cp -R "$DEF/lib" "$T/lib13"
cp --force "$DIR/lib/x.sh" "$T/x2.sh"
cp -R "$WORK/fixture" "$DIR/lib/fixture" 2>/dev/null
cp -R "$WORK/f2" "$DIR/lib/f2" 2>&1
cat > "$T/other.sh" <<'IN2'
OTHER="$DIR/lib"
IN2
cp -R "$OTHER" "$T/lib15"
PROBE
printf '#!/usr/bin/env bash\ncp -R "$DIR/lib" "$FAKE/lib"\n' > "$TMPROOT/scan/payload/hooks/lib/probe-harness.sh"
printf '#!/usr/bin/env bash\ncp -R "$DIR/lib" "$FAKE/lib"\n' > "$TMPROOT/scan/payload/hooks/lib/probe-helper.sh"
probe="$(printf 'payload/hooks/test-probe.sh\npayload/hooks/lib/probe-harness.sh\npayload/hooks/lib/probe-helper.sh\n' | python3 "$SCAN" --root "$TMPROOT/scan" 2>&1)"; probe_rc=$?
probe_lines="$(printf '%s\n' "$probe" | awk -F': ' 'NF { n = split($1, p, ":"); printf "%s:%s=%s ", p[1], p[2], $2 }')"
check_eq "#5173 the scan names each recursive copy of the suite's own folder or a part of it that keeps links (by -R, -r, -a, /bin/cp, -RLP, a continued line, find -exec, through a variable, \${V%/*}, \${V:-default}, dirname, a cd), and a harness's \$DIR, and not one with -L last, a long option such as --force, a destination before a redirection, a variable assigned only in a heredoc, one through .., a temporary folder's, a file's, a comment, a printf fixture, a heredoc, or a file that is not a suite or harness" \
  "1 payload/hooks/test-probe.sh:7=\$DIR/lib payload/hooks/test-probe.sh:8=\$DIR payload/hooks/test-probe.sh:9=\$DIR/. payload/hooks/test-probe.sh:10=\${HOOK%/*}/lib payload/hooks/test-probe.sh:11=\$(dirname \$GATE)/lib payload/hooks/test-probe.sh:12=\$LIB payload/hooks/test-probe.sh:24=\$DIR/lib payload/hooks/test-probe.sh:25=\$DIR/lib payload/hooks/test-probe.sh:27=\$DIR/lib payload/hooks/test-probe.sh:29=find \$DIR/lib payload/hooks/test-probe.sh:32=\$DEF/lib payload/hooks/lib/probe-harness.sh:2=\$DIR/lib " \
  "$probe_rc $probe_lines"
printf '#!/usr/bin/env bash\nDIR="$(cd "$(dirname "$0")" && pwd)"\ncp -RL "$DIR/lib" "$T/lib"\n' > "$TMPROOT/scan/tests/test-clean.sh"
clean="$(printf 'tests/test-clean.sh\n' | python3 "$SCAN" --root "$TMPROOT/scan" 2>&1)"; clean_rc=$?
check_eq "#5173 control: a suite whose copies follow links passes in silence" "0|" "$clean_rc|$clean"
unr="$(printf 'tests/test-clean.sh\ntests/test-missing.sh\n' | python3 "$SCAN" --root "$TMPROOT/scan" 2>&1)"; unr_rc=$?
case "$unr" in *"tests/test-missing.sh could not be read"*) unr_named=named ;; *) unr_named="unnamed: $unr" ;; esac
check_eq "#5173 a listed suite that cannot be read stops the scan with exit 2 and is named, never skipped" "2 named" "$unr_rc $unr_named"

# Every suite and harness in the repository, read from the files git ships rather than a list of
# names (L96).
# Sets WR_STATE to scanned (WR_TOP and WR_FILES hold the checkout and its files), not-checkout (the
# payload is genuinely in no claude-config checkout, which leaves the scan unmeasured) or unread (it
# could not be told, which fails the suite), and WR_TEXT to the reason. A "no" from the checkout test
# is believed only when no folder above the payload holds claude-sync, a .git and this payload,
# since the test answers no for any git failure too.
whole_repo(){ # whole_repo <payload dir> <checkout-root script> <repo-files script>
  WR_STATE=unread; WR_TEXT=""; WR_TOP=""; WR_FILES=""
  local rc err real at
  if ! command -v git >/dev/null 2>&1; then
    WR_TEXT="git is not on the path, so whether $1 is in a checkout could not be asked"; return
  fi
  WR_TOP="$(bash "$2" "$1" 2>"$TMPROOT/wr-err")"; rc=$?
  err="$(cat "$TMPROOT/wr-err" 2>/dev/null)"
  if [ "$rc" -eq 1 ]; then
    real="$(cd "$1" 2>/dev/null && pwd -P)"
    at="$real"
    while [ -n "$at" ] && [ "$at" != / ]; do
      at="${at%/*}"; [ -n "$at" ] || at=/
      if [ -f "$at/claude-sync" ] && [ -e "$at/.git" ] && [ "$(cd "$at/payload" 2>/dev/null && pwd -P)" = "$real" ]; then
        WR_TEXT="checkout-root.sh said no although $at holds claude-sync, a .git and this payload, so git could not read it ($err)"; return
      fi
    done
    WR_STATE=not-checkout; WR_TEXT="$err"; return
  fi
  if [ "$rc" -ne 0 ] || [ -z "$WR_TOP" ]; then
    WR_TEXT="checkout-root.sh exited $rc, so whether $1 is in a checkout could not be read ($err)"; return
  fi
  WR_FILES="$(bash "$3" "$WR_TOP" 2>"$TMPROOT/wr-err")"; rc=$?
  err="$(cat "$TMPROOT/wr-err" 2>/dev/null)"
  if [ "$rc" -ne 0 ]; then
    WR_TEXT="repo-files.sh exited $rc, so the files of $WR_TOP could not be listed ($err)"; return
  fi
  if [ -z "$WR_FILES" ]; then
    WR_TEXT="repo-files.sh listed no files, although $WR_TOP holds this suite"; return
  fi
  WR_STATE=scanned
}
STUB="$TMPROOT/stubs"; mkdir -p "$STUB" "$TMPROOT/nogit" "$TMPROOT/loose/payload" "$TMPROOT/broken/payload"
printf 'echo "checkout-root: it is in no git repository." >&2\nexit 1\n' > "$STUB/not-checkout.sh"
printf 'exit 127\n' > "$STUB/exit-127.sh"
printf 'echo "repo-files: git could not list the files." >&2\nexit 1\n' > "$STUB/list-fails.sh"
printf 'exit 0\n' > "$STUB/list-empty.sh"
: > "$TMPROOT/broken/claude-sync"; mkdir -p "$TMPROOT/broken/.git"
wr_said(){ # the state, and the reason up to its first comma or "although"
  local t
  whole_repo "$@"; t="${WR_TEXT%%,*}"; printf '%s|%s' "$WR_STATE" "${t%% although*}"
}
check_eq "#5173 a payload in no checkout is unmeasured, saying the reason the checkout test gave" \
  "not-checkout|checkout-root: it is in no git repository." "$(wr_said "$TMPROOT/loose/payload" "$STUB/not-checkout.sh" "$DIR/lib/repo-files.sh")"
check_eq "#5173 a checkout test that ends other than yes or no is a failure to read, never unmeasured" \
  "unread|checkout-root.sh exited 127" "$(wr_said "$TMPROOT/loose/payload" "$STUB/exit-127.sh" "$DIR/lib/repo-files.sh")"
check_eq "#5173 a checkout git cannot read (claude-sync beside a broken .git) is a failure to read, never unmeasured" \
  "unread|checkout-root.sh said no" "$(wr_said "$TMPROOT/broken/payload" "$DIR/lib/checkout-root.sh" "$DIR/lib/repo-files.sh")"
mkdir -p "$TMPROOT/checkout/payload"; : > "$TMPROOT/checkout/claude-sync"
(git -C "$TMPROOT/checkout" init -q)
check_eq "#5173 a file list that fails is a failure to read" \
  "unread|repo-files.sh exited 1" "$(wr_said "$TMPROOT/checkout/payload" "$DIR/lib/checkout-root.sh" "$STUB/list-fails.sh")"
check_eq "#5173 an empty file list from a checkout is a failure to read" \
  "unread|repo-files.sh listed no files" "$(wr_said "$TMPROOT/checkout/payload" "$DIR/lib/checkout-root.sh" "$STUB/list-empty.sh")"
check_eq "#5173 git missing from the path is a failure to read" \
  "unread|git is not on the path" "$(PATH="$TMPROOT/nogit" wr_said "$TMPROOT/loose/payload" "$STUB/not-checkout.sh" "$DIR/lib/repo-files.sh")"

whole_repo "$DIR/.." "$DIR/lib/checkout-root.sh" "$DIR/lib/repo-files.sh"
case "$WR_STATE" in
  scanned)
    found="$(printf '%s\n' "$WR_FILES" | python3 "$SCAN" --root "$WR_TOP" 2>&1)"; found_rc=$?
    check_eq "#5173 no suite or harness copies its own folder, or anything in it, keeping links; each copies with cp -RL" \
      "0" "$found_rc${found:+
$found}" ;;
  not-checkout)
    echo "SUITE-PART-UNMEASURED the scan of every suite for a copy that keeps links, because $WR_TEXT" ;;
  *)
    check_eq "#5173 the repository's files could be read for the scan" "read" "$WR_TEXT" ;;
esac

echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
