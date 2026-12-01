#!/usr/bin/env bash
# A whole tree scan: a send touching these paths runs this suite (claude-config#809).
# send-gate: scans hooks/
#
# test-two-base-readings.sh: where the code that judges a push under each reading of its base
# lives (lib/two-base-readings.sh, claude-config#3906), and that every hook using it loads it.
#
# The merge helper (lib/merge-when-ready.sh) is a script a session runs, so the Slack drafts gate
# reads every command in it and in everything it sources before it lets the helper run, within a
# budget of steps that test-slack-drafts-only-gate.sh holds. lib/push-scope.sh is in that walk.
# The two readings code is used by the hooks that judge a push and never by the merge helper, so
# it lives in a file of its own that nothing in the walk sources. Held here:
#   1. Nothing the merge helper sources names lib/two-base-readings.sh, and no function that file
#      defines is defined in or called from anything the merge helper sources.
#   2. Every hook that calls one of its functions, itself or through a library it sources, sources
#      it. Which hooks those are is derived from the tree.
#   3. Each of those hooks, run with the file missing, with a copy of it that loads and defines
#      nothing, or with a copy cut where ps_base_readings ends, names the file. One registered to
#      block refuses the push, also where it lets a push through with lib/push-scope.sh missing;
#      any other answers as it answers with lib/push-scope.sh missing. Each asks, on the line
#      that sources the file, for the last function the file defines.
# The step budget itself is not measured here.
set -u
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# Its own wall clock, and whatever it starts stopped with it however it ends (claude-config#465).
. "$DIR/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?
# Loaded from beside this file, before DIR can point elsewhere: the lookup is the suite's own tool,
# not part of the copy under test, and a gate reading this file can only follow a path it can work out.
. "$DIR/lib/settings-file.sh" 2>/dev/null || {
  echo "FAIL: $(basename "$0"): lib/settings-file.sh is missing, so the hooks registered to block cannot be read."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
# TWO_READINGS_HOOKS points the whole suite at another copy of the hooks folder.
DIR="${TWO_READINGS_HOOKS:-$DIR}"
TWO=two-base-readings.sh
pass=0; fail=0
ok() { pass=$((pass+1)); }
no() { fail=$((fail+1)); echo "FAIL: $1" | sed '2,$s/^/  /'; }
finish() {
  echo
  echo "passed: $pass, failed: $fail"
  printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
  [ "$fail" -eq 0 ]; exit
}

# Named apart from the library: a hook's message can hold this folder's path, and section 3 looks
# for the library's name in what a hook said.
T="$(mktemp -d "${TMPDIR:-/tmp}/readings-suite.XXXXXXXX")" || exit 1
case "${T%/}" in ''|/|"${HOME%/}") echo "refusing to run: throwaway directory came back as '$T'" >&2; exit 2 ;; esac
trap 'rm -rf "$T"' EXIT

# code_of <file>: the file with its comments taken out and its line numbers kept. A line that is a
# comment becomes an empty line, and a comment after code is cut where a # follows a space outside
# quotes (quotes are read one line at a time, which is enough for the files read here).
code_of() {
  awk '
    /^[[:space:]]*#/ { print ""; next }
    !/[[:space:]]#/ { print; next }
    {
      out = ""; q = ""; n = length($0)
      for (i = 1; i <= n; i++) {
        c = substr($0, i, 1)
        if (q == "") {
          if (c == "#" && substr($0, i - 1, 1) ~ /[[:space:]]/) break
          if (c == "\"" || c == "\047") q = c
          else if (c == "\\") { out = out c; i++; c = substr($0, i, 1) }
        } else if (q == "\"" && c == "\\") { out = out c; i++; c = substr($0, i, 1) }
        else if (c == q) q = ""
        out = out c
      }
      print out
    }' "$1"
}
# sourced_by <code file>: the libraries under lib/ its source lines name, one a line.
sourced_by() {
  local n
  grep -o -E '(^|[;{&|(!]|[[:space:]])(\.|source)[[:space:]]+"?[^[:space:]";]*/[A-Za-z0-9_.-]+\.sh' "$1" 2>/dev/null \
    | sed -E 's#.*/##' | sort -u | while IFS= read -r n; do
      [ -f "$DIR/lib/$n" ] && printf '%s\n' "$n"
    done
  return 0
}
# loaded_by <hook or lib/library>: every library it sources, directly or through another, as one
# line of names with a space on each side.
loaded_by() {
  local seen=" " todo n m
  todo="$(cat "$T/src/${1//\//__}" 2>/dev/null)"
  while [ -n "$todo" ]; do
    n="${todo%%$'\n'*}"
    if [ "$n" = "$todo" ]; then todo=""; else todo="${todo#*$'\n'}"; fi
    [ -n "$n" ] || continue
    case "$seen" in *" $n "*) continue ;; esac
    seen="$seen$n "
    m="$(cat "$T/src/lib__$n" 2>/dev/null)"
    [ -z "$m" ] || todo="$todo"$'\n'"$m"
  done
  printf '%s' "$seen"
}

echo "two base readings: where the code lives"
if [ ! -f "$DIR/lib/$TWO" ]; then
  no "lib/$TWO is not in $DIR/lib, so there is nothing to hold: the rows on who may and who must source it were not run"
  finish
fi

mkdir -p "$T/code" "$T/src"
HOOKS=""
for f in "$DIR"/*.sh "$DIR"/lib/*.sh; do
  rel="${f#"$DIR"/}"
  case "${rel##*/}" in test-*|test_*) continue ;; esac
  code_of "$f" > "$T/code/${rel//\//__}"
  sourced_by "$T/code/${rel//\//__}" > "$T/src/${rel//\//__}"
  case "$rel" in lib/*) ;; *) HOOKS="$HOOKS $rel" ;; esac
done

# The functions the file defines, and a pattern that finds any of them named as a word.
NAMES="$(sed -n -E 's/^([A-Za-z_][A-Za-z0-9_]*)\(\).*/\1/p' "$DIR/lib/$TWO" | tr '\n' ' ')"
case " $NAMES" in
  *" ps_base_readings "*) ok ;;
  *) no "lib/$TWO does not define ps_base_readings: it defines [$NAMES]"; finish ;;
esac
WORD="(^|[^A-Za-z0-9_])($(printf '%s' "${NAMES% }" | tr ' ' '|'))([^A-Za-z0-9_]|\$)"
# names_in <hook or lib/library>: the lines of its code naming one of them, as "line:text".
names_in() { grep -n -E "$WORD" "$T/code/${1//\//__}" 2>/dev/null | cut -c1-160; }

# ---- 1. nothing the merge helper sources reaches the file ----
WALK="$(loaded_by lib/merge-when-ready.sh)"
for want in merge-target.sh push-scope.sh; do
  case "$WALK" in
    *" $want "*) ok ;;
    *) no "the walk from lib/merge-when-ready.sh did not reach lib/$want, which the merge helper sources, so the rows below read too little: it reached [$WALK]" ;;
  esac
done
for n in merge-when-ready.sh $WALK; do
  hit="$(grep -n -F "$TWO" "$T/code/lib__$n" 2>/dev/null | cut -c1-160)"
  [ -z "$hit" ] && ok || no "lib/$n, which the merge helper sources, names lib/$TWO, so the Slack drafts gate reads that file too each time a session runs the merge helper:
$hit"
  hit="$(names_in "lib/$n")"
  [ -z "$hit" ] && ok || no "lib/$n, which the merge helper sources, defines or calls a function of lib/$TWO, which it does not load:
$hit"
done

# ---- 2. every hook that uses the file sources it ----
USERS=""; THROUGH=""
for h in $HOOKS; do
  libs="$(loaded_by "$h")"
  via=""
  [ -z "$(names_in "$h")" ] || via="$h"
  for n in $libs; do
    [ "$n" != "$TWO" ] || continue
    # A library the merge helper sources that names one has failed by name in section 1, and
    # would fail here once more for every hook that sources it.
    case "$WALK" in *" $n "*) continue ;; esac
    [ -z "$(names_in "lib/$n")" ] || { via="${via:+$via and }lib/$n"; THROUGH="$THROUGH $n"; }
  done
  [ -n "$via" ] || continue
  USERS="$USERS $h"
  case "$libs" in
    *" $TWO "*) ok ;;
    *) no "$h does not source lib/$TWO and uses its functions (in $via), so the first call of one is a command the shell cannot find, and the hook goes on past it as if the call had answered" ;;
  esac
done
# The derivation is only a check while it finds a caller known by hand, and a library that calls.
case " $USERS " in *" simplify-before-push.sh "*) ok ;; *) no "the derivation does not find simplify-before-push.sh, which calls ps_base_readings: it found [$USERS]" ;; esac
case " $THROUGH " in *" push-changes.sh "*) ok ;; *) no "the derivation does not find lib/push-changes.sh, which writes its record through ps_keep: it found [$THROUGH]" ;; esac

# ---- 3. with the file missing or hollow, a gate refuses the push and any other hook answers as with lib/push-scope.sh missing ----
# The hooks are copied beside a lib folder that lacks lib/push-scope.sh, and beside one that lacks
# this file. A hook is handed a push and names the library it could not load under both. One
# registered to block must refuse with this file missing; any other must end the same way under
# both.
#
# A further copy holds a file of that name that loads and defines nothing, as a copy cut short
# would. A hook that only asked whether the file loaded would reach its first call into it, end
# that call on a command the shell cannot find, and go on under one reading with nothing said.
mkdir -p "$T/gone-two/lib" "$T/gone-scope/lib" "$T/hollow-two/lib" "$T/cut-two/lib" "$T/cwd" "$T/home"
for f in "$DIR"/lib/*; do
  n="${f##*/}"
  [ "$n" = "$TWO" ] || ln -s "$f" "$T/gone-two/lib/$n"
  [ "$n" = "$TWO" ] || ln -s "$f" "$T/hollow-two/lib/$n"
  [ "$n" = "$TWO" ] || ln -s "$f" "$T/cut-two/lib/$n"
  [ "$n" = push-scope.sh ] || ln -s "$f" "$T/gone-scope/lib/$n"
done
printf '%s\n' '# functions only, and none of them here' > "$T/hollow-two/lib/$TWO"
# One more copy is the file itself cut where ps_base_readings ends: it loads, it defines the
# function every hook calls, and it lacks what the file defines below that, which that function
# calls. A hook that asked only for the function it calls would take such a copy for the file, so
# each asks for the last function the file defines, whichever that is.
LAST="$(sed -n 's/^\([a-z_][a-z_0-9]*\)() *{.*$/\1/p' "$DIR/lib/$TWO" | tail -n 1)"
awk '{ print } /^ps_base_readings\(\) *\{/ { seen = 1 } seen && /^\}$/ { exit }' "$DIR/lib/$TWO" > "$T/cut-two/lib/$TWO"
# Asked in a shell of its own, by a script written here and handed the copy and the function's
# name in the environment: a session can only run this suite when every file it sources is one
# the Slack drafts gate can find.
printf '%s\n' '. "$CUT_COPY" 2>/dev/null || exit 0' \
  'declare -F ps_base_readings >/dev/null && printf "the call"' \
  'declare -F "$CUT_LAST" >/dev/null && printf " and the last"' \
  'exit 0' > "$T/cut-holds.sh"
cut_holds="$(CUT_COPY="$T/cut-two/lib/$TWO" CUT_LAST="${LAST:-none}" bash "$T/cut-holds.sh")"
case "${LAST:-ps_base_readings}:$cut_holds" in
  ps_base_readings:*) no "lib/$TWO defines nothing after ps_base_readings (its last function reads as \"$LAST\"), so no copy of it cut there can be told from the file" ;;
  *":the call") ok ;;
  *) no "the copy of lib/$TWO cut where ps_base_readings ends should load, define ps_base_readings and lack the file's last function ($LAST). It holds: ${cut_holds:-nothing}" ;;
esac
PAY='{"session_id":"two-base-readings","cwd":"'"$T/cwd"'","hook_event_name":"PreToolUse","tool_name":"Bash","tool_input":{"command":"git push origin HEAD","description":"push"}}'
answer() {   # <copy> <hook> -> OUT and RC
  OUT="$(cd "$T/cwd" && printf '%s' "$PAY" | HOME="$T/home" bash "$T/$1/$2" 2>&1)"; RC=$?
}
# The hooks registered to block, read from the settings beside the hooks folder. Each of them that
# uses the file refuses a push it cannot judge under each reading, whatever it does with
# lib/push-scope.sh missing: three of them let a push through there, saying so.
SETTINGS="$(hook_settings_file "$DIR/..")" || SETTINGS=""
GATES="$(python3 -c '
import json, sys
for group in json.load(open(sys.argv[1])).get("hooks", {}).get("PreToolUse", []):
    for h in group.get("hooks", []):
        if h.get("onFailure") == "block":
            print(h.get("command", "").rsplit("/", 1)[-1].split()[0])
' "$SETTINGS" 2>/dev/null | tr '\n' ' ')"
for known in check-style-guide.sh require-tests-before-push.sh simplify-before-push.sh check-public-assets.sh; do
  case " $GATES" in
    *" $known "*) ok ;;
    *) no "the settings beside $DIR do not show $known registered to block, so which hooks must refuse a push with lib/$TWO missing cannot be told: found [$GATES]" ;;
  esac
done
for h in $USERS; do
  cp "$DIR/$h" "$T/gone-two/$h"; cp "$DIR/$h" "$T/gone-scope/$h"
  answer gone-scope "$h"; scope_out="$OUT"; scope_rc="$RC"
  answer gone-two "$h"
  # A hook names a library with or without its ending ("shared push-scope library missing").
  case "$scope_out" in
    *push-scope*) ok ;;
    *) no "$h, handed a push with lib/push-scope.sh missing, did not name it, so there is no answer to hold the other to (exit $scope_rc): $scope_out" ;;
  esac
  want="$scope_rc"; how="end as it does with lib/push-scope.sh missing (exit $scope_rc)"
  case " $GATES" in *" $h "*) want=2; how="refuse the push (exit 2), being registered to block" ;; esac
  case "$RC:$OUT" in
    "$want":*"${TWO%.sh}"*) ok ;;
    *) no "$h, handed a push with lib/$TWO missing, should $how and name the file. It ended with exit $RC: ${OUT:-nothing said}" ;;
  esac
  cp "$DIR/$h" "$T/hollow-two/$h"
  answer hollow-two "$h"
  case "$RC:$OUT" in
    "$want":*"${TWO%.sh}"*) ok ;;
    *) no "$h, handed a push with a lib/$TWO that loads and defines nothing, should $how and name the file. It ended with exit $RC: ${OUT:-nothing said}" ;;
  esac
  asks="$(grep -F "lib/$TWO\"" "$DIR/$h")"
  case "$asks" in
    *"declare -F $LAST >"*) ok ;;
    *) no "$h does not ask for $LAST, the last function lib/$TWO defines, on the line that sources the file, so a copy cut short above that function would load as if it were whole" ;;
  esac
  cp "$DIR/$h" "$T/cut-two/$h"
  answer cut-two "$h"
  case "$RC:$OUT" in
    "$want":*"${TWO%.sh}"*) ok ;;
    *) no "$h, handed a push with a lib/$TWO cut where ps_base_readings ends, should $how and name the file. It ended with exit $RC: ${OUT:-nothing said}" ;;
  esac
done

finish
