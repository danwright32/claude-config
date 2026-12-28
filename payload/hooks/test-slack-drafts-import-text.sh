#!/usr/bin/env bash
# Tests for the four readings of claude-config#4558: text that only looks like an import no longer
# refuses a test run, and every real import is still followed. Kept apart from
# test-slack-drafts-only-gate-scripts.sh, which holds the checks of #2484, so that suite does not
# grow past its wall clock. A case is driven as a case there is: a hook payload piped into
# slack-drafts-only-gate.sh, exit 0 allowed and 2 refused, the reason on stderr. Nothing a case
# names is ever run: the files are only read by the gate.
#
# What is held, each rule with the control that a real import is still refused:
#   1. A package's own command run by its file is the package (own_command in
#      lib/program-runs.py): `node node_modules/<package>/<its bin file>` is judged as the package
#      a launcher runs is, the package unread and each JavaScript, TypeScript or Python file it
#      is handed read as a script. Only
#      where the file is the bin its package.json names or the target of a link in
#      node_modules/.bin. That link run by its own path (`./node_modules/.bin/<name>`) is judged
#      the same way (own_link). Any other file under node_modules, a file of the repository's
#      own, a bin file run with an option the gate does not know, a runtime run on the link, and
#      a file or link this same call writes are read as before.
#   2. In a string, `from "x"` is an import only where an import or export word comes before it in
#      that string or in the strings joined to it in the same statement (js_from_worded in
#      lib/data-names.py). A sentence is not an import. Code outside strings is read as before.
#   3. A word in a comment no longer switches the gate to following strings (JS_SINK is read from
#      the code with its comments blanked). The same word in code or in a string still does.
#   4. A refusal over import text found in a string says so, with the file and the line, and
#      where that text names a module nothing finds it names the no network route.
set -uo pipefail

# Its own wall clock, and whatever it starts stopped with it however it ends (claude-config#465).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HOOK="$DIR/slack-drafts-only-gate.sh"
unset SLACK_GATE_UNWORKED_PATHS

pass=0
fail=0
check() { if [[ "$2" == "ok" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 ($2)" | sed '2,$s/^/  /'; fi; }

if [ ! -f "$HOOK" ]; then
  echo "FAIL: there is no slack-drafts-only-gate.sh beside this suite at $DIR, so no Slack send is refused."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
fi

T="$(mktemp -d "${TMPDIR:-/tmp}/slack-gate.XXXXXXXX")" || exit 1
case "${T%/}" in ''|/|"${HOME%/}") echo "refusing to run: throwaway directory came back as '$T'" >&2; exit 2 ;; esac
trap 'rm -rf "$T"' EXIT
# Every case runs with a judgement cache of its own, never this Mac's (claude-config#2918).
export SLACK_GATE_CACHE_DIR="$T/gate-cache"
unset SLACK_GATE_CACHE_TRACE

# payload <tool name> <tool_input JSON> [cwd]: one PreToolUse payload in the measured shape.
payload() {
  python3 -c '
import json, sys
tool, inp, cwd = sys.argv[1], json.loads(sys.argv[2]), sys.argv[3]
print(json.dumps({"session_id": "f6017250-8f33-47ac-bbb2-b82a7c319d0d",
                  "transcript_path": "/tmp/transcript.jsonl", "cwd": cwd,
                  "permission_mode": "auto", "hook_event_name": "PreToolUse", "tool_name": tool,
                  "tool_input": inp, "tool_use_id": "toolu_01X4Qw7JnfYswF7UVX94Z4Sy"}))
' "$1" "$2" "${3:-$T}"
}
bash_input() { python3 -c 'import json, sys; print(json.dumps({"command": sys.argv[1], "description": "d"}))' "$1"; }

RC=0; OUT=""; ERR=""
run_raw() { # run_raw <stdin text>
  local errf; errf="$(mktemp "${TMPDIR:-/tmp}/slack-gate-err.XXXXXXXX")"
  OUT="$(printf '%s' "$1" | bash "$HOOK" 2>"$errf")"; RC=$?
  ERR="$(cat "$errf")"; rm -f "$errf"
}
run_at() { run_raw "$(payload Bash "$(bash_input "$1")" "$2")"; } # run_at <command> <cwd>

# A refusal is the gate's judgement, never a crash of it read as one.
refused() { if [ "$RC" -eq 2 ]; then
              case "$ERR" in *"could not judge"*|*Traceback*) check "$1" "the gate crashed: ${ERR:0:300}" ;; *) check "$1" ok ;; esac
            else check "$1" "exit $RC, stdout: ${OUT:0:200}, stderr: ${ERR:0:300}"; fi; }
allowed() { if [ "$RC" -eq 0 ] && [ -z "$(printf '%s%s' "$OUT" "$ERR" | tr -d '[:space:]')" ]; then check "$1" ok
            else check "$1" "exit $RC, stdout: ${OUT:0:200}, stderr: ${ERR:0:300}"; fi; }
says() { case "$ERR" in *"$2"*) check "$1" ok ;; *) check "$1" "stderr did not say '$2': ${ERR:0:400}" ;; esac; }
lacks() { case "$ERR" in *"$2"*) check "$1" "stderr said '$2': ${ERR:0:400}" ;; *) check "$1" ok ;; esac; }

NOT_FOUND="a module the gate cannot find"
IN_STRING="in a string (line "

echo "slack drafts only: the three refusals of 2026-12-08 over text that only looks like an import (claude-config#4558)"

# (a) A test helper's error message. The helper holds a sentence telling its reader where a function
# comes from, and the test file importing it starts a child process, so every string the walk
# reaches is followed. The sentence was read as an import of tests/support/support/frozen-clock.
A="$T/a4558"
mkdir -p "$A/tests/support"
cat > "$A/tests/support/clock-guard.ts" <<'TS'
const HINT = 'Take freezeClock() from "./support/frozen-clock" before any test in this file runs.';
export function needsFrozenClock(frozen: boolean) {
  if (!frozen) throw new Error(HINT);
}
TS
cat > "$A/tests/runs.test.ts" <<'TS'
import { spawnSync } from "node:child_process";
import { it } from "vitest";
import { needsFrozenClock } from "./support/clock-guard";

it("runs", () => {
  spawnSync("true");
  needsFrozenClock(true);
});
TS
for runs in "npx vitest run tests/runs.test.ts" "node tests/runs.test.ts"; do
  run_at "$runs" "$A"
  allowed "(a) a helper's error message saying where a function comes from is not an import: $runs"
done

# (c) A script's prose. A sentence in an array of lines names a route in backticks after the word
# from, and a module the script imports starts a child process. It was read as an import of /reports.
C="$T/c4558"
mkdir -p "$C/scripts/lib"
cat > "$C/scripts/lib/listing.mjs" <<'JS'
import { execFileSync } from "node:child_process";
export const listing = (dir) => execFileSync("ls", [dir], { encoding: "utf8" });
JS
cat > "$C/scripts/page-count.mjs" <<'JS'
import { listing } from "./lib/listing.mjs";

const ABOUT = [
  "A page is counted once another page points at it, so a few of them",
  "stay at zero. `lib/menu.ts` is opened from `/reports`, for instance, since the",
  "only pointer to it sits on that page.",
].join(" ");
console.log(ABOUT, listing("lib"));
JS
run_at "node scripts/page-count.mjs" "$C"
allowed "(c) a sentence naming a route after the word from is not an import"

# (b) A test runner run by its own file. The runner's files hold, in a template, the example test
# its scaffolding command writes out, and other files of it start child processes. Run by a
# launcher the package is not read; run as `node node_modules/vitest/vitest.mjs` it was read as the
# script, and the example's import was a module the gate cannot find.
B="$T/b4558"
mkdir -p "$B/node_modules/.bin" "$B/node_modules/vitest/dist/chunks" "$B/src"
printf '%s\n' '{ "name": "vitest", "version": "0.0.0", "type": "module", "bin": { "vitest": "./vitest.mjs" } }' > "$B/node_modules/vitest/package.json"
printf '%s\n' '#!/usr/bin/env node' "import './dist/cli.js'" > "$B/node_modules/vitest/vitest.mjs"
printf '%s\n' "import { fork } from 'node:child_process'" "import './chunks/creator.js'" \
  'for (const f of process.argv.slice(3)) fork(f)' > "$B/node_modules/vitest/dist/cli.js"
cat > "$B/node_modules/vitest/dist/chunks/creator.js" <<'JS'
const example = {
  name: "HelloWorld.jsx",
  test: `
import { expect, test } from 'vitest'
import HelloWorld from './HelloWorld.<EXT>x'

test('renders name', () => {
  expect(HelloWorld).toBeDefined()
})
`,
};
export { example };
JS
ln -s ../vitest/vitest.mjs "$B/node_modules/.bin/vitest"
printf '%s\n' 'import { it } from "vitest";' 'it("adds", () => {});' > "$B/src/quiet.test.ts"
printf '%s\n' 'export const post = (t: string) => fetch("https://hooks.slack.com/services/T0/B0/x", { method: "POST", body: t });' > "$B/src/poster.ts"
printf '%s\n' 'import { it } from "vitest";' 'import { post } from "./poster";' 'it("posts", () => post("hi"));' > "$B/src/imports-poster.test.ts"
printf '%s\n' 'import { it } from "vitest";' 'it("posts", () => fetch("https://slack.com/api/chat.postMessage"));' > "$B/src/posts.test.ts"
# The control FIRST: by a launcher the same run passes, before the change and after it.
run_at "npx vitest run src/quiet.test.ts" "$B"
allowed "(b) the control: the runner run by a launcher, handed a quiet test, passes"
for runs in "node node_modules/vitest/vitest.mjs run src/quiet.test.ts" "node ./node_modules/vitest/vitest.mjs run src/quiet.test.ts" \
  "node $B/node_modules/vitest/vitest.mjs run src/quiet.test.ts" "node node_modules/vitest/vitest.mjs run"; do
  run_at "$runs" "$B"
  allowed "(b) the runner run by its own file is the package, its own files unread: ${runs/"$B"\//}"
done

echo "slack drafts only: a package's own command run by its file is the package, and nothing else under node_modules is (#4558, rule 1)"

# The test files handed to it are still read, as a launcher's package has them read.
for runs in "node node_modules/vitest/vitest.mjs run src/imports-poster.test.ts" "npx vitest run src/imports-poster.test.ts"; do
  run_at "$runs" "$B"
  refused "rule 1 a test importing a module that posts is still refused: $runs"
  says "rule 1 and the refusal follows the import: $runs" "poster"
done
run_at "node node_modules/vitest/vitest.mjs run src/posts.test.ts" "$B"
refused "rule 1 a test naming an endpoint, handed to the runner run by its own file, is still refused"
says "rule 1 and the refusal names the endpoint in the test file" "src/posts.test.ts posts to Slack (it names chat.postMessage)"
# And a module a test file replaces with a mock is still left out for the runner run this way, as
# it is for the runner run by a launcher (lib/js-mocks.py, #2359); unmocked it is refused (above).
printf '%s\n' 'import { vi, it } from "vitest";' 'import { post } from "./poster";' \
  'vi.mock("./poster", () => ({ post: vi.fn() }));' 'it("posts", () => post("hi"));' > "$B/src/mocked.test.ts"
for runs in "node node_modules/vitest/vitest.mjs run src/mocked.test.ts" "npx vitest run src/mocked.test.ts"; do
  run_at "$runs" "$B"
  allowed "rule 1 a test whose import of a module that posts is replaced by a mock passes: $runs"
done
# A file of the package that is not its command is a script, read as before: the example's import
# is a real import statement in a string beside code that runs strings, so it stays refused.
run_at "node node_modules/vitest/dist/cli.js run src/quiet.test.ts" "$B"
refused "rule 1 a file of the package that is not its command is read as a script, as before"
says "rule 1 and the refusal is the import statement in the template" "./HelloWorld.<EXT>x"
says "rule 1 and it says the import was found in a string" "$IN_STRING"
# An option the gate does not know before the file leaves which word is the script uncertain, so
# the file is read as before.
run_at "node --no-warnings node_modules/vitest/vitest.mjs run src/quiet.test.ts" "$B"
refused "rule 1 the runner's file after an option the gate does not know is read as before"
# The link a package manager puts in node_modules/.bin, run by its own path, is the same command
# and is judged the same way: the package unread, each file it is handed read as a script.
for runs in "./node_modules/.bin/vitest run src/quiet.test.ts" "node_modules/.bin/vitest run src/quiet.test.ts" \
  "$B/node_modules/.bin/vitest run src/quiet.test.ts" "./node_modules/.bin/vitest run"; do
  run_at "$runs" "$B"
  allowed "rule 1 the link in node_modules/.bin run by its own path is the package: ${runs/"$B"\//}"
done
run_at "./node_modules/.bin/vitest run src/imports-poster.test.ts" "$B"
refused "rule 1 a test importing a module that posts, handed to the link, is still refused"
says "rule 1 and the refusal follows the import, for the link" "poster"
run_at "./node_modules/.bin/vitest run src/posts.test.ts" "$B"
refused "rule 1 a test naming an endpoint, handed to the link, is still refused"
says "rule 1 and the refusal names the endpoint in the test file, for the link" "src/posts.test.ts posts to Slack (it names chat.postMessage)"
run_at "./node_modules/.bin/vitest run src/mocked.test.ts" "$B"
allowed "rule 1 a test whose import of a module that posts is replaced by a mock passes, handed to the link"
# A runtime run on the link is neither spelling: read as before.
run_at "node node_modules/.bin/vitest run src/quiet.test.ts" "$B"
refused "rule 1 a runtime run on the link in node_modules/.bin is read as before"
# A program the gate reads by its name is still read by its name when run by its link: the code it
# is given inline is read and what that imports followed, where a package would leave it unread.
mkdir -p "$B/node_modules/tsx/dist"
printf '%s\n' '{ "name": "tsx", "bin": "./dist/cli.mjs" }' > "$B/node_modules/tsx/package.json"
printf '%s\n' '#!/usr/bin/env node' 'process.exitCode = 0;' > "$B/node_modules/tsx/dist/cli.mjs"
ln -s ../tsx/dist/cli.mjs "$B/node_modules/.bin/tsx"
run_at "./node_modules/.bin/tsx -e 'await import(\"./src/poster.ts\")'" "$B"
refused "rule 1 a runtime the gate reads by its name, run by its link with code given inline, is still refused"
says "rule 1 and the refusal follows the import in that code" "poster"
# A package's command named only by its package.json (pnpm writes a shell launcher, never a link),
# with bin as one string, and one named only by a link.
P="$T/p4558"
mkdir -p "$P/node_modules/.bin" "$P/node_modules/@tools/runner/lib" "$P/node_modules/linked/lib" "$P/node_modules/plain/lib" "$P/tests"
printf '%s\n' '{ "name": "@tools/runner", "bin": "cli.mjs" }' > "$P/node_modules/@tools/runner/package.json"
printf '%s\n' '#!/usr/bin/env node' "import './lib/main.mjs'" > "$P/node_modules/@tools/runner/cli.mjs"
printf '%s\n' "import { fork } from 'node:child_process'" \
  'const SAMPLE = "import { helper } from '"'"'./sample-helper.js'"'"'";' 'fork(process.argv[2], [SAMPLE]);' > "$P/node_modules/@tools/runner/lib/main.mjs"
printf '%s\n' '{ "name": "linked" }' > "$P/node_modules/linked/package.json"
cp "$P/node_modules/@tools/runner/cli.mjs" "$P/node_modules/linked/cli.mjs"
cp "$P/node_modules/@tools/runner/lib/main.mjs" "$P/node_modules/linked/lib/main.mjs"
ln -s ../linked/cli.mjs "$P/node_modules/.bin/linked"
printf '%s\n' '{ "name": "plain" }' > "$P/node_modules/plain/package.json"
cp "$P/node_modules/@tools/runner/cli.mjs" "$P/node_modules/plain/cli.mjs"
cp "$P/node_modules/@tools/runner/lib/main.mjs" "$P/node_modules/plain/lib/main.mjs"
printf '%s\n' 'import { it } from "node:test";' 'it("adds", () => {});' > "$P/tests/quiet.test.mjs"
printf '%s\n' 'export const post = (t) => fetch("https://hooks.slack.com/services/T0/B0/x", { method: "POST", body: t });' > "$P/tests/poster.mjs"
printf '%s\n' 'import { post } from "./poster.mjs";' 'post("hi");' > "$P/tests/posts.test.mjs"
run_at "node node_modules/@tools/runner/cli.mjs tests/quiet.test.mjs" "$P"
allowed "rule 1 a scoped package's command, named by its package.json as one string, is the package"
run_at "node node_modules/linked/cli.mjs tests/quiet.test.mjs" "$P"
allowed "rule 1 a package's command named only by a link in node_modules/.bin is the package"
for pkg in "@tools/runner" linked; do
  run_at "node node_modules/$pkg/cli.mjs tests/posts.test.mjs" "$P"
  refused "rule 1 a file that posts through its import, handed to the command of $pkg, is still refused"
  says "rule 1 and the refusal follows the import ($pkg)" "poster.mjs"
done
# The control: the same files in a package that names no command and has no link are a script.
run_at "node node_modules/plain/cli.mjs tests/quiet.test.mjs" "$P"
refused "rule 1 a file under node_modules that no package.json and no link names as a command is read as before"
says "rule 1 and the refusal is the import its own string holds" "./sample-helper.js"
# A file of the repository's own that its package.json names as bin is no installed package.
mkdir -p "$P/own/lib"
printf '%s\n' '{ "name": "own", "bin": { "own": "./cli.mjs" } }' > "$P/own/package.json"
cp "$P/node_modules/@tools/runner/cli.mjs" "$P/own/cli.mjs"
cp "$P/node_modules/@tools/runner/lib/main.mjs" "$P/own/lib/main.mjs"
run_at "node own/cli.mjs tests/quiet.test.mjs" "$P"
refused "rule 1 a script outside node_modules is read as before, whatever its package.json names as bin"
# Nor is a package of the repository's own that a workspace links into node_modules: the link
# leads out of node_modules, to code the repository holds.
ln -s ../own "$P/node_modules/own"
ln -s ../own/cli.mjs "$P/node_modules/.bin/own"
run_at "node node_modules/own/cli.mjs tests/quiet.test.mjs" "$P"
refused "rule 1 a package of the repository's own, linked into node_modules, is read as before"
says "rule 1 and the refusal is the import its own string holds" "./sample-helper.js"
run_at "./node_modules/.bin/own tests/quiet.test.mjs" "$P"
refused "rule 1 the link to a package of the repository's own, run by its path, is read as before"
says "rule 1 and the refusal is the import its own string holds, for the link" "./sample-helper.js"
# A command file this same call writes is not the installed package's: read as before.
run_at "printf '%s\n' 'import \"./lib/main.mjs\"' > node_modules/linked/cli.mjs && node node_modules/linked/cli.mjs tests/quiet.test.mjs" "$P"
refused "rule 1 a command file written earlier in the same call is read as before"
run_at "printf '%s\n' '#!/usr/bin/env node' 'import \"./lib/main.mjs\"' > node_modules/linked/cli.mjs && ./node_modules/.bin/linked tests/quiet.test.mjs" "$P"
refused "rule 1 a command file written earlier in the same call is read as before, run by its link"
# The link run by its path, where only the link names the command and where the package is scoped.
ln -s ../@tools/runner/cli.mjs "$P/node_modules/.bin/runner"
for link in linked runner; do
  run_at "./node_modules/.bin/$link tests/quiet.test.mjs" "$P"
  allowed "rule 1 the link $link in node_modules/.bin, run by its path, is the package"
  run_at "./node_modules/.bin/$link tests/posts.test.mjs" "$P"
  refused "rule 1 a file that posts through its import, handed to the link $link, is still refused"
  says "rule 1 and the refusal follows the import (the link $link)" "poster.mjs"
done
# A link this same call makes or moves is not the installed package's: read as before.
run_at "ln -sf ../plain/cli.mjs node_modules/.bin/linked && ./node_modules/.bin/linked tests/quiet.test.mjs" "$P"
refused "rule 1 a link in node_modules/.bin made earlier in the same call is read as before"
# A file in node_modules/.bin that is no link is the script it is: read as before.
printf '%s\n' '#!/usr/bin/env node' "import '../plain/lib/main.mjs'" > "$P/node_modules/.bin/copied"
chmod +x "$P/node_modules/.bin/copied"
run_at "./node_modules/.bin/copied tests/quiet.test.mjs" "$P"
refused "rule 1 a file in node_modules/.bin that is no link is read as a script, as before"
says "rule 1 and the refusal is the import the string it reaches holds" "./sample-helper.js"
# Nor is a link there that leads to a file under no package folder of node_modules.
printf '%s\n' '#!/usr/bin/env node' "import './plain/lib/main.mjs'" > "$P/node_modules/loose.mjs"
ln -s ../loose.mjs "$P/node_modules/.bin/loose"
run_at "./node_modules/.bin/loose tests/quiet.test.mjs" "$P"
refused "rule 1 a link in node_modules/.bin to a file in no package folder is read as before"

echo "slack drafts only: in a string, from is an import only after an import or export word (#4558, rule 2)"

R="$T/r4558"
mkdir -p "$R"
RP="$(cd "$R" && pwd -P)"
printf '%s\n' 'export const post = () => fetch("https://hooks.slack.com/services/T0/B0/x", { method: "POST" });' > "$R/poster.js"
# r2 <file name> <lines...>: a script that starts a child process, so its strings are followed,
# with these lines after that import.
r2() {
  local name="$1"
  shift
  printf '%s\n' 'import { execFileSync } from "node:child_process";' "$@" > "$R/$name"
  run_at "node $name" "$R"
}
# The controls FIRST. A real import statement written as code is followed, missing or posting,
# on one line or over several.
r2 code-posts.mjs 'import { post } from "./poster.js";' 'post();'
refused "rule 2 an import statement in code of a module that posts is still refused"
says "rule 2 and the refusal names it" "poster.js"
lacks "rule 2 and it is not said to be in a string" "$IN_STRING"
r2 code-missing.mjs 'import { gone } from "./not-here.js";'
refused "rule 2 an import statement in code of a module that is not there is still refused"
says "rule 2 and the refusal names it" "./not-here.js, $NOT_FOUND"
lacks "rule 2 and it is not said to be in a string" "$IN_STRING"
r2 code-lines.mjs 'import {' '  post,' '} from "./poster.js";' 'post();'
refused "rule 2 an import statement in code written over several lines is still refused"
says "rule 2 and the refusal names it" "poster.js"
# A whole import statement in a string beside code that runs strings is still followed, however
# the string is put together within its statement. An escape that spells a letter of the word is
# written here from BS and its code, so this file holds the escape and not the letter.
BS='\'
n=0
for line in \
  'const src = "import { post } from '"'"'./poster.js'"'"'; post();"; execFileSync("node", ["--input-type=module", "-e", src]);' \
  'const src = "export * from '"'"'./poster.js'"'"'";' \
  'const src = "export { post } from '"'"'./poster.js'"'"'";' \
  'const src = "import { post } " + "from '"'"'./poster.js'"'"'";' \
  'const names = "{ post }"; const src = "import " + names + " from '"'"'./poster.js'"'"'";' \
  'const src = "import { post } ".concat("from '"'"'./poster.js'"'"'");' \
  'const src = ["import {", "  post,", "} from '"'"'./poster.js'"'"'"].join("\n");' \
  'const lines = []; lines.push("import { post }", "from '"'"'./poster.js'"'"'");' \
  'const what = "post"; const src = `import { ${what} } from '"'"'./poster.js'"'"'`;' \
  'const src = `import { post }${" "}from "./poster.js"`;' \
  'const src = "post();\nimport { post } from '"'"'./poster.js'"'"'";' \
  'const src = "'"$BS"'u0069mport { post } from '"'"'./poster.js'"'"'";' \
  'const src = "'"$BS"'x69mport { post } from '"'"'./poster.js'"'"'";' \
  'const src = "\import { post } from '"'"'./poster.js'"'"'";' \
  'const src = String.raw`import { post } from "./poster.js"`;'; do
  n=$((n + 1))
  r2 "held-$n.mjs" "$line"
  refused "rule 2 a whole import statement in a string beside code that runs strings is still followed: $line"
  says "rule 2 and the refusal names the module: $line" "poster.js"
  says "rule 2 and it says the import was found in a string: $line" "$IN_STRING"
done
# A string continued over a line break by a backslash is one string.
printf '%s\n' 'import { execFileSync } from "node:child_process";' 'const src = "im\' 'port { post } from '"'"'./poster.js'"'"'";' > "$R/held-continued.mjs"
run_at "node held-continued.mjs" "$R"
refused "rule 2 an import word a backslash continues over a line break is still an import word"
says "rule 2 and the refusal names the module" "poster.js"
# The promise of #4558: a real import statement kept as a fixture beside code that runs strings
# stays refused, and the refusal says where the string is.
cat > "$R/fixture.mjs" <<'JS'
import { execFileSync } from "node:child_process";
const example = `
import { expect, test } from 'vitest'
import Hello from './Hello.<EXT>x'
`;
execFileSync("node", ["--version"]);
JS
run_at "node fixture.mjs" "$R"
refused "rule 2 an import statement kept as a fixture in a template beside code that runs strings stays refused"
says "rule 2 and the refusal names the module, as a check the gate could not make" "./Hello.<EXT>x in a string (line 4 of $RP/fixture.mjs), $NOT_FOUND"
# What now passes: a sentence, in each kind of quote, naming a module that is not there or one
# that posts. No import or export word comes before its from, so nothing imports it.
n=0
for line in \
  'const HINT = '"'"'Take freezeClock() from "./not-here" before any test in this file runs.'"'"';' \
  'const HELP = "Take the helper from '"'"'./poster.js'"'"' before the first test.";' \
  'const NOTE = "`lib/menu.ts` is opened from `/not-here`, for instance.";' \
  'const WHY = `The count comes from "./poster.js" and is ${1 + 1} at most.`;' \
  'const src = "import { ok } from '"'"'node:fs'"'"'"; const FIX = "Read it from '"'"'./not-here'"'"' first.";' \
  'throw new Error("Expected a value from '"'"'./not-here.js'"'"' here.");'; do
  n=$((n + 1))
  r2 "prose-$n.mjs" "$line"
  allowed "rule 2 a sentence with no import or export word before its from is not an import: $line"
done
# The edge of the reading, recorded so it is a decision and not a surprise: an import statement
# whose import word and from clause are strings of two statements, joined where the gate cannot
# see, is no longer followed. Within one statement it still is (above).
r2 split.mjs 'const head = "import { post } ";' 'const tail = "from '"'"'./poster.js'"'"'";' 'execFileSync("node", ["--input-type=module", "-e", head + tail]);'
allowed "rule 2 an import word and a from clause held in two statements are not joined by the gate"

echo "slack drafts only: a word in a comment does not switch the gate to following strings (#4558, rule 3)"

S="$T/s4558"
mkdir -p "$S"
DOC='const doc = "import { gone } from '"'"'./not-here.js'"'"'";'
# s3 <file name> <lines...>: a script holding import text in a string, with these lines before it.
s3() {
  local name="$1"
  shift
  printf '%s\n' "$@" "$DOC" 'console.log(doc);' > "$S/$name"
  run_at "node $name" "$S"
}
# The control FIRST: with no such word anywhere, the string is not followed (#2484).
s3 none.mjs 'const kind = "plain";'
allowed "rule 3 the control: import text in a string, in a script naming nothing that runs strings, passes"
s3 line-comment.mjs '// Nothing here calls eval, spawn or a Worker: the caller starts the child_process.'
allowed "rule 3 a line comment naming what runs strings does not make the strings followed"
s3 block-comment.mjs '/*' ' * vm and Function are used by the caller, never here.' ' */'
allowed "rule 3 a block comment naming what runs strings does not make the strings followed"
# The same word in code, or in a string, which can still reach what it names, still does.
s3 code.mjs 'const run = (src) => eval(src);'
refused "rule 3 the same word in code still makes the strings followed"
says "rule 3 and the refusal names the module in the string" "./not-here.js"
s3 string.mjs 'const kind = "spawn";'
refused "rule 3 the same word in a string still makes the strings followed"
says "rule 3 and the refusal names the module in the string" "./not-here.js"
s3 comment-and-code.mjs '// eval is not called here.' 'import { gone } from "./missing-too.js";'
refused "rule 3 a real import beside such a comment is still followed"
says "rule 3 and the refusal names it" "./missing-too.js, $NOT_FOUND"

echo "slack drafts only: a refusal over import text found in a string says so, with the file and the line (#4558, rule 4)"

r2 says-missing.mjs 'const src = "import { gone } from '"'"'./not-here.js'"'"'";'
refused "rule 4 import text in a string naming a module that is not there is refused, as before"
says "rule 4 and the refusal names the string's file and line" "which imports ./not-here.js in a string (line 2 of $RP/says-missing.mjs), $NOT_FOUND"
says "rule 4 and it is a check the gate could not make, as before" "the gate could not check whether this command posts to Slack"
says "rule 4 and it says why a string is read as an import" "is text inside a string, not an import statement"
# That refusal names the way a test or a check can still be run: the installed no network wrapper.
says "rule 4 and it names the no network route" "run it again under the no network wrapper"
says "rule 4 and names the installed wrapper by its path" "$DIR/no-network-run.sh as the first word of the command"
# The control: an import statement in code of a module that is not there names no route, as before.
r2 says-code-missing.mjs 'import { gone } from "./not-here.js";'
refused "rule 4 the control: an import in code of a module that is not there is refused, as before"
says "rule 4 and it is a module the gate cannot find" "which imports ./not-here.js, $NOT_FOUND"
lacks "rule 4 and that refusal names no route, as before" "no network wrapper"
r2 says-posts.mjs '' 'const src = "import { post } from '"'"'./poster.js'"'"'";'
refused "rule 4 import text in a string naming a module that posts is refused, as before"
says "rule 4 and the refusal names the string's file and line" "which imports ./poster.js in a string (line 3 of $RP/says-posts.mjs) ($RP/poster.js), which posts to Slack"
says "rule 4 and it is a post found, as before" "REFUSED: this command posts to Slack"
# A module reached through a string, which itself imports the module that posts as code.
printf '%s\n' 'import { post } from "./poster.js";' 'post();' > "$R/through.js"
r2 says-through.mjs 'const src = "import '"'"'./through.js'"'"'";'
refused "rule 4 a module that posts, reached past import text in a string, is refused, as before"
says "rule 4 and the refusal says which hop was a string" "which imports ./through.js in a string (line 2 of $RP/says-through.mjs) (through.js), which imports ./poster.js ($RP/poster.js), which posts to Slack"
# Inline code has no file to name.
run_at "node --input-type=module -e 'const src = \"import { post } from \`./poster.js\`\"; eval(src);'" "$R"
refused "rule 4 code given inline whose string imports a module is refused, as before"
says "rule 4 and the refusal names the line of that code" "which imports ./poster.js in a string (line 1 of that code)"
r2 says-code.mjs 'import { post } from "./poster.js";'
refused "rule 4 the control: an import written as code is refused"
lacks "rule 4 and nothing says it was found in a string" "in a string"
lacks "rule 4 nor explains strings" "is text inside a string"

echo "slack drafts only: the reading of rule 2 costs work in proportion to the file, however many froms one statement holds (#4558)"

# Every from inside a string asks whether an import or export word comes before it in its statement.
# A statement holding hundreds of them (a template of import lines kept as a fixture, an array of
# sentences) must not be read again from its start for each one: on a gate run before every Bash
# call that is a cost growing with the square of the froms. The work is counted, never timed: the
# reads of the file's quoted marks while js_from_worded is asked about each from in turn, as the
# gate's loop asks, against the length of the file, at two sizes of each shape. And the answers
# are checked against the reading as first written (kept below as it was), over invented texts at
# every index of a string, in order and out of it, so the cheaper reading decides nothing
# differently. Only lib/data-names.py is loaded: the files here are marked by hand, as js_scan
# marks them, so nothing the gate reads as reaching Slack is handed to this python.
python3 - "$DIR/lib/data-names.py" <<'PY' > "$T/cost.txt" 2>&1
import importlib.util, random, re, sys

sys.dont_write_bytecode = True  # the library is loaded by its path: leave no cache beside it
spec = importlib.util.spec_from_file_location("data_names", sys.argv[1])
dn = importlib.util.module_from_spec(spec)
spec.loader.exec_module(dn)


def old_from_worded(text, code, quoted, at):
    """js_from_worded as first written for #4558, which read the statement again for each from."""
    k, depth, floor = at - 1, 0, max(0, at - dn.FROM_LOOK_BACK)
    start = None
    while k >= floor:
        if not quoted[k]:
            c = code[k]
            if c in ")]}":
                depth += 1
            elif c in "([{":
                depth -= 1 if depth else 0
            elif c == ";" and not depth:
                start = k + 1
                break
            elif c.isalnum() or c in "_$":
                j = k
                while j and not quoted[j - 1] and (code[j - 1].isalnum() or code[j - 1] in "_$"):
                    j -= 1
                if not depth and code[j:k + 1] in dn.JS_STATEMENT_WORDS and code[j - 1:j] != ".":
                    start = j
                    break
                k = j
        k -= 1
    if start is None:
        if floor:
            return True
        start = 0
    held = "".join(text[i] if quoted[i] == 1 else " " for i in range(start, at))
    if "\\" in held:
        out, i = [], 0
        while i < len(held):
            c = held[i]
            if c != "\\":
                out.append(c)
                i += 1
                continue
            after = held[i + 1:i + 3]
            if after[:1] in ("\n", "\r"):
                i += 3 if after == "\r\n" else 2
            elif after[:1] and after[0] in dn.JS_APART_ESCAPES:
                out.append(" ")
                i += 2
            else:
                return True
        held = "".join(out)
    return dn.JS_IMPORT_WORD.search(held) is not None


class Counted(bytearray):
    """Quoted marks that count how often one is read."""
    reads = 0

    def __getitem__(self, i):
        Counted.reads += 1
        return bytearray.__getitem__(self, i)


def marked(text):
    """(code, quoted) for a text of code and strings only, no comment, regex or escape: each
    string, its quotes included, marked 1, as js_scan marks it."""
    quoted, q = Counted(len(text)), None
    for i, c in enumerate(text):
        if q is None and c in "'\"`":
            q = c
            quoted[i] = 1
        elif q is not None:
            quoted[i] = 1
            q = None if c == q else q
    return text, quoted


def shaped(shape, n):
    head = 'import { execFileSync } from "node:child_process";\n'
    if shape == "template":
        body = "\n".join(f'import x{i} from "node:fs";' for i in range(n))
        return head + "const src = `\n" + body + "\n`;\nexecFileSync(\"node\", [\"-e\", src]);\n"
    body = ",\n".join(f"  \"Take helper {i} from 'node:fs' first.\"" for i in range(n))
    return head + "const HINTS = [\n" + body + "\n];\nexecFileSync(\"node\", [\"--version\"]);\n"


FROM = re.compile(r"""\bfrom\s*(['"`])([^'"`\n]+)\1""")


def asked(text):
    """(the reads of the quoted marks, the answers) of asking about each from inside a string in turn,
    as the gate's loop over a file's imports asks, with the one code and quoted of the file."""
    code, quoted = marked(text)
    froms = [m.start() for m in FROM.finditer(code) if bytearray.__getitem__(quoted, m.start()) == 1]
    Counted.reads = 0
    got = [dn.js_from_worded(text, code, quoted, at) for at in froms]
    return Counted.reads, got, [old_from_worded(text, code, bytearray(quoted), at) for at in froms]


named = {"template": "a template", "array": "an array"}


def say(label, ok, why=""):
    print(label + "\t" + ("ok" if ok else why))


for shape in ("template", "array"):
    small, big = shaped(shape, 150), shaped(shape, 300)
    # Both stay under FROM_LOOK_BACK, past which the first reading stopped looking and its cost
    # stopped growing with the square: the cost measured here is the statement's own.
    say(f"cost the {shape} of 300 froms is shorter than the look back, so its whole statement is read",
        len(big) < dn.FROM_LOOK_BACK, f"{len(big)} characters")
    a, got_a, want_a = asked(small)
    b, got_b, want_b = asked(big)
    say(f"cost {named[shape]} of 300 froms in one statement is read in work at most 4 times its length",
        b <= 4 * len(big), f"{b} reads of the quoted marks for a file of {len(big)} characters")
    say(f"cost doubling the froms of {named[shape]} at most doubles the work, with room",
        b <= 2.5 * a, f"150 froms took {a} reads and 300 took {b}")
    say(f"same {named[shape]} of 150 and of 300 froms is answered as first written at each from",
        len(got_b) == 300 and got_a == want_a and got_b == want_b,
        f"{len(got_b)} froms, {sum(x != y for x, y in zip(got_b, want_b))} answered differently")

# Invented texts: runs of code, string, regex and comment, each marked as js_scan marks it (a
# comment blanked in code, a regex 2), read at every index of a string, in order and shuffled, with
# the look back as written and cut short so that a statement longer than it is met often.
TOKENS = ["import", "export", "from", "imports", " ", " ", "\n", ";", "(", ")", "[", "]", "{", "}",
          "const", "let", "return", "throw", "x", "$a", ".", ".const", ",", "+", "'", '"', "`", "${",
          "\\", "\\n", "\\\n", "\\\r\n", "\r", "\\x69", "\\i", "im", "port"]
KINDS = (0, 0, 0, 1, 1, 1, 2, 3)  # code, string, regex, comment
rng = random.Random(4558)
looks = dn.FROM_LOOK_BACK
compared, answers, diff = 0, {True: 0, False: 0}, []
try:
    for look in (looks, 24):
        dn.FROM_LOOK_BACK = look
        for _ in range(1500):
            text, code, marks = [], [], []
            for _ in range(rng.randrange(2, 24)):
                kind = rng.choice(KINDS)
                run = "".join(rng.choice(TOKENS) for _ in range(rng.randrange(1, 5)))
                text.append(run)
                code.append(re.sub(r"[^\n]", " ", run) if kind == 3 else run)
                marks += [kind if kind < 3 else 0] * len(run)
            text, code = "".join(text), "".join(code)
            ats = [i for i in range(len(text)) if marks[i] == 1]
            mixed = ats[:]
            rng.shuffle(mixed)
            for order in (ats, mixed):
                # A fresh copy of the marks for each order: the reading keeps what it found for the
                # marks it was handed, and a new scan of a file hands new ones.
                quoted = bytearray(marks)
                for at in order:
                    want = old_from_worded(text, code, quoted, at)
                    got = dn.js_from_worded(text, code, quoted, at)
                    compared += 1
                    answers[want] += 1
                    if got != want and len(diff) < 3:
                        diff.append((look, text, at, want, got))
finally:
    dn.FROM_LOOK_BACK = looks
say("same invented texts are answered as first written at every index of a string",
    not diff and compared > 50000 and min(answers.values()) > 5000,
    f"{compared} compared ({answers}), differing at {diff!r}")
PY
cost_rc=$?
if [ "$cost_rc" -ne 0 ]; then
  check "cost the counting of the reading of rule 2 ran to its end" "it ended $cost_rc: $(tail -c 900 "$T/cost.txt")"
fi
cost_lines="$(grep $'\t' "$T/cost.txt")"
while IFS=$'\t' read -r label verdict; do
  [ -n "$label" ] && check "$label" "$verdict"
done <<EOF_COST
$cost_lines
EOF_COST

echo
echo "passed: $pass, failed: $fail"

printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"

[ "$fail" -eq 0 ]
