#!/usr/bin/env bash
# Tests for require-tests-before-push.sh: the docs-only classifier (docs_style_for / diff_docs_only)
# copied out of the hook into a scratch script that runs each case as a process of its own, and the
# whole gate driven end to end as a subprocess. The is_test /
# is_source file classifier moved to lib/source-class.sh (shared with simplify-before-push.sh); its
# cases live in test-source-class.sh and this suite no longer asserts on it directly (the end to end
# runs exercise it through the real hook, which sources the lib itself).
# git keeps every push of this suite on this machine. It stays the first line of code and the
# variable is named nowhere else, or the merge gates refuse the suite's run (lib/merge-target.sh).
export GIT_ALLOW_PROTOCOL=file
set -uo pipefail

# Its own wall clock, and whatever it starts stopped with it however it ends (claude-config#465).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HOOK="$DIR/require-tests-before-push.sh"
. "$DIR/lib/require-tests-suite-harness.sh" || {
  echo "FAIL: $(basename "$0"): lib/require-tests-suite-harness.sh is missing, so there is no stand in reviewer, scratch repository or gate call to run the cases with. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}

# docs_style_for / diff_docs_only / py_docstrings_as_comments are this gate's own, so they are
# pulled out of the hook. is_test / is_source are not used here: they moved to lib/source-class.sh
# and test-source-class.sh covers them.
#
# The definitions are copied into a scratch script that runs the one named in its arguments, and
# each is called through it as a process of its own, rather than evaluated into this shell. An
# eval here ends what the Slack drafts gate can follow of this suite's variables, so it could not
# work out the files sourced further down (claude-config#2538). Every case below reaches the
# hook's own definition all the same, and anything a case changes for one call (HOOK_DIR, a
# stand in mktemp on PATH) is handed to that process.
FNS_DIR="$(mktemp -d)"
FNS="$FNS_DIR/hook-functions.sh"
{
  sed -n '/^docs_style_for() {/,/^}/p; /^diff_docs_only() {/,/^}/p; /^py_docstrings_as_comments() {/,/^}/p' "$HOOK"
  printf '%s\n' '"$@"'
} > "$FNS"
# A function the copy missed would fail every call, which each "expected NOT docs-only" case would
# then count as a pass, so each must be found before any case is believed (L98).
for fn in docs_style_for diff_docs_only py_docstrings_as_comments; do
  grep -q "^$fn() {" "$FNS" || { fail=$((fail+1)); echo "FAIL: $fn() was not found in $HOOK, so the cases calling it prove nothing"; }
done
docs_style_for() { bash "$FNS" docs_style_for "$@"; }
diff_docs_only() { bash "$FNS" diff_docs_only "$@"; }
MKTEMP_STANDIN=""
py_docstrings_as_comments() {
  HOOK_DIR="$HOOK_DIR" PATH="${MKTEMP_STANDIN:+$MKTEMP_STANDIN:}$PATH" bash "$FNS" py_docstrings_as_comments "$@"
}

want_docsonly()    { if printf '%s' "$2" | diff_docs_only "$1"; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: expected DOCS-ONLY ($1): [$2]"; fi; }
want_notdocsonly() { if printf '%s' "$2" | diff_docs_only "$1"; then fail=$((fail+1)); echo "FAIL: expected NOT-docs-only ($1): [$2]"; else pass=$((pass+1)); fi; }
want_style()       { local got; got="$(docs_style_for "$1")"; if [ "$got" = "$2" ]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: style $1 expected $2 got $got"; fi; }

# The is_test / is_source classification cases moved to test-source-class.sh when the classifier
# moved to lib/source-class.sh. The end-to-end cases below still drive the real hook, which sources
# the same lib, so a classification regression that mattered to THIS gate still shows here.

# --- #733: docs-only (comment/blank) diffs need no test ---
want_docsonly slash "$(printf 'diff --git a/lib/foo.js b/lib/foo.js\n--- a/lib/foo.js\n+++ b/lib/foo.js\n@@ -1,2 +1,3 @@\n const x = 1;\n+// explain the thing\n const y = 2;\n')"
want_docsonly slash "$(printf -- '--- a/lib/foo.js\n+++ b/lib/foo.js\n@@\n+/**\n+ * Does the thing.\n+ */\n')"
want_docsonly slash "$(printf -- '--- a/foo.js\n+++ b/foo.js\n@@\n+\n+    \n')"
want_docsonly slash "$(printf -- '--- a/foo.js\n+++ b/foo.js\n@@\n-  // old note\n')"
want_docsonly slash "$(printf -- '--- a/foo.js\n+++ b/foo.js\n@@\n+ */\n')"
# A diff with NO changed content lines at all (a mode/permission change, a pure
# rename) must NOT count as docs-only -- we saw no documentation change, so the
# hard floor applies. See the fail-closed guard in diff_docs_only.
want_notdocsonly slash ""
want_docsonly    hash "$(printf -- '--- a/s.py\n+++ b/s.py\n@@\n+# a python comment\n')"

# --- real code must STILL block (these guard against over-allowing) ---
want_notdocsonly slash "$(printf -- '--- a/lib/foo.js\n+++ b/lib/foo.js\n@@\n+const z = 3;\n')"
want_notdocsonly slash "$(printf -- '--- a/lib/foo.js\n+++ b/lib/foo.js\n@@\n+  #count = 0;\n')"
want_notdocsonly slash "$(printf -- '--- a/x.c\n+++ b/x.c\n@@\n+  *ptr = value;\n')"
want_notdocsonly slash "$(printf -- '--- a/foo.js\n+++ b/foo.js\n@@\n+// good\n+const q = 4;\n')"
want_notdocsonly slash "$(printf -- '--- a/foo.js\n+++ b/foo.js\n@@\n+const a = 1; // note\n')"
want_notdocsonly hash "$(printf -- '--- a/s.py\n+++ b/s.py\n@@\n+x = 1\n')"
want_notdocsonly hash "$(printf -- '--- a/s.py\n+++ b/s.py\n@@\n+y = a // b\n')"

# --- comment style routing by extension ---
want_style foo.py hash
want_style foo.rb hash
want_style path/to/foo.ex hash
want_style foo.exs hash
want_style foo.js slash
want_style foo.ts slash
want_style foo.go slash
want_style foo.c slash

# --- #733 follow-up: a leading-operator code line must NOT read as a comment ---
# "const a = b" / "  * 2;" -> changing 2 to 3 is a real behavior change whose
# only diff lines start with '*'. It must block.
want_notdocsonly slash "$(printf -- '--- a/calc.js\n+++ b/calc.js\n@@\n-  * 2;\n+  * 3;\n')"
want_notdocsonly slash "$(printf -- '--- a/calc.js\n+++ b/calc.js\n@@\n+  * factor;\n')"
# Editing wording inside an EXISTING block comment, with no '/*' opener in what
# the diff shows, cannot be told from leading-operator code, so without the lines
# above it this still blocks rather than reopen the hole above.
want_notdocsonly slash "$(printf -- '--- a/foo.js\n+++ b/foo.js\n@@\n- * old wording\n+ * new wording\n')"

# --- claude-config#1238: judged from the file the line sits in ---------------
# The gate reads each file's diff with every line of the file around it, so a
# '*' line is a comment exactly when its own image has a '/*' open above it and
# no '*/' between. Rewording inside an existing JSDoc passes; the
# leading-operator change still blocks, however many comments sit above it.
want_docsonly slash "$(printf -- 'diff --git a/f.js b/f.js\n--- a/f.js\n+++ b/f.js\n@@ -1,6 +1,6 @@\n /**\n  * keep\n- * old wording\n+ * new wording\n  */\n const a = 1;\n')"
want_docsonly slash "$(printf -- 'diff --git a/f.js b/f.js\n--- a/f.js\n+++ b/f.js\n@@ -1,4 +1,3 @@\n /*\n- * a line taken out\n  * kept\n  */\n')"
want_notdocsonly slash "$(printf -- 'diff --git a/m.js b/m.js\n--- a/m.js\n+++ b/m.js\n@@ -1,3 +1,3 @@\n /* a note */\n const a = b\n-  * 2;\n+  * 3;\n')"
want_notdocsonly slash "$(printf -- 'diff --git a/s.js b/s.js\n--- a/s.js\n+++ b/s.js\n@@ -1,2 +1,2 @@\n const s = "/*";\n-  * 2;\n+  * 3;\n')"
# Lines above the first hunk, or between two, are not shown, so what they leave
# open is unknown and a '*' line there is not trusted.
want_notdocsonly slash "$(printf -- 'diff --git a/g.js b/g.js\n--- a/g.js\n+++ b/g.js\n@@ -4,2 +4,2 @@\n x = 1;\n- * old wording\n+ * new wording\n')"
want_notdocsonly slash "$(printf -- 'diff --git a/h.js b/h.js\n--- a/h.js\n+++ b/h.js\n@@ -1,2 +1,2 @@\n /**\n- * one\n+ * two\n@@ -9,2 +9,2 @@\n x = 1;\n- * three\n+ * four\n')"
# A line holding code beside a comment is code, whichever comes first.
want_notdocsonly slash "$(printf -- 'diff --git a/i.js b/i.js\n--- a/i.js\n+++ b/i.js\n@@ -1,2 +1,2 @@\n x = 1;\n-/* a */ y = 2;\n+/* b */ y = 3;\n')"

# --- claude-config#2247: a line inside a Python docstring is documentation ---
# A docstring (the first statement of a module, class or function, when it is a plain string, as
# Python defines it) is read by lib/py-docstring-lines.py with Python's own parser, from both images
# of the file, and each changed line lying wholly inside one is handed to the reader as a '#'
# comment. Anything else is judged as before: an ordinary string, a string that is not the first
# statement, code on the docstring's own line, a file either image of which does not parse, and a
# diff not covering the file from its first line.
HOOK_DIR="$DIR"
want_pydocs()    { if printf '%s' "$1" | py_docstrings_as_comments | diff_docs_only hash; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: #2247 expected DOCS-ONLY: [$1]"; fi; }
want_notpydocs() { if printf '%s' "$1" | py_docstrings_as_comments | diff_docs_only hash; then fail=$((fail+1)); echo "FAIL: #2247 expected NOT-docs-only: [$1]"; else pass=$((pass+1)); fi; }
PYH='diff --git a/s.py b/s.py\n--- a/s.py\n+++ b/s.py\n'
# Newly let through: a function, class, async function or module docstring reworded, one line or
# several, with a comment after its closing quotes, or with a comment changed beside it.
want_pydocs "$(printf -- "$PYH"'@@ -1,3 +1,3 @@\n def f():\n-    """Old words."""\n+    """New words."""\n     return 1\n')"
want_pydocs "$(printf -- "$PYH"'@@ -1,5 +1,5 @@\n """Module summary.\n \n-Old detail.\n+New detail.\n """\n import os\n')"
want_pydocs "$(printf -- "$PYH"'@@ -1,4 +1,4 @@\n class A:\n     """Summary.\n-    old\n+    new\n     """\n')"
want_pydocs "$(printf -- "$PYH"'@@ -1,3 +1,3 @@\n async def g():\n-    """Old."""  # note\n+    """New."""  # note\n     return 2\n')"
want_pydocs "$(printf -- "$PYH"'@@ -1,3 +1,4 @@\n def f():\n-    """Old."""\n+    # a comment\n+    """New."""\n     return 1\n')"
want_pydocs "$(printf -- "$PYH"'@@ -1,3 +1,3 @@\n def f():\n-    r"""Raw \\d old."""\n+    r"""Raw \\d new."""\n     return 1\n')"
# Still refused: a docstring and a code line changed together.
want_notpydocs "$(printf -- "$PYH"'@@ -1,3 +1,3 @@\n def f():\n-    """Old words."""\n-    return 1\n+    """New words."""\n+    return 2\n')"
# Still refused: an ordinary string literal, and a string statement that is not the first.
want_notpydocs "$(printf -- "$PYH"'@@ -1,1 +1,1 @@\n-x = """old"""\n+x = """new"""\n')"
want_notpydocs "$(printf -- "$PYH"'@@ -1,3 +1,3 @@\n def f():\n     y = 1\n-    """old"""\n+    """new"""\n')"
# Still refused: a bytes string and an f-string are not docstrings.
want_notpydocs "$(printf -- "$PYH"'@@ -1,2 +1,2 @@\n def f():\n-    b"""old"""\n+    b"""new"""\n')"
want_notpydocs "$(printf -- "$PYH"'@@ -1,2 +1,2 @@\n def f():\n-    f"""old"""\n+    f"""new"""\n')"
# Still refused: code on the docstring's own line, before it or after it.
want_notpydocs "$(printf -- "$PYH"'@@ -1,2 +1,2 @@\n def f():\n-    """Doc."""; x = 1\n+    """Doc."""; x = 2\n')"
want_notpydocs "$(printf -- "$PYH"'@@ -1,1 +1,1 @@\n-def f(): """Old."""\n+def f(): """New."""\n')"
# Still refused: a file that does not parse, in the new image or the old one.
want_notpydocs "$(printf -- "$PYH"'@@ -1,2 +1,2 @@\n def f(:\n-    """Old."""\n+    """New."""\n')"
want_notpydocs "$(printf -- "$PYH"'@@ -1,2 +1,2 @@\n-def f(:\n+def f():\n     """Doc."""\n')"
# Still refused: code moved into a docstring, or out of one, is code in the image it is code in.
want_notpydocs "$(printf -- "$PYH"'@@ -1,3 +1,3 @@\n def f():\n-    """Doc."""\n-    return 1\n+    """Doc.\n+    return 1"""\n')"
want_notpydocs "$(printf -- "$PYH"'@@ -1,3 +1,3 @@\n def f():\n-    """Doc.\n-    return 1"""\n+    """Doc."""\n+    return 1\n')"
# Still refused: a diff not read from the file's first line, or in two hunks, places no line.
want_notpydocs "$(printf -- "$PYH"'@@ -4,3 +4,3 @@\n def f():\n-    """Old words."""\n+    """New words."""\n     return 1\n')"
want_notpydocs "$(printf -- "$PYH"'@@ -1,3 +1,3 @@\n def f():\n-    """Old words."""\n+    """New words."""\n     return 1\n@@ -9,2 +9,2 @@\n def g():\n-    """Old."""\n+    """New."""\n')"
# Still refused: a hunk header that cannot be read.
want_notpydocs "$(printf -- "$PYH"'@@\n def f():\n-    """Old words."""\n+    """New words."""\n     return 1\n')"
# Still refused: a file whose own code reads __doc__ (a usage message or an argparse description
# cut from its docstring, as regal-journey-edits/jdiff.py does) runs on its docstrings, so none
# of them is documentation there.
want_notpydocs "$(printf -- "$PYH"'@@ -1,5 +1,5 @@\n """Tool.\n \n-Usage: old\n+Usage: new\n """\n USAGE = __doc__.split("\\n\\n")[1]\n')"
want_notpydocs "$(printf -- "$PYH"'@@ -1,3 +1,3 @@\n def f():\n-    """Old."""\n+    """New."""\n print(f.__doc__)\n')"
# Still refused: no change at all, as before.
want_notpydocs ""
# When the helper cannot be trusted, the diff goes on exactly as git gave it: a docstring change is
# judged as code again, and a plain '#' comment change still passes as it did before #2247.
PYDOC_OK="$(printf -- "$PYH"'@@ -1,3 +1,3 @@\n def f():\n-    """Old words."""\n+    """New words."""\n     return 1\n')"
PYCOMMENT="$(printf -- "$PYH"'@@ -1,3 +1,3 @@\n def f():\n-    # old words\n+    # new words\n     return 1\n')"
PYFAKE="$(mktemp -d)"
mkdir -p "$PYFAKE/missing/lib" "$PYFAKE/short/lib" "$PYFAKE/dies/lib"
printf '%s\n' 'import sys' 'sys.stdout.write("+# x\n")' > "$PYFAKE/short/lib/py-docstring-lines.py"
printf '%s\n' 'import sys' 'sys.stdout.write("+# x\n")' 'sys.exit(3)' > "$PYFAKE/dies/lib/py-docstring-lines.py"
for PYCASE in missing short dies; do
  HOOK_DIR="$PYFAKE/$PYCASE"
  want_notpydocs "$PYDOC_OK"
  want_pydocs "$PYCOMMENT"
done
HOOK_DIR="$DIR"
# The function runs as a process of its own, so a stand in mktemp reaches it as a command first on
# its PATH (MKTEMP_STANDIN, read by the py_docstrings_as_comments wrapper at the top).
mkdir -p "$PYFAKE/mktemp-fails" "$PYFAKE/mktemp-unwritable"
printf '%s\n' '#!/bin/sh' 'exit 1' > "$PYFAKE/mktemp-fails/mktemp"
printf '%s\n' '#!/bin/sh' "echo '$PYFAKE/no-such-dir/x'" > "$PYFAKE/mktemp-unwritable/mktemp"
chmod +x "$PYFAKE/mktemp-fails/mktemp" "$PYFAKE/mktemp-unwritable/mktemp"
# No scratch file can be made: the diff passes through untouched, judged as before.
MKTEMP_STANDIN="$PYFAKE/mktemp-fails"
want_notpydocs "$PYDOC_OK"
want_pydocs "$PYCOMMENT"
# A scratch file is made but the diff cannot be written to it: nothing goes on, which is never
# documentation, so even a comment change is refused rather than judged on part of its diff.
MKTEMP_STANDIN="$PYFAKE/mktemp-unwritable"
want_notpydocs "$PYCOMMENT"
MKTEMP_STANDIN=""
rm -rf "$PYFAKE"

# want_stderr finds text on the first line of a message bigger than a pipe holds (claude-config#3935).
# A reader that leaves at its first match while a writer is still sending fails the pair under
# pipefail, whatever was matched, so the helper has to hand the text over with no writer to cut off.
# The helper's own FAIL line would print the whole message, so a short one is printed in its place.
ERR="$(awk 'BEGIN { print "first-line-3935 is on the first line"; for (i = 0; i < 20000; i++) print "a filler line, fifty characters long, to fill it." }')"
fail_before=$fail
want_stderr "first-line-3935" "#3935 text on the first line of a long message" > /dev/null 2>&1
[ "$fail" = "$fail_before" ] || echo "FAIL: #3935 want_stderr did not find text that is on the first line of a ${#ERR} character message, although it is there"
# And it still fails on text that is not there: the failure it counts is taken back and one pass
# counted in its place, so the helper is seen to tell the two apart.
fail_before=$fail
want_stderr "nowhere-3935" "#3935 text that is not in the message" > /dev/null 2>&1
if [ "$fail" = "$((fail_before + 1))" ]; then fail=$fail_before; pass=$((pass + 1))
else fail=$((fail_before + 1)); pass=$((pass - 1)); echo "FAIL: #3935 want_stderr found text that is nowhere in a ${#ERR} character message"; fi
ERR=""


# A pair of braces makes the word push in a command whose text holds none (claude-config#5178).
# bash and zsh run the braced command as the plain one beside it, and both must block.
W="$(mk_repo)"; seed_source_only "$W"
run_hook "$W" "git -cx.y=push push"
want_code 2 "#5178 control: the plain push a pair of braces makes must BLOCK"
W="$(mk_repo)"; seed_source_only "$W"
run_hook "$W" "git {-cx.y=pu,pu}sh"
want_code 2 "#5178 a push whose subcommand a pair of braces makes must BLOCK as the plain one does"
W="$(mk_repo)"; seed_source_only "$W"
run_hook "$W" "ls src/{a,b}"
want_code 0 "#5178 control: a command whose braces make no push stays out of the way"

# --- The repo comes from the COMMAND when the session sits elsewhere ------
# The payload's cwd is the SESSION's directory, not the project's. A session
# rooted somewhere else reaches a project as `cd <repo> && git push` or
# `git -C <repo> push`, and resolving the cwd alone made the gate see no work
# tree and wave those pushes through untested, silently.
NOTREPO="$(mktemp -d)"
W="$(mk_repo)"; seed_source_only "$W"
run_hook "$NOTREPO" "cd $W && git push"
want_code 2 "cd-then-push from a non-repo cwd must BLOCK"

W="$(mk_repo)"; seed_source_only "$W"
run_hook "$NOTREPO" "git -C $W push"
want_code 2 "git -C push from a non-repo cwd must BLOCK"

# ...and a genuinely unrelated directory still gates nothing.
run_hook "$NOTREPO" "git push"
want_code 0 "a push with no resolvable repo stays out of the way"

# --- #735: fail-open paths must SAY SO instead of vanishing ---------------
# exit 0 discards stderr entirely, so a notice there would be invisible. #735 said it with exit 1,
# the non blocking error; #1912 moved it to exit 0 with a systemMessage, which is shown and which
# "onFailure": "block" does not count as a failure.

# Unparseable payload.
ERRF="$(mktemp)"
OUT="$(printf 'this is not json' | env PATH="$PATH_STUB" bash "$HOOK" 2>"$ERRF")"
CODE=$?; ERR="$(cat "$ERRF")"; rm -f "$ERRF"
want_allowed_notice "unparseable payload"
want_stderr "payload" "unparseable payload"

# Judge binary missing.
W="$(mk_repo)"; seed_source_and_test "$W"
run_hook "$W" "git push" "$PATH_NOCLAUDE"
want_allowed_notice "judge CLI missing"
want_stderr "judge" "judge CLI missing"

# Judge returns nothing (unreachable or timed out).
W="$(mk_repo)"; seed_source_and_test "$W"
STUB_CLAUDE_OUT="" run_hook "$W" "git push"
want_allowed_notice "judge returned nothing"
want_stderr "judge" "judge returned nothing"

# Judge returns an is_error envelope.
W="$(mk_repo)"; seed_source_and_test "$W"
STUB_CLAUDE_OUT='{"is_error":true,"result":"boom"}' run_hook "$W" "git push"
want_allowed_notice "judge is_error envelope"
want_stderr "judge" "judge is_error envelope"

# Judge returns prose instead of the JSON verdict.
W="$(mk_repo)"; seed_source_and_test "$W"
STUB_CLAUDE_OUT='{"result":"sure thing, looks good to me"}' run_hook "$W" "git push"
want_allowed_notice "judge verdict unparseable"
want_stderr "judge" "judge verdict unparseable"

# A listing of the push that git FAILED is not an empty push (claude-config#2349). lib/push-changes.sh
# answered it as one, and the gate let the canary's untested change through silently, as "empty". It
# now says it could not read what the push carries. git is a stand in failing only that listing.
. "$DIR/lib/test_failing_git_listing.sh" || { fail=$((fail+1)); echo "FAIL: #2349 lib/test_failing_git_listing.sh is missing"; }
GF_DIR="$TMPROOT/gitfail"
failing_git_listing "$GF_DIR" committed || { fail=$((fail+1)); echo "FAIL: #2349 the failing git listing stand in could not be written"; }
W="$(mk_repo)"; seed_source_only "$W"
run_hook "$W" "git push" "$GF_DIR:$PATH_STUB"
want_allowed_notice "#2349 a failed listing of the push says the gate could not list it" "TEST GATE DID NOT RUN.*could not list the files this push carries"

# The same for each DIFF the gate reads (#2349 review): the files were listed, git failed showing
# their changes, and each reader took that as a diff with nothing in it. The stand in fails only the
# one diff each case names, so the case shows which reader it was.
# The docs only check: a diff it could not read is still not docs only, so the zero test floor still
# refuses (fail closed, #733), but the refusal now says why the comment only exemption was not given.
GF_DOCS="$TMPROOT/gitfail-docs"
failing_git_listing "$GF_DOCS" diff '*" diff -U"*' || { fail=$((fail+1)); echo "FAIL: #2349 the failing git diff stand in could not be written"; }
W="$(mk_repo)"
( cd "$W" && mkdir -p lib && printf '// a note on add\n' > lib/calc.js && git add lib/calc.js && git commit -qm note ) >/dev/null 2>&1
run_hook "$W" "git push" "$GF_DOCS:$PATH_STUB"
want_code 2 "#2349 a docs only check whose diff git failed still refuses an untested push"
want_stderr "could not check whether .*only comments" "#2349 the refusal says the docs only check could not read the diff"
want_stderr "git failed reading the diff of the commits since .* for lib/calc.js" "#2349 the refusal names the diff git failed and the file"
# The diff of the tests, and the diff of everything else: either one missing showed the judge a push
# with half of it gone, and a judge passing that half let the push through silently.
GF_TESTS="$TMPROOT/gitfail-tests"; GF_CODE="$TMPROOT/gitfail-code"
failing_git_listing "$GF_TESTS" diff '*" -- tests/calc.test.js "*' || { fail=$((fail+1)); echo "FAIL: #2349 the failing git diff stand in could not be written"; }
failing_git_listing "$GF_CODE" diff '*" -- . "*' || { fail=$((fail+1)); echo "FAIL: #2349 the failing git diff stand in could not be written"; }
for gf in tests:"$GF_TESTS" code:"$GF_CODE"; do
  W="$(mk_repo)"; seed_source_and_test "$W"
  GF_LOG="$TMPROOT/gitfail-log-${gf%%:*}"; rm -rf "$GF_LOG"; mkdir -p "$GF_LOG"
  STUB_CLAUDE_LOG="$GF_LOG" STUB_CLAUDE_OUT='{"result":"{\"verdict\":\"pass\",\"changes\":[],\"missing\":[]}"}' \
    run_hook "$W" "git push" "${gf#*:}:$PATH_STUB"
  want_allowed_notice "#2349 a failed diff of the ${gf%%:*} says the gate could not read it" "TEST GATE DID NOT RUN.*could not read the diff of the ${gf%%:*}"
  if [ ! -e "$GF_LOG/call.1" ]; then pass=$((pass+1))
  else fail=$((fail+1)); echo "FAIL: #2349 a push whose ${gf%%:*} diff git failed was sent to the judge"; fi
done

# --- the gate's real verdicts must be unaffected by the above -------------
W="$(mk_repo)"; seed_source_and_test "$W"
STUB_CLAUDE_OUT='{"result":"{\"verdict\":\"pass\",\"changes\":[],\"missing\":[]}"}' \
  run_hook "$W" "git push"
want_code 0 "judge PASS allows"
want_silent "judge PASS allows"

W="$(mk_repo)"; seed_source_and_test "$W"
STUB_CLAUDE_OUT='{"result":"{\"verdict\":\"block\",\"changes\":[],\"missing\":[\"the add() fix\"]}"}' \
  run_hook "$W" "git push"
want_code 2 "judge BLOCK blocks"

# --- claude-config#930, end to end: the push that was refused --------------
# A push changing only a suite file inside an Xcode test target folder changes no source, so the
# gate has nothing to judge and stays silent. Before #930 it was refused at the zero test floor.
W="$(mk_repo)"
( cd "$W" && mkdir -p mac/OvertureTests \
    && printf 'func testDivergence() { XCTAssertTrue(true) }\n' > mac/OvertureTests/EngineDivergenceGate.swift \
    && git add mac/OvertureTests/EngineDivergenceGate.swift && git commit -qm "two more cases" ) >/dev/null 2>&1
run_hook "$W" "git push"
want_code 0 "#930 a push changing only a file in an Xcode test target folder is allowed"
want_silent "#930 a push changing only a file in an Xcode test target folder is allowed"

# --- legitimate silent allows must STAY silent ----------------------------
# These are correct passes, not fail-opens. Making them talk would train
# everyone to ignore the signal.
W="$(mk_repo)"; seed_source_only "$W"
run_hook "$W" "git status"
want_code 0 "not a push"
want_silent "not a push"

W="$(mk_repo)"; seed_source_only "$W"
run_hook "$W" "SKIP_TEST_CHECK=1 git push"
want_code 0 "SKIP_TEST_CHECK override"
want_silent "SKIP_TEST_CHECK override"

W="$(mk_repo)"
( cd "$W" && printf 'nothing but words\n' > notes.md && git add notes.md && git commit -qm docs ) >/dev/null 2>&1
run_hook "$W" "git push"
want_code 0 "no source touched"
want_silent "no source touched"

W="$(mk_repo)"
( cd "$W" && mkdir -p lib && printf 'const x = 1;\n' > lib/a.js && git add lib/a.js && git commit -qm base && git push -q ) >/dev/null 2>&1
( cd "$W" && printf 'const x = 1;\n// explain the thing\n' > lib/a.js && git add lib/a.js && git commit -qm comment ) >/dev/null 2>&1
STUB_CLAUDE_OUT='{"result":"{\"verdict\":\"pass\",\"changes\":[],\"missing\":[]}"}' run_hook "$W" "git push"
want_code 0 "comment-only change"
want_silent "comment-only change"

# --- #733 regression probes, end to end this time -------------------------
# Leading-operator code: every changed line starts with '*', but 2 -> 3 is a
# real behavior change and must block.
W="$(mk_repo)"
( cd "$W" && mkdir -p lib && printf 'const a = b\n  * 2;\n' > lib/m.js && git add lib/m.js && git commit -qm base && git push -q ) >/dev/null 2>&1
( cd "$W" && printf 'const a = b\n  * 3;\n' > lib/m.js && git add lib/m.js && git commit -qm bump ) >/dev/null 2>&1
run_hook "$W" "git push"
want_code 2 "leading-operator change must BLOCK"

# claude-config#1238: rewording a line inside a block comment that already exists
# is documentation, judged from the file the line sits in. Before this it blocked,
# because the diff shows no '/*' opener, and the comment fix on Bidspoke #2228
# needed a one time override.
# The opener sits more than git's three lines of default context above the changed
# line, so only a diff read with the whole file around it can see it.
DOC_BEFORE='/**\n * Adds two numbers.\n *\n * Both may be negative.\n * Neither may be NaN.\n *\n * Returns their sum.\n */\nfunction add(a, b) {\n  return a + b;\n}\n'
DOC_AFTER='/**\n * Adds two numbers.\n *\n * Both may be negative.\n * Neither may be NaN.\n *\n * Returns the sum of both.\n */\nfunction add(a, b) {\n  return a + b;\n}\n'
W="$(mk_repo)"
( cd "$W" && mkdir -p lib && printf "$DOC_BEFORE" > lib/doc.js && git add lib/doc.js && git commit -qm base && git push -q ) >/dev/null 2>&1
( cd "$W" && printf "$DOC_AFTER" > lib/doc.js && git add lib/doc.js && git commit -qm reword ) >/dev/null 2>&1
STUB_CLAUDE_OUT='{"result":"{\"verdict\":\"pass\",\"changes\":[],\"missing\":[]}"}' run_hook "$W" "git push"
want_code 0 "#1238 rewording inside an existing block comment is allowed"
# The same edit made by the commit in the command, which reads a different diff.
W="$(mk_repo)"
( cd "$W" && mkdir -p lib && printf "$DOC_BEFORE" > lib/doc.js && git add lib/doc.js && git commit -qm base && git push -q ) >/dev/null 2>&1
( cd "$W" && printf "$DOC_AFTER" > lib/doc.js ) >/dev/null 2>&1
STUB_CLAUDE_OUT='{"result":"{\"verdict\":\"pass\",\"changes\":[],\"missing\":[]}"}' run_hook "$W" "git add lib/doc.js && git commit -m reword && git push"
want_code 0 "#1238 the same rewording made by the command's own commit is allowed"
# And a leading-operator change BELOW a closed block comment still blocks: the
# comment above it is closed, so the '*' line is code.
W="$(mk_repo)"
( cd "$W" && mkdir -p lib && printf '/* the factor */\nconst a = b\n  * 2;\n' > lib/n.js && git add lib/n.js && git commit -qm base && git push -q ) >/dev/null 2>&1
( cd "$W" && printf '/* the factor */\nconst a = b\n  * 3;\n' > lib/n.js && git add lib/n.js && git commit -qm bump ) >/dev/null 2>&1
run_hook "$W" "git push"
want_code 2 "#1238 a leading-operator change below a closed block comment still BLOCKS"

# claude-config#2247: rewording a line inside a Python docstring is documentation. On 2026-11-04 a
# two line docstring fix in lib/ai-review-run.py needed a one time override. The docstring's opening
# quotes sit more than git's three lines of default context above the changed line, so only a diff
# read with the whole file around it can place the line inside it.
PYDOC_BEFORE='"""Adds numbers.\n\nBoth may be negative.\nNeither may be NaN.\n\nReturns their sum.\n"""\n\n\ndef add(a, b):\n    """Add two numbers.\n\n    Both may be negative.\n    Neither may be NaN.\n\n    Returns their sum.\n    """\n    return a + b\n'
PYDOC_AFTER='"""Adds numbers.\n\nBoth may be negative.\nNeither may be NaN.\n\nReturns the sum of both.\n"""\n\n\ndef add(a, b):\n    """Add two numbers.\n\n    Both may be negative.\n    Neither may be NaN.\n\n    Returns the sum of both.\n    """\n    return a + b\n'
W="$(mk_repo)"
( cd "$W" && mkdir -p lib && printf "$PYDOC_BEFORE" > lib/doc.py && git add lib/doc.py && git commit -qm base && git push -q ) >/dev/null 2>&1
( cd "$W" && printf "$PYDOC_AFTER" > lib/doc.py && git add lib/doc.py && git commit -qm reword ) >/dev/null 2>&1
STUB_CLAUDE_OUT='{"result":"{\"verdict\":\"pass\",\"changes\":[],\"missing\":[]}"}' run_hook "$W" "git push"
want_code 0 "#2247 rewording inside a module and a function docstring is allowed"
# The same edit made by the commit in the command, which reads a different diff.
W="$(mk_repo)"
( cd "$W" && mkdir -p lib && printf "$PYDOC_BEFORE" > lib/doc.py && git add lib/doc.py && git commit -qm base && git push -q ) >/dev/null 2>&1
( cd "$W" && printf "$PYDOC_AFTER" > lib/doc.py ) >/dev/null 2>&1
STUB_CLAUDE_OUT='{"result":"{\"verdict\":\"pass\",\"changes\":[],\"missing\":[]}"}' run_hook "$W" "git add lib/doc.py && git commit -m reword && git push"
want_code 0 "#2247 the same docstring rewording made by the command's own commit is allowed"
# The docstring reworded and the code beside it changed still blocks.
W="$(mk_repo)"
( cd "$W" && mkdir -p lib && printf "$PYDOC_BEFORE" > lib/doc.py && git add lib/doc.py && git commit -qm base && git push -q ) >/dev/null 2>&1
PYDOC_BOTH='"""Adds numbers.\n\nBoth may be negative.\nNeither may be NaN.\n\nReturns the sum of both.\n"""\n\n\ndef add(a, b):\n    """Add two numbers.\n\n    Both may be negative.\n    Neither may be NaN.\n\n    Returns the sum of both.\n    """\n    return a - b\n'
( cd "$W" && printf "$PYDOC_BOTH" > lib/doc.py && git add lib/doc.py && git commit -qm both ) >/dev/null 2>&1
run_hook "$W" "git push"
want_code 2 "#2247 a docstring and a code line changed together still BLOCKS"
# An ordinary triple quoted string is a value, not a docstring, and still blocks.
W="$(mk_repo)"
( cd "$W" && mkdir -p lib && printf 'def f():\n    x = 1\n    return """old\n    words"""\n' > lib/s.py && git add lib/s.py && git commit -qm base && git push -q ) >/dev/null 2>&1
( cd "$W" && printf 'def f():\n    x = 1\n    return """new\n    words"""\n' > lib/s.py && git add lib/s.py && git commit -qm bump ) >/dev/null 2>&1
run_hook "$W" "git push"
want_code 2 "#2247 changing an ordinary triple quoted string still BLOCKS"
# A file Python cannot parse is judged as before, so a docstring edit in it still blocks.
W="$(mk_repo)"
( cd "$W" && mkdir -p lib && printf 'def f(:\n    """Old."""\n' > lib/e.py && git add lib/e.py && git commit -qm base && git push -q ) >/dev/null 2>&1
( cd "$W" && printf 'def f(:\n    """New."""\n' > lib/e.py && git add lib/e.py && git commit -qm bump ) >/dev/null 2>&1
run_hook "$W" "git push"
want_code 2 "#2247 a docstring edit in a file that does not parse still BLOCKS"
# The same triple quoted lines in a Ruby file are judged as before: code.
W="$(mk_repo)"
( cd "$W" && mkdir -p lib && printf 'def f\n  """Old."""\nend\n' > lib/r.rb && git add lib/r.rb && git commit -qm base && git push -q ) >/dev/null 2>&1
( cd "$W" && printf 'def f\n  """New."""\nend\n' > lib/r.rb && git add lib/r.rb && git commit -qm bump ) >/dev/null 2>&1
run_hook "$W" "git push"
want_code 2 "#2247 the same lines in a file that is not Python still BLOCK"

# Mode-only change: the diff has no content lines, which is not the same as
# having no change to see. Must block.
W="$(mk_repo)"
( cd "$W" && mkdir -p lib && printf 'const x = 1;\n' > lib/p.js && git add lib/p.js && git commit -qm base && git push -q ) >/dev/null 2>&1
( cd "$W" && chmod +x lib/p.js && git add lib/p.js && git commit -qm chmod ) >/dev/null 2>&1
run_hook "$W" "git push"
want_code 2 "mode-only change must BLOCK"

# --- the add && commit && push chain is a different code path -------------
W="$(mk_repo)"
( cd "$W" && mkdir -p lib && printf 'const y = 2;\n' > lib/chain.js ) >/dev/null 2>&1
run_hook "$W" "git add . && git commit -m 'x' && git push"
want_code 2 "chain: source with no test must BLOCK"

W="$(mk_repo)"
( cd "$W" && mkdir -p lib tests && printf 'const y = 2;\n' > lib/chain.js \
    && printf 'test("y", () => {});\n' > tests/chain.test.js ) >/dev/null 2>&1
STUB_CLAUDE_OUT='{"result":"{\"verdict\":\"pass\",\"changes\":[],\"missing\":[]}"}' \
  run_hook "$W" "git add . && git commit -m 'x' && git push"
want_code 0 "chain: source with a test reaches the judge and passes"

# --- #736: a base that resolves to HEAD itself means the gate is blind ------
# With no upstream, the base falls back through origin/HEAD, origin/main,
# origin/master, main, master. On an unpushed branch that lands on the CURRENT
# branch, so merge-base is HEAD, the diff is empty, and the hook finds nothing
# to gate. That is the trap that fake-greened the #733 scratch scripts.

# A repo with real commits and NO upstream at all.
mk_repo_no_upstream() {
  local root
  root="$(mktemp -d "$TMPROOT/noup.XXXXXX")"
  git init -q "$root/work"
  (
    cd "$root/work" || exit 1
    git config user.email t@example.com
    git config user.name tester
    git config commit.gpgsign false
    echo init > README.md
    git add README.md
    git commit -qm init
  ) >/dev/null 2>&1
  printf '%s' "$root/work"
}

W="$(mk_repo_no_upstream)"; seed_source_only "$W"
run_hook "$W" "git push"
want_allowed_notice "no upstream: gate is blind and must say so"
want_stderr "upstream" "no upstream: gate is blind and must say so"

# Nothing new to push, WITH an upstream, is a legitimate empty diff. The gate
# saw everything and there was nothing to gate, so it must stay silent.
W="$(mk_repo)"
run_hook "$W" "git push"
want_code 0 "up to date with upstream: nothing to gate"
want_silent "up to date with upstream: nothing to gate"

# No upstream, but the chain stages the work, so the gate CAN see the pending
# files without needing a base. It must judge them, not cry blindness.
W="$(mk_repo_no_upstream)"
( cd "$W" && mkdir -p lib && printf 'const z = 9;\n' > lib/n.js ) >/dev/null 2>&1
run_hook "$W" "git add . && git commit -m 'x' && git push"
want_code 2 "no upstream but chain staged the work: still BLOCKS on a missing test"

require_tests_suite_result
