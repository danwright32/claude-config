#!/usr/bin/env bash
export GIT_ALLOW_PROTOCOL=file
set -uo pipefail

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

FNS_DIR="$(mktemp -d)"
FNS="$FNS_DIR/hook-functions.sh"
{
  sed -n '/^docs_style_for() {/,/^}/p; /^diff_docs_only() {/,/^}/p; /^py_docstrings_as_comments() {/,/^}/p' "$HOOK"
  printf '%s\n' '"$@"'
} > "$FNS"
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

want_docsonly slash "$(printf 'diff --git a/lib/foo.js b/lib/foo.js\n--- a/lib/foo.js\n+++ b/lib/foo.js\n@@ -1,2 +1,3 @@\n const x = 1;\n+// explain the thing\n const y = 2;\n')"
want_docsonly slash "$(printf -- '--- a/lib/foo.js\n+++ b/lib/foo.js\n@@\n+/**\n+ * Does the thing.\n+ */\n')"
want_docsonly slash "$(printf -- '--- a/foo.js\n+++ b/foo.js\n@@\n+\n+    \n')"
want_docsonly slash "$(printf -- '--- a/foo.js\n+++ b/foo.js\n@@\n-  // old note\n')"
want_docsonly slash "$(printf -- '--- a/foo.js\n+++ b/foo.js\n@@\n+ */\n')"
want_notdocsonly slash ""
want_docsonly    hash "$(printf -- '--- a/s.py\n+++ b/s.py\n@@\n+# a python comment\n')"

want_notdocsonly slash "$(printf -- '--- a/lib/foo.js\n+++ b/lib/foo.js\n@@\n+const z = 3;\n')"
want_notdocsonly slash "$(printf -- '--- a/lib/foo.js\n+++ b/lib/foo.js\n@@\n+  #count = 0;\n')"
want_notdocsonly slash "$(printf -- '--- a/x.c\n+++ b/x.c\n@@\n+  *ptr = value;\n')"
want_notdocsonly slash "$(printf -- '--- a/foo.js\n+++ b/foo.js\n@@\n+// good\n+const q = 4;\n')"
want_notdocsonly slash "$(printf -- '--- a/foo.js\n+++ b/foo.js\n@@\n+const a = 1; // note\n')"
want_notdocsonly hash "$(printf -- '--- a/s.py\n+++ b/s.py\n@@\n+x = 1\n')"
want_notdocsonly hash "$(printf -- '--- a/s.py\n+++ b/s.py\n@@\n+y = a // b\n')"

want_style foo.py hash
want_style foo.rb hash
want_style path/to/foo.ex hash
want_style foo.exs hash
want_style foo.js slash
want_style foo.ts slash
want_style foo.go slash
want_style foo.c slash

want_notdocsonly slash "$(printf -- '--- a/calc.js\n+++ b/calc.js\n@@\n-  * 2;\n+  * 3;\n')"
want_notdocsonly slash "$(printf -- '--- a/calc.js\n+++ b/calc.js\n@@\n+  * factor;\n')"
want_notdocsonly slash "$(printf -- '--- a/foo.js\n+++ b/foo.js\n@@\n- * old wording\n+ * new wording\n')"

want_docsonly slash "$(printf -- 'diff --git a/f.js b/f.js\n--- a/f.js\n+++ b/f.js\n@@ -1,6 +1,6 @@\n /**\n  * keep\n- * old wording\n+ * new wording\n  */\n const a = 1;\n')"
want_docsonly slash "$(printf -- 'diff --git a/f.js b/f.js\n--- a/f.js\n+++ b/f.js\n@@ -1,4 +1,3 @@\n /*\n- * a line taken out\n  * kept\n  */\n')"
want_notdocsonly slash "$(printf -- 'diff --git a/m.js b/m.js\n--- a/m.js\n+++ b/m.js\n@@ -1,3 +1,3 @@\n /* a note */\n const a = b\n-  * 2;\n+  * 3;\n')"
want_notdocsonly slash "$(printf -- 'diff --git a/s.js b/s.js\n--- a/s.js\n+++ b/s.js\n@@ -1,2 +1,2 @@\n const s = "/*";\n-  * 2;\n+  * 3;\n')"
want_notdocsonly slash "$(printf -- 'diff --git a/g.js b/g.js\n--- a/g.js\n+++ b/g.js\n@@ -4,2 +4,2 @@\n x = 1;\n- * old wording\n+ * new wording\n')"
want_notdocsonly slash "$(printf -- 'diff --git a/h.js b/h.js\n--- a/h.js\n+++ b/h.js\n@@ -1,2 +1,2 @@\n /**\n- * one\n+ * two\n@@ -9,2 +9,2 @@\n x = 1;\n- * three\n+ * four\n')"
want_notdocsonly slash "$(printf -- 'diff --git a/i.js b/i.js\n--- a/i.js\n+++ b/i.js\n@@ -1,2 +1,2 @@\n x = 1;\n-/* a */ y = 2;\n+/* b */ y = 3;\n')"

HOOK_DIR="$DIR"
want_pydocs()    { if printf '%s' "$1" | py_docstrings_as_comments | diff_docs_only hash; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: #2247 expected DOCS-ONLY: [$1]"; fi; }
want_notpydocs() { if printf '%s' "$1" | py_docstrings_as_comments | diff_docs_only hash; then fail=$((fail+1)); echo "FAIL: #2247 expected NOT-docs-only: [$1]"; else pass=$((pass+1)); fi; }
PYH='diff --git a/s.py b/s.py\n--- a/s.py\n+++ b/s.py\n'
want_pydocs "$(printf -- "$PYH"'@@ -1,3 +1,3 @@\n def f():\n-    """Old words."""\n+    """New words."""\n     return 1\n')"
want_pydocs "$(printf -- "$PYH"'@@ -1,5 +1,5 @@\n """Module summary.\n \n-Old detail.\n+New detail.\n """\n import os\n')"
want_pydocs "$(printf -- "$PYH"'@@ -1,4 +1,4 @@\n class A:\n     """Summary.\n-    old\n+    new\n     """\n')"
want_pydocs "$(printf -- "$PYH"'@@ -1,3 +1,3 @@\n async def g():\n-    """Old."""  # note\n+    """New."""  # note\n     return 2\n')"
want_pydocs "$(printf -- "$PYH"'@@ -1,3 +1,4 @@\n def f():\n-    """Old."""\n+    # a comment\n+    """New."""\n     return 1\n')"
want_pydocs "$(printf -- "$PYH"'@@ -1,3 +1,3 @@\n def f():\n-    r"""Raw \\d old."""\n+    r"""Raw \\d new."""\n     return 1\n')"
want_notpydocs "$(printf -- "$PYH"'@@ -1,3 +1,3 @@\n def f():\n-    """Old words."""\n-    return 1\n+    """New words."""\n+    return 2\n')"
want_notpydocs "$(printf -- "$PYH"'@@ -1,1 +1,1 @@\n-x = """old"""\n+x = """new"""\n')"
want_notpydocs "$(printf -- "$PYH"'@@ -1,3 +1,3 @@\n def f():\n     y = 1\n-    """old"""\n+    """new"""\n')"
want_notpydocs "$(printf -- "$PYH"'@@ -1,2 +1,2 @@\n def f():\n-    b"""old"""\n+    b"""new"""\n')"
want_notpydocs "$(printf -- "$PYH"'@@ -1,2 +1,2 @@\n def f():\n-    f"""old"""\n+    f"""new"""\n')"
want_notpydocs "$(printf -- "$PYH"'@@ -1,2 +1,2 @@\n def f():\n-    """Doc."""; x = 1\n+    """Doc."""; x = 2\n')"
want_notpydocs "$(printf -- "$PYH"'@@ -1,1 +1,1 @@\n-def f(): """Old."""\n+def f(): """New."""\n')"
want_notpydocs "$(printf -- "$PYH"'@@ -1,2 +1,2 @@\n def f(:\n-    """Old."""\n+    """New."""\n')"
want_notpydocs "$(printf -- "$PYH"'@@ -1,2 +1,2 @@\n-def f(:\n+def f():\n     """Doc."""\n')"
want_notpydocs "$(printf -- "$PYH"'@@ -1,3 +1,3 @@\n def f():\n-    """Doc."""\n-    return 1\n+    """Doc.\n+    return 1"""\n')"
want_notpydocs "$(printf -- "$PYH"'@@ -1,3 +1,3 @@\n def f():\n-    """Doc.\n-    return 1"""\n+    """Doc."""\n+    return 1\n')"
want_notpydocs "$(printf -- "$PYH"'@@ -4,3 +4,3 @@\n def f():\n-    """Old words."""\n+    """New words."""\n     return 1\n')"
want_notpydocs "$(printf -- "$PYH"'@@ -1,3 +1,3 @@\n def f():\n-    """Old words."""\n+    """New words."""\n     return 1\n@@ -9,2 +9,2 @@\n def g():\n-    """Old."""\n+    """New."""\n')"
want_notpydocs "$(printf -- "$PYH"'@@\n def f():\n-    """Old words."""\n+    """New words."""\n     return 1\n')"
want_notpydocs "$(printf -- "$PYH"'@@ -1,5 +1,5 @@\n """Tool.\n \n-Usage: old\n+Usage: new\n """\n USAGE = __doc__.split("\\n\\n")[1]\n')"
want_notpydocs "$(printf -- "$PYH"'@@ -1,3 +1,3 @@\n def f():\n-    """Old."""\n+    """New."""\n print(f.__doc__)\n')"
want_notpydocs ""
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
mkdir -p "$PYFAKE/mktemp-fails" "$PYFAKE/mktemp-unwritable"
printf '%s\n' '#!/bin/sh' 'exit 1' > "$PYFAKE/mktemp-fails/mktemp"
printf '%s\n' '#!/bin/sh' "echo '$PYFAKE/no-such-dir/x'" > "$PYFAKE/mktemp-unwritable/mktemp"
chmod +x "$PYFAKE/mktemp-fails/mktemp" "$PYFAKE/mktemp-unwritable/mktemp"
MKTEMP_STANDIN="$PYFAKE/mktemp-fails"
want_notpydocs "$PYDOC_OK"
want_pydocs "$PYCOMMENT"
MKTEMP_STANDIN="$PYFAKE/mktemp-unwritable"
want_notpydocs "$PYCOMMENT"
MKTEMP_STANDIN=""
rm -rf "$PYFAKE"

ERR="$(awk 'BEGIN { print "first-line-3935 is on the first line"; for (i = 0; i < 20000; i++) print "a filler line, fifty characters long, to fill it." }')"
fail_before=$fail
want_stderr "first-line-3935" "#3935 text on the first line of a long message" > /dev/null 2>&1
[ "$fail" = "$fail_before" ] || echo "FAIL: #3935 want_stderr did not find text that is on the first line of a ${#ERR} character message, although it is there"
fail_before=$fail
want_stderr "nowhere-3935" "#3935 text that is not in the message" > /dev/null 2>&1
if [ "$fail" = "$((fail_before + 1))" ]; then fail=$fail_before; pass=$((pass + 1))
else fail=$((fail_before + 1)); pass=$((pass - 1)); echo "FAIL: #3935 want_stderr found text that is nowhere in a ${#ERR} character message"; fi
ERR=""

W="$(mk_repo)"; seed_source_only "$W"
run_hook "$W" "git -cx.y=push push"
want_code 2 "#5178 control: the plain push a pair of braces makes must BLOCK"
W="$(mk_repo)"; seed_source_only "$W"
run_hook "$W" "git {-cx.y=pu,pu}sh"
want_code 2 "#5178 a push whose subcommand a pair of braces makes must BLOCK as the plain one does"
W="$(mk_repo)"; seed_source_only "$W"
run_hook "$W" "ls src/{a,b}"
want_code 0 "#5178 control: a command whose braces make no push stays out of the way"

NOTREPO="$(mktemp -d)"
W="$(mk_repo)"; seed_source_only "$W"
run_hook "$NOTREPO" "cd $W && git push"
want_code 2 "cd-then-push from a non-repo cwd must BLOCK"

W="$(mk_repo)"; seed_source_only "$W"
run_hook "$NOTREPO" "git -C $W push"
want_code 2 "git -C push from a non-repo cwd must BLOCK"

run_hook "$NOTREPO" "git push"
want_code 0 "a push with no resolvable repo stays out of the way"

ERRF="$(mktemp)"
OUT="$(printf 'this is not json' | env PATH="$PATH_STUB" bash "$HOOK" 2>"$ERRF")"
CODE=$?; ERR="$(cat "$ERRF")"; rm -f "$ERRF"
want_allowed_notice "unparseable payload"
want_stderr "payload" "unparseable payload"

W="$(mk_repo)"; seed_source_and_test "$W"
run_hook "$W" "git push" "$PATH_NOCLAUDE"
want_allowed_notice "judge CLI missing"
want_stderr "judge" "judge CLI missing"

W="$(mk_repo)"; seed_source_and_test "$W"
STUB_CLAUDE_OUT="" run_hook "$W" "git push"
want_allowed_notice "judge returned nothing"
want_stderr "judge" "judge returned nothing"

W="$(mk_repo)"; seed_source_and_test "$W"
STUB_CLAUDE_OUT='{"is_error":true,"result":"boom"}' run_hook "$W" "git push"
want_allowed_notice "judge is_error envelope"
want_stderr "judge" "judge is_error envelope"

W="$(mk_repo)"; seed_source_and_test "$W"
STUB_CLAUDE_OUT='{"result":"sure thing, looks good to me"}' run_hook "$W" "git push"
want_allowed_notice "judge verdict unparseable"
want_stderr "judge" "judge verdict unparseable"

. "$DIR/lib/test_failing_git_listing.sh" || { fail=$((fail+1)); echo "FAIL: #2349 lib/test_failing_git_listing.sh is missing"; }
GF_DIR="$TMPROOT/gitfail"
failing_git_listing "$GF_DIR" committed || { fail=$((fail+1)); echo "FAIL: #2349 the failing git listing stand in could not be written"; }
W="$(mk_repo)"; seed_source_only "$W"
run_hook "$W" "git push" "$GF_DIR:$PATH_STUB"
want_allowed_notice "#2349 a failed listing of the push says the gate could not list it" "TEST GATE DID NOT RUN.*could not list the files this push carries"

GF_DOCS="$TMPROOT/gitfail-docs"
failing_git_listing "$GF_DOCS" diff '*" diff -U"*' || { fail=$((fail+1)); echo "FAIL: #2349 the failing git diff stand in could not be written"; }
W="$(mk_repo)"
( cd "$W" && mkdir -p lib && printf '// a note on add\n' > lib/calc.js && git add lib/calc.js && git commit -qm note ) >/dev/null 2>&1
run_hook "$W" "git push" "$GF_DOCS:$PATH_STUB"
want_code 2 "#2349 a docs only check whose diff git failed still refuses an untested push"
want_stderr "could not check whether .*only comments" "#2349 the refusal says the docs only check could not read the diff"
want_stderr "git failed reading the diff of the commits since .* for lib/calc.js" "#2349 the refusal names the diff git failed and the file"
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

W="$(mk_repo)"; seed_source_and_test "$W"
STUB_CLAUDE_OUT='{"result":"{\"verdict\":\"pass\",\"changes\":[],\"missing\":[]}"}' \
  run_hook "$W" "git push"
want_code 0 "judge PASS allows"
want_silent "judge PASS allows"

W="$(mk_repo)"; seed_source_and_test "$W"
STUB_CLAUDE_OUT='{"result":"{\"verdict\":\"block\",\"changes\":[],\"missing\":[\"the add() fix\"]}"}' \
  run_hook "$W" "git push"
want_code 2 "judge BLOCK blocks"

W="$(mk_repo)"
( cd "$W" && mkdir -p mac/OvertureTests \
    && printf 'func testDivergence() { XCTAssertTrue(true) }\n' > mac/OvertureTests/EngineDivergenceGate.swift \
    && git add mac/OvertureTests/EngineDivergenceGate.swift && git commit -qm "two more cases" ) >/dev/null 2>&1
run_hook "$W" "git push"
want_code 0 "#930 a push changing only a file in an Xcode test target folder is allowed"
want_silent "#930 a push changing only a file in an Xcode test target folder is allowed"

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

W="$(mk_repo)"
( cd "$W" && mkdir -p lib && printf 'const a = b\n  * 2;\n' > lib/m.js && git add lib/m.js && git commit -qm base && git push -q ) >/dev/null 2>&1
( cd "$W" && printf 'const a = b\n  * 3;\n' > lib/m.js && git add lib/m.js && git commit -qm bump ) >/dev/null 2>&1
run_hook "$W" "git push"
want_code 2 "leading-operator change must BLOCK"

DOC_BEFORE='/**\n * Adds two numbers.\n *\n * Both may be negative.\n * Neither may be NaN.\n *\n * Returns their sum.\n */\nfunction add(a, b) {\n  return a + b;\n}\n'
DOC_AFTER='/**\n * Adds two numbers.\n *\n * Both may be negative.\n * Neither may be NaN.\n *\n * Returns the sum of both.\n */\nfunction add(a, b) {\n  return a + b;\n}\n'
W="$(mk_repo)"
( cd "$W" && mkdir -p lib && printf "$DOC_BEFORE" > lib/doc.js && git add lib/doc.js && git commit -qm base && git push -q ) >/dev/null 2>&1
( cd "$W" && printf "$DOC_AFTER" > lib/doc.js && git add lib/doc.js && git commit -qm reword ) >/dev/null 2>&1
STUB_CLAUDE_OUT='{"result":"{\"verdict\":\"pass\",\"changes\":[],\"missing\":[]}"}' run_hook "$W" "git push"
want_code 0 "#1238 rewording inside an existing block comment is allowed"
W="$(mk_repo)"
( cd "$W" && mkdir -p lib && printf "$DOC_BEFORE" > lib/doc.js && git add lib/doc.js && git commit -qm base && git push -q ) >/dev/null 2>&1
( cd "$W" && printf "$DOC_AFTER" > lib/doc.js ) >/dev/null 2>&1
STUB_CLAUDE_OUT='{"result":"{\"verdict\":\"pass\",\"changes\":[],\"missing\":[]}"}' run_hook "$W" "git add lib/doc.js && git commit -m reword && git push"
want_code 0 "#1238 the same rewording made by the command's own commit is allowed"
W="$(mk_repo)"
( cd "$W" && mkdir -p lib && printf '/* the factor */\nconst a = b\n  * 2;\n' > lib/n.js && git add lib/n.js && git commit -qm base && git push -q ) >/dev/null 2>&1
( cd "$W" && printf '/* the factor */\nconst a = b\n  * 3;\n' > lib/n.js && git add lib/n.js && git commit -qm bump ) >/dev/null 2>&1
run_hook "$W" "git push"
want_code 2 "#1238 a leading-operator change below a closed block comment still BLOCKS"

PYDOC_BEFORE='"""Adds numbers.\n\nBoth may be negative.\nNeither may be NaN.\n\nReturns their sum.\n"""\n\n\ndef add(a, b):\n    """Add two numbers.\n\n    Both may be negative.\n    Neither may be NaN.\n\n    Returns their sum.\n    """\n    return a + b\n'
PYDOC_AFTER='"""Adds numbers.\n\nBoth may be negative.\nNeither may be NaN.\n\nReturns the sum of both.\n"""\n\n\ndef add(a, b):\n    """Add two numbers.\n\n    Both may be negative.\n    Neither may be NaN.\n\n    Returns the sum of both.\n    """\n    return a + b\n'
W="$(mk_repo)"
( cd "$W" && mkdir -p lib && printf "$PYDOC_BEFORE" > lib/doc.py && git add lib/doc.py && git commit -qm base && git push -q ) >/dev/null 2>&1
( cd "$W" && printf "$PYDOC_AFTER" > lib/doc.py && git add lib/doc.py && git commit -qm reword ) >/dev/null 2>&1
STUB_CLAUDE_OUT='{"result":"{\"verdict\":\"pass\",\"changes\":[],\"missing\":[]}"}' run_hook "$W" "git push"
want_code 0 "#2247 rewording inside a module and a function docstring is allowed"
W="$(mk_repo)"
( cd "$W" && mkdir -p lib && printf "$PYDOC_BEFORE" > lib/doc.py && git add lib/doc.py && git commit -qm base && git push -q ) >/dev/null 2>&1
( cd "$W" && printf "$PYDOC_AFTER" > lib/doc.py ) >/dev/null 2>&1
STUB_CLAUDE_OUT='{"result":"{\"verdict\":\"pass\",\"changes\":[],\"missing\":[]}"}' run_hook "$W" "git add lib/doc.py && git commit -m reword && git push"
want_code 0 "#2247 the same docstring rewording made by the command's own commit is allowed"
W="$(mk_repo)"
( cd "$W" && mkdir -p lib && printf "$PYDOC_BEFORE" > lib/doc.py && git add lib/doc.py && git commit -qm base && git push -q ) >/dev/null 2>&1
PYDOC_BOTH='"""Adds numbers.\n\nBoth may be negative.\nNeither may be NaN.\n\nReturns the sum of both.\n"""\n\n\ndef add(a, b):\n    """Add two numbers.\n\n    Both may be negative.\n    Neither may be NaN.\n\n    Returns the sum of both.\n    """\n    return a - b\n'
( cd "$W" && printf "$PYDOC_BOTH" > lib/doc.py && git add lib/doc.py && git commit -qm both ) >/dev/null 2>&1
run_hook "$W" "git push"
want_code 2 "#2247 a docstring and a code line changed together still BLOCKS"
W="$(mk_repo)"
( cd "$W" && mkdir -p lib && printf 'def f():\n    x = 1\n    return """old\n    words"""\n' > lib/s.py && git add lib/s.py && git commit -qm base && git push -q ) >/dev/null 2>&1
( cd "$W" && printf 'def f():\n    x = 1\n    return """new\n    words"""\n' > lib/s.py && git add lib/s.py && git commit -qm bump ) >/dev/null 2>&1
run_hook "$W" "git push"
want_code 2 "#2247 changing an ordinary triple quoted string still BLOCKS"
W="$(mk_repo)"
( cd "$W" && mkdir -p lib && printf 'def f(:\n    """Old."""\n' > lib/e.py && git add lib/e.py && git commit -qm base && git push -q ) >/dev/null 2>&1
( cd "$W" && printf 'def f(:\n    """New."""\n' > lib/e.py && git add lib/e.py && git commit -qm bump ) >/dev/null 2>&1
run_hook "$W" "git push"
want_code 2 "#2247 a docstring edit in a file that does not parse still BLOCKS"
W="$(mk_repo)"
( cd "$W" && mkdir -p lib && printf 'def f\n  """Old."""\nend\n' > lib/r.rb && git add lib/r.rb && git commit -qm base && git push -q ) >/dev/null 2>&1
( cd "$W" && printf 'def f\n  """New."""\nend\n' > lib/r.rb && git add lib/r.rb && git commit -qm bump ) >/dev/null 2>&1
run_hook "$W" "git push"
want_code 2 "#2247 the same lines in a file that is not Python still BLOCK"

W="$(mk_repo)"
( cd "$W" && mkdir -p lib && printf 'const x = 1;\n' > lib/p.js && git add lib/p.js && git commit -qm base && git push -q ) >/dev/null 2>&1
( cd "$W" && chmod +x lib/p.js && git add lib/p.js && git commit -qm chmod ) >/dev/null 2>&1
run_hook "$W" "git push"
want_code 2 "mode-only change must BLOCK"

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

W="$(mk_repo)"
( cd "$W" && mkdir -p src/lib && printf 'export const send = () => 1;\n' > src/lib/test-send.ts \
    && git add src/lib/test-send.ts && git commit -qm send ) >/dev/null 2>&1
SRC_PREFIX_LOG="$(mktemp -d "$TMPROOT/srcprefix.XXXXXX")"
STUB_CLAUDE_LOG="$SRC_PREFIX_LOG" run_hook "$W" "git push"
want_code 2 "#6026 a push changing only src/lib/test-send.ts must BLOCK as untested"
want_stderr "adds or modifies no tests" "#6026 a push changing only src/lib/test-send.ts must BLOCK as untested"
want_stderr "src/lib/test-send\.ts" "#6026 the refusal names src/lib/test-send.ts as the source file"
if [ "$(calls_in "$SRC_PREFIX_LOG")" = 0 ]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: #6026 a judge was called for a push with no test in it"; fi

W="$(mk_repo)"
( cd "$W" && mkdir -p src/lib && printf 'export const send = () => 1;\n' > src/lib/test-send.ts \
    && printf 'test("send", () => { expect(send()).toBe(1); });\n' > src/lib/test-send.test.ts \
    && git add src/lib/test-send.ts src/lib/test-send.test.ts && git commit -qm send ) >/dev/null 2>&1
SRC_PREFIX_LOG="$(mktemp -d "$TMPROOT/srcprefix.XXXXXX")"
STUB_CLAUDE_LOG="$SRC_PREFIX_LOG" STUB_CLAUDE_OUT='{"result":"{\"verdict\":\"pass\",\"changes\":[],\"missing\":[]}"}' run_hook "$W" "git push"
want_code 0 "#6026 src/lib/test-send.ts with a real test beside it passes"
if [ "$(calls_in "$SRC_PREFIX_LOG")" -ge 1 ] && grep -q "src/lib/test-send.test.ts" "$SRC_PREFIX_LOG"/call.* 2>/dev/null; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: #6026 src/lib/test-send.ts with a real test beside it was passed without a judge reading the test: $(calls_in "$SRC_PREFIX_LOG") readings"; fi

W="$(mk_repo)"
( cd "$W" && mkdir -p scripts && printf 'console.log(1);\n' > scripts/test-send.ts \
    && git add scripts/test-send.ts && git commit -qm script ) >/dev/null 2>&1
run_hook "$W" "git push"
want_code 0 "#6026 (control) a push changing only scripts/test-send.ts is still a test change"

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

W="$(mk_repo)"
run_hook "$W" "git push"
want_code 0 "up to date with upstream: nothing to gate"
want_silent "up to date with upstream: nothing to gate"

W="$(mk_repo_no_upstream)"
( cd "$W" && mkdir -p lib && printf 'const z = 9;\n' > lib/n.js ) >/dev/null 2>&1
run_hook "$W" "git add . && git commit -m 'x' && git push"
want_code 2 "no upstream but chain staged the work: still BLOCKS on a missing test"

require_tests_suite_result
