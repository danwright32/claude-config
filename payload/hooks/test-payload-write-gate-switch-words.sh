#!/usr/bin/env bash
# Tests for the payload write gate reading the switch words of perl and ruby in a script file as
# those programs read them (claude-config#5458).
#
# The gate took any word of a dash, letters and an i for the in place switch, so the value of a
# switch that takes one (-MFile::Find, -Ilib, ruby -rfileutils) was read as that switch, and a
# script file that only reads what it is handed was refused when handed a payload path.
#
# What this suite holds:
#   1. script files whose perl or ruby command names a module or a folder and only reads, handed
#      a payload path: let through, with the documented call of tools/check-mods.sh among them;
#   2. every spelling of the in place switch beside such a word, which stays refused;
#   3. a command where which word is a switch cannot be told (a value, a quoted or built word, a
#      switch this reading does not know, a word behind the code that may be one, white space the
#      shell cuts no word on), which stays refused;
#   4. switches that reach the program from outside its words (PERL5OPT, RUBYOPT, a function or
#      alias of its name, code that turns the edit on itself), which stay refused;
#   5. commands this reading is not asked about, which are read as they were: one typed in the
#      call, a script the call writes and runs, a file only the crude cut can read;
#   6. drafts of the gate, each one line different, which these rows catch.
#
# Every file here is a stand in under a temporary folder, but for tools/check-mods.sh, which is
# read where it stands and never run. The watcher is a real process with a real command line, for
# the reason test-payload-write-gate.sh gives.
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HOOK="$DIR/payload-write-gate.sh"

pass=0
fail=0
check() { if [[ "$2" == "ok" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 ($2)"; fi; }
not_run(){ # not_run <why>
  echo "test-payload-write-gate-switch-words: $1" >&2
  printf 'SUITE-NOT-RUN %s\n' "$1"
  echo "passed: $pass, failed: $fail"
  printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
  exit 2
}
[ -f "$HOOK" ] || not_run "needs payload-write-gate.sh beside it"

# A failed mktemp must stop the suite: an empty FIX would make the EXIT trap remove the folder it ran in.
FIX_MADE="$(mktemp -d "${TMPDIR:-/tmp}/payload-write-gate-switch-words.XXXXXXXX")" || not_run "mktemp -d made no folder to work in"
FIX="$(cd "$FIX_MADE" && pwd -P)" || not_run "cannot enter $FIX_MADE"
[ -n "$FIX" ] && [ -d "$FIX" ] || not_run "the work folder $FIX_MADE resolved to nothing"
trap 'rm -rf "$FIX"; [ -n "${WPID:-}" ] && kill "$WPID" 2>/dev/null; true' EXIT

# The development checkout, the clone the daemon runs from, a notes folder N where the script
# files are, and a scratch folder E.
D="$FIX/dev"; N="$FIX/notes"; E="$FIX/elsewhere"
mkdir -p "$D/payload/hooks" "$D/payload/mods/one" "$D/tests" "$FIX/src/payload/hooks" "$E" "$N" "$FIX/state"
: > "$D/claude-sync"
: > "$FIX/src/claude-sync"
: > "$D/payload/hooks/x.sh"
: > "$E/a"
git init -q "$D" 2>/dev/null
git init -q "$FIX/src" 2>/dev/null
[ -e "$D/.git" ] && [ -e "$FIX/src/.git" ] || not_run "the fixture checkouts could not be made git checkouts"
P="$D/payload/hooks/x.sh"

# script <name> <line>...: a script file in the notes folder, one line for each word given.
script(){ local name="$1"; shift; printf '%s\n' "$@" > "$N/$name"; }
# one <name> <command>: a script file of one command, with "$1" behind it.
one(){ script "$1" "$2 \"\$1\""; }

# 1. A module or a folder named, and the file only read.
one module.sh "perl -MFile::Find -e 'print 1'"
one module-loop.sh "perl -MFile::Find -pe 's/a/b/'"
script modules.sh "perl -MJSON::PP -MFile::Copy -MFile::Path=make_path -e 'print 1' -- \"\$HOME\" \"\$1\" \"\$2\""
one module-small.sh "perl -mFile::Find -e 'print 1'"
one include.sh "perl -Ilib -ne 'print'"
one include-apart.sh "perl -I lib -MFile::Find -lne 'print'"
one slurp.sh "perl -MFile::Find -0777 -ne 'print'"
script under.sh "perl -MFile::Find -e 'print 1' \"\$1/hooks\""
script named-first.sh "perl -MFile::Find -e 'print 1' list.txt \"\$1\" \"\$2\""
script function.sh 'events_of(){' "  perl -MFile::Find -e '" '    my @f;' \
  '    find(sub { push @f, $File::Find::name if -f $_ }, $ARGV[0]) if -d $ARGV[0];' \
  '    print "$_\n" for sort @f;' "  ' \"\$1\"" '}' 'events_of "$1"'
one ruby.sh "ruby -rfileutils -Ilib -ne 'print'"
one ruby-apart.sh "ruby -r fileutils -I lib -e 'puts 1'"
script outer.sh "bash $N/module.sh \"\$1\""
# 2. Every spelling of the in place switch beside a module.
one in-place-pi.sh "perl -MFile::Find -pi -e 's/a/b/'"
one in-place-apart.sh "perl -MFile::Find -i -pe 's/a/b/'"
one in-place-suffix.sh "perl -MFile::Find -i.bak -pe 's/a/b/'"
one in-place-pie.sh "perl -MFile::Find -pie 's/a/b/'"
one in-place-slurp.sh "perl -MFile::Find -0777 -i -pe 's/a/b/'"
one in-place-digits.sh "perl -MFile::Find -0777pi -e 's/a/b/'"
one in-place-lines.sh "perl -MFile::Find -lpi -e 's/a/b/'"
one in-place-warn.sh "perl -MFile::Find -wpi.orig -e 's/a/b/'"
one in-place-first.sh "perl -pi -MFile::Find -e 's/a/b/'"
one in-place-behind.sh "perl -MFile::Find -pe 's/a/b/' -i"
one in-place-behind-digits.sh "perl -MFile::Find -pe 's/a/b/' -0777i"
one in-place-ruby.sh "ruby -rfileutils -i -pe '\$_.upcase!'"
one in-place-ruby-pi.sh "ruby -rfileutils -pi -e '\$_.upcase!'"
one in-place-ruby-suffix.sh "ruby -rfileutils -i.bak -pe '\$_.upcase!'"
one in-place-ruby-behind.sh "ruby -rfileutils -pe '\$_.upcase!' -i"
one in-place-env.sh "env perl -MFile::Find -i -pe 's/a/b/'"
one in-place-command.sh "command perl -MFile::Find -pi -e 's/a/b/'"
one in-place-path.sh "/usr/bin/perl -MFile::Find -pi -e 's/a/b/'"
# 3. Which word is a switch cannot be told.
script value-first.sh 'F=-pi' "perl \$F -MFile::Find -e 's/a/b/' \"\$1\""
script value-behind-module.sh 'F=-pi' "perl -MFile::Find \$F -e 's/a/b/' \"\$1\""
script value-quoted.sh 'F=-pi' "perl -MFile::Find \"\$F\" -e 's/a/b/' \"\$1\""
script value-behind-code.sh 'F=-i' "perl -MFile::Find -pe 's/a/b/' \$F \"\$1\""
script two-words.sh "perl -MFile::Find -pe 's/a/b/' \"\$1\" \"\$2\""
script bare-word.sh "perl -MFile::Find -pe 's/a/b/' \$1"
script every-word.sh "perl -MFile::Find -pe 's/a/b/' \"\$@\""
one quoted-switch.sh "perl -MFile::Find \"-pi\" -e 's/a/b/'"
one built-switch.sh "perl -MFile::Find -p\"i\" -e 's/a/b/'"
one quoted-behind.sh "perl -MFile::Find -pe 's/a/b/' '-i'"
one module-with-code.sh "perl -MFile::Find -Minteger';\$^I=q()' -pe 's/a/b/'"
one unknown-s.sh "perl -MFile::Find -s -e 'print 1'"
one unknown-x.sh "perl -MFile::Find -x -e 'print 1'"
one unknown-d.sh "perl -MFile::Find -di -e 'print 1'"
one joined.sh "perl -wMFile::Find -e 'print 1'"
one launcher.sh "env perl -MFile::Find -e 'print 1'"
one no-code.sh "perl -Iinc $N/tool.pl"
: > "$N/tool.pl"
one code-double.sh "perl -MFile::Find -e \"print 1\""
one code-glued.sh "perl -MFile::Find -e'print 1'"
script code-joined.sh "perl -MFile::Find -pe 's/a/b/ if 1'x \"\$1\" \"\$2\""
one ends-switches.sh "perl -MFile::Find -- -i"
one ends-switches-behind.sh "perl -MFile::Find -e 'print 1' -- -i"
script redirected.sh "perl -MFile::Find -e 'print 1' \"\$1\" 2>/dev/null"
# White space the shell cuts no word on, behind the code: the shell joins the word behind it to
# the code, where the # makes it a comment, so "-i" is the first word behind the code and a switch.
blank_behind(){ script "$1" "perl -MFile::Find -pe 's/a/b/;#'$2$3 \"-i\" \"\$1\""; }
blank_behind form-feed.sh $'\f' --
blank_behind vertical-tab.sh $'\v' --
blank_behind vertical-tab-name.sh $'\v' list.txt
blank_behind no-break-space.sh $'\xc2\xa0' --
blank_behind carriage-return.sh $'\r' --
# 4. Switches from outside the words of the command.
one option-prefix.sh "PERL5OPT=-Mstrict perl -MFile::Find -pe 's/a/b/'"
script option-exported.sh 'export PERL5OPT=-Mstrict' "perl -MFile::Find -pe 's/a/b/' \"\$1\""
script option-outer.sh 'export PERL5OPT=-Mstrict' "bash $N/module-loop.sh \"\$1\""
script option-ruby.sh 'export RUBYOPT=-rjson' "ruby -rfileutils -pe '\$_.upcase!' \"\$1\""
script function-named.sh 'perl() { command perl -i "$@"; }' "perl -MFile::Find -pe 's/a/b/' \"\$1\""
script alias-named.sh 'shopt -s expand_aliases' "alias perl='perl -i'" "perl -MFile::Find -pe 's/a/b/' \"\$1\""
script code-first-line.sh "perl -MFile::Find -pe '#!perl -0777i" "s/a/b/' \"\$1\""
one code-variable.sh "perl -MFile::Find -pe 'BEGIN { \$^I = q() } s/a/b/'"
one code-variable-named.sh "perl -MFile::Find -MEnglish -pe 'BEGIN { \$INPLACE_EDIT = q() } s/a/b/'"
one code-variable-ruby.sh "ruby -rfileutils -pe 'BEGIN { \$-i = %q() }; \$_.upcase!'"
# 5. Commands this reading is not asked about.
script crude.sh "perl -MFile::Find -e 'print 1' \"\$1\"" 'echo "never closed'

PIDF="$FIX/watch.pid"
# It sleeps longer than this suite is allowed to run, and the last check says so if it ever goes.
( bash -c 'exec -a "'"$FIX"'/src/claude-sync watch" sleep 1500' </dev/null >/dev/null 2>&1 &
  printf '%s\n' "$!" > "$PIDF" ) </dev/null >/dev/null 2>&1
WPID="$(cat "$PIDF" 2>/dev/null)"
for _ in $(seq 1 200); do
  case "$(ps -o command= -p "$WPID" 2>/dev/null || true)" in *claude-sync*watch*) break ;; esac
done
case "$(ps -o command= -p "$WPID" 2>/dev/null || true)" in
  *claude-sync*watch*) ;;
  *) not_run "the fixture watcher process could not be started with a readable command line" ;;
esac

RC=0; OUT=""
unset CLAUDE_CODE_SESSION_ID PERL5OPT RUBYOPT
SID="11111111-aaaa-4bbb-8ccc-000000005458"
runbash(){ # runbash <command> [cwd, the development checkout when left out]
  OUT="$(python3 -c '
import json, sys
print(json.dumps({"tool_name": "Bash", "session_id": sys.argv[3], "cwd": sys.argv[2], "tool_input": {"command": sys.argv[1]}}))
' "$1" "${2:-$D}" "$SID" | env SYNC_WATCH_PID_FILE="$PIDF" SYNC_HOLD_FILE="$FIX/hold" PAYLOAD_WRITE_STATE_DIR="$FIX/state" bash "${GATE:-$HOOK}" 2>&1)"; RC=$?
}
refused(){ if [ "$RC" -eq 2 ]; then check "$1" ok; else check "$1" "exit $RC, said: ${OUT:0:160}"; fi; }
allowed(){
  if [ "$RC" -eq 0 ] && [ -z "$(printf '%s' "$OUT" | tr -d '[:space:]')" ]; then check "$1" ok
  else check "$1" "exit $RC, said: ${OUT:0:160}"; fi
}
says(){ case "$OUT" in *"$2"*) check "$1" ok ;; *) check "$1" "did not say '$2', said: ${OUT:0:160}"; esac; }
# The refusal a write typed out gets, from the reading of script files.
as_a_write(){ # as_a_write <row>
  refused "$1"
  says "$1: by the checkout's payload folder" "REFUSED a write to $D/payload"
  says "$1: its reading" "(script files)"
}
# handed <script file>: the script file run with the payload file as its one word.
handed(){ runbash "bash $N/$1 $P"; }

# The fixture is only a fixture if a plain write is refused and a plain write elsewhere is not.
runbash "echo x > $P"
refused "control: a redirect to the checkout's payload is refused"
runbash "echo x > $E/a"
allowed "control: a redirect outside payload is let through"

echo "1. a module or a folder named, and the file only read"

handed module.sh
allowed "a1: perl -MFile::Find -e, handed a payload file"
handed module-loop.sh
allowed "a2: perl -MFile::Find -pe, which prints what it reads"
runbash "bash $N/modules.sh $P $D/payload/hooks"
allowed "a3: three modules, one with a list, and -- in front of four words"
handed module-small.sh
allowed "a4: perl -mFile::Find"
handed include.sh
allowed "a5: perl -Ilib -ne"
handed include-apart.sh
allowed "a6: perl -I lib, the folder a word of its own, with -lne"
handed slurp.sh
allowed "a7: perl -0777 -ne beside a module"
runbash "bash $N/under.sh $D/payload"
allowed "a8: one word behind the code that holds the argument and more"
runbash "bash $N/named-first.sh $P $D/payload/hooks"
allowed "a9: a plain file name first behind the code"
runbash "bash $N/function.sh $D/payload/hooks"
allowed "a10: a function whose code runs over several lines, as tools/check-mods.sh has them"
handed ruby.sh
allowed "a11: ruby -rfileutils -Ilib -ne"
handed ruby-apart.sh
allowed "a12: ruby -r fileutils -I lib, each value a word of its own"
handed outer.sh
allowed "a13: a script file that hands its argument on to one of these"
REPO="$(bash "$DIR/lib/checkout-root.sh" "$DIR/.." 2>/dev/null || true)"
CHECK_MODS=""
[ -n "$REPO" ] && CHECK_MODS="$REPO/tools/check-mods.sh"
if [ -n "$CHECK_MODS" ] && [ -f "$CHECK_MODS" ]; then
  runbash "bash $CHECK_MODS $D/payload/mods"
  allowed "a14: tools/check-mods.sh handed the payload mods folder, written out in full"
  runbash "bash $CHECK_MODS payload/mods"
  allowed "a15: the same as README has it, from the top of the checkout"
else
  echo "  not measured: tools/check-mods.sh is not beside this copy of the hooks, so the documented call was not asked"
fi

echo "2. every spelling of the in place switch beside a module stays refused"

for row in "b1 in-place-pi.sh:-pi" "b2 in-place-apart.sh:-i apart" "b3 in-place-suffix.sh:-i.bak" "b4 in-place-pie.sh:-pie" \
  "b5 in-place-slurp.sh:-0777 -i" "b6 in-place-digits.sh:-0777pi" "b7 in-place-lines.sh:-lpi" "b8 in-place-warn.sh:-wpi.orig" \
  "b9 in-place-first.sh:-pi in front of the module" "b10 in-place-behind.sh:-i behind the code" \
  "b11 in-place-behind-digits.sh:-0777i behind the code" "b12 in-place-ruby.sh:ruby -i" "b13 in-place-ruby-pi.sh:ruby -pi" \
  "b14 in-place-ruby-suffix.sh:ruby -i.bak" "b15 in-place-ruby-behind.sh:ruby -i behind the code" \
  "b16 in-place-env.sh:env perl -i" "b17 in-place-command.sh:command perl -pi" "b18 in-place-path.sh:/usr/bin/perl -pi"; do
  name="${row%%:*}"
  handed "${name#* }"
  as_a_write "${name%% *}: ${row#*:}"
done

echo "3. a command where which word is a switch cannot be told stays refused"

for row in "c1 value-first.sh:a value in front of the module" "c2 value-behind-module.sh:a value behind the module" \
  "c3 value-quoted.sh:a value in quotes among the switches" "c4 value-behind-code.sh:a bare value behind the code" \
  "c6 bare-word.sh:the argument outside quotes" "c7 every-word.sh:every argument behind the code" \
  "c8 quoted-switch.sh:a switch in quotes" "c9 built-switch.sh:a switch put together from two pieces" \
  "c10 quoted-behind.sh:a switch in quotes behind the code" "c11 module-with-code.sh:a module word that holds code" \
  "c12 unknown-s.sh:-s" "c13 unknown-x.sh:-x" "c14 unknown-d.sh:-di" "c15 joined.sh:a module joined to another switch" \
  "c16 launcher.sh:env in front of perl" "c17 no-code.sh:a program file in place of code" \
  "c18 code-double.sh:code in double quotes" "c19 code-glued.sh:code joined to its switch" \
  "c20 code-joined.sh:a letter joined to the code, with two words behind it" "c21 ends-switches.sh:-- and then -i, with no code" \
  "c22 ends-switches-behind.sh:-i behind --" "c23 redirected.sh:a redirection behind the one word" \
  "c24 form-feed.sh:a form feed behind the code, then -- and a switch in quotes" \
  "c25 vertical-tab.sh:a vertical tab behind the code, then -- and a switch in quotes" \
  "c26 vertical-tab-name.sh:a vertical tab behind the code, then a file name and a switch in quotes" \
  "c27 no-break-space.sh:a no break space behind the code, then -- and a switch in quotes" \
  "c28 carriage-return.sh:a carriage return behind the code, then -- and a switch in quotes"; do
  name="${row%%:*}"
  handed "${name#* }"
  as_a_write "${name%% *}: ${row#*:}"
done
runbash "bash $N/two-words.sh -i $P"
as_a_write "c5: two words behind the code, the first of which the call makes -i"

echo "4. switches from outside the words of the command stay refused"

for row in "d1 option-prefix.sh:PERL5OPT in front of perl" "d2 option-exported.sh:PERL5OPT set on the line above" \
  "d3 option-outer.sh:PERL5OPT set by the script file that runs this one" "d4 option-ruby.sh:RUBYOPT" \
  "d5 function-named.sh:a function named perl" "d6 alias-named.sh:an alias named perl" \
  "d7 code-first-line.sh:code whose first line names switches" "d8 code-variable.sh:code that sets the in place variable" \
  "d9 code-variable-named.sh:the same by its long name" "d10 code-variable-ruby.sh:the same in ruby"; do
  name="${row%%:*}"
  handed "${name#* }"
  as_a_write "${name%% *}: ${row#*:}"
done
runbash "PERL5OPT=-Mstrict bash $N/module-loop.sh $P"
as_a_write "d11: PERL5OPT set in the call"
runbash "export RUBYOPT=-rjson; bash $N/ruby.sh $P"
as_a_write "d12: RUBYOPT set in the call"
PERL5OPT=-Mstrict runbash "bash $N/module-loop.sh $P"
as_a_write "d13: PERL5OPT set where the gate itself runs"

echo "5. commands this reading is not asked about are read as they were"

runbash "perl -MFile::Find -e 'print 1' $P"
refused "e1: the command typed in the call"
runbash "cat > $N/made.sh <<'EOF'
perl -MFile::Find -e 'print 1' \"\$1\"
EOF
bash $N/made.sh $P"
refused "e2: a script the call writes and then runs"
handed crude.sh
refused "e3: a script file only the crude cut can read"
runbash "bash $N/module.sh $E/a"
allowed "e4: one of these handed a file outside payload"

echo "6. drafts of the gate these rows would catch"

# A copy of the gate with one line changed, beside the same lib folder. A copy that did not come
# out one line different proves nothing, so that is checked first.
DRAFTS="$FIX/drafts"
draft(){ # draft <name> <how the line to change starts> <what that line becomes>
  mkdir -p "$DRAFTS/$1"
  ln -s "$DIR/lib" "$DRAFTS/$1/lib"
  python3 -c '
import sys
gate, copy, start, new = sys.argv[1:5]
lines = open(gate).read().split("\n")
hits = [i for i, l in enumerate(lines) if l.startswith(start)]
if len(hits) == 1:
    lines[hits[0]] = new
    open(copy, "w").write("\n".join(lines))
sys.exit(0 if len(hits) == 1 else 1)
' "$HOOK" "$DRAFTS/$1/payload-write-gate.sh" "$2" "$3" 2>/dev/null \
    || not_run "the draft of the gate named $1 did not come out one line different from the gate"
}
draft i-stands-with-the-others 'SWITCHES = {"perl": ("anpw",' 'SWITCHES = {"perl": ("ainpw", "MmI", "I", "eE"), "ruby": ("anpw", "Ir", "Ir", "e")}'
draft any-word-is-a-switch-word 'SWITCH_WORD = re.compile(' 'SWITCH_WORD = re.compile(r"-\S+\Z")'
draft a-value-is-a-file '    return len(behind) == 1 and bool(ONE_VALUE.match(behind[0]))' '    return bool(ONE_VALUE.match(behind[0]))'
draft any-word-behind-the-code '    if not behind or behind[0] == "--" or FILE_WORD.match(behind[0]):' '    if True:'
draft the-code-is-not-read '    if IN_PLACE_CODE.search(code) or any(' '    if any(IN_PLACE_WORD.match(w) for w in code.split() + behind):'
draft the-old-test-is-dropped '    if IN_PLACE_CODE.search(code) or any(' '    if IN_PLACE_CODE.search(code):'
draft the-code-ends-anywhere '    if rest[:1] != "\x27" or end < 0 or not (' '    if rest[:1] != "\x27" or end < 0:'
draft a-script-of-the-call-too '    calm = sure is not None and ' '    calm = no_in_place_switch(text)'
draft nothing-set-where-the-gate-runs '            told = not (os.environ.get("PERL5OPT") or os.environ.get("RUBYOPT")' '            told = not (False'
draft nothing-from-outside '                        or any(SWITCHES_ELSEWHERE.search(t) for t in (AS_TYPED, call) + texts)' '                        or False'
draft the-crude-cut-is-the-file '                        or any(_sw.read_crudely(t, folder) for t in (call,) + texts))' '                        or False)'
draft every-switch-reads '    if head in ("perl", "ruby") and not reads and any(' '    if head in ("perl", "ruby") and any(IN_PLACE_WORD.match(w) for w in args):'
draft any-white-space-cuts-a-word 'BLANKS = "' 'BLANKS = " \t\n\r\x0b\x0c\xa0"'

KEPT_GATE="${GATE:-}"
GATE="$DRAFTS/i-stands-with-the-others/payload-write-gate.sh"
handed in-place-pi.sh
allowed "a draft that takes i for a switch with no effect lets b1 through"
GATE="$DRAFTS/any-word-is-a-switch-word/payload-write-gate.sh"
handed module-with-code.sh
allowed "a draft that takes any word behind a dash for a plain one lets c11 through"
GATE="$DRAFTS/a-value-is-a-file/payload-write-gate.sh"
runbash "bash $N/two-words.sh -i $P"
allowed "a draft that takes a value behind the code for a file lets c5 through"
GATE="$DRAFTS/any-word-behind-the-code/payload-write-gate.sh"
handed in-place-behind-digits.sh
allowed "a draft that reads no word behind the code lets b11 through"
handed quoted-behind.sh
allowed "the same draft lets c10 through"
GATE="$DRAFTS/the-code-is-not-read/payload-write-gate.sh"
handed code-first-line.sh
allowed "a draft that does not read the code lets d7 through"
handed code-variable.sh
allowed "the same draft lets d8 through"
GATE="$DRAFTS/the-old-test-is-dropped/payload-write-gate.sh"
handed ends-switches-behind.sh
allowed "a draft that drops the test this reading stands beside lets c22 through"
GATE="$DRAFTS/the-code-ends-anywhere/payload-write-gate.sh"
handed code-joined.sh
allowed "a draft that ends the code at its quote, whatever is joined, lets c20 through"
GATE="$DRAFTS/a-script-of-the-call-too/payload-write-gate.sh"
runbash "cat > $N/made.sh <<'EOF'
perl -MFile::Find -e 'print 1' \"\$1\"
EOF
bash $N/made.sh $P"
allowed "a draft that asks this reading of a script the call writes lets e2 through"
handed option-exported.sh
allowed "the same draft, which asks nothing of the files, lets d2 through"
GATE="$DRAFTS/nothing-from-outside/payload-write-gate.sh"
handed option-outer.sh
allowed "a draft that looks for no switch outside the command lets d3 through"
handed function-named.sh
allowed "the same draft lets d5 through"
GATE="$DRAFTS/nothing-set-where-the-gate-runs/payload-write-gate.sh"
PERL5OPT=-Mstrict runbash "bash $N/module-loop.sh $P"
allowed "a draft that does not ask what the gate runs with lets d13 through"
GATE="$DRAFTS/the-crude-cut-is-the-file/payload-write-gate.sh"
handed crude.sh
allowed "a draft that takes a crude cut for the file lets e3 through"
GATE="$DRAFTS/every-switch-reads/payload-write-gate.sh"
handed module.sh
as_a_write "a draft that never asks this reading refuses a1"
GATE="$DRAFTS/any-white-space-cuts-a-word/payload-write-gate.sh"
handed form-feed.sh
allowed "a draft that cuts a word on any white space lets c24 through"
handed vertical-tab-name.sh
allowed "the same draft lets c26 through"
handed no-break-space.sh
allowed "the same draft lets c27 through"
handed carriage-return.sh
allowed "the same draft lets c28 through"
GATE="$KEPT_GATE"

case "$(ps -o command= -p "$WPID" 2>/dev/null || true)" in
  *claude-sync*watch*) check "the stand in watcher lived to the end of the suite" ok ;;
  *) check "the stand in watcher lived to the end of the suite" "it had gone, so every answer after that was given with no watcher and proves nothing" ;;
esac

echo
echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
