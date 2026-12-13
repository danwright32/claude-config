#!/usr/bin/env bash
# Tests for the line that makes a suite's throwaway folder, in the lock suites of
# claude-config#3601: test-pid-lock.sh, test-payload-write-gate-no-pid-lock.sh and
# test-scanners-push-lock-words.sh.
#
# A suite removes its throwaway folder when it ends. So what mktemp answers must be a folder made
# for that suite: an answer that is nothing, the folder the suite was started from or the temporary
# folder itself must stop the suite before it builds or removes anything. No suite can ask that of
# its own first lines, so each is run from here with a stand in for mktemp that answers wrongly for
# that suite's own folder and is the real mktemp for every other call, which is how a suite meets
# the fault: the folder for its records is made, and the one for its files is not.
#
# Everything such a run could remove is a folder of this suite's own. The folder it is started
# from, its home folder and its temporary folder each hold a marker file, and the stand in is on
# PATH for that one run only.
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

pass=0
fail=0
check() { if [[ "$2" == "ok" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 ($2)"; fi; }

REAL_MKTEMP="$(command -v mktemp)"

# What the EXIT trap removes must be a folder made for this suite, never nothing, the folder this
# suite was started from, the root, the home folder or the temporary folder itself: refuse to run
# instead.
FIX="$(mktemp -d "${TMPDIR:-/tmp}/lock-suites-scratch-guard.XXXXXXXX")" || FIX=""
_tmp="${TMPDIR:-/tmp}"
case "${FIX%/}" in
  ''|.|/|"${HOME%/}"|"${_tmp%/}") echo "test-lock-suites-scratch-guard: refusing to run: throwaway directory came back as '$FIX'." >&2; exit 2 ;;
esac
FIX="$(cd "$FIX" && pwd -P)" || exit 2
trap 'rm -rf "$FIX"' EXIT

# The stand in. GUARD_TEMPLATE names the one folder it answers wrongly for, GUARD_ANSWER how, and
# each such call is counted in GUARD_ASKED, so a row is never green on a run mktemp was not asked in.
mkdir -p "$FIX/bin"
cat > "$FIX/bin/mktemp" <<EOF
#!/bin/bash
case "\$*" in
  *"/\$GUARD_TEMPLATE") ;;
  *) exec "$REAL_MKTEMP" "\$@" ;;
esac
echo asked >> "\$GUARD_ASKED"
case "\$GUARD_ANSWER" in
  nothing) exit 0 ;;
  dot) echo .; exit 0 ;;
  tmpdir) printf '%s\n' "\$TMPDIR"; exit 0 ;;
esac
echo "mktemp (stand in): cannot make a folder" >&2
exit 1
EOF
chmod +x "$FIX/bin/mktemp"

START="$FIX/start"; HOME_DIR="$FIX/home"; TMP_DIR="$FIX/tmp"; ASKED="$FIX/asked"
# The name a suite asks mktemp for, read from the suite's own line.
template_of(){   # $1 = the suite's file name
  sed -n 's/^[A-Z]*="\$(mktemp -d "\${TMPDIR:-\/tmp}\/\([^"]*\)")" || [A-Z]*=""$/\1/p' "$DIR/$1"
}
guard_run(){     # $1 = the suite's file name  $2 = its template  $3 = fails|nothing|dot|tmpdir  $4 = how TMPDIR ends, nothing or / -> GOT_OUT, GOT_RC
  rm -rf "$START" "$HOME_DIR" "$TMP_DIR" "$ASKED"
  mkdir -p "$START" "$HOME_DIR" "$TMP_DIR"
  echo keep > "$START/marker"; echo keep > "$HOME_DIR/marker"; echo keep > "$TMP_DIR/marker"
  GOT_RC=0
  GOT_OUT="$(cd "$START" && HOME="$HOME_DIR" TMPDIR="$TMP_DIR$4" GUARD_TEMPLATE="$2" GUARD_ANSWER="$3" GUARD_ASKED="$ASKED" PATH="$FIX/bin:$PATH" bash "$DIR/$1" 2>&1)" || GOT_RC=$?
}
left(){          # -> what the run left of the three folders, in words
  local f said=""
  for f in "$START" "$HOME_DIR" "$TMP_DIR"; do
    [ -f "$f/marker" ] || said="$said ${f##*/}: marker gone;"
  done
  [ "$(ls -A "$START" 2>/dev/null)" = marker ] || said="$said start folder holds: $(ls -A "$START" 2>&1 | tr '\n' ' ');"
  printf '%s' "${said:- nothing removed, nothing added}"
}

for suite in test-pid-lock.sh test-payload-write-gate-no-pid-lock.sh test-scanners-push-lock-words.sh; do
  echo "$suite"
  tmpl="$(template_of "$suite")"
  case "$tmpl" in
    *.XXXXXXXX) check "(fixture) $suite asks mktemp for one throwaway folder, by a name read from its own line" ok ;;
    *) check "(fixture) $suite asks mktemp for one throwaway folder, by a name read from its own line" "read '$tmpl'"; continue ;;
  esac
  for case_ in "fails::mktemp fails for its folder while every other folder can be made" \
               "nothing::mktemp answers nothing" \
               "dot::mktemp answers the folder it was started from" \
               "tmpdir::mktemp answers the temporary folder itself" \
               "tmpdir:/:mktemp answers the temporary folder itself, named with a slash at its end"; do
    answer="${case_%%:*}"; rest="${case_#*:}"; ending="${rest%%:*}"; words="${rest#*:}"
    guard_run "$suite" "$tmpl" "$answer" "$ending"
    asked="$(grep -c . "$ASKED" 2>/dev/null || true)"
    was_left="$(left)"
    row="$suite refuses to run, and removes and builds nothing, when $words"
    case "$GOT_OUT" in *'refusing to run: throwaway directory came back as'*) refused=1 ;; *) refused="" ;; esac
    [ "$GOT_RC" -ne 0 ] && [ -n "$refused" ] && [ "$asked" = 1 ] && [ "$was_left" = " nothing removed, nothing added" ] \
      && check "$row" ok \
      || check "$row" "exit=$GOT_RC, the stand in was asked $asked time(s),$was_left last lines: $(tail -3 <<< "$GOT_OUT" | tr '\n' ' ')"
  done
done

echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
