#!/usr/bin/env bash
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$DIR/lib/payload-write-gate-text-forms-harness.sh" || {
  echo "FAIL: $(basename "$0"): lib/payload-write-gate-text-forms-harness.sh is missing, so there is no gate, fixture or watcher to run against. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}

echo "3. the expression of sed -i"

runbash "$A30"
allowed "a30: an expression that names a payload path under a value, the file edited elsewhere"
cmd <<'C'
cd @DEV@ && sed -i '' 's#sf_title="$(. "$ROOT/payload/hooks/lib/n.sh"#sf_title="$(. "$DIR/../payload/hooks/lib/n.sh"#' tests/a.sh && grep -n 'sf_title="' tests/a.sh && head -35 tests/a.sh | tail -11
C
runbash "$CMD" "$FIX/elsewhere"
allowed "after a cd, an expression holding a substitution's text, then two reads by readers"
cmd <<'C'
cd @ELSE@ && sed -i '' 's#^real=.*#real="${MA_REAL:-@DEV@/payload/hooks/lib/m.sh}"#; s#^log=.*#log="${MA_LOG:-@ELSE@/ma.log}"#' a.txt && head -5 a.txt
C
runbash "$CMD"
allowed "on record: two s commands in one expression, one naming a payload file written out in full"
cmd <<'C'
sed -i '' 's#bash "\$ROOT/payload/hooks/run-all-tests.sh" "\$FX/suites" 2>&1#bash "$HERE/run-all-tests.sh" "$FX/suites" 2>\&1#' @DEV@/tests/a.sh; head -212 @DEV@/tests/a.sh | tail -1
C
runbash "$CMD"
allowed "an expression holding a redirection's text, then a read by readers"
cmd <<'C'
cd @DEV@/tests && sed -i '' -e 's|^EXPECTED=20$|EXPECTED=22|' -e 's|^out="$(node "$TMP/run.mjs" "$ROOT/payload/mods/b/hooks/records.ts" "$TMP" 2>&1)"; rc=$?$|out="$(node "$TMP/run.mjs" "$ROOT/payload/mods/b/hooks/records.ts" "$TMP" "$ROOT/payload/mods/b/tests/p.ts" 2>\&1)"; rc=$?|' a.sh && grep -n "EXPECTED=\|casesPath" a.sh | cut -c1-220
C
runbash "$CMD"
allowed "on record: expressions given by -e, one holding a pipe, a semicolon and a substitution's text"
cmd <<'C'
cd @DEV@/tests && sed -i '' -e 's|^EXPECTED=20$|EXPECTED=22|' -e "s|^import { a, b } from 'node:fs'$|import { a, b, c } from 'node:fs'|" -e 's|^const R = await import(recordsPath)$|const R = await import(recordsPath)\
// The cases the world'"'"'s stand ins are held to.\
const F = await import(casesPath)|' -e 's|^out="$(node "$TMP/run.mjs" "$ROOT/payload/mods/b/hooks/records.ts" "$TMP" 2>&1)"; rc=$?$|out="$(node "$TMP/run.mjs" "$ROOT/payload/mods/b/hooks/records.ts" "$TMP" "$ROOT/payload/mods/b/tests/p.ts" 2>\&1)"; rc=$?|' a.sh && grep -n "EXPECTED=\|casesPath" a.sh | cut -c1-220
C
runbash "$CMD"
allowed "on record: the same beside an expression in double quotes the shell changes nothing in and one of three lines put together from pieces"
cmd <<'C'
cd @ELSE@ && sed -i '' 's|^cd @DEV@/payload/hooks|cd "${2:-@DEV@/payload/hooks}"|' a.txt && sed -i '' 's|^# \$1 = output folder.*|# $1 = output folder, $2 = the hooks folder.|' a.txt && cat a.txt
C
runbash "$CMD"
allowed "on record: two sed -i commands, then a read"
cmd <<'C'
sed -n -i '' -E 's#^(src)="$W/payload/hooks/t.sh"#\1="x"#gp' @DEV@/tests/a.sh @ELSE@/a.txt
C
runbash "$CMD"
allowed "with -n and -E, flags on the s command and two files"

echo "3a. its twins: every file sed edits is still judged"
cmd <<'C'
sed -i '' 's#a#"$W/payload/b"#' @DEV@/payload/hooks/x.sh
C
runbash "$CMD"
refused "twin: the file after the expression is a payload file"
says "twin: by that file" "$FIX/dev/payload/hooks/x.sh"
cmd <<'C'
sed -i '' 's#a#"$W/payload/b"#' @DEV@/tests/a.sh @DEV@/payload/hooks/x.sh
C
runbash "$CMD"
refused "twin: the second file is a payload file"
says "twin: by that file" "$FIX/dev/payload/hooks/x.sh"
cmd <<'C'
sed -i '' -e 's#a#"$W/payload/b"#' -e 's#c#d#' @DEV@/payload/hooks/x.sh
C
runbash "$CMD"
refused "twin: the file after two -e expressions is a payload file"
cmd <<'C'
sed -i '' 's#a#b#' "$W/payload/hooks/x.sh"
C
runbash "$CMD"
refused "twin: the file is a payload path under a value"
says "twin: by that path" '$W/payload/hooks/x.sh'
cmd <<'C'
sed -i '' 's#a#b#' '$W/payload/hooks/x.sh'
C
runbash "$CMD"
refused "twin: the file is a payload path in single quotes"
cmd <<'C'
cd @DEV@ && sed -i '' 's#a#"$W/payload/b"#' payload/hooks/x.sh
C
runbash "$CMD" "$FIX/elsewhere"
refused "twin: the file is a payload path read from the folder a cd leaves"
cmd <<'C'
sed -i '' 's#a#"$W/payload/b"#' x.sh
C
runbash "$CMD" "$FIX/dev/payload/hooks"
refused "twin: the file is a bare name in a payload folder"
cmd <<'C'
sed -i '' 'payload/hooks/x.sh' tests/a.sh
C
runbash "$CMD"
refused "twin: a payload file where the expression stands, which a sed that takes no word after -i edits"
says "twin: by that file" "$FIX/dev/payload/hooks/x.sh"
cmd <<'C'
sed -i '' 's#x#/../payload/hooks/x.sh#' tests/a.sh
C
runbash "$CMD"
refused "twin: an expression that is also the name of a file under the checkout's payload"
says "twin: by the file that name is" "$FIX/dev/payload/hooks/x.sh#"
# A file of the sed is judged by the word payload in it, so the folder spelled in pieces is
# found only while the expression beside it is read. Every file, and the folder of a cd, is
# plain characters, bare or inside one pair of quotes.
for file in "@DEV@/'pay'load/hooks/x.sh" '@DEV@/pay""load/hooks/x.sh' '"@DEV@/pay"load/hooks/x.sh' '=x.sh' '@DEV@/^tests/hooks/x.sh'; do
  cmd <<C
sed -i '' 's#^src="\$W/payload/hooks/t.sh"#src="x"#' $file
C
  runbash "$CMD"
  refused "twin: a file of the sed the shell works out: ${file//@DEV@/<checkout>}"
done
cmd <<'C'
cd @DEV@/'pay'load/hooks && sed -i '' 's#^src="$W/payload/hooks/t.sh"#src="x"#' x.sh
C
runbash "$CMD"
refused "twin: a cd into the payload folder spelled in pieces, then the sed on a bare name"
cmd <<'C'
sed -i '' 's#^src="$W/payload/hooks/t.sh"#src="x"#' "@DEV@/tests/a.sh"
C
runbash "$CMD"
allowed "a file of the sed written out inside one pair of double quotes"
cmd <<'C'
cd "$D" && sed -i '' 's#a#x/payload/b#' tests/a.sh
C
runbash "$CMD"
refused "twin: an expression read as a file from a folder only the shell knows"

echo "3b. its twins: an expression that can write or run, and a sed that may be something else"
for expr in 'w payload/hooks/x.sh' 's#a#b#w payload/hooks/x.sh' 's#a#b#;w payload/hooks/x.sh' 's#a#echo x > payload/hooks/x.sh#e' \
            '1w payload/hooks/x.sh' '/a/s#a#"$W/payload/b"#' 's#[#]#"$W/payload/b"#' '1d;s#a#"$W/payload/b"#' \
            'e echo x > payload/hooks/x.sh' 'r payload/hooks/x.sh' '$!N;s#a#"$W/payload/b"#' 's#a#"$W/payload/b"#M'; do
  runbash "sed -i '' '$expr' $FIX/dev/tests/a.sh"
  refused "twin: the expression $expr"
done
# A delimiter of more than one byte is several characters to a sed that reads bytes, so where
# the s command ends is then not known.
D1=$'\xc2\xa7'; D2=$'\xc2\xa9'
runbash "sed -i '' 's${D1}a${D2}b${D2}w $FIX/dev/payload/hooks/x.sh${D1}c${D1}' $FIX/dev/tests/a.sh"
refused "twin: an s command whose delimiter is a character of two bytes, with a w and a payload file behind another such character"
cmd <<'C'
sed -i '' 's#a#"$W/payload/b"#
w payload/hooks/x.sh' @DEV@/tests/a.sh
C
runbash "$CMD"
refused "twin: an expression of two lines, the second a write"
cmd <<'C'
sed -i '' "s#a#$W/payload/b#" @DEV@/tests/a.sh
C
runbash "$CMD"
refused "twin: an expression in double quotes, which the shell fills in"
cmd <<'C'
sed -i '' 's#a#'"$W"'/payload/b#' @DEV@/tests/a.sh
C
runbash "$CMD"
refused "twin: an expression put together from quoted pieces and a value"
cmd <<'C'
sed -i '' -e 's#a#"$W/payload/b"#' -e "s#c#$D#" @DEV@/tests/a.sh
C
runbash "$CMD"
refused "twin: beside an expression in double quotes that holds a value, no expression of the command is text"
cmd <<'C'
sed -i '' -e 's#a#"$W/payload/b"#' -e "s#c#$(echo d)$|#" @DEV@/tests/a.sh
C
runbash "$CMD"
refused "twin: the same where it holds a substitution"
cmd <<'C'
sed -i '' -e 's#a#"$W/payload/b"#' -e "s#c#${D}$|#" @DEV@/tests/a.sh
C
runbash "$CMD"
refused "twin: the same where it holds a value in braces"
cmd <<'C'
sed -i '' -e 's#a#"$W/payload/b"#' -e "w payload/hooks/x.sh" @DEV@/tests/a.sh
C
runbash "$CMD"
refused "twin: an expression in double quotes that writes a payload file, beside one that is text"
cmd <<'C'
sed -i '' -e 's#a#b$|#' -e "s#c#d$|#;w $FIX/dev/payload/hooks/x.sh" @DEV@/tests/a.sh
C
runbash "$CMD"
refused "twin: an expression in double quotes is never text itself, so the file its w names under a value is read"
cmd <<'C'
sed -i '' 's#a#"$W/payload/b"#' @DEV@/tests/a.sh -e 'w payload/hooks/x.sh'
C
runbash "$CMD"
refused "twin: a second expression after the file, which one sed reads as the only expression"
for form in "sed -i" "sed -i.bak" "sed -i -e" "sed -i '' -f" "sed -i '' --" "sed -i '' -s" \
            "/usr/bin/sed -i ''" "sudo sed -i ''" "env sed -i ''" "command sed -i ''" "X=1 sed -i ''" "xargs sed -i ''"; do
  runbash "$form 's#a#\"\$W/payload/b\"#' $FIX/dev/tests/a.sh"
  refused "twin: the form $form keeps the old reading"
done
for after in "-e 'p'" "-f s.sed" "--expression=p" "''" "-n" "-s" "&" "& wait" "| cat" "| tee /dev/null"; do
  runbash "sed -i '' 's#a#\"\$W/payload/b\"#' $FIX/dev/tests/a.sh $after"
  refused "twin: sed -i with $after after its file keeps the old reading"
done
for before in 'echo x |' 'cat /dev/null |' 'echo $(date) |' 'echo x | cat |' 'echo x |&' '( echo x ) |' '{ echo x; } |'; do
  runbash "$before sed -i '' 's#a#\"\$W/payload/b\"#' $FIX/dev/tests/a.sh"
  refused "twin: sed -i with $before in front of it keeps the old reading"
done
for defined in 'sed(){ sh -c "$3"; }' 'function sed { sh -c "$3"; }' 'hash -p /bin/sh sed' 'PATH=@ELSE@:$PATH' \
               'eval "$X"' '. @ELSE@/defs.sh' 'source @ELSE@/defs.sh'; do
  cmd <<C
$defined; sed -i '' 's#a#"\$W/payload/b"#' @DEV@/tests/a.sh
C
  runbash "$CMD"
  refused "twin: a sed that may be something else: ${defined//@ELSE@/<folder>}"
done
# Before the sed, nothing but a cd and another sed -i of this kind: any other command may give
# sed another meaning, in a spelling no list of them would hold.
for before in "functions+=(sed 'p=\${3#*,*,}; echo hi > \${p%,}')" '"sed"() { p=${3#*,*,}; echo hi > ${p%,} }' \
              '\sed () { p=${3#*,*,}; echo hi > ${p%,} }' 'aliases+=(sed @ELSE@/bin/mysed)' 'path[1,0]=(@ELSE@/bin)' \
              'typeset -f sed' 'autoload sed' 'set -A path @ELSE@/bin' 'fpath=(@ELSE@ $fpath)' 'W=@ELSE@' 'echo x' \
              'mkdir -p @ELSE@/d' 'sleep 1 &'; do
  cmd <<C
$before
sed -i '' 's#a#"\$W/payload/b"#' @DEV@/tests/a.sh
C
  runbash "$CMD"
  refused "twin: before the sed, a command that may set something up: ${before//@ELSE@/<folder>}"
done
for joined in 'echo x &&' 'echo x ;' 'echo x ||' 'true &'; do
  runbash "$joined sed -i '' 's#a#\"\$W/payload/b\"#' $FIX/dev/tests/a.sh"
  refused "twin: sed -i with $joined in front of it keeps the old reading"
done
# After the sed, nothing but a reader, a plain copy and another sed -i of this kind: a write the
# gate does not read when it stands alone was refused beside the expression, and stays refused.
for after in 'sort -o @DEV@/payload/hooks/x.sh @DEV@/tests/a.sh' 'curl -s -o @DEV@/payload/hooks/x.sh file:///etc/hosts' \
             "sed -n 'w @DEV@/payload/hooks/x.sh' @DEV@/tests/a.sh" 'tar -xf @ELSE@/x.tar -C @DEV@/payload' \
             'unzip -o @ELSE@/x.zip -d @DEV@/payload' 'xargs touch < @ELSE@/list.txt' 'sed -n 2p @DEV@/tests/a.sh' \
             'echo done' 'sh @DEV@/tests/a.sh' 'grep -c x @DEV@/tests/a.sh | sh' 'wc -l $PWD[x]'; do
  cmd <<C
sed -i '' 's#a#"\$W/payload/b"#' @DEV@/tests/a.sh; $after
C
  runbash "$CMD"
  after="${after//@ELSE@/<folder>}"
  refused "twin: after the sed, a command that is no reader: ${after//@DEV@/<checkout>}"
done
cmd <<'C'
cd @DEV@ && sed -i '' 's#sf_title="$(. "$ROOT/payload/hooks/lib/n.sh"#sf_title="x"#' tests/a.sh && grep -n 'sf_title="' tests/a.sh && sed -n 25,35p tests/a.sh
C
runbash "$CMD" "$FIX/elsewhere"
refused "on record: after a cd, an expression holding a substitution's text, then grep and a sed -n that prints"
cmd <<'C'
sed -i '' 's#a#"$W/payload/b"#' @DEV@/tests/a.sh && grep -c x @DEV@/tests/a.sh | cat; wc -l @DEV@/tests/a.sh
C
runbash "$CMD"
allowed "the sed, then a pipeline of readers and a reader"
cmd <<'C'
( sed -i '' 's#a#"$W/payload/b"#' @DEV@/tests/a.sh )
C
runbash "$CMD"
refused "twin: sed -i in brackets"
cmd <<'C'
x=$(sed -i '' 's#a#"$W/payload/b"#' @DEV@/tests/a.sh)
C
runbash "$CMD"
refused "twin: sed -i in a substitution"
cmd <<'C'
sed -i '' 's#a#"$W/payload/b"#' @DEV@/tests/a.sh | sh
C
runbash "$CMD"
refused "twin: sed -i piped on to a shell"
cmd <<'C'
bash -c "sed -i '' 's#a#\$W/payload/b#' @DEV@/tests/a.sh"
C
runbash "$CMD"
refused "twin: sed -i inside a string handed to a shell"
cmd <<'C'
sed -i '' 's#a#"$W/payload/b"#' @DEV@/tests/a.sh > "$W/payload/out"
C
runbash "$CMD"
refused "twin: sed -i with its output sent to a payload path under a value"
cmd <<'C'
sed 's#a#b#' @DEV@/tests/a.sh > "$W/payload/hooks/x.sh"
C
runbash "$CMD"
refused "twin: a sed that edits nothing in place, its output sent to a payload path under a value"

text_forms_result
