#!/bin/bash
# The area check's reading of a shell command (claude-config#2142), run against mod-kit's REAL reader
# of what a command writes (payload/mods/mod-kit/hooks/writes.ts commandWrites, where it lives, never
# a copy) and the area check's real rules.ts (shellTargets). The mod's own tests cannot import the
# reader: the mod test runner refuses any import from outside the mod's folder. So they answer with
# the reader's measured answers, and this suite holds those answers to the real reader, so a change to
# it that the area check misreads turns red here (L48, L58).
#   - A file a command names is judged as that file: sed -i, truncate, git checkout --, an inline
#     python3 script's own target, a heredoc redirect. A write reaching a whole folder (a find -exec
#     over it) keeps `tree`, which the area check reads to judge every file there it could hold.
#   - A write whose file cannot be named is unread, with why: a name built from a variable, a pattern
#     (with the folder it is matched in), git reaching a whole folder, an inline node script handed a
#     file it writes by position.
#   - A command writing nothing, a removal, and a name that can only be no source file are not judged.
#     A word whose every $ the shell leaves as written holds no value (#2320): it is judged as the
#     file it spells (#2402: "src/big$.ts"), or, holding a pattern character too ("^foo.*bar$"), not
#     at all; one holding a $ the shell expands ("$OUT/big.ts", x$'y', "$(") is still unread.
#   - The known blind spot, measured so it is never claimed away (L460): a program that builds its own
#     file names, or a script run with no arguments, is not marked unread, so it passes unjudged.
#   - A program the reader does not know, which it marks as a run since #3323, is left out: the area
#     check judges each such command as it did before the reader marked them (Dan, 2026-11-21,
#     "Leave the area check out for now (Recommended)"), until gh has a reading of its own (#3412).
#   - Every answer register.test.ts gives in place of the reader (its WRITES) is what the real reader
#     answers for that command in /w/app.
set -u
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$DIR/.." && pwd)"
. "$ROOT/payload/hooks/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?
pass=0; fail=0
check(){   # $1 = name  $2 = "ok" or the evidence of failure
  if [ "$2" = ok ]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1: $2"; fi
}

if ! command -v node >/dev/null 2>&1; then
  echo "FAIL: node is not installed, so the area check's shell reading could not be run"
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
fi

TMP="$(mktemp -d "${TMPDIR:-/tmp}/test-area-check-shell-reader.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
EXPECTED=57

cat >"$TMP/read.mjs" <<'JS'
import { readFileSync } from 'node:fs'
const [writesPath, rulesPath, testPath] = process.argv.slice(2)
const { commandWrites } = await import(writesPath)
const { shellTargets } = await import(rulesPath)
const CWD = '/w/app'
const targets = c => shellTargets(commandWrites(c, CWD, '/Users/dan'), '/Users/dan')
const canon = v => JSON.stringify(v, (k, x) => (x && typeof x === 'object' && !Array.isArray(x) ? Object.fromEntries(Object.entries(x).sort(([a], [b]) => (a < b ? -1 : 1))) : x))
const say = (name, ok, evidence) => console.log(ok ? `PASS\t${name}` : `FAIL\t${name}\t${evidence}`)
let n = 0
const is = (name, c, want) => {
  n++
  const got = targets(c)
  say(name, canon(got) === canon(want), `${c} gave ${canon(got)}`)
}
const unread = (name, c, word, why, folder) => {
  n++
  const got = targets(c)
  const t = got[0] ?? {}
  const ok = got.length === 1 && t.word === word && typeof t.unread === 'string' && t.unread.includes(why) && !('path' in t) && t.folder === folder
  say(name, ok, `${c} gave ${canon(got)}`)
}

is('sed -i names the file it edits', "sed -i '' 's/a/b/' src/lib/slack.ts", [{ word: 'src/lib/slack.ts', path: '/w/app/src/lib/slack.ts' }])
is('truncate names the file it empties', 'truncate -s 0 src/big.ts', [{ word: 'src/big.ts', path: '/w/app/src/big.ts' }])
is('git checkout -- names the file it puts back, judged as that file', 'git checkout -- src/big.ts', [{ word: 'src/big.ts', path: '/w/app/src/big.ts', tree: true }])
is("an inline python3 script's own target is judged", `python3 -c "open('/w/app/src/lib/slack.ts', 'w').write('x')"`, [{ word: '/w/app/src/lib/slack.ts', path: '/w/app/src/lib/slack.ts' }])
is('a heredoc redirect names its file', "cat > src/big.ts <<'EOF'\nx\nEOF", [{ word: 'src/big.ts', path: '/w/app/src/big.ts' }])
is('a find -exec edit over a folder is a write reaching every file under it, so each held one there is judged', "find src -name '*.ts' -exec sed -i '' 's/a/b/' {} +", [{ word: 'src', path: '/w/app/src', tree: true }])
unread('a name built from a variable is unread', 'echo hi > "$OUT/big.ts"', '$OUT/big.ts', 'built as the command runs', undefined)
unread('a pattern is unread, with the folder it is matched in', "perl -pi -e 's/a/b/' src/*.ts", 'src/*.ts', 'a pattern', '/w/app/src')
unread('git reaching a whole folder is unread', 'git restore .', '.', 'reaches a whole folder', undefined)
unread('an inline node script handed a file by position is unread', `node -e "require('fs').writeFileSync(process.argv[1], 'x')" src/big.ts`, "node -e require('fs').writeFileSync(process.argv[1], 'x') src/big.ts", 'writes files its words do not name', '/w/app')
is('a name that can only be no source file is not judged', 'echo x > "$OUT/log.txt"', [])
is('a command writing nothing is not judged', 'npm test', [])
is('a removal adds no lines, so it is not judged', 'rm src/big.ts', [])
is('known blind spot: a script run with no arguments that builds its own file names passes unjudged (node)', 'node gen.js', [])
is('known blind spot: a script run with no arguments that builds its own file names passes unjudged (python3)', 'python3 gen.py', [])
// #3323: mod-kit's reader gives a program it does not know, handed a word that spells a path, as a
// run marked unknown. The area check leaves those out (Dan, 2026-11-21: "Leave the area check out
// for now (Recommended)"; gh's own reading comes first, #3412), so each command below is judged exactly as it was before the reader
// marked them: `want` is what shellTargets gave for it over the reader as it stood on main before
// #3323 (commit 3cf551888f), measured there on 2026-11-21. Each check first sees the real reader mark
// a run unknown, so an empty answer is the area check leaving it out, never a reader that stopped
// marking (L98).
const leftOut = (name, c, want) => {
  n++
  const marked = (commandWrites(c, CWD, '/Users/dan').runs ?? []).filter(r => r.unknown).map(r => r.script)
  const got = targets(c)
  say(name, marked.length > 0 && canon(got) === canon(want), `${c}: the reader marked ${JSON.stringify(marked)} unknown, and the targets were ${canon(got)}`)
}
leftOut("gh handed an option's value that names a folder is judged as before #3323", 'gh pr view 5 --json state', [])
leftOut("claude plugin test handed a mod's folder is judged as before #3323", 'claude plugin test payload/mods/area-check', [])
leftOut('a compiler handed a source file is judged as before #3323', 'swiftc -o x y.swift', [])
leftOut('a program on no list handed a source file is judged as before #3323', 'prettier --write src/big.ts', [])
// #3602: [[ is on the reader's read only list, so it gives no run at all, unknown or otherwise.
n++
say('the [[ test handed a source file only reads, so the reader gives no run for it (#3602)', (commandWrites('[[ -f src/big.ts ]]', CWD, '/Users/dan').runs ?? []).length === 0 && canon(targets('[[ -f src/big.ts ]]')) === canon([]), `[[ -f src/big.ts ]]: runs ${JSON.stringify(commandWrites('[[ -f src/big.ts ]]', CWD, '/Users/dan').runs ?? [])}, targets ${canon(targets('[[ -f src/big.ts ]]'))}`)
leftOut('a listed program in a form that runs a program is judged as before #3323', 'rg --pre ./tool x src/big.ts', [])
leftOut('a write beside a program the reader does not know is still that write, and nothing more', "prettier --write src/big.ts && sed -i '' 's/a/b/' src/lib/slack.ts", [{ word: 'src/lib/slack.ts', path: '/w/app/src/lib/slack.ts' }])
leftOut('a folder handed to a script and to a program the reader does not know carries the script alone', 'bash scan.sh src/ && mystery src/', [{ word: 'src/', path: '/w/app/src', runs: [{ what: 'a bash script file', path: '/w/app/scan.sh' }] }])
leftOut('the same, the program the reader does not know first', 'mystery src/ && bash scan.sh src/', [{ word: 'src/', path: '/w/app/src', runs: [{ what: 'a bash script file', path: '/w/app/scan.sh' }] }])
// #2254: a findings note to the installed spool helper writes no file of the repository; nothing else is let off.
const F = 'reads $PWD and every *.ts file, so why?'
const NOTE = `bash ~/.claude/hooks/lib/issue-spool.sh note . "${F}" "builder 2254"`
is('a findings note to the installed spool helper is not judged, whatever its text holds', NOTE, [])
is('a findings note chained with an in place edit still judges the edit', `${NOTE} && sed -i '' 's/a/b/' src/lib/slack.ts`, [{ word: 'src/lib/slack.ts', path: '/w/app/src/lib/slack.ts' }])
is('an edit run by substitution inside the note text is still judged', `bash ~/.claude/hooks/lib/issue-spool.sh note . "$(sed -i '' s/a/b/ src/lib/slack.ts)" "x"`, [{ word: 'src/lib/slack.ts', path: '/w/app/src/lib/slack.ts' }])
// Each path a script is handed carries the script (#2407), so a folder among them is judged by what it writes.
const COPY = { what: 'a bash script file', path: '/w/app/payload/hooks/lib/issue-spool.sh' }
const HELPER = { what: 'a bash script file', path: '/Users/dan/.claude/hooks/lib/issue-spool.sh' }
is('a copy of the spool helper in a checkout is judged as any script', `bash payload/hooks/lib/issue-spool.sh note . "${F}" "builder 2254"`, [
  { word: 'note', path: '/w/app/note', runs: [COPY] },
  { word: '.', path: '/w/app', runs: [COPY] },
  // A word built as the command runs, handed only to scripts, carries them (#3082), so the area check
  // can read whether they write it; it stays unread wherever they cannot be read.
  { word: F, unread: `a bash script file is handed ${F}, built as the command runs`, runs: [COPY] },
  { word: 'builder 2254', path: '/w/app/builder 2254', runs: [COPY] },
])
// #2636: the project folder a subcommand reads a spool key from is no write; its other words still are.
is("the spool helper's other subcommands are judged as before, but for the project folder they read a key from", 'bash ~/.claude/hooks/lib/issue-spool.sh append . "$RECORD"', [
  { word: 'append', path: '/w/app/append', runs: [HELPER] },
  { word: '$RECORD', unread: 'a bash script file is handed $RECORD, built as the command runs', runs: [HELPER] },
])
is("the end of turn review's clear line judges its transcript and stamp, never the project folder", 'bash ~/.claude/hooks/lib/issue-spool.sh clear /w/app /Users/dan/s1.jsonl /tmp/review.s1.manifest', [
  { word: 'clear', path: '/w/app/clear', runs: [HELPER] },
  { word: '/Users/dan/s1.jsonl', path: '/Users/dan/s1.jsonl', runs: [HELPER] },
  { word: '/tmp/review.s1.manifest', path: '/tmp/review.s1.manifest', runs: [HELPER] },
])
is('a spool subcommand handed a folder it may change keeps that folder judged', 'bash ~/.claude/hooks/lib/issue-spool.sh sweep-stamps src/ review.', [
  { word: 'sweep-stamps', path: '/w/app/sweep-stamps', runs: [HELPER] },
  { word: 'src/', path: '/w/app/src', runs: [HELPER] },
  { word: 'review.', path: '/w/app/review.', runs: [HELPER] },
])
// #2426 lessons review: one folder handed to two scripts carries both, in either order, so each is read.
const SCAN = { what: 'a bash script file', path: '/w/app/scan.sh' }
const REWRITE = { what: 'a python3 script file', path: '/w/app/rewrite.py' }
is('a folder handed to a scan and then to a rewrite carries both scripts', 'bash scan.sh src/ && python3 rewrite.py src/', [{ word: 'src/', path: '/w/app/src', runs: [SCAN, REWRITE] }])
is('a folder handed to a rewrite and then to a scan carries both scripts', 'python3 rewrite.py src/ && bash scan.sh src/', [{ word: 'src/', path: '/w/app/src', runs: [REWRITE, SCAN] }])
// #2527: a loop's quoted search term is handed by its characters, as the term spelled out is (#2255),
// and a loop over words the reader cannot read hands a script a name it cannot read.
is("a loop's quoted search term is handed by its characters", `for t in "*push*" gate; do bash scan.sh "$t"; done`, [{ word: '*push*', path: '/w/app/*push*' }, { word: '$t', path: '/w/app/gate', runs: [SCAN] }])
unread("a loop whose words cannot be read hands a script a name it cannot read", 'for t in $(cat list); do bash scan.sh "$t"; done', '$t', 'built as the command runs', undefined)

// #2255: text whose every pattern character is quoted reaches a script file as its characters, so it
// is judged as the one file they name; a pattern the shell or a tool expands, a value filled in as the
// command runs, and every other write in the command are judged as before.
is('a quoted pattern handed to a script file is judged as the one file its characters name', "python3 probe.py 'src/*.ts'", [{ word: 'src/*.ts', path: '/w/app/src/*.ts' }])
is('quoted prose holding a wildcard and a question mark is judged as the one file it names', "python3 probe.py 'every *.ts file, why?'", [{ word: 'every *.ts file, why?', path: '/w/app/every *.ts file, why?' }])
is('a pattern quoted in double quotes, or only around its wildcard, is judged the same way', `python3 probe.py "src/*.ts" src/'*'.ts`, [{ word: 'src/*.ts', path: '/w/app/src/*.ts' }])
unread('an unquoted pattern handed to a script file is still unread', 'python3 probe.py src/*.ts', 'src/*.ts', 'a pattern', '/w/app/src')
unread('a dollar sign in double quotes, filled in as the command runs, is still unread', 'python3 probe.py "$OUT/*.ts"', '$OUT/*.ts', 'built as the command runs', undefined)
is('a variable the command sets to a held file is judged as that file', 'X=src/big.ts; python3 probe.py "$X"', [{ word: '$X', path: '/w/app/src/big.ts', runs: [{ what: 'a python3 script file', path: '/w/app/probe.py' }] }])
is('a quoted pattern beside a redirect into a file still judges that file', "python3 probe.py 'src/*.ts' > src/big.ts", [{ word: 'src/big.ts', path: '/w/app/src/big.ts' }, { word: 'src/*.ts', path: '/w/app/src/*.ts' }])
is('a quoted pattern beside a heredoc written into a file still judges that file', "python3 probe.py 'src/*.ts' && cat > src/big.ts <<'EOF'\nx\nEOF", [{ word: 'src/big.ts', path: '/w/app/src/big.ts' }, { word: 'src/*.ts', path: '/w/app/src/*.ts' }])
unread('a quoted pattern handed to a tool, which expands its own operands, is still unread', "npx foo 'src/*.ts'", 'src/*.ts', 'a pattern', '/w/app/src')
unread('a quoted group is still unread', "python3 probe.py '{a,b}.ts'", '{a,b}.ts', 'a pattern', '/w/app')
is('a word the reader cannot close is still unread beside a quoted pattern', `python3 probe.py 'src/*.ts' "$(`, [{ word: 'src/*.ts', path: '/w/app/src/*.ts' }, { word: '$(', unread: 'a python3 script file is handed $(, built as the command runs' }])

// #2320: a dollar sign the shell leaves as written (before a closing double quote, or before nothing a
// name, brace, bracket or quote can start) is text, as a single quoted one is (#1953), so the word
// holds no value and is not read as built while the command runs. A dollar sign the shell expands,
// and every other write in the command, are judged as before.
is('a double quoted regex ending in a dollar sign is handed on as text, as a single quoted one is', 'python3 probe.py "^foo.*bar$"', [])
// #2402: such a word names the file it spells, and is judged as that file; one also holding a
// pattern character (the regex above) still names none.
is('a dollar sign left bare at the end of a word is text too, naming the file it spells', 'python3 probe.py foo$', [{ word: 'foo$', path: '/w/app/foo$', runs: [{ what: 'a python3 script file', path: '/w/app/probe.py' }] }])
is('a double quoted name holding a dollar sign left as text is judged as that file', 'python3 probe.py "src/big$.ts"', [{ word: 'src/big$.ts', path: '/w/app/src/big$.ts', runs: [{ what: 'a python3 script file', path: '/w/app/probe.py' }] }])
is('a single quoted name holding a dollar sign is judged as that file, never as the home folder', "python3 probe.py '$HOME/big.ts'", [{ word: '$HOME/big.ts', path: '/w/app/$HOME/big.ts', runs: [{ what: 'a python3 script file', path: '/w/app/probe.py' }] }])
unread('a dollar sign starting a name in double quotes is still unread', 'python3 probe.py "$OUT/big.ts"', '$OUT/big.ts', 'built as the command runs', undefined)
unread('a dollar sign before a quote, which bash expands, is still unread', "python3 probe.py x$'y'", 'x$y', 'built as the command runs', undefined)
unread('a word holding a dollar sign left as text and one expanded is still unread', 'python3 probe.py "a$"$B', 'a$$B', 'built as the command runs', undefined)
is('a word the reader cannot close is still unread beside a regex left as text', 'python3 probe.py "^foo.*bar$" "$(', [{ word: '$(', unread: 'a python3 script file is handed $(, built as the command runs' }])
is('a regex left as text beside a redirect into a file still judges that file', 'python3 probe.py "^foo.*bar$" > src/big.ts', [{ word: 'src/big.ts', path: '/w/app/src/big.ts' }])

// register.test.ts answers for the reader with WRITES: each must be what the real reader answers.
const text = readFileSync(testPath, 'utf8')
const start = text.indexOf('const WRITES: Record<string, unknown> = {')
const end = start < 0 ? -1 : text.indexOf('\n}\n', start)
n++
if (start < 0 || end < 0) {
  say("register.test.ts's WRITES is found", false, 'no `const WRITES: Record<string, unknown> = {` block closed by a line holding only }')
  n++
  say("every answer in register.test.ts's WRITES is the real reader's", false, 'WRITES was not found')
} else {
  const fixture = new Function(`return ${text.slice(text.indexOf('{', start), end + 2)}`)()
  const keys = Object.keys(fixture)
  say("register.test.ts's WRITES is found", keys.length >= 5, `only ${keys.length} commands in it`)
  n++
  const wrong = keys.filter(c => canon(fixture[c]) !== canon(commandWrites(c, '/w/app', '/Users/dan')))
  say("every answer in register.test.ts's WRITES is the real reader's", wrong.length === 0, wrong.map(c => `${c}: the reader answers ${canon(commandWrites(c, '/w/app', '/Users/dan'))}`).join('; '))
}
console.log(`DONE\t${n}`)
JS

out="$(node --experimental-strip-types --no-warnings "$TMP/read.mjs" "$ROOT/payload/mods/mod-kit/hooks/writes.ts" "$ROOT/payload/mods/area-check/hooks/rules.ts" "$ROOT/payload/mods/area-check/tests/register.test.ts" 2>&1)"; rc=$?
if [ "$rc" -ne 0 ]; then
  check "the real reader and rules.ts ran under node" "exit=$rc out=$out"
else
  seen=0
  while IFS=$'\t' read -r verdict name evidence; do
    case "$verdict" in
      PASS) seen=$((seen + 1)); check "$name" ok ;;
      FAIL) seen=$((seen + 1)); check "$name" "$evidence" ;;
    esac
  done <<<"$out"
  done_line="$(printf '%s\n' "$out" | grep -c "^DONE	$EXPECTED\$")"
  # Judged by the count run against the count expected, so a check that never ran is a failure (L288).
  [ "$seen" -eq "$EXPECTED" ] && [ "$done_line" -eq 1 ] && check "all $EXPECTED checks ran" ok || check "all $EXPECTED checks ran" "$seen ran: $out"
fi

echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
