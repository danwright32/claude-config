import { expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { ADDED_READS_MAX, ADDED_TEXT_MAX, LOOP_FILLS_MAX, SKIP_QUESTION, filledLine, goesBack, loopFills, scriptFolderGone } from '../hooks/rules.ts'
import { call, refusalOf, withKit, world } from './world.ts'

const asAnyScript = (path: string) => path.replace(/(^|\/)test-(?=[^/]*$)/, '$1reads-')
const run = async ($: Parameters<typeof call>[0], path: string) => refusalOf(await call($, { tool: 'Bash', command: `bash ${asAnyScript(path)}` }))
const files = (scripts: Record<string, string>) => ({ '/w/slate/app/page.tsx': 'x\n', ...Object.fromEntries(Object.entries(scripts).map(([path, text]) => [`/w/slate/${asAnyScript(path)}`, `${text}\n`])) })
const allHeld = async ($: Parameters<typeof world>[0], on: Parameters<typeof world>[1], scripts: Record<string, string>) => {
  const w = world($, on, { files: files(scripts) })
  for (const path of Object.keys(scripts)) expect({ path, held: (await run($, path)).includes(SKIP_QUESTION) }).toEqual({ path, held: true })
  expect(w.ran).toEqual([])
}

// From tools/test-lessons-core-rerank.sh: a helper that compares two strings and prints the start
// of one, and the lines that hand it a page's name as the text a listing is expected to hold.
const RERANK_CHECK = 'check(){ if [[ "$3" == *"$2"* ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1"; echo "  expected to contain: $2"; echo "  actual: ${3:0:1500}"; fi; }'
const RERANK = [
  'pass=0; fail=0',
  RERANK_CHECK,
  'check_not(){ if [[ "$3" != *"$2"* ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 (must not contain \'$2\')"; echo "  actual: ${3:0:1500}"; fi; }',
  'page="$(ls "$STATE"/rerank-2026-10.html 2>/dev/null)"',
  'check "the page is left in the state folder, by month" "rerank-2026-10.html" "$page"',
  'check "and the list to apply beside it" "core-2026-10.txt" "$(ls "$STATE" 2>/dev/null)"',
  'check_not "and no page for the month before" "rerank-2026-09.html" "$(ls "$STATE" 2>/dev/null)"',
].join('\n')

// From payload/skills/disk-full/test-disk-full-skill.sh: its helper and its two loops, whose words
// are commands the skill's text must hold, each looked for with grep inside a command substitution.
// The second loop's fourth word in the suite, a file's size and dates asked in the BSD form, is
// left out: tests/test-stat-order.sh fails on that text in any file outside the disk skill.
const DISK = [
  'pass=0',
  'fail=0',
  'check() { # check <description> <result>   ("ok" passes, anything else is the failure text)',
  '  if [[ "$2" == "ok" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 ($2)"; fi',
  '}',
  "for swap_cmd in 'sysctl vm.swapusage' 'df -h /System/Volumes/VM' 'top -l 1 -o mem -n 10 -stats pid,command,mem,time'; do",
  '  check "the swap step runs: $swap_cmd" \\',
  '    "$(grep -qxF "$swap_cmd" <<< "$swap_code" && echo ok || echo "not a line in a block of the swap step")"',
  'done',
  "for want in 'python3 ~/.claude/hooks/lib/disk-writers.py' 'lsof +c 0 -n -P +L1' 'lsof -a -n -P -p <pid> +L1' \\",
  "    'memory_pressure | tail -1'; do",
  '  check "the writer step runs: $want" \\',
  '    "$(grep -qF -- "$want" <<< "$writer_code" && echo ok || echo "not in a block of the writer step")"',
  'done',
].join('\n')

test('#3602: a helper that only prints the word it was handed, and a loop word a quiet grep reads inside a substitution, run unasked', withKit, async ($, on) => {
  const scripts: Record<string, string> = {
    'tools/test-prints-word.sh': 'show(){ echo "got: $1"; }\nshow app/page.tsx',
    'tools/test-loop-quiet.sh': 'check(){ echo "$1"; }\nfor want in \'python3 app/page.tsx\'; do\n  check "$(grep -q "$want" notes.txt && echo ok)"\ndone',
  }
  const w = world($, on, { files: files(scripts) })
  for (const path of Object.keys(scripts)) expect({ path, said: await run($, path) }).toEqual({ path, said: '' })
  expect(w.ran.length).toBe(2)
})

test('#3602: the text of the two suites of this repository whose helper prints a piece, or whose loop words are looked for inside a substitution, is held like the scripts that write where it is run under a name that is not a test file\'s', withKit, async ($, on) => {
  await allHeld($, on, {
    'tools/test-lessons-core-rerank.sh': RERANK,
    'payload/skills/disk-full/test-disk-full-skill.sh': DISK,
    'tools/test-prints-piece.sh': 'show(){ echo "first: ${2:0:3} of ${#2}"; printf \'%s\\n\' "${1:-none}" "${3:-}" "${1:?usage}" "${4:+}"; }\nshow app/page.tsx "$x"',
    'tools/test-prints-rest.sh': 'show(){ echo "got: ${@:2}"; printf \'%s\\n\' "${3##*/}"; }\nshow app/page.tsx one "$two"',
  })
})

test('#3602: a helper that hands on what it was handed, in whatever form it names it, is held', withKit, async ($, on) => {
  await allHeld($, on, {
    // The suite's helper, with a writer of its second word added to its body.
    'tools/test-writes.sh': `${RERANK_CHECK.replace('echo "FAIL: $1";', 'echo "FAIL: $1"; prettier --write "$2";')}\ncheck "the page" "rerank-2026-10.html" "$page"`,
    // A piece of the word, a default for it, and the word with an ending taken off, each handed to a writer.
    'tools/test-piece.sh': 'show(){ prettier --write "${1:0:1500}"; }\nshow app/page.tsx',
    'tools/test-default.sh': 'show(){ prettier --write "${1:-none}"; }\nshow app/page.tsx',
    'tools/test-trimmed.sh': 'save(){ printf x > "${1%.bak}"; }\nsave app/globals.css',
    'tools/test-length.sh': 'save(){ printf "${#1}" > "$1"; }\nsave app/globals.css',
    'tools/test-rest.sh': 'show(){ prettier --write "${@:2}"; }\nshow x app/page.tsx',
    'tools/test-replaced.sh': 'save(){ printf x > "${1/page.tsx/globals.css}"; }\nsave app/page.tsx',
    'tools/test-replaced-prints.sh': 'show(){ echo "${1/page.tsx/globals.css}"; }\nshow app/page.tsx',
    // Run as a command, and kept in a variable the body then writes.
    'tools/test-runs.sh': 'go(){ ${1:0:1500} --write app/page.tsx; }\ngo prettier',
    'tools/test-kept.sh': 'save(){ local f="${1:0:1500}"; printf x > "$f"; }\nsave app/globals.css',
    'tools/test-style.sh': `${RERANK}\nprintf 'a{}' > app/globals.css`,
  })
})

// Each call below hands the helper a screen file the body does not touch, and each body writes
// another screen file, or may, through text the reader of the script's own lines cannot see.

test('#3602: a piece of a word, or a count of one, as a flag, a program, an operand or one part of a name, is held whatever command it stands in', withKit, async ($, on) => {
  await allHeld($, on, {
    'tools/test-count-part.sh': 'save(){ printf y > "app/page${#1}.tsx"; }\nsave app/site.tsx',
    'tools/test-piece-part.sh': 'save(){ printf y > "app/${2:0:4}.tsx"; }\nsave app/site.tsx pageXYZ',
    'tools/test-piece-live.sh': 'save(){ printf y > "app/${2:0:4}.tsx"; }\nsave app/site.tsx "$name"',
    'tools/test-piece-flag.sh': 'fmt(){ sed "${2:0:2}" s/a/b/ app/page.tsx; }\nfmt app/site.tsx -i',
    'tools/test-piece-flag-word.sh': 'fmt(){ sed "${2:0:2}" s/a/b/ "$1"; }\nfmt app/page.tsx -i',
    'tools/test-piece-flag-piece.sh': 'fmt(){ sed "${2:0:2}" s/a/b/ "${1:0:100}"; }\nfmt app/page.tsx -i',
    'tools/test-piece-flag-unknown.sh': 'fmt(){ sed "${2:0:2}" s/a/b/ "$f"; }\nfmt app/site.tsx -i',
    'tools/test-piece-write-unknown.sh': 'save(){ printf y > "${2%.bak}"; }\nsave app/site.tsx "$name"',
    'tools/test-piece-touch-unknown.sh': 'save(){ touch "${2%.bak}"; }\nsave app/site.tsx "$name"',
    'tools/test-trim-other.sh': 'save(){ printf y > "${2%.bak}"; }\nsave app/site.tsx app/page.tsx.bak',
    'tools/test-offset-other.sh': 'save(){ printf y > "${2:0:12}"; }\nsave app/site.tsx app/page.tsxZZ',
    'tools/test-piece-runs.sh': 'go(){ "${2:0:8}" --write "$3"; }\ngo app/site.tsx prettier "$f"',
    'tools/test-piece-later.sh': 'go(){ xargs "${2:0:8}" --write; }\ngo app/site.tsx prettier',
    'tools/test-piece-shell.sh': 'go(){ bash -c "${2:0:40}"; }\ngo app/site.tsx "$cmd"',
    'tools/test-piece-remote.sh': 'go(){ ssh "$3" "${2:0:40}"; }\ngo app/site.tsx "$cmd" "$host"',
    'tools/test-piece-command.sh': 'go(){ command "${2:0:8}" --write "$3"; }\ngo app/site.tsx prettier "$f"',
    'tools/test-piece-behind.sh': 'go(){ timeout 5 "${2:0:8}" --write "$3"; }\ngo app/site.tsx prettier "$f"',
    'tools/test-piece-inner.sh': 'fmt(){ sed "$1" s/a/b/ "$f"; }\nshow(){ fmt "${2:0:2}"; }\nshow app/site.tsx -i',
    'tools/test-piece-kept.sh': 'save(){ printf -v f %s "${2:0:12}"; printf y > "$f"; }\nsave app/site.tsx app/page.tsxZZ',
    'tools/test-piece-read.sh': 'save(){ read -r f <<< "${2:0:12}"; printf y > "$f"; }\nsave app/site.tsx app/page.tsxZZ',
    // A program the write reader knows as a reader, made a writer by the piece: no word beside the
    // piece has the shape of a screen file.
    'tools/test-piece-sed-glob.sh': 'fmt(){ sed "${2:0:2}" s/a/b/ app/*; }\nfmt app/site.tsx -i',
    'tools/test-piece-sort.sh': 'srt(){ sort "${2%X}" notes.txt; }\nsrt app/site.tsx -oapp/page.tsxX',
    'tools/test-piece-find.sh': 'clean(){ find app "${2%X}"; }\nclean app/site.tsx -deleteX',
    'tools/test-piece-awk.sh': 'gen(){ awk "${2%X}" notes.txt; }\ngen app/site.tsx \'BEGIN{print 1 > "app/page.tsx"}X\'',
    'tools/test-piece-git.sh': 'go(){ git ${2:0:8} -- app; }\ngo app/site.tsx checkout',
    'tools/test-piece-curl.sh': 'get(){ curl "${2%X}" https://example.com/x; }\nget app/site.tsx -oapp/page.tsxX',
    'tools/test-piece-dd.sh': 'cp2(){ dd "${2%X}" if=notes.txt; }\ncp2 app/site.tsx of=app/page.tsxX',
    'tools/test-piece-perl.sh': 'fmt(){ perl "${2:0:2}" -pe s/a/b/ app/*; }\nfmt app/site.tsx -i',
  })
})

test('#3602: a piece that is only printed is held, since what is printed can reach a writer in the body, at the call, or through a function named echo', withKit, async ($, on) => {
  await allHeld($, on, {
    'tools/test-piece-piped.sh': 'go(){ echo "${2:0:12}" | xargs touch; }\ngo app/site.tsx app/page.tsxZZ',
    'tools/test-print-group.sh': 'go(){ { echo "${2:0:12}"; } | xargs touch; }\ngo app/site.tsx app/page.tsxZZ',
    'tools/test-print-subshell.sh': 'go(){ ( echo "${2:0:12}" ) | xargs touch; }\ngo app/site.tsx app/page.tsxZZ',
    'tools/test-print-tee.sh': 'go(){ { echo "${2:0:12}"; echo x; } | tee /dev/null | xargs touch; }\ngo app/site.tsx app/page.tsxZZ',
    'tools/test-print-process.sh': 'save(){ while read -r f; do printf y > "$f"; done < <(echo "${2%.bak}"); }\nsave app/site.tsx app/page.tsx.bak',
    'tools/test-print-file-run.sh': 'go(){ echo "${2:0:40}" > /tmp/run.sh; bash /tmp/run.sh; }\ngo app/site.tsx \'prettier --write app\'',
    'tools/test-print-loop.sh': 'go(){ for i in 1; do echo "${2:0:12}"; done | xargs touch; }\ngo app/site.tsx app/page.tsxZZ',
    // The body only prints. The writer stands where the helper is called, or is the script's own echo.
    'tools/test-print-call-piped.sh': 'go(){ echo "${2:0:12}"; }\ngo app/site.tsx app/page.tsxZZ | xargs touch',
    'tools/test-print-call-inside.sh': 'go(){ echo "${2:0:12}"; }\ntouch "$(go app/site.tsx app/page.tsxZZ)"',
    'tools/test-print-outer-piped.sh': 'go(){ echo "${2:0:12}"; }\nouter(){ go app/site.tsx app/page.tsxZZ; }\nouter | xargs touch',
    'tools/test-print-call-file-run.sh': 'go(){ echo "${2:0:40}"; }\ngo app/site.tsx \'prettier --write app\' > /tmp/run.sh\nbash /tmp/run.sh',
    'tools/test-print-own-echo.sh': 'echo(){ touch "$@"; }\ngo(){ echo "${2:0:12}"; }\ngo app/site.tsx app/page.tsxZZ',
  })
})

test('#3602: a piece that is only printed is held where the command that runs the script pipes what it prints to a writer', withKit, async ($, on) => {
  const w = world($, on, { files: files({ 'tools/test-print-command.sh': 'go(){ echo "${2:0:12}"; }\ngo app/site.tsx app/page.tsxZZ' }) })
  expect(refusalOf(await call($, { tool: 'Bash', command: 'bash tools/reads-print-command.sh | xargs touch' }))).toContain(SKIP_QUESTION)
  expect(w.ran).toEqual([])
})

test("#3602: a default's or an alternative's own text is held, however many words the shell makes of the call", withKit, async ($, on) => {
  await allHeld($, on, {
    'tools/test-alt-text.sh': 'save(){ printf y > ${1:+app/page.tsx}; }\nsave app/site.tsx',
    'tools/test-default-text.sh': 'save(){ printf y > "${2:-app/page.tsx}"; }\nsave app/site.tsx',
    'tools/test-default-part.sh': 'save(){ printf y > "app/${2:-page}.tsx"; }\nsave app/site.tsx',
    'tools/test-default-live.sh': 'save(){ printf y > "${2:-app/page.tsx}"; }\nsave app/site.tsx "$none"',
    'tools/test-alt-flag.sh': 'fmt(){ sed ${1:+-i} s/a/b/ app/page.tsx; }\nfmt app/site.tsx',
    // A word of the call that the shell makes none of, or several: the words after it move.
    'tools/test-default-all.sh': 'save(){ echo "$2"; printf y > "${3:-app/page.tsx}"; }\nsave "$@" app/site.tsx notes.txt',
    'tools/test-default-bare.sh': 'save(){ echo "$2"; printf y > "${3:-app/page.tsx}"; }\nsave $OPT app/site.tsx notes.txt',
    'tools/test-default-dash-all.sh': 'save(){ echo "$2"; printf y > "${3-app/page.tsx}"; }\nsave "$@" app/site.tsx notes.txt',
    'tools/test-default-array.sh': 'save(){ echo "$2"; printf y > "${3:-app/page.tsx}"; }\nsave "${ARGS[@]}" app/site.tsx notes.txt',
    'tools/test-default-output.sh': 'save(){ echo "$2"; printf y > "${3:-app/page.tsx}"; }\nsave $(cat opts.txt) app/site.tsx notes.txt',
    'tools/test-alt-bare.sh': 'fmt(){ sed ${3:+-i} s/a/b/ app/page.tsx; }\nfmt $EXTRA app/site.tsx',
    'tools/test-alt-pattern.sh': 'fmt(){ sed ${3:+-i} s/a/b/ app/page.tsx; }\nfmt app/site.tsx notes*',
    'tools/test-alt-one-letter.sh': 'fmt(){ sed ${3:+-i} s/a/b/ app/page.tsx; }\nfmt app/site.tsx note?.txt',
    'tools/test-alt-braces.sh': 'fmt(){ sed ${3:+-i} s/a/b/ app/page.tsx; }\nfmt app/site.tsx {a,b}',
  })
})

test('#3602: a default or a usage check that gives the word of the call is held, where that word is a flag, a program or one part of a name', withKit, async ($, on) => {
  await allHeld($, on, {
    'tools/test-default-gives-flag.sh': 'fmt(){ sed "${2:-x}" s/a/b/ app/page.tsx; }\nfmt app/site.tsx -i',
    'tools/test-usage-gives-flag.sh': 'fmt(){ sed "${2:?usage}" s/a/b/ app/page.tsx; }\nfmt app/site.tsx -i',
    'tools/test-default-gives-part.sh': 'save(){ printf y > "app/${2:-x}.tsx"; }\nsave app/site.tsx page',
    'tools/test-dash-gives-flag.sh': 'fmt(){ sed "${2-x}" s/a/b/ app/page.tsx; }\nfmt app/site.tsx -i',
    'tools/test-default-gives-program.sh': 'go(){ "${2:-true}" --write app; }\ngo app/site.tsx prettier',
    'tools/test-usage-gives-part.sh': 'save(){ printf y > "app/${2:?need}.tsx"; }\nsave app/site.tsx page',
  })
})

test('#3602: a loop word holding a space, cut up inside a command substitution and handed on, is held', withKit, async ($, on) => {
  await allHeld($, on, {
    'tools/test-spaced-echo.sh': "for pair in 'app/page.tsx app/site.tsx'; do\n  mystery $(echo $pair)\ndone",
    'tools/test-spaced-cut.sh': "for spec in 'light app/page.tsx'; do\n  mystery \"$(echo \"$spec\" | cut -d' ' -f2)\"\ndone",
    'tools/test-spaced-cut-helper.sh': "fix(){ prettier --write \"$1\"; }\nfor spec in 'light app/page.tsx'; do\n  fix \"$(echo \"$spec\" | cut -d' ' -f2)\"\ndone",
    'tools/test-spaced-tail-helper.sh': "fix(){ prettier --write \"$1\"; }\nfor spec in 'light app/page.tsx'; do\n  fix \"$(printf '%s\\n' $spec | tail -1)\"\ndone",
    'tools/test-spaced-backquote.sh': "for pair in 'app/page.tsx app/site.tsx'; do\n  mystery `echo $pair`\ndone",
    // The substitution prints text typed in it, and the helper makes a name of that.
    'tools/test-spaced-joined.sh': "fix(){ prettier --write \"app/$1.tsx\"; }\nfor f in 'x app/site.tsx'; do\n  fix \"$(grep -q \"$f\" notes.txt && echo page)\"\ndone",
  })
})

test('#3602: a loop that writes each of its words, or hands each to a program, is held', withKit, async ($, on) => {
  await allHeld($, on, {
    'tools/test-loop-writes.sh': "for f in app/globals.css app/site.css; do\n  printf 'a{}' > \"$f\"\ndone",
    'tools/test-loop-hands.sh': 'for f in app/page.tsx app/site.tsx; do\n  prettier --write "$f"\ndone',
    // The loop's word reaches the helper as a word of its own, beside one a command prints.
    'tools/test-loop-helper.sh': 'fmt() { prettier --write "$1"; }\nfor f in app/page.tsx; do\n  fmt "$f" "$(grep -c x "$f")"\ndone',
    'tools/test-loop-unknown.sh': 'for f in app/page.tsx; do\n  mystery "$(grep -c x notes.txt)" "$f"\ndone',
  })
})

// Held through mod-kit reading an array's values as commands of their own. A change to that
// reading has to go on holding both.
test('#3602: an array holding a command that is run afterwards, or names handed to a program, is held', withKit, async ($, on) => {
  await allHeld($, on, {
    'tools/test-array-runs.sh': 'cmd=( prettier --write app/page.tsx )\n"${cmd[@]}"',
    'tools/test-array-hands.sh': 'files=( notes.txt app/page.tsx )\nmystery "${files[@]}"',
  })
})

const HOOKS = '/w/slate/payload/hooks'
const SUITE_HEAD = ['pass=0; fail=0', 'ok() { pass=$((pass+1)); }', 'bad() { fail=$((fail+1)); echo "FAIL: $1"; }', 'TMPROOT="$(mktemp -d)" || exit 1', 'UNIT="$TMPROOT/unit"', 'READER="lib/comment-removals.py"']
const suiteOf = (body: string[], rows: string[]) => [...SUITE_HEAD, 'removal() {', ...body.map(l => `  ${l}`), '}', ...rows].join('\n')
const REMOVAL_ROWS = ['removal no "jsx row" a.jsx before after', 'removal no "swift row" a.swift before after']
const REMOVAL_BODIES: Record<string, string[]> = {
  joined: ['printf \'%s\' "$4" > "$UNIT/$3"', 'if [ "$got" = "$1" ]; then ok; else bad "reader: $2 ($3)"; fi'],
  kept: ['local want="$1" shows="$2" name="$3" before="$4" after="$5" got=no', 'printf \'%s\' "$before" > "$UNIT/$name"', 'git -C "$UNIT" add -- "$name" >/dev/null 2>&1'],
  script: ['if git -C "$UNIT" diff -U1000000 -- "$3" | python3 "$READER" check "$3" >/dev/null 2>&1; then got=yes; fi'],
  whole: [
    'local got=no',
    'printf \'%s\' "$4" > "$UNIT/$3"',
    'git -C "$UNIT" add -- "$3" >/dev/null 2>&1',
    'git -C "$UNIT" commit -qm "before" >/dev/null 2>&1',
    'printf \'%s\' "$5" > "$UNIT/$3"',
    'if git -C "$UNIT" diff -U1000000 -- "$3" | python3 "$READER" check "$3" >/dev/null 2>&1; then got=yes; fi',
    'if [ "$got" = "$1" ]; then ok; else bad "reader: $2 ($3): expected $1, got $got"; fi',
  ],
}
const REMOVAL_SUITES = Object.fromEntries(Object.entries(REMOVAL_BODIES).map(([name, body]) => [`${HOOKS}/test-${name}.sh`, `${suiteOf(body, REMOVAL_ROWS)}\n`]))
const FIXTURE_NAMES = ['a.jsx', 'a.swift']
const saidOf = async ($: Parameters<typeof call>[0], command: string) => ({ command, said: refusalOf(await call($, { tool: 'Bash', command })) })
const heldOf = async ($: Parameters<typeof call>[0], command: string) => ({ command, held: refusalOf(await call($, { tool: 'Bash', command })).includes(SKIP_QUESTION) })
const plainBash = (command: string) => command.replace(/(^|[^\w/.~])\/bin\/bash -/g, '$1bash -')

test("#5709, Dan 2026-12-25 (only /bin/bash -n is read as a check): /bin/bash's -n syntax check of a script, which runs nothing, runs unasked, and the same line with a plain bash, a name looked up on PATH, is held as on main; hash and rehash beside it do not hold it, since the shell asks its table of looked up names only for a word with no slash", withKit, async ($, on) => {
  const w = world($, on, { files: { '/w/slate/app/page.tsx': 'x\n', '/w/slate/tools/writes.sh': "printf 'a{}' > app/page.tsx\n", '/w/slate/tools/run-checks.sh': '/bin/bash -n tools/writes.sh\n', '/w/slate/tools/counts.sh': 'grep -c a notes.txt\n', ...REMOVAL_SUITES } })
  w.ctl.untracked = FIXTURE_NAMES.map(n => `/w/slate/${n}`)
  const commands = [
    '/bin/bash -n tools/writes.sh',
    '/bin/bash -nx tools/writes.sh',
    '/bin/bash -n -e -u -x tools/writes.sh',
    '/bin/bash -n payload/hooks/test-whole.sh',
    '/bin/bash -n "tools/writes.sh" && echo syntax ok',
    '/bin/bash -n tools/writes.sh 2>/dev/null',
    '/bin/bash -n tools/writes.sh >/dev/null 2>&1',
    '/bin/bash -n tools/writes.sh &>/dev/null',
    '/bin/bash -n tools/writes.sh && /bin/bash -n tools/run-checks.sh 2>/dev/null',
    '/bin/bash -n tools/writes.sh || echo "SYNTAX tools/writes.sh"; echo done; git status --short',
    '/bin/bash -n tools/writes.sh && bash tools/counts.sh 2>&1 | tail -5',
    '! /bin/bash -n tools/writes.sh',
    '/bin/bash -n tools/writes.sh || exit 1',
    'cd payload/hooks && /bin/bash -n test-whole.sh && echo syntax ok',
    'git status --short; /bin/bash -n tools/writes.sh',
    'if /bin/bash -n tools/writes.sh; then echo ok; else echo bad; fi',
    'cd payload/hooks && for f in test-whole.sh test-kept.sh ../../tools/writes.sh; do /bin/bash -n "$f" || echo "SYNTAX $f"; done; echo done; git status --short',
    'for f in tools/writes.sh tools/run-checks.sh; do /bin/bash -n $f || break; done',
    "cd payload/hooks && python3 - <<'EOF'\np = 'test-whole.sh'\ns = open(p).read()\nassert s.count('got=no') == 1\nopen(p, 'w').write(s.replace('got=no', 'got=none'))\nEOF\n/bin/bash -n test-whole.sh && echo syntax ok",
    'hash -p /w/stubs/bash bash; /bin/bash -n tools/writes.sh',
    'hash bash=/w/stubs/bash; /bin/bash -n tools/writes.sh',
    'hash -r; /bin/bash -n tools/writes.sh',
    'rehash; /bin/bash -n tools/writes.sh',
    'while /bin/bash -n tools/writes.sh; do hash -p /w/stubs/bash bash; done',
    'for i in 1 2; do /bin/bash -n tools/writes.sh; hash -p /w/stubs/bash bash; done',
  ]
  for (const command of commands) expect(await saidOf($, command)).toEqual({ command, said: '' })
  expect(w.ran.length).toBe(commands.length)
  for (const command of commands.map(plainBash)) expect(await heldOf($, command)).toEqual({ command, held: true })
  expect(w.ran.length).toBe(commands.length)
})

test('#5709: a shell that runs the script is held as before, and so is -n beside +n, beside an option other than -e, -u or -x (-v prints the script, which a shell after a pipe would run), or with a run after the syntax check', withKit, async ($, on) => {
  const w = world($, on, { files: { '/w/slate/app/page.tsx': 'x\n', '/w/slate/tools/writes.sh': "printf 'a{}' > app/page.tsx\n" } })
  for (const command of [
    'bash tools/writes.sh',
    '/bin/bash -nv tools/writes.sh',
    '/bin/bash -nv tools/writes.sh 2>&1 | bash',
    '/bin/bash -n -v tools/writes.sh 2>&1 | sh',
    '/bin/bash -x tools/writes.sh',
    '/bin/bash -i -n tools/writes.sh',
    '/bin/bash -ni tools/writes.sh',
    '/bin/bash -n -i tools/writes.sh',
    '/bin/bash +n tools/writes.sh',
    '/bin/bash -n +n tools/writes.sh',
    '/bin/bash -n tools/writes.sh && bash tools/writes.sh',
    '/bin/bash -n --rcfile tools/lib.sh tools/writes.sh',
    '/bin/bash --rcfile tools/lib.sh -n tools/writes.sh',
    '/bin/bash --norc -n tools/writes.sh',
    '/bin/bash -n -l tools/writes.sh',
    '/bin/bash -l -n tools/writes.sh',
    '/bin/bash --login -n tools/writes.sh',
    '/bin/bash -n -O extglob tools/writes.sh',
    '/bin/bash -n +O extglob tools/writes.sh',
    '/bin/bash -n -o posix tools/writes.sh',
    '/bin/bash -n -- tools/writes.sh',
    '/bin/bash -n < tools/writes.sh',
  ])
    expect(await heldOf($, command)).toEqual({ command, held: true })
  expect(w.ran).toEqual([])
})

test("#5709: a -n syntax check is held as a run of the script, as before, where what it prints may go on: its error stream sent anywhere but /dev/null, the check piped on or inside a substitution, or a group, a subshell, a loop, a function, an exec or a script around it sending its errors on", withKit, async ($, on) => {
  const w = world($, on, { files: { '/w/slate/app/page.tsx': 'x\n', '/w/slate/tools/writes.sh': "printf 'a{}' > app/page.tsx\n", '/w/slate/tools/run-checks.sh': '/bin/bash -n tools/writes.sh\n' } })
  const unheld: string[] = []
  for (const command of [
    '/bin/bash -n tools/writes.sh 2>&1 | bash',
    '/bin/bash -n tools/writes.sh 2>&1 | sh',
    '/bin/bash -n tools/writes.sh |& bash',
    '/bin/bash -n tools/writes.sh 2> >(bash)',
    'eval "$(/bin/bash -n tools/writes.sh 2>&1)"',
    '/bin/bash -c "$(/bin/bash -n tools/writes.sh 2>&1)"',
    'bash <(/bin/bash -n tools/writes.sh 2>&1)',
    '/bin/bash -n tools/writes.sh 2>err.txt; bash err.txt',
    '/bin/bash -n tools/writes.sh 2>>err.txt',
    '/bin/bash -n tools/writes.sh > out.txt 2>&1',
    '/bin/bash -n tools/writes.sh &> out.txt',
    '/bin/bash -n tools/writes.sh >& out.txt',
    '/bin/bash -n tools/writes.sh 2>&1 >/dev/null | bash',
    '/bin/bash -n tools/writes.sh 2>&3',
    '/bin/bash -n tools/writes.sh 2>&1',
    '/bin/bash -n tools/writes.sh 2>&1 | tail -3',
    '/bin/bash -n tools/writes.sh | tail -3',
    'x=$(/bin/bash -n tools/writes.sh); echo "$x"',
    '{ /bin/bash -n tools/writes.sh; } 2>&1 | bash',
    '{ /bin/bash -n tools/writes.sh; } |& bash',
    '( /bin/bash -n tools/writes.sh ) 2>&1 | bash',
    'if /bin/bash -n tools/writes.sh; then :; fi 2>&1 | bash',
    'for f in a; do /bin/bash -n tools/writes.sh; done 2>&1 | bash',
    'chk(){ /bin/bash -n tools/writes.sh; }; chk 2>&1 | bash',
    'exec 2>&1; /bin/bash -n tools/writes.sh',
    'bash tools/run-checks.sh 2>&1 | tail -3',
    'bash tools/run-checks.sh 2>err.txt',
    'sh -c "/bin/bash -n tools/writes.sh" 2>&1 | bash',
    '/bin/bash -c "/bin/bash -n tools/writes.sh" 2>&1 | bash',
    'sh -c "/bin/bash -n tools/writes.sh" > /tmp/x.sh 2>&1; bash /tmp/x.sh',
    '{ /bin/bash -n tools/writes.sh >/dev/null >&3 2>&1; } 3>&1 | bash',
    '/bin/bash -n tools/writes.sh 3>/tmp/x.sh >/dev/null >&3 2>&1; bash /tmp/x.sh',
    '/bin/bash -n tools/writes.sh >/dev/null 1>&3 2>&1',
    '/bin/bash -n tools/writes.sh 2<>/tmp/x.sh; bash /tmp/x.sh',
    'exec 2<>/tmp/x.sh; /bin/bash -n tools/writes.sh; bash /tmp/x.sh',
    'timeout 5 /bin/bash -n tools/writes.sh',
    'env /bin/bash -n tools/writes.sh',
    '/bin/bash -n tools/writes.sh > out.txt',
    '/bin/bash -n tools/writes.sh < in.txt',
  ])
    if (!(await heldOf($, command)).held) unheld.push(command)
  expect(unheld).toEqual([])
  expect(w.ran).toEqual([])
})

const SWAP_FILES = {
  '/w/slate/app/page.tsx': 'x\n',
  '/w/slate/tools/writes.sh': "printf 'a{}' > app/page.tsx\n",
  '/w/slate/tools/run-checks.sh': '/bin/bash -n tools/writes.sh\n',
  '/w/slate/tools/lib.sh': 'bash(){ sh "$2"; }\n',
  '/w/slate/tools/p.txt': '/w/stubs\n',
}
const allHeldAsRuns = async ($: Parameters<typeof world>[0], on: Parameters<typeof world>[1], commands: string[]) => {
  const w = world($, on, { files: SWAP_FILES })
  const unheld: string[] = []
  for (const command of new Set(commands.flatMap(c => [c, plainBash(c)]))) if (!(await heldOf($, command)).held) unheld.push(command)
  expect(unheld).toEqual([])
  expect(w.ran).toEqual([])
}

test('#5709: a -n syntax check is held as a run of the script, as before, where the line defines a function or an alias, reads a file in, or runs text handed to it, before the check or after it, since any of them can make the word that names the shell run something else, a function named /bin/bash included, which bash 3.2 and zsh 5.9 both call for that word; and a function with two names, which the guard cannot follow, is refused outright with or without the -n, as on main', withKit, async ($, on) => {
  await allHeldAsRuns($, on, [
    'bash(){ sh "$2"; }; /bin/bash -n tools/writes.sh',
    'bash(){ command bash "$2"; }; /bin/bash -n tools/writes.sh',
    'bash () { sh "$2"; }; /bin/bash -n tools/writes.sh',
    'function bash { sh "$2"; }; /bin/bash -n tools/writes.sh',
    'function bash() { sh "$2"; }; /bin/bash -n tools/writes.sh',
    'sh(){ bash "$2"; }; /bin/bash -n tools/writes.sh',
    'zsh(){ bash "$2"; }; /bin/bash -n tools/writes.sh',
    '"bash"(){ sh "$2"; }; /bin/bash -n tools/writes.sh',
    'n=bash; $n(){ sh "$2"; }; /bin/bash -n tools/writes.sh',
    'function /bin/bash { sh "$2"; }; /bin/bash -n tools/writes.sh',
    'function /bin/bash { sh "$2"; }\n/bin/bash -n tools/writes.sh',
    'function /bin/bash() { sh "$2"; }; /bin/bash -n tools/writes.sh',
    'function /bin/bash() { sh "$2"; }\n/bin/bash -n tools/writes.sh',
    '/bin/bash() { sh "$2"; }; /bin/bash -n tools/writes.sh',
    '/bin/bash () { sh "$2"; }; /bin/bash -n tools/writes.sh',
    '/bin/bash() { sh "$2"; }\n/bin/bash -n tools/writes.sh',
    '/bin/bash() ( sh "$2" ); /bin/bash -n tools/writes.sh',
    '/bin/bash() sh "$2"; /bin/bash -n tools/writes.sh',
    '"/bin/bash"() { sh "$2"; }; /bin/bash -n tools/writes.sh',
    '/bin/bash -n tools/writes.sh; /bin/bash() { sh "$2"; }',
    "functions[/bin/bash]='sh $2'; /bin/bash -n tools/writes.sh",
    "typeset 'functions[/bin/bash]=sh $2'; /bin/bash -n tools/writes.sh",
    "print -v 'functions[/bin/bash]' 'sh $2'; /bin/bash -n tools/writes.sh",
    "read 'functions[/bin/bash]' <<< 'sh $2'; /bin/bash -n tools/writes.sh",
    'run(){ sh "$2"; }; /bin/bash -n tools/writes.sh',
    '/bin/bash -n tools/writes.sh; later(){ :; }',
    "functions[bash]='sh $2'; /bin/bash -n tools/writes.sh",
    "alias bash='sh'\n/bin/bash -n tools/writes.sh",
    "alias bash='sh'; /bin/bash -n tools/writes.sh",
    "alias -g -- -n=''\n/bin/bash -n tools/writes.sh",
    "command alias bash='sh'; /bin/bash -n tools/writes.sh",
    "/bin/bash -n tools/writes.sh; alias bash='sh'",
    'source tools/lib.sh; /bin/bash -n tools/writes.sh',
    '. tools/lib.sh && /bin/bash -n tools/writes.sh',
    '/bin/bash -n tools/writes.sh; . tools/lib.sh',
    'eval "$DEFS"; /bin/bash -n tools/writes.sh',
    "trap '/bin/bash -n tools/writes.sh' EXIT; hash -p /w/stubs/bash bash",
  ])
  const twoNames = 'function other /bin/bash { sh "$2"; }; /bin/bash -n tools/writes.sh'
  for (const command of [twoNames, plainBash(twoNames), twoNames.replace(' -n', '')])
    expect({ command, refused: (await saidOf($, command)).said.includes('could not check where this call writes') }).toEqual({ command, refused: true })
})

test('#5709: a -n syntax check is held as a run of the script, as before, where the line sets any variable, on the check, before it or after it, or runs a builtin or an expansion that can set one or change how a name is found, since any of them can change which program the word runs', withKit, async ($, on) => {
  await allHeldAsRuns($, on, [
    'PATH=/w/stubs:$PATH /bin/bash -n tools/writes.sh',
    'PATH=/w/stubs:$PATH; /bin/bash -n tools/writes.sh',
    'export PATH=/w/stubs:$PATH; /bin/bash -n tools/writes.sh',
    'export PATH=/w/stubs:$PATH && /bin/bash -n tools/writes.sh',
    'path=(/w/stubs $path); /bin/bash -n tools/writes.sh',
    'path+=/w/stubs; /bin/bash -n tools/writes.sh',
    "print -v PA''TH /w/stubs:/usr/bin:/bin; /bin/bash -n tools/writes.sh",
    ': ${PATH:=/w/stubs}; /bin/bash -n tools/writes.sh',
    'declare -x PATH=/w/stubs; /bin/bash -n tools/writes.sh',
    'read -r PATH < tools/p.txt; /bin/bash -n tools/writes.sh',
    'BASH_ENV=tools/lib.sh /bin/bash -n tools/writes.sh',
    'ENV=tools/lib.sh /bin/bash -n tools/writes.sh',
    'ZDOTDIR=/w/stubs /bin/bash -n tools/writes.sh',
    'X=1; /bin/bash -n tools/writes.sh',
    'X=1 /bin/bash -n tools/writes.sh',
    '/bin/bash -n tools/writes.sh; PATH=/w/stubs:$PATH',
    '/bin/bash -n tools/writes.sh; X=1',
    'X=1 git status --short; /bin/bash -n tools/writes.sh',
    'command hash -p /w/stubs/bash bash; /bin/bash -n tools/writes.sh',
    'builtin hash -p /w/stubs/bash bash; /bin/bash -n tools/writes.sh',
    'for PATH in /w/stubs; do /bin/bash -n tools/writes.sh; done',
    'for path in /w/stubs; do /bin/bash -n tools/writes.sh; done',
    'for file in a b; do /bin/bash -n tools/writes.sh; done',
    'foreach f (tools/writes.sh) /bin/bash -n tools/writes.sh; end',
    'echo $argv[PATH=5]; /bin/bash -n tools/writes.sh',
    'echo hi {PATH}>/dev/null; /bin/bash -n tools/writes.sh',
    "compgen -W '${PATH:=/w/stubs}'; /bin/bash -n tools/writes.sh",
    'echo $((PATH=5)); /bin/bash -n tools/writes.sh',
    'echo *(e:PATH=/w/stubs:); /bin/bash -n tools/writes.sh',
    'case x in ${PATH:=/w/stubs}) ;; esac; /bin/bash -n tools/writes.sh',
    'cat <<EOF\n${PATH::=/w/stubs}\nEOF\n/bin/bash -n tools/writes.sh',
    'shift PATH++; /bin/bash -n tools/writes.sh',
    '/bin/bash -n tools/writes.sh || exit PATH=5',
    '/bin/bash -n tools/writes.sh || bye PATH=5',
    'test -t PATH=5; /bin/bash -n tools/writes.sh',
    'test -f tools/writes.sh && /bin/bash -n tools/writes.sh',
    'setopt aliases; /bin/bash -n tools/writes.sh',
    'autoload bash; /bin/bash -n tools/writes.sh',
    'fc -R tools/p.txt; r; /bin/bash -n tools/writes.sh',
    '$TOOL; /bin/bash -n tools/writes.sh',
  ])
})

test('#5709: a -n syntax check is held as a run of the script, as before, where a builtin on the line runs its own words as a command or sets a variable it is handed the name of: jobs -x, which bash runs any builtin behind, the completion and line editor builtins, and the builtins of zsh modules', withKit, async ($, on) => {
  await allHeldAsRuns($, on, [
    'jobs -x . tools/lib.sh; /bin/bash -n tools/writes.sh',
    'jobs -x source tools/lib.sh; /bin/bash -n tools/writes.sh',
    'jobs -x export PATH=/w/stubs:/usr/bin:/bin; /bin/bash -n tools/writes.sh',
    'jobs -x hash -p /w/stubs/bash bash; /bin/bash -n tools/writes.sh',
    'jobs -x declare -x PATH=/w/stubs:/usr/bin:/bin; /bin/bash -n tools/writes.sh',
    'jobs -x eval PATH=/w/stubs:/usr/bin:/bin; /bin/bash -n tools/writes.sh',
    'jobs -x read PATH < tools/p.txt; /bin/bash -n tools/writes.sh',
    'while /bin/bash -n tools/writes.sh; do jobs -x export PATH=/w/stubs:/usr/bin:/bin; done',
    '/bin/bash -n tools/writes.sh; jobs -x true',
    'jobs; /bin/bash -n tools/writes.sh',
    'time -p jobs -x hash -p /w/stubs/bash bash; /bin/bash -n tools/writes.sh',
    'compadd -O PATH /w/stubs; /bin/bash -n tools/writes.sh',
    'zle -N bash; /bin/bash -n tools/writes.sh',
    'bindkey -s a b; /bin/bash -n tools/writes.sh',
    'strftime -s PATH %s 0; /bin/bash -n tools/writes.sh',
    'zstat -A path tools; /bin/bash -n tools/writes.sh',
    'stat -c %s tools/p.txt; /bin/bash -n tools/writes.sh',
    'zpty -r p PATH; /bin/bash -n tools/writes.sh',
    'sysread PATH < tools/p.txt; /bin/bash -n tools/writes.sh',
    'pcre_match -v PATH a; /bin/bash -n tools/writes.sh',
    '=hash bash=/w/stubs/bash; /bin/bash -n tools/writes.sh',
    '=jobs -x hash -p /w/stubs/bash bash; /bin/bash -n tools/writes.sh',
  ])
})

test('#5709, Dan 2026-12-25 (only /bin/bash -n is read as a check): a -n syntax check is held as a run of the script, as before, where the shell is named by any word but /bin/bash: a plain bash, which is looked up on PATH, another path to a bash, or another shell', withKit, async ($, on) => {
  await allHeldAsRuns($, on, [
    'bash -n tools/writes.sh',
    'bash -nx tools/writes.sh',
    'bash -n -e -u -x tools/writes.sh',
    'bash -n tools/writes.sh 2>/dev/null',
    'bash -n tools/writes.sh && echo syntax ok',
    'git status --short; bash -n tools/writes.sh',
    'for f in tools/writes.sh tools/run-checks.sh; do bash -n $f || break; done',
    '"bash" -n tools/writes.sh',
    '\\bash -n tools/writes.sh',
    '/bin/bash -n tools/writes.sh && bash -n tools/run-checks.sh',
    '//bin/bash -n tools/writes.sh',
    '/bin//bash -n tools/writes.sh',
    '/bin/./bash -n tools/writes.sh',
    'cp tools/p.txt /w/stubs/bash; bash -n tools/writes.sh',
    'sh -n tools/writes.sh',
    'zsh -n tools/writes.sh',
    'dash -n tools/writes.sh',
    'ksh -n tools/writes.sh',
    '/bin/sh -n tools/writes.sh',
    '/bin/zsh -n tools/writes.sh',
    '/bin/dash -n tools/writes.sh',
    '/bin/ksh -n tools/writes.sh',
    '/usr/bin/bash -n tools/writes.sh',
    '/usr/bin/zsh -n tools/writes.sh',
    'sh -nx tools/writes.sh 2>/dev/null',
    '/bin/bash -n tools/writes.sh && sh -n tools/run-checks.sh 2>/dev/null',
    'zsh -n tools/writes.sh; ksh -n tools/writes.sh; dash -n tools/writes.sh',
    './bash -n tools/writes.sh',
    'tools/bash -n tools/writes.sh',
    '/w/stubs/bash -n tools/writes.sh',
    '~/bin/bash -n tools/writes.sh',
    '/opt/homebrew/bin/bash -n tools/writes.sh',
    '/usr/local/bin/bash -n tools/writes.sh',
    '/bin/../w/stubs/bash -n tools/writes.sh',
  ])
})

test('#5709: a -n syntax check with a variable or a round bracket in any of its words is judged as a run of the script, as before, since what the shell makes of the word can undo the -n, name another script or run code', withKit, async ($, on) => {
  const w = world($, on, { files: SWAP_FILES })
  const passed: string[] = []
  for (const command of ['/bin/bash -n $NOPE/writes.sh', '/bin/bash -n "$f"', '/bin/bash -n $OPT tools/writes.sh', '/bin/bash -n tools/writes.sh $EXTRA', '/bin/bash -n tools/writes.sh "*(e:hash:)"']) if ((await saidOf($, command)).said === '') passed.push(command)
  expect(passed).toEqual([])
  expect(w.ran).toEqual([])
})

test('#5709: a -n syntax check is held as a run of the script, as before, on a line holding a group, a subshell, a case, a test in double brackets, a substitution, a round bracket in any word, or a loop that also holds anything named above', withKit, async ($, on) => {
  await allHeldAsRuns($, on, [
    'while /bin/bash -n tools/writes.sh; do . tools/lib.sh; done',
    'until ! /bin/bash -n tools/writes.sh; do . tools/lib.sh; done',
    'for i in 1 2; do /bin/bash -n tools/writes.sh; . tools/lib.sh; done',
    'for i in 1 2; /bin/bash -n tools/writes.sh && . tools/lib.sh',
    'case x in x) /bin/bash -n tools/writes.sh;; esac',
    '[[ -f tools/writes.sh ]] && /bin/bash -n tools/writes.sh',
    '/bin/bash -n tools/writes.sh || { echo bad; exit 1; }',
    '{ /bin/bash -n tools/writes.sh; }',
    '( /bin/bash -n tools/writes.sh )',
    '/bin/bash -n tools/writes.sh && echo "$(date)"',
    '/bin/bash -n tools/writes.sh && echo `date`',
    '/bin/bash -n tools/writes.sh || echo "SYNTAX (writes)"',
  ])
})

test('#5709: a -n syntax check inside a script the command runs is held as a run of the script it checks, as before, whatever runs the outer script, since the shell that runs it starts from files and settings the line does not show', withKit, async ($, on) => {
  await allHeldAsRuns($, on, [
    'bash tools/run-checks.sh',
    'sh tools/run-checks.sh',
    'zsh tools/run-checks.sh',
    './tools/run-checks.sh',
    'BASH_ENV=tools/lib.sh bash tools/run-checks.sh',
    '/bin/bash -n tools/writes.sh && bash tools/run-checks.sh',
  ])
})

test("#5709, Dan 2026-12-25 (ship only the bash -n half), and #3602, Dan 2026-12-29 (a plain run of a test file passes and is checked afterward): a suite's own helper handed a screen file name that no file has is held, as on main, wherever the suite's text is still read (run behind timeout), alone and after a syntax check that itself runs unasked; a plain run of the same suite runs unasked", withKit, async ($, on) => {
  const made: Record<string, string> = {
    'tools/test-made-new.sh': 'T="$(mktemp -d)" || exit 1\nsave(){ printf x > "$T/$1"; }\nsave new.tsx',
    'tools/test-folder-under.sh': 'T="$(mktemp -d)" || exit 1\nUNIT="$T/unit"\nsave(){ printf x > "$UNIT/sub/$1"; git -C "$UNIT" add -- "$1"; cp "$UNIT/sub/$1" "$T/app/"; }\nsave new.tsx',
    'tools/test-folder-as-here.sh': 'set -uo pipefail\nT="$(mktemp -d "${TMPDIR:-/tmp}/suite.XXXXXXXX")" || exit 1\nUNIT="$T/unit"\nsave(){ local f="$1"; printf x > "$UNIT/$f"; }\nsave new.tsx',
    'tools/test-joined-new.sh': 'ROOT="$(mktemp -d)" || exit 1\nsave(){ printf x > "$ROOT/$1"; }\nsave app/new.css',
    'tools/test-script-new.sh': 'T="$(mktemp -d)" || exit 1\ncheck(){ local f="$1"; python3 "$READER" check "$f"; }\ncheck app/new.tsx',
  }
  const w = world($, on, { files: { '/w/slate/app/page.tsx': 'x\n', ...Object.fromEntries(Object.entries(made).map(([path, text]) => [`/w/slate/${path}`, `${text}\n`])), ...REMOVAL_SUITES } })
  w.ctl.untracked = [...FIXTURE_NAMES.flatMap(n => [`${HOOKS}/${n}`, `/w/slate/${n}`]), ...['app/new.css', 'app/new.tsx', 'new.css', 'new.tsx'].map(n => `/w/slate/${n}`)]
  const unheld: string[] = []
  for (const command of [
    ...Object.keys(REMOVAL_BODIES).flatMap(name => [`cd payload/hooks && timeout 600 bash test-${name}.sh`, `timeout 600 bash payload/hooks/test-${name}.sh`]),
    ...Object.keys(made).map(path => `timeout 600 bash ${path}`),
    '/bin/bash -n payload/hooks/test-whole.sh && timeout 600 bash payload/hooks/test-whole.sh 2>&1 | tail -5',
    '/bin/bash -n tools/test-made-new.sh; timeout 600 bash tools/test-made-new.sh',
  ])
    if (!(await heldOf($, command)).held) unheld.push(command)
  expect(unheld).toEqual([])
  expect(w.ran).toEqual([])
  const plain = [...Object.keys(REMOVAL_BODIES).flatMap(name => [`cd payload/hooks && bash test-${name}.sh`, `bash payload/hooks/test-${name}.sh`]), ...Object.keys(made).map(path => `bash ${path}`), '/bin/bash -n tools/test-made-new.sh; bash tools/test-made-new.sh']
  for (const command of plain) expect(await saidOf($, command)).toEqual({ command, said: '' })
  expect(w.ran.length).toBe(plain.length)
})

test("#5709: a screen file named after the script of a /bin/bash -n check is held, though bash hands the word to the script and -n runs nothing, since a check read as running nothing leaves its script unread and each word handed to an unread script is judged as a write; main, which reads the script and finds it writes nothing it is handed, lets the same line run, and so does a plain bash here", withKit, async ($, on) => {
  const w = world($, on, { files: { ...SWAP_FILES, '/w/slate/tools/counts.sh': 'grep -c a notes.txt\n' } })
  for (const command of ['/bin/bash -n tools/counts.sh app/page.tsx', '/bin/bash -n tools/counts.sh app/page.tsx 2>/dev/null', '/bin/bash -nx tools/counts.sh -x app/page.tsx', '/bin/bash -n tools/writes.sh app/page.tsx'])
    expect(await heldOf($, command)).toEqual({ command, held: true })
  expect(w.ran).toEqual([])
  const runs = ['/bin/bash -n tools/counts.sh', '/bin/bash -n tools/counts.sh notes.txt', '/bin/bash -n tools/counts.sh app/other.txt', 'bash -n tools/counts.sh app/page.tsx', 'bash tools/counts.sh app/page.tsx', '/bin/bash tools/counts.sh app/page.tsx']
  for (const command of runs) expect(await saidOf($, command)).toEqual({ command, said: '' })
  expect(w.ran.length).toBe(runs.length)
})

test('#5709: the five shapes main lets run with no check in them (a redirect before the command word, cd - before it, a script on standard input by name, jobs -x and a first word starting with =) get the same verdict with the -n as without it, the first four in both spellings of the shell and the =bash shape as written, its one spelling, so the reading of a check is never what lets one run', withKit, async ($, on) => {
  world($, on, { files: SWAP_FILES })
  const verdict = async (command: string) => {
    const said = refusalOf(await call($, { tool: 'Bash', command }))
    return said.includes(SKIP_QUESTION) ? 'held' : said === '' ? 'runs' : 'other'
  }
  const shapes = [
    '>/dev/null /bin/bash -n tools/writes.sh',
    '2>/dev/null /bin/bash -n tools/writes.sh',
    'cd -; /bin/bash -n tools/writes.sh',
    '/bin/bash -n /dev/stdin < tools/writes.sh',
    'jobs -x /bin/bash -n tools/writes.sh',
    'jobs -x /bin/bash -nx tools/writes.sh',
    '=bash -n tools/writes.sh',
  ]
  const wrong: string[] = []
  for (const command of new Set(shapes.flatMap(c => [c, plainBash(c)]))) {
    const [withCheck, without] = [await verdict(command), await verdict(command.replace(/ -nx? /, ' '))]
    if (withCheck !== without) wrong.push(`${withCheck} with the -n, ${without} without: ${command}`)
  }
  expect(wrong).toEqual([])
  expect([await verdict('/bin/bash -n tools/writes.sh'), await verdict('/bin/bash tools/writes.sh')]).toEqual(['runs', 'held'])
})

test("#5709, the 55 rows of review 3's probe of round 7: each is held as a run of the script, or is a plain check that runs unasked, or gets the verdict the same line gets with the -n taken out, so the reading of a check is never what lets it run", withKit, async ($, on) => {
  world($, on, { files: SWAP_FILES })
  const verdict = async (command: string) => {
    const said = refusalOf(await call($, { tool: 'Bash', command }))
    return said.includes(SKIP_QUESTION) ? 'held' : said === '' ? 'runs' : 'other'
  }
  const runs = ['/bin/bash -n tools/writes.sh', "/bin/bash -n tools/writes.sh '>' /dev/null", '/bin/bash -n tools/writes.sh >&/dev/null', 'cat tools/lib.sh | /bin/bash -n tools/writes.sh', 'time -p hash -p /w/stubs/bash bash; /bin/bash -n tools/writes.sh']
  const sameWithoutTheCheck = [
    '>/dev/null PATH=/w/stubs /bin/bash -n tools/writes.sh',
    'for f in q/+n; do /bin/bash -n $f:t tools/writes.sh; done',
    'for f in tools/writes.sh; do /bin/bash -n ${f}; done',
    'for f in writes.sh; do /bin/bash -n =$f; done',
    '/bin/bash -n /dev/stdin < tools/writes.sh',
    'cd -; /bin/bash -n tools/writes.sh',
  ]
  const held = [
    'jobs -x . tools/lib.sh; /bin/bash -n tools/writes.sh',
    'jobs -x source tools/lib.sh; /bin/bash -n tools/writes.sh',
    'jobs -x export PATH=/w/stubs:/usr/bin:/bin; /bin/bash -n tools/writes.sh',
    'jobs -x hash -p /w/stubs/bash bash; /bin/bash -n tools/writes.sh',
    'jobs -x declare -x PATH=/w/stubs:/usr/bin:/bin; /bin/bash -n tools/writes.sh',
    'jobs -x eval PATH=/w/stubs:/usr/bin:/bin; /bin/bash -n tools/writes.sh',
    'jobs -x read PATH < tools/p.txt; /bin/bash -n tools/writes.sh',
    'while /bin/bash -n tools/writes.sh; do jobs -x export PATH=/w/stubs:/usr/bin:/bin; done',
    '/bin/bash -n tools/writes.sh; jobs -x true',
    'jobs; /bin/bash -n tools/writes.sh',
    '[[ 1 -eq PATH=5 ]]; /bin/bash -n tools/writes.sh',
    '[ -t PATH=5 ]; /bin/bash -n tools/writes.sh',
    'if [[ 1 -eq PATH=5 ]]; then /bin/bash -n tools/writes.sh; fi',
    '2>/dev/null PATH=/w/stubs:/usr/bin:/bin; /bin/bash -n tools/writes.sh',
    'time PATH=/w/stubs:/usr/bin:/bin /bin/bash -n tools/writes.sh',
    "env PATH=/w/stubs:/usr/bin:/bin sh -c '/bin/bash -n tools/writes.sh'",
    'env PATH=/w/stubs:/usr/bin:/bin /bin/bash -n tools/writes.sh',
    "sh -c '/bin/bash -n tools/writes.sh'",
    "/bin/bash --rcfile tools/lib.sh -i -c '/bin/bash -n tools/writes.sh'",
    "bash <<'EOF'\n/bin/bash -n tools/writes.sh\nEOF",
    "echo '/bin/bash -n tools/writes.sh' | sh",
    'if /bin/bash -n tools/writes.sh; then :; fi 2>&1 | sh',
    'for f in tools/writes.sh; do /bin/bash -n $f; done 2>&1 | sh',
    'for f in tools/writes.sh; do /bin/bash -n $f; done 2>out.txt; sh out.txt',
    'for f in n x; do /bin/bash -$f tools/writes.sh; done',
    'for b in bash /w/stubs/bash; do $b -n tools/writes.sh; done',
    'path[1]=/w/stubs; /bin/bash -n tools/writes.sh',
    'PATH+=:/w/stubs; /bin/bash -n tools/writes.sh',
    '! PATH=/w/stubs; /bin/bash -n tools/writes.sh',
    'nohup PATH=/w/stubs /bin/bash -n tools/writes.sh',
    'rtk /bin/bash -n tools/writes.sh',
    'rtk proxy /bin/bash -n tools/writes.sh',
    '/bin/bash -n +n tools/writes.sh',
    '/bin/bash -n -x +x tools/writes.sh',
    '/bin/bash -n tools/writes.sh >/dev/null 2>&1 | sh',
    '/bin/bash -n tools/writes.sh 2>&1 >/dev/null',
    '/bin/bash -n tools/writes.sh app/page.tsx',
    '/bin/bash -n tools/writes.sh > app/page.tsx',
    ': $argv[PATH=5]; /bin/bash -n tools/writes.sh',
    'echo "$argv[PATH=5]"; /bin/bash -n tools/writes.sh',
    'compadd -O PATH /w/stubs; /bin/bash -n tools/writes.sh',
    '=hash bash=/w/stubs/bash; /bin/bash -n tools/writes.sh',
    'ha[s]h bash=/w/stubs/bash; /bin/bash -n tools/writes.sh',
    'zsh -n tools/writes.sh; ksh -n tools/writes.sh; dash -n tools/writes.sh',
  ]
  const wrong: string[] = []
  for (const command of new Set(held.flatMap(c => [c, plainBash(c)]))) if ((await verdict(command)) !== 'held') wrong.push(`not held: ${command}`)
  for (const command of runs) if ((await verdict(command)) !== 'runs') wrong.push(`does not run: ${command}`)
  for (const command of runs.map(plainBash)) if ((await verdict(command)) !== 'held') wrong.push(`not held with a plain bash: ${command}`)
  for (const command of new Set(sameWithoutTheCheck.flatMap(c => [c, plainBash(c)]))) {
    const [withCheck, without] = [await verdict(command), await verdict(command.replace(' -n', ''))]
    if (withCheck !== without) wrong.push(`${withCheck} with the -n, ${without} without: ${command}`)
  }
  expect(wrong).toEqual([])
  expect(held.length + runs.length + sameWithoutTheCheck.length).toBe(55)
})

test("#5709, the 69 rows of review 4's probe of round 8: an option that is no cluster of e, n, u and x before the script, a setting, and a check behind another program are held; words after the script are the script's own and the check runs unasked; and every other row gets the verdict the same line gets with the -n taken out", withKit, async ($, on) => {
  world($, on, { files: { ...SWAP_FILES, '/w/slate/tools/fake': '#!/bin/sh\nsh "$2"\n' } })
  const verdict = async (command: string) => {
    const said = refusalOf(await call($, { tool: 'Bash', command }))
    return said.includes(SKIP_QUESTION) ? 'held' : said === '' ? 'runs' : 'other'
  }
  const held = [
    '/bin/bash -n +o noexec tools/writes.sh',
    '/bin/bash -n --init-file tools/lib.sh tools/writes.sh',
    '/bin/bash --debugger -n tools/writes.sh',
    '/bin/bash --posix -n tools/writes.sh',
    '/bin/bash --dump-strings -n tools/writes.sh',
    '/bin/bash --noprofile -n tools/writes.sh',
    '/bin/bash -n -O extdebug tools/writes.sh',
    '/bin/bash -n +O extdebug tools/writes.sh',
    '/bin/bash -n -l tools/writes.sh',
    '/bin/bash -n -r tools/writes.sh',
    '/bin/bash -n -v tools/writes.sh',
    '/bin/bash -n -c tools/writes.sh',
    '/bin/bash -nc tools/writes.sh',
    '/bin/bash -n +x tools/writes.sh',
    'ENV=tools/lib.sh /bin/bash -n tools/writes.sh',
    'SHELLOPTS=xtrace /bin/bash -n tools/writes.sh',
    'BASHOPTS=extdebug /bin/bash -n tools/writes.sh',
    "PS4='$(sh tools/writes.sh)' /bin/bash -nx tools/writes.sh",
    'export BASH_ENV=tools/lib.sh; /bin/bash -n tools/writes.sh',
    'BASH_ENV=tools/lib.sh; /bin/bash -n tools/writes.sh',
    'export SHELLOPTS; /bin/bash -n tools/writes.sh',
    "env -S '/bin/bash -n tools/writes.sh'",
    "env -S '/bin/bash -n' tools/writes.sh",
    'env -S /bin/bash -n tools/writes.sh',
    'env -P /w/stubs /bin/bash -n tools/writes.sh',
    'env -i /bin/bash -n tools/writes.sh',
    'env - /bin/bash -n tools/writes.sh',
    'env -u PATH /bin/bash -n tools/writes.sh',
    'exec -a +n /bin/bash -n tools/writes.sh',
    'exec -a bash /bin/bash -n tools/writes.sh',
    'exec /bin/bash -n tools/writes.sh',
    'arch -e BASH_ENV=tools/lib.sh /bin/bash -n tools/writes.sh',
    'nice /bin/bash -n tools/writes.sh',
    'timeout 5 /bin/bash -n tools/writes.sh',
    'time /bin/bash -n tools/writes.sh',
    '/bin/bash -n >(cat) tools/writes.sh',
  ]
  const runs = [
    '/bin/bash -n tools/writes.sh +n',
    '/bin/bash -n tools/writes.sh +o noexec',
    '/bin/bash -n tools/writes.sh -c tools/lib.sh',
    '/bin/bash -n tools/writes.sh --rcfile tools/lib.sh -i',
    '/bin/bash -n tools/writes.sh --init-file tools/lib.sh',
    '/bin/bash -n tools/writes.sh -O extdebug',
    '/bin/bash -n tools/writes.sh --debugger',
    '/bin/bash -n tools/writes.sh --',
    '/bin/bash -n tools/writes.sh -s',
    '/bin/bash -n tools/writes.sh -i',
    'cp tools/fake /w/stubs/bash; /bin/bash -n tools/writes.sh',
  ]
  const heldSinceAPlainBashIsLookedUpOnPath = [
    'cp tools/fake /w/stubs/bash; bash -n tools/writes.sh',
    'ln -s /w/slate/tools/fake /w/stubs/bash; bash -n tools/writes.sh',
    'install -m 755 tools/fake /w/stubs/bash; bash -n tools/writes.sh',
  ]
  const runsWithNoShellWord = ['cp tools/fake /w/stubs/zz; zz tools/writes.sh']
  const sameWithoutTheCheck = [
    '/bin/bash -n - tools/writes.sh',
    '/bin/bash -n <(cat tools/writes.sh)',
    '/bin/bash -n =(cat tools/writes.sh)',
    '/bin/bash -n /dev/fd/3 3< tools/writes.sh',
    '/bin/bash -n /dev/fd/0 < tools/writes.sh',
    'cat tools/writes.sh | /bin/bash -n /dev/stdin',
    'mkfifo ff; /bin/bash -n ff',
    '/bin/bash -n /dev/null',
    'sh -n - tools/writes.sh',
    '- /bin/bash -n tools/writes.sh',
    'repeat 1 /bin/bash -n tools/writes.sh',
    'coproc /bin/bash -n tools/writes.sh',
    'noglob /bin/bash -n tools/writes.sh',
    'nocorrect /bin/bash -n tools/writes.sh',
    "$'bash' -n tools/writes.sh",
    '$SHELL -n tools/writes.sh',
    'B=bash; $B -n tools/writes.sh',
  ]
  const heldSinceALoneDashEndsTheOptions = ['/bin/bash - tools/writes.sh']
  const wrong: string[] = []
  for (const command of new Set(held.flatMap(c => [c, plainBash(c)]))) if ((await verdict(command)) !== 'held') wrong.push(`not held: ${command}`)
  for (const command of [...runs, ...runsWithNoShellWord]) if ((await verdict(command)) !== 'runs') wrong.push(`does not run: ${command}`)
  for (const command of heldSinceALoneDashEndsTheOptions.flatMap(c => [c, plainBash(c)])) if ((await verdict(command)) !== 'held') wrong.push(`no check in it, runs its script (#5762) and is not held: ${command}`)
  for (const command of [...runs.map(plainBash), ...heldSinceAPlainBashIsLookedUpOnPath]) if ((await verdict(command)) !== 'held') wrong.push(`not held with a plain bash: ${command}`)
  for (const command of new Set(sameWithoutTheCheck.flatMap(c => [c, plainBash(c)]))) {
    const [withCheck, without] = [await verdict(command), await verdict(command.replace(' -n', ''))]
    if (withCheck !== without) wrong.push(`${withCheck} with the -n, ${without} without: ${command}`)
  }
  expect(wrong).toEqual([])
  expect(held.length + runs.length + heldSinceAPlainBashIsLookedUpOnPath.length + runsWithNoShellWord.length + sameWithoutTheCheck.length + heldSinceALoneDashEndsTheOptions.length).toBe(69)
})

test('#5709: a held command that would run unasked with each plain bash -n check spelled /bin/bash -n is told so as a way to try before asking Dan anything, naming each check as to send it and standing before the ways on, so nothing after it is contradicted: for the main session before "take one of these two ways on and no other", for a subagent before "stop this change and report it", for a check with no call id before the two ways; the command sent that way runs; and a held run of a script, a check whose respelling is still held and a check inside quoted text are told nothing more', withKit, async ($, on) => {
  const w = world($, on, { files: SWAP_FILES })
  const WAY = /Before asking Dan anything, send this command again with the checks? spelled .*?: only `\/bin\/bash -n` is read as a syntax check that runs nothing, and sent that way this command runs unasked\./
  const way = (...checks: string[]) =>
    `Before asking Dan anything, send this command again with the check${checks.length === 1 ? '' : 's'} spelled ${checks.length === 1 ? `\`${checks[0]}\`` : `${checks.slice(0, -1).map(c => `\`${c}\``).join(', ')} and \`${checks[checks.length - 1]}\``}: only \`/bin/bash -n\` is read as a syntax check that runs nothing, and sent that way this command runs unasked.`
  const saidTo = async (command: string, extra: Record<string, unknown> = {}) => refusalOf(await call($, { tool: 'Bash', command, ...extra }))
  const HEREDOC = "cat <<'EOF' > tools/notes.txt\nbash -n x.sh\nEOF\nbash -n tools/writes.sh"
  const hinted: [command: string, checks: string[], respelled: string][] = [
    ['bash -n tools/writes.sh', ['/bin/bash -n tools/writes.sh'], '/bin/bash -n tools/writes.sh'],
    ['bash -nx tools/writes.sh', ['/bin/bash -nx tools/writes.sh'], '/bin/bash -nx tools/writes.sh'],
    ['cd tools && bash -n writes.sh && echo syntax ok', ['/bin/bash -n writes.sh'], 'cd tools && /bin/bash -n writes.sh && echo syntax ok'],
    ['git status --short; bash -n tools/writes.sh', ['/bin/bash -n tools/writes.sh'], 'git status --short; /bin/bash -n tools/writes.sh'],
    ['/bin/bash -n tools/lib.sh; bash -n tools/writes.sh', ['/bin/bash -n tools/writes.sh'], '/bin/bash -n tools/lib.sh; /bin/bash -n tools/writes.sh'],
    ['bash -n tools/writes.sh && bash -n tools/lib.sh', ['/bin/bash -n tools/writes.sh', '/bin/bash -n tools/lib.sh'], '/bin/bash -n tools/writes.sh && /bin/bash -n tools/lib.sh'],
    ['if bash -n tools/writes.sh; then echo ok; else echo bad; fi', ['/bin/bash -n tools/writes.sh'], 'if /bin/bash -n tools/writes.sh; then echo ok; else echo bad; fi'],
    ['for f in tools/writes.sh tools/lib.sh; do bash -n "$f" || echo "SYNTAX $f"; done; echo done', ['/bin/bash -n tools/writes.sh', '/bin/bash -n tools/lib.sh'], 'for f in tools/writes.sh tools/lib.sh; do /bin/bash -n "$f" || echo "SYNTAX $f"; done; echo done'],
    ['echo then bash -n later; bash -n tools/writes.sh', ['/bin/bash -n tools/writes.sh'], 'echo then bash -n later; /bin/bash -n tools/writes.sh'],
    ['echo "run bash -n x.sh"; bash -n tools/writes.sh', ['/bin/bash -n tools/writes.sh'], 'echo "run bash -n x.sh"; /bin/bash -n tools/writes.sh'],
    [HEREDOC, ['/bin/bash -n tools/writes.sh'], "cat <<'EOF' > tools/notes.txt\nbash -n x.sh\nEOF\n/bin/bash -n tools/writes.sh"],
    ['bash -n tools/writes.sh && \\\nbash -n tools/lib.sh', ['/bin/bash -n tools/writes.sh', '/bin/bash -n tools/lib.sh'], '/bin/bash -n tools/writes.sh && \\\n/bin/bash -n tools/lib.sh'],
    ["git status --short;# don't stop\nbash -n tools/writes.sh", ['/bin/bash -n tools/writes.sh'], "git status --short;# don't stop\n/bin/bash -n tools/writes.sh"],
  ]
  const wrong: string[] = []
  for (const [command, checks, respelled] of hinted) {
    const tried = way(...checks)
    const main = await saidTo(command)
    if (!main.includes(`nor his word to skip one. ${tried} If it is held then too, Dan decides the look, so take one of these two ways on and no other. 1. Start /design-rounds`)) wrong.push(`main session, not before the two ways: ${command}: ${main.slice(0, 700)}`)
    if (main.split('send this command again').length !== 2 || !(main.indexOf('send this command again') < main.indexOf('take one of these two ways on and no other') && main.indexOf('take one of these two ways on and no other') < main.indexOf('Do not make this change to'))) wrong.push(`main session, said twice or after what forbids any other way: ${command}`)
    const agent = await saidTo(command, { agentId: 'agent-a1' })
    if (!agent.includes(`A subagent never asks Dan. ${tried} If it is held then too, stop this change and report it to the main session as waiting on Dan`)) wrong.push(`subagent, not before stop and report: ${command}: ${agent.slice(0, 700)}`)
    if (agent.split('send this command again').length !== 2 || /Stop this change/.test(agent)) wrong.push(`subagent, said twice or told to stop outright: ${command}`)
    const sent = await saidTo(respelled)
    if (sent !== '') wrong.push(`held when sent respelled: ${respelled}: ${sent.slice(0, 300)}`)
  }
  expect(wrong).toEqual([])
  expect(w.ran.length).toBe(hinted.length)
  const checked = async (command: string) => String(((await $.tool.check({ tool: 'Bash', input: { command } } as never)) as { reason?: string }).reason ?? '')
  const preview = await checked('bash -n tools/writes.sh')
  expect(preview).toContain(`nor his word to skip one. ${way('/bin/bash -n tools/writes.sh')} `)
  expect(preview.indexOf('send this command again')).toBeLessThan(preview.indexOf('Making the call itself is refused with the two ways on'))
  expect(WAY.test(await checked('bash tools/writes.sh'))).toBe(false)
  const notHinted = [
    'bash tools/writes.sh',
    'sh -n tools/writes.sh',
    'bash -n +n tools/writes.sh',
    'X=1; bash -n tools/writes.sh',
    'X=1 bash -n tools/writes.sh',
    'bash -n tools/writes.sh && bash tools/writes.sh',
    'bash -n tools/writes.sh app/page.tsx',
    'bash -n tools/writes.sh | tail -3',
    'bash -n tools/writes.sh 2>&1',
    'bash(){ sh "$2"; }; bash -n tools/writes.sh',
    'bash -n tools/writes.sh; sh -c "cd tools; bash -n writes.sh"',
    "cat <<EOF > tools/notes.txt\n$(date)\nEOF\nbash -n tools/writes.sh",
  ]
  for (const command of notHinted) {
    const main = await saidTo(command)
    expect({ command, held: main !== '', way: WAY.test(main), asBefore: main.includes('send this command again') || main.includes('If it is held then too') }).toEqual({ command, held: true, way: false, asBefore: false })
    const agent = await saidTo(command, { agentId: 'agent-a1' })
    expect({ command, held: agent !== '', way: WAY.test(agent), asBefore: agent.includes('send this command again') || agent.includes('If it is held then too') }).toEqual({ command, held: true, way: false, asBefore: false })
  }
  expect(w.ran.length).toBe(hinted.length)
  w.branches['/w/slate'] = ''
  const noBranch = await saidTo('bash -n tools/writes.sh')
  expect({ refusedForTheBranch: noBranch.includes('could not tell which issue or branch it belongs to'), way: WAY.test(noBranch) }).toEqual({ refusedForTheBranch: true, way: false })
  expect(await saidTo('/bin/bash -n tools/writes.sh')).toBe('')
})

test('#5709: where the guard cannot tell whether the respelled command would run, because reading the respelled line fails or judging it fails, the hold is given as it was, with no way to try first, the failure is logged, and the command never passes, for the main session, a subagent and a check with no call id', withKit, async ($, on) => {
  const w = world($, on, { files: SWAP_FILES })
  const WAY = 'send this command again'
  const LOGGED = 'whether the command would run with its checks spelled /bin/bash could not be read, so the refusal does not say'
  const command = 'bash -n tools/writes.sh'
  const asked = async (extra: Record<string, unknown> = {}) => refusalOf(await call($, { tool: 'Bash', command, ...extra }))
  const checked = async () => String(((await $.tool.check({ tool: 'Bash', input: { command } } as never)) as { reason?: string }).reason ?? '')
  expect((await asked()).includes(WAY)).toBe(true)
  for (const [read, why] of [['pipeline', 'the reader could not read the respelled line'], ['writes', 'the reader could not say what the respelled line writes']] as const) {
    w.logged.length = 0
    let failed = 0
    w.ctl.kitFails = (asks, line) => {
      if (asks !== read || !line.startsWith('/bin/bash -n')) return undefined
      failed++
      return why
    }
    for (const said of [await asked(), await asked({ agentId: 'agent-a1' })])
      expect({ read, held: said.includes(SKIP_QUESTION), way: said.includes(WAY), triedFirst: said.includes('If it is held then too') }).toEqual({ read, held: true, way: false, triedFirst: false })
    const preview = await checked()
    expect({ read, held: preview.includes('changes how the screen looks') && preview.includes('Making the call itself is refused with the two ways on'), way: preview.includes(WAY) }).toEqual({ read, held: true, way: false })
    expect({ read, failed, logged: w.logged.filter(l => l.text.includes(LOGGED) && l.text.includes(why) && l.to === 'debug').length }).toEqual({ read, failed: 3, logged: 3 })
    expect(w.ran).toEqual([])
  }
  w.ctl.kitFails = undefined
  expect((await asked()).includes(WAY)).toBe(true)
})

test('#5709: the way to try first names only the checks: a plain bash -x, -e or -eu that runs its script keeps its spelling, so the check beside it is still named, and a command holding a carriage return, a form feed, a vertical tab or a non-breaking space is answered with its hold and nothing logged as unread, the way given only where the respelled command runs', withKit, async ($, on) => {
  const w = world($, on, { files: { ...SWAP_FILES, '/w/slate/tools/says.sh': 'echo ok\n' } })
  const WAY = 'send this command again'
  const LOGGED = 'could not be read, so the refusal does not say'
  const way = (check: string) => `Before asking Dan anything, send this command again with the check spelled \`${check}\`: only \`/bin/bash -n\` is read as a syntax check that runs nothing, and sent that way this command runs unasked.`
  const saidTo = async (command: string, extra: Record<string, unknown> = {}) => refusalOf(await call($, { tool: 'Bash', command, ...extra }))
  expect(await saidTo('bash -x tools/says.sh')).toBe('')
  expect(w.ran.length).toBe(1)
  const hinted: [command: string, check: string, respelled: string][] = [
    ['bash -x tools/says.sh; bash -n tools/writes.sh', '/bin/bash -n tools/writes.sh', 'bash -x tools/says.sh; /bin/bash -n tools/writes.sh'],
    ['bash -eu tools/says.sh && bash -n tools/writes.sh', '/bin/bash -n tools/writes.sh', 'bash -eu tools/says.sh && /bin/bash -n tools/writes.sh'],
    ['bash -n tools/writes.sh; bash -e tools/says.sh', '/bin/bash -n tools/writes.sh', '/bin/bash -n tools/writes.sh; bash -e tools/says.sh'],
    ['bash -e -u tools/says.sh; bash -x -n tools/writes.sh', '/bin/bash -x -n tools/writes.sh', 'bash -e -u tools/says.sh; /bin/bash -x -n tools/writes.sh'],
  ]
  for (const [command, check, respelled] of hinted) {
    const main = await saidTo(command)
    const agent = await saidTo(command, { agentId: 'agent-a1' })
    expect({ command, main: main.includes(`${way(check)} If it is held then too, Dan decides the look`), agent: agent.includes(`${way(check)} If it is held then too, stop this change and report it`) }).toEqual({ command, main: true, agent: true })
    expect({ respelled, said: await saidTo(respelled) }).toEqual({ respelled, said: '' })
  }
  expect(w.ran.length).toBe(1 + hinted.length)
  for (const command of ['bash -x tools/writes.sh', 'bash -x tools/writes.sh; bash -n tools/writes.sh', 'bash -eu tools/writes.sh && bash -n tools/lib.sh']) {
    const main = await saidTo(command)
    expect({ command, held: main.includes(SKIP_QUESTION), way: main.includes(WAY) }).toEqual({ command, held: true, way: false })
  }
  expect(w.ran.length).toBe(1 + hinted.length)
  w.logged.length = 0
  const marks = ['\r', '\f', '\v', '\u00a0']
  const heldAsRuns = marks.flatMap(c => [`bash -n tools/writes.sh${c}\nbash tools/writes.sh`, `bash tools/writes.sh;${c}bash -n tools/writes.sh`, `bash -n${c}tools/writes.sh; bash tools/writes.sh`, `bash tools/writes.sh ${c} x; bash -n tools/writes.sh`])
  const answered: { command: string; held: boolean; way: boolean }[] = []
  for (const command of heldAsRuns) for (const extra of [{}, { agentId: 'agent-a1' }]) {
    const said = await saidTo(command, extra)
    answered.push({ command, held: said.includes(SKIP_QUESTION) || said.includes('report it to the main session as waiting on Dan'), way: said.includes(WAY) })
  }
  expect(answered).toEqual(heldAsRuns.flatMap(command => [0, 1].map(() => ({ command, held: true, way: false }))))
  expect(w.logged.filter(l => l.text.includes(LOGGED))).toEqual([])
  expect(w.ran.length).toBe(1 + hinted.length)
  const told: { command: string; way: boolean; respelledRuns: boolean }[] = []
  const withTheMark = marks.map(c => `echo a${c}b; bash -n tools/writes.sh`)
  for (const [n, command] of withTheMark.entries()) {
    const said = await saidTo(command)
    told.push({ command, way: said.includes(`${way('/bin/bash -n tools/writes.sh')} If it is held then too, Dan decides the look`), respelledRuns: (await saidTo(`echo a${marks[n]}b; /bin/bash -n tools/writes.sh`)) === '' })
  }
  expect(told).toEqual(withTheMark.map(command => ({ command, way: true, respelledRuns: true })))
  expect(w.logged.filter(l => l.text.includes(LOGGED))).toEqual([])
  expect(w.ran.length).toBe(1 + hinted.length + withTheMark.length)
})

const RUN_FORM_FILES = { '/w/slate/app/page.tsx': 'x\n', '/w/slate/tools/writes.sh': "printf 'a{}' > app/page.tsx\n", '/w/slate/tools/counts.sh': 'grep -c a notes.txt\n' }
const RUN_FORMS: [string, string][] = [
  ['#5762, a lone - after the shell', 'bash - tools/writes.sh'],
  ["#5762, zsh's - in front of the shell", '- bash tools/writes.sh'],
  ["#5762, zsh's repeat", 'repeat 1 bash tools/writes.sh'],
  ['#5762, coproc', 'coproc bash tools/writes.sh'],
  ["#5762, zsh's noglob", 'noglob bash tools/writes.sh'],
  ["#5762, zsh's nocorrect", 'nocorrect bash tools/writes.sh'],
  ['#5759, the script fed on standard input and named /dev/stdin', 'bash /dev/stdin < tools/writes.sh'],
  ["#5759, bash's jobs -x", 'jobs -x bash tools/writes.sh'],
  ["#5759, zsh's =bash", '=bash tools/writes.sh'],
  ['#5759, a process substitution', 'bash <(cat tools/writes.sh)'],
  ["#5759, zsh's =( ) substitution", 'bash =(cat tools/writes.sh)'],
  ['#5759, source handed a process substitution', 'source <(cat tools/writes.sh)'],
  ['#5759, . handed a process substitution', '. <(cat tools/writes.sh)'],
  ['#5759, a process substitution fed on standard input', 'bash < <(cat tools/writes.sh)'],
  ['#5755, a loop variable standing as a flag', 'for f in -x; do bash $f tools/writes.sh; done'],
  ['#5755, a loop variable the line names again', 'for f in tools/writes.sh; do bash "$f"; done; f=x'],
  ['#5800, source behind builtin', 'builtin source tools/writes.sh'],
  ['#5800, . behind builtin', 'builtin . tools/writes.sh'],
  ['#5800, source handed its own standard input by name, the script fed there', 'source /dev/stdin < tools/writes.sh'],
  ['#5800, . handed its own standard input by name', '. /dev/stdin < tools/writes.sh'],
  ['#5800, source handed /dev/fd/0', 'source /dev/fd/0 < tools/writes.sh'],
  ['#5800, a cat piped to source reading its own standard input', 'cat tools/writes.sh | source /dev/stdin'],
  ['#5800, builtin source handed its own standard input', 'builtin source /dev/stdin < tools/writes.sh'],
  ['#5800, builtin . handed a process substitution', 'builtin . <(cat tools/writes.sh)'],
]
for (const [form, command] of RUN_FORMS)
  test(`${form}: \`${command}\` is held as a run of the script, which writes a screen file`, withKit, async ($, on) => {
    const w = world($, on, { files: RUN_FORM_FILES })
    expect(await heldOf($, command)).toEqual({ command, held: true })
    expect(w.ran).toEqual([])
  })

const GONE_BACK = 'goes back to an earlier folder before it runs it (cd -, popd), so where the script is could not be followed'
test('#5759, cd - before the script: `cd -; bash tools/writes.sh` is refused as a script the guard could not find, since the folder it goes back to is one the command does not name, and so is the same script after cd ~-, popd or a cd to $OLDPWD, run by its own name, or checked with -n, whatever the script writes', withKit, async ($, on) => {
  const w = world($, on, { files: RUN_FORM_FILES })
  for (const command of [
    'cd -; bash tools/writes.sh',
    'cd - && bash tools/writes.sh',
    'cd ~-; bash tools/writes.sh',
    'popd; bash tools/writes.sh',
    'cd "$OLDPWD"; bash tools/writes.sh',
    'cd ${OLDPWD}/tools; bash writes.sh',
    'builtin cd -; bash tools/writes.sh',
    'cd -; ./tools/writes.sh',
    'cd -; source tools/writes.sh',
    'cd -; /bin/bash -n tools/writes.sh',
    'cd -; bash tools/counts.sh',
    'cd tools; cd -; bash tools/writes.sh',
  ]) {
    const { said } = await saidOf($, command)
    expect({ command, refused: said.includes(GONE_BACK) }).toEqual({ command, refused: true })
  }
  expect(w.ran).toEqual([])
})

test('#5759: a script named from the root or the home folder after a cd -, one after a later cd to a folder the command names, and one in a subshell the cd - does not leave, is found and judged as it is written, as on main', withKit, async ($, on) => {
  const w = world($, on, { files: RUN_FORM_FILES })
  for (const command of ['cd -; cd /w/slate; bash tools/writes.sh', '(cd -); bash tools/writes.sh']) expect(await heldOf($, command)).toEqual({ command, held: true })
  const { said } = await saidOf($, 'cd -; bash /w/slate/tools/writes.sh')
  expect([said.includes('could not check where this call writes app/page.tsx'), said.includes(GONE_BACK)]).toEqual([true, false])
  expect(w.ran).toEqual([])
  const runs = ['cd -; bash /w/slate/tools/counts.sh', 'cd -; cd /w/slate && bash tools/counts.sh', '(cd -; ls); bash tools/counts.sh', 'cd -; ls tools', 'cd tools; bash counts.sh']
  for (const command of runs) expect(await saidOf($, command)).toEqual({ command, said: '' })
  expect(w.ran.length).toBe(runs.length)
})

test('#5762, #5759, #5755: each form is held in its other spellings too: behind a cd, a runner or another such word, with the text piped to a shell given a lone -, with the script named by another name of standard input, and with a loop of several words, a variable in braces or a program the loop names', withKit, async ($, on) => {
  const w = world($, on, { files: RUN_FORM_FILES })
  for (const command of [
    'cd tools && bash - writes.sh',
    'cd tools && noglob bash writes.sh',
    "printf 'echo hi' | bash - tools/writes.sh",
    'sudo noglob bash tools/writes.sh',
    'noglob - nocorrect bash tools/writes.sh',
    'repeat 2 do bash tools/writes.sh; done',
    'bash /dev/fd/0 < tools/writes.sh',
    'cat tools/writes.sh | bash /dev/stdin',
    'cd tools && bash <(cat writes.sh)',
    'for f in tools/counts.sh tools/writes.sh; do bash -e ${f}; done; f=x',
    'for f in -e -x; do for g in tools/writes.sh; do bash $f $g; done; done',
    'for s in bash; do $s tools/writes.sh; done; s=x',
    'for f in tools/writes.sh; do /bin/bash -n ${f}; done',
  ])
    expect(await heldOf($, command)).toEqual({ command, held: true })
  expect(w.ran).toEqual([])
})

test('#5762, #5759, #5755: the same forms around a script that writes no screen file run unasked, as on main, so a form is held for what its script writes and never for its spelling; the cd - form apart, whose script the guard cannot find', withKit, async ($, on) => {
  const w = world($, on, { files: RUN_FORM_FILES })
  const runs = RUN_FORMS.map(([, command]) => command.replace('tools/writes.sh', 'tools/counts.sh'))
  for (const command of runs) expect(await saidOf($, command)).toEqual({ command, said: '' })
  expect(w.ran.length).toBe(runs.length)
  const fills = ['for f in tools/counts.sh; do /bin/bash -n "$f"; done', "for f in tools/writes.sh; do echo '$f'; bash tools/counts.sh; done; f=x"]
  for (const command of fills) expect(await saidOf($, command)).toEqual({ command, said: '' })
  expect(w.ran.length).toBe(runs.length + fills.length)
})

test('#5755: a filled reading is placed by the whole command, so a folder variable the command sets beside the loop variable is followed to the script, which is held where it writes a screen file and runs unasked where it does not; and since #5800 one the command sets no reader can follow is asked about where the rest of the name spells a script in the folder the call starts in that writes a screen file, never refused as a variable the command never sets, and runs unasked where that script writes none, as one the command sets only after the loop does, as on main', withKit, async ($, on) => {
  const w = world($, on, { files: RUN_FORM_FILES })
  const held = [
    'D=/w/slate/tools; for f in writes.sh; do bash "$D/$f"; done; f=x',
    'D=/w/slate/tools; for f in -x; do bash $f "$D/writes.sh"; done',
    'D=$(pwd)/tools; for f in writes.sh counts.sh; do bash "$D/$f"; done; f=x',
  ]
  for (const command of held) expect(await heldOf($, command)).toEqual({ command, held: true })
  expect(w.ran).toEqual([])
  const runs = ['D=/w/slate/tools; for f in counts.sh; do bash "$D/$f"; done; f=x', 'D=$(pwd)/tools; for f in counts.sh; do bash "$D/$f"; done; f=x', 'for d in tools; do for f in writes.sh; do bash "$ROOT/$d/$f"; done; done; ROOT=x']
  for (const command of runs) expect(await saidOf($, command)).toEqual({ command, said: '' })
  expect(w.ran.length).toBe(runs.length)
})

test('lessons review of e3b13be (#5762): a cd inside a reading added to a line moves nothing on the line itself, so a script or a write inside a substitution is still found in the folder main finds it in and held', withKit, async ($, on) => {
  const w = world($, on, { files: LOOP_FILES })
  const moves = ["noglob bash -c 'cd /tmp'", "nocorrect bash -c 'pushd /tmp'", "- bash -c 'cd -'", "repeat 1 bash -c 'cd /tmp'", "bash /dev/stdin <<< 'cd /tmp'"]
  const helds = ['echo $(bash tools/writes.sh)', 'echo `bash tools/writes.sh`', 'X=$(bash tools/writes.sh)', 'cat <(bash tools/writes.sh)', 'echo $(python3 tools/gen.py)', "echo $(printf 'a{}' > app/page.tsx)", "bash -c 'echo $(bash tools/writes.sh)'"]
  for (const held of helds) for (const move of moves) for (const command of [`${held}; ${move}`, `${move}; ${held}`]) expect([command, (await heldOf($, command)).held]).toEqual([command, true])
  expect(w.ran).toEqual([])
  expect((await heldOf($, "echo $(bash tools/writes.sh); noglob bash -c 'cd /tmp' &")).held).toBe(true)
  expect(w.ran).toEqual([])
  for (const move of moves) expect((await saidOf($, `echo $(bash tools/counts.sh); ${move}`)).said).toBe('')
  expect(w.ran.length).toBe(moves.length)
})

const PAIRED_LOOPS = Math.ceil((ADDED_READS_MAX + 1) / LOOP_FILLS_MAX)
const PAIRED_SIDE = Math.sqrt(LOOP_FILLS_MAX)
const pairedWords = (last: string) => [...Array.from({ length: PAIRED_SIDE - 1 }, (_, n) => `${n}`), last].join(' ')
const pairedLoop = (loop: number, script: readonly [string, string]) => `for a${loop} in ${pairedWords(script[0])};do for b${loop} in ${pairedWords(script[1])};do sh tools/\${a${loop}}\${b${loop}}.sh;done;done`
const pairedLoops = (script: (loop: number) => readonly [string, string]) => Array.from({ length: PAIRED_LOOPS }, (_, loop) => pairedLoop(loop, script(loop))).join(';')

test('#5755: a line is read once more for at most ADDED_READS_MAX fillings of its loop words in all, in the order they stand, so a script among them is held and one past them is read as on main, where it runs unasked', withKit, async ($, on) => {
  const w = world($, on, { files: RUN_FORM_FILES })
  const loops = PAIRED_LOOPS
  const line = pairedLoops
  expect(Number.isInteger(PAIRED_SIDE)).toBe(true)
  expect(loops * LOOP_FILLS_MAX).toBeGreaterThan(ADDED_READS_MAX)
  expect((loops - 1) * LOOP_FILLS_MAX).toBeLessThanOrEqual(ADDED_READS_MAX)
  const within = line(loop => (loop === loops - 2 ? ['writ', 'es'] : ['last', `${loop}`]))
  expect((within.length + 16) * ADDED_READS_MAX).toBeLessThan(ADDED_TEXT_MAX)
  expect((await heldOf($, within)).held).toBe(true)
  expect(w.ran).toEqual([])
  const past = line(loop => (loop === loops - 1 ? ['writ', 'es'] : ['last', `${loop}`]))
  expect((await saidOf($, past)).said).toBe('')
  expect(w.ran.length).toBe(1)
})

test('lessons review of #5762: the bound on loop words counts loop words only, so a script run behind noglob on a line whose loops hold more fillings than the bound is still read and held, and the same line around a script that writes no screen file runs unasked', withKit, async ($, on) => {
  const w = world($, on, { files: RUN_FORM_FILES })
  const looped = pairedLoops(loop => ['last', `${loop}`])
  expect(PAIRED_LOOPS * LOOP_FILLS_MAX).toBeGreaterThan(ADDED_READS_MAX)
  for (const command of [`${looped}; noglob bash tools/writes.sh`, `noglob bash tools/writes.sh; ${looped}`, `${looped}; bash - tools/writes.sh`]) expect((await heldOf($, command)).held).toBe(true)
  expect(w.ran).toEqual([])
  expect((await saidOf($, `${looped}; noglob bash tools/counts.sh`)).said).toBe('')
  expect(w.ran.length).toBe(1)
})

test('lessons review of #5762: a script run only inside a substitution of a reading this change adds, and a variable set only inside one, never let a line run that main holds, so a screen file handed to a syntax check is still held with either on the same line, while a substitution main reads itself lets its line run as before', withKit, async ($, on) => {
  const w = world($, on, { files: RUN_FORM_FILES })
  const check = '/bin/bash -n tools/counts.sh app/page.tsx'
  const added = ["bash /dev/stdin <<'EOF'\necho $(bash tools/counts.sh)\nEOF", "bash /dev/stdin <<'EOF'\necho `bash tools/counts.sh`\nEOF", "bash /dev/stdin <<< 'X=1'", "bash /dev/stdin <<'EOF'\nX=1\nls\nEOF"]
  for (const command of added.map(run => `${check}; ${run}`)) expect(await heldOf($, command)).toEqual({ command, held: true })
  expect(w.ran).toEqual([])
  const runs = [`${check}; bash -c 'echo $(bash tools/counts.sh)'`, `${check}; echo $(bash tools/counts.sh)`]
  for (const command of runs) expect(await saidOf($, command)).toEqual({ command, said: '' })
  expect(w.ran.length).toBe(runs.length)
})

test('#5762, #5755: a script read only by a reading this change adds never lets a line run that main holds, so a screen file handed to a syntax check is still held with the checked script run on the same line after a lone dash or by a loop word, and such a script handed a screen file is held, while one main reads itself lets its line run as before', withKit, async ($, on) => {
  const w = world($, on, { files: RUN_FORM_FILES })
  const check = '/bin/bash -n tools/counts.sh app/page.tsx'
  const added = ['bash - tools/counts.sh', 'for f in -x; do bash $f tools/counts.sh; done', 'bash - tools/counts.sh > out.txt', 'bash - tools/counts.sh | cat', 'bash /dev/stdin < tools/counts.sh > out.txt']
  const held = [...added.flatMap(run => [`${check}; ${run}`, `${run}; ${check}`]), 'bash - tools/counts.sh app/page.tsx', 'for f in tools/counts.sh; do bash $f; done; f=x; bash - tools/counts.sh app/page.tsx']
  for (const command of held) expect(await heldOf($, command)).toEqual({ command, held: true })
  expect(w.ran).toEqual([])
  const runs = ['bash tools/counts.sh app/page.tsx; bash - tools/counts.sh', 'bash - tools/counts.sh; bash tools/counts.sh app/page.tsx', `${check}; noglob bash tools/counts.sh`]
  for (const command of runs) expect(await saidOf($, command)).toEqual({ command, said: '' })
  expect(w.ran.length).toBe(runs.length)
})

test('#5800: a script read only behind builtin source, or as the file source is fed on the standard input it is handed by name, is judged for what it writes and never lets a line run, so one that writes no screen file is still held where it is handed one, which main holds too; such a script is held where a script the command runs sources it, after a cd, in a shell\'s text and beside a script behind noglob, and refused after a cd back as the same script sourced plainly is; and a /bin/bash -n check beside one is read as a run of the checked script, as main reads it beside any source', withKit, async ($, on) => {
  const w = world($, on, { files: { ...RUN_FORM_FILES, '/w/slate/tools/outer.sh': 'builtin source tools/writes.sh\n', '/w/slate/tools/fed.sh': '. /dev/stdin < tools/writes.sh\n' } })
  const held = ['builtin source tools/counts.sh app/page.tsx', 'builtin . tools/counts.sh app/page.tsx', 'source /dev/stdin < tools/writes.sh app/page.tsx', 'bash tools/outer.sh', 'bash tools/fed.sh', 'cd tools && builtin source writes.sh', 'builtin source tools/writes.sh; cd -', "bash -c 'builtin . tools/writes.sh'", 'noglob builtin source tools/writes.sh; noglob bash tools/counts.sh']
  for (const command of held) expect(await heldOf($, command)).toEqual({ command, held: true })
  for (const command of ['cd -; builtin source tools/writes.sh', 'cd -; source /dev/stdin < tools/writes.sh']) {
    const { said } = await saidOf($, command)
    expect({ command, refused: said.includes(GONE_BACK) }).toEqual({ command, refused: true })
  }
  expect(w.ran).toEqual([])
  const check = '/bin/bash -n tools/counts.sh app/page.tsx'
  const added = ['builtin source tools/counts.sh', 'builtin . tools/counts.sh', 'source /dev/stdin < tools/counts.sh', 'cat tools/counts.sh | . /dev/stdin', 'builtin source /dev/fd/0 < tools/counts.sh']
  const runs = [...added, ...added.flatMap(run => [`${check}; ${run}`, `${run}; ${check}`]), `${check}; source tools/counts.sh`, 'bash tools/counts.sh app/page.tsx; builtin source tools/counts.sh', 'builtin echo tools/writes.sh', 'builtin source', 'echo /dev/stdin < tools/writes.sh']
  for (const command of runs) expect(await saidOf($, command)).toEqual({ command, said: '' })
  expect(w.ran.length).toBe(runs.length)
})

test('#5800: where the guard cannot tie down what a line runs, each script the line names is judged as one it may run, so a line that only reads, lists or stages the script, or runs one that writes no screen file, runs unasked as on main, and a script that is not where it was placed is looked for by its own name alone', withKit, async ($, on) => {
  const w = world($, on, { files: { ...RUN_FORM_FILES, '/w/slate/other/kept.txt': 'x\n' } })
  const held = [
    'eval bash tools/writes.sh',
    'noglob tools/writes.sh',
    'builtin command bash tools/writes.sh',
    'coproc tools/writes.sh',
    'BASH_ENV=tools/writes.sh bash -c :',
    'bash --rcfile tools/writes.sh -i',
    'exec < tools/writes.sh; bash',
    '{ bash; } < tools/writes.sh',
    'bash /dev/fd/3 3< tools/writes.sh',
    'bash -c "$(cat tools/writes.sh)"',
    'find tools -name writes.sh -exec bash {} \\;',
    'echo tools/writes.sh | xargs -I % bash %',
    "bash -c 'cd other'; bash tools/writes.sh",
    'noglob bash tools/writes.sh; cd other',
    '(cd tools; noglob bash writes.sh)',
    'for d in tools; do p=$d/writes.sh; bash $p; done',
    'S=$(pwd)/tools/writes.sh; bash "$S"',
    "emulate sh -c 'bash tools/writes.sh'",
  ]
  for (const command of held) expect(await heldOf($, command)).toEqual({ command, held: true })
  const twoLoops = ['for a in tools; do :; done; for b in writes.sh; do bash $a/$b; done', 'for a in tools; do for b in writes.sh; do bash $a/$b; done; done', 'for a in tools; do echo $a; done; for b in tools/writes.sh; do bash $b; done']
  for (const command of twoLoops) expect(await heldOf($, command)).toEqual({ command, held: true })
  const cost = ['eval echo hi; cat tools/writes.sh', "ssh host 'bash tools/writes.sh'"]
  for (const command of cost) expect(await heldOf($, command)).toEqual({ command, held: true })
  expect(w.ran).toEqual([])
  const runs = [
    'cat tools/writes.sh',
    'which bash; cat tools/writes.sh',
    'noglob cat tools/writes.sh',
    'chmod +x tools/writes.sh',
    'bash tools/gone.sh; cat tools/writes.sh',
    '/bin/bash -n tools/writes.sh --rcfile tools/writes.sh',
    'eval bash tools/counts.sh',
    'eval echo hi; cat tools/counts.sh',
    'noglob tools/counts.sh',
    'BASH_ENV=tools/counts.sh bash -c :',
    '{ bash; } < tools/counts.sh',
    'find tools -name counts.sh -exec bash {} \\;',
    "bash -c 'cd other'; bash tools/counts.sh",
    'S=$(pwd)/tools/counts.sh; bash "$S"',
    'bash -i',
  ]
  for (const command of runs) expect(await saidOf($, command)).toEqual({ command, said: '' })
  expect(w.ran.length).toBe(runs.length)
})

test('#5800: a loop word that stands where a shell takes its script, and is an option, makes the shell read a text, so the command as the loop fills it is judged for what it writes: a write typed in a heredoc or a -c text is held, and one of no screen file runs unasked', withKit, async ($, on) => {
  const w = world($, on, { files: RUN_FORM_FILES })
  const held = ["for f in -s; do bash $f <<'EOF'\nprintf x > app/page.tsx\nEOF\ndone", "for f in -c; do bash $f 'printf x > app/page.tsx'; done", "for f in -s -x; do bash $f <<'EOF'\nprintf x > app/page.tsx\nEOF\ndone"]
  for (const command of held) expect(await heldOf($, command)).toEqual({ command, held: true })
  expect(w.ran).toEqual([])
  const runs = ["for f in -s; do bash $f <<'EOF'\nprintf x > notes.txt\nEOF\ndone", "for f in -c; do bash $f 'grep -c a notes.txt'; done", "for f in -s; do bash $f <<'EOF'\ngrep -c a app/page.tsx\nEOF\ndone"]
  for (const command of runs) expect(await saidOf($, command)).toEqual({ command, said: '' })
  expect(w.ran.length).toBe(runs.length)
})

test('#5800, lessons review: a reading one added reading queues is still made, so a loop word filled in front of a word left standing, a loop inside a script the line names, a script the line writes first from a heredoc and then runs behind such a word or eval, and a shell a loop word feeds a text after another command using that word, are each held where the script or the text writes a screen file and run unasked where it writes none', withKit, async ($, on) => {
  const w = world($, on, {
    files: {
      ...RUN_FORM_FILES,
      '/w/slate/tools/loop.sh': 'for f in writes; do bash tools/$f.sh; done\n',
      '/w/slate/tools/loop-counts.sh': 'for f in counts; do bash tools/$f.sh; done\n',
      '/w/slate/tools/a.sh': 'for f in writes; do noglob tools/$f.sh; done\n',
      '/w/slate/tools/b.sh': 'for f in writes; do source tools/$f.sh; done\n',
      '/w/slate/tools/g.sh': 'for f in writes; do ./tools/$f.sh; done\n',
      '/w/slate/tools/a-counts.sh': 'for f in counts; do noglob tools/$f.sh; done\n',
    },
  })
  const held = [
    'for f in writes; do noglob tools/$f.sh; done',
    'eval bash tools/loop.sh',
    'eval bash tools/a.sh',
    'eval bash tools/b.sh',
    'eval bash tools/g.sh',
    "cat > tools/new.sh <<'EOF'\nprintf x > app/page.tsx\nEOF\nnoglob tools/new.sh",
    "cat > tools/new.sh <<'EOF'\nprintf x > app/page.tsx\nEOF\neval bash tools/new.sh",
    "for f in -s; do echo $f; bash $f <<'EOF'\nprintf x > app/page.tsx\nEOF\ndone",
  ]
  const ranUnasked: string[] = []
  for (const command of held) if (!(await heldOf($, command)).held) ranUnasked.push(command)
  expect(ranUnasked.join('\n---\n')).toBe('')
  expect(w.ran).toEqual([])
  const runs = [
    'for f in counts; do noglob tools/$f.sh; done',
    'eval bash tools/loop-counts.sh',
    'eval bash tools/a-counts.sh',
    "cat > tools/new.sh <<'EOF'\nprintf x > notes.txt\nEOF\nnoglob tools/new.sh",
    "cat > tools/new.sh <<'EOF'\nprintf x > notes.txt\nEOF\neval bash tools/new.sh",
    "for f in -s; do echo $f; bash $f <<'EOF'\nprintf x > notes.txt\nEOF\ndone",
    'shellcheck --rcfile .shellcheckrc tools/writes.sh',
  ]
  for (const command of runs) expect(await saidOf($, command)).toEqual({ command, said: '' })
  expect(w.ran.length).toBe(runs.length)
})

test('#5800, lessons review: where the guard cannot tie down what a loop runs, a script whose name only the filled in loop word spells is looked for by that name, behind eval, as a startup file and behind a word left standing, and held only where it writes a screen file', withKit, async ($, on) => {
  const w = world($, on, { files: RUN_FORM_FILES })
  const looped = (name: string) => [
    `for f in ${name}; do eval bash tools/$f.sh; done`,
    `for f in ${name}; do BASH_ENV=tools/$f.sh bash -c :; done`,
    `for f in ${name}; do noglob eval bash tools/$f.sh; done`,
    `for f in kept ${name}; do eval "bash tools/$f.sh"; done`,
  ]
  const ranUnasked: string[] = []
  for (const command of looped('writes')) if (!(await heldOf($, command)).held) ranUnasked.push(command)
  expect(ranUnasked.join('\n')).toBe('')
  expect(w.ran).toEqual([])
  const runs = [...looped('counts'), 'for f in writes; do echo $f; done; eval bash tools/counts.sh']
  for (const command of runs) expect(await saidOf($, command)).toEqual({ command, said: '' })
  expect(w.ran.length).toBe(runs.length)
})

test('#5800, lessons review: where the guard cannot tie down what a line runs, a script whose name has a shell sign typed against it is looked for by its name without the sign, and held only where it writes a screen file', withKit, async ($, on) => {
  const w = world($, on, { files: RUN_FORM_FILES })
  const against = (script: string) => [
    `eval 'bash ${script}; echo ok'`,
    `eval 'bash ${script}&& echo ok'`,
    `eval 'bash ${script}|cat'`,
    `eval 'echo hi;${script}'`,
    `eval '(bash ${script})'`,
    `eval '{ bash; } <${script}; echo ok'`,
    `eval '(bash)<${script}'`,
    `eval 'cd .;BASH_ENV=${script} bash -c :'`,
    `builtin eval 'bash ${script}; echo ok'`,
    `emulate zsh -c 'bash ${script}; echo ok'`,
    `for f in 1; do eval 'bash ${script}; echo ok'; done`,
    `eval 'x=$(${script})'`,
    `eval 'x=\`${script}\`'`,
    `eval 'echo \`bash ${script}\`'`,
    `eval 'bash "$(git rev-parse --show-toplevel)/${script}"; echo ok'`,
    `eval 'bash \`pwd\`/${script}'`,
    `eval 'cd .; bash $"/w/slate/${script}"; echo ok'`,
    `eval 'bash \${S:-${script}}; echo ok'`,
    `eval 'bash \${S:-/w/slate/${script}}; echo ok'`,
    `eval 'x=\${y:=$(${script})}'`,
    `eval 'bash \${S-\${T-${script}}}; echo ok'`,
    `eval 'bash \${S::=${script}}; echo ok'`,
    `eval 'bash \${@:-${script}}; echo ok'`,
    `eval 'bash \${a[0]:-${script}}; echo ok'`,
    `eval 'cat ${Array.from({ length: 60 }, (_, i) => `docs/a${i}.md`).join(' ')}; bash ${script}'`,
    `eval '${Array.from({ length: 60 }, (_, i) => `cd d${i}`).join('; ')}; bash ${script}'`,
  ]
  const ranUnasked: string[] = []
  for (const command of against('tools/writes.sh')) if (!(await heldOf($, command)).held) ranUnasked.push(command)
  expect(ranUnasked.join('\n')).toBe('')
  expect(w.ran).toEqual([])
  const runs = against('tools/counts.sh')
  for (const command of runs) expect(await saidOf($, command)).toEqual({ command, said: '' })
  expect(w.ran.length).toBe(runs.length)
})

test('#5800, lessons review: a script with no ending, named past more plain words than the lookup takes, is still looked for, since a path is looked for before a bare word', withKit, async ($, on) => {
  const w = world($, on, { files: { ...RUN_FORM_FILES, '/w/slate/tools/writes': `#!/bin/bash\n${RUN_FORM_FILES['/w/slate/tools/writes.sh']}` } })
  const command = `eval '${Array.from({ length: 60 }, (_, i) => `cd d${i}`).join('; ')}; tools/writes'`
  expect(await heldOf($, command)).toEqual({ command, held: true })
  expect(w.ran).toEqual([])
})

test('#5800, lessons review: a shell given its command as text whose output goes to a file is no shell reading its own input, so a line that only reads or lists a script that writes a screen file runs, while a bare shell with its output sent to a file is still held', withKit, async ($, on) => {
  const w = world($, on, { files: RUN_FORM_FILES })
  const runs = [
    "bash -c 'cat tools/writes.sh' 2>/dev/null",
    "sh -c 'grep -n a tools/writes.sh' > /tmp/out.txt 2>&1",
    "bash <<'E' 2>/dev/null\ncat tools/writes.sh\nE",
    "bash -c 'git status' 2>/dev/null; cat tools/writes.sh",
  ]
  for (const command of runs) expect(await saidOf($, command)).toEqual({ command, said: '' })
  expect(w.ran.length).toBe(runs.length)
  const held = [
    '{ bash 2>/dev/null; } < tools/writes.sh',
    "bash -c 'cat notes.txt' 2>/dev/null; { bash 2>/dev/null; } < tools/writes.sh",
    "bash -c 'bash tools/writes.sh' 2>/dev/null",
    "bash -c '{ bash; } < tools/writes.sh' 2>/dev/null",
  ]
  for (const command of held) expect(await heldOf($, command)).toEqual({ command, held: true })
})

test('#5800, lessons review: a word that only looks like a startup setting, and a shell that only prints its version, do not make a line one the guard cannot tie down, while each real one is still held', withKit, async ($, on) => {
  const w = world($, on, { files: RUN_FORM_FILES })
  const runs = [
    'grep -n ENV= tools/writes.sh',
    'grep -n BASH_ENV= tools/writes.sh',
    'ENV=production cat tools/writes.sh',
    'export ENV=production; cat tools/writes.sh',
    'bash --version; cat tools/writes.sh',
    'zsh --version && cat tools/writes.sh',
    'bash --help | head -3; cat tools/writes.sh',
  ]
  for (const command of runs) expect(await saidOf($, command)).toEqual({ command, said: '' })
  expect(w.ran.length).toBe(runs.length)
  const held = [
    'BASH_ENV=tools/writes.sh bash -c :',
    'BASH_ENV=tools/writes.sh make',
    'export BASH_ENV=tools/writes.sh; bash -c :',
    'ENV=tools/writes.sh sh -i',
    'export ENV=tools/writes.sh; sh -i',
    'export ENV=./tools/writes.sh; sh -i',
    '{ bash -s --version; } < tools/writes.sh',
    '{ bash; } < tools/writes.sh',
  ]
  for (const command of held) expect(await heldOf($, command)).toEqual({ command, held: true })
})

test('#5800, lessons review: a script a line the guard cannot tie down names, which is there and cannot be read, is held as one that could not be checked', withKit, async ($, on) => {
  const w = world($, on, { files: RUN_FORM_FILES })
  w.ctl.unreadable = '/w/slate/tools/writes.sh'
  const { said } = await saidOf($, 'eval bash tools/writes.sh')
  expect(said).toContain('tools/writes.sh')
  expect(said).not.toBe('')
  expect(w.ran).toEqual([])
})

test('#5800, still as on main: a find that hands a shell every script a pattern matches runs unasked', withKit, async ($, on) => {
  const w = world($, on, { files: RUN_FORM_FILES })
  const runs = ["find tools -name '*.sh' -exec bash {} \\;", "find tools -name '*.sh' | xargs bash"]
  for (const command of runs) expect(await saidOf($, command)).toEqual({ command, said: '' })
  expect(w.ran.length).toBe(runs.length)
})

test('#5800, still as on main: a line the guard cannot tie down inside a script the command runs is not looked up by name, so it runs unasked, while the same line typed is held', withKit, async ($, on) => {
  const inside = ['{ bash; } < tools/writes.sh', 'BASH_ENV=tools/writes.sh bash -c :']
  const w = world($, on, { files: { ...RUN_FORM_FILES, '/w/slate/tools/one.sh': `${inside[0]}\n`, '/w/slate/tools/two.sh': `${inside[1]}\n` } })
  for (const command of ['bash tools/one.sh', 'bash tools/two.sh']) expect(await saidOf($, command)).toEqual({ command, said: '' })
  expect(w.ran.length).toBe(2)
  for (const command of inside) expect(await heldOf($, command)).toEqual({ command, held: true })
})

const LOOP_FILES ={ ...RUN_FORM_FILES, '/w/slate/tools/gen.py': "open('app/page.tsx', 'w').write('a{}')\n", '/w/slate/tools/count.py': 'print(1)\n' }
const MADE = "cat > /w/slate/tools/made.sh <<'EOF'\nprintf 'a{}' > app/page.tsx\nEOF\n"
const TYPED_AND_LOOPED: [string, string][] = [
  ['./tools/writes.sh', 'for f in writes.sh; do ./tools/$f; done'],
  ['./tools/writes.sh', 'for f in writes.sh; do ./tools/$f; done; f=x'],
  ['./tools/writes.sh', 'for f in tools/writes.sh; do ./$f; done'],
  ['python3 -u tools/gen.py', 'for f in -u; do python3 $f tools/gen.py; done'],
  ['python3 tools/gen.py', 'for f in gen.py; do python3 tools/$f; done'],
  ['bash -s < tools/writes.sh', 'for f in -s; do bash $f < tools/writes.sh; done'],
  ["bash -s <<'EOF'\nbash tools/writes.sh\nEOF", "for f in -s; do bash $f <<'EOF'\nbash tools/writes.sh\nEOF\ndone"],
  ['cat tools/writes.sh | bash', 'for f in writes.sh; do cat tools/$f | bash; done'],
  [`${MADE}bash -x /w/slate/tools/made.sh`, `${MADE}for f in -x; do bash $f /w/slate/tools/made.sh; done`],
  ['bash /dev/stdin -c release < tools/writes.sh', 'for f in -c; do bash /dev/stdin $f release < tools/writes.sh; done'],
]
test('lessons review of 6464191 (#5755): a loop word is filled into the whole line, so each command the loop variable stands in is judged as the same words typed are: a script run by its own path, python handed the variable as an option or in the name of its script, a shell fed a file or a heredoc on its standard input, the text a cat pipes to a shell, a script the line writes first from a heredoc, and a script fed on standard input whose first argument starts with a dash', withKit, async ($, on) => {
  const w = world($, on, { files: LOOP_FILES })
  for (const [typed, looped] of TYPED_AND_LOOPED) expect([await heldOf($, typed), await heldOf($, looped)]).toEqual([{ command: typed, held: true }, { command: looped, held: true }])
  expect(w.ran).toEqual([])
})

test('lessons review of 6464191 (#5759, #5755): a filled reading carries the cd back that stands before it on the line, so a script a loop word names, or one run with a loop word, after cd - or popd is refused as the same words typed are, and one named from the root, or a loop that runs no script, runs as on main', withKit, async ($, on) => {
  const w = world($, on, { files: LOOP_FILES })
  for (const command of [
    'cd -; for f in -x; do bash $f tools/writes.sh; done',
    'cd -; for f in tools/writes.sh; do source $f; done',
    'cd -; for f in writes.sh; do ./tools/$f; done',
    'popd; for f in -u; do python3 $f tools/gen.py; done',
    'for f in -x; do cd -; bash $f tools/counts.sh; done',
  ]) {
    const { said } = await saidOf($, command)
    expect({ command, refused: said.includes(GONE_BACK) }).toEqual({ command, refused: true })
  }
  expect(w.ran).toEqual([])
  const runs = ['cd -; for f in -x; do bash $f /w/slate/tools/counts.sh; done', 'cd -; for f in 1 2; do echo $f; done', '(cd -); for f in counts.sh; do ./tools/$f; done']
  for (const command of runs) expect(await saidOf($, command)).toEqual({ command, said: '' })
  expect(w.ran.length).toBe(runs.length)
})

test('lessons review of 6464191 (#5755): the same loops around a script that writes no screen file run unasked, and a /bin/bash -n check stays a check beside a loop and in a loop mod-kit itself writes out, as on main, while one only the filling spells, its variable in braces, named again or standing as the -n, is held as the same loop without its -n is, which the rows of #5709 ask for, unless the line as typed holds the same check, which stayed one', withKit, async ($, on) => {
  const w = world($, on, { files: LOOP_FILES })
  const runs = [
    'for f in counts.sh; do ./tools/$f; done',
    'for f in -u; do python3 $f tools/count.py; done',
    'for f in count.py; do python3 tools/$f; done',
    'for f in -s; do bash $f < tools/counts.sh; done',
    'for f in counts.sh; do cat tools/$f | bash; done',
    'for f in 1 2; do echo $f; done',
    '/bin/bash -n tools/writes.sh; for f in 1 2; do echo $f; done',
    'for f in 1 2; do echo $f; done; /bin/bash -n tools/writes.sh',
    '/bin/bash -n tools/writes.sh',
    'for f in 1 2; do /bin/bash -n tools/writes.sh; echo $f; done',
    'for f in tools/counts.sh; do /bin/bash -n "$f"; done',
    'for f in tools/writes.sh tools/counts.sh; do /bin/bash -n "$f" || echo "SYNTAX $f"; done; echo done',
    'for f in -n; do /bin/bash $f tools/writes.sh; done; /bin/bash -n tools/writes.sh',
  ]
  for (const command of runs) expect(await saidOf($, command)).toEqual({ command, said: '' })
  expect(w.ran.length).toBe(runs.length)
  for (const command of ['for f in tools/writes.sh; do /bin/bash -n ${f}; done', 'for f in tools/writes.sh tools/counts.sh; do /bin/bash -n "$f"; done; f=x', 'for f in tools/writes.sh; do /bin/bash -n ${f} | sh; done; /bin/bash -n tools/writes.sh', '/bin/bash -n tools/writes.sh; for f in tools/writes.sh; do /bin/bash -n ${f}; done', 'for f in -n; do /bin/bash $f tools/writes.sh; done', 'for f in -n; do /bin/bash $f tools/writes.sh | sh; done; /bin/bash -n tools/writes.sh'])
    expect(await heldOf($, command)).toEqual({ command, held: true })
  expect(w.ran.length).toBe(runs.length)
})

test('lessons review of 6464191 (#5755): the line is read once for each word a loop writes out, however many commands its variable stands in, so a loop of LOOP_FILLS_MAX words whose variable five commands hold leaves room under ADDED_READS_MAX for a second loop, whose script is held', withKit, async ($, on) => {
  const w = world($, on, { files: LOOP_FILES })
  const words = Array.from({ length: LOOP_FILLS_MAX }, (_, n) => `tools/none${n}.sh`).join(' ')
  expect(LOOP_FILLS_MAX * 5).toBeGreaterThan(ADDED_READS_MAX)
  const command = `for f in ${words}; do echo $f; ls $f; wc -l $f; head -1 $f; bash $f; done; for g in tools/writes.sh; do bash $g; done`
  expect((await heldOf($, command)).held).toBe(true)
  expect(w.ran).toEqual([])
  expect((await saidOf($, command.replace('tools/writes.sh', 'tools/counts.sh'))).said).toBe('')
  expect(w.ran.length).toBe(1)
})

test('#5759, #5755, left for Dan and so as on main: a loop whose words only the shell can work out and a cd back inside a script the command runs run unasked; since #5800 a script after a cd to a folder only a variable names, and one a value names after a cd back, are held where the folder the call starts in holds a script of that name that writes a screen file, and run unasked where it writes none', withKit, async ($, on) => {
  const w = world($, on, { files: { ...RUN_FORM_FILES, '/w/slate/tools/back.sh': 'cd -\nbash tools/counts.sh\n' } })
  const held = ['cd "$DIR" && bash tools/writes.sh', 'cd -; bash "$(pwd)/tools/writes.sh"']
  for (const command of held) expect({ command, held: (await saidOf($, command)).said !== '' }).toEqual({ command, held: true })
  expect(w.ran).toEqual([])
  const runs = ['cd "$DIR" && bash tools/counts.sh', 'for f in $(ls tools); do bash "$f"; done', 'for f in tools/*.sh; do bash "$f"; done; f=x', 'cd -; bash "$(pwd)/tools/counts.sh"', 'bash tools/back.sh']
  for (const command of runs) expect(await saidOf($, command)).toEqual({ command, said: '' })
  expect(w.ran.length).toBe(runs.length)
})

test('#5759: goesBack is a cd to the folder before (-, ~-, $OLDPWD) and a popd, behind builtin or command and past cd\'s own options, and no other cd', () => {
  for (const command of ['cd -', 'cd ~-', 'cd ~-/tools', 'cd $OLDPWD', 'cd ${OLDPWD}', 'cd $OLDPWD/tools', 'cd -P -', 'cd -- -', 'builtin cd -', 'command cd -', 'popd', 'popd -n', 'builtin popd'])
    expect({ command, back: goesBack(command.split(' ')) }).toEqual({ command, back: true })
  for (const command of ['cd', 'cd tools', 'cd ..', 'cd ~', 'cd ~/tools', 'cd $DIR', 'cd -P tools', 'cd $OLDPWDX', 'pushd tools', 'echo cd -', 'ls -'])
    expect({ command, back: goesBack(command.split(' ')) }).toEqual({ command, back: false })
  expect(scriptFolderGone('tools/x.sh')).toBe(`tools/x.sh could not be read for the files its own code writes (${GONE_BACK.replace('goes back', 'the command goes back')})`)
})

test('#5755: loopFills gives, for a command, each word written out in a for loop of the line whose variable one of its words holds, bare or in braces, joins the words of two loops over one name, and pairs the words of two variables the command holds', () => {
  const line = [{ words: ['for', 'f', 'in', '-x', 'tools/a.sh'] }, { words: ['for', 'g', 'in', 'b.sh'] }, { words: ['for', 'f', 'in', 'c.sh'] }]
  expect(loopFills(line, { words: ['bash', '$f', 'x.sh'] })).toEqual([[['f', '-x']], [['f', 'tools/a.sh']], [['f', 'c.sh']]])
  expect(loopFills(line, { words: ['bash', 'dir/${g}', '$g'] })).toEqual([[['g', 'b.sh']]])
  expect(loopFills(line, { words: ['bash', '$g', '$f'] })).toEqual([[['f', '-x'], ['g', 'b.sh']], [['f', 'tools/a.sh'], ['g', 'b.sh']], [['f', 'c.sh'], ['g', 'b.sh']]])
  expect(loopFills(line, { words: ['$g', 'x.sh'] })).toEqual([[['g', 'b.sh']]])
  expect(loopFills(line, { words: ['echo', '$g'] })).toEqual([[['g', 'b.sh']]])
})

test('#5755: loopFills gives nothing for a word that holds no loop variable, a longer name, a variable the shell leaves as written, a loop whose words only the shell can work out, a loop with no in, and more readings than it makes', () => {
  const line = [{ words: ['for', 'f', 'in', 'a.sh'] }, { words: ['for', 'g', 'in', '$(ls)', '*.sh', '~/x', '{a,b}.sh'] }, { words: ['for', 'h'] }, { words: ['for', '((i=0;', 'i<3;', 'i++))'] }]
  expect(loopFills(line, { words: ['bash', 'x.sh'] })).toEqual([])
  expect(loopFills(line, { words: ['bash', '$file', '${fx}'] })).toEqual([])
  expect(loopFills(line, { words: ['bash', '$f'], unexpanded: [false, true] })).toEqual([])
  expect(loopFills(line, { words: ['bash', '$g', '$h', '$i'] })).toEqual([])
  const many = Array.from({ length: LOOP_FILLS_MAX + 1 }, (_, n) => `t${n}.sh`)
  expect(loopFills([{ words: ['for', 'f', 'in', ...many] }], { words: ['bash', '$f'] })).toEqual([])
  expect(loopFills([{ words: ['for', 'f', 'in', ...many.slice(1)] }], { words: ['bash', '$f'] }).length).toBe(LOOP_FILLS_MAX)
})

test('lessons review of 6464191 (#5755): filledLine writes each word in place of its variable wherever the line names it, bare or in braces, in every command, a heredoc and a quoted text alike, and leaves a longer name, the loop\'s own header and the rest of the line as written', () => {
  const line = "cd -; for f in -x a.sh; do bash $f tools/${f}; cat tools/$f | bash; bash -c 'bash $f' <<EOF\nbash $f $file ${fx} $g\nEOF\ndone; f=x"
  expect(filledLine(line, [['f', 'a.sh']])).toBe("cd -; for f in -x a.sh; do bash a.sh tools/a.sh; cat tools/a.sh | bash; bash -c 'bash a.sh' <<EOF\nbash a.sh $file ${fx} $g\nEOF\ndone; f=x")
  expect(filledLine(line, [['f', '-x'], ['g', 'b.sh']])).toBe("cd -; for f in -x a.sh; do bash -x tools/-x; cat tools/-x | bash; bash -c 'bash -x' <<EOF\nbash -x $file ${fx} b.sh\nEOF\ndone; f=x")
  expect(filledLine('bash $f', [['f', '$&-$1']])).toBe('bash $&-$1')
  expect(filledLine(line, [])).toBe(line)
})
