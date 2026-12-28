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

for f in "$HELPER" "$SCAN"; do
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
LOAD_LINE="$(sed -n 's/^#   \({ \. "\$HOOK_DIR\/lib\/brace-pair\.sh" .*\)$/\1/p' "$HELPER")"
case "$LOAD_LINE" in
  '{ . "$HOOK_DIR/lib/brace-pair.sh" 2>/dev/null && declare -F bp_holds_pair >/dev/null; } || bp_holds_pair() {'*) check "the library's header gives the line a hook loads it by" ok ;;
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
NOLIB="$TMPROOT/nolib/probe.sh"
probe_in "$TMPROOT/full"; install_in "$TMPROOT/full"
probe_in "$TMPROOT/nolib"
# A hook that has the reader beside it and no lib/brace-pair.sh: the stand in asks about quoting
# only there, since a yes with nothing to read by could only be a refusal.
READER="$TMPROOT/reader/probe.sh"
probe_in "$TMPROOT/reader"; : > "$TMPROOT/reader/lib/shell-words.py"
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

echo "lib/brace-pair.sh: which texts hold a word cut by quoting (#5179)"
# bash runs each 0 row as the plain command its words make, so a hook that left on the text alone
# passed it. Each 1 row holds quoting that cuts no word, and must stay on the fast path.
while IFS='|' read -r want text; do
  [ -n "$want" ] || continue
  check_eq "a command's text [$text]" "$want" "$(bash "$FULL" "$text" 2>&1)"
  check_eq "the payload of [$text]" "$want" "$(bash "$FULL" "$(payload_of "$text")" 2>&1)"
done <<'ROWS'
0|g\it push --force origin main
0|"g"it push --force origin main
0|'g'it push --force origin main
0|g''it push --force origin main
0|''git push --force origin main
0|g""it push --force origin main
0|git pu\sh origin x
0|git p\ush origin x
0|git "pu"sh origin x
0|gh pr 'mer'ge 7
0|gh pr me\rge 7
0|git commit --no-ver\ify -m x
0|git commit --"amend"
0|git commit "--"amend
0|"gi"\t push origin x
0|\g"i"t push origin x
0|/usr/bin/"g"it push origin x
0|"/usr/bin/g"it push origin x
0|e\nv
0|{ "g"it push origin x; }
0|"g"'it' push --force origin main
0|'g'"it" push --force origin main
0|git "pu"'sh' origin x
0|gh pr "m"'erge' 7
0|"e"'nv'
0|"p"'sql' -c 'delete from t'
0|"r"'tk' init -g
0|git push "-"'-force' origin main
0|''"git" push origin x
0|sqlite\3 a.db 'drop table t'
0|'sqlite'3 a.db 'drop table t'
0|sqlite3'' a.db 'drop table t'
0|$'git' push origin x
0|$'g\x69t' push origin x
0|$'g\151t' push origin x
0|git $'push' origin x
0|g$'i't push origin x
0|g$''it push origin x
1|sort -t$'\t' -k2 f.tsv
1|IFS=$'\n' read -r x
1|echo 'it'"'"'s'
1|jq '.a == "x"' f.json
1|echo '"hello"'
1|sed 's/\(a\)/\1/' f
1|ls -la
1|git commit -m "a message"
1|git commit -m 'a message'
1|"git" push origin x
1|\git status
1|$"git" push origin x
1|echo "don't stop"
1|echo it's
1|grep -n 'foo' file.txt
1|printf '%s\n' "$x"
1|tr '\n' ' '
1|sed 's/a/b/g' f
1|git log --format='%H %s'
1|echo "$HOME"/bin
1|A="b" cmd
1|jq '.a' f.json
ROWS
NL=$'\n'
JOINED_NAME="g\\${NL}it push origin x"
JOINED_SUB="git pu\\${NL}sh origin x"
TWO_LINES="echo a${NL}b"
QUOTED_THEN_LINE="echo 'foo'${NL}ls \"x\"${NL}pwd"
HEREDOC="cat <<'EOF'${NL}body${NL}EOF"
SPACED_JOIN="echo x \\${NL}  y"
for name in JOINED_NAME JOINED_SUB; do
  check_eq "a command's text with a line break [$name]" "0" "$(bash "$FULL" "${!name}" 2>&1)"
  check_eq "the payload with a line break [$name]" "0" "$(bash "$FULL" "$(payload_of "${!name}")" 2>&1)"
done
for name in TWO_LINES QUOTED_THEN_LINE HEREDOC SPACED_JOIN; do
  check_eq "a command's text with a line break [$name]" "1" "$(bash "$FULL" "${!name}" 2>&1)"
  check_eq "the payload with a line break [$name]" "1" "$(bash "$FULL" "$(payload_of "${!name}")" 2>&1)"
done
# Every way of writing a word as two pieces, at every place it can be cut: each piece plain, in
# single quotes, in double quotes, behind a backslash or in a dollar quote. bash runs each as the
# word, so each is a yes as a command and as a payload, and the reader writes each plain. Two are
# left out: both pieces plain, which is the word, and a backslash in front of the whole word,
# whose text holds it.
cat > "$TMPROOT/full/every.sh" <<'EVERY'
#!/usr/bin/env bash
. "${BASH_SOURCE[0]%/*}/lib/brace-pair.sh"
piece() {   # piece <name to set> <text> <kind>
  case "$3" in
    plain) printf -v "$1" '%s' "$2" ;;
    single) printf -v "$1" "'%s'" "$2" ;;
    double) printf -v "$1" '"%s"' "$2" ;;
    escaped) printf -v "$1" '\\%s' "$2" ;;
    dollar) printf -v "$1" "\$'%s'" "$2" ;;
  esac
}
asked=0
for word in git push --force sqlite3 no-verify; do
  at=1
  while [ "$at" -lt "${#word}" ]; do
    for one in plain single double escaped dollar; do
      for two in plain single double escaped dollar; do
        case "$one $two" in "plain plain"|"escaped plain") continue ;; esac
        piece first "${word:0:at}" "$one"
        piece second "${word:at}" "$two"
        text="$first$second x"
        asked=$((asked + 1))
        bp_holds_split "$text" command || echo "MISSED as a command: $text"
        json="${text//\\/\\\\}"; json="${json//\"/\\\"}"
        bp_holds_split "{\"tool_name\": \"Bash\", \"tool_input\": {\"command\": \"$json\"}}" || echo "MISSED as a payload: $text"
        printf '%s\n' "$text" >> "$1"
        printf '%s x\n' "$word" >> "$2"
      done
    done
    at=$((at + 1))
  done
done
echo "asked $asked"
EVERY
: > "$TMPROOT/every-typed.txt"; : > "$TMPROOT/every-plain.txt"
EVERY_OUT="$(bash "$TMPROOT/full/every.sh" "$TMPROOT/every-typed.txt" "$TMPROOT/every-plain.txt" 2>&1)"
# The first lines of each list are read from a file: a pipe into head ends its producer early.
grep -v '^asked ' <<< "$EVERY_OUT" > "$TMPROOT/every-missed.txt" || true
check_eq "every way of writing a word as two pieces is a yes, as a command and as a payload" "" "$(sed -n 1,6p "$TMPROOT/every-missed.txt")"
EVERY_ASKED="${EVERY_OUT##*asked }"
check_eq "control: the two piece spellings were asked, several hundred of them" "asked" \
  "$([ "$EVERY_ASKED" -ge 500 ] 2>/dev/null && echo asked || echo "only [$EVERY_ASKED]")"
python3 "$DIR/lib/shell-words.py" plain < "$TMPROOT/every-typed.txt" > "$TMPROOT/every-read.txt" 2>&1
diff "$TMPROOT/every-plain.txt" "$TMPROOT/every-read.txt" > "$TMPROOT/every-diff.txt" || true
check_eq "the reader writes each of them plain" "" "$(sed -n 1,6p "$TMPROOT/every-diff.txt")"
check_eq "control: the reader was handed the spellings" "$(grep -c . "$TMPROOT/every-typed.txt")" "$(grep -c . "$TMPROOT/every-read.txt")"
# A command known to be one is read as one whatever it opens with: a single backslash in front
# of n, r, t, b, f or u is a payload's own escape only in a payload.
printf '%s\n' '#!/usr/bin/env bash' ". \"$TMPROOT/full/lib/brace-pair.sh\"" 'bp_holds_split "$1" command; echo "$?"' > "$TMPROOT/full/as-command.sh"
check_eq "a command that opens as a payload does, asked as a command" "0" "$(bash "$TMPROOT/full/as-command.sh" '{ "tool_x"; git p\ush origin x; }' 2>&1)"
check_eq "control: the same text asked with no kind given is read as a payload" "1" "$(bash "$FULL" '{ "tool_x"; git p\ush origin x; }' 2>&1)"
check_eq "a command that opens with a brace and a quote and holds no payload key is read as a command" "0" "$(bash "$FULL" '{ "x"; git p\ush origin x; }' 2>&1)"
check_eq "a payload holding no command has no cut word for its own JSON" "1" \
  "$(bash "$FULL" '{"tool_name":"Read","tool_input":{"file_path":"/x","limit":5,"note":""},"cwd":"/x","ok":true}' 2>&1)"
# A text read as a payload that holds no single quote and no backslash is still asked for a bare
# double quote against a word: a payload writes none, so only a command taken for one can hold it.
check_eq "a text read as a payload is asked for a double quoted piece in front of a word, with no other quoting in it" "0" \
  "$(bash "$FULL" '{ "tool_x"; "g"it push origin x; }' 2>&1)"
check_eq "and for one behind a word" "0" "$(bash "$FULL" '{ "tool_x"; gi"t" push origin x; }' 2>&1)"
check_eq "control: the payload of a command with no quoting has no cut word" "1" "$(bash "$FULL" "$(payload_of "ls -la src")" 2>&1)"
check_eq "control: nor has a text read as a payload whose double quotes stand whole" "1" "$(bash "$FULL" '{ "tool_x"; echo "a b" "c"; }' 2>&1)"

echo "lib/brace-pair.sh: a byte that is not UTF-8 hides no pair"
# Under a UTF-8 locale bash's =~ reads nothing past a byte that is not UTF-8, and a hook hands the
# library its raw payload, which can carry one anywhere. Each row is asked under each variable a
# session can come by such a locale through, with the other two unset.
BAD=$'\xff'
UTF8_LOCALE=""
. "$DIR/lib/test_bad_byte_locale.sh" || check "lib/test_bad_byte_locale.sh loads" "it is missing beside this suite, so the rows have no UTF-8 locale to run under"
if declare -F bad_byte_measured >/dev/null && bad_byte_measured regex "#5178 a pair of braces beside a byte that is not UTF-8"; then
  UTF8_LOCALE="$(bad_byte_locale)"
fi
# under <variable> <command>: the command's output with the UTF-8 locale set by that variable alone.
under() {
  local way="$1"; shift
  ( unset LC_ALL LC_CTYPE LANG; export "$way=$UTF8_LOCALE"; "$@" 2>&1 )
}
# A stand in for a hook that asks the library's pattern with a plain =~, and one that says how long
# a word of four letters and five bytes is once the library has answered.
sed '$d' "$FULL" > "$TMPROOT/full/plain.sh"
printf '%s\n' '[[ "$1" =~ $BP_PAIR ]]; echo "$?"' >> "$TMPROOT/full/plain.sh"
sed '$d' "$FULL" > "$TMPROOT/full/after.sh"
printf '%s\n' 'bp_holds_pair "$1"; w="$2"; echo "${#w}"' >> "$TMPROOT/full/after.sh"
if [ -n "$UTF8_LOCALE" ]; then
  BAD_PAYLOAD="{\"tool_name\":\"Bash\",\"tool_input\":{\"command\":\"$BAD git pu${OPEN}sh,sh} origin x\"},\"cwd\":\"/x\"}"
  for way in LC_ALL LANG LC_CTYPE; do
    check_eq "control: under $way a plain =~ reads no pair after the byte" "1" "$(under "$way" bash "$TMPROOT/full/plain.sh" "$BAD git pu${OPEN}sh,sh} origin x")"
    while IFS='|' read -r want text; do
      [ -n "$want" ] || continue
      check_eq "under $way, with the library, [$text]" "$want" "$(under "$way" bash "$FULL" "${text//BYTE/$BAD}")"
      check_eq "under $way, without it, [$text]" "$want" "$(under "$way" bash "$NOLIB" "${text//BYTE/$BAD}")"
    done <<ROWS
0|BYTE git pu${OPEN}sh,sh} origin x
0|git BYTEpu${OPEN}sh,sh} origin x
0|git pu${OPEN}BYTEsh,sh} origin x
0|git pu${OPEN}sh,shBYTE} origin x
0|git ${OPEN}BYTE,sh} origin x
0|git pu${OPEN}sh,sh}BYTE origin x
1|BYTE git push origin x
1|git stash show BYTE stash@${OPEN}"0"}
ROWS
    # A { that a " follows opens no pair. Where the reader stands beside the hook the stand in
    # still sends that text on, for its quote: a quoted piece can cut a word (#5179).
    check_eq "under $way, with only the reader beside it, a brace a quote follows is sent on for its quote" "0" "$(under "$way" bash "$READER" "git stash show $BAD stash@${OPEN}\"0\"}")"
    check_eq "under $way the raw payload of a command with the byte before its pair" "0" "$(under "$way" bash "$FULL" "$BAD_PAYLOAD")"
    check_eq "under $way the library leaves the caller's locale as it found it" "4" \
      "$(under "$way" bash "$TMPROOT/full/after.sh" "$BAD git pu${OPEN}sh,sh} origin x" $'caf\xc3\xa9')"
  done
  check_eq "control: the same word is five long in the C locale, so a locale left behind would show" "5" \
    "$(LC_ALL=C bash "$TMPROOT/full/after.sh" "ls -la" $'caf\xc3\xa9' 2>&1)"
fi

echo "lib/brace-pair.sh: it sources nothing, and a hook without it errs wide"
# The Slack drafts gate follows the files a script sources three deep and is sure of no name past
# that, so a library that lib/push-scope.sh and lib/merge-first-words.sh load may add no level
# below them: with one more, the gate refused to run three suites (tests/test-hang-wait-suites-gate.sh).
# install-hook-libs.py copies a library with every file it sources, so alone it copies one file.
check_eq "lib/brace-pair.sh installs alone, since it sources no file" "brace-pair.sh" "$(ls "$TMPROOT/full/lib" | tr '\n' ' ' | sed 's/ $//')"
# Without the library, and with no reader beside the hook, the one load line answers yes for a
# text with a brace that could open a pair and no for a text with none, whatever quoting it
# holds, so a hook with nothing to read by still lets a command through that holds no brace.
# What it answers for a quote or a backslash once the reader is beside it is the rows after.
check_eq "without lib/brace-pair.sh the load line answers yes for a text with a pair" "0" "$(bash "$NOLIB" "ls src/${OPEN}a,b}" 2>&1)"
check_eq "and for the payload of one" "0" "$(bash "$NOLIB" "$(payload_of "ls src/${OPEN}a,b}")" 2>&1)"
check_eq "and for a text with a brace that is no pair" "0" "$(bash "$NOLIB" "echo ${OPEN}a b}" 2>&1)"
check_eq "and no for a text with no brace" "1" "$(bash "$NOLIB" "ls -la" 2>&1)"
check_eq "and for the payload of one" "1" "$(bash "$NOLIB" "$(payload_of "ls -la")" 2>&1)"
# A word cut by quoting (#5179) is the reader's to write plain. With the reader beside the hook the
# line answers yes for a text holding a quote or a backslash; with no reader it answers as it
# does for a text holding neither, so a hook alone in a folder does not refuse most commands.
while IFS='|' read -r beside alone text; do
  [ -n "$beside" ] || continue
  check_eq "with only the reader beside it the load line answers for [$text]" "$beside" "$(bash "$READER" "$text" 2>&1)"
  check_eq "and for its payload" "$beside" "$(bash "$READER" "$(payload_of "$text")" 2>&1)"
  check_eq "with no reader either it answers for [$text]" "$alone" "$(bash "$NOLIB" "$text" 2>&1)"
  check_eq "and for its payload" "$alone" "$(bash "$NOLIB" "$(payload_of "$text")" 2>&1)"
done <<'ROWS'
0|1|"g"it push --force origin main
0|1|g\it push --force origin main
0|1|'g'it push --force origin main
0|1|grep -n 'foo' "a b"
1|1|ls -la
ROWS
check_eq "with only the reader beside it the line still answers yes for a text with a pair" "0" "$(bash "$READER" "ls src/${OPEN}a,b}" 2>&1)"

echo "lib/brace-pair.sh cut short: the load line answers as it does with the library gone"
# A library whose write was cut short above its code sources cleanly and defines nothing, so a load
# line that only asks whether the file loaded leaves the function undefined and the hook's question
# answered by a command that is not there. The line asks whether the function is there too.
# cuts_by <load line>: the library cut after each of its bytes and loaded by the line. One line
# for each cut the line answers otherwise than the stand in does (yes for a pair, no for no brace,
# yes for a brace that opens no pair) or than the whole library does, then which cuts it answers
# as the whole library does. Only the cut that drops the file's last newline leaves the function
# whole. Each cut is asked in a subshell, never a command substitution, which bash 3.2 cannot
# read the stand in's case inside.
cuts_by() {
  mkdir -p "$TMPROOT/cuthooks/lib"
  printf '%s\n' '#!/usr/bin/env bash' \
    'whole="$(cat "$1"; printf x)"; whole="${whole%x}"; HOOK_DIR="$2"; n=0; own=""' \
    'while [ "$n" -lt "${#whole}" ]; do' \
    '  printf "%s" "${whole:0:n}" > "$HOOK_DIR/lib/brace-pair.sh"' \
    '  (' \
    "    $1" \
    '    bp_holds_pair "ls src/{a,b}"; a=$?; bp_holds_pair "ls -la"; b=$?; bp_holds_pair "echo {a b}"; c=$?; echo "$a $b $c"' \
    '  ) > "$HOOK_DIR/got" 2>/dev/null' \
    '  got=""; read -r got < "$HOOK_DIR/got"' \
    '  case "$got" in "0 1 0") ;; "0 1 1") own="$own $n" ;; *) echo "cut after $n bytes: $got" ;; esac' \
    '  n=$((n + 1))' \
    'done' \
    'echo "cuts asked: $n, answered as the whole library does after:$own"' > "$TMPROOT/cuts.sh"
  LC_ALL=C bash "$TMPROOT/cuts.sh" "$HELPER" "$TMPROOT/cuthooks" 2>/dev/null
}
# Its lines go to a file and are read from there, so a failing row shows the first few of them and
# no pipeline ends before its producer does.
cuts_by "$LOAD_LINE" > "$TMPROOT/cuts.out"
size="$(LC_ALL=C wc -c < "$HELPER" | tr -d ' ')"
check_eq "the library cut short after any of its bytes answers as the stand in does" \
  "cuts asked: $size, answered as the whole library does after: $((size - 1))" "$(head -5 "$TMPROOT/cuts.out")"
# The same question can tell a load line that does not ask: the line without its question answers
# with a command that is not there (exit 127) for a library cut above its code.
UNASKED="${LOAD_LINE#'{ '}"; UNASKED="${UNASKED%%' && declare -F'*} ||${UNASKED#*'; } ||'}"
case "$UNASKED" in
  '. "$HOOK_DIR/lib/brace-pair.sh" 2>/dev/null || bp_holds_pair() {'*) check "control: the load line without its question was made" ok ;;
  *) check "control: the load line without its question was made" "made [$UNASKED]" ;;
esac
cuts_by "$UNASKED" > "$TMPROOT/cuts-unasked.out"
check_eq "control: a load line that does not ask whether the function is there answers 127 for a library cut to nothing" \
  "cut after 0 bytes: 127 127 127" "$(head -1 "$TMPROOT/cuts-unasked.out")"

echo "a hook whose lib/brace-pair.sh is gone or cut short decides a braced command as it does with it"
# test-gates-fail-closed.sh runs every gate with this library gone on a call that names the gate's
# word, which never asks the stand in. So each gate's own suite asks it a call whose word only a
# pair makes, from a copy of the hooks with the library gone and from one with it cut short
# (lib/hooks-without.sh), and every gate that loads the library must have such rows.
. "$DIR/lib/hooks-without.sh" || check "lib/hooks-without.sh loads" "it is missing beside this suite"
for how in gone cut; do
  hooks_without "$TMPROOT/bp-$how" brace-pair.sh "$how" && check "a copy of the hooks with lib/brace-pair.sh $how was made" ok \
    || { check "a copy of the hooks with lib/brace-pair.sh $how was made" "hooks_without failed"; rm -rf "$TMPROOT/bp-$how"; }
done
check_eq "the copy without the library holds none, and no suite" "0" \
  "$(ls "$TMPROOT/bp-gone" "$TMPROOT/bp-gone/lib" 2>/dev/null | grep -c -e '^brace-pair\.sh$' -e '^test-')"
printf '%s\n' '. "$1" 2>/dev/null; a=$?; declare -F bp_holds_pair >/dev/null; echo "$a $?"' > "$TMPROOT/defines.sh"
check_eq "the cut library sources cleanly and defines nothing" "0 1" "$(bash "$TMPROOT/defines.sh" "$TMPROOT/bp-cut/lib/brace-pair.sh" 2>&1)"
hooks_without "$TMPROOT/bp-none" no-such-library.sh 2>/dev/null; check_eq "a copy without a library the hooks do not hold is refused, not made" "1" "$?"
LOADERS="$(grep -l 'brace-pair\.sh" 2>/dev/null' "$DIR"/*.sh 2>/dev/null | sed 's|.*/||' | grep -v '^test-' | tr '\n' ' ')"
[ -n "$LOADERS" ] && check "the gates that load lib/brace-pair.sh were found" ok \
  || check "the gates that load lib/brace-pair.sh were found" "none beside this suite, so none was checked for rows"
for g in $LOADERS; do
  asked=""
  for s in "$DIR"/test-*.sh; do
    grep -q -F "bp-\$bp_how/$g\"" "$s" 2>/dev/null && grep -q -F 'brace-pair.sh "$bp_how"' "$s" 2>/dev/null && { asked="$s"; break; }
  done
  [ -n "$asked" ] && check "$g has a suite asking it a braced call with the library gone and cut short" ok \
    || check "$g has a suite asking it a braced call with the library gone and cut short" "no suite beside this one asks it from a copy lib/hooks-without.sh made"
done
# The libraries that load it are asked here, each by the function of its own that asks the pair.
LIB_LOADERS="$(grep -l 'brace-pair\.sh" 2>/dev/null' "$DIR"/lib/*.sh 2>/dev/null | sed 's|.*/||' | grep -v '^brace-pair\.sh$' | tr '\n' ' ')"
check_eq "the libraries that load lib/brace-pair.sh are the ones asked below" "command-screen.sh merge-first-words.sh push-scope.sh " "$LIB_LOADERS"
# lib_answer <hooks folder> <library> <function> <words>: the function's exit code in a shell that
# sourced the library from that folder.
printf '%s\n' '. "$1/lib/$2" >/dev/null 2>&1; shift 2; "$@" >/dev/null 2>&1; echo "$?"' > "$TMPROOT/lib-answer.sh"
lib_answer() { bash "$TMPROOT/lib-answer.sh" "$@"; }
BAD_MERGE="{\"tool_name\":\"Bash\",\"tool_input\":{\"command\":\"$BAD gh pr mer${OPEN}ge,ge} 7\"},\"cwd\":\"/x\"}"
for how in whole gone cut; do
  case "$how" in whole) H="$DIR" ;; *) H="$TMPROOT/bp-$how" ;; esac
  check_eq "lib/push-scope.sh with lib/brace-pair.sh $how reads on for a pair" "0" "$(lib_answer "$H" push-scope.sh ps__may_build "git pu${OPEN}sh,sh} origin x")"
  check_eq "and not for a command with no brace" "1" "$(lib_answer "$H" push-scope.sh ps__may_build "ls -la")"
  check_eq "lib/command-screen.sh with lib/brace-pair.sh $how reads on for a pair" "0" "$(lib_answer "$H" command-screen.sh cs_may_name "git ${OPEN}-cx.y=comm,comm}it -m x" '*commit*')"
  check_eq "and not for a command with no brace" "1" "$(lib_answer "$H" command-screen.sh cs_may_name "ls -la" '*commit*')"
  check_eq "lib/merge-first-words.sh with lib/brace-pair.sh $how reads on for a pair" "0" "$(lib_answer "$H" merge-first-words.sh mfw_may_merge "$(payload_of "gh pr mer${OPEN}ge,ge} 7")")"
  check_eq "and not for a command with no brace" "1" "$(lib_answer "$H" merge-first-words.sh mfw_may_merge "$(payload_of "ls -la")")"
  [ -n "$UTF8_LOCALE" ] || continue
  check_eq "lib/push-scope.sh with lib/brace-pair.sh $how reads on for a pair after a byte that is not UTF-8" "0" \
    "$(under LC_ALL lib_answer "$H" push-scope.sh ps__may_build "$BAD git pu${OPEN}sh,sh} origin x")"
  check_eq "lib/command-screen.sh with lib/brace-pair.sh $how reads on for a pair after such a byte" "0" \
    "$(under LC_ALL lib_answer "$H" command-screen.sh cs_may_name "$BAD git ${OPEN}-cx.y=comm,comm}it -m x" '*commit*')"
  check_eq "lib/merge-first-words.sh with lib/brace-pair.sh $how reads on for a pair after such a byte" "0" \
    "$(under LC_ALL lib_answer "$H" merge-first-words.sh mfw_may_merge "$BAD_MERGE")"
done
# The gate suites' rows can tell a stand in that answers no, and a load line that does not ask
# whether the function is there: one gate, changed each way, lets the braced call through.
mkdir -p "$TMPROOT/home"
# gate_exit <gate file> <command>: the gate's exit code for the command as a Bash call.
gate_exit() { payload_of "$2" > "$TMPROOT/call.json"; HOME="$TMPROOT/home" bash "$1" < "$TMPROOT/call.json" >/dev/null 2>&1; echo "$?"; }
BRACED_INIT="rtk in${OPEN}it,-g}"
sed 's/|| bp_holds_pair() { local .*$/|| bp_holds_pair() { return 1; }/' "$DIR/check-rtk-init.sh" > "$TMPROOT/bp-gone/deaf.sh"
check_eq "control: one gate's stand in was changed to answer no" "1" "$(grep -c '|| bp_holds_pair() { return 1; }$' "$TMPROOT/bp-gone/deaf.sh")"
check_eq "control: with the library gone that gate lets the braced call through" "0" "$(gate_exit "$TMPROOT/bp-gone/deaf.sh" "$BRACED_INIT")"
check_eq "control: and the gate as written refuses it there" "2" "$(gate_exit "$TMPROOT/bp-gone/check-rtk-init.sh" "$BRACED_INIT")"
sed 's/^{ \(\. "[^"]*brace-pair\.sh" 2>\/dev\/null\) && declare -F bp_holds_pair >\/dev\/null; } ||/\1 ||/' "$DIR/check-rtk-init.sh" > "$TMPROOT/bp-cut/unasked.sh"
check_eq "control: one gate's load line was changed not to ask whether the function is there" "1" \
  "$(grep -c '^\. "[^"]*brace-pair\.sh" 2>/dev/null || bp_holds_pair() {' "$TMPROOT/bp-cut/unasked.sh")"
check_eq "control: with the library cut short that gate lets the braced call through" "0" "$(gate_exit "$TMPROOT/bp-cut/unasked.sh" "$BRACED_INIT")"
check_eq "control: and the gate as written refuses it there" "2" "$(gate_exit "$TMPROOT/bp-cut/check-rtk-init.sh" "$BRACED_INIT")"
# One gate end to end: its payload as a session hands it, with the byte in a command before the
# braced call. raw_exit <gate file>: the gate's exit code for that payload.
if [ -n "$UTF8_LOCALE" ]; then
  printf '%s' "{\"tool_name\":\"Bash\",\"tool_input\":{\"command\":\"echo $BAD; $BRACED_INIT\"},\"cwd\":\"/x\"}" > "$TMPROOT/bad-call.json"
  raw_exit() { HOME="$TMPROOT/home" bash "$1" < "$TMPROOT/bad-call.json" >/dev/null 2>&1; echo "$?"; }
  check_eq "a gate refuses a braced call that follows a byte that is not UTF-8 in its payload" "2" "$(under LC_ALL raw_exit "$DIR/check-rtk-init.sh")"
  check_eq "and refuses it with the library gone" "2" "$(under LC_ALL raw_exit "$TMPROOT/bp-gone/check-rtk-init.sh")"
fi

echo "lib/hand-rolled-brace-pair.py: the next hook asking by hand fails"
T="$TMPROOT/tree"
TH="$T/payload/hooks"
mkdir -p "$TH/lib" "$T/tools"
# The shapes the hooks used, one per file, each a copy.
printf '%s\n' '#!/usr/bin/env bash' 'holds_pair() {' '  case "$payload" in *x*) ;; *) return 1 ;; esac' \
  '  [[ "$payload" =~ $BP_PAIR ]]' '}' > "$TH/own-shim.sh"
printf '%s\n' '#!/usr/bin/env bash' 'f() { [[ "$1" =~ $BP_PAIR ]]; }' > "$TH/lib/own-pattern.sh"
printf '%s\n' '#!/bin/bash' 'pair_holds_pair() { return 1; }' > "$TH/own-noext"
# Asking the library with no load line, or behind a load with another fallback, is a copy too:
# a missing library would then read as no pair anywhere.
printf '%s\n' '#!/usr/bin/env bash' 'bp_holds_pair "$payload" || exit 0' > "$TH/own-noload.sh"
printf '%s\n' '#!/usr/bin/env bash' '. "$HOOK_DIR/lib/brace-pair.sh" 2>/dev/null || bp_holds_pair() { return 0; }' \
  'bp_holds_pair "$payload" || exit 0' > "$TH/own-fallback.sh"
# So is the load line without its question whether the function is there: a library cut short
# above its code would leave the function undefined.
printf '%s\n' '#!/usr/bin/env bash' "$UNASKED" 'bp_holds_pair "$payload" || exit 0' > "$TH/own-unasked.sh"
# What is not a copy: the one load line and a question after it, a comment, a suite, the library
# and a file outside the hooks.
printf '%s\n' '#!/usr/bin/env bash' '# asks for BP_PAIR through the library' \
  "$LOAD_LINE" \
  'bp_holds_pair "$payload" || exit 0' > "$TH/clean.sh"
printf '%s\n' '#!/usr/bin/env bash' '{ . "${_X_LIB}/brace-pair.sh"'"${LOAD_LINE#*'brace-pair.sh"'}" \
  'x() { bp_holds_pair "$1"; }' > "$TH/lib/clean-lib.sh"
printf '%s\n' '#!/usr/bin/env bash' 'echo "no pair here"' > "$TH/plain.sh"
printf '%s\n' '#!/usr/bin/env bash' '[[ "$1" =~ $BP_PAIR ]]' > "$TH/test-clean.sh"
python3 "$DIR/lib/install-hook-libs.py" "$DIR/lib" "$TH/lib" brace-pair.sh >/dev/null \
  || check "lib/brace-pair.sh installs into the scan's tree" "install-hook-libs.py refused it"
printf '%s\n' '#!/usr/bin/env bash' '[[ "$1" =~ $BP_PAIR ]]' > "$T/tools/clean.sh"
LIST="payload/hooks/own-shim.sh
payload/hooks/lib/own-pattern.sh
payload/hooks/own-noext
payload/hooks/own-noload.sh
payload/hooks/own-fallback.sh
payload/hooks/own-unasked.sh
payload/hooks/clean.sh
payload/hooks/lib/clean-lib.sh
payload/hooks/plain.sh
payload/hooks/test-clean.sh
payload/hooks/lib/brace-pair.sh
tools/clean.sh"
out="$(printf '%s\n' "$LIST" | python3 "$SCAN" --root "$T" 2>"$TMPROOT/err")"; rc=$?
check_eq "a tree holding a hand written copy fails the scan" "1" "$rc"
for f in payload/hooks/own-shim.sh:2 payload/hooks/own-shim.sh:4 payload/hooks/lib/own-pattern.sh:2 \
  payload/hooks/own-noext:2 payload/hooks/own-noload.sh:2 payload/hooks/own-fallback.sh:2 \
  payload/hooks/own-unasked.sh:2; do
  case "$out" in *"$f: "*) check "and names $f" ok ;; *) check "and names $f" "$out" ;; esac
done
for f in payload/hooks/clean.sh payload/hooks/lib/clean-lib.sh payload/hooks/plain.sh payload/hooks/test-clean.sh \
  payload/hooks/lib/brace-pair.sh tools/clean.sh; do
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
