#!/usr/bin/env bash
# Tests for lib/brace-pair.sh, the one way a hook asks whether a text holds a pair of braces the
# shells expand before any reader loads (claude-config#5178), and for lib/hand-rolled-brace-pair.py,
# the scan that fails on the next hook asking it by hand (L613).
set -uo pipefail

# Its own wall clock, and whatever it starts stopped with it however it ends (claude-config#465).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HELPER="$DIR/lib/brace-pair.sh"
SCAN="$DIR/lib/hand-rolled-brace-pair.py"

pass=0
fail=0
check() { if [[ "$2" == "ok" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 ($2)" | sed '2,$s/^/  /'; fi; }
check_eq() { if [[ "$3" == "$2" ]]; then check "$1" ok; else check "$1" "expected '$2', got '$3'"; fi; }

for f in "$HELPER" "$SCAN" "$DIR/lib/merge-first-words.sh"; do
  if [ ! -f "$f" ]; then
    echo "FAIL: test-brace-pair: ${f#"$DIR"/} is missing beside this suite"
    printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" 1
    exit 1
  fi
done

TMPROOT="$(mktemp -d "${TMPDIR:-/tmp}/brace-pair.XXXXXXXX")" || TMPROOT=""
[ -n "$TMPROOT" ] && [ -d "$TMPROOT" ] || { echo "FAIL: could not make a scratch folder"; printf 'SUITE-RESULT passed=0 failed=1\n'; exit 1; }
trap 'rm -rf "$TMPROOT"' EXIT

# The one line a hook loads the library by, as the library's own header gives it.
LOAD_LINE="$(sed -n 's/^#   \(\. "\$HOOK_DIR\/lib\/brace-pair\.sh" .*\)$/\1/p' "$HELPER")"
case "$LOAD_LINE" in
  '. "$HOOK_DIR/lib/brace-pair.sh" 2>/dev/null || bp_holds_pair() {'*) check "the library's header gives the line a hook loads it by" ok ;;
  *) check "the library's header gives the line a hook loads it by" "read [$LOAD_LINE]" ;;
esac
# probe_in <scratch folder>: a stand in for a hook there. It loads the library from the lib folder
# beside it by the one line, and prints the answer for the text it is handed.
probe_in() {
  mkdir -p "$1/lib"
  printf '%s\n' '#!/usr/bin/env bash' \
    'case "${BASH_SOURCE[0]}" in */*) HOOK_DIR="${BASH_SOURCE[0]%/*}" ;; *) HOOK_DIR=. ;; esac' \
    "$LOAD_LINE" \
    'bp_holds_pair "$1"; echo "$?"' > "$1/probe.sh"
}
# install_in <scratch folder>: the library there, with what it sources (lib/install-hook-libs.py).
install_in() {
  python3 "$DIR/lib/install-hook-libs.py" "$DIR/lib" "$1/lib" brace-pair.sh >/dev/null \
    || check "lib/brace-pair.sh installs into ${1#"$TMPROOT"/}" "install-hook-libs.py refused it"
}
FULL="$TMPROOT/full/probe.sh"
NODEF="$TMPROOT/nodef/probe.sh"
NOLIB="$TMPROOT/nolib/probe.sh"
probe_in "$TMPROOT/full"; install_in "$TMPROOT/full"
probe_in "$TMPROOT/nodef"; install_in "$TMPROOT/nodef"
probe_in "$TMPROOT/nolib"
# payload_of <command>: the command inside a hook payload, as JSON spells it.
payload_of() { python3 -c 'import json,sys; print(json.dumps({"tool_name": "Bash", "tool_input": {"command": sys.argv[1]}, "cwd": "/x"}))' "$1"; }

echo "lib/brace-pair.sh: which texts hold a pair"
OPEN='{'
while IFS='|' read -r want text; do
  [ -n "$want" ] || continue
  check_eq "a command's text [$text]" "$want" "$(bash "$FULL" "$text" 2>&1)"
  check_eq "the payload of [$text]" "$want" "$(bash "$FULL" "$(payload_of "$text")" 2>&1)"
done <<ROWS
0|ls src/${OPEN}a,b}
0|git pu${OPEN}sh,sh} origin x
0|mkdir -p a/${OPEN}b,c} d/${OPEN}e,f}
0|echo ${OPEN},}
1|ls -la
1|echo ${OPEN}a, b}
1|echo ${OPEN}"a":1,"b":2}
1|git stash show stash@${OPEN}0}
1|awk '${OPEN}print \$1}' f.txt
1|echo a,b}
ROWS
check_eq "a payload holding no command has no pair for its own JSON" "1" \
  "$(bash "$FULL" '{"tool_name":"Read","tool_input":{"file_path":"/x","limit":5},"cwd":"/x"}' 2>&1)"

echo "lib/brace-pair.sh: a definition, or a library, that cannot load is a yes"
# The definition is loaded only for a text with a brace that could open a pair, and a text with
# none is answered without it.
NODEF_LIB="$TMPROOT/nodef/lib"
rm -f "$NODEF_LIB/merge-first-words.sh"
check_eq "without lib/merge-first-words.sh a text with a brace is a yes" "0" "$(bash "$NODEF" "echo ${OPEN}a b}" 2>&1)"
check_eq "and its payload is a yes" "0" "$(bash "$NODEF" "$(payload_of "echo ${OPEN}a b}")" 2>&1)"
check_eq "and a text with no brace is still a no" "1" "$(bash "$NODEF" "ls -la" 2>&1)"
check_eq "and so is the payload of one" "1" "$(bash "$NODEF" "$(payload_of "ls -la")" 2>&1)"
# A definition that loads but defines nothing is no answer either.
printf 'return 1\n' > "$NODEF_LIB/merge-first-words.sh"
check_eq "with a lib/merge-first-words.sh that defines nothing a text with a brace is a yes" "0" "$(bash "$NODEF" "ls src/${OPEN}a,b}" 2>&1)"
# Without the library itself the one load line answers as the library does without the
# definition: yes for a text with a brace, and no for a text with none, so a hook with nothing
# to read by still lets a command through that holds no brace.
check_eq "without lib/brace-pair.sh the load line answers yes for a text with a pair" "0" "$(bash "$NOLIB" "ls src/${OPEN}a,b}" 2>&1)"
check_eq "and for the payload of one" "0" "$(bash "$NOLIB" "$(payload_of "ls src/${OPEN}a,b}")" 2>&1)"
check_eq "and for a text with a brace that is no pair" "0" "$(bash "$NOLIB" "echo ${OPEN}a b}" 2>&1)"
check_eq "and no for a text with no brace" "1" "$(bash "$NOLIB" "ls -la" 2>&1)"
check_eq "and for the payload of one" "1" "$(bash "$NOLIB" "$(payload_of "ls -la")" 2>&1)"
# The definition is not loaded for a text it is not needed for: a library that would say so is
# never sourced.
printf 'echo LOADED\nmfw_holds_pair() { return 1; }\n' > "$NODEF_LIB/merge-first-words.sh"
check_eq "the definition is not loaded for a text with no brace" "1" "$(bash "$NODEF" "ls -la" 2>&1)"
check_eq "nor for a payload whose only braces are its own" "1" "$(bash "$NODEF" "$(payload_of "ls -la")" 2>&1)"
check_eq "and is loaded for one with a brace" "LOADED 1" "$(bash "$NODEF" "ls src/${OPEN}a,b}" 2>&1 | tr '\n' ' ' | sed 's/ $//')"

echo "a gate without lib/brace-pair.sh decides a braced command as it does with it"
# test-gates-fail-closed.sh runs every gate with this library gone on a call that names the gate's
# word, which never asks the stand in. Here two gates are asked a call whose word only a pair
# makes, from a copy of the hooks with the library and from one without it.
WITH="$TMPROOT/hooks-with"
GONE="$TMPROOT/hooks-gone"
mkdir -p "$WITH" "$GONE" "$TMPROOT/home"
for g in check-rtk-init.sh check-gh-watch-interval.sh; do
  cp "$DIR/$g" "$WITH/$g" && cp "$DIR/$g" "$GONE/$g" || check "$g is copied" "cp failed"
done
cp -R "$DIR/lib" "$WITH/lib" && cp -R "$DIR/lib" "$GONE/lib" && rm -f "$GONE/lib/brace-pair.sh" \
  || check "the libraries are copied, once without lib/brace-pair.sh" "cp failed"
[ -f "$WITH/lib/brace-pair.sh" ] && [ ! -e "$GONE/lib/brace-pair.sh" ] && check "one copy holds the library and the other does not" ok \
  || check "one copy holds the library and the other does not" "the copies are not as built"
# gate_exit <gate file> <command>: the gate's exit code for the command as a Bash call.
gate_exit() { payload_of "$2" > "$TMPROOT/call.json"; HOME="$TMPROOT/home" bash "$1" < "$TMPROOT/call.json" >/dev/null 2>&1; echo "$?"; }
while IFS='|' read -r g want text; do
  [ -n "$g" ] || continue
  check_eq "$g with the library: [$text]" "$want" "$(gate_exit "$WITH/$g" "$text")"
  check_eq "$g without the library: [$text]" "$want" "$(gate_exit "$GONE/$g" "$text")"
done <<ROWS
check-rtk-init.sh|2|rtk in${OPEN}it,-g}
check-rtk-init.sh|0|ls src/${OPEN}a,b}
check-rtk-init.sh|0|ls -la
check-gh-watch-interval.sh|2|gh run ${OPEN}-R=o/x,wat}ch 5
check-gh-watch-interval.sh|0|ls src/${OPEN}a,b}
check-gh-watch-interval.sh|0|ls -la
ROWS
# The rows above can tell a stand in that answers no: the same gate, with its stand in changed to
# one, lets the braced call through where the library is gone.
DEAF="$TMPROOT/hooks-deaf"
mkdir -p "$DEAF"
cp -R "$GONE/lib" "$DEAF/lib"
sed 's/|| bp_holds_pair() { case .*$/|| bp_holds_pair() { return 1; }/' "$DIR/check-rtk-init.sh" > "$DEAF/check-rtk-init.sh"
check_eq "control: the copy's stand in was changed" "1" "$(grep -c '|| bp_holds_pair() { return 1; }$' "$DEAF/check-rtk-init.sh")"
check_eq "control: with a stand in that answers no, the braced call passes the gate" "0" "$(gate_exit "$DEAF/check-rtk-init.sh" "rtk in${OPEN}it,-g}")"

echo "lib/hand-rolled-brace-pair.py: the next hook asking by hand fails"
T="$TMPROOT/tree"
TH="$T/payload/hooks"
mkdir -p "$TH/lib" "$T/tools"
# The shapes the hooks used, one per file, each a copy.
printf '%s\n' '#!/usr/bin/env bash' 'holds_pair() {' '  case "$payload" in *x*) ;; *) return 1 ;; esac' \
  '  declare -F mfw_holds_pair >/dev/null || . "$HOOK_DIR/lib/merge-first-words.sh" 2>/dev/null || return 0' \
  '  mfw_holds_pair "$payload"' '}' > "$TH/own-shim.sh"
printf '%s\n' '#!/usr/bin/env bash' 'f() { [[ "$1" =~ $MFW_PAIR ]]; }' > "$TH/lib/own-pattern.sh"
printf '%s\n' '#!/bin/bash' 'pair_holds_pair() { return 1; }' > "$TH/own-noext"
# Asking the library with no load line, or behind a load with another fallback, is a copy too:
# a missing library would then read as no pair anywhere.
printf '%s\n' '#!/usr/bin/env bash' 'bp_holds_pair "$payload" || exit 0' > "$TH/own-noload.sh"
printf '%s\n' '#!/usr/bin/env bash' '. "$HOOK_DIR/lib/brace-pair.sh" 2>/dev/null || bp_holds_pair() { return 0; }' \
  'bp_holds_pair "$payload" || exit 0' > "$TH/own-fallback.sh"
# What is not a copy: the one load line and a question after it, a comment, a suite, the library,
# the file holding the definition, and a file outside the hooks.
printf '%s\n' '#!/usr/bin/env bash' '# asks mfw_holds_pair through the library' \
  "$LOAD_LINE" \
  'bp_holds_pair "$payload" || exit 0' > "$TH/clean.sh"
printf '%s\n' '#!/usr/bin/env bash' '. "${_X_LIB}/brace-pair.sh"'"${LOAD_LINE#*'brace-pair.sh"'}" \
  'x() { bp_holds_pair "$1"; }' > "$TH/lib/clean-lib.sh"
printf '%s\n' '#!/usr/bin/env bash' 'echo "no pair here"' > "$TH/plain.sh"
printf '%s\n' '#!/usr/bin/env bash' 'mfw_holds_pair "$1"' > "$TH/test-clean.sh"
python3 "$DIR/lib/install-hook-libs.py" "$DIR/lib" "$TH/lib" brace-pair.sh >/dev/null \
  || check "lib/brace-pair.sh installs into the scan's tree" "install-hook-libs.py refused it"
printf '%s\n' '#!/usr/bin/env bash' 'mfw_holds_pair "$1"' > "$T/tools/clean.sh"
LIST="payload/hooks/own-shim.sh
payload/hooks/lib/own-pattern.sh
payload/hooks/own-noext
payload/hooks/own-noload.sh
payload/hooks/own-fallback.sh
payload/hooks/clean.sh
payload/hooks/lib/clean-lib.sh
payload/hooks/plain.sh
payload/hooks/test-clean.sh
payload/hooks/lib/brace-pair.sh
payload/hooks/lib/merge-first-words.sh
tools/clean.sh"
out="$(printf '%s\n' "$LIST" | python3 "$SCAN" --root "$T" 2>"$TMPROOT/err")"; rc=$?
check_eq "a tree holding a hand written copy fails the scan" "1" "$rc"
for f in payload/hooks/own-shim.sh:2 payload/hooks/own-shim.sh:4 payload/hooks/own-shim.sh:5 payload/hooks/lib/own-pattern.sh:2 \
  payload/hooks/own-noext:2 payload/hooks/own-noload.sh:2 payload/hooks/own-fallback.sh:2; do
  case "$out" in *"$f: "*) check "and names $f" ok ;; *) check "and names $f" "$out" ;; esac
done
for f in payload/hooks/clean.sh payload/hooks/lib/clean-lib.sh payload/hooks/plain.sh payload/hooks/test-clean.sh \
  payload/hooks/lib/brace-pair.sh payload/hooks/lib/merge-first-words.sh tools/clean.sh; do
  case "$out" in *"$f:"*) check "and does not name $f" "$out" ;; *) check "and does not name $f" ok ;; esac
done
grep -q 'lib/brace-pair.sh' "$TMPROOT/err" && check "and says to ask lib/brace-pair.sh" ok \
  || check "and says to ask lib/brace-pair.sh" "$(cat "$TMPROOT/err")"
# A list naming nothing it reads, or no hook that asks the library, is not a clean tree (L98).
out="$(printf 'tools/clean.sh\n' | python3 "$SCAN" --root "$T" 2>&1)"; rc=$?
check_eq "a list naming no hook it reads is refused, not passed" "2" "$rc"
out="$(printf 'payload/hooks/plain.sh\n' | python3 "$SCAN" --root "$T" 2>&1)"; rc=$?
check_eq "a list in which no hook asks the library is refused, not passed" "2" "$rc"
out="$(printf 'payload/hooks/clean.sh\npayload/hooks/lib/clean-lib.sh\npayload/hooks/plain.sh\n' | python3 "$SCAN" --root "$T" 2>&1)"; rc=$?
check_eq "a tree with no copy passes" "0" "$rc${out:+ $out}"

# The whole tree, when this suite sits in a checkout (lib/checkout-root.sh, claude-config#1567).
ROOT="$(bash "$DIR/lib/checkout-root.sh" "$DIR/.." 2>/dev/null || true)"
if [ -n "$ROOT" ] && [ -d "$ROOT" ]; then
  FILES="$(bash "$DIR/lib/repo-files.sh" "$ROOT" 2>/dev/null || true)"
  [ -n "$FILES" ] && check "the files to judge were listed" ok \
    || check "the files to judge were listed" "lib/repo-files.sh gave nothing for $ROOT, so nothing below was read"
  found="$(printf '%s\n' "$FILES" | python3 "$SCAN" --root "$ROOT" 2>&1)"; found_rc=$?
  check_eq "no hook in this repository asks by hand whether a text holds a pair of braces" "0" "$found_rc${found:+
$found}"
else
  echo "SUITE-PART-UNMEASURED this copy is not in a claude-config checkout, so its hooks were not scanned for a hand written pair test"
fi

echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
