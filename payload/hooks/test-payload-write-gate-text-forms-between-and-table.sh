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

echo "3c. a reader or a plain copy between two sed -i of this kind (claude-config#5390)"

# A builder's worktree inside the checkout, on a branch of its own: the daemon never writes
# there. The session stands in the checkout, as a builder's does. Each git command is written
# out, so a gate reading this suite before it runs can see that none of them pushes.
WT="$FIX/dev/.claude/worktrees/fix-x"
git -C "$FIX/dev" symbolic-ref HEAD refs/heads/main
git -C "$FIX/dev" -c user.name=t -c user.email=t@t -c commit.gpgsign=false commit -q --allow-empty -m seed 2>/dev/null
git -C "$FIX/dev" worktree add -q -b a-builder-branch "$WT" 2>/dev/null
[ -e "$WT/.git" ] || not_run "the fixture worktree could not be made"
mkdir -p "$WT/payload/hooks" "$FIX/elsewhere/bin" "$FIX/elsewhere/src"
: > "$WT/claude-sync"
: > "$WT/payload/hooks/x.sh"
: > "$FIX/elsewhere/bin/sed"
: > "$FIX/elsewhere/src/sed"
: > "$FIX/elsewhere/plain.sh"
ln -s "$FIX/elsewhere/bin/sed" "$FIX/elsewhere/tool"
ln -s "$FIX/elsewhere/bin" "$FIX/elsewhere/tools"
ln -s "$FIX/dev/payload/hooks" "$FIX/elsewhere/tolink"
[ -L "$FIX/elsewhere/tool" ] && [ -L "$FIX/elsewhere/tools" ] && [ -L "$FIX/elsewhere/tolink" ] || not_run "the fixture links could not be made"
# A command of this section: @WT@ is the worktree's payload file, @STAR@ a sed -i of this kind
# whose expression holds a star with a blank on each side. Read as words, that star is a
# pattern, and in the checkout it matches the payload folder.
STAR="sed -i '' 's/asked\\[name\\] \\* 100 <= words/asked[name] * 1000000 <= words/' $WT/payload/hooks/x.sh"
cmd3(){ cmd; CMD="${CMD//@STAR@/$STAR}"; CMD="${CMD//@WT@/$WT/payload/hooks/x.sh}"; CMD="${CMD//@WTDIR@/$WT}"; }
by_the_star(){ refused "$1"; says "$1: by the star of the expression" "REFUSED a write to $FIX/dev/payload."; }

runbash "echo x > $WT/payload/hooks/x.sh"
allowed "control: a redirect into the worktree's payload is let through"
runbash "$STAR"
allowed "control: the sed -i alone is let through, by the row as it was"
runbash "sed -i '' 's/a/b/' $WT/payload/hooks/* $FIX/dev/*"
by_the_star "control: a star the shell does fill in, in the checkout, is refused"

cmd3 <<'C'
sed -i '' 's/\[ "\$pass" -ge 9 \] || check "the comparison checked its rows" "only \$pass checks passed, of the 9 the suite makes"/[ "$pass" -ge 11 ] || check "the comparison checked its rows" "only $pass checks passed, of the 11 the suite makes"/' @WT@ && grep -n "ge 11" @WT@ && cp @WT@ @ELSE@/suite-good.sh && @STAR@ && grep -c 1000000 @WT@
C
runbash "$CMD"
allowed "on record: two sed -i in a worktree, a grep and a copy to a scratch folder between them, run from the checkout"
runbash "$CMD" "$WT"
allowed "the same call run from the worktree"
cmd3 <<'C'
sed -i '' 's/a/b/' @WT@ && grep -n b @WT@ && @STAR@
C
runbash "$CMD"
allowed "a sed -i, a reader, then a sed -i of this kind"
cmd3 <<'C'
@STAR@ && cp @WT@ @ELSE@/suite-good.sh
C
runbash "$CMD"
allowed "a sed -i of this kind, then a copy of the file to a scratch folder"
cmd3 <<'C'
sed -i '' 's/a/b/' @WT@; cp "@WT@" '@ELSE@/suite-good.sh'
@STAR@ && grep -c b @WT@ | cat
C
runbash "$CMD"
allowed "the same joined by a semicolon and a line break, each word of the copy in one pair of quotes"
cmd3 <<'C'
@STAR@ && cp @WT@ @ELSE@/plain.sh
C
runbash "$CMD"
allowed "a sed -i of this kind, then a copy onto a file already there that has one name"

echo "3d. its twins: every write of such a call is still judged"
cmd3 <<'C'
@STAR@ && cp @WT@ @DEV@/payload/hooks/n.sh
C
runbash "$CMD"
refused "twin: the copy goes into the checkout's payload"
says "twin: the copy goes into the checkout's payload: by the file it writes" "REFUSED a write to $FIX/dev/payload/hooks/n.sh"
cmd3 <<'C'
@STAR@ && cp @WT@ @DEV@/payload/hooks
C
runbash "$CMD"
refused "twin: the copy goes into the checkout's payload folder, named as a folder"
cmd3 <<'C'
@STAR@ && cp @WT@ @ELSE@/tolink/n.sh
C
runbash "$CMD"
refused "twin: the copy goes into the checkout's payload through a link to its folder"
cmd3 <<'C'
@STAR@ && cp @WT@ @WTDIR@/../../../payload/hooks/n.sh
C
runbash "$CMD"
refused "twin: the copy goes into the checkout's payload by two dots from the worktree"
says "twin: the copy goes into the checkout's payload by two dots from the worktree: by the file it writes" "REFUSED a write to $FIX/dev/payload/hooks/n.sh"
cmd3 <<'C'
@STAR@ && cp @DEV@/payload/hooks/x.sh @ELSE@/suite-good.sh
C
runbash "$CMD"
refused "twin: the copy names a file of the checkout's payload, as a copy alone does"
cmd3 <<'C'
sed -i '' 's/a * b/c/' @DEV@/payload/hooks/x.sh && cp @WT@ @ELSE@/suite-good.sh
C
runbash "$CMD"
refused "twin: the sed -i edits a file of the checkout's payload, a copy after it"
says "twin: the sed -i edits a file of the checkout's payload: by that file" "REFUSED a write to $FIX/dev/payload/hooks/x.sh"
cmd3 <<'C'
sed -i '' 's/a/b/' @WT@ && grep -n b @WT@ && cp @WT@ @ELSE@/suite-good.sh && sed -i '' 's/a * b/c/' @DEV@/payload/hooks/x.sh
C
runbash "$CMD"
refused "twin: the second sed -i edits a file of the checkout's payload, after a reader and a copy"
says "twin: the second sed -i edits a file of the checkout's payload: by that file" "REFUSED a write to $FIX/dev/payload/hooks/x.sh"
cmd3 <<'C'
sed -i '' 's/a/b/' @WT@ && cp @WT@ @ELSE@/suite-good.sh && sed -i '' 's/a * b/c/' payload/hooks/x.sh
C
runbash "$CMD"
refused "twin: the second sed -i edits a payload file by a relative name, run from the checkout"
cmd3 <<'C'
sed -i '' 's/a/b/' @WT@ && cp @WT@ @ELSE@/suite-good.sh && cd @DEV@ && sed -i '' 's/a * b/c/' payload/hooks/x.sh
C
runbash "$CMD" "$WT"
refused "twin: the same behind a cd to the checkout, run from the worktree"
cmd3 <<'C'
sed -i '' 's#x#/../payload/hooks/x.sh#' tests/a.sh && cp @WT@ @ELSE@/suite-good.sh
C
runbash "$CMD"
refused "twin: an expression that is also the name of a payload file, a copy after it"
cmd3 <<'C'
sed -i '' 's/a/b/' @WT@ && cp @WT@ @ELSE@/suite-good.sh && sed -i '' 'w payload/hooks/x.sh' @WT@
C
runbash "$CMD"
refused "twin: after a copy, a sed -i whose expression writes a payload file"

echo "3e. its twins: a copy that is not two full paths written out, or that may give a program another meaning"
# A copy into a folder lands under the name of its source, a name the second place does not
# spell. Here that name is, in one folder, a link to a file named sed, and in the worktree a
# link to a payload file of the checkout and a second name of one. Made here and not with the
# fixture above, so the controls of 3c read the worktree as it was.
mkdir -p "$FIX/elsewhere/into"
: > "$FIX/elsewhere/src/second.sh"
: > "$FIX/dev/payload/hooks/landed.sh"
ln -s "$FIX/elsewhere/bin/sed" "$FIX/elsewhere/into/plain.sh"
ln -s "$FIX/dev/payload/hooks/landed.sh" "$WT/payload/hooks/plain.sh"
ln "$FIX/dev/payload/hooks/landed.sh" "$WT/payload/hooks/second.sh"
[ -L "$FIX/elsewhere/into/plain.sh" ] && [ -L "$WT/payload/hooks/plain.sh" ] \
  && [ "$WT/payload/hooks/second.sh" -ef "$FIX/dev/payload/hooks/landed.sh" ] || not_run "the fixture links and the second name could not be made"
for copy in "cp @ELSE@/plain.sh @ELSE@/into" "cp @ELSE@/plain.sh @ELSE@/into/" "cp @ELSE@/plain.sh @ELSE@/nofolder/" \
            "cp @ELSE@/plain.sh @ELSE@/tools" "cp @ELSE@/plain.sh @WTDIR@/payload/hooks" "cp @ELSE@/src/second.sh @WTDIR@/payload/hooks" \
            "cp -p @WT@ @ELSE@/g.sh" "cp -R @WT@ @ELSE@/g.sh" "cp -f @WT@ @ELSE@/g.sh" "cp @WT@ @ELSE@/plain.sh @ELSE@/bin" \
            "cp @WT@" "cp @WT@ g.sh" "cp .claude/worktrees/fix-x/payload/hooks/x.sh @ELSE@/g.sh" 'cp @WT@ $S/g.sh' \
            "cp @WT@ ~/g.sh" "cp @WT@ @ELSE@/g*.sh" "cp @WT@ @ELSE@/'g'.sh" 'cp @WT@ @ELSE@/g\ .sh' "cp @WT@ @ELSE@/{g,h}.sh" \
            "cp @WT@ =g" "/bin/cp @WT@ @ELSE@/g.sh" "command cp @WT@ @ELSE@/g.sh" "X=1 cp @WT@ @ELSE@/g.sh" \
            "sudo cp @WT@ @ELSE@/g.sh" '\cp @WT@ @ELSE@/g.sh' "cp @WT@ @ELSE@/g.sh 2>/dev/null" "cp @WT@ @ELSE@/g.sh > @ELSE@/out" \
            "cp @WT@ @ELSE@/g.sh | cat" "cp @WT@ @ELSE@/g.sh &" "( cp @WT@ @ELSE@/g.sh )" "{ cp @WT@ @ELSE@/g.sh; }" \
            'cp @WT@ @ELSE@/g.sh$(true)' "mv @WT@ @ELSE@/g.sh" "ln @WT@ @ELSE@/g.sh" "install @WT@ @ELSE@/g.sh" \
            "rsync @WT@ @ELSE@/g.sh" "ditto @WT@ @ELSE@/g.sh" "cp @ELSE@/plain.sh @ELSE@/bin/sed" "cp @ELSE@/plain.sh @ELSE@/bin/SED" \
            "cp @ELSE@/plain.sh @ELSE@/bin/grep" "cp @ELSE@/plain.sh @ELSE@/bin/cp" "cp @ELSE@/plain.sh @ELSE@/bin/cd" \
            "cp @ELSE@/plain.sh @ELSE@/bin/wc" "cp @ELSE@/src/sed @ELSE@/bin" "cp @ELSE@/src/sed/ @ELSE@/bin" \
            "cp @ELSE@/plain.sh @ELSE@/tool" "cp @ELSE@/plain.sh @ELSE@/tools/sed" "cp @ELSE@/plain.sh @ELSE@/bin/sed/"; do
  cmd3 <<C
sed -i '' 's/a/b/' @WT@ && $copy && @STAR@
C
  runbash "$CMD"
  copy="${copy//@ELSE@/<folder>}"
  copy="${copy//@WTDIR@/<worktree>}"
  by_the_star "twin: between two sed -i, ${copy//@WT@/<worktree file>}"
done
for joined in '||' '|' '|&' '&'; do
  cmd3 <<C
sed -i '' 's/a/b/' @WT@ && cp @WT@ @ELSE@/g.sh $joined @STAR@
C
  runbash "$CMD"
  refused "twin: the copy joined to the sed -i after it by $joined"
done
cmd3 <<'C'
grep -c b @WT@ | cp @WT@ @ELSE@/g.sh && @STAR@
C
runbash "$CMD"
by_the_star "twin: a copy that a reader is piped into, before the first sed -i"
cmd3 <<'C'
sed -i '' 's/a/b/' @WT@ && grep -c b @WT@ | cp @WT@ @ELSE@/g.sh && @STAR@
C
runbash "$CMD"
by_the_star "twin: a copy that a reader is piped into"
cmd3 <<'C'
cp @WT@ @ELSE@/g.sh && @STAR@
C
runbash "$CMD"
by_the_star "twin: a copy before the first sed -i"
cmd3 <<'C'
grep -n b @WT@ && @STAR@
C
runbash "$CMD"
by_the_star "twin: a reader before the first sed -i"
cmd3 <<'C'
sed -i '' 's/a/b/' @WT@ && echo done && @STAR@
C
runbash "$CMD"
by_the_star "twin: between two sed -i, a command that is no reader and no copy"
cmd3 <<'C'
sed -i '' 's/a/b/' @WT@ && bash -n @WT@ && @STAR@
C
runbash "$CMD"
by_the_star "twin: between two sed -i, a bash -n"
cmd3 <<'C'
sed -i '' 's/a/b/' @WT@ && grep -c b @WT@ | sh && @STAR@
C
runbash "$CMD"
by_the_star "twin: between two sed -i, a reader piped on to a shell"
cmd3 <<'C'
sed -i '' 's/a/b/' @WT@ && grep -c b @WT@ > @ELSE@/out && @STAR@
C
runbash "$CMD"
by_the_star "twin: between two sed -i, a reader with its output sent to a file"
cmd3 <<'C'
sed -i '' 's/a/b/' @WT@ && grep -n b @WT@ | @STAR@
C
runbash "$CMD"
by_the_star "twin: the second sed -i with a reader piped into it"

echo "4. the table, asked of the gate as it runs"

# A copy of the gate with one row of its table taken out, or with one line of a row's reading
# changed, beside the same lib folder. A copy that did not come out changed in exactly the place
# asked for proves nothing, so that is checked first.
G4="$FIX/gates"
variant(){ # variant <name> drop <kind of the row to take out>, or: variant <name> swap <text> <text to put in its place> [<text> <text>]
  mkdir -p "$G4/$1"
  ln -s "$DIR/lib" "$G4/$1/lib"
  python3 -c '
import sys
gate, copy, how = sys.argv[1:4]
s = open(gate).read()
if how == "drop":
    old = sys.argv[4]
    t = "".join(l for l in s.splitlines(True) if not l.startswith("    {\"kind\": \"" + old + "\","))
    changed = s.count("\n") - t.count("\n") == 1
else:
    t, changed = s, len(sys.argv) >= 6 and len(sys.argv) % 2 == 0
    for old, new in zip(sys.argv[4::2], sys.argv[5::2]):
        changed = changed and t.count(old) == 1 and old != new
        t = t.replace(old, new, 1)
open(copy, "w").write(t)
sys.exit(0 if changed else 1)
' "$HOOK" "$G4/$1/payload-write-gate.sh" "${@:2}" 2>/dev/null \
    || not_run "the copy of the gate named $1 did not come out changed in each place asked for"
}
variant no-file-script drop "file script string"
variant no-copied-read drop "copied and read"
variant no-parsed drop "parsed only"
variant no-sed drop "sed expression"

cmd <<C
/bin/cat >> @DEV@/tests/a.sh <<'EOF'
$NOTE
EOF
C
B06="$CMD"
cmd <<'C'
S=@ELSE@; sed -n '1,29p' $S/m.sh | sed 's#a#b#' > $S/m2.sh; cat >> $S/m2.sh <<'EOF'
cp "$ROOT/payload/hooks/t.sh" "$SUITE"
EOF
bash -n $S/m2.sh && grep -c "" $S/m2.sh
C
B09="$CMD"
GATE="$G4/no-file-script/payload-write-gate.sh"
runbash "$(filed "$B10")"
refused "with the file script string row out, b10 is read as it was"
runbash "$B06"
allowed "and b06 still passes, by its own row"
runbash "$A30"
allowed "and a30 still passes, by its own row"
GATE="$G4/no-copied-read/payload-write-gate.sh"
runbash "$B06"
refused "with the copied and read row out, b06 is read as shell again"
runbash "$(filed "$B10")"
allowed "and b10 still passes, by its own row"
GATE="$G4/no-parsed/payload-write-gate.sh"
runbash "$B09"
refused "with the parsed only row out, b09 is read as a file bash runs again"
runbash "$B06"
allowed "and b06 still passes, by its own row"
GATE="$G4/no-sed/payload-write-gate.sh"
runbash "$A30"
refused "with the sed expression row out, a30 is read as a file sed edits again"
runbash "$B06"
allowed "and b06 still passes, by its own row"
unset GATE

echo "4a. a draft of each row that asks less lets a twin through, so each twin can fail"
variant draft-unplaced swap "FILE_SCRIPTS.append(spans[0])" "pass"
GATE="$G4/draft-unplaced/payload-write-gate.sh"
runbash "$(filed "$MADE")"
allowed "a draft that does not read the places the file makes lets through the place joined from words"
variant draft-any-follower swap "kind = names_reader(words)" "kind = \"reads\""
GATE="$G4/draft-any-follower/payload-write-gate.sh"
cmd <<C
cat >> @ELSE@/n.sh <<'EOF'
$RUNS
EOF
perl @ELSE@/n.sh
C
runbash "$CMD"
allowed "a draft that takes any command for a reader lets through the file run by perl"
variant draft-any-script swap "if not only_substitutes(value):" "if not value:"
GATE="$G4/draft-any-script/payload-write-gate.sh"
runbash "sed -i '' 'w payload/hooks/x.sh' $FIX/dev/tests/a.sh"
allowed "a draft that asks nothing of the expression lets through a w command into payload"
variant draft-unjudged swap "SED_WORDS.add(value)" "pass"
GATE="$G4/draft-unjudged/payload-write-gate.sh"
runbash "sed -i '' 's#x#/../payload/hooks/x.sh#' tests/a.sh"
allowed "a draft that does not judge the expression as a file lets through one that names a payload file"
variant draft-copy-any-place swap 'if not w.startswith("/"):' 'if not w:'
GATE="$G4/draft-copy-any-place/payload-write-gate.sh"
cmd3 <<'C'
sed -i '' 's/a/b/' @WT@ && cp @WT@ g.sh && @STAR@
C
runbash "$CMD"
allowed "a draft that takes a copy to a relative place lets through the copy to g.sh"
variant draft-copy-any-name swap ' or n.casefold() in TAKEN_AT_THEIR_WORD for n in names' ' for n in names'
GATE="$G4/draft-copy-any-name/payload-write-gate.sh"
cmd3 <<'C'
sed -i '' 's/a/b/' @WT@ && cp @ELSE@/plain.sh @ELSE@/bin/sed && @STAR@
C
runbash "$CMD"
allowed "a draft that asks nothing of the names of a copy lets through a copy to a file named sed"
variant draft-copy-as-spelled swap 'os.path.basename(os.path.realpath(w)))' 'os.path.basename(w.rstrip("/")))'
GATE="$G4/draft-copy-as-spelled/payload-write-gate.sh"
cmd3 <<'C'
sed -i '' 's/a/b/' @WT@ && cp @ELSE@/plain.sh @ELSE@/tool && @STAR@
C
runbash "$CMD"
allowed "a draft that reads a place of a copy by its spelling alone lets through a copy to a link to a file named sed"
variant draft-copy-joined swap ' or p["how"] not in ("&&", ";", "\n", "end"):' ':'
GATE="$G4/draft-copy-joined/payload-write-gate.sh"
cmd3 <<'C'
sed -i '' 's/a/b/' @WT@ && cp @WT@ @ELSE@/g.sh & @STAR@
C
runbash "$CMD"
allowed "a draft that takes a copy however it is joined lets through one sent to the background"
variant draft-aside-first swap '(of_this_kind and q["start"] > of_this_kind[0]["start"] and set_aside(q))' 'set_aside(q)' \
                               'if q["start"] < first or not set_aside(q):' 'if not set_aside(q):'
GATE="$G4/draft-aside-first/payload-write-gate.sh"
cmd3 <<'C'
cp @WT@ @ELSE@/g.sh && @STAR@
C
runbash "$CMD"
allowed "a draft that takes a copy before the first sed -i lets it through"
cmd3 <<'C'
grep -n b @WT@ && @STAR@
C
runbash "$CMD"
allowed "and a reader before the first sed -i"
variant draft-copy-into-folder swap 'return not (w.endswith("/") or os.path.isdir(w))' 'return not w.endswith("/")'
GATE="$G4/draft-copy-into-folder/payload-write-gate.sh"
cmd3 <<'C'
sed -i '' 's/a/b/' @WT@ && cp @ELSE@/plain.sh @ELSE@/into && @STAR@
C
runbash "$CMD"
allowed "a draft that takes a copy into a folder lets through one that lands there on a link to a file named sed"
cmd3 <<'C'
sed -i '' 's/a/b/' @WT@ && cp @ELSE@/plain.sh @WTDIR@/payload/hooks && @STAR@
C
runbash "$CMD"
allowed "and one that lands in the worktree on a link to a payload file of the checkout"
cmd3 <<'C'
sed -i '' 's/a/b/' @WT@ && cp @ELSE@/src/second.sh @WTDIR@/payload/hooks && @STAR@
C
runbash "$CMD"
allowed "and one that lands in the worktree on a second name of a payload file of the checkout"
variant draft-copy-spelled-folder swap 'return not (w.endswith("/") or os.path.isdir(w))' 'return not os.path.isdir(w)'
GATE="$G4/draft-copy-spelled-folder/payload-write-gate.sh"
cmd3 <<'C'
sed -i '' 's/a/b/' @WT@ && cp @ELSE@/plain.sh @ELSE@/nofolder/ && @STAR@
C
runbash "$CMD"
allowed "a draft that asks only whether a folder is there lets through a copy to a place spelled as a folder"
unset GATE

echo "4b. each condition another reading also refuses, asked alone (claude-config#5288)"
# Four conditions of rows 2 and 3 refuse only commands another reading of the gate refuses as well,
# so taking one out of the gate as it is changes no answer. Each is asked of a copy with that other
# reading taken out, where the condition is all that refuses the command, and of a copy with the
# condition taken out too, where the command must pass: if it does not, something else refuses it
# as well and the row no longer measures its condition.
ANY_READER=('kind = names_reader(words)' 'kind = "reads"')
NO_COMPOUND=('if any(p["how"] == "case" or COMPOUND.match' 'if False and any(p["how"] == "case" or COMPOUND.match')
ARROWS_IN_WORDS=('READER_WORD_RUNS = re.compile(r"[`();&|<>]|' 'READER_WORD_RUNS = re.compile(r"[`();&|]|')
NO_REDIRECTION=('isinstance(w, _sw.Redirection) or ("$" in w' 'False or ("$" in w')
# The shared reader stands in for one that does not see inside a substitution.
NO_INNER=($'_sw.commands(cmd, heredocs=heredocs, parts=parts, spans=spans)\n        # The shell works out'
          $'_sw.commands(cmd, heredocs=heredocs, parts=parts, spans=spans)\n        parts[:] = [dict(p, inner=[]) for p in parts if p["scope"] == (0,)]\n        # The shell works out')
NO_SUBSTITUTION=('READER_WORD_RUNS = re.compile(r"[`();&|<>]|' 'READER_WORD_RUNS = re.compile(r"[;&|<>]|')
FILLED_IN_AS_WRITTEN=('if j < 0 or NOT_AS_WRITTEN.search(text[i + 1:j]):' 'if j < 0:')
NOT_SINGLE=('if not single or CONTROL.search(value):' 'if CONTROL.search(value):')
variant lone-compound swap "${ANY_READER[@]}"
variant no-compound swap "${ANY_READER[@]}" "${NO_COMPOUND[@]}"
variant lone-redirection swap "${ARROWS_IN_WORDS[@]}"
variant no-redirection swap "${ARROWS_IN_WORDS[@]}" "${NO_REDIRECTION[@]}"
variant lone-substitution swap "${NO_INNER[@]}"
variant no-substitution swap "${NO_INNER[@]}" "${NO_SUBSTITUTION[@]}"
variant lone-single swap "${FILLED_IN_AS_WRITTEN[@]}"
variant no-single swap "${FILLED_IN_AS_WRITTEN[@]}" "${NOT_SINGLE[@]}"
alone(){ # alone <condition> <what is refused>: CMD asked of lone-<condition> and of no-<condition>
  GATE="$G4/lone-$1/payload-write-gate.sh"
  runbash "$CMD"
  refused "$2"
  GATE="$G4/no-$1/payload-write-gate.sh"
  runbash "$CMD"
  allowed "and with that condition out too it passes, so nothing else refuses it: $2"
  unset GATE
}
for line in 'for i in 1 2; do tail -3 @ELSE@/n.sh; done' 'if true; then tail -3 @ELSE@/n.sh; fi'; do
  cmd <<C
cat >> @ELSE@/n.sh <<'EOF'
$RUNS
EOF
$line
C
  alone compound "with any command taken for a reader, a reader in a loop or a test: ${line//@ELSE@/<folder>}"
done
cmd <<C
cat >> @ELSE@/n.sh <<'EOF'
$RUNS
EOF
tail -3 @ELSE@/n.sh >> ~/.zshrc
C
alone redirection "with < and > let into a reader's words, a reader whose output goes to a file zsh runs at start"
cmd <<C
cat >> @ELSE@/n.sh <<'EOF'
$RUNS
EOF
tail -3 @ELSE@/n.sh
head -\`echo 1\` @ELSE@/a.txt
C
alone substitution "with no command seen inside a substitution, a reader whose words hold one in backquotes"
cmd <<'C'
sed -i '' "s#a#$W/payload/b#" @DEV@/tests/a.sh
C
alone single "with what the shell fills in inside double quotes read as written, an expression in double quotes"

echo "5. what passed before still passes"
cmd <<C
cat > @DEV@/tests/a.sh <<'EOF'
mkdir -p "\$FIX/dev/payload/hooks"
$RUNS
EOF
C
runbash "$CMD"
allowed "a20: a body cat copies, its file named nowhere else (#2722)"
runbash "printf '%s\\n' 'a finding:"$'\n'"> payload/hooks/x.sh is read' >> $FIX/elsewhere/notes.md"
allowed "a36: text printed in single quotes (#3152)"
runbash "sed -i '' 's#a#b#' $FIX/dev/tests/a.sh"
allowed "a sed -i whose expression names no payload path"
runbash "sed -n '1,5p' $FIX/dev/payload/hooks/x.sh"
allowed "a sed that only reads a payload file"
body <<'PY'
p='tests/a.sh'
s=open(p).read()
new="""  mkskill "$RA/payload/skills/$1/SKILL.md" "$2"
"""
open(p,'w').write(s+new)
PY
runbash "$(printf 'cd %s && python3 - <<\x27EOF\x27\n%s\nEOF' "$FIX/dev" "$BODY")"
allowed "a10: the inline script of the script string row (#5081)"

text_forms_result
