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
if [ -n "${STUB_RULES:-}" ]; then
  while IFS=$'\t' read -r text also answer; do
    case "$input" in *"$text"*) ;; *) continue ;; esac
    [ "$also" = - ] || case "$input" in *"$also"*) ;; *) continue ;; esac
    case "$answer" in
      FAIL) exit 7 ;;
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
want_code() { if [ "$CODE" = "$1" ]; then ok; else bad "$2: expected exit $1, got $CODE: [$(printf '%s' "$ERR" | head -c 600)]"; fi; }
want_err() { case "$ERR" in *"$1"*) ok ;; *) bad "$2: the refusal does not say [$1]: [$(printf '%s' "$ERR" | head -c 900)]" ;; esac; }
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
removal() {
  local want="$1" shows="$2" name="$3" before="$4" after="$5" got=no
  printf '%s' "$before" > "$UNIT/$name"
  git -C "$UNIT" add -- "$name" >/dev/null 2>&1
  git -C "$UNIT" commit -qm "before" >/dev/null 2>&1
  printf '%s' "$after" > "$UNIT/$name"
  if git -C "$UNIT" diff -U1000000 -- "$name" | python3 "$READER" check "$name" >/dev/null 2>&1; then got=yes; fi
  git -C "$UNIT" add -- "$name" >/dev/null 2>&1
  git -C "$UNIT" commit -qm "after" >/dev/null 2>&1
  if [ "$got" = "$want" ]; then ok; else bad "reader: $shows ($name): expected $want, got $got"; fi
}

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

removal yes "typescript: a line comment removed" a.ts $'// stale\nexport const a = 1;\n' $'export const a = 1;\n'
removal yes "typescript: a whole block comment removed" b.ts $'/**\n * Old words.\n */\nexport const a = 1;\n' $'export const a = 1;\n'
removal yes "typescript: a line inside a block comment removed" c.ts $'/*\n * one\n * two\n */\nexport const a = 1;\n' $'/*\n * one\n */\nexport const a = 1;\n'
removal yes "typescript: a blank line removed" d.ts $'const a = 1;\n\nconst b = 2;\n' $'const a = 1;\nconst b = 2;\n'
removal yes "typescript: a comment after a closed template removed" e.ts $'const s = `one ${a} two`;\n// stale\nconst b = 2;\n' $'const s = `one ${a} two`;\nconst b = 2;\n'
removal no  "typescript: a slash line inside a template" f.ts $'const s = `\n// not a comment\nkept\n`;\n' $'const s = `\nkept\n`;\n'
removal no  "typescript: a blank line inside a template" g.ts $'const s = `one\n\ntwo`;\n' $'const s = `one\ntwo`;\n'
removal no  "typescript: only the opening line of a block comment" h.ts $'/*\n * 2;\n */\nconst a = 1;\n' $' * 2;\n */\nconst a = 1;\n'
removal no  "typescript: a star line that is code" i.ts $'const a = b\n  * 2;\nconst c = 3;\n' $'const a = b\nconst c = 3;\n'
removal no  "typescript: code beside a comment" j.ts $'const a = 1; // note\nconst b = 2;\n' $'const b = 2;\n'
removal no  "typescript: an eslint directive" k.ts $'// eslint-disable-next-line no-console\nconsole.log(1);\n' $'console.log(1);\n'
removal no  "typescript: a ts-expect-error directive" l.ts $'// @ts-expect-error wrong on purpose\nconst a: number = "x";\n' $'const a: number = "x";\n'
removal no  "typescript: a reference directive" m.ts $'/// <reference types="node" />\nconst a = 1;\n' $'const a = 1;\n'
removal no  "typescript: a comment added" n.ts $'const a = 1;\n' $'// new\nconst a = 1;\n'
removal no  "typescript: a comment below a template whose interpolation holds a template" o.ts $'const s = `a ${ xs.map(x => `\n// text\n`) } b`;\nconst c = 1;\n' $'const s = `a ${ xs.map(x => `\n`) } b`;\nconst c = 1;\n'
removal no  "typescript: a comment below a string left open on its line" p.ts $'if (s) /"/.test(s);\n// stale\nconst c = 1;\n' $'if (s) /"/.test(s);\nconst c = 1;\n'
removal yes "typescript: a comment below a regular expression that holds a quote" q.ts $'const re = /"/;\n// stale\nconst c = 1;\n' $'const re = /"/;\nconst c = 1;\n'
removal yes "javascript: a comment above the first tag" a.jsx $'// stale\nexport const A = () => <p>hi</p>;\n' $'export const A = () => <p>hi</p>;\n'
removal no  "javascript: a slash line between tags" b.jsx $'export const A = () => (\n  <pre>\n    // shown on the page\n  </pre>\n);\n' $'export const A = () => (\n  <pre>\n  </pre>\n);\n'
removal no  "javascript: a type annotation in a doc comment" c.js $'/** @type {number} */\nlet a = 1;\n' $'let a = 1;\n'

removal yes "swift: a line comment removed" a.swift $'// stale\nlet a = 1\n' $'let a = 1\n'
removal yes "swift: a nested block comment removed" b.swift $'/* outer /* inner */ still outer */\nlet a = 1\n' $'let a = 1\n'
removal no  "swift: a slash line inside a multi line string" c.swift $'let s = """\n// not a comment\nkept\n"""\n' $'let s = """\nkept\n"""\n'
removal no  "swift: the closing line of a nested block comment" d.swift $'/* outer /* inner */\nlet hidden = 1\n*/\nlet a = 1\n' $'/* outer /* inner */\nlet hidden = 1\nlet a = 1\n'
removal no  "swift: a swiftlint directive" e.swift $'// swiftlint:disable force_cast\nlet a = b as! Int\n' $'let a = b as! Int\n'
removal no  "swift: the tools version line" Package.swift $'// swift-tools-version:5.9\nimport PackageDescription\n' $'import PackageDescription\n'

removal no  "ruby: no reader for the language, so a comment is not taken on trust" a.rb $'# stale\nA = 1\n' $'A = 1\n'
removal no  "elixir: no reader for the language" a.ex $'# stale\ndefmodule A do\nend\n' $'defmodule A do\nend\n'
removal no  "go: no reader for the language" a.go $'// stale\npackage a\n' $'package a\n'

printf 'A = 1\n' > "$UNIT/mode.py"; git -C "$UNIT" add mode.py >/dev/null 2>&1; git -C "$UNIT" commit -qm mode >/dev/null 2>&1
chmod +x "$UNIT/mode.py"
if git -C "$UNIT" diff -U1000000 -- mode.py | python3 "$READER" check mode.py >/dev/null 2>&1; then bad "reader: a mode change with no line removed read as a comment removal"; else ok; fi
git -C "$UNIT" checkout -q -- mode.py >/dev/null 2>&1
if printf '' | python3 "$READER" check a.py >/dev/null 2>&1; then bad "reader: an empty diff read as a comment removal"; else ok; fi
if printf 'diff --git a/a.py b/a.py\n--- a/a.py\n+++ b/a.py\n@@ -4,2 +4,1 @@\n-# stale\n A = 1\n' | python3 "$READER" check a.py >/dev/null 2>&1; then bad "reader: a diff that does not start at the first line read as a comment removal"; else ok; fi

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
case "$(ledger_last 14)" in *"shown to no reading"*) bad "#5703 the record still says code was shown to no reading" ;; *) ok ;; esac
if [ "$(ledger_last 12)" = "$(bytes_in "$JUDGE_LOG")" ]; then ok; else bad "#5703 the record counts $(ledger_last 12) bytes sent, the readings held $(bytes_in "$JUDGE_LOG")"; fi
case "$(cat "$PASSED_REC" 2>/dev/null)" in *$'\tfeat\t'*) ok ;; *) bad "#5703 a pass over code every part of which was read was not written to the record of passed pushes" ;; esac

printf 'LATE_CODE_MARKER\t-\t%s\n' "$(block_json "the late field")" > "$RULES"
W="$(mk_repo)"; seed_big_code "$W" 80 0
STUB_RULES="$RULES" STUB_OUT="$PASS_JSON" run_hook "$W" "git push"
want_code 2 "#5703 an untested change past the first reading of the code is refused"
want_err "have no test covering them" "#5703 as missing a test"
want_err "the late field" "#5703 naming the change"
want_err "every byte of it" "#5703 saying all of the code was read"
want_no_err "shown to no reading" "#5703 no refusal says code was shown to no reading"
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

echo
echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[[ "$fail" -eq 0 ]]
