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
READER="$DIR/lib/comment-removals.py"
pass=0
fail=0
ok() { pass=$((pass+1)); }
bad() { fail=$((fail+1)); echo "FAIL: $1"; }

TMPROOT="$(mktemp -d)"
trap 'rm -rf "$TMPROOT"' EXIT
export PUSH_GATE_LEDGER_DIR="$TMPROOT/ledger"
LEDGER="$PUSH_GATE_LEDGER_DIR/push-gates.tsv"
PASSED_REC="$PUSH_GATE_LEDGER_DIR/passed-pushes.tsv"
PATH_NOCLAUDE="/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin"
STUB_DIR="$TMPROOT/stub"; mkdir -p "$STUB_DIR"
cat > "$STUB_DIR/claude" <<'STUB'
#!/usr/bin/env bash
input="$(cat)"
if [ -n "${STUB_LOG:-}" ]; then
  n=1; while ! ( set -C; : > "$STUB_LOG/call.$n" ) 2>/dev/null; do n=$((n+1)); done
  printf '%s' "$input" > "$STUB_LOG/call.$n"
fi
if [ -n "${STUB_BUSY:-}" ]; then
  : > "$STUB_BUSY/running.$$"
  ls "$STUB_BUSY" | grep -c '^running\.' >> "$STUB_BUSY.seen"
  sleep 0.3
  rm -f "$STUB_BUSY/running.$$"
fi
if [ -n "${STUB_RULES:-}" ]; then
  while IFS=$'\t' read -r text also answer; do
    case "$input" in *"$text"*) ;; *) continue ;; esac
    [ "$also" = - ] || case "$input" in *"$also"*) ;; *) continue ;; esac
    case "$answer" in
      FAIL) exit 7 ;;
      TIMEOUT) exit 124 ;;
      CLOCK=*) printf '%s\n' "${answer#CLOCK=}" > "$REQUIRE_TESTS_CLOCK_FILE"; continue ;;
    esac
    printf '%s' "$answer"; exit 0
  done < "$STUB_RULES"
fi
printf '%s' "${STUB_OUT:-}"
STUB
chmod +x "$STUB_DIR/claude"
PATH_STUB="$STUB_DIR:$PATH_NOCLAUDE"

PASS_JSON='{"result":"{\"verdict\":\"pass\",\"changes\":[],\"missing\":[]}"}'
block_json() { printf '{"result":"{\\"verdict\\":\\"block\\",\\"changes\\":[],\\"missing\\":[\\"%s\\"]}"}' "$1"; }
COVERED_NONE='{"result":"{\"covered\":[]}"}'
COVERED_ONE='{"result":"{\"covered\":[1]}"}'
LATER_CALL='CHANGES THE FIRST READER FOUND NO TEST FOR'
RULES="$TMPROOT/rules"

mk_repo() {
  local root
  root="$(mktemp -d "$TMPROOT/repo.XXXXXX")"
  git init -q --bare "$root/origin.git"
  git init -q "$root/work"
  (
    cd "$root/work" || exit 1
    git config user.email t@example.com
    git config user.name tester
    git config commit.gpgsign false
    echo init > README.md
    git add README.md
    git commit -qm init
    git remote add origin "$root/origin.git"
    git push -qu origin HEAD
  ) >/dev/null 2>&1
  printf '%s' "$root/work"
}
on_feat() {
  (
    cd "$1" || exit 1
    def="$(git symbolic-ref --short HEAD)"
    git checkout -qb feat
    git branch -q --set-upstream-to="origin/$def"
  ) >/dev/null 2>&1
}

CODE=0
ERR=""
OUT=""
run_hook() {
  local cwd="$1" cmd="$2" usepath="${3:-$PATH_STUB}" payload errf
  rm -f "$PASSED_REC"
  errf="$(mktemp)"
  payload="$(HK_CMD="$cmd" HK_CWD="$cwd" python3 -c 'import json,os,sys
sys.stdout.write(json.dumps({"tool_input":{"command":os.environ["HK_CMD"]},"cwd":os.environ["HK_CWD"],"tool_use_id":"toolu_test"}))')"
  OUT="$(printf '%s' "$payload" | env PATH="$usepath" bash "$HOOK" 2>"$errf")"
  CODE=$?
  ERR="$(cat "$errf")"
  rm -f "$errf"
}
want_code() { if [ "$CODE" = "$1" ]; then ok; else bad "$2: expected exit $1, got $CODE: [${ERR:0:600}]"; fi; }
want_err() { case "$ERR" in *"$1"*) ok ;; *) bad "$2: the refusal does not say [$1]: [${ERR:0:900}]" ;; esac; }
want_no_err() { case "$ERR" in *"$1"*) bad "$2: the refusal says [$1]" ;; *) ok ;; esac; }
calls_in() { local n=0; while [ -e "$1/call.$((n+1))" ]; do n=$((n+1)); done; echo "$n"; }
calls_holding() { local n=0 f; for f in "$1"/call.*; do [ -e "$f" ] || continue; grep -Fq -- "$2" "$f" && n=$((n+1)); done; echo "$n"; }
ledger_last() { tail -n 1 "$LEDGER" 2>/dev/null | cut -f "$1"; }
new_log() { JUDGE_LOG="$TMPROOT/log.$1"; rm -rf "$JUDGE_LOG"; mkdir -p "$JUDGE_LOG"; }

run_hook "$TMPROOT" "ls"
want_code 0 "(control) a command that is no push is let through"
W="$(mk_repo)"
( cd "$W" && mkdir -p lib && printf 'export const one = () => 1;\n' > lib/calc.js && git add lib/calc.js && git commit -qm "add calc" ) >/dev/null 2>&1
run_hook "$W" "git push"
want_code 2 "(canary) source with no test is refused, so this harness reaches the gate"

UNIT="$TMPROOT/unit"
git init -q "$UNIT"
( cd "$UNIT" && git config user.email t@example.com && git config user.name tester && git config commit.gpgsign false ) >/dev/null 2>&1
reader_row() {
  local mode="$1" want="$2" shows="$3" name="$4" before="$5" after="$6" got=no
  printf '%s' "$before" > "$UNIT/$name"
  git -C "$UNIT" add -- "$name" >/dev/null 2>&1
  git -C "$UNIT" commit -qm "before" >/dev/null 2>&1
  printf '%s' "$after" > "$UNIT/$name"
  if git -C "$UNIT" diff -U1000000 -- "$name" | python3 "$READER" "$mode" "$name" >/dev/null 2>&1; then got=yes; fi
  git -C "$UNIT" add -- "$name" >/dev/null 2>&1
  git -C "$UNIT" commit -qm "after" >/dev/null 2>&1
  if [ "$got" = "$want" ]; then ok; else bad "reader ($mode): $shows ($name): expected $want, got $got"; fi
}
removal() { reader_row check "$@"; }
change() { reader_row check-changes "$@"; }
removal yes "python: two comment lines removed" a.py $'# stale one\n# stale two\nLIMIT = 3\n' $'LIMIT = 3\n'
removal yes "python: a blank line removed" b.py $'A = 1\n\nB = 2\n' $'A = 1\nB = 2\n'
removal yes "python: an indented comment removed" c.py $'def f():\n    # note\n    return 1\n' $'def f():\n    return 1\n'
removal no  "python: a code line removed beside the comment" d.py $'# note\nA = 1\nB = 2\n' $'B = 2\n'
removal no  "python: a comment reworded" e.py $'# old words\nA = 1\n' $'# new words\nA = 1\n'
removal no  "python: a comment added" f.py $'A = 1\n' $'# new\nA = 1\n'
removal no  "python: a hash line inside a string" g.py $'TEXT = """\n# not a comment\nkept\n"""\n' $'TEXT = """\nkept\n"""\n'
removal no  "python: a blank line inside a string" h.py $'TEXT = """\none\n\ntwo\n"""\n' $'TEXT = """\none\ntwo\n"""\n'
removal no  "python: a docstring line" i.py $'def f():\n    """Summary.\n\n    Detail.\n    """\n    return 1\n' $'def f():\n    """Summary.\n\n    """\n    return 1\n'
removal no  "python: the shebang" j.py $'#!/usr/bin/env python3\nA = 1\n' $'A = 1\n'
removal no  "python: a noqa directive on its own line" k.py $'# noqa: E501\nA = 1\n' $'A = 1\n'
removal no  "python: a type ignore directive on its own line" l.py $'A = f()\n# type: ignore\nB = 2\n' $'A = f()\nB = 2\n'
removal no  "python: a pylint directive" m.py $'# pylint: disable=invalid-name\nA = 1\n' $'A = 1\n'
removal no  "python: the coding line" n.py $'# -*- coding: latin-1 -*-\nA = 1\n' $'A = 1\n'
removal no  "python: a line of an inline script metadata block" o.py $'# /// script\n# dependencies = ["requests"]\n# ///\nA = 1\n' $'# /// script\n# ///\nA = 1\n'
removal no  "python: a trailing comment cut from a code line" p.py $'A = 1  # note\n' $'A = 1\n'
removal no  "python: a file that does not parse" q.py $'# note\ndef f(:\n' $'def f(:\n'
removal no  "python: a comment after a line continuation" r.py $'A = 1 + \\\n# x\n    2\n' $'A = 1 + \\\n    2\n'



removal no  "ruby: no reader for the language, so a comment is not taken on trust" a.rb $'# stale\nA = 1\n' $'A = 1\n'
removal no  "elixir: no reader for the language" a.ex $'# stale\ndefmodule A do\nend\n' $'defmodule A do\nend\n'
removal no  "go: no reader for the language" a.go $'// stale\npackage a\n' $'package a\n'
removal no  "typescript: a removed comment is still judged, there being no reader for the language" a.ts $'// stale\nexport const a = 1;\n' $'export const a = 1;\n'
removal no  "typescript with tags: a removed comment is still judged" a.tsx $'// stale\nexport const A = () => <p>hi</p>;\n' $'export const A = () => <p>hi</p>;\n'
removal no  "javascript: a removed comment is still judged" a.js $'// stale\nconst a = 1;\n' $'const a = 1;\n'
removal no  "javascript with tags: a removed comment is still judged" a.jsx $'// stale\nexport const A = () => <p>hi</p>;\n' $'export const A = () => <p>hi</p>;\n'
removal no  "swift: a removed comment is still judged" a.swift $'// stale\nlet a = 1\n' $'let a = 1\n'
removal no  "shell: a removed comment is still judged" a.sh $'# stale\nA=1\n' $'A=1\n'
removal no  "python: a coverage pragma with no colon" s.py $'A = 1\n# pragma no cover\nB = 2\n' $'A = 1\nB = 2\n'
removal no  "python: a nopep8 mark" t.py $'# nopep8\nA = 1\n' $'A = 1\n'
removal no  "python: an encoding line spelled encoding=" v1.py $'# encoding=latin-1\nprint(len("\xc3\xa9"))\n' $'print(len("\xc3\xa9"))\n'
removal no  "python: an encoding line written as a sentence" v2.py $'# This Python file uses the following encoding: latin-1\nprint(len("\xc3\xa9"))\n' $'print(len("\xc3\xa9"))\n'
removal no  "python: an encoding line spelled fileencoding=" v3.py $'# fileencoding=latin-1\nprint(len("\xc3\xa9"))\n' $'print(len("\xc3\xa9"))\n'
removal no  "python: a plain comment whose removal lifts an encoding line from line 3 to line 2" v4.py $'# Copyright\n\n# -*- coding: latin-1 -*-\nprint(len("\xc3\xa9"))\n' $'\n# -*- coding: latin-1 -*-\nprint(len("\xc3\xa9"))\n'
removal no  "python: a blank line whose removal lifts an encoding line from line 3 to line 2" v5.py $'\n\n# -*- coding: latin-1 -*-\nprint(len("\xc3\xa9"))\n' $'\n# -*- coding: latin-1 -*-\nprint(len("\xc3\xa9"))\n'
removal no  "python: a plain comment whose removal lifts a line Python then reads as an unknown encoding" v6.py $'# Copyright\n\n# Character encoding: see the README\nprint("ok")\n' $'\n# Character encoding: see the README\nprint("ok")\n'
removal yes "python: a plain comment above a utf-8 encoding line on line 3" v7.py $'# Copyright\n\n# -*- coding: utf-8 -*-\nprint("ok")\n' $'\n# -*- coding: utf-8 -*-\nprint("ok")\n'
removal no  "python: the mark a completion tool looks for" v8.py $'# PYTHON_ARGCOMPLETE_OK\nA = 1\n' $'A = 1\n'
removal no  "python: the opening mark of a generated block" v9.py $'# [[[cog\n# import cog\n# ]]]\nA = 1\n# [[[end]]]\n' $'# import cog\n# ]]]\nA = 1\n# [[[end]]]\n'
removal no  "python: the closing mark of a generated block" w1.py $'# [[[cog\n# import cog\n# ]]]\nA = 1\n# [[[end]]]\n' $'# [[[cog\n# import cog\n# ]]]\nA = 1\n'
removal no  "python: a nocov mark" w2.py $'# nocov\nA = 1\n' $'A = 1\n'
removal no  "python: a sourcery skip" w3.py $'# sourcery skip: merge-nested-ifs\nA = 1\n' $'A = 1\n'
removal no  "python: a comment line of the generator's own code in a file that holds a generated block" w4.py $'# [[[cog\n# import cog\n# cog.outl("A = 1")\n# ]]]\nA = 1\n# [[[end]]]\n' $'# [[[cog\n# cog.outl("A = 1")\n# ]]]\nA = 1\n# [[[end]]]\n'
removal no  "python: (control) a hash line inside a many line f string" u.py $'NAME = "x"\nTEXT = f"""\n# not a comment {NAME}\nkept\n"""\n' $'NAME = "x"\nTEXT = f"""\nkept\n"""\n'

removal no  "python: a ty ignore" r2u.py $'# ty: ignore[unresolved-import]\nimport a\n' $'import a\n'
removal no  "python: a basedpyright ignore" r2v.py $'# basedpyright: ignore\nimport a\n' $'import a\n'
removal no  "python: a spellchecker switch" r2w.py $'# spellchecker:disable\nA = 1\n' $'A = 1\n'
removal no  "python: a notebook cell marker" r2x.py $'# %%\nA = 1\n' $'A = 1\n'
removal no  "python: a tool named by a word and a colon the reader has no list for" r2y.py $'# sometool: off\nA = 1\n' $'A = 1\n'
removal yes "python: a todo note" r2z.py $'# TODO: tidy this\nA = 1\n' $'A = 1\n'

change yes "python: a comment added" c1.py $'A = 1\n' $'# new\nA = 1\n'
change yes "python: a comment reworded" c2.py $'# old words\nA = 1\n' $'# new words\nA = 1\n'
change yes "python: a comment removed" c3.py $'# stale\nA = 1\n' $'A = 1\n'
change yes "python: a blank line added" c4.py $'A = 1\nB = 2\n' $'A = 1\n\nB = 2\n'
change yes "python: an indented comment added inside a function" c5.py $'def f():\n    return 1\n' $'def f():\n    # why\n    return 1\n'
change no  "python: a code line added beside a comment" c6.py $'A = 1\n' $'# new\nA = 1\nB = 2\n'
change no  "python: a type ignore directive added on its own line" c7.py $'A = f()\nB = 2\n' $'A = f()\n# type: ignore\nB = 2\n'
change no  "python: an encoding line added" c8.py $'print(len("\xc3\xa9"))\n' $'# encoding=latin-1\nprint(len("\xc3\xa9"))\n'
change no  "python: a comment added above an encoding line, which drops it to line 3" c9.py $'\n# -*- coding: latin-1 -*-\nprint(len("\xc3\xa9"))\n' $'# Copyright\n\n# -*- coding: latin-1 -*-\nprint(len("\xc3\xa9"))\n'
change no  "python: a docstring reworded" c10.py $'def f():\n    """Old words."""\n    return 1\n' $'def f():\n    """New words."""\n    return 1\n'
change no  "python: a hash line reworded inside a string" c11.py $'TEXT = """\n# old\n"""\n' $'TEXT = """\n# new\n"""\n'
change no  "python: a trailing comment added to a code line" c12.py $'A = 1\n' $'A = 1  # note\n'
change no  "python: a line added to an inline script metadata block" c13.py $'# /// script\n# ///\nA = 1\n' $'# /// script\n# dependencies = ["requests"]\n# ///\nA = 1\n'
removal no  "python: a comment after a script block's first closing line, which the block runs past to its last" o2.py $'# /// script\n# dependencies = []\n# ///\n# x = 1\n# ///\nA = 1\n' $'# /// script\n# dependencies = []\n# ///\n# ///\nA = 1\n'
removal no  "python: (control) a blank line whose removal joins a closing line to an open script block" o3.py $'# /// script\n# dependencies = []\n\n# ///\nA = 1\n' $'# /// script\n# dependencies = []\n# ///\nA = 1\n'
change no  "python: a second closing line added after a script block, which lengthens it" c17.py $'# /// script\n# dependencies = []\n# ///\n# x = 1\nA = 1\n' $'# /// script\n# dependencies = []\n# ///\n# x = 1\n# ///\nA = 1\n'
change no  "python: a comment added to a file that does not parse" c14.py $'def f(:\n' $'# note\ndef f(:\n'
change no  "javascript: an added comment has no reader for the language" c15.js $'const a = 1;\n' $'// new\nconst a = 1;\n'
change no  "ruby: an added comment has no reader for the language" c16.rb $'A = 1\n' $'# new\nA = 1\n'
both="$(printf 'diff --git a/a.py b/a.py\n--- a/a.py\n+++ b/a.py\n@@ -1,1 +1,2 @@\n+# new\n A = 1\ndiff --git a/b.js b/b.js\n--- a/b.js\n+++ b/b.js\n@@ -1,1 +1,2 @@\n+// new\n const a = 1;\n' | python3 "$READER" changed-candidates 2>/dev/null)"
if [ "$both" = "a.py" ]; then ok; else bad "reader: the files offered for a comment only change are not the python file alone: [$both]"; fi

printf 'A = 1\n' > "$UNIT/mode.py"; git -C "$UNIT" add mode.py >/dev/null 2>&1; git -C "$UNIT" commit -qm mode >/dev/null 2>&1
chmod +x "$UNIT/mode.py"
if git -C "$UNIT" diff -U1000000 -- mode.py | python3 "$READER" check mode.py >/dev/null 2>&1; then bad "reader: a mode change with no line removed read as a comment removal"; else ok; fi
git -C "$UNIT" checkout -q -- mode.py >/dev/null 2>&1
if printf '' | python3 "$READER" check a.py >/dev/null 2>&1; then bad "reader: an empty diff read as a comment removal"; else ok; fi
if printf 'diff --git a/a.py b/a.py\n--- a/a.py\n+++ b/a.py\n@@ -4,2 +4,1 @@\n-# stale\n A = 1\n' | python3 "$READER" check a.py >/dev/null 2>&1; then bad "reader: a diff that does not start at the first line read as a comment removal"; else ok; fi
twice="$(printf 'diff --git a/a.py b/a.py\n--- a/a.py\n+++ b/a.py\n@@ -1,2 +1,1 @@\n-# stale\n A = 1\ndiff --git a/a.py b/a.py\n--- a/a.py\n+++ b/a.py\n@@ -1,1 +1,2 @@\n A = 1\n+B = 2\ndiff --git a/b.py b/b.py\n--- a/b.py\n+++ b/b.py\n@@ -1,2 +1,1 @@\n-# stale\n A = 1\n' | python3 "$READER" candidates 2>/dev/null)"
if [ "$twice" = "b.py" ]; then ok; else bad "reader: a path with two sections, one adding a line, is offered as a candidate: [$twice]"; fi

seed_base() {
  (
    cd "$1" || exit 1
    mkdir -p lib tests
    printf '# stale line one\n# stale line two\nLIMIT = 3\n' > lib/limit.py
    printf 'export const one = () => 1;\n' > lib/calc.js
    printf 'test("one", () => { expect(one()).toBe(1); });\n' > tests/calc.test.js
    git add lib tests && git commit -qm "base" && git push -q origin HEAD
  ) >/dev/null 2>&1
}
change_calc() {
  (
    cd "$1" || exit 1
    printf 'export const one = () => 1;\nexport const two = () => 2;\n' > lib/calc.js
    printf 'test("one", () => { expect(one()).toBe(1); });\ntest("two", () => { expect(two()).toBe(2); });\n' > tests/calc.test.js
    git add lib/calc.js tests/calc.test.js
  ) >/dev/null 2>&1
}
printf 'lib/limit.py\t-\t%s\n' "$(block_json "the limit file change")" > "$RULES"

new_log a1
W="$(mk_repo)"; seed_base "$W"; change_calc "$W"
( cd "$W" && printf 'LIMIT = 3\n' > lib/limit.py && git add lib/limit.py && git commit -qm "add two and drop a stale note" ) >/dev/null 2>&1
STUB_LOG="$JUDGE_LOG" STUB_RULES="$RULES" STUB_OUT="$PASS_JSON" run_hook "$W" "git push"
want_code 0 "#5703 a push whose only change in one file deletes a comment passes without the override"
if [ "$(calls_in "$JUDGE_LOG")" -ge 1 ] && [ "$(calls_holding "$JUDGE_LOG" "lib/calc.js")" -ge 1 ]; then ok; else bad "#5703 the judge was not shown the code file beside the comment removal"; fi
if [ "$(calls_holding "$JUDGE_LOG" "lib/limit.py")" = 0 ]; then ok; else bad "#5703 a file whose only change removes comments was named or shown to the judge"; fi
if [ "$(calls_holding "$JUDGE_LOG" "stale line one")" = 0 ]; then ok; else bad "#5703 the removed comment was shown to the judge"; fi
if [ "$(ledger_last 4)" = pass ]; then ok; else bad "#5703 the push was not recorded as a pass: [$(ledger_last 4)]"; fi
case "$(ledger_last 14)" in *"lib/limit.py"*) ok ;; *) bad "#5703 the record does not name the file left out: [$(ledger_last 14)]" ;; esac

PYLOG="$TMPROOT/python-calls"; PYWRAP="$TMPROOT/pywrap"; mkdir -p "$PYWRAP"
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$*" >> "%s"\nexec "%s" "$@"\n' "$PYLOG" "$(PATH="$PATH_NOCLAUDE" command -v python3)" > "$PYWRAP/python3"; chmod +x "$PYWRAP/python3"
W="$(mk_repo)"; seed_base "$W"; change_calc "$W"
( cd "$W" && git commit -qm "add two, with its test" ) >/dev/null 2>&1
: > "$PYLOG"
STUB_OUT="$PASS_JSON" run_hook "$W" "git push" "$PYWRAP:$PATH_STUB"
want_code 0 "#5703 (control) a tested javascript change passes with every python3 start logged"
if [ -s "$PYLOG" ]; then ok; else bad "#5703 (control) the stand in python3 logged no start at all, so the row after this one proves nothing"; fi
case "$(cat "$PYLOG")" in *comment-removals.py*) bad "#5703 the comment reader, which reads python files only, was started for a push with no python source file" ;; *) ok ;; esac
W="$(mk_repo)"; seed_base "$W"; change_calc "$W"
( cd "$W" && printf 'LIMIT = 3\n' > lib/limit.py && git add lib/limit.py && git commit -qm "add two and drop a stale note" ) >/dev/null 2>&1
: > "$PYLOG"
STUB_OUT="$PASS_JSON" run_hook "$W" "git push" "$PYWRAP:$PATH_STUB"
case "$(cat "$PYLOG")" in *"comment-removals.py candidates"*) ok ;; *) bad "#5703 (control) the comment reader was not started for a push with a python source file" ;; esac
case "$(ledger_last 14)" in *"lib/limit.py"*) ok ;; *) bad "#5703 (control) with python3 logged, the comment removal in a python file was not left out: [$(ledger_last 14)]" ;; esac

W="$(mk_repo)"; seed_base "$W"; change_calc "$W"
( cd "$W" && printf 'LIMIT = 4\n' > lib/limit.py && git add lib/limit.py && git commit -qm "add two and raise the limit" ) >/dev/null 2>&1
STUB_RULES="$RULES" STUB_OUT="$PASS_JSON" run_hook "$W" "git push"
want_code 2 "#5703 a push that also changes a code line in that file is still judged"
want_err "the limit file change" "#5703 the refusal names the change in the file"

new_log a3
W="$(mk_repo)"; seed_base "$W"
( cd "$W" && printf 'LIMIT = 3\n' > lib/limit.py && printf 'test("one", () => { expect(one()).toBe(1); });\n\n' > tests/calc.test.js && git add lib/limit.py tests/calc.test.js && git commit -qm "drop a stale note" ) >/dev/null 2>&1
STUB_LOG="$JUDGE_LOG" STUB_RULES="$RULES" STUB_OUT="$PASS_JSON" run_hook "$W" "git push"
want_code 0 "#5703 a push whose only source change removes comments is let through beside its tests"
if [ "$(calls_in "$JUDGE_LOG")" = 0 ]; then ok; else bad "#5703 a judge was called for a push with no source left to judge"; fi
if [ "$(ledger_last 4)" = docsonly ]; then ok; else bad "#5703 a push with only comment removals was not recorded as docsonly: [$(ledger_last 4)]"; fi
case "$(ledger_last 14)" in *"lib/limit.py"*) ok ;; *) bad "#5703 the docsonly record does not name the file: [$(ledger_last 14)]" ;; esac

printf 'lib/calc.js\t-\t%s\n' "$(block_json "the two function")" > "$RULES"
W="$(mk_repo)"; seed_base "$W"; change_calc "$W"
( cd "$W" && printf 'LIMIT = 3\n' > lib/limit.py && git add lib/limit.py && git commit -qm "add two and drop a stale note" ) >/dev/null 2>&1
STUB_RULES="$RULES" STUB_OUT="$PASS_JSON" run_hook "$W" "git push"
want_code 2 "#5703 another file's untested change is still refused beside a comment removal"
want_err "the two function" "#5703 the refusal names the untested change"
want_err "only remove comment or blank lines" "#5703 the refusal says a file was left out for removing only comments"
want_err "lib/limit.py" "#5703 the refusal names the file left out"

printf 'lib/calc.js\t-\t%s\n' "$(block_json "the calc file change")" > "$RULES"
new_log a5
W="$(mk_repo)"; seed_base "$W"
( cd "$W" && printf '// stale\nexport const one = () => 1;\n' > lib/calc.js && git add lib/calc.js && git commit -qm "a note" && git push -q origin HEAD ) >/dev/null 2>&1
( cd "$W" && printf 'export const one = () => 1;\n' > lib/calc.js && printf 'test("one", () => { expect(one()).toBe(1); });\n\n' > tests/calc.test.js && git add lib/calc.js tests/calc.test.js && git commit -qm "drop a stale note" ) >/dev/null 2>&1
STUB_LOG="$JUDGE_LOG" STUB_RULES="$RULES" STUB_OUT="$PASS_JSON" run_hook "$W" "git push"
want_code 2 "#5703 a javascript file whose only change removes a comment is still judged, the exemption being for python"
want_err "the calc file change" "#5703 the refusal names the change the judge was shown"
if [ "$(calls_holding "$JUDGE_LOG" "lib/calc.js")" -ge 1 ]; then ok; else bad "#5703 the judge was not shown the javascript file whose comment was removed"; fi

printf 'lib/limit.py\t-\t%s\n' "$(block_json "the limit file change")" > "$RULES"
GITFAIL="$TMPROOT/gitfail"; mkdir -p "$GITFAIL"
REAL_GIT="$(PATH="$PATH_NOCLAUDE" command -v git)"
cat > "$GITFAIL/git" <<GITFAIL_EOF
#!/usr/bin/env bash
for a in "\$@"; do case "\$a" in -U1000000) exit 128 ;; esac; done
exec "$REAL_GIT" "\$@"
GITFAIL_EOF
chmod +x "$GITFAIL/git"
W="$(mk_repo)"; seed_base "$W"; change_calc "$W"
( cd "$W" && printf 'LIMIT = 3\n' > lib/limit.py && git add lib/limit.py && git commit -qm "add two and drop a stale note" ) >/dev/null 2>&1
STUB_RULES="$RULES" STUB_OUT="$PASS_JSON" run_hook "$W" "git push" "$GITFAIL:$PATH_STUB"
want_code 2 "#5703 a comment removal whose whole file git could not show is judged as code"
want_err "could not check whether lib/limit.py only removes comment" "#5703 the refusal says the comment check could not read the file"

seed_big_code() {
  local w="$1" code_kb="$2" tests_kb="$3"
  (
    cd "$w" || exit 1
    mkdir -p lib tests
    python3 -c 'import sys
print("export const firstField = () => 0; // FIRST_CODE_MARKER")
for i in range(int(sys.argv[1]) * 1024 // 40):
    print("export const field%05d = () => %05d;   //" % (i, i))
print("export const lateField = () => 1; // LATE_CODE_MARKER")' "$code_kb" > lib/aa-big.js
    python3 -c 'import sys
for i in range(int(sys.argv[1]) * 1024 // 64):
    print("test(\"case %05d\", () => { expect(pad(%05d)).toBe(%05d); });" % (i, i, i))
print("test(\"reads the late field\", () => { expect(lateField()).toBe(1); }); // LATE_TEST_MARKER")' "$tests_kb" > tests/big.test.js
    git add lib/aa-big.js tests/big.test.js
    git commit -qm "a large change with its tests"
  ) >/dev/null 2>&1
}
fields_in() { cat "$1"/call.* 2>/dev/null | grep -o 'field[0-9][0-9][0-9][0-9][0-9] = ' | sort -u | wc -l | tr -d ' '; }
bytes_in() { cat "$1"/call.* 2>/dev/null | wc -c | tr -d ' '; }

new_log b1
W="$(mk_repo)"; on_feat "$W"; seed_big_code "$W" 80 0
STUB_LOG="$JUDGE_LOG" STUB_OUT="$PASS_JSON" run_hook "$W" "git push"
want_code 0 "#5703 code past one reading that every reading passes is allowed"
if [ "$(calls_in "$JUDGE_LOG")" -ge 2 ]; then ok; else bad "#5703 code past one reading was read in $(calls_in "$JUDGE_LOG") reading"; fi
if [ "$(calls_holding "$JUDGE_LOG" FIRST_CODE_MARKER)" -ge 1 ]; then ok; else bad "#5703 (control) no reading held the start of the code"; fi
if [ "$(calls_holding "$JUDGE_LOG" LATE_CODE_MARKER)" -ge 1 ]; then ok; else bad "#5703 no reading was shown the end of the code"; fi
if [ "$(fields_in "$JUDGE_LOG")" = "$((80 * 1024 / 40))" ]; then ok; else bad "#5703 the readings held $(fields_in "$JUDGE_LOG") of the $((80 * 1024 / 40)) changed lines of code"; fi
big=0; for f in "$JUDGE_LOG"/call.*; do [ "$(wc -c < "$f")" -le 70000 ] || big=1; done
if [ "$big" = 0 ]; then ok; else bad "#5703 a reading of a part of the code was sent more than 70,000 bytes"; fi
if [ "$(ledger_last 4)" = pass ]; then ok; else bad "#5703 code read in parts and passed was recorded as [$(ledger_last 4)]"; fi
case "$(ledger_last 14)" in *"code read in "*" parts"*) ok ;; *) bad "#5703 the record does not say the code was read in parts: [$(ledger_last 14)]" ;; esac
if [ "$(ledger_last 12)" = "$(bytes_in "$JUDGE_LOG")" ]; then ok; else bad "#5703 the record counts $(ledger_last 12) bytes sent, the readings held $(bytes_in "$JUDGE_LOG")"; fi
case "$(cat "$PASSED_REC" 2>/dev/null)" in *$'\tfeat\t'*) ok ;; *) bad "#5703 a pass over code every part of which was read was not written to the record of passed pushes" ;; esac

printf 'LATE_CODE_MARKER\t-\t%s\n' "$(block_json "the late field")" > "$RULES"
W="$(mk_repo)"; seed_big_code "$W" 80 0
STUB_RULES="$RULES" STUB_OUT="$PASS_JSON" run_hook "$W" "git push"
want_code 2 "#5703 an untested change past the first reading of the code is refused"
want_err "have no test covering them" "#5703 as missing a test"
want_err "the late field" "#5703 naming the change"
want_err "every byte of it" "#5703 saying all of the code was read"
want_no_err "Judging the parts named above did not finish" "#5703 a refusal for a change with no test, every part of the code read, does not say the judging of a part did not finish"
if [ "$(ledger_last 4)" = block ]; then ok; else bad "#5703 an untested change in a later part was recorded as [$(ledger_last 4)]"; fi

seed_docs_first() {
  (
    cd "$1" || exit 1
    mkdir -p aaa lib tests
    python3 -c 'for i in range(80 * 1024 // 40):
    print("guide line %05d of the long document xx" % i)' > aaa/guide.md
    printf 'export const zz = () => 1; // ZZ_SOURCE_MARKER\n' > lib/zz.js
    printf 'test("zz", () => { expect(zz()).toBe(1); });\n' > tests/zz.test.js
    git add aaa lib tests
    git commit -qm "a long guide and a small change"
  ) >/dev/null 2>&1
}
new_log b3
W="$(mk_repo)"; seed_docs_first "$W"
STUB_LOG="$JUDGE_LOG" STUB_OUT="$PASS_JSON" run_hook "$W" "git push"
want_code 0 "#5703 a long document beside a small source change is read and allowed"
first_part=""; for f in "$JUDGE_LOG"/call.*; do [ -e "$f" ] && grep -Fq "part 1 of " "$f" && first_part="$f"; done
if [ -n "$first_part" ] && grep -Fq ZZ_SOURCE_MARKER "$first_part"; then ok; else bad "#5703 the first part of the code does not hold the source file that sorts after the document"; fi
if [ -n "$first_part" ] && [ "$(awk '/^THE REST OF THE DIFF/ { rest = 1 } rest && /^diff --git / { print; exit }' "$first_part" | grep -c 'lib/zz.js')" = 1 ]; then ok; else bad "#5703 the source file is not the first file of the code in the first part"; fi
if [ "$(cat "$JUDGE_LOG"/call.* 2>/dev/null | grep -o 'guide line [0-9]*' | sort -u | wc -l | tr -d ' ')" = "$((80 * 1024 / 40))" ]; then ok; else bad "#5703 the readings did not hold every line of the document"; fi

printf 'LATE_CODE_MARKER\t-\tFAIL\n' > "$RULES"
new_log b4
W="$(mk_repo)"; on_feat "$W"; seed_big_code "$W" 80 0
STUB_LOG="$JUDGE_LOG" STUB_RULES="$RULES" STUB_OUT="$PASS_JSON" run_hook "$W" "git push"
want_code 2 "#5703 a push with a part of the code whose reading failed is refused, never passed"
want_err "could not judge this push in full" "#5703 as could not judge"
want_err "lib/aa-big.js" "#5703 naming the file that was not read"
want_err "returned nothing" "#5703 saying why the reading failed"
want_err "every change in this push IS tested" "#5703 (control) a push with tests that could not be judged in full keeps the override for tested changes"
if [ "$(ledger_last 4)" = cantjudge ]; then ok; else bad "#5703 a part that could not be read was recorded as [$(ledger_last 4)]"; fi
case "$(cat "$PASSED_REC" 2>/dev/null)" in *$'\tfeat\t'*) bad "#5703 a push with an unread part was written to the record of passed pushes" ;; *) ok ;; esac

W="$(mk_repo)"; seed_big_code "$W" 80 0
STUB_OUT="" run_hook "$W" "git push"
if [ "$CODE" = 0 ] && case "$OUT" in *"TEST GATE DID NOT RUN"*) true ;; *) false ;; esac; then ok; else bad "#5703 (control) a judge that answers no reading at all is no longer said as the gate not having run: exit $CODE [$OUT]"; fi
if [ "$(ledger_last 4)" = failopen ]; then ok; else bad "#5703 (control) a judge that is down was recorded as [$(ledger_last 4)]"; fi

CLOCK="$TMPROOT/clock.b6"
{ printf 'LATE_CODE_MARKER\tTEST FILE CHANGES (\tCLOCK=200\n'; printf 'LATE_CODE_MARKER\t-\t%s\n' "$(block_json "the late field")"; } > "$RULES"
W="$(mk_repo)"; seed_big_code "$W" 80 90
REQUIRE_TESTS_CLOCK_FILE="$CLOCK" STUB_RULES="$RULES" STUB_OUT="$PASS_JSON" run_hook "$W" "git push"
want_code 2 "#5703 a push is refused when the time runs out before the tests are read beside a part of the code"
want_err "could not judge this push in full" "#5703 as could not judge, for time"
want_err "ran out of time" "#5703 saying the time ran out"
want_err "lib/aa-big.js" "#5703 naming the code file whose part was not judged"
want_err "tests/big.test.js" "#5703 naming the test file no reading was shown in full beside it"
if [ "$(ledger_last 4)" = cantjudge ]; then ok; else bad "#5703 running out of time beside a part was recorded as [$(ledger_last 4)]"; fi

new_log b7
W="$(mk_repo)"; seed_big_code "$W" 80 0
REQUIRE_TESTS_MAX_CODE_PARTS=1 STUB_LOG="$JUDGE_LOG" STUB_OUT="$PASS_JSON" run_hook "$W" "git push"
want_code 2 "#5703 code needing more readings than the gate makes is refused, never passed"
want_err "could not judge this push in full" "#5703 as could not judge, for size"
want_err "at most 1" "#5703 saying how many parts the gate reads"
want_err "The gate made no reading, so nothing in this push was judged" "#5703 a refusal for size says no file at all was read, not only the ones it names"
want_no_err "Judging the parts named above did not finish" "#5703 a refusal for size does not speak of parts whose judging did not finish, none having started"
want_err "lib/aa-big.js" "#5703 naming the file past the limit"
if [ "$(calls_in "$JUDGE_LOG")" = 0 ]; then ok; else bad "#5703 readings were paid for on a push the gate could not read whole"; fi
if [ "$(ledger_last 4)" = cantjudge ]; then ok; else bad "#5703 code past the limit was recorded as [$(ledger_last 4)]"; fi

new_log b8
W="$(mk_repo)"; seed_big_code "$W" 20 0
STUB_LOG="$JUDGE_LOG" STUB_OUT="$PASS_JSON" run_hook "$W" "git push"
want_code 0 "#5703 (control) code that fits one reading is allowed"
if [ "$(calls_in "$JUDGE_LOG")" = 1 ] && [ "$(calls_holding "$JUDGE_LOG" "part 1 of ")" = 0 ]; then ok; else bad "#5703 (control) code that fits one reading was read in $(calls_in "$JUDGE_LOG") readings or labelled as a part"; fi
if [ "$(calls_holding "$JUDGE_LOG" "shown whole")" = 1 ]; then ok; else bad "#5703 (control) code that fits one reading is not labelled as shown whole"; fi

{ printf 'LATE_TEST_MARKER\tLATE_CODE_MARKER\t%s\n' "$COVERED_ONE"; printf '%s\t-\t%s\n' "$LATER_CALL" "$COVERED_NONE"; printf 'LATE_CODE_MARKER\t-\t%s\n' "$(block_json "the late field")"; } > "$RULES"
new_log b9
W="$(mk_repo)"; seed_big_code "$W" 80 90
STUB_LOG="$JUDGE_LOG" STUB_RULES="$RULES" STUB_OUT="$PASS_JSON" run_hook "$W" "git push"
want_code 0 "#5703 a change in a later part of the code whose test is in a later part of the tests is read beside it and allowed"
both=0; for f in "$JUDGE_LOG"/call.*; do [ -e "$f" ] && grep -Fq LATE_CODE_MARKER "$f" && grep -Fq LATE_TEST_MARKER "$f" && both=1; done
if [ "$both" = 1 ]; then ok; else bad "#5703 no reading held the late change beside its test"; fi

printf 'COMMIT MESSAGES\t-\tTIMEOUT\n' > "$RULES"
W="$(mk_repo)"; seed_big_code "$W" 80 0
STUB_RULES="$RULES" STUB_OUT="$PASS_JSON" run_hook "$W" "git push"
want_code 2 "#5703 a push every part of whose code timed out in its reading is refused, never allowed unread"
want_err "could not judge this push in full" "#5703 as could not judge, when every reading timed out"
want_err "timed out" "#5703 saying the readings timed out"
want_err "lib/aa-big.js" "#5703 naming the file no reading finished"
if [ "$(ledger_last 4)" = cantjudge ]; then ok; else bad "#5703 every reading timing out was recorded as [$(ledger_last 4)]"; fi

new_log c2
W="$(mk_repo)"; seed_big_code "$W" 80 90
STUB_LOG="$JUDGE_LOG" STUB_OUT="$PASS_JSON" run_hook "$W" "git push"
want_code 0 "#5703 (control) large code beside large tests that every reading passes is allowed"
if [ "$(calls_holding "$JUDGE_LOG" "part 1 of 3: ")" = 1 ] && [ "$(calls_in "$JUDGE_LOG")" = 3 ]; then ok; else bad "#5703 92 KB of changed code beside large tests was not read in three parts of three quarters of a reading: $(calls_in "$JUDGE_LOG") readings"; fi
if [ "$(fields_in "$JUDGE_LOG")" = "$((80 * 1024 / 40))" ]; then ok; else bad "#5703 three parts held $(fields_in "$JUDGE_LOG") of the $((80 * 1024 / 40)) changed lines of code"; fi
big=0; for f in "$JUDGE_LOG"/call.*; do [ "$(wc -c < "$f")" -le 70000 ] || big=1; done
if [ "$big" = 0 ]; then ok; else bad "#5703 a reading of three quarters code was sent more than 70,000 bytes"; fi

new_log c3
BUSY="$TMPROOT/busy.c3"; mkdir -p "$BUSY"; : > "$BUSY.seen"
W="$(mk_repo)"; seed_big_code "$W" 280 0
REQUIRE_TESTS_PARTS_AT_ONCE=2 STUB_BUSY="$BUSY" STUB_LOG="$JUDGE_LOG" STUB_OUT="$PASS_JSON" run_hook "$W" "git push"
want_code 0 "#5703 code read in more parts than are read at once is allowed when every part passes"
if [ "$(calls_in "$JUDGE_LOG")" -ge 5 ]; then ok; else bad "#5703 (control) 280 KB of code was read in $(calls_in "$JUDGE_LOG") readings, too few to need a second wave"; fi
most="$(sort -n "$BUSY.seen" | tail -1)"
if [ "${most:-0}" -ge 1 ] && [ "$most" -le 2 ]; then ok; else bad "#5703 with two readings allowed at once, $most parts of the code were being read at once"; fi
if [ "$(fields_in "$JUDGE_LOG")" = "$((280 * 1024 / 40))" ]; then ok; else bad "#5703 the waves held $(fields_in "$JUDGE_LOG") of the $((280 * 1024 / 40)) changed lines of code"; fi

new_log c4
CLOCK="$TMPROOT/clock.c4"
printf 'COMMIT MESSAGES\t-\tCLOCK=200\n' > "$RULES"
W="$(mk_repo)"; seed_big_code "$W" 280 0
REQUIRE_TESTS_PARTS_AT_ONCE=2 REQUIRE_TESTS_CLOCK_FILE="$CLOCK" STUB_LOG="$JUDGE_LOG" STUB_RULES="$RULES" STUB_OUT="$PASS_JSON" run_hook "$W" "git push"
want_code 2 "#5703 a push is refused when the time runs out before a later wave of its code is read"
want_err "could not judge this push in full" "#5703 as could not judge, a wave unread"
want_err "ran out of time" "#5703 saying the time ran out before the wave"
want_err "parts 3 to " "#5703 naming the parts whose wave never started in one line, not a line for each"
if [ "$(calls_in "$JUDGE_LOG")" = 2 ]; then ok; else bad "#5703 $(calls_in "$JUDGE_LOG") readings were made, though the time ran out in the first wave of two"; fi

{ printf 'LATE_TEST_MARKER\tLATE_CODE_MARKER\t%s\n' "$COVERED_ONE"; printf '%s\t-\t%s\n' "$LATER_CALL" "$COVERED_NONE"; printf 'field\t-\t%s\n' "$(block_json "a field")"; } > "$RULES"
new_log c5
W="$(mk_repo)"; seed_big_code "$W" 200 90
REQUIRE_TESTS_MAX_PARTS=9 STUB_LOG="$JUDGE_LOG" STUB_RULES="$RULES" STUB_OUT="$PASS_JSON" run_hook "$W" "git push"
want_code 2 "#5703 (control) code most of which has no test is refused"
want_err "every byte of it" "#5703 the tests were read to their end beside every part of the code, so the refusal is a finding"
case "$ERR" in *"the gate makes at most"*) bad "#5703 a part of the code was given only a share of the further readings of the tests: [${ERR:0:600}]" ;; *) ok ;; esac

{ printf '%s\tLATE_CODE_MARKER\tTIMEOUT\n' "$LATER_CALL"; printf '%s\t-\t%s\n' "$LATER_CALL" "$COVERED_NONE"; printf 'LATE_CODE_MARKER\t-\t%s\n' "$(block_json "the late field")"; printf 'FIRST_CODE_MARKER\t-\t%s\n' "$(block_json "the first field")"; } > "$RULES"
W="$(mk_repo)"; seed_big_code "$W" 80 90
STUB_RULES="$RULES" STUB_OUT="$PASS_JSON" run_hook "$W" "git push"
want_code 2 "#5703 a push is refused when one part's reading of the rest of the tests stops"
want_err "could not judge this push in full" "#5703 as could not judge, a part's tests not read to their end"
want_err "  - the first field" "#5703 (control) a change that a part read beside every test called untested is listed as having no test"
want_no_err "  - the late field" "#5703 a change called untested by a part that did not read every test beside it is not listed as having no test"
want_err "not judged beside every test change: the late field" "#5703 that change is named as not judged"
want_no_err "The gate made no reading" "#5703 a part that stopped after its first reading finished is not said to have had no reading made of it"
want_err "Judging the parts named above did not finish" "#5703 the refusal says the judging of the part did not finish"

W="$(mk_repo)"
(
  cd "$W" || exit 1
  mkdir -p lib tests
  for n in 01 02 03 04 05 06 07 08 09 10 11 12 13 14 15 16 17 18 19 20 21 22 23 24 25 26 27 28 29 30; do
    python3 -c 'import sys
for i in range(150):
    print("export const many%s_%03d = () => %03d;" % (sys.argv[1], i, i))' "$n" > "lib/many$n.js"
  done
  printf 'test("many", () => { expect(many01_000()).toBe(0); });\n' > tests/many.test.js
  git add lib tests && git commit -qm "thirty files"
) >/dev/null 2>&1
REQUIRE_TESTS_MAX_CODE_PARTS=1 STUB_OUT="$PASS_JSON" run_hook "$W" "git push"
want_code 2 "#5703 (control) thirty files past the limit of parts are refused"
want_err "lib/many12.js" "#5703 the refusal names the first files past the limit"
want_err " more" "#5703 and counts the rest"
case "$ERR" in *"lib/many30.js"*) bad "#5703 a refusal for size names every file past the limit, however many" ;; *) ok ;; esac

seed_untested() {
  (
    cd "$1" || exit 1
    mkdir -p lib
    printf 'A = 1\n' > lib/plain.py
    printf 'def f():\n    """Old words."""\n    return 1\n' > lib/doc.py
    printf 'TEXT = """\n# old\n"""\n' > lib/text.py
    printf 'export const one = () => 1;\n' > lib/calc.js
    printf 'export const page = `\n// shown to the reader\n`;\n' > lib/page.js
    git add lib && git commit -qm "base" && git push -q origin HEAD
  ) >/dev/null 2>&1
}
untested() {
  local w="$1" file="$2" body="$3"
  ( cd "$w" && printf '%s' "$body" > "$file" && git add -- "$file" && git commit -qm "a change with no test" ) >/dev/null 2>&1
}
RULES_E="$TMPROOT/rules.untested"
printf 'lib/calc.js\t-\t%s\nlib/page.js\t-\t%s\nlib/text.py\t-\t%s\n' "$(block_json "the calc file change")" "$(block_json "the page text change")" "$(block_json "the text value change")" > "$RULES_E"

new_log e1
W="$(mk_repo)"; seed_untested "$W"; untested "$W" lib/plain.py $'# why this is one\nA = 1\n'
STUB_LOG="$JUDGE_LOG" STUB_OUT="$(block_json "anything at all")" run_hook "$W" "git push"
want_code 0 "#5703 (control) a python comment added with no test is let through, as before"
if [ "$(calls_in "$JUDGE_LOG")" = 0 ]; then ok; else bad "#5703 (control) a judge was called for a python comment that python's own reader settled"; fi
if [ "$(ledger_last 4)" = docsonly ]; then ok; else bad "#5703 (control) a python comment added with no test was not recorded as docsonly: [$(ledger_last 4)]"; fi
case "$(ledger_last 14)" in *"lib/plain.py"*) ok ;; *) bad "#5703 the docsonly record of a push with no test does not name the file python's own reader settled: [$(ledger_last 14)]" ;; esac

new_log e2
W="$(mk_repo)"; seed_untested "$W"; untested "$W" lib/calc.js $'// why this is one\nexport const one = () => 1;\n'
STUB_LOG="$JUDGE_LOG" STUB_OUT="$PASS_JSON" run_hook "$W" "git push"
want_code 0 "#5703 (control) a javascript comment added with no test, which the reviewer passes, is let through"
if [ "$(calls_holding "$JUDGE_LOG" "why this is one")" -ge 1 ]; then ok; else bad "#5703 a javascript comment change with no test was passed with no reviewer shown it"; fi
if [ -z "$ERR" ]; then ok; else bad "#5703 a comment change with no test that the reviewer passed is not let through in silence: [${ERR:0:300}]"; fi
if [ "$(ledger_last 4)" = pass ]; then ok; else bad "#5703 a javascript comment change the reviewer passed was not recorded as a pass: [$(ledger_last 4)]"; fi
case "$(ledger_last 14)" in *"no test"*) ok ;; *) bad "#5703 the record does not say the push carried no test and was read: [$(ledger_last 14)]" ;; esac

new_log e3
W="$(mk_repo)"; seed_untested "$W"; untested "$W" lib/calc.js $'// why this is one\nexport const one = () => 1;\n'
STUB_LOG="$JUDGE_LOG" STUB_RULES="$RULES_E" STUB_OUT="$PASS_JSON" run_hook "$W" "git push"
want_code 2 "#5703 a javascript comment change with no test is refused when the reviewer finds a change that needs one"
want_err "the calc file change" "#5703 the refusal names what the reviewer found"
want_err "carries no test" "#5703 the refusal says the push carried no test and was read all the same"

new_log e4
W="$(mk_repo)"; seed_untested "$W"; untested "$W" lib/page.js $'export const page = `\n// shown to nobody\n`;\n'
STUB_LOG="$JUDGE_LOG" STUB_RULES="$RULES_E" STUB_OUT="$PASS_JSON" run_hook "$W" "git push"
want_code 2 "#5703 a changed line of a javascript template that looks like a comment is not passed unread"
want_err "the page text change" "#5703 the refusal names the change to the template"
if [ "$(calls_holding "$JUDGE_LOG" "shown to nobody")" -ge 1 ]; then ok; else bad "#5703 no reviewer was shown the changed line of the template"; fi

new_log e5
W="$(mk_repo)"; seed_untested "$W"; untested "$W" lib/doc.py $'def f():\n    """New words."""\n    return 1\n'
STUB_LOG="$JUDGE_LOG" STUB_OUT="$PASS_JSON" run_hook "$W" "git push"
want_code 0 "#5703 (control) a python docstring reworded with no test, which the reviewer passes, is let through"
if [ "$(calls_holding "$JUDGE_LOG" "New words.")" -ge 1 ]; then ok; else bad "#5703 a python docstring change with no test was passed with no reviewer shown it"; fi

new_log e6
W="$(mk_repo)"; seed_untested "$W"; untested "$W" lib/text.py $'TEXT = """\n# new\n"""\n'
STUB_LOG="$JUDGE_LOG" STUB_RULES="$RULES_E" STUB_OUT="$PASS_JSON" run_hook "$W" "git push"
want_code 2 "#5703 a changed hash line inside a python string is not passed unread"
want_err "the text value change" "#5703 the refusal names the change to the string"

new_log e7
W="$(mk_repo)"; seed_untested "$W"; untested "$W" lib/calc.js $'export const one = () => 2;\n'
STUB_LOG="$JUDGE_LOG" STUB_OUT="$PASS_JSON" run_hook "$W" "git push"
want_code 2 "#5703 (control) code changed with no test is still refused"
want_err "adds or modifies no tests" "#5703 (control) and the refusal is the one for a push with no test"
if [ "$(calls_in "$JUDGE_LOG")" = 0 ]; then ok; else bad "#5703 (control) a reviewer was asked about code pushed with no test, which is refused without one"; fi

new_log e8
W="$(mk_repo)"; seed_untested "$W"; untested "$W" lib/calc.js $'// why this is one\nexport const one = () => 1;\n'; untested "$W" lib/page.js $'export const page = `changed`;\n'
STUB_LOG="$JUDGE_LOG" STUB_OUT="$PASS_JSON" run_hook "$W" "git push"
want_code 2 "#5703 (control) a comment change beside a code change, with no test, is still refused"
if [ "$(calls_in "$JUDGE_LOG")" = 0 ]; then ok; else bad "#5703 (control) a reviewer was asked about a push with code and no test"; fi

new_log e9
W="$(mk_repo)"; seed_untested "$W"; untested "$W" lib/calc.js $'// why this is one\nexport const one = () => 1;\n'; untested "$W" lib/plain.py $'# settled by python\nA = 1\n'
STUB_LOG="$JUDGE_LOG" STUB_OUT="$PASS_JSON" run_hook "$W" "git push"
want_code 0 "#5703 (control) a python comment and a javascript comment added with no test are let through"
if [ "$(calls_holding "$JUDGE_LOG" "why this is one")" -ge 1 ]; then ok; else bad "#5703 the javascript comment beside a python one was passed with no reviewer shown it"; fi
if [ "$(calls_holding "$JUDGE_LOG" "settled by python")" = 0 ]; then ok; else bad "#5703 the python comment that python's own reader settled was shown to the reviewer"; fi

new_log e10
W="$(mk_repo)"; seed_untested "$W"; untested "$W" lib/calc.js $'// why this is one\nexport const one = () => 1;\n'
STUB_LOG="$JUDGE_LOG" STUB_OUT="" run_hook "$W" "git push"
want_code 2 "#5703 a javascript comment change with no test is refused when the reviewer answers nothing, never let through unread"
want_err "could not judge this push" "#5703 as could not judge"
want_err "carries no test" "#5703 saying the push carried no test"
want_err "send the same push again" "#5703 with the remedy a code push that could not be judged is given"
want_no_err "how busy the Mac is" "#5703 the advice does not blame how busy the Mac is when the reviewer gave no answer"
want_err "a comment or documentation" "#5703 the override asks that a person read the push and every change be a comment or documentation"
want_no_err "IS tested" "#5703 the override of a push with no test asks that every change is tested, which it cannot be"
if [ "$(ledger_last 4)" = cantjudge ]; then ok; else bad "#5703 a comment change with no test that no reviewer read was recorded as [$(ledger_last 4)]"; fi

printf 'lib/calc.js\t-\tFAIL\n' > "$TMPROOT/rules.fail"
printf 'lib/calc.js\t-\tTIMEOUT\n' > "$TMPROOT/rules.timeout"
W="$(mk_repo)"; seed_untested "$W"; untested "$W" lib/calc.js $'// why this is one\nexport const one = () => 1;\n'
STUB_RULES="$TMPROOT/rules.fail" STUB_OUT="$PASS_JSON" run_hook "$W" "git push"
want_code 2 "#5703 a comment change with no test is refused when the reading fails"
want_err "could not judge this push" "#5703 as could not judge, the reading having failed"

W="$(mk_repo)"; seed_untested "$W"; untested "$W" lib/calc.js $'// why this is one\nexport const one = () => 1;\n'
STUB_RULES="$TMPROOT/rules.timeout" STUB_OUT="$PASS_JSON" run_hook "$W" "git push"
want_code 2 "#5703 a comment change with no test is refused when the reading runs its whole time"
want_err "timed out" "#5703 saying the reading timed out"

CODEFAIL="$TMPROOT/codefail"; mkdir -p "$CODEFAIL"
cat > "$CODEFAIL/git" <<CODEFAIL_EOF
#!/usr/bin/env bash
seen_diff=0
for a in "\$@"; do
  [ "\$a" = diff ] && seen_diff=1
  [ "\$seen_diff" = 1 ] && [ "\$a" = . ] && exit 128
done
exec "$REAL_GIT" "\$@"
CODEFAIL_EOF
chmod +x "$CODEFAIL/git"
W="$(mk_repo)"; seed_untested "$W"; untested "$W" lib/calc.js $'// why this is one\nexport const one = () => 1;\n'
STUB_OUT="$PASS_JSON" run_hook "$W" "git push" "$CODEFAIL:$PATH_STUB"
want_code 2 "#5703 a comment change with no test is refused when git cannot show its diff to the reviewer"
want_err "could not read the diff of the code" "#5703 saying git could not show the diff"
W="$(mk_repo)"; seed_base "$W"; change_calc "$W"
( cd "$W" && git commit -qm "add two, with its test" ) >/dev/null 2>&1
STUB_OUT="$PASS_JSON" run_hook "$W" "git push" "$CODEFAIL:$PATH_STUB"
if [ "$CODE" = 0 ] && case "$OUT" in *"could not read the diff of the code"*) true ;; *) false ;; esac; then ok; else bad "#5703 (control) a push with tests whose code git could not show is not let through with the notice, as before: exit $CODE [${OUT:0:300}${ERR:0:300}]"; fi

W="$(mk_repo)"; seed_untested "$W"
( cd "$W" && python3 -c 'print("export const one = () => 1;")
for i in range(2400):
    print("// a long note about the one function, line %05d" % i)' > lib/calc.js && git add lib/calc.js && git commit -qm "a long note with no test" ) >/dev/null 2>&1
STUB_RULES="$TMPROOT/rules.fail" STUB_OUT="$PASS_JSON" run_hook "$W" "git push"
want_code 2 "#5703 a long comment change with no test, read in parts, is refused when every part's reading fails"
want_err "could not judge this push" "#5703 as could not judge, every part having failed"
want_no_err "IS tested" "#5703 the override of a long comment push with no test, read in parts, asks that every change is tested"
want_err "a comment or documentation" "#5703 the override of a long comment push read in parts asks that every change be a comment or documentation"

new_log e17
W="$(mk_repo)"; seed_untested "$W"
(
  cd "$W" || exit 1
  git checkout -qb feat
  mkdir -p tests
  printf 'test("one", () => { expect(one()).toBe(1); });\n' > tests/calc.test.js
  git add tests/calc.test.js && git commit -qm "a test, pushed earlier" && git push -qu origin feat
) >/dev/null 2>&1
untested "$W" lib/calc.js $'// why this is one\nexport const one = () => 1;\n'
STUB_OUT="" run_hook "$W" "git push"
if [ "$CODE" = 0 ] && case "$OUT" in *"TEST GATE DID NOT RUN (judge unreachable"*) true ;; *) false ;; esac; then ok; else bad "#5703 (control) a comment change on a branch whose tests were pushed earlier, with no reviewer answering, is not let through with the notice as a push with tests is: exit $CODE"; fi

new_log e11
W="$(mk_repo)"; seed_untested "$W"
(
  cd "$W" || exit 1
  git checkout -qb feat
  mkdir -p tests
  printf 'test("one", () => { expect(one()).toBe(1); });\n' > tests/calc.test.js
  git add tests/calc.test.js && git commit -qm "a test, pushed earlier" && git push -qu origin feat
) >/dev/null 2>&1
untested "$W" lib/calc.js $'// why this is one\nexport const one = () => 1;\n'
STUB_LOG="$JUDGE_LOG" STUB_RULES="$RULES_E" STUB_OUT="$PASS_JSON" run_hook "$W" "git push"
want_code 2 "#5703 a javascript comment change on a branch whose tests were pushed earlier is read, not passed unread"
want_err "the calc file change" "#5703 the refusal names what the reviewer found in it"

counts_characters() {
  [ "$(LC_ALL="$1" bash -c 'x="$(printf "\342\200\242")"; printf %s "${#x}"' 2>/dev/null)" = 1 ]
}
if counts_characters no_SUCH.UTF-8; then bad "#5703 a locale this machine does not have was taken as one that counts characters"; else ok; fi
WIDE=""
if . "$DIR/lib/test_bad_byte_locale.sh" 2>/dev/null; then
  WIDE="$(bad_byte_locale)" || WIDE=""
else
  bad "lib/test_bad_byte_locale.sh is missing, so the row for code counted in characters and cut in bytes has no locale to run under"
fi
if [ -n "$WIDE" ] && counts_characters "$WIDE"; then ok; else echo "SUITE-PART-UNMEASURED #5703 code counted in characters and cut in bytes: under the locale lib/test_bad_byte_locale.sh names for this machine (${WIDE:-none}) bash does not count a character of three bytes as one, so the row cannot run"; WIDE=""; fi

new_log d1
W="$(mk_repo)"; on_feat "$W"
(
  cd "$W" || exit 1
  mkdir -p lib tests
  python3 -c 'out = open("lib/aa-wide.js", "w", encoding="utf-8")
out.write("export const firstField = () => 0; // FIRST_CODE_MARKER\n")
for i in range(700):
    out.write("export const wide%05d = () => \"%s\";\n" % (i, "\u2022" * 12))
out.write("export const lateField = () => 1; // LATE_CODE_MARKER\n")
out.close()'
  python3 -c 'for i in range(480):
    print("test(\"case %05d\", () => { expect(pad(%05d)).toBe(%05d); });" % (i, i, i))' > tests/wide.test.js
  git add lib/aa-wide.js tests/wide.test.js
  git commit -qm "code holding characters of three bytes, with its tests"
) >/dev/null 2>&1
if [ -n "$WIDE" ]; then
  LC_ALL="$WIDE" STUB_LOG="$JUDGE_LOG" STUB_OUT="$PASS_JSON" run_hook "$W" "git push"
  want_code 0 "#5703 (control) code holding characters of three bytes that every reading passes is allowed"
  if [ "$(calls_holding "$JUDGE_LOG" FIRST_CODE_MARKER)" -ge 1 ]; then ok; else bad "#5703 (control) no reading held the start of the code of three byte characters"; fi
  if [ "$(calls_holding "$JUDGE_LOG" LATE_CODE_MARKER)" -ge 1 ]; then ok; else bad "#5703 the end of code holding characters of three bytes was shown to no reading: its length was counted in characters and cut in bytes"; fi
  wide="$(cat "$JUDGE_LOG"/call.* 2>/dev/null | grep -o 'wide[0-9][0-9][0-9][0-9][0-9] = ' | sort -u | wc -l | tr -d ' ')"
  if [ "$wide" = 700 ]; then ok; else bad "#5703 the readings held $wide of the 700 changed lines of three byte characters"; fi
fi

removal yes "python: a comment removed from a file whose path holds a space" "my limit.py" $'# stale\nLIMIT = 3\n' $'LIMIT = 3\n'
change yes "python: a comment added to a file whose path holds a space" "my notes.py" $'A = 1\n' $'# new\nA = 1\n'
spaced="$(printf 'diff --git a/my limit.py b/my limit.py\n--- a/my limit.py\t\n+++ b/my limit.py\t\n@@ -1,2 +1,1 @@\n-# stale\n A = 1\n' | python3 "$READER" candidates 2>/dev/null)"
if [ "$spaced" = "my limit.py" ]; then ok; else bad "reader: a python file whose path holds a space is offered under another name, or not at all: [$spaced]"; fi

printf 'my limit.py\t-\t%s\n' "$(block_json "the limit file change")" > "$RULES"
W="$(mk_repo)"; seed_base "$W"
( cd "$W" && printf '# stale line one\nLIMIT = 3\n' > "lib/my limit.py" && git add "lib/my limit.py" && git commit -qm "a file whose name holds a space" && git push -q origin HEAD ) >/dev/null 2>&1
change_calc "$W"
( cd "$W" && printf 'LIMIT = 3\n' > "lib/my limit.py" && git add "lib/my limit.py" && git commit -qm "add two and drop a stale note" ) >/dev/null 2>&1
STUB_RULES="$RULES" STUB_OUT="$PASS_JSON" run_hook "$W" "git push"
want_code 0 "#5703 a comment removal in a python file whose path holds a space is left out like any other"
case "$(ledger_last 14)" in *"lib/my limit.py"*) ok ;; *) bad "#5703 the record does not name the file with a space in its path as left out: [$(ledger_last 14)]" ;; esac

new_log f3
W="$(mk_repo)"
(
  cd "$W" || exit 1
  mkdir -p aaa lib tests
  python3 -c 'for i in range(80 * 1024 // 40):
    print("guide line %05d of the long document xx" % i)' > aaa/guide.md
  printf 'export const zz = () => 1; // ZZ_SPACED_MARKER\n' > "lib/z z.js"
  printf 'test("zz", () => { expect(zz()).toBe(1); });\n' > tests/zz.test.js
  git add aaa lib tests
  git commit -qm "a long guide and a small change in a file whose name holds a space"
) >/dev/null 2>&1
STUB_LOG="$JUDGE_LOG" STUB_OUT="$PASS_JSON" run_hook "$W" "git push"
want_code 0 "#5703 (control) a long document beside a source file whose path holds a space is read and allowed"
first_part=""; for f in "$JUDGE_LOG"/call.*; do [ -e "$f" ] && grep -Fq "part 1 of " "$f" && first_part="$f"; done
if [ -n "$first_part" ] && grep -Fq ZZ_SPACED_MARKER "$first_part"; then ok; else bad "#5703 a source file whose path holds a space was ordered with the documents, after the long one, not first"; fi

new_log f4
W="$(mk_repo)"
(
  cd "$W" || exit 1
  mkdir -p lib tests
  python3 -c 'for i in range(6000):
    print("export const kept%05d = () => %05d;" % (i, i))' > "lib/old name.js"
  git add lib && git commit -qm "base" && git push -q origin HEAD
  git mv "lib/old name.js" "lib/new name.js"
  python3 -c 'for i in range(6000):
    print("export const %s%05d = () => %05d;" % ("moved" if i % 3 == 0 else "kept", i, i))' > "lib/new name.js"
  printf 'test("moved", () => { expect(moved00000()).toBe(0); });\n' > tests/name.test.js
  git add lib tests && git commit -qm "rename and change a file whose name holds a space"
) >/dev/null 2>&1
STUB_LOG="$JUDGE_LOG" STUB_OUT="$PASS_JSON" run_hook "$W" "git push"
want_code 0 "#5703 (control) a renamed file whose path holds a space, read in parts, is allowed when every part passes"
first_part=""; for f in "$JUDGE_LOG"/call.*; do [ -e "$f" ] && grep -Fq "part 1 of " "$f" && first_part="$f"; done
if [ -n "$first_part" ] && grep -Fq "rename to lib/new name.js" "$first_part"; then ok; else bad "#5703 (control) the renamed file was not read in parts as a rename, so the row after this one proves nothing"; fi
listed=""; [ -z "$first_part" ] || listed="$(awk '/^SOURCE FILES CHANGED IN THIS PUSH:/ { getline; print; exit }' "$first_part")"
if [ "$listed" = "  - lib/new name.js" ]; then ok; else bad "#5703 the part that holds a renamed file whose path holds a space does not list it as its source file: [$listed]"; fi
if [ -n "$first_part" ] && grep -Fq "holds changes to lib/new name.js." "$first_part"; then ok; else bad "#5703 the part that holds a renamed file whose path holds a space names it by its last word"; fi

TEXTCONV="$TMPROOT/only-comments"; printf '#!/bin/sh\ngrep "^#" "$1"\nexit 0\n' > "$TEXTCONV"; chmod +x "$TEXTCONV"
printf 'LIMIT = 4\t-\t%s\n' "$(block_json "the limit value")" > "$RULES"
W="$(mk_repo)"; seed_base "$W"
( cd "$W" && printf '*.py diff=hide\n' > .gitattributes && git config diff.hide.textconv "$TEXTCONV" && git add .gitattributes && git commit -qm "attributes" && git push -q origin HEAD ) >/dev/null 2>&1
change_calc "$W"
( cd "$W" && printf '# stale line one\nLIMIT = 4\n' > lib/limit.py && git add lib/limit.py && git commit -qm "add two and raise the limit" ) >/dev/null 2>&1
if [ "$(git -C "$W" diff HEAD~1 HEAD -- lib/limit.py | grep -c 'LIMIT')" = 0 ]; then ok; else bad "#5703 (control) the repository's own diff of the python file shows the code line, so its textconv program was not in force and the row after this one proves nothing"; fi
STUB_RULES="$RULES" STUB_OUT="$PASS_JSON" run_hook "$W" "git push"
want_code 2 "#5703 a code change that a textconv program of the repository shows as a comment removal is still judged"
want_err "the limit value" "#5703 the refusal names the code change the textconv program hid"

new_log f5
W="$(mk_repo)"; seed_untested "$W"
( cd "$W" && printf '*.js -diff\n' > .gitattributes && git add .gitattributes && git commit -qm "attributes" && git push -q origin HEAD ) >/dev/null 2>&1
(
  cd "$W" || exit 1
  git checkout -qb feat
  mkdir -p tests
  printf 'test("two", () => { expect(two()).toBe(2); });\n' > tests/calc.test.js
  git add tests/calc.test.js && git commit -qm "a test, pushed earlier" && git push -qu origin feat
) >/dev/null 2>&1
untested "$W" lib/calc.js $'export const one = () => 1;\nexport const two = () => 2;\n'
if [ "$(git -C "$W" diff HEAD~1 HEAD -- lib/calc.js | grep -c 'Binary files')" = 1 ]; then ok; else bad "#5703 (control) the repository's own diff does not call the javascript file binary, so the rows after this one prove nothing"; fi
STUB_LOG="$JUDGE_LOG" STUB_OUT="$PASS_JSON" run_hook "$W" "git push"
want_code 0 "#5703 (control) a tested change in a file the repository's attributes call binary is allowed when the reviewer passes it"
if [ "$(calls_holding "$JUDGE_LOG" "export const two = () => 2;")" -ge 1 ]; then ok; else bad "#5703 code in a file the repository's attributes call binary was shown to no reviewer"; fi
if [ "$(calls_holding "$JUDGE_LOG" "expect(two()).toBe(2)")" -ge 1 ]; then ok; else bad "#5703 a test pushed earlier, in a file the repository's attributes call binary, was shown to no reviewer"; fi

EXTDIFF="$TMPROOT/shows-nothing"; printf '#!/bin/sh\nexit 0\n' > "$EXTDIFF"; chmod +x "$EXTDIFF"
printf 'lib/calc.js\t-\t%s\n' "$(block_json "the two function")" > "$RULES"
W="$(mk_repo)"; seed_base "$W"; change_calc "$W"
( cd "$W" && git config diff.external "$EXTDIFF" && git commit -qm "add two, with its test" ) >/dev/null 2>&1
if [ -z "$(git -C "$W" diff HEAD~1 HEAD -- lib/calc.js)" ]; then ok; else bad "#5703 (control) the repository's own diff shows the change, so its external diff program was not in force and the row after this one proves nothing"; fi
STUB_RULES="$RULES" STUB_OUT="$PASS_JSON" run_hook "$W" "git push"
want_code 2 "#5703 a push is still judged where the repository names an external diff program that shows nothing"
want_err "the two function" "#5703 the refusal names the change the external diff program hid"

printf 'lib/limit.py\t-\t%s\n' "$(block_json "the limit file change")" > "$RULES"
PYFAIL="$TMPROOT/pyfail"; mkdir -p "$PYFAIL"
REAL_PY="$(PATH="$PATH_NOCLAUDE" command -v python3)"
py_failing() {
  printf '#!/usr/bin/env bash\ncase "$*" in *"%s"*) exit 3 ;; esac\nexec "%s" "$@"\n' "$1" "$REAL_PY" > "$PYFAIL/python3"
  chmod +x "$PYFAIL/python3"
}
comment_push() {
  W="$(mk_repo)"; seed_base "$W"; change_calc "$W"
  ( cd "$W" && printf 'LIMIT = 3\n' > lib/limit.py && git add lib/limit.py && git commit -qm "add two and drop a stale note" ) >/dev/null 2>&1
}
py_failing "comment-removals.py candidates"
comment_push
STUB_RULES="$RULES" STUB_OUT="$PASS_JSON" run_hook "$W" "git push" "$PYFAIL:$PATH_STUB"
want_code 2 "#5703 (control) a comment removal is judged as code when the reader of comment changes cannot be started"
want_err "could not check which files only remove comment or blank lines" "#5703 the refusal says the search for comment removals failed"
want_err "lib/comment-removals.py" "#5703 and names the reader that failed"
py_failing "comment-removals.py check "
comment_push
STUB_RULES="$RULES" STUB_OUT="$PASS_JSON" run_hook "$W" "git push" "$PYFAIL:$PATH_STUB"
want_code 2 "#5703 (control) a comment removal is judged as code when the reader fails on its file"
want_err "could not check whether lib/limit.py only removes comment" "#5703 the refusal says the reader failed on the file"
want_err "lib/comment-removals.py" "#5703 and names the reader that failed on it"
EVERYFAIL="$TMPROOT/everyfail"; mkdir -p "$EVERYFAIL"
cat > "$EVERYFAIL/git" <<EVERYFAIL_EOF
#!/usr/bin/env bash
literal=0; whole=0
for a in "\$@"; do case "\$a" in ":(literal)"*) literal=1 ;; -U1000000) whole=1 ;; esac; done
[ "\$literal" = 1 ] && [ "\$whole" = 0 ] && exit 128
exec "$REAL_GIT" "\$@"
EVERYFAIL_EOF
chmod +x "$EVERYFAIL/git"
comment_push
STUB_RULES="$RULES" STUB_OUT="$PASS_JSON" run_hook "$W" "git push" "$EVERYFAIL:$PATH_STUB"
want_code 2 "#5703 (control) a comment removal is judged as code when git cannot show the diff the search reads"
want_err "could not check which files only remove comment or blank lines" "#5703 the refusal says git failed the search for comment removals"
want_err "git failed reading" "#5703 and says it was git that failed"

W="$(mk_repo)"; seed_untested "$W"
( cd "$W" && python3 -c 'print("export const one = () => 1;")
for i in range(2400):
    print("// a long note about the one function, line %05d" % i)' > lib/calc.js && git add lib/calc.js && git commit -qm "a long note with no test" ) >/dev/null 2>&1
REQUIRE_TESTS_MAX_CODE_PARTS=1 STUB_OUT="$PASS_JSON" run_hook "$W" "git push"
want_code 2 "#5703 (control) a long comment change with no test that needs more parts than the gate reads is refused"
case "$(ledger_last 14)" in *"no test in the push"*) ok ;; *) bad "#5703 (control) the record of a comment push refused for size does not say it carried no test: [$(ledger_last 14)]" ;; esac
case "$(ledger_last 14)" in *"was sent to the reviewer"*) bad "#5703 the record says a push was sent to the reviewer when the gate made no reading of it: [$(ledger_last 14)]" ;; *) ok ;; esac

W="$(mk_repo)"; seed_untested "$W"; untested "$W" lib/calc.js $'// why this is one\nexport const one = () => 1;\n'
STUB_OUT='{"result":"no verdict here"}' run_hook "$W" "git push"
want_code 2 "#5703 (control) a comment change with no test is refused when the reviewer's answer cannot be read"
want_err "not readable JSON" "#5703 the refusal gives the reason the reading failed"
want_no_err "never answered" "#5703 a reviewer whose answer could not be read is not said to have never answered"

{ printf '%s\t-\t%s\n' "$LATER_CALL" "$COVERED_NONE"; printf 'LATE_CODE_MARKER\t-\t%s\n' "$(block_json "the late field")"; } > "$RULES"
W="$(mk_repo)"; seed_big_code "$W" 80 300
REQUIRE_TESTS_MAX_PARTS=1 STUB_RULES="$RULES" STUB_OUT="$PASS_JSON" run_hook "$W" "git push"
want_code 2 "#5703 (control) tests past the readings the gate makes beside one part of the code are refused"
want_err "the gate makes at most 2 beside one part of the code" "#5703 the limit on readings of the tests is said as one for each part of the code"
want_no_err "at most 2 for one push" "#5703 the limit on readings of the tests beside a part is not said as one for the whole push"
want_no_err "pushed earlier are read with every push" "#5703 (control) a push that carries its own tests is not told about tests pushed earlier"

{ printf '%s\t-\t%s\n' "$LATER_CALL" "$COVERED_NONE"; printf 'FIRST_CODE_MARKER\t-\t%s\n' "$(block_json "the first field")"; printf 'LATE_CODE_MARKER\t-\t%s\n' "$(block_json "the late field")"; } > "$RULES"
W="$(mk_repo)"; seed_big_code "$W" 80 0
(
  cd "$W" || exit 1
  python3 -c '
for n in range(1, 21):
    with open("tests/t%02d.test.js" % n, "w") as f:
        for i in range(16 * 1024 // 64):
            f.write("test(\"file %02d case %05d\", () => { expect(pad(%05d)).toBe(%05d); });\n" % (n, i, i, i))'
  git add tests && git commit -qm "twenty more test files"
) >/dev/null 2>&1
REQUIRE_TESTS_MAX_PARTS=1 STUB_RULES="$RULES" STUB_OUT="$PASS_JSON" run_hook "$W" "git push"
want_code 2 "#5703 (control) two parts of code that both stop at the limit on readings of the tests are refused"
want_err "part 1 of " "#5703 (control) the first part is named as stopped"
want_err "part 3 of 3" "#5703 (control) the last part is named as stopped"
said="$(printf '%s\n' "$ERR" | grep -c "not shown in full to a reading")"
if [ "$said" = 1 ]; then ok; else bad "#5703 the test files no reading showed in full are listed $said times in one refusal, where once says it"; fi
want_err "tests/t" "#5703 (control) the refusal names test files no reading showed in full"
want_no_err "tests/t20.test.js" "#5703 the refusal names every test file no reading showed in full, however many"
case "$(printf '%s\n' "$ERR" | grep "not shown in full to a reading")" in *" more"*) ok ;; *) bad "#5703 the refusal does not count the test files it leaves unnamed" ;; esac

new_log g1
W="$(mk_repo)"; seed_big_code "$W" 80 0
(
  cd "$W" || exit 1
  python3 -c '
for n in range(1, 15):
    with open("tests/my t%02d.test.js" % n, "w") as f:
        for i in range(16 * 1024 // 64):
            f.write("test(\"file %02d case %05d\", () => { expect(pad(%05d)).toBe(%05d); });\n" % (n, i, i, i))'
  git add tests && git commit -qm "fourteen more test files, a space in each name"
) >/dev/null 2>&1
REQUIRE_TESTS_MAX_PARTS=1 STUB_LOG="$JUDGE_LOG" STUB_RULES="$RULES" STUB_OUT="$PASS_JSON" run_hook "$W" "git push"
want_code 2 "#5703 (control) parts of code that stop at the limit on readings of tests whose names hold a space are refused"
spaced="$(printf '%s\n' "$ERR" | grep "not shown in full to a reading")"
case "$spaced" in *".test.js tests/my t"*) ok ;; *) bad "#5703 a test file whose name holds a space is not named whole among those no reading showed in full: [$spaced]" ;; esac
spaced_names="$(printf '%s\n' "$spaced" | grep -o "tests/my t[0-9][0-9]\.test\.js" | sort -u | grep -c "")"
spaced_more="$(printf '%s\n' "$spaced" | sed -n 's/.* and \([0-9][0-9]*\) more$/\1/p')"
if [ "$spaced_names" = 12 ] && [ "$(( spaced_names + ${spaced_more:-0} ))" -le 14 ]; then ok; else bad "#5703 test files whose names hold a space are counted as more than one each: $spaced_names named whole and ${spaced_more:-0} more, of 14 such files: [$spaced]"; fi
cut_label="$(cat "$JUDGE_LOG"/call.* 2>/dev/null | grep "not shown at all:")"
case "$cut_label" in *"not shown at all:"*) ok ;; *) bad "#5703 (control) no reading was told which test files were cut, so the row after this one proves nothing" ;; esac
case "$cut_label" in *"tests/my t"[0-9][0-9]".test.js"*) ok ;; *) bad "#5703 a reading is told a cut test file whose name holds a space by its last word: [${cut_label:0:400}]" ;; esac

new_log g2
W="$(mk_repo)"
(
  cd "$W" || exit 1
  mkdir -p lib tests assets
  printf 'export const add = (a, b) => a + b;\n' > lib/calc.js
  printf 'test("add", () => { expect(add(1, 2)).toBe(3); });\n' > tests/calc.test.js
  for n in a.PNG b.webp c.ico d.heic e.JPG f.Gif g.JPEG h.WEBP i.png; do printf 'IMAGE_BYTES_MARKER %s\0\n' "$n" > "assets/$n"; done
  printf 'OTHER_BYTES_MARKER\0\n' > assets/blob.bin
  git add lib tests assets && git commit -qm "code, its test, images and another binary file"
) >/dev/null 2>&1
STUB_LOG="$JUDGE_LOG" STUB_OUT="$PASS_JSON" run_hook "$W" "git push"
want_code 0 "#5703 (control) a tested change beside images is allowed when the reviewer passes it"
if [ "$(calls_holding "$JUDGE_LOG" "OTHER_BYTES_MARKER")" -ge 1 ]; then ok; else bad "#5703 (control) a binary file that is no image was shown to no reviewer, so the row after this one proves nothing"; fi
images_shown="$(cat "$JUDGE_LOG"/call.* 2>/dev/null | LC_ALL=C grep -a -o "IMAGE_BYTES_MARKER [a-zA-Z.]*" | sort -u | tr '\n' ' ')"
if [ -z "$images_shown" ]; then ok; else bad "#5703 the bytes of an image were shown to a reviewer: [$images_shown]"; fi
for n in a.PNG b.webp c.ico d.heic e.JPG f.Gif g.JPEG h.WEBP i.png; do
  if [ "$(calls_holding "$JUDGE_LOG" "assets/$n (never shown: a generated, lock or image file)")" -ge 1 ]; then ok; else bad "#5703 the list of paths does not mark the image assets/$n as never shown"; fi
done

shape_n=0
SHAPE_RULES="$TMPROOT/shape-rules"
printf 'lib/limit.py\t-\t%s\n' "$(block_json "the limit file change")" > "$SHAPE_RULES"
shape_case() {
  local how="$1" key="$2" value="$3" from="${4:-}" push="git push" said shown files="lib/calc.js lib/extra.js tests/calc.test.js"
  said="with $key set to $value in the repository and the change $how${from:+, the push sent from $from/}"
  shape_n=$((shape_n + 1))
  new_log "h$shape_n"
  W="$(mk_repo)"; seed_base "$W"
  ( cd "$W" && printf 'A = 1\n\n# stale line one\nLIMIT = 3\n' > lib/limit.py && printf 'tests/*\n' > order.txt && git add lib/limit.py order.txt && git commit -qm "a limit with a blank line above its note" && git push -q origin HEAD && git config "$key" "$value" ) >/dev/null 2>&1
  if [ "$(git -C "$W" config --get "$key")" = "$value" ]; then ok; else bad "#5703 (control) $key could not be set in the scratch repository, so the rows after this one prove nothing"; fi
  change_calc "$W"
  ( cd "$W" && printf 'A = 1\n\nLIMIT = 3\n' > lib/limit.py && printf 'export const extra = () => 3;\n' > lib/extra.js ) >/dev/null 2>&1
  case "$how" in
    committed) ( cd "$W" && git add lib/limit.py lib/extra.js && git commit -qm "add two and drop a stale note" ) >/dev/null 2>&1 ;;
    "not yet committed") push="git add . && git commit -m 'add two and drop a stale note' && git push" ;;
    "taken by commit -am") ( cd "$W" && git reset -q ) >/dev/null 2>&1
      files="lib/calc.js tests/calc.test.js"; push="git commit -am 'add two and drop a stale note' && git push" ;;
    "taken by add -A") ( cd "$W" && git reset -q ) >/dev/null 2>&1
      push="git add -A && git commit -m 'add two and drop a stale note' && git push" ;;
    "named to git add from its folder") ( cd "$W" && git reset -q ) >/dev/null 2>&1
      push="git add calc.js limit.py extra.js ../tests/calc.test.js && git commit -m 'add two and drop a stale note' && git push" ;;
    *) bad "#5703 the suite does not know the route [$how]" ;;
  esac
  STUB_LOG="$JUDGE_LOG" STUB_RULES="$SHAPE_RULES" STUB_OUT="$PASS_JSON" run_hook "$W${from:+/$from}" "$push"
  want_code 0 "#5703 $said, a comment removal in a python file is left out like any other"
  case "$(ledger_last 14)" in *"lib/limit.py"*) ok ;; *) bad "#5703 $said, the record does not name the python file as left out: [$(ledger_last 14)]" ;; esac
  for shown in $files; do
    if [ "$(calls_holding "$JUDGE_LOG" "+++ b/$shown")" -ge 1 ]; then ok; else bad "#5703 $said, no reviewer was shown $shown under the header git writes by default"; fi
  done
  if LC_ALL=C grep -q "$(printf '\033')" "$JUDGE_LOG"/call.* 2>/dev/null; then bad "#5703 $said, a reviewer was shown color codes in the diff"; else ok; fi
}
shape_case committed diff.noprefix true
shape_case committed diff.srcPrefix x/
shape_case committed diff.dstPrefix y/
shape_case committed color.diff always
shape_case committed color.ui always
shape_case committed diff.suppressBlankEmpty true
shape_case committed diff.relative true tests
shape_case "taken by commit -am" diff.relative true tests
shape_case "taken by add -A" diff.relative true tests
shape_case "named to git add from its folder" diff.relative true lib
shape_case "taken by commit -am" diff.relative false tests
shape_case "named to git add from its folder" diff.relative false lib
shape_case "not yet committed" diff.noprefix true
shape_case "not yet committed" diff.mnemonicPrefix true
shape_case "not yet committed" color.diff always
shape_case "not yet committed" diff.suppressBlankEmpty true
shape_case committed diff.mnemonicPrefix true
shape_case committed diff.context 0
shape_case committed diff.interHunkContext 5
shape_case committed diff.algorithm histogram
shape_case committed diff.renames copies
shape_case committed diff.submodule log
shape_case committed diff.orderFile order.txt
shape_case committed diff.ignoreSubmodules all
shape_case committed submodule.recurse true

W="$(mk_repo)"; seed_base "$W"
( cd "$W" && git update-index --add --cacheinfo 160000,1111111111111111111111111111111111111111,lib/sub.js && git commit -qm "a submodule named like a source file" && git push -q origin HEAD && git update-index --cacheinfo 160000,2222222222222222222222222222222222222222,lib/sub.js && git commit -qm "move the submodule" && git config diff.ignoreSubmodules all ) >/dev/null 2>&1
if [ -z "$(git -C "$W" diff --name-only HEAD~1 HEAD 2>&1)" ] && [ "$(git -C "$W" -c diff.ignoreSubmodules=untracked diff --name-only HEAD~1 HEAD 2>&1)" = "lib/sub.js" ]; then ok; else bad "#5703 (control) diff.ignoreSubmodules set to all did not hide the moved submodule from git's own listing in the scratch repository, so the row after this one proves nothing"; fi
run_hook "$W" "git push"
want_code 2 "#5703 with diff.ignoreSubmodules set to all in the repository, a push that only moves a submodule named like a source file is still listed and refused for having no test"

name_n=0
name_case() {
  local setting="$1" how="$2" cafe note said push="git push"
  cafe="$(printf 'lib/caf\303\251.js')"; note="$(printf 'lib/caf\303\251.py')"
  said="a source file whose name holds a letter outside ASCII${setting:+, core.quotePath set to $setting in the repository}, the change $how"
  name_n=$((name_n + 1))
  new_log "n$name_n"
  W="$(mk_repo)"; seed_base "$W"
  ( cd "$W" && printf 'export const cup = () => 1;\n' > "$cafe" && printf '# stale line one\nCUPS = 3\n' > "$note" && git add lib && git commit -qm "a cup" && git push -q origin HEAD ) >/dev/null 2>&1
  if [ -z "$setting" ]; then ok; else
    git -C "$W" config core.quotePath "$setting" >/dev/null 2>&1
    if [ "$(git -C "$W" config --get core.quotePath)" = "$setting" ]; then ok; else bad "#5703 (control) core.quotePath could not be set in the scratch repository, so the rows after this one prove nothing"; fi
  fi
  ( cd "$W" && printf 'export const cup = () => 2;\n' > "$cafe" ) >/dev/null 2>&1
  case "$how" in
    committed) ( cd "$W" && git add lib && git commit -qm "a bigger cup" ) >/dev/null 2>&1 ;;
    "not yet committed") push="git add . && git commit -m 'a bigger cup' && git push" ;;
    *) bad "#5703 the suite does not know the route [$how]" ;;
  esac
  run_hook "$W" "$push"
  want_code 2 "#5703 $said, a push changing only that file is refused as code with no test"
  ( cd "$W" && printf 'test("one", () => { expect(one()).toBe(1); });\ntest("cup", () => { expect(cup()).toBe(2); });\n' > tests/calc.test.js && printf 'CUPS = 3\n' > "$note" ) >/dev/null 2>&1
  [ "$how" != committed ] || ( cd "$W" && git add lib tests && git commit -qm "its test, and a stale note dropped" ) >/dev/null 2>&1
  STUB_LOG="$JUDGE_LOG" STUB_OUT="$PASS_JSON" run_hook "$W" "$push"
  want_code 0 "#5703 $said, the push with its test passes once a reviewer has read it"
  if [ "$(calls_holding "$JUDGE_LOG" "+++ b/$cafe")" -ge 1 ]; then ok; else bad "#5703 $said, no reviewer was shown the file under its own name"; fi
  case "$(ledger_last 14)" in *"$note"*) ok ;; *) bad "#5703 $said, the record does not name the python file of that name as left out for removing only comments: [$(ledger_last 14)]" ;; esac
  new_log "l$name_n"
  W="$(mk_repo)"; seed_base "$W"
  ( cd "$W" && printf 'export const cup = () => 1;\n' > "$cafe" && git add lib && git commit -qm "a cup" && git push -q origin HEAD ) >/dev/null 2>&1
  [ -z "$setting" ] || git -C "$W" config core.quotePath "$setting" >/dev/null 2>&1
  ( cd "$W" && printf 'export const cup = () => 2;\n' > "$cafe" && printf 'test("one", () => { expect(one()).toBe(1); });\ntest("cup", () => { expect(cup()).toBe(2); });\n' > tests/calc.test.js ) >/dev/null 2>&1
  [ "$how" != committed ] || ( cd "$W" && git add lib tests && git commit -qm "a bigger cup and its test" ) >/dev/null 2>&1
  STUB_LOG="$JUDGE_LOG" STUB_OUT="$PASS_JSON" run_hook "$W" "$push"
  want_code 0 "#5703 $said, the push with its test and no file left out passes once a reviewer has read it"
  if [ "$(calls_holding "$JUDGE_LOG" "  - $cafe")" -ge 1 ]; then ok; else bad "#5703 $said, the list of every path a reviewer is given does not name the file as written"; fi
}
name_case "" committed
name_case "" "not yet committed"
name_case true committed
name_case true "not yet committed"

W="$(mk_repo)"; seed_big_code "$W" 80 300
(
  cd "$W" || exit 1
  git checkout -qb feat
  git reset -q --soft HEAD~1
  git reset -q -- lib
  git commit -qm "the tests, pushed earlier" && git push -qu origin feat
  git add lib && git commit -qm "the code"
) >/dev/null 2>&1
REQUIRE_TESTS_MAX_PARTS=1 STUB_RULES="$RULES" STUB_OUT="$PASS_JSON" run_hook "$W" "git push"
want_code 2 "#5703 (control) tests pushed earlier, past the readings the gate makes beside one part of the code, are refused"
want_err "the gate makes at most 2 beside one part of the code" "#5703 (control) for the limit on readings of the tests"
want_err "pushed earlier are read with every push" "#5703 code read in parts is told that tests pushed earlier do not get smaller with a smaller push"

W="$(mk_repo)"
(
  cd "$W" || exit 1
  mkdir -p lib tests
  python3 -c 'for n in range(1, 61):
    with open("lib/small%02d.js" % n, "w") as out:
        for i in range(40):
            out.write("export const small%02d_%03d = () => %03d;\n" % (n, i, i))'
  printf 'test("small", () => { expect(1).toBe(1); });\n' > tests/small.test.js
  git add lib tests && git commit -qm "sixty small files"
) >/dev/null 2>&1
printf 'small01_000 = \t-\tFAIL\n' > "$RULES"
STUB_RULES="$RULES" STUB_OUT="$PASS_JSON" run_hook "$W" "git push"
want_code 2 "#5703 (control) a part of many small files whose reading failed is refused"
want_err "lib/small12.js" "#5703 (control) the refusal names the first files of the part that stopped"
want_err " more)" "#5703 and counts the rest of them"
want_no_err "lib/small13.js" "#5703 a part that stopped names every file it holds, however many"
case "$(ledger_last 14)" in *"lib/small13.js"*) bad "#5703 the record of a part that stopped names every file it holds, however many" ;; *) ok ;; esac

W="$(mk_repo)"
( cd "$W" && mkdir -p lib && printf 'A = 1\n' > lib/a.py && printf 'B = 1\n' > lib/b.py && printf 'C = 1\n' > lib/c.py && git add lib && git commit -qm "base" && git push -q origin HEAD ) >/dev/null 2>&1
( cd "$W" && printf 'A = 2\n' > lib/a.py && printf '# why\nB = 1\n' > lib/b.py && printf '# why\nC = 1\n' > lib/c.py && git add lib && git commit -qm "code and two notes, with no test" ) >/dev/null 2>&1
: > "$PYLOG"
STUB_OUT="$PASS_JSON" run_hook "$W" "git push" "$PYWRAP:$PATH_STUB"
want_code 2 "#5703 (control) python code changed with no test, beside two comment changes, is refused"
want_err "adds or modifies no tests" "#5703 (control) as a push with no test"
asked="$(grep -c 'comment-removals.py check-changes' "$PYLOG")"
if [ "$asked" = 1 ]; then ok; else bad "#5703 a push with no test, already known to hold code, had the comment reader started for $asked of its files where one settles it"; fi
W="$(mk_repo)"
( cd "$W" && mkdir -p lib && printf 'A = 1\n' > lib/a.py && printf 'B = 1\n' > lib/b.py && git add lib && git commit -qm "base" && git push -q origin HEAD ) >/dev/null 2>&1
(
  cd "$W" || exit 1
  git checkout -qb feat
  mkdir -p tests
  printf 'test("a", () => { expect(a()).toBe(2); });\n' > tests/a.test.js
  git add tests/a.test.js && git commit -qm "a test, pushed earlier" && git push -qu origin feat
) >/dev/null 2>&1
( cd "$W" && printf 'A = 2\n' > lib/a.py && printf '# why\nB = 1\n' > lib/b.py && git add lib && git commit -qm "code and a note" ) >/dev/null 2>&1
STUB_OUT="$PASS_JSON" run_hook "$W" "git push"
want_code 0 "#5703 (control) code and a comment change on a branch whose tests were pushed earlier pass when the reviewer passes them"
case "$(ledger_last 14)" in *"lib/b.py"*) ok ;; *) bad "#5703 (control) on a branch whose tests were pushed earlier, a comment change after a code file was not left out: [$(ledger_last 14)]" ;; esac

TIME_LEDGER="$TMPROOT/ledger.time"
CLOCK="$TMPROOT/clock.f13"
printf 'COMMIT MESSAGES\t-\tCLOCK=200\n' > "$RULES"
W="$(mk_repo)"; seed_big_code "$W" 280 0
PUSH_GATE_LEDGER_DIR="$TIME_LEDGER" REQUIRE_TESTS_PARTS_AT_ONCE=2 REQUIRE_TESTS_CLOCK_FILE="$CLOCK" STUB_RULES="$RULES" STUB_OUT="$PASS_JSON" run_hook "$W" "git push"
want_code 2 "#5703 (control) a push whose later wave of code ran out of time is refused"
report="$(python3 "$DIR/lib/push-gate-report.py" --ledger "$TIME_LEDGER/push-gates.tsv" 2>&1)"
case "$report" in *"ran out of time before a verdict 1 times"*) ok ;; *) bad "#5703 the report of the record counts a push whose code parts ran out of time as a block, not as refused for time: [${report:0:600}]" ;; esac
NOTE_LEDGER="$TMPROOT/ledger.time-note"
W="$(mk_repo)"
( cd "$W" && mkdir -p lib && printf '# why the limit\nLIMIT = 3\n' > lib/limit.py && git add lib/limit.py && git commit -qm "base" && git push -q origin HEAD ) >/dev/null 2>&1
( cd "$W" && printf 'LIMIT = 3\n' > lib/limit.py && git add lib/limit.py && git commit -qm "the limit file change" ) >/dev/null 2>&1
seed_big_code "$W" 280 0
PUSH_GATE_LEDGER_DIR="$NOTE_LEDGER" REQUIRE_TESTS_PARTS_AT_ONCE=2 REQUIRE_TESTS_CLOCK_FILE="$TMPROOT/clock.f14" STUB_RULES="$RULES" STUB_OUT="$PASS_JSON" run_hook "$W" "git push"
want_code 2 "#5703 (control) a push with a comment file left out, whose later wave of code ran out of time, is refused"
note_detail="$(tail -n 1 "$NOTE_LEDGER/push-gates.tsv" 2>/dev/null | cut -f 14)"
case "$note_detail" in *"no note on the commit subjects ("*) ok ;; *) bad "#5703 (control) the record of that push does not say the judge was shown no note: [$note_detail]" ;; esac
case "$note_detail" in "ran out of time while"*) ok ;; *) bad "#5703 the record of a refusal for time starts with something other than why, where the judge was shown no note: [$note_detail]" ;; esac
report="$(python3 "$DIR/lib/push-gate-report.py" --ledger "$NOTE_LEDGER/push-gates.tsv" 2>&1)"
case "$report" in *"ran out of time before a verdict 1 times"*) ok ;; *) bad "#5703 the report counts a refusal for time as a block where the judge was shown no note: [${report:0:600}]" ;; esac
FAIL_LEDGER="$TMPROOT/ledger.failed"
printf 'LATE_CODE_MARKER\t-\tFAIL\n' > "$RULES"
W="$(mk_repo)"; seed_big_code "$W" 80 0
PUSH_GATE_LEDGER_DIR="$FAIL_LEDGER" STUB_RULES="$RULES" STUB_OUT="$PASS_JSON" run_hook "$W" "git push"
want_code 2 "#5703 (control) a push with a part whose reading failed is refused"
report="$(python3 "$DIR/lib/push-gate-report.py" --ledger "$FAIL_LEDGER/push-gates.tsv" 2>&1)"
case "$report" in *"ran out of time before a verdict"*) bad "#5703 the report of the record counts a part whose reading failed as refused for time: [${report:0:600}]" ;; *"blocked 1 "*) ok ;; *) bad "#5703 (control) the report of the record does not count the refusal for a failed reading at all: [${report:0:600}]" ;; esac

echo
echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[[ "$fail" -eq 0 ]]
