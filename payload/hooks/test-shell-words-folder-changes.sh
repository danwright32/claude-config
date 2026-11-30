#!/usr/bin/env bash
# The shared command reader (lib/shell-words.py) follows every word that moves the shell for a
# caller that asks it to, and reads the folders a find searches (claude-config#3872).
#
# What this suite holds:
#   R0  a caller that asks for nothing is given the reading that follows cd alone: the shell does
#       not make every pushd, popd and chdir written, so following them is for a caller that also
#       judges the command where the shell was;
#   R1  asked (follow_stack(True)), a command after pushd, popd or chdir is placed where that word
#       leaves the shell, in
#       commands(), in the crude cut and in every_command(), under the rules a cd is placed by: one
#       in brackets, in a pipeline or sent to the background moves a shell of its own;
#   R2  an entry of the folder list named by its number is a folder only the shell knows, given as
#       "-", never as the folder the shell was in;
#   R3  follow_stack(False) gives the reading that follows cd alone, for a caller that judges a
#       command both ways, and gives back what was set;
#   R4  find_writes names the folders a find searches, whether it deletes, and each command it
#       runs with the folder where {} stands.
# Nothing here runs a command: each row hands the reader a text.
set -uo pipefail

# Its own wall clock, and whatever it starts stopped with it however it ends (claude-config#465).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SW="$DIR/lib/shell-words.py"

pass=0
fail=0
check() { if [[ "$2" == "ok" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 ($2)"; fi; }

T="$(mktemp -d "${TMPDIR:-/tmp}/folder-changes.XXXXXXXX")" || exit 1
case "${T%/}" in ''|/|"${HOME%/}") echo "refusing to run: throwaway directory came back as '$T'" >&2; exit 2 ;; esac
trap 'rm -rf "$T"' EXIT

echo "the shared reader: every word that moves the shell is followed (claude-config#3872)"

# One line for each check: "ok<TAB>description" or "FAIL<TAB>description<TAB>why".
python3 -B - "$SW" > "$T/rows.tsv" <<'PY'
import importlib.util
import sys

spec = importlib.util.spec_from_file_location("shell_words", sys.argv[1])
sw = importlib.util.module_from_spec(spec)
spec.loader.exec_module(sw)


def row(what, got, want):
    what = what.replace("\t", " ").replace("\n", " ")
    if got == want:
        print("ok\t" + what)
    else:
        print("FAIL\t%s\tgot %r, expected %r" % (what, got, want))


def where(text, word="x", reader=None):
    """The folder the reader places the command `word` in, "" for the folder the text starts in."""
    found = [d for d, t in (reader or sw.commands)(text) if t.strip() == word]
    return found[-1] if found else None


def tried(what, f, want):
    try:
        got = f()
    except Exception as e:
        got = "raised %s: %s" % (type(e).__name__, e)
    row(what, got, want)


# R0: what a caller that asks for nothing is given.
tried("R0 unasked, a command after a pushd is placed where the text starts", lambda: where("pushd /a; x"), "")
tried("R0 unasked, so is a command after a chdir", lambda: where("chdir /a; x"), "")
tried("R0 unasked, a chdir is no cd to cd_target", lambda: sw.cd_target("chdir /a"), None)
tried("R0 unasked, the crude cut follows cd alone",
      lambda: where("cd /s; pushd /a; x; echo \"open", reader=sw.crude_commands), "/s")
tried("R0 unasked, an eval of a pushd is given no reason",
      lambda: [why for _, _, w, why, _ in sw.every_command("eval 'pushd /a'") if w == "eval"], [""])
tried("R0 control: unasked, a command after a cd is placed where the cd went", lambda: where("cd /a; x"), "/a")
tried("R0 asking for the other words gives back that nothing was asked", lambda: sw.follow_stack(True), False)

# R1: placed where the word leaves the shell.
tried("R1 a command after a pushd is placed where the pushd went", lambda: where("pushd /a; x"), "/a")
tried("R1 a command joined to a pushd by && is placed there too", lambda: where("pushd /a && x"), "/a")
tried("R1 a popd goes back to where its pushd was made", lambda: where("pushd /a; popd; x"), "")
tried("R1 after two pushd and one popd the shell is where the first went", lambda: where("pushd /a; pushd /b; popd; x"), "/a")
tried("R1 a pushd with no word swaps back to the folder the first left", lambda: where("pushd /a; pushd; x"), "")
tried("R1 swapped twice the shell is where the first pushd went", lambda: where("pushd /a; pushd; pushd; x"), "/a")
tried("R1 a relative pushd is read from where the shell is", lambda: where("cd /a; pushd b; x"), "/a/b")
tried("R1 and its popd goes back to where the cd left the shell", lambda: where("cd /a; pushd b; popd; x"), "/a")
tried("R1 a pushd whose output is sent away is still a pushd", lambda: where("pushd /a >/dev/null; x"), "/a")
tried("R1 a popd with nothing on the list leaves the shell where it is", lambda: where("cd /a; popd; x"), "/a")
tried("R1 a command after a chdir is placed where the chdir went", lambda: where("chdir /a; x"), "/a")
tried("R1 a chdir is read as a cd by cd_target", lambda: sw.cd_target("chdir /a"), "/a")
tried("R1 a pushd in brackets moves a shell of its own", lambda: where("(pushd /a); x"), "")
tried("R1 a command inside those brackets is placed where the pushd went", lambda: where("(pushd /a; x)"), "/a")
tried("R1 a pushd in a pipeline moves a shell of its own", lambda: where("pushd /a | cat; x"), "")
tried("R1 a pushd sent to the background moves a shell of its own", lambda: where("pushd /a & x"), "")
tried("R1 the crude cut follows a pushd in a text the reader cannot read",
      lambda: where("pushd /a; x; echo \"open", reader=sw.crude_commands), "/a")
tried("R1 the crude cut follows a chdir and a popd",
      lambda: where("cd /s; pushd /a; chdir /b; popd; x; echo \"open", reader=sw.crude_commands), "/s")
tried("R1 a string a shell is handed starts where a pushd before it went",
      lambda: [d for d, t, _, _, depth in sw.every_command("pushd /a; bash -c 'x'") if depth == 1], ["/a"])
tried("R1 a pushd inside such a string moves the commands after it there",
      lambda: [d for d, t, _, _, depth in sw.every_command("bash -c 'pushd /a; x'") if depth == 1 and t.strip() == "x"], ["/a"])
tried("R1 an eval of a pushd moves the shell that runs it, and is given the reason an eval of a cd is",
      lambda: [why for _, _, w, why, _ in sw.every_command("eval 'pushd /a'") if w == "eval"],
      [why for _, _, w, why, _ in sw.every_command("eval 'cd /a'") if w == "eval"])
tried("R1 control: an eval of a cd is given a reason at all",
      lambda: bool([why for _, _, w, why, _ in sw.every_command("eval 'cd /a'") if w == "eval" and why]), True)
tried("R1 control: a command after a cd is placed where the cd went", lambda: where("cd /a; x"), "/a")
tried("R1 control: a word that only holds the letters is no pushd", lambda: where("echo pushd /a; x"), "")

# R2: a folder only the shell knows.
tried("R2 a pushd to an entry of the list by its number goes where only the shell knows", lambda: where("pushd +1; x"), "-")
tried("R2 so does a popd of an entry by its number", lambda: where("pushd /a; popd -0; x"), "-")

# R3: the reading that follows cd alone.
was = sw.follow_stack(False)
tried("R3 follow_stack gives back what was set", lambda: was, True)
tried("R3 with cd alone followed, a command after a pushd is placed where the text starts", lambda: where("pushd /a; x"), "")
tried("R3 and so is a command after a chdir", lambda: where("chdir /a; x"), "")
tried("R3 and a chdir is no cd to cd_target", lambda: sw.cd_target("chdir /a"), None)
tried("R3 and an eval of a pushd is given no reason", lambda: [why for _, _, w, why, _ in sw.every_command("eval 'pushd /a'") if w == "eval"], [""])
tried("R3 while a cd is followed as before", lambda: where("cd /a; pushd /b; x"), "/a")
tried("R3 and a pushd is still read by stack_change, whatever is followed", lambda: sw.stack_change("pushd /a"), ("pushd", "/a"))
tried("R3 setting it back gives back what was set", lambda: sw.follow_stack(True), False)
tried("R3 and the pushd is followed again", lambda: where("pushd /a; x"), "/a")

# R4: what a find writes.
tried("R4 find -delete: the folder it searches, and that it deletes",
      lambda: sw.find_writes("payload/hooks -name x.sh -delete".split()), (["payload/hooks"], True, []))
tried("R4 find with no action deletes nothing and runs nothing",
      lambda: sw.find_writes("payload/hooks -name x.sh".split()), (["payload/hooks"], False, []))
tried("R4 find naming no folder searches the one it runs in",
      lambda: sw.find_writes("-name x.sh -delete".split()), (["."], True, []))
tried("R4 an option before the folders is no folder",
      lambda: sw.find_writes("-L -x a b -type f".split()), (["a", "b"], False, []))
tried("R4 -f names a folder",
      lambda: sw.find_writes("-f a b -delete".split()), (["a", "b"], True, []))
tried("R4 -exec ending in + gives the command with the folder where {} stands",
      lambda: sw.find_writes("payload -name x.sh -exec rm {} +".split()), (["payload"], False, ["rm payload"]))
tried("R4 -exec ending in an escaped ; gives the same",
      lambda: sw.find_writes("payload -exec rm -f {} \\;".split()), (["payload"], False, ["rm -f payload"]))
tried("R4 one command for each folder searched",
      lambda: sw.find_writes("a b -execdir mv {} /t ;".split()), (["a", "b"], False, ["mv a /t", "mv b /t"]))
tried("R4 two -exec give two commands",
      lambda: sw.find_writes("a -exec cat {} ; -ok rm {} ;".split()), (["a"], False, ["cat a", "rm a"]))
tried("R4 a quoted {} is filled too",
      lambda: sw.find_writes(["a", "-exec", "rm", "'{}'", "+"]), (["a"], False, ["rm 'a'"]))
tried("R4 a folder after -- is a folder",
      lambda: sw.find_writes("-- payload/hooks -name x.sh -delete".split()), (["payload/hooks"], True, []))
tried("R4 and so is one after an option and --",
      lambda: sw.find_writes("-P -- a b -delete".split()), (["a", "b"], True, []))
tried("R4 the word after -- is a folder even when it starts with a dash",
      lambda: sw.find_writes("-- -odd -delete".split()), (["-odd"], True, []))
tried("R4 escaped braces are filled as plain ones are",
      lambda: sw.find_writes(["a", "-exec", "rm", "\\{\\}", "\\;"]), (["a"], False, ["rm a"]))
tried("R4 and so are braces with one of the two escaped",
      lambda: sw.find_writes(["a", "-exec", "rm", "\\{}", "+"]), (["a"], False, ["rm a"]))
tried("R4 control: a folder whose name holds the word is no action",
      lambda: sw.find_writes("x-delete -name y".split()), (["x-delete"], False, []))
tried("R4 a + that does not stand straight after {} is a word of the command, never its end",
      lambda: sw.find_writes(["a", "-exec", "rm", "-rf", "+", "{}", "\\;"]), (["a"], False, ["rm -rf + a"]))
tried("R4 the same with the + in quotes and with -ok",
      lambda: sw.find_writes(["a", "-ok", "rm", "'+'", "{}", ";"]), (["a"], False, ["rm '+' a"]))
tried("R4 a + inside a command ended by ; leaves the command after it read too",
      lambda: sw.find_writes("a -exec expr 1 + 1 ; -exec rm {} ;".split()), (["a"], False, ["expr 1 + 1", "rm a"]))
tried("R4 a + straight after {} ends the command, and a second + after it is no part of it",
      lambda: sw.find_writes("a -exec rm + {} + -print".split()), (["a"], False, ["rm + a"]))
tried("R4 a + straight after escaped braces ends the command",
      lambda: sw.find_writes(["a", "-exec", "rm", "\\{\\}", "+", "-delete"]), (["a"], True, ["rm a"]))
tried("R4 control: a + as the first word after -exec ends nothing",
      lambda: sw.find_writes("a -exec + {} ;".split()), (["a"], False, ["+ a"]))
PY
rc=$?
[ "$rc" -eq 0 ] && check "the reader was loaded and every row was asked" ok \
  || check "the reader was loaded and every row was asked" "python exited $rc, so the rows below are not all there"

rows=0
while IFS=$'\t' read -r verdict what why; do
  [ -n "$verdict" ] || continue
  rows=$((rows + 1))
  if [ "$verdict" = "ok" ]; then check "$what" ok; else check "$what" "${why:-no reason given}"; fi
done < "$T/rows.tsv"
# A suite that asked nothing passes nothing: the count is what says the rows were there.
[ "$rows" -eq 64 ] && check "every one of the 64 rows gave an answer" ok \
  || check "every one of the 64 rows gave an answer" "$rows rows answered"

echo
echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
