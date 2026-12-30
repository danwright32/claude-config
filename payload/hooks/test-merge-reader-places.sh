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
. "$HOOK_DIR/lib/test_bad_byte_locale.sh" || {
  echo "FAIL: $(basename "$0"): lib/test_bad_byte_locale.sh is missing, so there is no UTF-8 locale to ask in. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
mpr_make_feat
mpr_gates

MERGE="gh pr me""rge"
PUSH="git pu""sh"

had_all="${LC_ALL+set}"; was_all="${LC_ALL-}"
UTF8_LOCALE="$(bad_byte_locale)" || :
in_locale() {
  local letter=$'\xc3\xa9'
  if [ "$1" = C ]; then LC_ALL=C; export LC_ALL; [ "${#letter}" = 2 ]; return; fi
  LC_ALL="$UTF8_LOCALE"; export LC_ALL
  [ "${#letter}" = 1 ]
}
locale_back() {
  if [ -n "$had_all" ]; then LC_ALL="$was_all"; export LC_ALL; else unset LC_ALL; fi
}
locale_held() {
  if in_locale "$1"; then pass; else fail "control: the $1 locale did not take effect, so what follows is not asked in it"; fi
}

echo "merge-reader-places: a walk is over the commands it is about, not every command (#5926)"

steps_of() {
  : > "$WORK/steps"
  ( set -T; trap 'printf x >&9' DEBUG; "$@" >/dev/null 2>&1; trap - DEBUG ) 9>> "$WORK/steps"
  wc -c < "$WORK/steps" | tr -d ' '
}
long_script() {
  local i n out=""
  out+='run() { "$@"; }; say() { echo "$1"; }'$'\n'"X=echo; \$X hello \"\$1\""$'\n'
  out+="trap 'rm -f x' EXIT; git status; A=1 B=2 ls; gh pr view 7; say push"$'\n'
  for ((i = 1; i <= $1; i++)); do n=$((1000 + i)); out+="ls dir$((i % 7)) file${n#1}"$'\n'; done
  SCRIPT="${out%$'\n'}"
}
long_script 60; short="$SCRIPT"; long_script 660; long="$SCRIPT"
walks() {
  case "$1" in
    names) MT__FN_NAMES_OF=""; mt__fn_names ;;
    functions) MT__FN_NAMES_OF=""; mt__fn_scan ;;
    programs) MT__FN_FILE_DEFS=" "; mt__handed_inert '$X' ;;
    hidden) mt__push_hidden "$2" ;;
    pushes) mt__push_handed "$2" ;;
    unplaced) mt__git_unplaced "$2" ;;
    values) mt__hv_gather "$2" ;;
    git) ps_is_git_push "$2" ;;
    gh) mt__is_pr_merge_read "$2" ;;
    tools) mt__runs_wrapper "$2" ;;
  esac
}
for walk in names functions programs hidden pushes unplaced values git gh tools; do
  a="$short"; b="$long"
  case "$walk" in
    hidden) a+=$'\n'"git log {a,b}"; b+=$'\n'"git log {a,b}" ;;
    gh) a+=$'\n'"echo merge"; b+=$'\n'"echo merge" ;;
  esac
  ps__forget
  ps__read "$a"; few="$(steps_of walks "$walk" "$a")"
  ps__read "$b"; more="$(steps_of walks "$walk" "$b")"
  if [ "${PS__M_COUNT[$PS__HIT]}" -gt 660 ]; then pass; else fail "control: the long script was read as ${PS__M_COUNT[$PS__HIT]} commands"; fi
  if [ "$few" -gt 5 ]; then pass; else fail "control: the walk for $walk counted $few steps over the short script, too few to be a walk"; fi
  if [ "$more" -le "$((few + 30))" ]; then pass; else fail "the walk for $walk took $more steps over a script of 600 more plain commands, where it took $few without them"; fi
done

echo "merge-reader-places: a list that is rightly empty sends no walk back over every command (#5926)"

plain_after() {
  local i n out="$2"$'\n'
  for ((i = 1; i <= $1; i++)); do n=$((1000 + i)); out+="ls dir$((i % 7)) file${n#1}"$'\n'; done
  SCRIPT="${out%$'\n'}"
}
held_texts=()
while IFS='|' read -r walk what; do
  held_texts+=("$what"); what="$(printf '%b' "$what")"
  plain_after 60 "$what"; a="$SCRIPT"; plain_after 660 "$what"; b="$SCRIPT"
  case "$walk" in subcommands) asks=git ;; requests) asks=gh ;; *) asks="$walk" ;; esac
  ps__forget
  ps__read "$a"; few="$(steps_of walks "$asks" "$a")"
  ps__read "$b"; more="$(steps_of walks "$asks" "$b")"
  ps__read "$b"; ps__places "$walk"; unasked="${#PS__PLACES[@]}"
  if [ "${PS__M_COUNT[$PS__HIT]}" -gt 660 ] && [ "$few" -gt 5 ]; then pass; else fail "control: [$what] was read as ${PS__M_COUNT[$PS__HIT]} commands, and its walk for $walk counted $few steps"; fi
  if [ "$unasked" = 0 ]; then pass; else fail "the walk for $walk was sent over $unasked commands of a script that holds none it is about: [$what]"; fi
  if [ "$more" -le "$((few + 30))" ]; then pass; else fail "the walk for $walk took $more steps over 600 more plain commands behind [$what], where it took $few without them"; fi
done <<'ROWS'
names|$PY x.py; ${RUN} a; ls alias
values|curl localhost:80; git config --local a b; ls export; echo a+=b; ./local x
values|-export A; :local b; @declare c; a,b+=c; 1a+=b; ls\0040readonly
hidden|bootstrap a; ls trap; echo push; git log a; echo {a,b}
functions|git log "$1"; ./tool.sh "$@"; rtk ls "$2"
functions|echo "$1"; { ls; }; git $A x; $X a; "$@"; ${1} b
pushes|git log "$A"; rtk legit $B; echo '$C'; A=pus ls h
unplaced|git log; rtk legit x; bash tool.sh; echo 'known only as it runs'; ls brace
programs|A=1; ls "$dir"; B=2 ls; export C=3; sudo ls $D
programs|"$@" x; $(which ls) a; $1 b
programs|" $X" a; sudo " $X" b
subcommands|ls git; rtk legit; echo 'git log'; GIT log; echo push
requests|ls gh; rtk high; echo 'gh pr view'; echo merge
ROWS

echo "merge-reader-places: an emptied list is caught wherever the reading holds what the walk is about (#5926)"

no_places=""; for i in $(seq 1 27); do no_places+=$'\x1e'; done; no_places+=end
emptied() {
  local listed
  ps__forget; ps__read "echo a first reading"; ps__read "$2"
  ps__places "$1"; listed="${#PS__PLACES[@]}"
  if [ -n "${PS__M_PLACES[$PS__HIT]-}" ] && [ "$listed" -gt 0 ] && [ "$listed" -lt "${PS__M_COUNT[$PS__HIT]}" ]; then pass
  else fail "control: the reader listed $listed of ${PS__M_COUNT[$PS__HIT]} commands for $1 in [$2], so emptying its list shows nothing"; fi
  PS__M_PLACES[$PS__HIT]="$no_places"
  ps__places "$1"
  if [ "${#PS__PLACES[@]}" = "${PS__M_COUNT[$PS__HIT]}" ]; then pass
  else fail "the emptied list for $1 was believed for [$2]: ${#PS__PLACES[@]} of ${PS__M_COUNT[$PS__HIT]} commands walked"; fi
}
for at in UTF-8 C; do
  locale_held "$at"
  while IFS='|' read -r walk what; do
    [ "$at" = C ] || held_texts+=("$what")
    emptied "$walk" "$(printf '%b' "$what")"
  done <<'ROWS'
names|ls; f() { ls; }; ls
names|f() { ls; }; ls
names|ls; alias a=b
names|alias a=b; ls
names|ls; caf\0303\0251() ( ls ); ls
values|ls; A=1
values|A=1 ls; ls
values|ls; export A
values|declare -x A; ls
values|ls; local a
values|ls; readonly a
values|ls; typeset a
values|ls; A+=x
values|_a1+=x; ls
values|ls; \0303\0251+=x
values|ls; \0302\0240export A
values|ls; \0343\0200\0200local A
hidden|ls; trap 'git push' EXIT
hidden|trap 'ls\ngit push' EXIT; ls
hidden|ls; git {status,log}
hidden|git \0044{SUB} x; ls
functions|ls; f() { "\0044@"; }; ls
functions|ls; f() ( ls ); { ls; }; git \0044A; ls
functions|f() { git "\00441"; }; ls; ls
programs|ls; \0044X push
programs|X=echo; ls; \0044{X} push
programs|ls; sudo "\0044X" push
programs|ls; A=1 env "\0044"X push
programs|ls; nohup \0044{X:-a} b
programs|ls; \0044\0303\0251 push
pushes|ls; echo push
pushes|ls; A=push
pushes|ls; git \0044A
unplaced|ls; GIT log
unplaced|ls; trap ls EXIT
unplaced|ls; bash -c "\0044X"
unplaced|ls; git p origin
unplaced|ls; g{i,\0044X}t push
subcommands|ls; git log
requests|ls; gh pr view
ROWS
  locale_back
done

echo "merge-reader-places: each check of an empty list asks what the reader's rule asks, no more and no less (#5926)"

while IFS= read -r what; do held_texts+=("$what"); done <<'TEXTS'
ls; $X; ls
ls; "$X"y a; '$X' a; \\\\$X a
ls; "$@" a; $1 a; ${1} b; $$ a; $? b
ls; " $X" a; "" $X; {$X a
ls; A=1 { $X a; }; ls
if $X; then ls; fi; ! ls
case $A in b) ls c;; esac
xargs $X; ls
command "$X" a; ls
$"X" a; ls
ls; $'X' a
eval "$X"; ls
eval "ls $X"; sh -c "ls $X"
sh -c '$X a'; ls
trapush a; ls
traps push; ls
builtin trap ls EXIT; ls
ls; trapeze; ls trap
rtk trap a; ls
rtk git log; ls
rtk gh pr list; ls
/usr/bin/gh pr list; ls
sudo git status; ls
git; ls
git log {a,b}; ls
git "$@" a; ls
git `ls` a; ls
git "a b"; ls
git --odd x; ls
xargs git; ls
GIT; ls
g{i,o}t log; ls
{git,ls} log; ls
. ./trap.sh; ls
source a.sh; ls
./push.sh a; ls
exported a; ls
"export" A; ls
\\export A; ls
(export A); ls
{ local a; }; ls
if export A; then ls; fi
\t\0013export A; ls
A[0]+=1; ls
A+=(b); ls
a.b+=c; a-b+=c; a+b+=c
"a"+=b; ls
a+==b; +=b; ls
\0303\0251=3; ls
\0303\0240+=x; ls
echo \0303\0251+=x; ls
ls; echo {a,b}; { ls; }
function f { ls; }; ls
f() { ls; }; g() { git "$1"; }; alias a=b
f() if true; then "$@"; fi; ls
}; ls
ls }; ls {
echo F: V:; ls
cd "$1"; ls
echo "a\nexport B"; ls
echo 'a\n$X b'; ls
ls; sudo " $X" a
ls; '"$X"' a
ls; sudo '"$X"' a; "'$X'" b
ls; "'$X'" a
ls; sudo "'$X'" a
ls; \\"$X a; \\'$X b
ls; sudo \\"$X a
ls; ""$X a
ls; ''"$X" a; sudo ''"$X" b
ls; sudo "a"$X b
ls; "$"{X} a
ls; "$"'X' a; $\\X b
ls; $"$X" a
ls; ${!X} a; "$ X" b
ls; '\n$X' a; "\n$X" b
ls; sudo \\\n$X a
ls; "$'X'" a
ls; \0303\0251export A
ls; \0342\0200\0224export A
ls; \0342\0200\0224+=x
ls; \0302\0262+=x
ls; \0303\0251$X a
ls; \0302\0240$X a
ls; \0302\0240alias a=b
ls; $\0342\0200\0224 a
ls; $\0302\0262 a
ls; sudo "$"{X} a
ls; sudo "$"'X' a; sudo $\\X b
ls; sudo $"$X" a
ls; sudo $''$X a
ls; sudo "\n$X" a
ls; sudo -u b env A=1 "$X" a
ls; sudo ${X} a
TEXTS
wider_than_the_rule='values|ls; \0342\0200\0224+=x
programs|ls; $\0342\0200\0224 a
'
swept=0; swept_held=0; swept_bare=0; excepted=0
ps__forget; ps__read "echo a first reading"
for what in "${held_texts[@]}"; do
  written="$what"; what="$(printf '%b' "$what")"; off=""
  ps__read "$what"
  placed="${PS__M_PLACES[$PS__HIT]-}"
  if [ -z "$placed" ]; then fail "control: [$what] was read with no places"; continue; fi
  IFS=$'\x1e' read -r -d '' -a counts <<< "$placed" || :
  for at in UTF-8 C; do
    in_locale "$at" || off+=" (the $at locale did not take effect)"
    k=0
    for walk in names functions hidden pushes unplaced values programs subcommands requests; do
      listed="${counts[$k]}"; k=$((k + 1))
      PS__M_PLACES[$PS__HIT]="$no_places"; ps__places "$walk"; swept=$((swept + 1))
      if [ "$listed" = 0 ]; then
        swept_bare=$((swept_bare + 1)); [ "${#PS__PLACES[@]}" != 0 ] || continue
        case $'\n'"$wider_than_the_rule" in
          *$'\n'"$walk|$written"$'\n'*) excepted=$((excepted + 1)) ;;
          *) off+=" $walk in $at (the reader lists none, and the check walks all)" ;;
        esac
      else
        swept_held=$((swept_held + 1)); [ "${#PS__PLACES[@]}" = "${PS__M_COUNT[$PS__HIT]}" ] || off+=" $walk in $at (the reader lists $listed, and the check believes none)"
        PS__M_PLACES[$PS__HIT]="$placed"; ps__places "$walk"
        [ "${#PS__PLACES[@]}" = "$listed" ] || off+=" $walk in $at (the reader counts $listed, and the walk is given ${#PS__PLACES[@]})"
      fi
    done
    locale_back
  done
  PS__M_PLACES[$PS__HIT]="$placed"
  if [ -z "$off" ]; then pass; else fail "[$what] is judged otherwise by the check than by the reader's rule:$off"; fi
done
if [ "$swept" -gt 1500 ] && [ "$swept_held" -gt 300 ] && [ "$swept_bare" -gt 300 ]; then pass
else fail "control: only $swept lists were compared, $swept_held of them holding a command and $swept_bare holding none"; fi
if [ "$excepted" = 4 ]; then pass; else fail "$excepted checks were wider than their rule where the test allows it, and 4 are named: two texts, in two locales"; fi

echo "merge-reader-places: a script's file is read once, for the functions it defines and for its pushes (#5926)"

REAL_PYTHON="$(command -v python3)"
mkdir -p "$WORK/counted"
printf '#!/bin/bash\n[ "$2" != read-lists ] || printf "start\\n" >> "%s"\nexec "%s" "$@"\n' "$WORK/starts" "$REAL_PYTHON" > "$WORK/counted/python3"
chmod +x "$WORK/counted/python3"
printf '%s\n' '#!/bin/bash' 'echo() { printf "%s\n" "$1"; }' 'echo push' 'git status' > "$FEAT/says-push.sh"
: > "$WORK/starts"
( PATH="$WORK/counted:$PATH"; ps__forget; MT_SESSION_DIR="$FEAT"; mt__script_route "bash says-push.sh"; printf '%s' "$?" > "$WORK/starts.rc" )
got="$(grep -c start "$WORK/starts") $(cat "$WORK/starts.rc")"
if [ "$got" = "2 1" ]; then pass; else fail "a script that defines echo and names a push took [$got] (readings, and the answer), not [2 1]: one of the command and one of the file"; fi

echo "merge-reader-places: a merge tool is found wherever it was, and a command naming none is no error (#5926)"

runs_tool() { ( set -u; ps__forget; [ "$2" = unread ] || ps__read "$1" || :; mt__runs_wrapper "$1" ) 2>&1; printf '%s' "$?"; }
while IFS='|' read -r want line; do
  for how in held unread; do
    got="$(runs_tool "$(printf '%b' "$line")" "$how")"
    if [ "$got" = "$want" ]; then pass; else fail "[$line], its reading $how, was answered [$got], not [$want]"; fi
  done
done <<'ROWS'
1|A=1
1|A=1; B=2
1|ls; echo a
1|npm run merge-ready -- 7
1|cat scripts/merge-when-green.sh
1|python3 tools/wait_for_checks.py 7
0|ls; npm run merge -- 7
0|A=1 ./scripts/merge-when-green.sh 7
0|bash scripts/merge-when-green.sh 7
0|rtk ./scripts/merge-when-green.sh 7
0|$PY tools/wait_for_checks.py 7 --merge
1|"a\nb"/merge-when-green.sh 7
0|ls 'a\nb'; .github/scripts/merge-pr.sh 7
ROWS
( set -u; ps__forget; ps__read "A=1"; for walk in names functions hidden pushes unplaced values git gh tools; do walks "$walk" "A=1"; done; echo whole ) > "$WORK/bare" 2>&1
if [ "$(cat "$WORK/bare")" = whole ]; then pass; else fail "a command that only sets a name stopped a walk: $(cat "$WORK/bare")"; fi

echo "merge-reader-places: every walk answers as it does over every command (#5926)"

answers() {
  local t="$1" walk rc
  if [ "$3" = whole ]; then
    ps__places() {
      local k="${PS__M_FIRST[$PS__HIT]}" end
      end=$((k + PS__M_COUNT[PS__HIT])); PS__PLACES=()
      while [ "$k" -lt "$end" ]; do PS__PLACES[${#PS__PLACES[@]}]="$k"; k=$((k + 1)); done
    }
  fi
  MT_SESSION_DIR="$FEAT"; MT__FN_FILE_DEFS=" "; MT__PUSH_WHOLE="$t"; MT__PUSH_SCRIPT="$2"
  ps__read "$t"; rc=$?
  printf 'read %s\n' "$rc"
  [ "$rc" != 1 ] || return 0
  for walk in names functions; do MT__FN_NAMES_OF=""; walks "$walk" "$t"; ps__read "$t" || :; done
  printf 'names [%s] alias %s defs [%s] hands [%s] read %s\n' "$MT__FN_NAMES" "$MT__FN_ALIAS" "$MT__FN_DEFS" "$MT__FN_HANDS" "$MT__FN_READ"
  for walk in '$X' '${Y}' '"$X"' echo; do
    MT__FN_NAMES_OF=""; mt__handed_inert "$walk"; printf 'inert %s %s\n' "$walk" "$?"
  done
  for walk in hidden pushes unplaced values git gh; do
    ps__read "$t" || :
    MT__PUSH_FRONT=""; MT_ROUTE_KIND=""; MT_ROUTE_WHY=""
    walks "$walk" "$t"; rc=$?
    printf '%s %s [%s] [%s] [%s]\n' "$walk" "$rc" "$MT__PUSH_FRONT" "$MT_ROUTE_KIND" "$MT_ROUTE_WHY"
  done
  printf 'values [%s] [%s]\n' "${MT__HV_NAMES[*]-}" "${MT__HV_VALS[*]-}"
}
answered=0
alike() {
  local script="${2:-0}"
  ( ps__forget; answers "$1" "$script" placed ) > "$WORK/placed" 2>&1
  ( ps__forget; answers "$1" "$script" whole ) > "$WORK/whole" 2>&1
  answered=$((answered + 1))
  if [ -s "$WORK/whole" ] && cmp -s "$WORK/placed" "$WORK/whole"; then pass
  else fail "[$1] was answered otherwise than by a walk over every command: $(diff "$WORK/placed" "$WORK/whole" | cut -c1-300 | head -4)"; fi
}
locale_held UTF-8
alike "$short"
alike "f() { \"\$@\"; }; f $PUSH origin main" 1
alike "f() { git \"\$1\" origin; }; f push"
alike "f() { git \"\$1\" origin; }; f push" 1
alike "f() if true; then \"\$@\"; fi; f push; g() ( \$1 x ); g push"
alike "f() { { \"\${@:2}\"; }; }; h() { f \"\$@\"; }; h a push origin"
alike $'f() {\n  echo a\n}\n\xc2\xa0}\n"$@"; f push'
alike "trap '$PUSH origin HEAD:main' EXIT; trap 'ls' EXIT"
alike "builtin trap \"\$X\" EXIT; command trap 'git \$Y' 0; trap - INT; trap \$GO now"
alike 'git {status,-s}; git pus{h..h} origin; git "${A[@]}"; git ${SUB} x'
alike 'S=push; git "$S" origin main'
alike "export S='push' T=\"push\"; git \$S; git \`echo push\`"
alike "X=echo; \$X $PUSH; Y=arch; \${Y} gh pr view"
alike "X=echo; X+=a; \$X push; X[0]=b; \${Y} push"
alike "X=printf; read X; \$X push a; Y=test Z=1 ls; \${Y} push"
alike "export X=echo; \$X $PUSH; local Y; \${Y} $PUSH"
alike "X=echo; alias echo='sh -c'; \$X push"
alike "X=echo; echo() ( \"\$@\" ); \$X push; \"\$X\" push"
alike "GIT push origin; Git status; sudo GIT log"
alike 'eval "$CMD git"; bash -c "$X git"; g{i,o}t push; {git,ls} push; eval $(git x)'
alike 'git -C $(echo . push) origin; git --odd push x; xargs git; git p origin'
alike $'A=1; B+=2; C=(a b); C+=(c); export D="x\ny" E; A=3 B=4 ls; declare -x F=6; readonly G=7; typeset H'
alike $'\n\texport \\\n  Q=1; "export" R=2; \xc3\xa9=3; \xc3\xa9+=4; _x+=5'
alike "$MERGE 7; gh api x; gh pr view; rtk gh pr list; /usr/bin/gh pr list"
alike $'echo caf\xc3\xa9 push; caf\xc3\xa9() { "$@"; }; caf\xc3\xa9 git push'
alike "echo 'open; $PUSH; f() { \"\$@\"; }"
alike $'echo \x1c a; f() { "$@"; }; f push'
alike "# only a comment that names push"
alike "$long"$'\n'"trap '$PUSH' EXIT" 1
locale_held C
alike $'echo caf\xc3\xa9 push; caf\xc3\xa9() { "$@"; }; caf\xc3\xa9 git push; \xc3\xa9+=4'
alike $'f() {\n  echo a\n}\n\xc2\xa0}\n"$@"; f push; X=echo; $X caf\xc3\xa9 push'
locale_back
if [ "$answered" -gt 25 ]; then pass; else fail "control: only $answered commands were compared"; fi

echo "merge-reader-places: a reader whose places are missing or damaged changes no answer (#5926)"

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
import subprocess
import sys

here = os.path.dirname(os.path.abspath(__file__))
whole = os.path.join(here, "whole-words.py")
if __name__ != "__main__":
    exec(compile(open(whole, encoding="utf-8").read(), whole, "exec"))
else:
    how = open(os.path.join(here, "how")).read().strip()
    fed = sys.stdin.buffer.read()
    asks = sys.argv[1:6] if how == "unnumbered" else sys.argv[1:]
    got = subprocess.run([sys.executable, "-B", whole] + asks, input=fed, stdout=subprocess.PIPE)
    said = got.stdout
    pieces = said.split(b"\x1c")
    if sys.argv[1:2] == ["read-lists"] and how != "whole" and len(pieces) == 14:
        with open(os.path.join(here, "asked"), "a") as asked:
            asked.write(how + "\n")
        lists = pieces[12].split(b"\x1e")
        walks = len(lists) // 3
        some = [k for k in range(walks) if lists[2 * walks + k]]
        if how == "gone":
            del pieces[12]
        elif how == "blank":
            pieces[12] = b""
        elif how == "garbage":
            pieces[12] = b"no places at all"
        elif how == "half":
            pieces[12] = pieces[12][:len(pieces[12]) // 2]
        elif how == "word":
            pieces[12] = pieces[12].replace(b"end", b"x[$(>ran)]\x1eend")
        else:
            for k in some:
                held = lists[2 * walks + k].split(b" ")
                if how == "dropped":
                    held = held[1:]
                elif how == "moved":
                    held[-1] = b"%d" % (int(held[-1]) + 1)
                elif how == "beyond":
                    held = [b"%d" % (int(at) + 90000) for at in held]
                    lists[walks + k] = b"%d" % sum(map(int, held))
                elif how == "before":
                    held = [b"0" for at in held]
                    lists[walks + k] = b"0"
                elif how == "none":
                    held = []
                    lists[k] = lists[walks + k] = b"0"
                elif how == "inside" and len(held) > 1 and not fed.startswith(b'trap "'):
                    held = held[:-1]
                    lists[k], lists[walks + k] = b"%d" % len(held), b"%d" % sum(map(int, held))
                elif how == "swapped":
                    lists[k], lists[walks + k] = lists[walks + k], lists[k] + b"1"
                lists[2 * walks + k] = b" ".join(held)
            pieces[12] = b"\x1e".join(lists)
        said = b"\x1c".join(pieces)
    sys.stdout.buffer.write(said)
    sys.exit(got.returncode)
PY
DAMAGE="gone blank garbage half word dropped moved beyond before none swapped"
first_kept="echo a first reading, so no place of the next is nought"
broken_answers() {
  printf '%s\n' "$1" > "$BROKEN/hooks/lib/how"
  ( cd "$FEAT" && PS_SHELL_WORDS="$BROKEN/hooks/lib/shell-words.py"
    ps__forget; ps__read "$first_kept"; answers "$2" 1 "${3:-placed}" ) 2>&1
}
count=0
while IFS= read -r line; do
  [ -n "$line" ] || continue
  whole="$(broken_answers whole "$line")"
  right="$( (ps__forget; ps__read "$first_kept"; answers "$line" 1 whole) 2>&1)"
  if [ "$whole" = "$right" ]; then pass; else fail "control: the copy whose reader is whole answered [$line] otherwise"; fi
  for how in $DAMAGE; do
    rm -f "$BROKEN/hooks/lib/asked"
    got="$(broken_answers "$how" "$line")"
    if [ -s "$BROKEN/hooks/lib/asked" ]; then count=$((count + 1)); else fail "control: the reader that prints its places $how was never asked"; fi
    if [ "$got" = "$right" ]; then pass; else fail "a reader whose places are $how: [$line] was answered [$got], not [$right]"; fi
  done
done <<LINES
f() { "\$@"; }; f $PUSH origin main
f() { git "\$1" origin; }; f push
trap '$PUSH origin HEAD:main' EXIT; X=echo; \$X push
echo() { "\$@"; }; X=echo; \$X $PUSH; $MERGE 7; A=push; git \$A
GIT push origin; git p origin; alias echo=sh; $PUSH origin main
LINES
line='trap "trap ls EXIT; GIT push origin" EXIT'
whole="$(broken_answers whole "$line" whole)"
if [ "$(broken_answers whole "$line")" = "$whole" ]; then pass; else fail "[$line] was answered otherwise than by a walk over every command"; fi
if [ "$(broken_answers inside "$line" whole)" = "$whole" ]; then pass; else fail "control: the walk over every command believed a wrong list for a text it read on its way, so it can hide a fault it shares: [$line]"; fi
if [ "$(broken_answers inside "$line")" != "$whole" ]; then pass; else fail "control: a wrong list for a text read inside a walk changed no answer, so the row above shows nothing: [$line]"; fi
if [ "$count" -gt 50 ]; then pass; else fail "control: a damaged reader was asked $count times"; fi

echo "merge-reader-places: a later reading files a length already filed by number that way too, never one text at a time (#5926)"

later=""
for ((i = 801; i <= 860; i++)); do later+="ls dir$((i % 7)) file$i"$'\n'; done
later="${later%$'\n'}"
filed_one_by_one() {
  printf '%s\n' "$1" > "$BROKEN/hooks/lib/how"
  : > "$WORK/one-by-one"; : > "$WORK/found"
  (
    cd "$FEAT" && PS_SHELL_WORDS="$BROKEN/hooks/lib/shell-words.py"
    one="ls dir3 file801"
    ps__forget; ps__read "$long"
    printf 'keyed %s' "${PS__M_KEYED[$((${#one} * 2 + 1))]-}" > "$WORK/found"
    set -T; trap '[ "${FUNCNAME[0]-}" != ps__file_each ] || printf x >&9' DEBUG
    ps__read "$later"
    trap - DEBUG; set +T
    for one in "ls dir3 file801" "ls dir6 file860"; do
      ps__held "$one" && [ "${PS__R_TEXT[${PS__M_FIRST[$PS__HIT]}]}" = "$one" ] && printf ' found' >> "$WORK/found"
    done
  ) 9>> "$WORK/one-by-one"
  FILED="$(wc -c < "$WORK/one-by-one" | tr -d ' ') $(cat "$WORK/found")"
}
filed_one_by_one whole
if [ "$FILED" = "0 keyed 1 found found" ]; then pass; else fail "the second script's commands were filed one at a time, or not found again: [$FILED], not [0 keyed 1 found found]"; fi
filed_one_by_one unnumbered
if [ "${FILED%% *}" -gt 50 ] && [ "${FILED#* }" = "keyed 1 found found" ]; then pass; else fail "control: a reader told nothing of the lengths filed by number should leave bash to file each text: [$FILED]"; fi

printf '%s\n' '#!/bin/bash' 'g() { "$@"; }' "g $MERGE 7 --squash" > "$FEAT/handed-ship.sh"
printf '%s\n' '#!/bin/bash' "$MERGE 7 --squash" > "$FEAT/plain-ship.sh"
printf '%s\n' '#!/bin/bash' 'echo kept' > "$FEAT/kept.sh"
broken_gate() {
  local out rc
  out="$(printf '{"tool_name":"Bash","tool_input":{"command":%s},"cwd":%s}' "$(json "$2")" "$(json "$FEAT")" \
    | (cd "$FEAT" && HOME="$WORK/home" PATH="$WORK/bin:$PATH" bash "$BROKEN/hooks/$1" 2>&1))"; rc=$?
  printf '%s\nexit=%s\n' "$out" "$rc"
}
asked=0
while IFS= read -r h; do
  [ -n "$h" ] || continue
  asked=$((asked + 1))
  for line in "bash handed-ship.sh" "bash plain-ship.sh" "g() { \"\$@\"; }; g $MERGE 7"; do
    printf 'whole\n' > "$BROKEN/hooks/lib/how"
    whole="$(broken_gate "$h" "$line")"
    if refused "$whole"; then pass; else fail "control: $h let [$line] through, its reader whole: $whole"; fi
    for how in gone none dropped; do
      printf '%s\n' "$how" > "$BROKEN/hooks/lib/how"
      out="$(broken_gate "$h" "$line")"
      if [ "$out" = "$whole" ]; then pass; else fail "$h answered [$line] otherwise with its places $how: $out"; fi
    done
  done
  printf 'none\n' > "$BROKEN/hooks/lib/how"
  out="$(broken_gate "$h" "bash kept.sh")"
  if refused "$out"; then fail "$h refused a script that merges nothing, the places left out: $out"; else pass; fi
done <<< "$merge_gates"
if [ "$asked" -gt 0 ]; then pass; else fail "no merge gate was listed, so the rows above were asked of none"; fi
if [ ! -e "$FEAT/ran" ]; then pass; else fail "what a broken reader printed was run"; fi

mpr_harness_result
