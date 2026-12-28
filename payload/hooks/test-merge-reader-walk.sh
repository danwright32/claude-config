#!/usr/bin/env bash

export GIT_ALLOW_PROTOCOL=file
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

HOOK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$HOOK_DIR/lib/merge-push-route-harness.sh" || {
  echo "FAIL: $(basename "$0"): lib/merge-push-route-harness.sh is missing, so there are no throwaway repositories and no reader to ask. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
mpr_make_feat
mpr_make_nopy
mpr_gates

MERGE="gh pr me""rge"
PUSH="git pu""sh"

echo "merge-reader-walk: a reading kept a list at a time is the reading kept a record at a time (#5714)"

store() {
  declare -p PS__R_DIR PS__R_TEXT PS__R_WORDS PS__R_GITDIR PS__R_CMD PS__R_ASSIGNS PS__R_TOOL PS__R_WRAP PS__R_AT PS__R_MOVE \
    PS__M_KEY PS__M_RC PS__M_FIRST PS__M_COUNT PS__M_LEN PS__M_KEYED PS__HIT
  set | grep '^PS__M_AT_' || :
}
kept_alike() {
  local what="$1"
  shift
  (
    ps__forget
    for t in "$@"; do out="$(printf '%s' "$t" | python3 "$PS_SHELL_WORDS" read 2>/dev/null)"; rc=$?; ps__held "$t" || ps__keep "$t" "$rc" "$out"; done
    store
  ) > "$WORK/by-record" 2>&1
  (
    ps__forget; PS__M_ENV="$PATH"$'\x1f'"$PS_SHELL_WORDS"
    for t in "$@"; do ps__read "$t" || :; done
    store
  ) > "$WORK/by-list" 2>&1
  if [ -s "$WORK/by-record" ] && cmp -s "$WORK/by-record" "$WORK/by-list"; then pass
  else fail "$what: kept otherwise than a record at a time: $(diff "$WORK/by-record" "$WORK/by-list" | cut -c1-300 | head -4)"; fi
}
many=""
for i in $(seq 1 260); do many+="echo topic-$((i % 7)) line$(printf '%03d' "$i")"$'\n'; done
long_line="echo $(printf 'word%03d-' $(seq 1 60))"
kept_alike "one push" "$PUSH origin HEAD:main"
kept_alike "the same command three times on a line" "$PUSH && $PUSH && $PUSH"
kept_alike "commands that hold every field" $'cd /tmp && A=1 B=\'x\n\' git -C sub status; pushd x; bash -c "$X"; f() ( ls ); g() { "$@"; }; g '"$MERGE 7"$'; ./tool a; source ./b.sh; rtk git log; GIT status'
kept_alike "a value that ends in a line break" $'A=$\'a\\n\' B=2; export C=$\'q\\n\''
kept_alike "patterns the shell could expand" 'for f in * [a-z]?; do echo $f ~ /*; done; ls *.sh'
kept_alike "letters beyond ASCII" $'echo caf\xc3\xa9 \xf0\x9f\x98\x80; git commit -m "\xe2\x82\xac"'
kept_alike "a quote that never closes" "echo 'open; $PUSH"
kept_alike "a text that ends in line breaks" "$PUSH"$'\n\n'
kept_alike "a carriage return" $'echo a\rb; git status\r\n'
kept_alike "the marks a list is cut at, in a command" $'echo a\x1eb; git status; echo \x1c c \x1d d \x1f e'
kept_alike "the bytes bash keeps for itself" $'echo \x01 a \x7f; git status'
kept_alike "a text shaped as a list" $'lists\x1e1\x1e0\x1e; '"$PUSH"
kept_alike "bytes that are no letter" $'echo \xff\xfe; git status'
kept_alike "260 lines, more of one length than a list by length holds" "$many"
kept_alike "those lines read again beside others of their length" "$many" "echo topic-9 line999" "echo first; $many" "echo topic-8 line998"
kept_alike "lines longer than a filed number reads whole" "$(for i in 1 2 3; do printf '%s%s\n' "$long_line" "$i"; done; for i in $(seq 1 200); do printf '%s%03d tail of the line\n' "$long_line" "$i"; done)"
every_digit="0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ@_"
mixed=""; mixed_long=""
for i in $(seq 0 199); do
  turned="${every_digit:$((i % 64))}${every_digit:0:$((i % 64))}"
  mixed+="echo $(printf '%03d' "$i") ${turned:0:9} caf"$'\xc3\xa9'" ${turned:9:20}"$'\n'
  mixed_long+="echo $(printf '%03d' "$i") $turned "$'\xe2\x82\xac'"$turned$turned $turned"$'\xc3\xa9'"$turned"$'\n'
done
kept_alike "200 lines of one length that hold every digit the number is worked out from, and letters beyond ASCII" "$mixed"
kept_alike "the same past the length a filed number reads whole" "$mixed_long" "echo $every_digit" "$mixed"
kept_alike "the bytes bash keeps for itself, held before a long reading" $'echo \x01 a \x7f; A=\'\x7f\' git status' "$many$many" "$PUSH"
was_all="${LC_ALL-}"
LC_ALL=C; export LC_ALL
kept_alike "letters beyond ASCII, counted in bytes" $'echo caf\xc3\xa9; echo caf\xc3\xa9s; git status'
if [ -n "$was_all" ]; then LC_ALL="$was_all"; else unset LC_ALL; fi

echo "merge-reader-walk: keeping a long reading costs a few steps a command (#5714)"

steps_of() {
  : > "$WORK/steps"
  ( set -T; trap 'printf x >&9' DEBUG; "$@" >/dev/null 2>&1; trap - DEBUG ) 9>> "$WORK/steps"
  wc -c < "$WORK/steps" | tr -d ' '
}
read_afresh() { ps__forget; ps__read "$1"; }
own=""
for i in $(seq 1 300); do own+="git -C sub log $(printf '%*s' "$((i % 60))" '' | tr ' ' w)$i > out"$'\n'; done
( read_afresh "$own"; printf '%s' "${PS__M_COUNT[$PS__HIT]}" > "$WORK/own.count" )
if [ "$(cat "$WORK/own.count")" = 300 ]; then pass; else fail "control: 300 lines read as $(cat "$WORK/own.count") commands"; fi
steps="$(steps_of read_afresh "$own")"
if [ "$steps" -gt 40 ]; then pass; else fail "control: keeping 300 commands counted $steps steps, too few to be the keeping"; fi
if [ "$steps" -lt 3000 ]; then pass; else fail "keeping the reading of 300 commands took $steps steps, ten or more to a command"; fi

echo "merge-reader-walk: the commands a walk rebuilds are read in one start (#5714)"

REAL_PYTHON="$(command -v python3)"
mkdir -p "$WORK/counted"
printf '#!/bin/bash\nprintf "start\\n" >> "%s"\nexec "%s" "$@"\n' "$WORK/starts" "$REAL_PYTHON" > "$WORK/counted/python3"
chmod +x "$WORK/counted/python3"
walk_asked() { mt__unread_route_walk "$1"; }
scan_asked() { ps__read "$1"; mt__fn_scan; printf '%s' "$MT__FN_HANDS" > "$WORK/hands"; }
starts_of() {
  : > "$WORK/starts"
  ( PATH="$WORK/counted:$PATH"; ps__forget; "$1" "$2"; printf '%s' "$?" > "$WORK/starts.rc" )
  printf '%s %s' "$(grep -c start "$WORK/starts")" "$(cat "$WORK/starts.rc")"
}
ran() {
  local i out=""
  for i in $(seq 1 "$1"); do out+="\"\$TOOL_$i\" list $i"$'\n'; done
  printf '%s' "$out"
}
handed() {
  local i out=""
  for i in $(seq 1 "$1"); do out+="f$i() { tool$i gh $i \"\$@\"; }"$'\n'; done
  printf '%sf1 push origin HEAD' "$out"
}
few="$(starts_of walk_asked "$(ran 3)")"; more="$(starts_of walk_asked "$(ran 24)")"
if [ "${few% *}" -ge 1 ]; then pass; else fail "control: three commands run by a name were asked with no start of the reader"; fi
if [ "$more" = "$few" ]; then pass; else fail "24 commands run by a name took [$more] starts of the reader (and the answer), where 3 took [$few]"; fi
few="$(starts_of scan_asked "$(handed 3)")"; more="$(starts_of scan_asked "$(handed 24)")"
if [ "${few% *}" -ge 1 ]; then pass; else fail "control: three functions that hand their words on were asked with no start of the reader"; fi
if [ "$more" = "$few" ]; then pass; else fail "24 functions that hand their words on took [$more] starts of the reader (and the answer), where 3 took [$few]"; fi
if [ "$(wc -w < "$WORK/hands" | tr -d ' ')" -ge 24 ]; then pass; else fail "control: of 24 functions that hand their words on, those named were [$(cat "$WORK/hands")]"; fi
got="$(starts_of walk_asked "$(ran 24)"$'\n'"M=merge"$'\n'"\"\$TOOL_30\" pr \"\$M\" 7")"
if [ "${got#* }" = 0 ]; then pass; else fail "a merge among 24 commands run by a name was answered [$got], not as a merge"; fi

echo "merge-reader-walk: a name's value is found without a look at every other name (#5714)"

picks() {
  local i
  MT__HV_NAMES=(); MT__HV_VALS=(); MT__HV_AT=(); MT__CH_NAMES=(); MT__CH_PICK=(); MT__CH_COUNT=()
  for i in $(seq 1 "$1"); do mt__hvar_set "N$i=v$i"; done
  mt__hvar_set "N2=w2"; mt__hvar_set "N2=x2"
}
picked() { mt__fill_word '$N1 ${N2} ${N3[@]} $NONE $ ${} ${N1#v}'; }
appended() { mt__hvar_set "N3+=y"; }
picks 5
appended
if [ "${MT__HV_VALS[*]}" = "v1 v2 v3 v4 v5 w2 x2 v3y" ]; then pass; else fail "adding to a name's one value left [${MT__HV_VALS[*]}]"; fi
picks 5
few="$(steps_of appended)"
picks 200
more="$(steps_of appended)"
if [ "$few" -gt 20 ]; then pass; else fail "control: adding to a name's value counted $few steps, too few to be the adding"; fi
if [ "$more" -le "$((few * 3 / 2))" ]; then pass; else fail "adding to one name's value took $more steps with 200 names set, where 5 names took $few"; fi
picks 5
picked; first="$MT__FILLED|${MT__CH_NAMES[*]}|${MT__CH_COUNT[*]}"
MT__CH_PICK[1]=2; picked; first+="|$MT__FILLED"
if [ "$first" = 'v1 v2 v3 $NONE $ ${} ${N1#v}|N1 N2 N3|1 3 1|v1 x2 v3 $NONE $ ${} ${N1#v}' ]; then pass; else fail "names filled in gave [$first]"; fi
few="$(steps_of picked)"
picks 200
more="$(steps_of picked)"
if [ "$few" -gt 40 ]; then pass; else fail "control: filling a text in counted $few steps, too few to be the filling"; fi
if [ "$more" -le "$((few * 3 / 2))" ]; then pass; else fail "filling one text in took $more steps with 200 names set, where 5 names took $few"; fi

echo "merge-reader-walk: a reader that fails, or prints less than a whole reading, has read nothing (#5714)"

BROKEN="$WORK/broken"
mkdir -p "$BROKEN"
cp -RL "$HOOK_DIR" "$BROKEN/hooks"
if [ -L "$BROKEN/hooks" ] || [ -L "$BROKEN/hooks/lib" ] || [ "$BROKEN/hooks/lib/shell-words.py" -ef "$HOOK_DIR/lib/shell-words.py" ]; then
  fail "the copy of the hooks is the hooks themselves, so nothing below may break its reader"
  mpr_harness_result
  exit 1
fi
ln -s "$HOOK_DIR/../skills" "$BROKEN/skills"
mv "$BROKEN/hooks/lib/shell-words.py" "$BROKEN/hooks/lib/whole-words.py"
cat > "$BROKEN/hooks/lib/shell-words.py" <<'PY'
import os
import signal
import subprocess
import sys

here = os.path.dirname(os.path.abspath(__file__))
whole = os.path.join(here, "whole-words.py")
if __name__ != "__main__":
    exec(compile(open(whole, encoding="utf-8").read(), whole, "exec"))
else:
    how = open(os.path.join(here, "how")).read().strip()
    got = subprocess.run([sys.executable, "-B", whole] + sys.argv[1:], stdin=sys.stdin.buffer, stdout=subprocess.PIPE)
    said = got.stdout
    if sys.argv[1:2] == ["read-each"] and how.startswith("each-"):
        with open(os.path.join(here, "each-asked"), "a") as asked:
            asked.write(how + "\n")
        if how == "each-killed":
            os.kill(os.getpid(), signal.SIGKILL)
        said = {"each-garbage": b"no reading at all\n", "each-nothing": b"", "each-half": said[:len(said) // 2],
                "each-none": b" ".join([b"0:0"] * int(sys.argv[2])) + b"\x1e"}[how]
    if sys.argv[1:2] == ["read-lists"] and how in ("killed", "garbage", "nothing", "half", "short", "piece", "more", "none", "word"):
        cut = said.split(b"\x1e")
        if how == "killed":
            sys.stdout.buffer.write(said[:len(said) // 2])
            sys.stdout.flush()
            os.kill(os.getpid(), signal.SIGKILL)
        elif how == "garbage":
            said = b"no reading at all\n"
        elif how == "nothing":
            said = b""
        elif how == "half":
            said = said[:len(said) // 2]
        elif how == "short":
            said = b"\x1e".join(cut[:-1])
        elif how == "piece":
            said = b"\x1e".join(cut[:4] + cut[5:])
        elif how == "more":
            said = b"\x1e".join(cut[:1] + [b"%d" % (int(cut[1]) + 1)] + cut[2:])
        elif how == "none":
            said = b"lists\x1e0\x1e0\x1e0" + b"\x1cend" * 12
        elif how == "word":
            said = b"\x1e".join(cut[:-3] + [b"end\x1cx[$(>ran)]"] + cut[-2:])
    sys.stdout.buffer.write(said)
    sys.exit(got.returncode)
PY
printf '%s\n' '#!/bin/bash' "$MERGE 7 --squash" > "$FEAT/merge-ship.sh"
printf '%s\n' '#!/bin/bash' 'echo kept' > "$FEAT/merge-kept.sh"

broken_reads() {
  printf '%s\n' "$1" > "$BROKEN/hooks/lib/how"
  ( cd "$FEAT" && PS_SHELL_WORDS="$BROKEN/hooks/lib/shell-words.py"
    ps__read "${2:-$PUSH origin main}"; rc=$?
    ps_is_git_push "${2:-$PUSH origin main}"; printf '%s %s %s %s' "$rc" "$PS__READ_NONE" "$?" "${#PS__R_TEXT[@]}" ) 2>&1
}
got="$(broken_reads whole)"
if [ "$got" = "0  0 1" ]; then pass; else fail "control: the copy whose reader is whole answered [$got] for a push, not [0  0 1]"; fi
for how in killed garbage half short piece more word; do
  got="$(broken_reads "$how")"
  if [ "$got" = "1 failed 0 0" ]; then pass; else fail "a reader that prints $how: a push was answered [$got], not [1 failed 0 0] (no reading, a push all the same, nothing kept)"; fi
done
marked=$'echo \x7f; '"$PUSH origin main"
got="$(broken_reads whole "$marked")"
if [ "$got" = "0  0 4" ]; then pass; else fail "control: a push beside a letter no list holds was answered [$got], not [0  0 4]"; fi
for how in half short; do
  got="$(broken_reads "$how" "$marked")"
  if [ "$got" = "1 failed 0 0" ]; then pass; else fail "a reader that prints $how of a reading kept a record at a time: a push was answered [$got], not [1 failed 0 0]"; fi
done
for how in nothing none; do
  got="$(broken_reads "$how")"
  if [ "$got" = "1 empty 0 0" ]; then pass; else fail "a reader that prints $how: a push was answered [$got], not [1 empty 0 0]"; fi
done
among="$(ran 24)"$'\n'"M=merge"$'\n'"\"\$TOOL_30\" pr \"\$M\" 7"
broken_walk() {
  printf '%s\n' "$1" > "$BROKEN/hooks/lib/how"
  ( PS_SHELL_WORDS="$BROKEN/hooks/lib/shell-words.py"
    mt__unread_route_walk "$among"; printf '%s %s ' "$?" "$MT_ROUTE_KIND"
    mt__unread_route_walk "$(ran 24)"; printf '%s ' "$?"
    ps__read "$(handed 24)"; mt__fn_scan; printf '%s' "$MT__FN_HANDS" ) 2>&1
}
whole="$(broken_walk whole)"
case "$whole" in "0 variable 1 "*" f24 "*) pass ;; *) fail "control: the walk of a merge, of none, and the functions that hand their words on were [$whole]" ;; esac
for how in each-killed each-garbage each-nothing each-half each-none; do
  rm -f "$BROKEN/hooks/lib/each-asked"
  got="$(broken_walk "$how")"
  if [ -s "$BROKEN/hooks/lib/each-asked" ]; then pass; else fail "control: the walks never asked the reader that prints $how for several commands at once"; fi
  if [ "$got" = "$whole" ]; then pass; else fail "a reader that prints $how for several commands at once: the walks answered [$got], not [$whole]"; fi
done
if [ ! -e "$FEAT/ran" ]; then pass; else fail "what a broken reader printed was run"; fi

broken_gate() {
  local out rc
  out="$(printf '{"tool_name":"Bash","tool_input":{"command":%s},"cwd":%s}' "$(json "$2")" "$(json "$FEAT")" \
    | (cd "$FEAT" && HOME="$WORK/home" PATH="$3" bash "$BROKEN/hooks/$1" 2>&1))"; rc=$?
  printf '%s\nexit=%s\n' "$out" "$rc"
}
WITH="$WORK/bin:$PATH"
WITHOUT="$WORK/bin:$NOPY"
ln -s "$(command -v jq)" "$NOPY/jq" 2>/dev/null || :
if PATH="$WITHOUT" command -v python3 >/dev/null 2>&1; then fail "control: python3 is found among the tools of the run that is to have none"; else pass; fi
count=0
reads_nothing=0
while IFS= read -r h; do
  [ -n "$h" ] || continue
  count=$((count + 1))
  printf 'whole\n' > "$BROKEN/hooks/lib/how"
  out="$(broken_gate "$h" "bash merge-kept.sh" "$WITH")"
  if refused "$out"; then fail "control: $h refused a script that merges nothing, its reader whole: $out"; else pass; fi
  for how in killed garbage half; do
    printf '%s\n' "$how" > "$BROKEN/hooks/lib/how"
    out="$(broken_gate "$h" "bash merge-ship.sh" "$WITH")"
    if refused "$out"; then pass; else fail "$h let a script that merges through, its reader printing $how: $out"; fi
  done
  out="$(broken_gate "$h" "bash merge-kept.sh" "$WITHOUT")"
  case "$out" in
    *"python3 is not on PATH"*) reads_nothing=$((reads_nothing + 1)); pass ;;
    *) if refused "$out"; then fail "control: $h refused a script that merges nothing with no python3, and not for want of python3: $out"; else pass; fi ;;
  esac
  out="$(broken_gate "$h" "bash merge-ship.sh" "$WITHOUT")"
  if refused "$out"; then pass; else fail "$h let a script that merges through with no python3: $out"; fi
done <<< "$merge_gates"
if [ "$count" -gt 0 ]; then pass; else fail "no merge gate was listed, so the rows above were asked of none"; fi
if [ "$reads_nothing" -lt "$count" ]; then pass; else fail "control: every merge gate refuses any command with no python3, so no row above shows one telling a merge from another script"; fi

mpr_harness_result
