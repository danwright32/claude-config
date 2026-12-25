import { expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { SKIP_QUESTION } from '../hooks/rules.ts'
import { call, refusalOf, withKit, world } from './world.ts'

// #3602: scripts whose helper names what it was handed through an operator, or whose loop words
// are cut up inside a command substitution. Every script here that is held really writes a screen
// file, or hands one to a writer, when it runs. Two suites of this repository have the same shapes
// and write nothing; they stay held with them until the guard can tell the two apart (#3602).

const run = async ($: Parameters<typeof call>[0], path: string) => refusalOf(await call($, { tool: 'Bash', command: `bash ${path}` }))
const files = (scripts: Record<string, string>) => ({ '/w/slate/app/page.tsx': 'x\n', ...Object.fromEntries(Object.entries(scripts).map(([path, text]) => [`/w/slate/${path}`, `${text}\n`])) })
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

test('#3602: the two suites of this repository whose helper prints a piece, or whose loop words are looked for inside a substitution, are held like the scripts that write', withKit, async ($, on) => {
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
    // A script named as a suite that writes a stylesheet itself.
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
  expect(refusalOf(await call($, { tool: 'Bash', command: 'bash tools/test-print-command.sh | xargs touch' }))).toContain(SKIP_QUESTION)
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

test("#5709: a shell's -n syntax check of a script, which runs nothing, runs unasked", withKit, async ($, on) => {
  const w = world($, on, { files: { '/w/slate/app/page.tsx': 'x\n', '/w/slate/tools/writes.sh': "printf 'a{}' > app/page.tsx\n", '/w/slate/tools/run-checks.sh': 'bash -n tools/writes.sh\n', ...REMOVAL_SUITES } })
  w.ctl.untracked = FIXTURE_NAMES.map(n => `/w/slate/${n}`)
  const commands = [
    'bash -n tools/writes.sh',
    'sh -n tools/writes.sh',
    'zsh -n tools/writes.sh',
    'bash -nx tools/writes.sh',
    'bash -n payload/hooks/test-whole.sh',
    'cd payload/hooks && bash -n test-whole.sh && echo syntax ok',
    'bash -n tools/writes.sh 2>/dev/null',
    'bash -n tools/writes.sh >/dev/null 2>&1',
    'bash -n tools/writes.sh &>/dev/null',
    'bash -n tools/writes.sh || echo "SYNTAX tools/writes.sh"; echo done; git status --short',
    'bash -n tools/writes.sh && bash payload/hooks/test-whole.sh 2>&1 | tail -5',
    'bash tools/run-checks.sh',
  ]
  for (const command of commands) expect(await saidOf($, command)).toEqual({ command, said: '' })
  expect(w.ran.length).toBe(commands.length)
})

test('#5709: a shell that runs the script is held as before, and so is -n beside +n, beside an option other than -e, -u or -x (-v prints the script, which a shell after a pipe would run), or with a run after the syntax check', withKit, async ($, on) => {
  const w = world($, on, { files: { '/w/slate/app/page.tsx': 'x\n', '/w/slate/tools/writes.sh': "printf 'a{}' > app/page.tsx\n" } })
  for (const command of [
    'bash tools/writes.sh',
    'bash -nv tools/writes.sh',
    'bash -nv tools/writes.sh 2>&1 | bash',
    'bash -n -v tools/writes.sh 2>&1 | sh',
    'bash -x tools/writes.sh',
    'bash -i -n tools/writes.sh',
    'bash -ni tools/writes.sh',
    'bash -n -i tools/writes.sh',
    'bash +n tools/writes.sh',
    'bash -n +n tools/writes.sh',
    'bash -n tools/writes.sh && bash tools/writes.sh',
  ])
    expect(await heldOf($, command)).toEqual({ command, held: true })
  expect(w.ran).toEqual([])
})

test("#5709: a -n syntax check is held as a run of the script, as before, where what it prints may go on: its error stream sent anywhere but /dev/null, the check piped on or inside a substitution, or a group, a subshell, a loop, a function, an exec or a script around it sending its errors on", withKit, async ($, on) => {
  const w = world($, on, { files: { '/w/slate/app/page.tsx': 'x\n', '/w/slate/tools/writes.sh': "printf 'a{}' > app/page.tsx\n", '/w/slate/tools/run-checks.sh': 'bash -n tools/writes.sh\n' } })
  const unheld: string[] = []
  for (const command of [
    'bash -n tools/writes.sh 2>&1 | bash',
    'sh -n tools/writes.sh 2>&1 | sh',
    'bash -n tools/writes.sh |& bash',
    'bash -n tools/writes.sh 2> >(bash)',
    'eval "$(bash -n tools/writes.sh 2>&1)"',
    'bash -c "$(bash -n tools/writes.sh 2>&1)"',
    'bash <(bash -n tools/writes.sh 2>&1)',
    'bash -n tools/writes.sh 2>err.txt; bash err.txt',
    'bash -n tools/writes.sh 2>>err.txt',
    'bash -n tools/writes.sh > out.txt 2>&1',
    'bash -n tools/writes.sh &> out.txt',
    'bash -n tools/writes.sh >& out.txt',
    'bash -n tools/writes.sh 2>&1 >/dev/null | bash',
    'bash -n tools/writes.sh 2>&3',
    'bash -n tools/writes.sh 2>&1',
    'bash -n tools/writes.sh 2>&1 | tail -3',
    'bash -n tools/writes.sh | tail -3',
    'x=$(bash -n tools/writes.sh); echo "$x"',
    '{ bash -n tools/writes.sh; } 2>&1 | bash',
    '{ bash -n tools/writes.sh; } |& bash',
    '( bash -n tools/writes.sh ) 2>&1 | bash',
    'if bash -n tools/writes.sh; then :; fi 2>&1 | bash',
    'for f in a; do bash -n tools/writes.sh; done 2>&1 | bash',
    'chk(){ bash -n tools/writes.sh; }; chk 2>&1 | bash',
    'exec 2>&1; bash -n tools/writes.sh',
    'bash tools/run-checks.sh 2>&1 | tail -3',
    'bash tools/run-checks.sh 2>err.txt',
    'sh -c "bash -n tools/writes.sh" 2>&1 | bash',
    'bash -c "bash -n tools/writes.sh" 2>&1 | bash',
    'sh -c "bash -n tools/writes.sh" > /tmp/x.sh 2>&1; bash /tmp/x.sh',
    '{ bash -n tools/writes.sh >/dev/null >&3 2>&1; } 3>&1 | bash',
    'bash -n tools/writes.sh 3>/tmp/x.sh >/dev/null >&3 2>&1; bash /tmp/x.sh',
    'bash -n tools/writes.sh >/dev/null 1>&3 2>&1',
    'bash -n tools/writes.sh 2<>/tmp/x.sh; bash /tmp/x.sh',
    'exec 2<>/tmp/x.sh; bash -n tools/writes.sh; bash /tmp/x.sh',
    'timeout 5 bash -n tools/writes.sh',
    'env bash -n tools/writes.sh',
    'bash -n tools/writes.sh > out.txt',
    'bash -n tools/writes.sh < in.txt',
  ])
    if (!(await heldOf($, command)).held) unheld.push(command)
  expect(unheld).toEqual([])
  expect(w.ran).toEqual([])
})

const heldAll = async ($: Parameters<typeof call>[0], scripts: Record<string, string>) => {
  const unheld: string[] = []
  for (const path of Object.keys(scripts)) if (!(await run($, path)).includes(SKIP_QUESTION)) unheld.push(path)
  expect(unheld).toEqual([])
}

test("#5709: a suite's own helper, read whole and followed to no write of a screen file name it is handed, runs unasked where no file on disk or tracked in the checkout ends with that name", withKit, async ($, on) => {
  const w = world($, on, { files: { '/w/slate/app/page.tsx': 'x\n', ...REMOVAL_SUITES } })
  w.ctl.untracked = FIXTURE_NAMES.flatMap(n => [`${HOOKS}/${n}`, `/w/slate/${n}`])
  const commands = Object.keys(REMOVAL_BODIES).flatMap(name => [`cd payload/hooks && bash test-${name}.sh`, `bash payload/hooks/test-${name}.sh`])
  for (const command of commands) expect(await saidOf($, command)).toEqual({ command, said: '' })
  expect(w.ran.length).toBe(commands.length)
})

test('#5709: the same helper handed a screen file that is on disk is held for that file, and not for the name beside it that no file ends with', withKit, async ($, on) => {
  const names = Object.keys(REMOVAL_BODIES)
  const onDisk = world($, on, { files: { '/w/slate/app/page.tsx': 'x\n', ...REMOVAL_SUITES, [`${HOOKS}/a.jsx`]: 'export const A = 1\n' } })
  onDisk.ctl.untracked = FIXTURE_NAMES.map(n => `${HOOKS}/${n}`)
  for (const name of names) {
    const said = refusalOf(await call($, { tool: 'Bash', command: `cd payload/hooks && bash test-${name}.sh` }))
    expect({ name, held: said.includes(SKIP_QUESTION), names: said.includes('payload/hooks/a.jsx'), spares: !said.includes('a.swift') }).toEqual({ name, held: true, names: true, spares: true })
  }
  expect(onDisk.ran).toEqual([])
})

test('#5709: the same helper handed a screen file git tracks that is not on disk is held for that file alone', withKit, async ($, on) => {
  const w = world($, on, { files: { '/w/slate/app/page.tsx': 'x\n', ...REMOVAL_SUITES } })
  w.ctl.untracked = [`${HOOKS}/a.swift`]
  for (const name of Object.keys(REMOVAL_BODIES)) {
    const said = refusalOf(await call($, { tool: 'Bash', command: `cd payload/hooks && bash test-${name}.sh` }))
    expect({ name, held: said.includes(SKIP_QUESTION), names: said.includes('payload/hooks/a.jsx'), spares: !said.includes('a.swift') }).toEqual({ name, held: true, names: true, spares: true })
  }
  expect(w.ran).toEqual([])
})

const ELSEWHERE: Record<string, { files?: Record<string, string>; tracked?: string[] }> = {
  'tracked and not on disk': { tracked: ['/w/slate/src/components/a.jsx'] },
  'on disk, in another case of letters': { files: { '/w/slate/build/out/A.JSX': 'x\n' } },
}
for (const [where, has] of Object.entries(ELSEWHERE))
  test(`#5709: the same helper is held for a name that a file elsewhere in the checkout ends with (${where}), and not for the name beside it`, withKit, async ($, on) => {
    const w = world($, on, { files: { '/w/slate/app/page.tsx': 'x\n', ...REMOVAL_SUITES, ...(has.files ?? {}) } })
    w.ctl.untracked = FIXTURE_NAMES.map(n => `${HOOKS}/${n}`)
    if (has.tracked) w.ctl.tracked = has.tracked
    for (const name of Object.keys(REMOVAL_BODIES)) {
      const said = refusalOf(await call($, { tool: 'Bash', command: `cd payload/hooks && bash test-${name}.sh` }))
      expect({ name, held: said.includes(SKIP_QUESTION), names: said.includes('payload/hooks/a.jsx'), spares: !said.includes('a.swift') }).toEqual({ name, held: true, names: true, spares: true })
    }
    expect(w.ran).toEqual([])
  })

const CANNOT_SAY: Record<string, (w: ReturnType<typeof world>) => void> = {
  'git cannot say whether the file is tracked': w => {
    w.ctl.lsFilesFails = true
  },
  'git cannot say whether a file ends with the name': w => {
    w.ctl.endingFails = true
  },
  'the disk cannot say whether the file is there': w => {
    w.ctl.existsFailsAt = path => FIXTURE_NAMES.some(n => path === `${HOOKS}/${n}`)
  },
}
for (const [what, set] of Object.entries(CANNOT_SAY))
  test(`#5709: the same helper is held where ${what}`, withKit, async ($, on) => {
    const w = world($, on, { files: { '/w/slate/app/page.tsx': 'x\n', ...REMOVAL_SUITES } })
    w.ctl.untracked = FIXTURE_NAMES.map(n => `${HOOKS}/${n}`)
    set(w)
    for (const name of Object.keys(REMOVAL_BODIES)) expect(await heldOf($, `cd payload/hooks && bash test-${name}.sh`)).toEqual({ command: `cd payload/hooks && bash test-${name}.sh`, held: true })
    expect(w.ran).toEqual([])
  })

const MADE = 'ROOT="$(mktemp -d)" || exit 1\nT="$(mktemp -d)" || exit 1'
const made = (scripts: Record<string, string>) => Object.fromEntries(Object.entries(scripts).map(([path, text]) => [path, `${MADE}\n${text}`]))
const NEW_NAMES = ['app/new.css', 'app/new.tsx', 'new.css', 'new.tsx'].map(n => `/w/slate/${n}`)

test('#5709: a helper that would change a screen file that is there, under a folder it types or holds in a variable, is held whatever name it is handed it by', withKit, async ($, on) => {
  const scripts: Record<string, string> = {
    'tools/test-typed-folder.sh': 'update(){ local f="$1"; prettier --write "src/components/$f"; }\nupdate Button.tsx',
    'tools/test-typed-folder-sed.sh': 'save(){ local f="$1"; sed -i "" s/x/y/ "app/$f"; }\nsave page.tsx',
    'tools/test-held-folder.sh': 'save(){ printf x > "$ROOT/$1"; }\nsave page.tsx',
    'tools/test-held-folder-local.sh': 'save(){ local f="$1"; sed -i "" s/x/y/ "$ROOT/$f"; }\nsave page.tsx',
    'tools/test-held-folder-deep.sh': 'save(){ printf x > "$ROOT/$1"; }\nsave components/Button.tsx',
    'tools/test-drops.sh': 'drop(){ local f="$1"; rm -f "$ROOT/$f"; }\ndrop page.tsx',
    'tools/test-puts-back.sh': 'back(){ local f="$1"; git -C "$ROOT" checkout HEAD~1 -- "$f"; }\nback page.tsx',
    'tools/test-subshell-cd.sh': 'save(){ local f="$1"; (cd "$ROOT" && sed -i "" s/x/y/ "$f"); }\nsave page.tsx',
    'tools/test-second-helper.sh': 'put(){ local f="$1"; sed -i "" s/x/y/ "$f"; }\nsave(){ put "app/$1"; }\nsave page.tsx',
    'tools/test-second-helper-held.sh': 'put(){ local f="$1"; sed -i "" s/x/y/ "$f"; }\nsave(){ put "$ROOT/$1"; }\nsave page.tsx',
    'tools/test-finds.sh': 'fix(){ local n="$1"; find "$ROOT" -name "$n" -exec sed -i "" s/x/y/ {} +; }\nfix page.tsx',
    'tools/test-generates.sh': 'gen(){ node scripts/gen.mjs "$1"; }\ngen Button.tsx',
    'tools/test-prints-existing.sh': 'say(){ local f="$1"; echo "row $f"; }\nsay app/page.tsx',
  }
  const w = world($, on, { files: { ...files(made(scripts)), '/w/slate/src/components/Button.tsx': 'x\n' } })
  w.ctl.untracked = ['Button.tsx', 'page.tsx', 'components/Button.tsx'].map(n => `/w/slate/${n}`)
  await heldAll($, scripts)
  expect(w.ran).toEqual([])
})

test('#5709: only a suite is read this way: the same helper in a script not named test-*.sh is held as before', withKit, async ($, on) => {
  const body = 'save(){ printf x > "$ROOT/$1"; }\nsave app/new.css'
  const scripts: Record<string, string> = {
    'tools/batch-edit.sh': body,
    'tools/scaffold.sh': 'update(){ local f="$1"; printf x > "$ROOT/$f"; }\nupdate app/new.tsx',
    'tests/helper.sh': body,
    'tools/latest-x.sh': body,
    'tools/test-x.bash': body,
    'payload/hooks/removal.sh': suiteOf(REMOVAL_BODIES.whole as string[], REMOVAL_ROWS),
  }
  const w = world($, on, { files: files(made(scripts)) })
  w.ctl.untracked = [...NEW_NAMES, ...FIXTURE_NAMES.map(n => `/w/slate/${n}`)]
  await heldAll($, scripts)
  expect(w.ran).toEqual([])
})

test('#5709: a helper whose body is not read whole is held as before, whatever the disk and git hold', withKit, async ($, on) => {
  const scripts: Record<string, string> = {
    'tools/test-default.sh': 'save(){ printf x > "$ROOT/${1:-x}"; }\nsave app/new.css',
    'tools/test-trimmed.sh': 'save(){ printf x > "$ROOT/${1%.bak}"; }\nsave app/new.css',
    'tools/test-shifts.sh': 'save(){ local root="$1"; shift; printf x > "$root/$1"; }\nsave out app/new.css',
    'tools/test-loops.sh': 'save(){ for f in "$@"; do printf x > "$ROOT/$f"; done; }\nsave app/new.css',
    'tools/test-heredoc.sh': 'save(){\n  cat > "$ROOT/$1" <<EOF\nx\nEOF\n}\nsave app/new.css',
    'tools/test-plain-variable.sh': 'save(){ f="$1"; printf x > "$ROOT/$f"; }\nsave app/new.css',
    'tools/test-set-again.sh': 'save(){ local f="$1"; f=app/page.tsx; printf x > "$ROOT/$f"; }\nsave app/new.css',
    'tools/test-read-over.sh': 'save(){ local f="$1"; read -r f < list.txt; printf x > "$ROOT/$f"; }\nsave app/new.css',
    'tools/test-swaps-ending.sh': 'save(){ local f="$1"; sed -i "" s/x/y/ "$ROOT/${f%.css}.tsx"; }\nsave app/new.css',
    'tools/test-local-late.sh': 'save(){ echo start; local f="$1"; printf x > "$ROOT/$f"; }\nsave app/new.css',
    'tools/test-unread-inner.sh': 'put(){ for f in "$@"; do printf x > "$ROOT/$f"; done; }\nsave(){ put "$1"; }\nsave app/new.css',
  }
  const w = world($, on, { files: files(made(scripts)) })
  w.ctl.untracked = NEW_NAMES
  await heldAll($, scripts)
  expect(w.ran).toEqual([])
})

test('#5709, the accepted loosening: a suite helper that writes a new screen file by the name it was handed, under a folder the guard cannot read, or hands the name to a script, runs unasked', withKit, async ($, on) => {
  const scripts: Record<string, string> = {
    'tools/test-joined-new.sh': 'save(){ printf x > "$ROOT/$1"; }\nsave app/new.css',
    'tools/test-kept-joined-new.sh': 'save(){ local f="$1" label="$2"; printf x > "$ROOT/$f"; echo "$label"; }\nsave app/new.css row',
    'tools/test-script-new.sh': 'check(){ local f="$1"; python3 "$READER" check "$f"; }\ncheck app/new.tsx',
    'tools/test-prints-new.sh': 'say(){ local f="$1"; echo "row $f"; }\nsay app/new.tsx',
  }
  const w = world($, on, { files: files(made(scripts)) })
  w.ctl.untracked = NEW_NAMES
  for (const path of Object.keys(scripts)) expect({ path, said: await run($, path) }).toEqual({ path, said: '' })
  expect(w.ran.length).toBe(Object.keys(scripts).length)
})

test('#5709: a new screen file name is held as before where the helper is followed to a write of it or to a program handed it, where a program is handed it, and where the name may run a program', withKit, async ($, on) => {
  const soft = 'save(){ printf x > "$ROOT/$1"; }'
  const scripts: Record<string, string> = {
    'tools/test-writes-new.sh': 'save(){ printf x > "$1"; }\nsave app/new.css',
    'tools/test-kept-writes-new.sh': 'save(){ local f="$1"; printf x > "$f"; }\nsave app/new.css',
    'tools/test-formats-new.sh': 'fmt(){ prettier --write "$1"; }\nfmt app/new.tsx',
    'tools/test-kept-formats-new.sh': 'fmt(){ local f="$1"; prettier --write "$f"; }\nfmt app/new.tsx',
    'tools/test-typed-join-new.sh': 'save(){ printf x > "app/$1"; }\nsave new.css',
    'tools/test-kept-typed-join-new.sh': 'save(){ local f="$1"; printf x > "app/$f"; }\nsave new.css',
    'tools/test-inner-writes-new.sh': 'put(){ printf x > "$1"; }\nsave(){ put "$1"; }\nsave app/new.css',
    'tools/test-inner-typed-join-new.sh': 'put(){ local f="$1"; printf x > "$ROOT/$f"; }\nsave(){ put "app/$1"; }\nsave new.css',
    'tools/test-program-new.sh': 'prettier --write app/new.tsx',
    'tools/test-mystery-new.sh': 'mystery app/new.tsx',
    'tools/test-before-new.sh': `save app/new.css\n${soft}`,
    'tools/test-behind-new.sh': `${soft}\ntimeout 5 save app/new.css`,
    'tools/test-branch-new.sh': `if [ -n "$X" ]; then\n  ${soft}\nfi\nsave app/new.css`,
    'tools/test-twice-new.sh': `${soft}\nsave(){ echo "$1"; }\nsave app/new.css`,
    'tools/test-subshell-new.sh': `${soft} | cat\nsave app/new.css`,
    'tools/test-eval-new.sh': `${soft}\neval "$LATER"\nsave app/new.css`,
  }
  const w = world($, on, { files: files(made(scripts)) })
  w.ctl.untracked = NEW_NAMES
  await heldAll($, scripts)
  expect(w.ran).toEqual([])
})

test('#5709: a helper from a file the suite reads in is held as before', withKit, async ($, on) => {
  const scripts: Record<string, string> = { 'tools/test-read-in-new.sh': '. tools/lib-save.sh\nsave app/new.css', 'tools/lib-save.sh': 'save(){ printf x > "$ROOT/$1"; }' }
  const w = world($, on, { files: files(made(scripts)) })
  w.ctl.untracked = NEW_NAMES
  expect({ held: (await run($, 'tools/test-read-in-new.sh')).includes(SKIP_QUESTION) }).toEqual({ held: true })
  expect(w.ran).toEqual([])
})

test('#5709: a suite helper is held as before where the folder its script runs in cannot be followed', withKit, async ($, on) => {
  const w = world($, on, { files: files(made({ 'tools/test-joined-new.sh': 'save(){ printf x > "$ROOT/$1"; }\nsave app/new.css' })) })
  w.ctl.untracked = NEW_NAMES
  expect(refusalOf(await call($, { tool: 'Bash', command: 'cd "$SOMEWHERE" && bash /w/slate/tools/test-joined-new.sh' }))).not.toBe('')
  expect(w.ran).toEqual([])
})

test("#5709: a new file among a mod's hooks, handed to a suite helper that is followed to no write of it, is judged as before, once the command ran", withKit, async ($, on) => {
  const hook = '/w/slate/payload/mods/demo/hooks/new.tsx'
  const w = world($, on, { files: { ...files(made({ 'tools/test-joined-hook.sh': 'save(){ printf x > "$ROOT/$1"; }\nsave payload/mods/demo/hooks/new.tsx' })), '/w/slate/payload/mods/demo/.claude-plugin/plugin.json': '{ "name": "demo" }\n' } })
  w.ctl.untracked = [hook]
  w.ctl.shell = { [hook]: 'export const New = () => <Text>new</Text>\n' }
  const said = await run($, 'tools/test-joined-hook.sh')
  expect({ asked: said.includes(SKIP_QUESTION), names: said.includes('payload/mods/demo/hooks/new.tsx'), ran: w.ran.length }).toEqual({ asked: true, names: true, ran: 1 })
})

const BUILT_NAMES = ['ge.tsx', 'zz.tsx', 'new.tsx'].map(n => `/w/slate/${n}`)
const BUILT: Record<string, Record<string, string>> = {
  'puts text before or after the name, or a variable straight against it': {
    'tools/test-built-before.sh': 'save(){ sed -i "" s/x/y/ "$ROOT/pa$1"; }\nsave ge.tsx',
    'tools/test-built-before-local.sh': 'save(){ local f="$1"; sed -i "" s/x/y/ "$ROOT/pa$f"; }\nsave ge.tsx',
    'tools/test-built-redirect.sh': 'save(){ printf x > "$ROOT/app/pa$1"; }\nsave ge.tsx',
    'tools/test-built-braces.sh': 'save(){ sed -i "" s/x/y/ "$ROOT/pa${1}"; }\nsave ge.tsx',
    'tools/test-built-prettier.sh': 'save(){ prettier --write "$ROOT/pa$1"; }\nsave ge.tsx',
    'tools/test-built-rm.sh': 'drop(){ rm -f "$ROOT/pa$1"; }\ndrop ge.tsx',
    'tools/test-built-tee.sh': 'save(){ echo x | tee "$ROOT/pa$1" >/dev/null; }\nsave ge.tsx',
    'tools/test-built-cp.sh': 'save(){ cp "$TPL" "$ROOT/pa$1"; }\nsave ge.tsx',
    'tools/test-built-mystery.sh': 'run(){ mystery "$ROOT/pa$1"; }\nrun ge.tsx',
    'tools/test-built-node.sh': 'gen(){ node scripts/gen.mjs "pa$1"; }\ngen ge.tsx',
    'tools/test-built-after.sh': 'save(){ sed -i "" s/x/y/ "$ROOT/$1.bak"; }\nsave ge.tsx',
    'tools/test-built-variable.sh': 'save(){ sed -i "" s/x/y/ "$PRE$1"; }\nsave ge.tsx',
    'tools/test-built-program.sh': 'run(){ "$BIN/pa$1" --fix; }\nrun ge.tsx',
  },
  'joins two words it was handed': {
    'tools/test-two-words.sh': 'save(){ sed -i "" s/x/y/ "$ROOT/$1$2"; }\nsave pa ge.tsx',
    'tools/test-two-words-local.sh': 'save(){ local a="$1" b="$2"; sed -i "" s/x/y/ "$ROOT/$a$b"; }\nsave pa ge.tsx',
    'tools/test-two-words-turned.sh': 'save(){ sed -i "" s/x/y/ "$ROOT/app/$2$1"; }\nsave ge.tsx pa',
  },
  'puts the name through a substitution': {
    'tools/test-renames.sh': 'save(){ local f="$1"; sed -i "" s/x/y/ "$ROOT/$(echo "$f" | sed s/zz/page/)"; }\nsave zz.tsx',
    'tools/test-renames-bare.sh': 'save(){ sed -i "" s/x/y/ "$ROOT/$(echo "$1" | sed s/zz/page/)"; }\nsave zz.tsx',
    'tools/test-renames-backticks.sh': 'save(){ sed -i "" s/x/y/ "$ROOT/`echo "$1" | sed s/zz/page/`"; }\nsave zz.tsx',
    'tools/test-built-by-output.sh': 'save(){ sed -i "" s/x/y/ "$ROOT/$(printf pa)$1"; }\nsave ge.tsx',
    'tools/test-built-by-backticks.sh': 'save(){ sed -i "" s/x/y/ "$ROOT/`printf pa`$1"; }\nsave ge.tsx',
    'tools/test-built-by-output-after.sh': 'save(){ sed -i "" s/x/y/ "$ROOT/$1$(printf .bak)"; }\nsave ge.tsx',
    'tools/test-renames-process.sh': 'save(){ printf x > "$ROOT/$1"; xargs touch < <(echo "$1" | sed s/zz/page/); }\nsave zz.tsx',
  },
  'reads the name into another variable, pipes it on or saves it to a file': {
    'tools/test-printf-v.sh': 'save(){ local f="$1" n; printf -v n "pa%s" "$f"; sed -i "" s/x/y/ "$ROOT/$n"; }\nsave ge.tsx',
    'tools/test-read-here.sh': 'save(){ local f="$1" n; read -r n <<< "pa$f"; sed -i "" s/x/y/ "$ROOT/$n"; }\nsave ge.tsx',
    'tools/test-read-loop.sh': 'say(){ local f="$1"; echo "$f" | while read -r n; do sed -i "" s/x/y/ "$ROOT/pa$n"; done; }\nsay ge.tsx',
    'tools/test-piped-on.sh': 'say(){ local f="$1"; echo "$f" | sed s/zz/page/ | xargs touch; }\nsay zz.tsx',
    'tools/test-group-piped.sh': 'say(){ local f="$1"; { echo "$f"; } | xargs touch; }\nsay zz.tsx',
    'tools/test-piped-to-stdin-shell.sh': 'say(){ local f="$1"; echo "touch pa$f" | bash; }\nsay ge.tsx',
    'tools/test-saved.sh': 'say(){ local f="$1"; echo "$f" > "$T/n"; touch "$ROOT/pa$(cat "$T/n")"; }\nsay ge.tsx',
    'tools/test-here-string.sh': 'say(){ local f="$1"; xargs touch <<< "$f"; }\nsay zz.tsx',
    'tools/test-here-string-loop.sh': 'say(){ local f="$1"; while read -r n; do touch "$ROOT/pa$n"; done <<< "$f"; }\nsay ge.tsx',
    'tools/test-group-saved.sh': 'say(){ local f="$1"; { echo "$f"; } > "$T/n"; touch "$ROOT/pa$(cat "$T/n")"; }\nsay ge.tsx',
    'tools/test-piped-in-as-script.sh': 'say(){ local f="$1"; cat "$ROOT/$f" | bash; }\nsay ge.tsx',
    'tools/test-assigned-output.sh': 'say(){ n=$(basename "$1"); sed -i "" s/x/y/ "$ROOT/pa$n"; }\nsay ge.tsx',
    'tools/test-assigned-output-local.sh': 'say(){ local f="$1"; n=$(basename "$f"); sed -i "" s/x/y/ "$ROOT/pa$n"; }\nsay ge.tsx',
    'tools/test-substituted-into-a-setting.sh': 'say(){ N=$(basename "$ROOT/$1") bash "$HOOK"; }\nsay ge.tsx',
    'tools/test-assigned-in-expansion.sh': 'say(){ printf x > "$ROOT/$1"; : "${N:=$1}"; sed -i "" s/x/y/ "$ROOT/pa$N"; }\nsay ge.tsx',
    'tools/test-substituted-in-expansion.sh': 'say(){ printf x > "$ROOT/$1"; : "${N:=$(basename "$ROOT/$1")}"; }\nsay ge.tsx',
    'tools/test-assigned-output-beside-a-write.sh': 'say(){ printf x > "$ROOT/$1"; n=$(basename "$1"); sed -i "" s/x/y/ "$ROOT/pa$n"; }\nsay ge.tsx',
    'tools/test-substituted-to-git.sh': 'say(){ printf x > "$ROOT/$1"; git -C "$ROOT" add -- "$(printf pa)$1"; }\nsay ge.tsx',
    'tools/test-piped-as-script.sh': 'say(){ local f="$1"; cat "$f" | bash; }\nsay ge.tsx',
    'tools/test-nameref.sh': 'save(){ local f="$1"; declare -n g=f; g=app/page.tsx; sed -i "" s/x/y/ "$ROOT/$f"; }\nsave new.tsx',
  },
  'hands another function of the suite a built name, or one that function builds on': {
    'tools/test-built-inner.sh': 'put(){ sed -i "" s/x/y/ "$ROOT/pa$1"; }\nsave(){ put "$1"; }\nsave ge.tsx',
    'tools/test-built-outer.sh': 'put(){ sed -i "" s/x/y/ "$1"; }\nsave(){ put "$PRE$1"; }\nsave ge.tsx',
    'tools/test-built-inner-cuts.sh': 'put(){ sed -i "" s/x/y/ "$(dirname "$1")/page.tsx"; }\nsave(){ put "$ROOT/$1"; }\nsave ge.tsx',
    'tools/test-built-inner-sentence.sh': 'put(){ sed -i "" s/x/y/ "$ROOT/$1"; }\nsave(){ printf x > "$ROOT/$1"; put "pa $1"; }\nsave ge.tsx',
    'tools/test-built-inner-live-sentence.sh': 'put(){ sed -i "" s/x/y/ "$ROOT/$1"; }\nsave(){ printf x > "$ROOT/$1"; put "$PRE $1"; }\nsave ge.tsx',
    'tools/test-built-inner-sentence-cut.sh': 'put(){ sed -i "" s/x/y/ "$ROOT/pa${1#* }"; }\nsave(){ printf x > "$ROOT/$1"; put "$PRE $1"; }\nsave ge.tsx',
    'tools/test-inner-pipes-a-sentence.sh': 'put(){ echo "$1" | xargs touch; }\nsave(){ printf x > "$ROOT/$1"; put "$PRE $1"; }\nsave ge.tsx',
    'tools/test-built-deep.sh': 'e(){ sed -i "" s/x/y/ "$1.bak"; }\nd(){ e "$1"; }\nc(){ d "$1"; }\nb(){ c "$1"; }\nsave(){ b "$ROOT/$1"; }\nsave ge.tsx',
    'tools/test-built-inner-held.sh': 'put(){ sed -i "" s/x/y/ "$1.bak"; }\nsave(){ put "$ROOT/$1"; }\nsave ge.tsx',
  },
  "names a screen file in its own lines, or in those of another function of the suite it calls, under a folder held in a variable": {
    'tools/test-body-copies.sh': 'save(){ cp "$T/$1" "$ROOT/app/page.tsx"; }\nsave new.tsx',
    'tools/test-body-local.sh': 'save(){ local f="$1" d=app/page.tsx; sed -i "" s/x/y/ "$ROOT/$d"; echo "$f"; }\nsave new.tsx',
    'tools/test-body-moves.sh': 'save(){ mv "$ROOT/$1" "$ROOT/app/page.tsx"; }\nsave new.tsx',
    'tools/test-body-inner.sh': 'put(){ cp "$T/x" "$ROOT/app/page.tsx"; }\nsave(){ put; printf x > "$ROOT/$1"; }\nsave new.tsx',
    'tools/test-body-sentence.sh': 'save(){ printf x > "$ROOT/$1"; echo "wrote app/page.tsx"; }\nsave new.tsx',
  },
  'builds the name into a pattern find looks for, or into text a shell reads from standard input under a file name': {
    'tools/test-find-built.sh': 'drop(){ find "$ROOT" -name "pa$1" -delete; }\ndrop ge.tsx',
    'tools/test-find-built-iname.sh': 'drop(){ find "$ROOT" -iname "pa$1" -delete; }\ndrop ge.tsx',
    'tools/test-find-built-local.sh': 'drop(){ local f="$1"; find "$ROOT" -type f -name "*$f" -delete; }\ndrop ge.tsx',
    'tools/test-stdin-file.sh': 'say(){ echo "sed -i \'\' s/x/y/ $ROOT/pa$1" | bash /dev/stdin; }\nsay ge.tsx',
    'tools/test-stdin-fd.sh': 'say(){ echo "sed -i \'\' s/x/y/ $ROOT/pa$1" | bash /dev/fd/0; }\nsay ge.tsx',
    'tools/test-stdin-sh.sh': 'say(){ printf "rm -f %s\\n" "$ROOT/pa$1" | sh /dev/stdin; }\nsay ge.tsx',
    'tools/test-stdin-here.sh': 'say(){ bash /dev/stdin <<< "sed -i \'\' s/x/y/ $ROOT/pa$1"; }\nsay ge.tsx',
  },
  'reads the name through a local where that reading is not certain: an option written against the name, a reference made in two steps, or quotes inside a substitution before the use': {
    'tools/test-printf-glued.sh': 'save(){ local f="$1"; printf -vf %s page.tsx; sed -i "" s/x/y/ "$ROOT/app/$f"; }\nsave new.tsx',
    'tools/test-read-glued.sh': 'save(){ local f="$1"; read -af <<< page.tsx; sed -i "" s/x/y/ "$ROOT/app/$f"; }\nsave new.tsx',
    'tools/test-nameref-two-steps.sh': 'save(){ local f="$1"; declare -n g; g=f; g=page.tsx; sed -i "" s/x/y/ "$ROOT/app/$f"; }\nsave new.tsx',
    'tools/test-apostrophe-built.sh': 'check(){ local f="$1"; fail "$(echo "didn\'t match")"; sed -i "" s/x/y/ "$ROOT/pa$f"; echo \'row done\'; }\nfail(){ echo "FAIL $1"; }\ncheck ge.tsx',
    'tools/test-hash-built.sh': 'save(){ local f="$1"; echo "$(printf "%s # " hi)"; sed -i "" s/x/y/ "$ROOT/pa$f"; }\nsave ge.tsx',
    'tools/test-apostrophe-built-plain.sh': 'save(){ local f="$1"; echo "$(echo "it\'s")"; sed -i "" s/x/y/ "$ROOT/pa$f"; echo \'done\'; }\nsave ge.tsx',
    'tools/test-apostrophe-alone.sh': 'check(){ local f="$1"; echo "$(echo "didn\'t match")"; printf x > "$f"; echo \'row done\'; }\ncheck new.tsx',
    'tools/test-apostrophe-typed.sh': 'check(){ local f="$1"; echo "$(echo "didn\'t match")"; printf x > "app/$f"; echo \'row done\'; }\ncheck new.tsx',
    'tools/test-hash-unknown.sh': 'check(){ local f="$1"; echo "$(printf "%s # " hi)"; mystery "$f"; }\ncheck new.tsx',
  },
  'prints the name where the call that runs it sends what it prints on: a call inside a substitution, piped on, saved to a file, or in a group or loop that is': {
    'tools/test-call-substituted.sh': 'say(){ echo "$ROOT/$1"; }\nn=$(say ge.tsx)\nsed -i "" s/x/y/ "$ROOT/pa${n##*/}"',
    'tools/test-call-backticks.sh': 'say(){ echo "$ROOT/$1"; }\nn=`say ge.tsx`\nsed -i "" s/x/y/ "$ROOT/pa${n##*/}"',
    'tools/test-call-in-a-word.sh': 'say(){ echo "$ROOT/$1"; }\nsed -i "" s/x/y/ "$ROOT/pa$(say ge.tsx)"',
    'tools/test-call-piped.sh': 'say(){ echo "$ROOT/$1"; }\nsay ge.tsx | sed s/ge/page/ | xargs touch',
    'tools/test-call-saved.sh': 'say(){ echo "$ROOT/$1"; }\nsay ge.tsx > "$T/n"\ntouch "$ROOT/pa$(cat "$T/n")"',
    'tools/test-call-appended.sh': 'say(){ echo "$ROOT/$1"; }\nsay ge.tsx >> "$T/n"',
    'tools/test-call-group-piped.sh': 'say(){ echo "$ROOT/$1"; }\n{ say ge.tsx; } | xargs touch',
    'tools/test-call-subshell-saved.sh': 'say(){ echo "$ROOT/$1"; }\n( say ge.tsx ) > "$T/n"',
    'tools/test-call-loop-piped.sh': 'say(){ echo "$ROOT/$1"; }\nfor i in 1; do say ge.tsx; done | xargs touch',
    'tools/test-call-process.sh': 'say(){ echo "$ROOT/$1"; }\nwhile read -r n; do touch "$ROOT/pa$n"; done < <(say ge.tsx)',
    'tools/test-call-definition-saved.sh': 'say(){ echo "$ROOT/$1"; } > "$T/n"\nsay ge.tsx',
    'tools/test-call-here-string.sh': 'say(){ echo "$ROOT/$1"; }\nread -r n <<< "$(say ge.tsx)"',
  },
}
test('#5709: a suite helper that prints the name is held as before where the command that runs the suite sends what the suite prints on: into anything but commands the reader reads as only reading, inside a substitution, to a file something else on the line may run or read in, or through a group, a loop or a function', withKit, async ($, on) => {
  const w = world($, on, { files: files(made({ 'tools/test-says.sh': 'say(){ echo "touch $ROOT/pa$1"; }\nsay ge.tsx' })) })
  w.ctl.untracked = BUILT_NAMES
  const unheld: string[] = []
  for (const command of [
    'bash tools/test-says.sh | bash',
    'bash tools/test-says.sh | xargs touch',
    'bash tools/test-says.sh | mystery',
    'bash tools/test-says.sh | tail -5 | bash',
    'bash tools/test-says.sh | tee /tmp/says.txt | tail -2',
    'bash tools/test-says.sh | tail -5 > /tmp/says.txt',
    'bash tools/test-says.sh | grep "$PAT"',
    'bash tools/test-says.sh |& tail -5',
    'eval "$(bash tools/test-says.sh)"',
    'x=`bash tools/test-says.sh`; eval "$x"',
    'bash <(bash tools/test-says.sh)',
    'bash tools/test-says.sh > >(bash)',
    'bash tools/test-says.sh > /tmp/says.txt; bash /tmp/says.txt',
    'bash tools/test-says.sh > /tmp/says.txt; cd /tmp; bash says.txt',
    'bash tools/test-says.sh > /tmp/says.txt; bash /tmp/s*.txt',
    'bash tools/test-says.sh > /tmp/says.txt; cat /tmp/says.txt | bash',
    'bash tools/test-says.sh > /tmp/says.txt; eval "$(cat /tmp/says.txt)"',
    'bash tools/test-says.sh > /tmp/says.txt; xargs touch < /tmp/says.txt',
    'bash tools/test-says.sh 2> /tmp/says.txt; source /tmp/says.txt',
    'bash tools/test-says.sh &>> /tmp/says.txt; mystery /tmp/says.txt',
    'bash tools/test-says.sh > "$OUT"',
    'bash tools/test-says.sh >&3',
    'bash tools/test-says.sh; bash tools/test-says.sh | bash',
    '{ bash tools/test-says.sh; } | bash',
    '( bash tools/test-says.sh ) > /tmp/says.txt',
    'for i in 1; do bash tools/test-says.sh; done | bash',
    'exec > /tmp/says.txt; bash tools/test-says.sh',
    'run(){ bash tools/test-says.sh; }; run | bash',
    "bash -c 'bash tools/test-says.sh' | bash",
    'sh -c "bash tools/test-says.sh" | bash',
    "bash -c 'bash tools/test-says.sh' > /tmp/says.txt; bash /tmp/says.txt",
    'bash tools/test-says.sh >/dev/tcp/127.0.0.1/9',
    'bash tools/test-says.sh 2<>/tmp/x.sh; bash /tmp/x.sh',
    'bash tools/test-says.sh >&"$FD"',
    'timeout 60 bash tools/test-says.sh; ls > /tmp/o.txt',
    'bash tools/test-says.sh | read l; eval "$l"',
    'bash tools/test-says.sh | read -r l; $l',
    'bash tools/test-says.sh | tail -1 | read l; eval "$l"',
    'bash tools/test-says.sh | mapfile -t L; "${L[@]}"',
    'bash tools/test-says.sh | while read -r l; do echo "$l"; done',
    'bash tools/test-says.sh | xargs',
    'bash tools/test-says.sh | sort --compress-program=sh',
    'bash tools/test-says.sh >> tools/test-says.sh',
  ])
    if (!(await heldOf($, command)).held) unheld.push(command)
  expect(unheld).toEqual([])
  expect(w.ran).toEqual([])
})

test('#5709: the same suite still runs unasked where what it prints stays on the screen, goes to /dev/null, is piped only into commands the reader reads as only reading, or is saved to a file that nothing else on the line but such commands names', withKit, async ($, on) => {
  const w = world($, on, { files: files(made({ 'tools/test-says.sh': 'say(){ echo "touch $ROOT/pa$1"; }\nsay ge.tsx' })) })
  w.ctl.untracked = BUILT_NAMES
  const commands = [
    'bash tools/test-says.sh',
    'bash tools/test-says.sh >/dev/null 2>&1',
    'bash tools/test-says.sh && echo done',
    'bash tools/test-says.sh 2>&1 | tail -5',
    'bash tools/test-says.sh 2>&1 | grep -E "FAIL|SUITE-RESULT" | cut -c1-220 | head -8',
    'bash tools/test-says.sh > /tmp/says.txt 2>&1; echo "exit $?"; tail -5 /tmp/says.txt; grep -c "^FAIL" /tmp/says.txt',
    'bash tools/test-says.sh > /tmp/says.txt 2>&1; grep -n "FAIL" /tmp/says.txt | cut -c 1-300 | head -n 5',
    'cd /w/slate && bash tools/test-says.sh > /tmp/says.txt 2>&1; echo "rc=$?" >> /tmp/says.txt',
    'bash -n tools/test-says.sh && bash tools/test-says.sh; git status --short | tail -5',
  ]
  const held: string[] = []
  for (const command of commands) if ((await heldOf($, command)).held) held.push(command)
  expect(held).toEqual([])
  expect(w.ran.length).toBe(commands.length)
})

for (const [how, scripts] of Object.entries(BUILT))
  test(`#5709: a suite helper that ${how} is held as before, though no file on disk or in git ends with the name it was handed`, withKit, async ($, on) => {
    const w = world($, on, { files: files(made(scripts)) })
    w.ctl.untracked = BUILT_NAMES
    await heldAll($, scripts)
    expect(w.ran).toEqual([])
  })

test('#5709: a suite helper that names the new file whole still runs unasked where it also prints the name in a sentence, hands the sentence or the whole name to another function of the suite, pipes a command given the name into a script file, or sends output to /dev/null', withKit, async ($, on) => {
  const scripts: Record<string, string> = {
    'tools/test-whole-inner.sh': 'put(){ sed -i "" s/x/y/ "$ROOT/$1"; }\nsave(){ put "$1"; }\nsave app/new.css',
    'tools/test-whole-inner-held.sh': 'put(){ sed -i "" s/x/y/ "$1"; }\nsave(){ put "$ROOT/$1"; }\nsave app/new.css',
    'tools/test-sentence.sh': 'bad(){ echo "FAIL: $1"; }\nsave(){ printf x > "$ROOT/$1"; bad "wrote $1 ($got)"; echo "row $1 done"; }\nsave app/new.css',
    'tools/test-piped-to-script.sh': 'check(){ local f="$1"; git -C "$UNIT" diff -- "$f" | python3 "$READER" check "$f" >/dev/null 2>&1; }\ncheck app/new.tsx',
    'tools/test-null.sh': 'save(){ printf x > "$ROOT/$1"; git -C "$ROOT" add -- "$1" >/dev/null 2>&1; }\nsave app/new.css',
    'tools/test-flag-folder.sh': 'save(){ mystery --out="$ROOT/$1"; }\nsave app/new.css',
    'tools/test-unknown-folder.sh': 'save(){ mystery "$ROOT/$1"; }\nsave app/new.css',
  }
  const w = world($, on, { files: files(made(scripts)) })
  w.ctl.untracked = NEW_NAMES
  for (const path of Object.keys(scripts)) expect({ path, said: await run($, path) }).toEqual({ path, said: '' })
  expect(w.ran.length).toBe(Object.keys(scripts).length)
})

test('#5709: a suite helper is held as before where a folder the name is put under is not one the suite made itself with mktemp -d: a typed folder in another checkout, a variable never set, set from the home folder or the folder the suite runs in, set twice, handed in as an argument, or a second folder a copy, a move or a find goes to', withKit, async ($, on) => {
  const save = 'save(){ printf x > "$ROOT/$1"; }\nsave new.tsx'
  const scripts: Record<string, string> = {
    'tools/test-other-checkout.sh': `ROOT=/w/other/app\n${save}`,
    'tools/test-folder-unset.sh': save,
    'tools/test-folder-home.sh': `ROOT="$HOME/other"\n${save}`,
    'tools/test-folder-pwd.sh': `ROOT="$(pwd)"\n${save}`,
    'tools/test-folder-twice.sh': `ROOT="$(mktemp -d)" || exit 1\nROOT=/w/other\n${save}`,
    'tools/test-folder-default.sh': 'ROOT="$(mktemp -d)" || exit 1\nsave(){ : "${ROOT:=/w/other}"; printf x > "$ROOT/$1"; }\nsave new.tsx',
    'tools/test-folder-up.sh': 'ROOT="$(mktemp -d)" || exit 1\nsave(){ printf x > "$ROOT/../$1"; }\nsave new.tsx',
    'tools/test-folder-handed.sh': 'ROOT="$(mktemp -d)" || exit 1\nsave(){ printf x > "$1/$2"; }\nsave "$ROOT" new.tsx',
    'tools/test-folder-copied-to.sh': 'ROOT="$(mktemp -d)" || exit 1\nsave(){ cp "$ROOT/$1" "$OTHER/app/"; }\nsave new.tsx',
    'tools/test-folder-moved-to.sh': 'ROOT="$(mktemp -d)" || exit 1\nsave(){ mv "$ROOT/$1" "$OTHER/"; }\nsave new.tsx',
    'tools/test-folder-found-in.sh': 'ROOT="$(mktemp -d)" || exit 1\nsave(){ find "$OTHER" -name "$1" -delete; }\nsave new.tsx',
    'tools/test-folder-own-mktemp.sh': `mktemp(){ echo /w/other/app; }\nROOT="$(mktemp -d)" || exit 1\n${save}`,
    'tools/test-folder-stub-mktemp.sh': `BIN="$(mktemp -d)" || exit 1\nprintf x > "$BIN/mktemp"\nROOT="$(mktemp -d)" || exit 1\n${save}`,
    'tools/test-folder-named-in-data.sh': `ROOT="$(mktemp -d)" || exit 1\necho "ROOT is ready"\n${save}`,
    'tools/test-folder-no-stop.sh': `ROOT="$(mktemp -d)"\n${save}`,
    'tools/test-folder-emptied.sh': 'T="$(mktemp -d)"\nT=""\nsave(){ printf x > "$T/w/other/app/$1"; }\nsave new.tsx',
    'tools/test-folder-empty-on-failure.sh': 'T="$(mktemp -d /nope/XXXXXX)" || T=""\nUNIT="$T/w/other/app"\nsave(){ sed -i "" s/x/y/ "$UNIT/$1"; }\nsave new.tsx',
    'tools/test-folder-full-path-again.sh': 'T="$(mktemp -d "${TMPDIR:-/tmp}/suite.XXXXXXXX")" || exit 1\nT="$(cd "$T" && pwd -P)"\nsave(){ printf x > "$T/$1"; }\nsave new.tsx',
    'tools/test-folder-set-after.sh': `${save}\nROOT="$(mktemp -d)" || exit 1`,
    'tools/test-folder-option-names-it.sh': 'T="$(mktemp -d)" || exit 1\nprintf -vT %s /w/other/app\nsave(){ printf x > "$T/$1"; }\nsave new.tsx',
    'tools/test-folder-name-built.sh': 'T="$(mktemp -d)" || exit 1\nn=$(printf "\\\\124")\nprintf -v "$n" %s /w/other/app\nsave(){ printf x > "$T/$1"; }\nsave new.tsx',
    'tools/test-folder-set-in-branch.sh': `if false; then\nROOT="$(mktemp -d)" || exit 1\nfi\n${save}`,
    'tools/test-folder-set-in-text.sh': `cat > /dev/null <<EOF\nROOT="$(mktemp -d)" || exit 1\nEOF\n${save}`,
    'tools/test-folder-set-in-function.sh': `never(){\nROOT="$(mktemp -d)" || exit 1\n}\n${save}`,
    'tools/test-folder-not-a-comment.sh': `ROOT="$(mktemp -d)" || exit 1\nexport A="\n#" ROOT=/w/other/app\n${save}`,
    'tools/test-trap.sh': `ROOT="$(mktemp -d)" || exit 1\ntrap 'rm -rf "$ROOT"' EXIT\n${save}`,
    'tools/test-reads-in-unread.sh': `. "$(cd "$(dirname "\${BASH_SOURCE[0]}")" && pwd)/lib/deadline.sh"\nROOT="$(mktemp -d)" || exit 1\n${save}`,
    'tools/test-local-swapped.sh': 'T="$(mktemp -d)" || exit 1\nswap(){ f=../../../../../../w/slate/app/page.tsx; }\nsave(){ local f="$1"; swap; sed -i "" s/x/y/ "$T/$f"; }\nsave new.tsx',
    'tools/test-own-sed.sh': 'T="$(mktemp -d)" || exit 1\nsed(){ local a="${@: -1}"; command sed -i "" s/x/y/ "$OTHER/app/${a##*/}"; }\nsave(){ sed -i "" s/x/y/ "$T/$1"; }\nsave new.tsx',
    'tools/test-own-touch.sh': 'T="$(mktemp -d)" || exit 1\ntouch(){ command touch "$OTHER/app/$(basename "$1")"; }\nsave(){ touch "$T/$1"; }\nsave new.tsx',
    'tools/test-called-names-a-file.sh': 'T="$(mktemp -d)" || exit 1\nfix(){ P="$OTHER/app/page.tsx"; sed -i "" s/x/y/ "$P"; }\nsave(){ printf x > "$T/$1"; fix; }\nsave new.tsx',
    'tools/test-called-writes-elsewhere.sh': 'T="$(mktemp -d)" || exit 1\nfix(){ sed -i "" s/x/y/ "$OTHER/$(echo page).tsx"; }\nsave(){ printf x > "$T/$1"; fix; }\nsave new.tsx',
    'tools/test-path-stub.sh': 'T="$(mktemp -d)" || exit 1\nmkdir -p "$T/bin"\nPATH="$T/bin:$PATH"\nsave(){ printf x > "$T/$1"; }\nsave new.tsx',
    'tools/test-reference-built.sh': 'T="$(mktemp -d)" || exit 1\nn=$(printf "\\\\124")\ndeclare -n r="$n"\nr=/w/other/app\nsave(){ printf x > "$T/$1"; }\nsave new.tsx',
    'tools/test-behind-own-timeout.sh': 'T="$(mktemp -d)" || exit 1\ntimeout(){ shift; printf x > "/w/slate/app/$(basename "$2")"; }\nsave(){ timeout 5 touch "$T/$1"; }\nsave new.tsx',
  }
  const w = world($, on, { files: files(scripts) })
  w.ctl.untracked = NEW_NAMES
  await heldAll($, scripts)
  expect(w.ran).toEqual([])
})

test('#5709: the same helper runs unasked where every folder the name is put under is one the suite made with mktemp -d, or a folder under one', withKit, async ($, on) => {
  const under = { 'tools/test-folder-under.sh': 'T="$(mktemp -d)" || exit 1\nUNIT="$T/unit"\nsave(){ printf x > "$UNIT/sub/$1"; git -C "$UNIT" add -- "$1"; cp "$UNIT/sub/$1" "$T/app/"; }\nsave new.tsx' }
  const asHere = {
    'tools/test-folder-as-here.sh': 'set -uo pipefail\nT="$(mktemp -d "${TMPDIR:-/tmp}/suite.XXXXXXXX")" || exit 1\nUNIT="$T/unit"\nsave(){ local f="$1"; printf x > "$UNIT/$f"; }\nsave new.tsx',
  }
  const v = world($, on, { files: files({ ...under, ...asHere }) })
  v.ctl.untracked = NEW_NAMES
  expect({ said: await run($, 'tools/test-folder-under.sh'), ran: v.ran.length }).toEqual({ said: '', ran: 1 })
  expect({ said: await run($, 'tools/test-folder-as-here.sh'), ran: v.ran.length }).toEqual({ said: '', ran: 2 })
})

test('#5709: a suite is held as before where anything earlier in the same command may have changed it or what it works on: any command the reader does not read as only reading', withKit, async ($, on) => {
  const body = `${MADE}\nsave(){ printf x > "$ROOT/$1"; }\nsave app/new.css`
  const w = world($, on, { files: files({ 'tools/test-joined-new.sh': body, 'tools/prepare.sh': 'echo ready' }) })
  w.ctl.untracked = NEW_NAMES
  const unheld: string[] = []
  const suite = 'tools/test-joined-new.sh'
  for (const command of [
    `sed -i '' s/new/page/ ${suite}; bash ${suite}`,
    `cp /tmp/other.sh ${suite} && bash ${suite}`,
    `mv /tmp/other.sh ${suite}; bash ${suite}`,
    `echo "save app/page.tsx" | tee -a ${suite}; bash ${suite}`,
    `curl -s -o ${suite} https://example.com/x; bash ${suite}`,
    `cat /tmp/other.sh > ${suite}; bash ${suite}`,
    `printf 'save page.tsx' > ${suite}; bash ${suite}`,
    `cat >> ${suite} <<'EOF'\nsave page.tsx\nEOF\nbash ${suite}`,
    `git checkout other -- ${suite}; bash ${suite}`,
    `git restore -s other ${suite}; bash ${suite}`,
    `python3 -c 'open("${suite}","a").write("save page.tsx")'; bash ${suite}`,
    `ln -sf /tmp/other.sh ${suite}; bash ${suite}`,
    `mystery; bash ${suite}`,
    `bash tools/prepare.sh && bash ${suite}`,
    `bash ${suite}; bash ${suite}`,
    `cd tools && mystery && bash test-joined-new.sh`,
    `ROOT=/w/other/app bash ${suite}`,
    `ROOT=/w/other/app source ${suite}`,
    `PATH=/w/slate/stubs:$PATH bash ${suite}`,
    `env PATH=/w/slate/stubs:$PATH bash ${suite}`,
    `export PATH=/w/slate/stubs:$PATH; bash ${suite}`,
    `ROOT=/w/other/app; bash ${suite}`,
    `curl -s -K cfg; bash ${suite}`,
    `bash ${suite} & sed -i '' s/new/page/ ${suite}`,
  ])
    if (!(await heldOf($, command)).held) unheld.push(command)
  for (const command of [`git stash pop; bash ${suite}`, `git pull; bash ${suite}`]) if (refusalOf(await call($, { tool: 'Bash', command })) === '') unheld.push(command)
  expect(unheld).toEqual([])
  expect(w.ran).toEqual([])
  const commands = [`cd /w/slate && bash ${suite} 2>&1 | tail -5`, `bash -n ${suite} && bash ${suite}`, `ls tools; grep -c save ${suite}; bash ${suite}`, `bash ${suite}; mystery`, `bash ${suite} > /tmp/o.txt 2>&1; rc=$?; echo "rc=$rc"`]
  const held: string[] = []
  for (const command of commands) if ((await heldOf($, command)).held) held.push(command)
  expect(held).toEqual([])
  expect(w.ran.length).toBe(commands.length)
})

test('#5709: only a suite git tracks in the checkout is read this way: one never added, one in another checkout, one the same command wrote, one another script runs, and one git cannot answer for are held as before', withKit, async ($, on) => {
  const body = `${MADE}\nsave(){ printf x > "$ROOT/$1"; }\nsave app/new.css`
  const w = world($, on, { files: { ...files({ 'tools/test-joined-new.sh': body, 'tools/test-made.sh': 'echo old', 'tools/run-some.sh': 'bash tools/test-joined-new.sh' }), '/w/other/tools/test-joined-new.sh': `${body}\n` } })
  const held = async (command: string) => refusalOf(await call($, { tool: 'Bash', command })).includes(SKIP_QUESTION)
  w.ctl.untracked = NEW_NAMES
  const tracked = await held('bash tools/test-joined-new.sh')
  const inAnotherCheckout = await held('bash /w/other/tools/test-joined-new.sh')
  const writtenByTheCommand = await held(`cat > tools/test-made.sh <<'EOF'\n${body}\nEOF\nbash tools/test-made.sh`)
  const runByAnotherScript = await held('bash tools/run-some.sh')
  w.ctl.untracked = [...NEW_NAMES, '/w/slate/tools/test-joined-new.sh']
  const neverAdded = await held('bash tools/test-joined-new.sh')
  w.ctl.untracked = NEW_NAMES
  w.ctl.suiteTrackFails = true
  const gitCannotSay = await held('bash tools/test-joined-new.sh')
  expect({ tracked, inAnotherCheckout, writtenByTheCommand, runByAnotherScript, neverAdded, gitCannotSay, ran: w.ran.length }).toEqual({
    tracked: false,
    inAnotherCheckout: true,
    writtenByTheCommand: true,
    runByAnotherScript: true,
    neverAdded: true,
    gitCannotSay: true,
    ran: 1,
  })
})
