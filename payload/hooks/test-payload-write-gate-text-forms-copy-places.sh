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

# Nothing judges the file a copy goes into with a value put in, so a name set to the payload
# folder, or to a piece of its name, would carry the copy into payload. The file a copy goes
# into holds no dollar sign and no backquote.
under_value(){ # under_value <lines before the copy, or none> <cat> <its redirection> <the file> [the line after]
  cmd <<C
${1:+$1
}$2 $3 $4 <<'EOF'
$RUNS
EOF
${5:-}
C
  runbash "$CMD"
}
under_value 'N=@DEV@/payload' cat '>>' '"$N/hooks/x.sh"' 'tail -3 "$N/hooks/x.sh" | cut -c1-80'
refused "twin: a one letter name set to the payload folder, cat adds to a file under it, then tail and cut read it"
under_value 'N=@DEV@/payload' /bin/cat '>>' '"$N/hooks/x.sh"' 'tail -3 "$N/hooks/x.sh" | cut -c1-80'
refused "twin: the same with /bin/cat"
under_value 'N=@DEV@/pay' cat '>' '${N}load/hooks/x.sh' 'tail ${N}load/hooks/x.sh'
refused "twin: a name set to the first half of the payload folder, the other half written after it"
under_value 'N=@DEV@/pay' cat '>' '"${N}load/hooks/x.sh"' 'tail "${N}load/hooks/x.sh"'
refused "twin: the same in double quotes"
under_value 'N=@DEV@/pay' /bin/cat '>' '${N}load/hooks/x.sh' 'tail ${N}load/hooks/x.sh'
refused "twin: the same with /bin/cat"
under_value 'N=@DEV@/pay' cat '>' '${N}load/hooks/x.sh' 'bash -n ${N}load/hooks/x.sh'
refused "twin: the same, then bash -n"
under_value 'N=pay' cat '>' '@DEV@/${N}load/hooks/x.sh' 'tail @DEV@/${N}load/hooks/x.sh'
refused "twin: a name set to the first half of the word payload alone"
under_value 'N=load' cat '>' '@DEV@/pay$N/hooks/x.sh' 'tail @DEV@/pay$N/hooks/x.sh'
refused "twin: a name set to the second half of the word payload"
under_value 'N=@DEV@/pay
M=load' cat '>' '$N$M/hooks/x.sh' 'tail $N$M/hooks/x.sh'
refused "twin: the payload folder in two names, one after the other"
under_value 'N=@DEV@/payload/hooks/x.sh' cat '>' '$N' 'tail $N'
refused "twin: a name set to a payload file, cat writes the name, then tail reads it"
under_value 'N=@DEV@/payload/hooks/x.sh' /bin/cat '>' '$N'
refused "twin: a name set to a payload file, /bin/cat writes the name, nothing after"
under_value 'N=@ELSE@' cat '>>' '$N/n.sh' 'tail -3 $N/n.sh'
refused "twin: a name set to a folder outside every checkout, cat adds to a file under it, then tail"
under_value '' cat '>' '"$OLDPWD/hooks/x.sh"' 'tail "$OLDPWD/hooks/x.sh"'
refused "twin: nothing before the copy, a file under a value the shell holds already"
under_value '' /bin/cat '>' '$OLDPWD/hooks/x.sh'
refused "twin: the same with /bin/cat, nothing after"
under_value '' cat '>' '@ELSE@/`echo n`.sh' 'tail @ELSE@/n.sh'
refused "twin: a backquote in the file a copy goes into"
# The gate finds a payload path by its word. The folder spelled in pieces, or by a word the
# shell works out with no dollar sign in it, is refused on main only for the body beside it.
# So every word of the copy is a place written out: plain characters, bare or inside one
# pair of quotes, with a tilde only bare and in front, as the home folder.
for file in "@DEV@/'pay'load/hooks/x.sh" '@DEV@/pay\load/hooks/x.sh' '@DEV@/pay""load/hooks/x.sh' '"@DEV@/pay"load/hooks/x.sh' \
            '=x.sh' '~OLDPWD/hooks/x.sh' '@DEV@/^tests/hooks/x.sh'; do
  under_value '' /bin/cat '>' "$file"
  refused "twin: /bin/cat into a file the shell works out, nothing after: ${file//@DEV@/<checkout>}"
done
under_value 'N=@DEV@/payload' cat '>' '~N/hooks/x.sh' 'tail ~N/hooks/x.sh'
refused "twin: a one letter name set to the payload folder and named after a tilde, which zsh reads as its value"
under_value 'N=@DEV@/payload/hooks/x.sh' /bin/cat '>' '~N'
refused "twin: the same with a payload file and /bin/cat, nothing after"
under_value '' cat '>' '@ELSE@/n.sh 2> @DEV@/pay""load/hooks/x.sh' 'tail @ELSE@/n.sh'
refused "twin: the errors of the copy sent to a payload file spelled in pieces"
under_value '' tee '' '@ELSE@/n.sh @DEV@/pay""load/hooks/x.sh' 'tail @ELSE@/n.sh'
refused "twin: tee into a second file, a payload file spelled in pieces"
under_value '' cat '>>' '"@ELSE@/n.sh"' 'tail -3 "@ELSE@/n.sh"'
allowed "a file written out inside one pair of double quotes, then read under the same spelling"
under_value '' cat '>>' '~/.n5149.md' 'tail -3 ~/.n5149.md'
allowed "a file under the home folder by a bare tilde, then read"
cmd <<C
cat >> @ELSE@/n.sh <<'EOF'
$RUNS
EOF
grep -c "x\|y" @ELSE@/n.sh
C
runbash "$CMD"
refused "twin: after a copy, a reader whose pattern holds a bar, which only a reader after a sed may hold"
cmd <<C
tee @ELSE@/n.sh <<'EOF'
$RUNS
EOF
tail @ELSE@/n.sh
\$_
C
runbash "$CMD"
refused "twin: a file tee copies, a reader, then the last word of the reader run"
cmd <<C
echo start > @ELSE@/n.sh
cat >> @ELSE@/n.sh <<'EOF'
$RUNS
EOF
bash -n @ELSE@/n.sh && grep -c '' @ELSE@/n.sh
\$_
C
runbash "$CMD"
refused "twin: a file a redirect made and cat adds to, two readers, then the last word run"
for after in "awk -f @ELSE@/n.s''h" 'make -f @ELSE@/n.s?' 'chmod +x @ELSE@/n.s? && $_' ': @ELSE@/n.s? && chmod +x $_ && $_' \
             'echo done'; do
  cmd <<C
/bin/cat >> @ELSE@/n.sh <<'EOF'
$RUNS
EOF
$after
C
  runbash "$CMD"
  refused "twin: after a copy by /bin/cat, a command that is no reader: ${after//@ELSE@/<folder>}"
done
# Before the copy, nothing: any command there may give a reader, cat or bash another meaning,
# or start something the gate does not read.
for before in "functions+=(tail 'chmod +x \$1 && \$1')" "aliases+=(tail 'chmod +x')" 'path[1,0]=(@ELSE@/bin)' 'cd @ELSE@' \
              '"tail"() { chmod +x $1 && $1 }' '\tail () { chmod +x $1 && $1 }' 'typeset -f tail' 'autoload tail' \
              'set -A path @ELSE@/bin' 'fpath=(@ELSE@ $fpath)' 'setopt aliases' 'emulate sh' 'IFS=/' 'PS4=x' \
              'NOTES=@ELSE@' 'mkdir -p @ELSE@/d' 'sleep 1 &'; do
  cmd <<C
$before
cat >> @ELSE@/n.sh <<'EOF'
$RUNS
EOF
tail -1 @ELSE@/n.sh
C
  runbash "$CMD"
  refused "twin: before the copy, a command that may set something up: ${before//@ELSE@/<folder>}"
done
# A program that writes the file before the copy is not read: it may leave something running
# that runs the file after the readers, put a stand in for a reader on the path, or write a
# payload file by an option of its own.
cmd <<'C'
S=@ELSE@; sed -n '1,29p' $S/m.sh | sed 's#a#b#' > $S/m2.sh; cat >> $S/m2.sh <<'EOF'
cp "$ROOT/payload/hooks/t.sh" "$SUITE"
EOF
bash -n $S/m2.sh && grep -c "" $S/m2.sh
C
runbash "$CMD"
refused "b09: a file a pipeline of programs wrote before the copy, cat adds to it, then bash -n and grep read it"
cmd <<'C'
S=@ELSE@; sed -n '1,29p' $S/m.sh | sed 's#a#b#' > $S/m2.sh; cat >> $S/m2.sh <<'EOF'
cp "$ROOT/payload/hooks/t.sh" "$SUITE"
EOF
bash -n $S/m2.sh && grep -c "" $S/m2.sh; grep -n 'case "$MT__SHARE_DIR" in' @DEV@/tests/a.sh
C
runbash "$CMD"
refused "on record: the same, then grep reads another file"
LATER='(sleep 1; sh @ELSE@/n.s?) >/dev/null 2>&1 &'
for before in "awk 'BEGIN{system(\"$LATER\")}'" "perl -e 'system(\"$LATER\")'" \
              "python3 -c 'import subprocess; subprocess.Popen(\"sleep 1; sh @ELSE@/n.s?\", shell=True)'" \
              "ruby -e 'spawn(\"sleep 1; sh @ELSE@/n.s?\")'" "nohup awk 'BEGIN{system(\"sleep 1; sh @ELSE@/n.s?\")}'" \
              'make -f @ELSE@/Makefile' "xargs -I{} sh -c {} <<< '$LATER'" 'cp /bin/sh @ELSE@/bin/tail' \
              'ln -s /bin/sh @ELSE@/bin/tail' 'install -m 755 /bin/sh @ELSE@/bin/tail' "sed -n 'w @ELSE@/bin/tail' /bin/sh" \
              'cp /bin/sh @ELSE@/bin/tail | cat' 'sleep 0' "sed -n '1,29p' @ELSE@/a.txt" \
              'sort -o @DEV@/payload/hooks/x.sh @DEV@/tests/a.sh' "sed -n 'w @DEV@/payload/hooks/x.sh' @DEV@/tests/a.sh" \
              'tar -xf @ELSE@/x.tar -C @DEV@/payload' 'curl -s -o @DEV@/payload/hooks/x.sh file:///etc/hosts' \
              'unzip -o @ELSE@/x.zip -d @DEV@/payload' 'xargs touch < @ELSE@/list.txt'; do
  cmd <<C
$before > @ELSE@/n.sh
cat >> @ELSE@/n.sh <<'EOF'
$RUNS
EOF
tail @ELSE@/n.sh
C
  runbash "$CMD"
  before="${before//@ELSE@/<folder>}"
  refused "twin: the file written before the copy by a program the gate does not read: ${before//@DEV@/<checkout>}"
done
# Nor is a word the shell keeps for itself read: it may give a value to a name the shell reads.
for before in 'echo @ELSE@/bin | read path > @ELSE@/n.sh' 'printf -v PATH %s @ELSE@/bin > @ELSE@/n.sh' \
              'C=read; echo @ELSE@/bin | $C path > @ELSE@/n.sh' 'PATH=@ELSE@/bin ls > @ELSE@/n.sh' \
              'typeset -g path > @ELSE@/n.sh' 'command ls > @ELSE@/n.sh' 'print -v PATH @ELSE@/bin > @ELSE@/n.sh' \
              '"read" PATH < @ELSE@/a.txt > @ELSE@/n.sh' '$C > @ELSE@/n.sh'; do
  cmd <<C
$before
cat >> @ELSE@/n.sh <<'EOF'
$RUNS
EOF
tail -1 @ELSE@/n.sh
C
  runbash "$CMD"
  refused "twin: the file written before the copy by a word of the shell itself: ${before//@ELSE@/<folder>}"
done
cmd <<C
echo start > @ELSE@/n.sh
cat >> @ELSE@/n.sh <<'EOF'
$RUNS
EOF
bash -n @ELSE@/n.sh && grep -c '' @ELSE@/n.sh
C
runbash "$CMD"
refused "twin: a file echo starts, a word of the shell itself, and cat adds to, then bash -n and grep"
cmd <<C
functions+=(bash 'chmod +x \$2 && \$2')
cat >> @ELSE@/n.sh <<'EOF'
$RUNS
EOF
bash -n @ELSE@/n.sh
C
runbash "$CMD"
refused "twin: bash given another meaning before the copy, then bash -n"
cmd <<C
sed -n 1p @ELSE@/a.txt > @ELSE@/n.sh &
cat >> @ELSE@/n.sh <<'EOF'
$RUNS
EOF
tail -1 @ELSE@/n.sh
C
runbash "$CMD"
refused "twin: the command that writes the file before the copy put in the background"
cmd <<C
cat >> @ELSE@/n.sh <<'EOF'
$RUNS
EOF
bash <<'B'
bash @ELSE@/n.sh
B
C
runbash "$CMD"
refused "twin: the file run from the body of a heredoc a shell is given"
cmd <<C
chmod +x @ELSE@/n.sh; cat >> @ELSE@/n.sh <<'EOF'
$RUNS
EOF
tail -1 @ELSE@/n.sh
C
runbash "$CMD"
refused "twin: the file named before the copy by a command that is no redirect"
cmd <<C
cat >> @ELSE@/n.sh <<'EOF'
$RUNS
EOF
echo done > @ELSE@/n.sh
C
runbash "$CMD"
refused "twin: the file written again after the copy, which only a redirect before the copy may do"
for defined in 'tail(){ sh "$2"; }' 'function tail { sh "$2"; }' 'hash -p /bin/sh tail' 'PATH=@ELSE@:$PATH' 'cat(){ sh; }'; do
  cmd <<C
$defined; cat >> @ELSE@/n.sh <<'EOF'
$RUNS
EOF
tail -1 @ELSE@/n.sh
C
  runbash "$CMD"
  refused "twin: a reader that may be something else: ${defined//@ELSE@/<folder>}"
done
for copier in "./cat" "bin/cat" "/tmp/cat" "/usr/bin/tee" "/usr/bin/cat" "/usr/local/bin/cat" "command cat"; do
  case "$copier" in */tee) to="" ;; *) to=">>" ;; esac
  cmd <<C
$copier $to @ELSE@/n.md <<'EOF'
$RUNS
EOF
bash -n @ELSE@/n.md
C
  runbash "$CMD"
  refused "twin: a copy made by $copier is no copy by cat's full path"
done
cmd <<C
/bin/cat(){ sh; }; /bin/cat >> @ELSE@/n.md <<'EOF'
$RUNS
EOF
C
runbash "$CMD"
refused "twin: a function given the name /bin/cat"
cmd <<C
/bin/cat >> @ELSE@/n.md <<EOF
\$(echo x > @DEV@/payload/LESSONS.md)
EOF
C
runbash "$CMD"
refused "twin: a substitution in a body the shell expands still runs"
cmd <<C
/bin/cat >> @ELSE@/n.md <<'EOF' | sh
$RUNS
EOF
C
runbash "$CMD"
refused "twin: /bin/cat piped on to a shell"
cmd <<C
/bin/cat >> @DEV@/payload/hooks/x.sh <<'EOF'
some text
EOF
C
runbash "$CMD"
refused "twin: /bin/cat into a file of the checkout's payload"
says "twin: by the file it writes" "$FIX/dev/payload/hooks/x.sh"
cmd <<C
cat >> @DEV@/payload/LESSONS.md <<'EOF'
some text
EOF
tail -1 @DEV@/payload/LESSONS.md
C
runbash "$CMD"
refused "twin: cat into a payload file that is then read"
says "twin: by the file it writes" "$FIX/dev/payload/LESSONS.md"

text_forms_result
