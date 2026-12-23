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

echo "2. a body cat copies by its full path, or into a file that is afterwards only read"

cmd <<C
/bin/cat >> @DEV@/tests/a.sh <<'EOF'
$NOTE
EOF
C
runbash "$CMD"
allowed "b06: a body /bin/cat copies into a file"
cmd <<C
/bin/cat > @ELSE@/n.md <<'EOF'
$NOTE
EOF
C
runbash "$CMD"
allowed "a body /bin/cat writes into a new file outside every checkout"
# b07 and b07b copy into a file under a value. No reading judges that file with the value put
# in, so each is refused as on main, and passes with the file written out.
cmd <<C
N="@DEV@/tests"; /bin/cat >> "\$N/a.sh" <<'EOF'
$NOTE
EOF
tail -3 "\$N/a.sh" | cut -c1-80
C
runbash "$CMD"
refused "b07: /bin/cat into a file under a value, then tail and cut read it"
cmd <<C
N="@DEV@/tests"; cat >> "\$N/a.sh" <<'EOF'
$NOTE
EOF
tail -3 "\$N/a.sh" | cut -c1-80
C
runbash "$CMD"
refused "b07b: the same with cat by its bare name"
cmd <<C
/bin/cat >> "@DEV@/tests/a.sh" <<'EOF'
$NOTE
EOF
tail -3 "@DEV@/tests/a.sh" | cut -c1-80
C
runbash "$CMD"
allowed "b07 with the file written out: /bin/cat into it, then tail and cut read it"
cmd <<C
cat >> "@DEV@/tests/a.sh" <<'EOF'
$NOTE
EOF
tail -3 "@DEV@/tests/a.sh" | cut -c1-80
C
runbash "$CMD"
allowed "b07b with the file written out: the same with cat by its bare name"
cmd <<'C'
cat >> @ELSE@/m2.sh <<'EOF'
cp "$ROOT/payload/hooks/t.sh" "$SUITE"
EOF
bash -n @ELSE@/m2.sh && grep -c "" @ELSE@/m2.sh
C
runbash "$CMD"
allowed "b09 with nothing before the copy and the file written out: cat adds to it, then bash -n and grep read it"
cmd <<'C'
cat >> @ELSE@/m2.sh <<'EOF'
cp "$ROOT/payload/hooks/t.sh" "$SUITE"
EOF
bash -n @ELSE@/m2.sh && grep -c "" @ELSE@/m2.sh; grep -n 'case "$MT__SHARE_DIR" in' $HOME/a.txt
C
runbash "$CMD"
allowed "the same, then grep reads another file under a value for a pattern that holds a dollar sign in single quotes"
cmd <<'C'
cat >> @ELSE@/m2.sh <<'EOF'
cp "$ROOT/payload/hooks/t.sh" "$SUITE"
EOF
bash -n @ELSE@/m2.sh
C
runbash "$CMD"
allowed "b09b: cat into a file written out in full, then bash -n"
# A body under an end marker with no quotes is worked out by the shell as cat copies it, and
# a flag of zsh runs a substitution written with an escaped dollar sign. So the row takes a
# call only where every heredoc in it has a quoted end marker.
WORKED='${(e)${:-\$(touch @DEV@/payload/hooks/x.sh)}}'
for copy in 'cat >' '/bin/cat >' 'cat >>'; do
  cmd <<C
$copy @ELSE@/n.txt <<EOF
$WORKED
EOF
bash -n @ELSE@/n.txt
C
  runbash "$CMD"
  refused "twin: a body under an end marker with no quotes, holding a flag zsh works out, then bash -n: $copy"
done
cmd <<C
cat > @ELSE@/n.txt <<EOF
$WORKED
EOF
tail -1 @ELSE@/n.txt
bash -n @ELSE@/n.txt
C
runbash "$CMD"
refused "twin: the same, read by tail and then bash -n"
cmd <<C
cat > @ELSE@/n.txt <<'A' <<B
hi
A
$WORKED
B
bash -n @ELSE@/n.txt
C
runbash "$CMD"
refused "twin: two heredocs on one cat, the first with a quoted end marker and the second without"
cmd <<C
cat > @ELSE@/n.txt <<A <<'B'
$WORKED
A
hi
B
bash -n @ELSE@/n.txt
C
runbash "$CMD"
refused "twin: two heredocs on one cat, the first without a quoted end marker and the second with"
for reader in "tail -3" "head -5" "cut -c1-80" "grep -n payload" "cat" "wc -l"; do
  cmd <<C
cat >> @ELSE@/n.md <<'EOF'
$RUNS
EOF
$reader @ELSE@/n.md
C
  runbash "$CMD"
  allowed "a body cat copies, then read by: $reader"
done
cmd <<C
tee @ELSE@/n.md <<'EOF'
$RUNS
EOF
head -2 @ELSE@/n.md
C
runbash "$CMD"
allowed "a body tee copies, then read by head"
cmd <<C
cat >> @ELSE@/n.md <<'EOF'
$RUNS
EOF
wc -l @ELSE@/n.md | cat; grep -c x @ELSE@/n.md
C
runbash "$CMD"
allowed "two reads of the file, one of them a pipeline of two readers"
cmd <<C
cat >> @ELSE@/n.md <<'EOF'
$RUNS
EOF
wc -l @ELSE@/n.md | cat; grep -c x @ELSE@/n.md && echo done
C
runbash "$CMD"
refused "twin: two reads of the file, then an echo that does not name it"

echo "2a. its twins: a file that is run, or that anything but a reader names"
for runner in "bash" "sh" "zsh" "." "source" "bash -x" "bash -n -x" "chmod +x" "env bash" "exec bash" "command bash" \
              "perl" "python3" "awk -f" "make -f" "osascript" "xargs -n1 sh -c" "ssh host sh" "patch -p1 -i"; do
  cmd <<C
cat >> @ELSE@/n.sh <<'EOF'
$RUNS
EOF
$runner @ELSE@/n.sh
C
  runbash "$CMD"
  refused "twin: the file then handed to: $runner"
done
cmd <<C
cat >> @DEV@/tests/a.sh <<'EOF'
$RUNS
EOF
bash @DEV@/tests/a.sh note . "words" "who"
C
runbash "$CMD"
refused "twin b08: the file run by bash with words after it"
for after in 'bash -n @ELSE@/n.sh && bash @ELSE@/n.sh' 'bash -n @ELSE@/n.sh extra' 'bash @ELSE@/n.sh -n' \
             'cat @ELSE@/n.sh | sh' 'head -5 @ELSE@/n.sh | bash' 'grep . @ELSE@/n.sh | xargs -I{} sh -c {}' \
             'bash -n @ELSE@/n.sh | sh' 'cat @ELSE@/n.sh > @ELSE@/g.sh; bash @ELSE@/g.sh' \
             'eval "$(cat @ELSE@/n.sh)"' 'bash -c "$(cat @ELSE@/n.sh)"' 'bash <(cat @ELSE@/n.sh)' \
             'head -$(sh @ELSE@/n.sh) @ELSE@/n.sh' 'LC_ALL=C grep -c x @ELSE@/n.sh' '/usr/bin/tail -3 @ELSE@/n.sh' \
             'tail -3 @ELSE@/n.sh 2>&1 | sh' 'tail -3 @ELSE@/n.sh; F=@ELSE@/n.sh; bash "$F"'; do
  cmd <<C
cat >> @ELSE@/n.sh <<'EOF'
$RUNS
EOF
$after
C
  runbash "$CMD"
  refused "twin: after the copy, ${after//@ELSE@/<folder>}"
done
# A reader's words hold a value only where the word is the file, spelled as the copy spells it.
for after in 'tail -3 @ELSE@/n.sh${X}' 'tail -3 @ELSE@/n.sh$X' 'tail -n $K @ELSE@/n.sh' 'cat @ELSE@/n.sh $OTHER' \
             'tail -3 @ELSE@/n.sh | head -$K' "tail -3 '@ELSE@/n.sh'" 'bash -n @ELSE@/n.sh${X}'; do
  cmd <<C
cat >> @ELSE@/n.sh <<'EOF'
$RUNS
EOF
$after
C
  runbash "$CMD"
  refused "twin: a reader word with a value, or the file spelled another way: ${after//@ELSE@/<folder>}"
done
for after in 'tail -3 "$M/n.sh"' 'tail -3 $N/n.sh' 'tail -3 "$N/n.sh"$X' 'tail -3 "${N}/n.sh"'; do
  cmd <<C
N=@ELSE@; cat >> "\$N/n.sh" <<'EOF'
$RUNS
EOF
$after
C
  runbash "$CMD"
  refused "twin: a file copied under a value and read under another spelling: $after"
done
# After the copy, nothing but commands that read. The shell keeps the last word of a reader,
# which is the file, and a pattern or a split quote names the file without holding its name.
for run in 'chmod +x $_ && $_' '$_' '"$_"' '${_}' 'env $_' 'nice $_' 'command $_' 'nohup $_' 'time $_' '( $_ )' '$_ &' \
           'echo $_ | xargs sh' 'xargs sh <<< $_' 'find $_ -exec {} \;' 'cat $_ | python3' 'cat $_ | xargs -I{} sh -c {}' \
           'awk -f $_' 'make -f $_' 'osascript $_' 'fish $_' 'open $_' 'git apply $_' 'patch -p0 < $_' 'patch -p0 -i $_' \
           'awk -f @ELSE@/n.s?' 'make -f @ELSE@/n.s?' "awk -f @ELSE@/n.s''h" 'cp $_ @ELSE@/m.sh' 'echo done'; do
  cmd <<C
cat >> @ELSE@/n.sh <<'EOF'
$RUNS
EOF
head -1 @ELSE@/n.sh
$run
C
  runbash "$CMD"
  refused "twin: after a reader, a command that is no reader: ${run//@ELSE@/<folder>}"
done
for after in 'tail @ELSE@/n.sh; $_' 'tail @ELSE@/n.sh && $_' 'tail @ELSE@/n.sh || $_' 'tail @ELSE@/n.sh & $_' \
             'bash -n @ELSE@/n.sh && chmod +x $_ && $_' 'bash -n @ELSE@/n.sh; $_'; do
  cmd <<C
cat >> @ELSE@/n.sh <<'EOF'
$RUNS
EOF
$after
C
  runbash "$CMD"
  refused "twin: the file run through the last word of its reader, on the reader's line: ${after//@ELSE@/<folder>}"
done
# A reader of some other file may hold a plain value and no word that gives a name a value.
for reader in 'cat ${path::=@ELSE@/bin}' 'grep -c x ${PATH::=@ELSE@/bin}/a.txt' 'wc -l @ELSE@/a.txt${x:=1}' 'head -1 ${(e)x}'; do
  cmd <<C
cat >> @ELSE@/n.sh <<'EOF'
$RUNS
EOF
$reader
tail @ELSE@/n.sh
C
  runbash "$CMD"
  refused "twin: before the read, a reader of another file whose word may give a name a value: ${reader//@ELSE@/<folder>}"
done
# zsh works a subscript out as arithmetic, and the value of a name met there is worked out
# again, so a substitution written inside a value runs. No subscript on a value in a reader.
for reader in 'wc -l $PWD[x]' 'wc -l "$PWD[x]"' 'head -1 $_[x]' 'grep -c x $HOME[x]' 'wc -l ${PWD}[x]' 'wc -l $PWD:t[x]' \
              'wc -l $PWD[1]'; do
  cmd <<C
cat >> @ELSE@/n.sh <<'EOF'
$RUNS
EOF
tail @ELSE@/n.sh
$reader
C
  runbash "$CMD"
  refused "twin: after the read, a reader of another file with a subscript on a value: $reader"
done
# Nothing stands before the copy, a value given to a name included: the copy and its readers
# are written out, so no value has a use there, and a value may hold a substitution that a
# later word works out.
Q="'"
for value in 'x=1' 'N=@ELSE@' 'x=1 &&' 'x=1;' "x=${Q}PWD[\$(sh @ELSE@/n.s?)1]${Q}" "x=${Q}\$(sh @ELSE@/n.s?)${Q}" \
             "x=${Q}\`sh @ELSE@/n.sh\`${Q}" 'x="$HOME"' "x=${Q}\$HOME${Q}"; do
  cmd <<C
$value
cat >> @ELSE@/n.sh <<'EOF'
$RUNS
EOF
tail @ELSE@/n.sh
C
  runbash "$CMD"
  refused "twin: before the copy, a value given to a one letter name: ${value//@ELSE@/<folder>}"
done
cmd <<C
x=1; /bin/cat > @ELSE@/n.sh <<'EOF'
$RUNS
EOF
C
runbash "$CMD"
refused "twin: a value given to a one letter name, then a copy by /bin/cat on the same line, nothing after"
cmd <<C
x=${Q}PWD[\$(sh @ELSE@/n.s?)1]${Q}
cat > @ELSE@/n.sh <<'EOF'
$RUNS
EOF
tail @ELSE@/n.sh
wc -l \$PWD[x]
C
runbash "$CMD"
refused "twin: a value that holds a substitution, a copy, a read, then a reader whose subscript works the value out"
cmd <<C
x=${Q}a[\$(sh @ELSE@/n.s?)1]${Q}
/bin/cat > @ELSE@/n.sh <<'EOF'
$RUNS
EOF
cat \$PWD[x]
C
runbash "$CMD"
refused "twin: the same after a copy by /bin/cat"
text_forms_result
