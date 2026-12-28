#!/usr/bin/env bash
# No real sleep of a fixed length in the merge helper's suites (test-merge-when-ready*.sh) or the
# files those suites source themselves (claude-config#4481).
#
# The helper's suites run it on an injected clock and an injected sleep (lib/merge-when-ready-harness.sh),
# so a case never needs to wait for real. A stand in that sleeps for real, or a step queued for one of
# the next few looks, decides the case by how fast the machine is that day: such a row can pass on a
# Mac and fail on GitHub's runners, where a stand in runner finishes before the helper's first look.
# A wait belongs on the condition it waits for (hang_wait, L290) or on the injected clock (L524).
#
# The suites are every test-merge-when-ready*.sh beside this one, and the files read with them are what
# they source, never a list, so a suite split off or a helper newly sourced is read on the day it lands.
# Only that one step is followed: what a suite sources itself is the code its cases run (the harness,
# its stand ins, the deadline). A library those files source in turn is product code the suites
# reach without waiting on it, such as lib/pid-lock.sh's lock retry, which only the deadline watchdog
# process loads; its own waits are its own suites' concern. A library a suite sources directly is
# read, wherever else it is also sourced from.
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
check_eq(){ if [ "$3" = "$2" ]; then pass=$((pass + 1)); else fail=$((fail + 1)); printf 'FAIL: %s\n  expected: %s\n  got:      %s\n' "$1" "$2" "$3"; fi; }

# sourced_words <file>: the word after each . or source command outside a comment line, one a line.
# The word ends at the first blank outside a $( ), so "$(cd "$(dirname "$0")" && pwd)/lib/x.sh" is
# one word.
sourced_words(){
  awk '
    /^[[:space:]]*#/ { next }
    {
      line = $0
      while (match(line, /(^|[[:space:];&|!({])(\.|source)[[:space:]]+/)) {
        rest = substr(line, RSTART + RLENGTH); depth = 0; word = ""
        for (i = 1; i <= length(rest); i++) {
          c = substr(rest, i, 1)
          if (c == "(" && substr(rest, i - 1, 1) == "$") depth++
          else if (c == ")" && depth > 0) depth--
          else if (depth == 0 && (c ~ /[[:space:];&|]/ || c == ")")) break
          word = word c
        }
        if (word != "") print word
        line = substr(rest, i)
      }
    }' "$1"
}

# lib_name <word>: the last *.sh name in the word, or nothing.
lib_name(){ printf '%s\n' "$1" | grep -oE '[A-Za-z0-9_.-]+\.sh' | sed -n '$p'; }

# lib_path <hooks folder> <word>: the file a sourced word names by its last *.sh name, looked for in
# lib/, then beside the suites; nothing when it names none.
lib_path(){
  local name
  name="$(lib_name "$2")"
  [ -n "$name" ] || return 0
  if [ -f "$1/lib/$name" ]; then printf '%s\n' "$1/lib/$name"
  elif [ -f "$1/$name" ]; then printf '%s\n' "$1/$name"; fi
}

# sourced_libs <hooks folder> <file>: the libraries the file sources, one path a line. A sourced word
# names its file written out ("$DIR/lib/x.sh", "${BASH_SOURCE[0]%y.sh}./x.sh") or through a variable
# set to such a path (X_LIB="$DIR/lib/x.sh"; . "$X_LIB"), in the same file or in one it sources by a
# written out path, as a suite's harness sets the names the suite sources by.
sourced_libs(){
  local hooks="$1" file="$2" word val words written
  words="$(sourced_words "$file" | tr -d '"')"
  written="$(printf '%s\n' "$words" | grep -vE '^\$\{?[A-Za-z_][A-Za-z0-9_]*\}?$' | while IFS= read -r word; do lib_path "$hooks" "$word"; done)"
  printf '%s\n' "$words" | while IFS= read -r word; do
    [ -n "$word" ] || continue
    if [[ "$word" =~ ^\$\{?([A-Za-z_][A-Za-z0-9_]*)\}?$ ]]; then
      # shellcheck disable=SC2086
      val="$(grep -h -E "^[[:space:]]*(export[[:space:]]+)?${BASH_REMATCH[1]}=" "$file" $written 2>/dev/null | sed -n 1p)"
      word="${val#*=}"
    fi
    lib_path "$hooks" "$word"
  done
}

# scanned_files <hooks folder> <suite>...: the suites and the files they source themselves, each once,
# in the order first reached. What those files source is not followed.
scanned_files(){
  local hooks="$1" seen="" f
  shift
  for f in "$@" $(for f in "$@"; do sourced_libs "$hooks" "$f"; done); do
    case $'\n'"$seen"$'\n' in *$'\n'"$f"$'\n'*) continue ;; esac
    seen="$seen${seen:+$'\n'}$f"
  done
  printf '%s\n' "$seen"
}

# fixed_sleeps <file>...: each line, outside a comment line, that runs sleep for real with a length
# written as a number, as <file>:<line>: <text>. A name that only ends in sleep (mwr_suite_sleep,
# fake-sleep, "$SLEEP") is the injected one and not counted. A length taken from a variable is read as
# the poll of a wait on a condition (hang_wait's, the deadline watchdog's) and not counted either, so
# a fixed length hidden in a variable is the one spelling this does not see.
fixed_sleeps(){
  local f
  for f in "$@"; do
    awk -v f="$f" '
      /^[[:space:]]*#/ { next }
      /(^|[^A-Za-z0-9_$.\/-])sleep[[:space:]]+"?[0-9]/ { sub(/^[[:space:]]+/, ""); print f ":" FNR ": " $0 }' "$f"
  done
}

# ---------------------------------------------------------------------------------------------------
# The scan, on fixtures, before the tree is asked (L1). The word is assembled, so this file holds no
# sleep of its own for any scan to find.
# ---------------------------------------------------------------------------------------------------
_S='sle''ep'
FIX="$(mktemp -d "${TMPDIR:-/tmp}/mwr-fixed-sleep.XXXXXXXX")" || FIX=""
case "${FIX%/}" in ''|/|"${HOME%/}") echo "refusing to run: throwaway directory came back as '$FIX'." >&2; exit 2 ;; esac
trap 'rm -rf "$FIX"' EXIT
mkdir -p "$FIX/hooks/lib"
{
  printf '#!/usr/bin/env bash\n'
  printf '. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/one.sh" || exit 1\n'
  printf 'TWO_LIB="$DIR/lib/two.sh"\n. "$TWO_LIB"\n'
  printf 'if ! . "$DIR/lib/hang-wait.sh"; then exit 1; fi\n'
  printf '. "$FOUR_LIB"\n'
  printf '# a comment may say %s 5\n' "$_S"
  printf 'printf %s > "$ST/runner-mode"\n' "$_S"
  printf '"$SLEEP" 30\nmwr_suite_%s 30\nfake-%s 5\nAR_HELPER_SECRET_%s=true\n' "$_S" "$_S" "$(printf '%s' "$_S" | tr a-z A-Z)"
  printf 'case "$mode" in\n  %s) hang_wait %s[ -e "$f" ]%s ;;\nesac\n' "$_S" "'" "'"
} > "$FIX/hooks/test-fixture.sh"
printf 'source "${BASH_SOURCE[0]%%one.sh}./three.sh"\n  slow) %s 2 ;;\nFOUR_LIB="$DIR/lib/four.sh"\n' "$_S" > "$FIX/hooks/lib/one.sh"
printf '%s 3\n' "$_S" > "$FIX/hooks/lib/four.sh"
printf 'x=1; %s "2"\nready && %s 0.5\nuntil [ -e "$f" ]; do %s "$poll"; done\necho two; %s 1s\n' "$_S" "$_S" "$_S" "$_S" > "$FIX/hooks/lib/two.sh"
printf 'retry_lock(){ until ln a b; do %s 0.1; done; }\n' "$_S" > "$FIX/hooks/lib/three.sh"
printf 'hang_wait(){ until eval "$1"; do %s "$_hw_poll"; done; }\n' "$_S" > "$FIX/hooks/lib/hang-wait.sh"

files="$(scanned_files "$FIX/hooks" "$FIX/hooks/test-fixture.sh")"
check_eq "what a suite sources is found written out and through a variable its helper sets, and what those files source is not" \
  "$(printf '%s\n' test-fixture.sh lib/one.sh lib/two.sh lib/hang-wait.sh lib/four.sh)" \
  "$(printf '%s\n' "$files" | sed "s|^$FIX/hooks/||")"
# shellcheck disable=SC2046
found="$(fixed_sleeps $(printf '%s\n' "$files") | sed "s|^$FIX/hooks/||")"
check_eq "every fixed length is found, and a comment, a word, the injected sleep and a poll's interval are not" \
  "$(printf '%s\n' "lib/one.sh:2: slow) $_S 2 ;;" "lib/two.sh:1: x=1; $_S \"2\"" "lib/two.sh:2: ready && $_S 0.5" "lib/two.sh:4: echo two; $_S 1s" "lib/four.sh:1: $_S 3")" \
  "$found"

# ---------------------------------------------------------------------------------------------------
# The merge helper's suites: every test-merge-when-ready*.sh but this one.
# ---------------------------------------------------------------------------------------------------
suites=()
for s in "$DIR"/test-merge-when-ready*.sh; do
  [ -f "$s" ] && [ "$s" != "$DIR/$(basename "${BASH_SOURCE[0]}")" ] && suites+=("$s")
done
files="$(scanned_files "$DIR" "${suites[@]}")"
# What was read, so a scan that reached nothing cannot pass for one that found nothing (L98): the
# suites the helper's tests were cut into (claude-config#3572, #4519) and the helpers they source.
for want in test-merge-when-ready.sh test-merge-when-ready-ci.sh test-merge-when-ready-heads.sh test-merge-when-ready-turn.sh \
  test-merge-when-ready-line.sh test-merge-when-ready-switch.sh test-merge-when-ready-starts.sh \
  test-merge-when-ready-untested.sh test-merge-when-ready-bypass.sh lib/merge-when-ready-harness.sh lib/suite-deadline.sh lib/hang-wait.sh \
  lib/merge-turn.sh; do
  case $'\n'"$files"$'\n' in *$'\n'"$DIR/$want"$'\n'*) got=read ;; *) got="not reached; read: $(printf '%s\n' "$files" | sed "s|^$DIR/||" | paste -sd ' ' -)" ;; esac
  check_eq "the scan reads $want" read "$got"
done
# shellcheck disable=SC2046
found="$(fixed_sleeps $(printf '%s\n' "$files") | sed "s|^$DIR/||")"
check_eq "no real sleep of a fixed length in the merge helper's suites or what they source: wait on the condition with hang_wait from lib/hang-wait.sh, or through the injected sleep" "" "$found"

echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
