#!/usr/bin/env bash
# A whole tree scan: a send touching these paths runs this suite (claude-config#809).
# send-gate: scans hooks/ settings.hooks.json
# A ratchet on hooks that no test suite names (claude-config#124).
#
# Eleven of them had nothing, including subagent-digest.py, whose own docstring spells out a three
# way contract and explains exactly why the three have to stay apart. Nothing anywhere reported the
# gap: a hook with no suite looks identical to one whose suite passes (L98), and the number was
# never written down, so it could grow without anybody noticing it had.
#
# So the list is written down and compared against what the files actually say. It fails in BOTH
# directions on purpose. Growing means a hook arrived without a suite. Shrinking without the file
# being edited means a name here is stale, and a ratchet nobody has to tighten quietly becomes a
# permanent excuse rather than a measurement (L182).
set -uo pipefail

# Its own wall clock, and whatever it starts stopped with it however it ends (claude-config#465).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BASELINE="${HOOK_COVERAGE_BASELINE:-$DIR/uncovered-hooks.txt}"

pass=0
fail=0
check() { if [[ "$2" == "ok" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 ($2)"; fi; }

# The predicate, in one place, so the baseline records an answer this produced rather than a second
# definition of the question drifting beside it (L107).
# The whole NAME, not a substring of a line (claude-config#268). `grep -lF "$b"` reported a hook
# whose name is a suffix of another hook's name as covered by every suite that mentions the longer
# one: `spool.sh` was answered for by five suites that all say `issue-spool.sh` and none of which
# mention a hook by that name. No such pair existed in the tree, which is why it would have gone
# unnoticed until it mattered.
#
# The boundary excludes the characters a hook name is made of, so `/`, a quote or a space before
# the name still matches and a `-` does not.
hook_name_pattern(){   # $1 = a hook basename -> an ERE matching it as a whole name
  local esc
  esc="$(printf '%s' "$1" | sed 's/[][^$.*+?(){}|\\]/\\&/g')"
  printf '(^|[^A-Za-z0-9_-])%s([^A-Za-z0-9_-]|$)' "$esc"
}

# The hooks the ratchet reads, each as its path under the hooks folder, one a line: shell and Python
# in the folder and in its lib/, less the suites and the runner. One reading, for the ratchet and
# for the comparison with the repository's own list below, so the two cannot come to read different
# hooks (L370).
# hooks/lib/*.py is in the glob since claude-config#246. It was the one combination the glob
# missed, so a lib Python file with no suite at all was reported as fully covered, which is the
# exact failure the ratchet exists to prevent, and invisible because the guard passed (L96).
hooks_in(){   # $1 = a hooks folder
  local d="${1%/}" f b
  for f in "$d"/*.sh "$d"/*.py "$d"/lib/*.sh "$d"/lib/*.py; do
    [ -e "$f" ] || continue
    b="${f##*/}"
    case "$b" in test-*|run-all-tests.sh) continue ;; esac
    printf '%s\n' "${f#"$d"/}"
  done
}

uncovered_now() { # uncovered_now <hooks dir>  -> one basename per line, sorted
  local d="${1%/}" f b
  # The suites are collected FIRST, and only ones that exist are passed to grep. Handed a path
  # that is not there, grep exits 2, and a caller testing only for non-zero reads that error as
  # "found no mention" and reports every hook as uncovered. It did exactly that here, against a
  # fixture whose whole point was one covered file (L184: judge by what the command measured, not
  # by a non-zero exit that could be either answer).
  # Only the suites installed BESIDE the hooks. This read the repo's tests/ too, which a checkout
  # has and ~/.claude/hooks does not, so CI passed a hook the installed run then failed (#1083
  # follow up). Measured when that was removed: the shared load average reader in lib/ was the
  # only hook it changed. Named here by description, never by file name, because a name in this
  # file would count as covering it.
  local suites=()
  for f in "$d"/test-*.sh; do
    [ -f "$f" ] && suites+=("$f")
  done
  # No suites at all is not "everything is uncovered", it is a derivation that read nothing, and
  # the caller has to be able to tell those apart (L98).
  [ "${#suites[@]}" -gt 0 ] || return 3
  # Which hooks: hooks_in, above.
  local hooks=()
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    hooks+=("${f##*/}")
  done <<HOOKS
$(hooks_in "$d")
HOOKS
  [ "${#hooks[@]}" -gt 0 ] || return 0
  # The suites are read ONCE, not once per hook: one grep per hook over every suite was most of this
  # suite's time (claude-config#4519). Every run of name characters ([A-Za-z0-9_.-]) in the suites is
  # listed, and a hook is named when it is one of those runs or a piece of one cut at dots, which is
  # where hook_name_pattern's boundary falls inside a run: a `.` is no name character to it, and
  # every other character in a run is. A hook whose own name holds any other character cannot be
  # found that way, so it is asked by hook_name_pattern itself.
  # The hook list goes to awk as a file: a process substitution inside a command substitution can
  # cut the capture short on macOS bash 3.2. With no temp file every hook reads as unnamed, so the
  # suite fails rather than passing on an empty list.
  local named="" hooklist
  if ! hooklist="$(mktemp "${TMPDIR:-/tmp}/hookcov-list.XXXXXXXX")"; then
    echo "hook coverage: no temp file for the hook list, so every hook reads as unnamed" >&2
  else
  printf '%s\n' "${hooks[@]}" > "$hooklist"
  named="$(LC_ALL=C grep -ahoE '[A-Za-z0-9_.-]+' "${suites[@]}" 2>/dev/null \
    | awk 'FILENAME == ARGV[1] { want[$0] = 1; next }
      ($0 in seen) { next }
      { seen[$0] = 1; n = split($0, seg, ".")
        for (i = 1; i <= n; i++) {
          s = seg[i]; if (s in want) print s
          for (j = i + 1; j <= n; j++) { s = s "." seg[j]; if (s in want) print s }
        } }' "$hooklist" - | LC_ALL=C sort -u)"
  rm -f "$hooklist"
  fi
  for b in "${hooks[@]}"; do
    case "$b" in
      *[!ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_.-]*)
        grep -lE "$(hook_name_pattern "$b")" "${suites[@]}" >/dev/null 2>&1 || printf '%s\n' "$b" ;;
      *)
        case "
$named
" in *"
$b
"*) ;; *) printf '%s\n' "$b" ;; esac ;;
    esac
  done | sort -u
}
read_baseline() { grep -vE '^[[:space:]]*(#|$)' "$1" 2>/dev/null | sed 's/[[:space:]]*$//' | sort -u; }

[ -f "$BASELINE" ] || { echo "test-hook-coverage: no baseline at $BASELINE, so there is nothing to compare against and nothing was verified." >&2; exit 2; }

# ---------------------------------------------------------------------------
# The derivation has to be able to see BOTH answers before the real comparison is trusted, or a
# predicate that matched nothing would report a perfectly covered tree (L98, L1).
# ---------------------------------------------------------------------------
TMPROOT="$(mktemp -d "${TMPDIR:-/tmp}/claude-sync-work.hookcov.XXXXXXXX")" || TMPROOT=""
case "${TMPROOT%/}" in
  ''|/|"${HOME%/}") echo "test-hook-coverage: refusing to run: throwaway directory came back as '$TMPROOT'." >&2; exit 2 ;;
esac
trap 'rm -rf "$TMPROOT"' EXIT
FIX="$TMPROOT/hooks"; mkdir -p "$FIX/lib"
printf '#!/usr/bin/env bash\n' > "$FIX/covered.sh"
printf '#!/usr/bin/env bash\n' > "$FIX/naked.sh"
# A lib Python file with no suite (claude-config#246). The glob covered shell and Python in
# hooks/ and shell in hooks/lib/, but not Python in hooks/lib/, so review-reason.py sat outside
# the ratchet entirely, as inject-spool.py had before it. Nothing was broken in the tree; the
# defect was in the guard, and a guard that passes while blind is the failure it exists to
# prevent (L96).
printf '#!/usr/bin/env python3\n' > "$FIX/lib/naked-lib.py"
printf '#!/usr/bin/env python3\n' > "$FIX/lib/covered-lib.py"
# A hook whose name is a SUFFIX of another hook's name (claude-config#268). The predicate was
# `grep -lF "$b"`, a substring test, so `spool.sh` was reported as covered by every suite that
# merely says `issue-spool.sh`. Measured 2026-09-02: five suites in this tree match `spool.sh`
# and not one of them mentions a hook by that name. No such pair existed, which is exactly why
# it would have gone unnoticed.
printf '#!/usr/bin/env bash\n' > "$FIX/spool.sh"
printf '#!/usr/bin/env bash\n' > "$FIX/issue-spool.sh"
printf '#!/usr/bin/env bash\nbash "$DIR/covered.sh"\npython3 "$DIR/lib/covered-lib.py"\nbash "$DIR/issue-spool.sh"\n' > "$FIX/test-covered.sh"
got="$(uncovered_now "$FIX")"
want="$(printf 'naked-lib.py\nnaked.sh\nspool.sh\n' | sort -u)"
[ "$got" = "$want" ] \
  && check "the derivation names every hook no suite mentions, and only those" ok \
  || check "the derivation names every hook no suite mentions, and only those" "it answered: [$got], wanted: [$want]"
# Named separately as well as counted, because a single equality check that fails says only that
# the set is wrong and sends the reader to work out which member moved (L11).
case "
$got" in *"
naked-lib.py"*) check "#246 a lib Python file with no suite is seen at all" ok ;;
  *) check "#246 a lib Python file with no suite is seen at all" "the glob does not reach hooks/lib/*.py" ;;
esac
case "
$got" in *"
spool.sh"*) check "#268 a hook whose name is a suffix of another is not called covered" ok ;;
  *) check "#268 a hook whose name is a suffix of another is not called covered" "a suite naming only issue-spool.sh answered for it" ;;
esac
case "
$got" in *"
issue-spool.sh"*) check "#268 and the hook the suite really does name is still covered" "it was reported uncovered" ;;
  *) check "#268 and the hook the suite really does name is still covered" ok ;;
esac
case "
$got" in *"
covered-lib.py"*) check "#246 and a lib Python file a suite names is covered" "it was reported uncovered" ;;
  *) check "#246 and a lib Python file a suite names is covered" ok ;;
esac

# The suites are read once, as runs of name characters cut at dots (claude-config#4519), so the
# places that reading could differ from hook_name_pattern are held here: a name inside a longer
# dotted run, a name followed by a name character, and a name holding a character no run is made
# of, which is asked by the pattern itself. The same tree is then asked hook by hook through
# hook_name_pattern, and the two answers must be the same set.
RUNS="$TMPROOT/runs"; mkdir -p "$RUNS/lib"
for h in dotted.sh tail_ed.sh 'odd+named.sh' 'odd+lone.sh' 'two words.sh'; do printf '#!/usr/bin/env bash\n' > "$RUNS/$h"; done
printf '#!/usr/bin/env bash\ncp "$DIR/old.dotted.sh.orig" x\nbash "$DIR/tail_ed.sh_x"\nbash "$DIR/odd+named.sh"\n' > "$RUNS/test-runs.sh"
runs_got="$(uncovered_now "$RUNS")"
runs_want="$(printf "odd+lone.sh\ntail_ed.sh\ntwo words.sh\n" | sort -u)"
[ "$runs_got" = "$runs_want" ] \
  && check "#4519 a name inside a dotted run is covered, one followed by a name character is not, and a name of other characters is asked by the pattern" ok \
  || check "#4519 a name inside a dotted run is covered, one followed by a name character is not, and a name of other characters is asked by the pattern" "it answered: [$runs_got], wanted: [$runs_want]"
uncovered_by_pattern(){ # uncovered_by_pattern <hooks dir>: hook_name_pattern asked of each hook in turn
  local f b
  for f in "$1"/*.sh; do
    b="$(basename "$f")"
    [[ "$b" == test-* ]] && continue
    grep -lE "$(hook_name_pattern "$b")" "$1"/test-*.sh >/dev/null 2>&1 || printf '%s\n' "$b"
  done | sort -u
}
runs_by_pattern="$(uncovered_by_pattern "$RUNS")"
[ "$runs_got" = "$runs_by_pattern" ] \
  && check "#4519 the one reading of the suites gives the set hook_name_pattern gives hook by hook" ok \
  || check "#4519 the one reading of the suites gives the set hook_name_pattern gives hook by hook" "one reading: [$runs_got], hook by hook: [$runs_by_pattern]"

# ---------------------------------------------------------------------------
# The comparison itself, both directions, against a fixture before the real tree.
# ---------------------------------------------------------------------------
# Reading no suites at all is its own answer, not "every hook is uncovered". A directory holding
# hooks and no suites is what a half-copied tree looks like, and reporting nine uncovered hooks
# there is a measurement nobody could act on.
NOSUITES="$TMPROOT/nosuites"; mkdir -p "$NOSUITES/lib"
printf '#!/usr/bin/env bash\n' > "$NOSUITES/lonely.sh"
uncovered_now "$NOSUITES" >/dev/null 2>&1
[ "$?" -eq 3 ] \
  && check "a directory with no suites at all is refused, not reported as all-uncovered" ok \
  || check "a directory with no suites at all is refused, not reported as all-uncovered" "it answered instead of refusing"

# A hook named only by a suite OUTSIDE the hooks directory (claude-config#1083 follow up). The scan
# also read the repo's tests/ beside payload/hooks, which exists in a checkout and not under
# ~/.claude/hooks, so the shared load average reader in lib/ passed here and in CI (a suite in
# tests/ names it) and
# failed the installed copy's run after the next pull. The installed copy is the one every pull
# judges, so a checkout must answer the same way: only suites that are installed beside the hooks
# count.
OUTSIDE="$TMPROOT/repo/payload/hooks"; mkdir -p "$OUTSIDE/lib" "$TMPROOT/repo/tests"
printf '#!/usr/bin/env bash\n' > "$OUTSIDE/lib/elsewhere.sh"
printf '#!/usr/bin/env bash\n' > "$OUTSIDE/test-nothing-here.sh"
printf '#!/usr/bin/env bash\n. lib/elsewhere.sh\n' > "$TMPROOT/repo/tests/test-elsewhere.sh"
case "
$(uncovered_now "$OUTSIDE")" in
  *"
elsewhere.sh"*) check "a hook named only by a suite that is not installed beside it counts as uncovered" ok ;;
  *) check "a hook named only by a suite that is not installed beside it counts as uncovered" "the repo's tests/ answered for it, which the installed copy cannot see" ;;
esac

unread_hooks() {
  local out rc
  out="$(LC_ALL=C awk -v want="$3" 'FILENAME == ARGV[1] { got[$0] = 1; next }
    $0 != "" { n++; if (!($0 in got)) print }
    END { if (n + 0 != want + 0) print "the list of hooks to look for holds " n + 0 " of " want }' "$1" "$2" 2>&1)"; rc=$?
  [ -z "$out" ] || printf '%s\n' "$out"
  [ "$rc" -eq 0 ] || echo "the comparison ended with exit $rc, so nothing it did not name is known to have been read"
}
printf 'a.sh\nb.sh\nlib/c.py\n' > "$TMPROOT/three.txt"; cp "$TMPROOT/three.txt" "$TMPROOT/same-three.txt"
printf 'a.sh\nlib/c.py\n' > "$TMPROOT/two.txt"
: > "$TMPROOT/none.txt"
unread_is() {
  local got
  got="$(unread_hooks "$2" "$3" 3)"
  # shellcheck disable=SC2254
  case "$got" in
    $4) check "$1" ok ;;
    *) check "$1" "it answered: [$got]" ;;
  esac
}
unread_is "#5223 two whole lists that agree leave no hook unread" "$TMPROOT/three.txt" "$TMPROOT/same-three.txt" ''
unread_is "#5223 a list of hooks read that is cut short names the hook it lost" "$TMPROOT/two.txt" "$TMPROOT/three.txt" 'b.sh'
unread_is "#5223 an empty list of hooks read names every hook" "$TMPROOT/none.txt" "$TMPROOT/three.txt" $'a.sh\nb.sh\nlib/c.py'
unread_is "#5223 a missing list of hooks read is said, never no hook unread" "$TMPROOT/not-there.txt" "$TMPROOT/three.txt" '*the comparison ended with exit*'
unread_is "#5223 a list of hooks to look for that is cut short is said, never no hook unread" "$TMPROOT/three.txt" "$TMPROOT/two.txt" '*holds 2 of 3'
unread_is "#5223 an empty list of hooks to look for is said, never no hook unread" "$TMPROOT/three.txt" "$TMPROOT/none.txt" '*holds 0 of 3'
unread_is "#5223 a missing list of hooks to look for is said, never no hook unread" "$TMPROOT/three.txt" "$TMPROOT/not-there.txt" '*the comparison ended with exit*'

printf 'naked-lib.py\nnaked.sh\nspool.sh\nsomething-that-left.sh\n' > "$TMPROOT/stale-baseline.txt"
only_in_first() {
  local d
  d="$(mktemp -d "$TMPROOT/compare.XXXXXXXX")" || { echo "no folder for the two lists, so they were not compared"; return; }
  printf '%s\n' "$1" > "$d/first"
  printf '%s\n' "$2" > "$d/second"
  unread_hooks "$d/second" "$d/first" "$(printf '%s\n' "$1" | grep -c . || true)"
}
stale="$(only_in_first "$(read_baseline "$TMPROOT/stale-baseline.txt")" "$(uncovered_now "$FIX")")"
[ "$stale" = "something-that-left.sh" ] \
  && check "a baseline naming something no longer uncovered is spotted" ok \
  || check "a baseline naming something no longer uncovered is spotted" "it spotted: [$stale]"
printf '# nothing\n' > "$TMPROOT/empty-baseline.txt"
grew="$(only_in_first "$(uncovered_now "$FIX")" "$(read_baseline "$TMPROOT/empty-baseline.txt")")"
[ "$grew" = "$want" ] \
  && check "a hook missing from the baseline is spotted" ok \
  || check "a hook missing from the baseline is spotted" "it spotted: [$grew], wanted: [$want]"
failed_said="$(awk() { return 2; }; comm() { return 2; }; only_in_first naked.sh "")"
[ -n "$failed_said" ] \
  && check "#5223 a comparison for new hooks that fails is said, never no new hook" ok \
  || check "#5223 a comparison for new hooks that fails is said, never no new hook" "it answered nothing"
failed_said="$(awk() { return 2; }; comm() { return 2; }; only_in_first "$(read_baseline "$TMPROOT/stale-baseline.txt")" naked.sh)"
[ -n "$failed_said" ] \
  && check "#5223 a comparison for a stale baseline that fails is said, never a tight baseline" ok \
  || check "#5223 a comparison for a stale baseline that fails is said, never a tight baseline" "it answered nothing"

checkout_of() {
  local rc
  checkout_said="$(bash "$1" "$2" 2>&1)"; rc=$?
  case "$rc:$checkout_said" in
    0:/*) checkout_is=found ;;
    1:"checkout-root: "*" not "*"claude-config checkout"*) checkout_is=elsewhere ;;
    *) checkout_is=unknown ;;
  esac
  checkout_rc=$rc
}
not_compared() { echo "SUITE-PART-UNMEASURED the hooks read against the repository's own list, because $checkout_said"; }
printf 'echo "something broke" >&2; exit 1\n' > "$TMPROOT/broken-root.sh"
checkout_of "$DIR/lib/checkout-root.sh" "$TMPROOT"
[ "$checkout_is" = elsewhere ] \
  && check "#5223 a folder in no claude-config checkout is read as elsewhere" ok \
  || check "#5223 a folder in no claude-config checkout is read as elsewhere" "$checkout_is, exit $checkout_rc: $checkout_said"
case "$(not_compared)" in
  "SUITE-PART-UNMEASURED "*"because checkout-root: $TMPROOT is "*) check "#5223 a comparison skipped for want of a checkout is an unmeasured part with its reason" ok ;;
  *) check "#5223 a comparison skipped for want of a checkout is an unmeasured part with its reason" "it said: $(not_compared)" ;;
esac
checkout_of "$TMPROOT/not-there.sh" "$TMPROOT"
[ "$checkout_is" = unknown ] \
  && check "#5223 a missing checkout-root.sh is not read as no checkout" ok \
  || check "#5223 a missing checkout-root.sh is not read as no checkout" "$checkout_is, exit $checkout_rc: $checkout_said"
checkout_of "$TMPROOT/broken-root.sh" "$TMPROOT"
[ "$checkout_is" = unknown ] \
  && check "#5223 a checkout-root.sh that fails for another reason is not read as no checkout" ok \
  || check "#5223 a checkout-root.sh that fails for another reason is not read as no checkout" "$checkout_is, exit $checkout_rc: $checkout_said"

# ---------------------------------------------------------------------------
# The real tree.
# ---------------------------------------------------------------------------
now="$(uncovered_now "$DIR")"; now_rc=$?
[ "$now_rc" -eq 0 ] && check "the hooks no suite names were read" ok \
  || check "the hooks no suite names were read" "exit $now_rc, so neither comparison below means anything"
base="$(read_baseline "$BASELINE")"; base_rc=$?
[ "$base_rc" -le 1 ] && check "the baseline was read" ok \
  || check "the baseline was read" "exit $base_rc, so neither comparison below means anything"
n_now="$(printf '%s\n' "$now" | grep -c . || true)"
n_base="$(printf '%s\n' "$base" | grep -c . || true)"

# NOT "the baseline is non empty". It is allowed to reach zero, and reaching zero is the point of a
# ratchet. What must stay true is that the derivation can still SEE an uncovered hook, and that is
# proved above against a fixture built to hold one, every run, whatever the real tree says. A count
# at zero read as proof the thing cannot happen is exactly how a ratchet stops being a measurement
# (L182), so the proof lives in the fixture rather than in the number.
if [ "${n_base:-0}" -eq 0 ]; then
  echo "test-hook-coverage: the baseline is empty, so every hook is named by some suite. The"
  echo "  derivation was still watched finding one, against the fixture above."
fi

new_gaps="$(only_in_first "$now" "$base")"
case "$new_gaps" in
  *[![:space:]]*)
    check "no hook has arrived without a suite" "these are named by no test-*.sh and are not in $(basename "$BASELINE"):
$(printf '%s\n' "$new_gaps" | sed 's/^/    /')
  Write it a suite, or add the name to the baseline and say why in the same change." ;;
  *) check "no hook has arrived without a suite" ok ;;
esac

closed="$(only_in_first "$base" "$now")"
case "$closed" in
  *[![:space:]]*)
    check "the baseline has been tightened as suites were written" "these are covered now, or gone, and are still listed in $(basename "$BASELINE"):
$(printf '%s\n' "$closed" | sed 's/^/    /')
  Remove them, so the number left keeps meaning something." ;;
  *) check "the baseline has been tightened as suites were written" ok ;;
esac

# The ratchet read every hook the repository holds. It reads the folder by a glob, and the count
# above cannot tell one hook missing among hundreds, so in a checkout the repository is asked for
# its own list, uncommitted files included, and each hook on it must be one the ratchet read.
# Asking through lib/repo-files.sh is also what makes scanners-before-push.sh run this suite before
# a push: that gate picks a suite by a line of its code listing the repository's files, so taking
# this section out takes the suite out of the gate, and a hook with no suite is found by CI alone
# (claude-config#5161, timed then at 5.5 to 7.1 seconds alone, 7 runs at load 10 to 18 on 2026-12-15).
checkout_of "$DIR/lib/checkout-root.sh" "$DIR/.."
if [ "$checkout_is" = elsewhere ]; then
  not_compared
elif [ "$checkout_is" != found ]; then
  check "the ratchet read every hook the repository lists" "lib/checkout-root.sh did not say whether this is a checkout, exit $checkout_rc: $checkout_said"
else
  ROOT="$checkout_said"
  # Where this folder sits in the repository, cut from the two paths with their links resolved.
  dir_real="$(cd "$DIR" && pwd -P)"; root_real="$(cd "$ROOT" && pwd -P)"
  rel="${dir_real#"$root_real"/}"
  if repo_list="$(bash "$DIR/lib/repo-files.sh" "$ROOT" "$rel/*.sh" "$rel/*.py" 2>&1)"; then
    listed="$(printf '%s\n' "$repo_list" | awk -v pre="$rel/" 'index($0, pre) == 1 { r = substr($0, length(pre) + 1); n = split(r, p, "/"); b = p[n]
      if ((n == 1 || (n == 2 && p[1] == "lib")) && b !~ /^test-/ && b != "run-all-tests.sh") print r }' | LC_ALL=C sort -u)"
    printf '%s\n' "$listed" > "$TMPROOT/listed-hooks.txt"
    hooks_in "$DIR" > "$TMPROOT/read-hooks.txt"
    n_listed="$(printf '%s\n' "$listed" | grep -c . || true)"
    [ "${n_listed:-0}" -ge 100 ] && check "the repository lists the hooks under $rel" ok \
      || check "the repository lists the hooks under $rel" "it lists only ${n_listed:-no} hooks there, so the comparison with what the ratchet read would mean nothing"
    unread="$(unread_hooks "$TMPROOT/read-hooks.txt" "$TMPROOT/listed-hooks.txt" "${n_listed:-0}" 2>&1)"
    [ -z "$unread" ] && check "the ratchet read every hook the repository lists under $rel" ok \
      || check "the ratchet read every hook the repository lists under $rel" "it did not read these, so it cannot vouch for them:
$(printf '%s\n' "$unread" | sed 's/^/    /')"
  else
    check "the ratchet read every hook the repository lists" "lib/repo-files.sh could not list $ROOT, so whether it did is not known: $repo_list"
  fi
fi

# ---------------------------------------------------------------------------
# How the hooks are REGISTERED, not only whether a suite names them (claude-config#400).
#
# A sync on 2026-09-11 (e702974) folded the Edit|Write groups into the Bash groups beside them. The
# result was payload-write-gate.sh listed twice under PreToolUse Bash, so it ran twice on every
# Bash call, and registered for NO edit tool at all, so the gate written to refuse an Edit or Write
# the watcher would revert stopped seeing Edit and Write. lesson-entry-check.sh, whose header says
# PostToolUse(Edit|Write|MultiEdit), was moved under Bash the same way. Every suite stayed green,
# because each one runs its hook directly and none asks what the settings file does with it (L3).
#
# Two questions, one pass over the settings:
#   DUPLICATE  one command registered twice under the same event and matcher. The key includes the
#              entry's `if`, because the same hook scoped to two different commands is deliberate.
#   UNWIRED    a hook whose header declares `Claude Code <Event>(<tools>) hook` is not run for
#              one of those tools under that event. The header is the hook's own statement of
#              where it belongs, so the settings are compared against it rather than a second
#              list written here (L41).
#   EXTRA      such a hook is ALSO run for a tool its header does not declare (claude-config#413).
#              The 2026-09-17 incident put the Playwright gate in the Edit and Write group, and a
#              copy there beside a correct group would have passed UNWIRED alone.
# ---------------------------------------------------------------------------
# The question itself lives in lib/hook-registration.py (claude-config#413), because claude-sync's
# send asks it too, before publishing a hooks block, and one rule in two copies drifts (L41, L370).
# It exits 0 when it judged the file clean, 1 when it printed faults, and anything else when it
# could not judge at all.
registration_faults(){ # registration_faults <settings file> <hooks dir> -> one fault per line
  python3 "$DIR/lib/hook-registration.py" "$1" "$2"
}

REG="$TMPROOT/registration"; mkdir -p "$REG/hooks"
printf '#!/usr/bin/env bash\n#\n# gate.sh\n# Claude Code PreToolUse(Bash|Edit) hook: a fixture.\n' > "$REG/hooks/gate.sh"
printf '#!/usr/bin/env bash\n# Claude Code PreToolUse hook: declares no tools, so nothing is asked of it.\n' > "$REG/hooks/quiet.sh"
# The shape e702974 left behind: the gate twice under Bash and nowhere under Edit.
cat > "$REG/folded.json" <<'JSON'
{"hooks": {"PreToolUse": [
  {"matcher": "Bash", "hooks": [
    {"type": "command", "command": "__CLAUDE_HOME__/hooks/gate.sh"},
    {"type": "command", "command": "__CLAUDE_HOME__/hooks/quiet.sh", "if": "Bash(git *)"},
    {"type": "command", "command": "__CLAUDE_HOME__/hooks/quiet.sh", "if": "Bash(gh *)"},
    {"type": "command", "command": "__CLAUDE_HOME__/hooks/gate.sh"}
  ]}
]}}
JSON
cat > "$REG/sound.json" <<'JSON'
{"hooks": {"PreToolUse": [
  {"matcher": "Bash", "hooks": [
    {"type": "command", "command": "__CLAUDE_HOME__/hooks/gate.sh"},
    {"type": "command", "command": "__CLAUDE_HOME__/hooks/quiet.sh", "if": "Bash(git *)"},
    {"type": "command", "command": "__CLAUDE_HOME__/hooks/quiet.sh", "if": "Bash(gh *)"}
  ]},
  {"matcher": "Edit", "hooks": [
    {"type": "command", "command": "__CLAUDE_HOME__/hooks/gate.sh"}
  ]}
]}}
JSON
folded="$(registration_faults "$REG/folded.json" "$REG/hooks" 2>&1)"
case "$folded" in
  *"DUPLICATE PreToolUse matcher='Bash' __CLAUDE_HOME__/hooks/gate.sh is registered 2 times"*)
    check "#400 a command registered twice under one event and matcher is reported" ok ;;
  *) check "#400 a command registered twice under one event and matcher is reported" "it answered: [$folded]" ;;
esac
case "$folded" in
  *"UNWIRED gate.sh declares PreToolUse(Bash|Edit) and is not run for Edit"*)
    check "#400 a hook not run for a tool its header declares is reported" ok ;;
  *) check "#400 a hook not run for a tool its header declares is reported" "it answered: [$folded]" ;;
esac
case "$folded" in
  *quiet.sh*) check "#400 one hook scoped by two different ifs is not a duplicate" "it answered: [$folded]" ;;
  *) check "#400 one hook scoped by two different ifs is not a duplicate" ok ;;
esac
printf '{"hooks": {"PreToolUse": [{"matcher": "Edit(", "hooks": [{"type": "command", "command": "__CLAUDE_HOME__/hooks/gate.sh"}]}]}}\n' > "$REG/broken.json"
broken="$(registration_faults "$REG/broken.json" "$REG/hooks" 2>&1)"
case "$broken" in
  *"BAD MATCHER 'Edit(' is not a valid pattern"*)
    check "#400 a matcher that is not a valid pattern is reported as such, not judged" ok ;;
  *) check "#400 a matcher that is not a valid pattern is reported as such, not judged" "it answered: [$broken]" ;;
esac
sound="$(registration_faults "$REG/sound.json" "$REG/hooks" 2>&1)"
sound_rc=$?
[ -z "$sound" ] && [ "$sound_rc" -eq 0 ] \
  && check "#400 a settings file registering each hook once, where it belongs, reports nothing" ok \
  || check "#400 a settings file registering each hook once, where it belongs, reports nothing" "it answered: [$sound], exit $sound_rc"

# EXTRA (claude-config#413). A hook declaring a PATTERN, as the Playwright gate does, is judged by
# the same line: registered under that pattern is right, and the same group widened to Edit, or a
# second registration under the other tool event, is not.
printf '#!/usr/bin/env bash\n#\n# pwfix.sh\n# Claude Code PreToolUse(mcp__pw__.*|mcp__other_pw__.*) hook: a fixture.\n' > "$REG/hooks/pwfix.sh"
cat > "$REG/extra.json" <<'JSON'
{"hooks": {"PreToolUse": [
  {"matcher": "Bash", "hooks": [{"type": "command", "command": "__CLAUDE_HOME__/hooks/gate.sh"}]},
  {"matcher": "Edit|Write", "hooks": [{"type": "command", "command": "__CLAUDE_HOME__/hooks/gate.sh"}]},
  {"matcher": "mcp__pw__.*|mcp__other_pw__.*|Edit", "hooks": [{"type": "command", "command": "__CLAUDE_HOME__/hooks/pwfix.sh"}]}
 ],
 "PostToolUse": [
  {"matcher": "Bash", "hooks": [{"type": "command", "command": "__CLAUDE_HOME__/hooks/gate.sh"}]}
]}}
JSON
extra="$(registration_faults "$REG/extra.json" "$REG/hooks" 2>&1)"
extra_rc=$?
case "$extra" in
  *"EXTRA gate.sh declares PreToolUse(Bash|Edit) and is also run for Write"*)
    check "#413 a hook also run for a tool its header does not declare is reported" ok ;;
  *) check "#413 a hook also run for a tool its header does not declare is reported" "it answered: [$extra]" ;;
esac
case "$extra" in
  *"EXTRA gate.sh declares PreToolUse(Bash|Edit) and is also run under PostToolUse for Bash"*)
    check "#413 a hook also run under the other tool event is reported" ok ;;
  *) check "#413 a hook also run under the other tool event is reported" "it answered: [$extra]" ;;
esac
# A hook may declare BOTH tool events, one header line each (claude-config#647: the payload write
# gate refuses before a Bash call and reports after it). Wired exactly as declared it is clean, and
# a tool outside either declaration is still EXTRA.
printf '#!/usr/bin/env bash\n#\n# both.sh\n# Claude Code PreToolUse(Bash|Edit) hook: a fixture.\n# Claude Code PostToolUse(Bash) hook: and after.\n' > "$REG/hooks/both.sh"
cat > "$REG/both.json" <<'JSON'
{"hooks": {"PreToolUse": [
  {"matcher": "Bash", "hooks": [{"type": "command", "command": "__CLAUDE_HOME__/hooks/both.sh"}]},
  {"matcher": "Edit", "hooks": [{"type": "command", "command": "__CLAUDE_HOME__/hooks/both.sh"}]}
 ],
 "PostToolUse": [
  {"matcher": "Bash|Write", "hooks": [{"type": "command", "command": "__CLAUDE_HOME__/hooks/both.sh"}]}
]}}
JSON
both="$(registration_faults "$REG/both.json" "$REG/hooks" 2>&1 | grep 'both\.sh' || true)"
case "$both" in
  *"EXTRA both.sh declares PostToolUse(Bash) and is also run for Write"*) check "#647 a hook declaring two events is held to each" ok ;;
  *) check "#647 a hook declaring two events is held to each" "it answered: [$both]" ;;
esac
case "$both" in
  *"under PostToolUse"*|*UNWIRED*|*"run for Edit"*|*"run for Bash"*) check "#647 and what it does declare under either event is not reported" "it answered: [$both]" ;;
  *) check "#647 and what it does declare under either event is not reported" ok ;;
esac
# The two events that end a call another way, a failure and a refusal, are held to the header the
# same way (claude-config#3253: the payload write gate is registered under both). A header naming
# one and settings not running it for a tool it names is UNWIRED; one run for a tool it does not
# name is EXTRA; and a hook whose header never names the event is EXTRA when it is run under it.
printf '#!/usr/bin/env bash\n#\n# ends.sh\n# Claude Code PostToolUseFailure(Bash|Monitor) hook: a fixture.\n# Claude Code PermissionDenied(Bash|Monitor) hook: and refused.\n' > "$REG/hooks/ends.sh"
printf '#!/usr/bin/env bash\n#\n# preonly.sh\n# Claude Code PreToolUse(Bash) hook: a fixture.\n' > "$REG/hooks/preonly.sh"
cat > "$REG/ends.json" <<'JSON'
{"hooks": {"PreToolUse": [
  {"matcher": "Bash", "hooks": [{"type": "command", "command": "__CLAUDE_HOME__/hooks/preonly.sh"}]}
 ],
 "PostToolUseFailure": [
  {"matcher": "Bash|Edit", "hooks": [{"type": "command", "command": "__CLAUDE_HOME__/hooks/ends.sh"}]},
  {"matcher": "Bash", "hooks": [{"type": "command", "command": "__CLAUDE_HOME__/hooks/preonly.sh"}]}
 ],
 "PermissionDenied": [
  {"matcher": "Bash", "hooks": [{"type": "command", "command": "__CLAUDE_HOME__/hooks/ends.sh"}]},
  {"matcher": "Bash", "hooks": [{"type": "command", "command": "__CLAUDE_HOME__/hooks/preonly.sh"}]}
]}}
JSON
ends="$(registration_faults "$REG/ends.json" "$REG/hooks" 2>&1 | grep 'ends\.sh\|preonly\.sh' || true)"
case "$ends" in
  *"UNWIRED ends.sh declares PermissionDenied(Bash|Monitor) and is not run for Monitor"*) check "#3253 a hook declaring PermissionDenied and not run for a tool it names is reported" ok ;;
  *) check "#3253 a hook declaring PermissionDenied and not run for a tool it names is reported" "it answered: [$ends]" ;;
esac
case "$ends" in
  *"EXTRA preonly.sh declares PreToolUse(Bash) and is also run under PermissionDenied for Bash"*) check "#3253 a hook run under PermissionDenied that its header never names is reported" ok ;;
  *) check "#3253 a hook run under PermissionDenied that its header never names is reported" "it answered: [$ends]" ;;
esac
case "$ends" in
  *"UNWIRED ends.sh declares PostToolUseFailure(Bash|Monitor) and is not run for Monitor"*) check "#3253 a hook declaring PostToolUseFailure and not run for a tool it names is reported" ok ;;
  *) check "#3253 a hook declaring PostToolUseFailure and not run for a tool it names is reported" "it answered: [$ends]" ;;
esac
case "$ends" in
  *"EXTRA ends.sh declares PostToolUseFailure(Bash|Monitor) and is also run for Edit"*) check "#3253 a hook run under PostToolUseFailure for a tool it does not name is reported" ok ;;
  *) check "#3253 a hook run under PostToolUseFailure for a tool it does not name is reported" "it answered: [$ends]" ;;
esac
case "$ends" in
  *"EXTRA preonly.sh declares PreToolUse(Bash) and is also run under PostToolUseFailure for Bash"*) check "#3253 a hook run under PostToolUseFailure that its header never names is reported" ok ;;
  *) check "#3253 a hook run under PostToolUseFailure that its header never names is reported" "it answered: [$ends]" ;;
esac
case "$extra" in
  *"EXTRA pwfix.sh declares PreToolUse(mcp__pw__.*|mcp__other_pw__.*) and is also run for Edit"*)
    check "#413 a hook declaring a pattern, widened to another tool, is reported" ok ;;
  *) check "#413 a hook declaring a pattern, widened to another tool, is reported" "it answered: [$extra]" ;;
esac
case "$extra" in
  *"UNWIRED pwfix"*|*"for mcp__"*) check "#413 and the patterns it does declare are not reported" "it answered: [$extra]" ;;
  *) check "#413 and the patterns it does declare are not reported" ok ;;
esac
[ "$extra_rc" -eq 1 ] \
  && check "#413 faults are answered with exit 1, so a caller can tell them from a clean file" ok \
  || check "#413 faults are answered with exit 1, so a caller can tell them from a clean file" "exit $extra_rc"
registration_faults "$REG/missing.json" "$REG/hooks" >/dev/null 2>&1
missing_rc=$?
[ "$missing_rc" -ne 0 ] && [ "$missing_rc" -ne 1 ] \
  && check "#413 a settings file that cannot be read is neither clean nor faulty" ok \
  || check "#413 a settings file that cannot be read is neither clean nor faulty" "exit $missing_rc"

# UNMATCHABLE IF (claude-config#3035). rtk-rewrite.sh was registered with
# `if: "Bash(git *)|Bash(npm *)|..."`, and Claude Code 2.1.325 matches no command against an `if`
# holding a `|`: a headless run with a debug file logged "Skipping hook due to if condition ... not
# matching" for `git status` against that list, against a two rule list either way round, and
# against `Bash(git *|npm *)`, while `Bash(git *)`, `Bash(git:*)` and `Bash(git status)` each ran.
# So rtk rewrote nothing and every suite stayed green, because each runs the hook directly (L3).
# What Claude Code matches cannot be asked offline, so this holds the settings to the shape that was
# measured to run: one permission rule per `if`, and a hook that must cover several commands
# registered once per rule.
CONDS="$TMPROOT/conditions"; mkdir -p "$CONDS/hooks"
printf '#!/usr/bin/env bash\n# rw.sh: a fixture with no header, so only its conditions are judged.\n' > "$CONDS/hooks/rw.sh"
cat > "$CONDS/piped.json" <<'JSON'
{"hooks": {"PreToolUse": [
  {"matcher": "Bash", "hooks": [
    {"type": "command", "command": "__CLAUDE_HOME__/hooks/rw.sh", "if": "Bash(git *)|Bash(npm *)"},
    {"type": "command", "command": "__CLAUDE_HOME__/hooks/quiet.sh", "if": "Bash(git *|npm *)"}
  ]}
]}}
JSON
cat > "$CONDS/split.json" <<'JSON'
{"hooks": {"PreToolUse": [
  {"matcher": "Bash", "hooks": [
    {"type": "command", "command": "__CLAUDE_HOME__/hooks/rw.sh", "if": "Bash(git *)"},
    {"type": "command", "command": "__CLAUDE_HOME__/hooks/rw.sh", "if": "Bash(npm:*)"}
  ]},
  {"matcher": "Edit", "hooks": [
    {"type": "command", "command": "__CLAUDE_HOME__/hooks/quiet.sh", "if": "Edit(*.md)"}
  ]}
]}}
JSON
piped="$(registration_faults "$CONDS/piped.json" "$CONDS/hooks" 2>&1)"
piped_rc=$?
case "$piped" in
  *"UNMATCHABLE IF PreToolUse rw.sh if='Bash(git *)|Bash(npm *)'"*)
    check "#3035 an if listing several rules joined by | is reported" ok ;;
  *) check "#3035 an if listing several rules joined by | is reported" "it answered: [$piped]" ;;
esac
case "$piped" in
  *"UNMATCHABLE IF PreToolUse quiet.sh if='Bash(git *|npm *)'"*)
    check "#3035 an if with a | inside one rule is reported" ok ;;
  *) check "#3035 an if with a | inside one rule is reported" "it answered: [$piped]" ;;
esac
[ "$piped_rc" -eq 1 ] \
  && check "#3035 an unmatchable if is a fault, exit 1" ok \
  || check "#3035 an unmatchable if is a fault, exit 1" "exit $piped_rc"
split="$(registration_faults "$CONDS/split.json" "$CONDS/hooks" 2>&1)"
split_rc=$?
[ -z "$split" ] && [ "$split_rc" -eq 0 ] \
  && check "#3035 one rule per if, the shape measured to run, reports nothing" ok \
  || check "#3035 one rule per if, the shape measured to run, reports nothing" "it answered: [$split], exit $split_rc"

# The question the fault exists for, asked directly: would a registered entry of this hook run for
# this command? Seen to fail on the piped shape, which is what shipped (L1).
runs_for(){ # runs_for <settings file> <hook basename> <command> -> 0 runs, 1 does not, 2 not judged
  python3 "$DIR/lib/hook-registration.py" --runs-for "$1" "$2" "$3"
}
runs_case(){ # runs_case <name> <want rc> <settings> <hook> <command>
  local got
  runs_for "$3" "$4" "$5" >/dev/null 2>&1
  got=$?
  [ "$got" -eq "$2" ] && check "$1" ok || check "$1" "exit $got, wanted $2"
}
runs_case "#3035 the piped shape runs for no command, as Claude Code 2.1.325 measured" 1 "$CONDS/piped.json" rw.sh "git status"
runs_case "#3035 one rule per if runs for a command its rule names" 0 "$CONDS/split.json" rw.sh "git status"
runs_case "#3035 the prefix form with a colon runs for a command it names" 0 "$CONDS/split.json" rw.sh "npm test"
runs_case "#3035 one rule per if does not run for a command no rule names" 1 "$CONDS/split.json" rw.sh "echo git status"
runs_case "#3035 a rule for another tool does not run for a Bash command" 1 "$CONDS/split.json" quiet.sh "git status"
runs_case "#3035 a settings file that cannot be read is not judged" 2 "$CONDS/missing.json" rw.sh "git status"
# Only `*` was measured as a wildcard, so a `?` or `[` in a rule is read as itself, and a matcher
# that is not a valid pattern leaves the question unjudged rather than answered no (L11).
printf '{"hooks": {"PreToolUse": [{"matcher": "Bash", "hooks": [{"type": "command", "command": "__CLAUDE_HOME__/hooks/rw.sh", "if": "Bash(git ?tatus)"}]}]}}\n' > "$CONDS/unmeasured.json"
printf '{"hooks": {"PreToolUse": [{"matcher": "Bash(", "hooks": [{"type": "command", "command": "__CLAUDE_HOME__/hooks/rw.sh", "if": "Bash(git *)"}]}]}}\n' > "$CONDS/badmatcher.json"
runs_case "#3035 a ? in a rule is not taken as a wildcard nobody measured" 1 "$CONDS/unmeasured.json" rw.sh "git status"
runs_case "#3035 a matcher that is not a valid pattern is not judged" 2 "$CONDS/badmatcher.json" rw.sh "git status"
python3 "$DIR/lib/hook-registration.py" --runs-for "$CONDS/split.json" rw.sh >/dev/null 2>"$CONDS/usage.err"
usage_rc=$?
[ "$usage_rc" -eq 2 ] && grep -q -- '--runs-for <settings file> <hook basename> <command>' "$CONDS/usage.err" \
  && check "#3035 a malformed --runs-for is refused with a usage naming that form" ok \
  || check "#3035 a malformed --runs-for is refused with a usage naming that form" "exit $usage_rc, said [$(cat "$CONDS/usage.err")]"

# The real settings: the payload copy inside the checkout, the installed copy once deployed.
. "$DIR/lib/settings-file.sh"
SETTINGS="$(hook_settings_file "$DIR/..")"
if [ -z "$SETTINGS" ]; then
  check "the settings file registering the hooks could be read" "neither settings.hooks.json nor settings.json is in $(cd "$DIR/.." && pwd), so no registration was checked"
else
  real_faults="$(registration_faults "$SETTINGS" "$DIR" 2>&1)"
  real_rc=$?
  if [ "$real_rc" -ne 0 ] && [ "$real_rc" -ne 1 ]; then
    check "the settings file registering the hooks could be read" "$(basename "$SETTINGS") could not be judged (exit $real_rc): $real_faults"
  elif [ "$real_rc" -eq 0 ]; then
    check "every hook is registered once per event and matcher, for exactly the tools its header declares" ok
  else
    check "every hook is registered once per event and matcher, for exactly the tools its header declares" "$(basename "$SETTINGS") says:
$(printf '%s\n' "$real_faults" | sed 's/^/    /')"
  fi
  # rtk saves tokens only on commands its rewrite hook is run for (claude-config#3035), and the
  # commands below are the ones its registration has always named.
  for rtk_sample in "git status" "git commit -m x" "npm test" "ls -la" "cat a.txt" "grep -n x a.txt" "find . -name x"; do
    runs_case "#3035 rtk-rewrite.sh is run for: $rtk_sample" 0 "$SETTINGS" rtk-rewrite.sh "$rtk_sample"
  done
fi

# ---------------------------------------------------------------------------
# What the hooks PRINT, judged against the shapes Claude Code accepts (claude-config#478).
#
# post-compact.sh printed a hookSpecificOutput block naming no event, so the platform refused the
# whole payload and the project rules it exists to restore never reached a compacted session. Its
# own suite passed throughout: it read the words in the output and nothing compared the output
# against what the platform takes (L3). The same object is copied from hook to hook, so the
# question is asked of every hook here, in lib/hook-output.py, which also serves the suites that
# judge one hook's real stdout (L41, L613).
# ---------------------------------------------------------------------------
output_faults(){ # output_faults <settings file> <hooks dir> -> one fault per line
  python3 "$DIR/lib/hook-output.py" "$1" "$2"
}

OUT="$TMPROOT/output"; mkdir -p "$OUT/hooks"
printf '#!/usr/bin/env bash\nprintf %s\n' "'{\"hookSpecificOutput\": {\"additionalContext\": \"x\"}}'" > "$OUT/hooks/nameless.sh"
printf '#!/usr/bin/env bash\nprintf %s\n' "'{\"hookSpecificOutput\": {\"hookEventName\": \"PostCompact\", \"additionalContext\": \"x\"}}'" > "$OUT/hooks/stranger.sh"
printf '#!/usr/bin/env bash\nprintf %s\n' "'{\"hookSpecificOutput\": {\"hookEventName\": \"SessionStart\", \"permissionDecision\": \"deny\"}}'" > "$OUT/hooks/wrongfield.sh"
printf '#!/usr/bin/env bash\nprintf %s\n' "'{\"hookSpecificOutput\": {\"hookEventName\": \"UserPromptSubmit\", \"additionalContext\": \"x\"}}'" > "$OUT/hooks/misplaced.sh"
printf '#!/usr/bin/env bash\nprintf %s\n' "'{\"hookSpecificOutput\": {\"hookEventName\": \"PreToolUse\", \"additionalContext\": \"x\"}}'" > "$OUT/hooks/sound.sh"
# A nested object's own keys belong to a different shape: judging them at the top level would
# report this correct hook, which is how a guard trained on one example accuses the rest (L104).
printf '#!/usr/bin/env bash\nprintf %s\n' "'{\"hookSpecificOutput\": {\"hookEventName\": \"PermissionRequest\", \"decision\": {\"behavior\": \"allow\"}}}'" > "$OUT/hooks/nested.sh"
# The settings name the caller, and the caller runs the helper: gh_issue_scan.py is reached that
# way in the real tree, so a resolver stopping at the settings would call it unregistered (L96).
printf '#!/usr/bin/env bash\npython3 "$HERE/helper.py"\n' > "$OUT/hooks/caller.sh"
printf '#!/usr/bin/env python3\nprint({"hookSpecificOutput": {"hookEventName": "PreToolUse", "additionalContext": "x"}})\n' > "$OUT/hooks/helper.py"
# Two hops, named so the files are read in the opposite order to the calls: zcaller.sh runs mmid.sh,
# which runs adeep.py, so the event reaches adeep.py only on a second pass over the pairs. And a
# hook named only inside longer names (x-lone.py, lone.py_old, lone.pyc) is not reached by the hook
# naming those.
printf '#!/usr/bin/env bash\nbash "$HERE/mmid.sh"\n' > "$OUT/hooks/zcaller.sh"
printf '#!/usr/bin/env bash\npython3 "$HERE/adeep.py"\n' > "$OUT/hooks/mmid.sh"
printf '#!/usr/bin/env python3\nprint({"hookSpecificOutput": {"hookEventName": "PreToolUse", "additionalContext": "x"}})\n' > "$OUT/hooks/adeep.py"
printf '#!/usr/bin/env bash\npython3 "$HERE/x-lone.py"\ncp "$HERE/lone.py_old" "$HERE/lone.pyc"\n' > "$OUT/hooks/sfx.sh"
printf '#!/usr/bin/env python3\nprint({"hookSpecificOutput": {"hookEventName": "PreToolUse", "additionalContext": "x"}})\n' > "$OUT/hooks/lone.py"
cat > "$OUT/settings.json" <<'JSON'
{"hooks": {"PreToolUse": [
  {"matcher": "Bash", "hooks": [
    {"type": "command", "command": "__CLAUDE_HOME__/hooks/zcaller.sh"},
    {"type": "command", "command": "__CLAUDE_HOME__/hooks/sfx.sh"},
    {"type": "command", "command": "__CLAUDE_HOME__/hooks/nameless.sh"},
    {"type": "command", "command": "__CLAUDE_HOME__/hooks/stranger.sh"},
    {"type": "command", "command": "__CLAUDE_HOME__/hooks/misplaced.sh"},
    {"type": "command", "command": "__CLAUDE_HOME__/hooks/sound.sh"},
    {"type": "command", "command": "__CLAUDE_HOME__/hooks/caller.sh"}
  ]}
],
 "SessionStart": [
  {"matcher": "compact", "hooks": [{"type": "command", "command": "__CLAUDE_HOME__/hooks/wrongfield.sh"}]}
],
 "PermissionRequest": [
  {"hooks": [{"type": "command", "command": "__CLAUDE_HOME__/hooks/nested.sh"}]}
]}}
JSON
printed="$(output_faults "$OUT/settings.json" "$OUT/hooks" 2>&1)"
printed_rc=$?
case "$printed" in
  *"NO EVENT NAME nameless.sh"*) check "#478 a hook printing hookSpecificOutput with no hookEventName is reported" ok ;;
  *) check "#478 a hook printing hookSpecificOutput with no hookEventName is reported" "it answered: [$printed]" ;;
esac
case "$printed" in
  *"UNKNOWN EVENT stranger.sh names PostCompact"*) check "#478 an event the platform takes no hookSpecificOutput from is reported" ok ;;
  *) check "#478 an event the platform takes no hookSpecificOutput from is reported" "it answered: [$printed]" ;;
esac
case "$printed" in
  *"WRONG CHANNEL wrongfield.sh names SessionStart and carries permissionDecision"*) check "#478 a field the named event does not take is reported" ok ;;
  *) check "#478 a field the named event does not take is reported" "it answered: [$printed]" ;;
esac
case "$printed" in
  *"MISREGISTERED misplaced.sh names UserPromptSubmit and the settings run it under PreToolUse"*) check "#478 a hook naming one event and registered under another is reported" ok ;;
  *) check "#478 a hook naming one event and registered under another is reported" "it answered: [$printed]" ;;
esac
# The half that says the scan can also stay quiet. A guard reported as catching everything has not
# been shown to distinguish anything (L104, L1).
case "$printed" in
  *sound.sh*) check "#478 a hook whose output matches where it is registered is not reported" "it answered: [$printed]" ;;
  *) check "#478 a hook whose output matches where it is registered is not reported" ok ;;
esac
case "$printed" in
  *nested.sh*) check "#478 the keys of a nested object are not judged as the block's own" "it answered: [$printed]" ;;
  *) check "#478 the keys of a nested object are not judged as the block's own" ok ;;
esac
case "$printed" in
  *helper.py*) check "#478 a hook reached through the hook the settings name is not called unregistered" "it answered: [$printed]" ;;
  *) check "#478 a hook reached through the hook the settings name is not called unregistered" ok ;;
esac
case "$printed" in
  *adeep.py*) check "#4519 a hook reached through two hooks, read in the opposite order, is not called unregistered" "it answered: [$printed]" ;;
  *) check "#4519 a hook reached through two hooks, read in the opposite order, is not called unregistered" ok ;;
esac
case "$printed" in
  *"UNREGISTERED lone.py"*) check "#4519 a hook named only inside a longer name is not reached through it" ok ;;
  *) check "#4519 a hook named only inside a longer name is not reached through it" "it answered: [$printed]" ;;
esac
[ "$printed_rc" -eq 1 ] \
  && check "#478 faults are answered with exit 1" ok \
  || check "#478 faults are answered with exit 1" "exit $printed_rc"

# lib/hook-notice.sh builds the object for a hook from the event the hook names in its call
# (claude-config#1906), so the event is judged at the call, and the builder's own object, whose event
# is a placeholder it fills in, is not reported as nameless.
CALLS="$TMPROOT/output-calls"; mkdir -p "$CALLS/hooks/lib"
printf '#!/usr/bin/env bash\nhook_notice_json() {\n  printf %s "$1" "$2"\n}\n' "'{\"systemMessage\": \"%s\", \"hookSpecificOutput\": {\"hookEventName\": \"%s\", \"additionalContext\": \"x\"}}'" > "$CALLS/hooks/lib/hook-notice.sh"
printf '#!/usr/bin/env bash\nhook_allow_notice "a notice naming PostToolUse in its words" PreToolUse\n' > "$CALLS/hooks/callsound.sh"
printf '#!/usr/bin/env bash\nhook_allow_notice "x" PostCompact\n' > "$CALLS/hooks/callstranger.sh"
printf '#!/usr/bin/env bash\nhook_notice_json "$(printf "%%s" "x")" \\\n  UserPromptSubmit \\\n  "context"\n' > "$CALLS/hooks/callmisplaced.sh"
cat > "$CALLS/settings.json" <<'JSON'
{"hooks": {"PreToolUse": [
  {"matcher": "Bash", "hooks": [
    {"type": "command", "command": "__CLAUDE_HOME__/hooks/callsound.sh"},
    {"type": "command", "command": "__CLAUDE_HOME__/hooks/callstranger.sh"},
    {"type": "command", "command": "__CLAUDE_HOME__/hooks/callmisplaced.sh"}
  ]}
]}}
JSON
called="$(output_faults "$CALLS/settings.json" "$CALLS/hooks" 2>&1)"
case "$called" in
  *"UNKNOWN EVENT callstranger.sh names PostCompact"*) check "#1906 a call naming an event that takes no hookSpecificOutput is reported" ok ;;
  *) check "#1906 a call naming an event that takes no hookSpecificOutput is reported" "it answered: [$called]" ;;
esac
case "$called" in
  *"MISREGISTERED callmisplaced.sh names UserPromptSubmit and the settings run it under PreToolUse"*) check "#1906 a call whose event, on a continuation line, is not where the hook runs is reported" ok ;;
  *) check "#1906 a call whose event, on a continuation line, is not where the hook runs is reported" "it answered: [$called]" ;;
esac
case "$called" in
  *callsound.sh*) check "#1906 a call naming the event its hook runs under is not reported, an event named inside its words included" "it answered: [$called]" ;;
  *) check "#1906 a call naming the event its hook runs under is not reported, an event named inside its words included" ok ;;
esac
case "$called" in
  *"hook-notice.sh"*) check "#1906 the builder, whose event is the placeholder its callers fill, is not reported" "it answered: [$called]" ;;
  *) check "#1906 the builder, whose event is the placeholder its callers fill, is not reported" ok ;;
esac
# A tree with nothing to judge is not a clean tree, and a caller has to be able to tell them
# apart, or a scan that read nothing reports every hook sound (L98).
EMPTY="$TMPROOT/output-empty"; mkdir -p "$EMPTY/hooks"
printf '#!/usr/bin/env bash\necho nothing to say\n' > "$EMPTY/hooks/quiet.sh"
cp "$OUT/settings.json" "$EMPTY/settings.json"
output_faults "$EMPTY/settings.json" "$EMPTY/hooks" >/dev/null 2>&1
empty_rc=$?
[ "$empty_rc" -ne 0 ] && [ "$empty_rc" -ne 1 ] \
  && check "#478 a tree where nothing prints a payload is neither clean nor faulty" ok \
  || check "#478 a tree where nothing prints a payload is neither clean nor faulty" "exit $empty_rc"

# The same table, asked of ONE hook's real stdout, which is how each hook's own suite checks the
# answer it just produced.
judged="$(printf '%s' '{"hookSpecificOutput": {"additionalContext": "x"}}' | python3 "$DIR/lib/hook-output.py" --payload 2>&1)"
judged_rc=$?
case "$judged" in
  *'missing required field "hookEventName"'*) check "#478 one payload with no event name is refused, in the platform's own words" ok ;;
  *) check "#478 one payload with no event name is refused, in the platform's own words" "it answered: [$judged] exit $judged_rc" ;;
esac
printf '%s' '{"hookSpecificOutput": {"hookEventName": "SessionStart", "additionalContext": "x"}}' | python3 "$DIR/lib/hook-output.py" --payload >/dev/null 2>&1
good_rc=$?
[ "$good_rc" -eq 0 ] \
  && check "#478 a payload the platform accepts is answered with exit 0" ok \
  || check "#478 a payload the platform accepts is answered with exit 0" "exit $good_rc"
printf '' | python3 "$DIR/lib/hook-output.py" --payload >/dev/null 2>&1
nothing_rc=$?
[ "$nothing_rc" -ne 0 ] && [ "$nothing_rc" -ne 1 ] \
  && check "#478 an empty payload is neither accepted nor refused" ok \
  || check "#478 an empty payload is neither accepted nor refused" "exit $nothing_rc"

# The real tree.
if [ -n "$SETTINGS" ]; then
  real_printed="$(output_faults "$SETTINGS" "$DIR" 2>&1)"
  real_printed_rc=$?
  if [ "$real_printed_rc" -ne 0 ] && [ "$real_printed_rc" -ne 1 ]; then
    check "every hook prints a payload Claude Code accepts, for the event it is registered under" "the tree could not be judged (exit $real_printed_rc): $real_printed"
  elif [ "$real_printed_rc" -eq 0 ]; then
    check "every hook prints a payload Claude Code accepts, for the event it is registered under" ok
  else
    check "every hook prints a payload Claude Code accepts, for the event it is registered under" "$(printf '%s\n' "$real_printed" | sed 's/^/    /')"
  fi
fi

echo "test-hook-coverage: $n_now hook(s) named by no suite, baseline says $n_base."
echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
