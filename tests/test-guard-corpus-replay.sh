#!/bin/bash
# The guard corpus (claude-config#5329): the Bash commands a guard refused over thirty days, stripped
# of every private name, replayed through the four guards that read what a command writes (the
# secret guard, the lasting memory guard, the collision guard and the area check), each by its own
# registered hook and mod-kit's own reader (tests/guard-corpus-replay.mjs says what is real and what
# is a stand in).
#   - Every command in tests/fixtures/guard-corpus/must-refuse.jsonl is refused by each guard it
#     names: a memory write, a checkout switch, a command that prints a secret. A change to a guard
#     or to the reader that lets one through turns this red.
#   - Per guard, how many of the commands it refused that only read (label "read" in refused.jsonl)
#     pass it today is what measured.json records. A change that moves a figure, either way, turns
#     this red until the figure is measured again and recorded with the change.
#   - A must refuse command counts as refused only where the guard's own rule refused it, in the
#     words the set expects: one the guard's code threw on, one refused for another reason and one
#     with no expected reason each fail the replay.
#   - Every command in invented.jsonl, each written for a way a reader change could be wrong, gets
#     the verdict its row names from the guard its row names: refused in the words it expects, or
#     passed. A row swapped either way fails the replay.
#   - mod-kit's own lines around its reader are run from its register.tsx, so a change there shows.
#   - No expected reason is one the memory guard also says when it could not check a command.
#   - measured.json's count of the refusals in the set, per guard, is held to the rows.
#   - The suite is seen to fail: a must refuse command swapped for one that writes nothing, and a
#     recorded figure moved by one, each fail the replay.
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
  echo "FAIL: node is not installed, so the guards could not be run"
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
fi

TMP="$(mktemp -d "${TMPDIR:-/tmp}/test-guard-corpus-replay.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
SETS="$ROOT/tests/fixtures/guard-corpus"

# The guards are imported from a copy made for the run, with the one module only Claude Code's
# engine provides stood in beside it: node finds a module by name only in a node_modules folder
# above the importing file, which the repository must not hold.
mkdir -p "$TMP/mods" "$TMP/node_modules/claude-code"
for mod in mod-kit secret-guard ask-before-saving collision-guard area-check; do
  cp -R "$ROOT/payload/mods/$mod" "$TMP/mods/$mod"
done
printf '%s\n' '{ "name": "claude-code", "type": "module", "main": "index.js" }' >"$TMP/node_modules/claude-code/package.json"
cat >"$TMP/node_modules/claude-code/index.js" <<'JS'
// The engine's read, change and write of one state key, over the replay's own state.
export const update = async ($, ref, fn) => {
  const held = await $.state.get(ref)
  await $.state.set(ref, fn(held.value), { ifVersion: held.version })
}
JS

replay(){   # $1 = the checkout whose sets are judged  $2 = the mods folder, where not the copy above
  node --experimental-strip-types --no-warnings "$ROOT/tests/guard-corpus-replay.mjs" "$1" --mods "${2:-$TMP/mods}" 2>&1
}

# One check per guard a must refuse command names, one per invented command, one per guard's figure,
# and one for the size of the sets.
expected="$(node -e '
  const fs = require("fs")
  const rows = file => fs.readFileSync(file, "utf8").split("\n").filter(l => l.trim() && !l.startsWith("//")).map(l => JSON.parse(l))
  console.log(rows(process.argv[1]).reduce((n, m) => n + m.guards.length, 0) + rows(process.argv[2]).length + 5)
' "$SETS/must-refuse.jsonl" "$SETS/invented.jsonl" 2>&1)"

out="$(replay "$ROOT")"; rc=$?
seen=0
while IFS=$'\t' read -r verdict name; do
  case "$verdict" in
    PASS) seen=$((seen + 1)); check "$name" ok ;;
    FAIL) seen=$((seen + 1)); check "the committed sets hold" "$name" ;;
    REPORT) echo "$verdict $name" ;;
  esac
done <<<"$out"
[ "$rc" -eq 0 ] && check "the replay of the committed sets exits 0" ok || check "the replay of the committed sets exits 0" "exit $rc: $(printf '%s\n' "$out" | grep -v '^PASS' | head -20)"
# Judged by the count run against the count expected, so a check that never ran is a failure.
[ "$seen" = "$expected" ] && check "every check ran" ok || check "every check ran" "$seen ran, $expected expected"

# Seen to fail, on a copy of the sets: the first must refuse command becomes one that writes nothing.
flip(){   # $1 = name of the copy  $2 = a node expression changing { must, measured, invented }
  mkdir -p "$TMP/$1/tests/fixtures"
  cp -R "$SETS" "$TMP/$1/tests/fixtures/guard-corpus"
  node -e '
    const fs = require("fs")
    const dir = process.argv[1]
    const must = fs.readFileSync(dir + "/must-refuse.jsonl", "utf8").split("\n").filter(l => l.trim()).map(l => JSON.parse(l))
    const measured = JSON.parse(fs.readFileSync(dir + "/measured.json", "utf8"))
    const invented = fs.readFileSync(dir + "/invented.jsonl", "utf8").split("\n").filter(l => l.trim() && !l.startsWith("//")).map(l => JSON.parse(l))
    new Function("must", "measured", "invented", process.argv[2])(must, measured, invented)
    fs.writeFileSync(dir + "/must-refuse.jsonl", must.map(m => JSON.stringify(m)).join("\n") + "\n")
    fs.writeFileSync(dir + "/invented.jsonl", invented.map(m => JSON.stringify(m)).join("\n") + "\n")
    fs.writeFileSync(dir + "/measured.json", JSON.stringify(measured))
  ' "$TMP/$1/tests/fixtures/guard-corpus" "$2"
}
flip passes 'must[0].command = "ls"'
out="$(replay "$TMP/passes")"; rc=$?
if [ "$rc" -eq 1 ] && printf '%s\n' "$out" | grep -q "^FAIL	must refuse .* passed the "; then
  check "a must refuse command that passes a guard fails the replay" ok
else
  check "a must refuse command that passes a guard fails the replay" "exit $rc: $(printf '%s\n' "$out" | grep -v '^PASS' | head -5)"
fi
flip moved 'measured.today.secret.pass += 1'
out="$(replay "$TMP/moved")"; rc=$?
if [ "$rc" -eq 1 ] && printf '%s\n' "$out" | grep -q "^FAIL	the secret guard passes .* measured.json says"; then
  check "a figure that differs from the one recorded fails the replay" ok
else
  check "a figure that differs from the one recorded fails the replay" "exit $rc: $(printf '%s\n' "$out" | grep -v '^PASS' | head -5)"
fi

# A guard whose code throws on a command refuses it by its catch, which measures no reading rule.
flip threw 'must.push({ id: "t-throw", kind: "memory-write", guards: ["memory"], cwd: "/Users/dev/work/app1", command: "git apply /Users/dev/work/app1/notes/patch.diff", expect: "lasting memory", reason: "a patch whose text the replay does not hold" })'
out="$(replay "$TMP/threw")"; rc=$?
if [ "$rc" -eq 1 ] && printf '%s\n' "$out" | grep -q "^FAIL	must refuse t-throw .* threw"; then
  check "a must refuse command the guard's code threw on fails the replay" ok
else
  check "a must refuse command the guard's code threw on fails the replay" "exit $rc: $(printf '%s\n' "$out" | grep -v '^PASS' | head -5)"
fi
flip reason 'must[0].expect = "words no guard says"'
out="$(replay "$TMP/reason")"; rc=$?
if [ "$rc" -eq 1 ] && printf '%s\n' "$out" | grep -q "^FAIL	must refuse .* for another reason"; then
  check "a must refuse command refused for another reason than the set expects fails the replay" ok
else
  check "a must refuse command refused for another reason than the set expects fails the replay" "exit $rc: $(printf '%s\n' "$out" | grep -v '^PASS' | head -5)"
fi
flip inset 'measured.in_set.memory += 1'
out="$(replay "$TMP/inset")"; rc=$?
if [ "$rc" -eq 1 ] && printf '%s\n' "$out" | grep -q "^FAIL	the sets hold .* measured.json says"; then
  check "a count of the set's refusals that differs from the one recorded fails the replay" ok
else
  check "a count of the set's refusals that differs from the one recorded fails the replay" "exit $rc: $(printf '%s\n' "$out" | grep -v '^PASS' | head -5)"
fi
flip bare 'delete must[0].expect'
out="$(replay "$TMP/bare")"; rc=$?
if [ "$rc" -eq 1 ] && printf '%s\n' "$out" | grep -q "^FAIL	must refuse .* no expected reason"; then
  check "a must refuse command with no expected reason fails the replay" ok
else
  check "a must refuse command with no expected reason fails the replay" "exit $rc: $(printf '%s\n' "$out" | grep -v '^PASS' | head -5)"
fi
flip quiet 'invented.find(e => e.must === "refuse").command = "ls"'
out="$(replay "$TMP/quiet")"; rc=$?
if [ "$rc" -eq 1 ] && printf '%s\n' "$out" | grep -q "^FAIL	invented .* must be refused and passed the "; then
  check "an invented command that must be refused and passes fails the replay" ok
else
  check "an invented command that must be refused and passes fails the replay" "exit $rc: $(printf '%s\n' "$out" | grep -v '^PASS' | head -5)"
fi
flip loud 'invented.find(e => e.must === "pass").command = "cat .env"'
out="$(replay "$TMP/loud")"; rc=$?
if [ "$rc" -eq 1 ] && printf '%s\n' "$out" | grep -q "^FAIL	invented .* must pass the .* which refused it"; then
  check "an invented command that must pass and is refused fails the replay" ok
else
  check "an invented command that must pass and is refused fails the replay" "exit $rc: $(printf '%s\n' "$out" | grep -v '^PASS' | head -5)"
fi

# mod-kit's register.tsx holds JSX, which node cannot import, so the replay runs the lines of it
# that hand a call to the reader. Here those lines are made to read every command as `true`.
mkdir -p "$TMP/kit/mods" "$TMP/kit/node_modules"
for mod in mod-kit secret-guard ask-before-saving collision-guard area-check; do
  cp -R "$ROOT/payload/mods/$mod" "$TMP/kit/mods/$mod"
done
cp -R "$TMP/node_modules/claude-code" "$TMP/kit/node_modules/claude-code"
sed -e "s/return commandWrites(command, cwd, home,/return commandWrites('true', cwd, home,/" "$ROOT/payload/mods/mod-kit/hooks/register.tsx" >"$TMP/kit/mods/mod-kit/hooks/register.tsx"
if cmp -s "$ROOT/payload/mods/mod-kit/hooks/register.tsx" "$TMP/kit/mods/mod-kit/hooks/register.tsx"; then
  check "a change to mod-kit's own lines around its reader shows in the replay" "the line this test changes is no longer in register.tsx, so nothing was changed"
else
  out="$(replay "$ROOT" "$TMP/kit/mods")"; rc=$?
  if [ "$rc" -eq 1 ] && printf '%s\n' "$out" | grep -q "^FAIL	must refuse .* passed the "; then
    check "a change to mod-kit's own lines around its reader shows in the replay" ok
  else
    check "a change to mod-kit's own lines around its reader shows in the replay" "exit $rc: $(printf '%s\n' "$out" | grep -v '^PASS' | head -5)"
  fi
fi

# The memory guard words a refusal it could not check with the words of a rule's own refusal inside
# them. Here a rule's refusal is given those words, so only its reason tells the two apart.
mkdir -p "$TMP/cannot/mods" "$TMP/cannot/node_modules"
for mod in mod-kit secret-guard ask-before-saving collision-guard area-check; do
  cp -R "$ROOT/payload/mods/$mod" "$TMP/cannot/mods/$mod"
done
cp -R "$TMP/node_modules/claude-code" "$TMP/cannot/node_modules/claude-code"
sed -e 's/return `this writes lasting memory (/return `Ask before saving could not check whether this writes lasting memory (/' "$ROOT/payload/mods/ask-before-saving/hooks/rules.ts" >"$TMP/cannot/mods/ask-before-saving/hooks/rules.ts"
if cmp -s "$ROOT/payload/mods/ask-before-saving/hooks/rules.ts" "$TMP/cannot/mods/ask-before-saving/hooks/rules.ts"; then
  check "a refusal worded as could not check fails a must refuse command" "the line this test changes is no longer in rules.ts, so nothing was changed"
else
  out="$(replay "$ROOT" "$TMP/cannot/mods")"; rc=$?
  if [ "$rc" -eq 1 ] && [ "$(printf '%s\n' "$out" | grep -c "^FAIL	must refuse x-m.* for another reason")" -ge 4 ]; then
    check "a refusal worded as could not check fails a must refuse command" ok
  else
    check "a refusal worded as could not check fails a must refuse command" "exit $rc: $(printf '%s\n' "$out" | grep -v '^PASS' | head -5)"
  fi
fi

# A file of commands with a comment and a blank line above a line that is not JSON names that line
# by its place in the file.
printf '%s\n' '// an invented note' '' '{"id": "bad",' >"$TMP/numbered.jsonl"
out="$(node --experimental-strip-types --no-warnings "$ROOT/tests/guard-corpus-replay.mjs" "$ROOT" --mods "$TMP/mods" --entries "$TMP/numbered.jsonl" 2>&1)"; rc=$?
if [ "$rc" -eq 3 ] && printf '%s\n' "$out" | grep -q "numbered.jsonl line 3 is not JSON"; then
  check "a line that is not JSON is named by its line in the file, comments and blank lines counted" ok
else
  check "a line that is not JSON is named by its line in the file, comments and blank lines counted" "exit $rc: $(printf '%s\n' "$out" | head -3)"
fi

cat >"$TMP/route-before-5853.txt" <<'LINE'
if ! command -v psql >/dev/null; then echo "psql is not installed, so nothing ran"; false; elif [ ! -f .env.local ]; then echo "there is no .env.local here, so nothing ran"; false; elif url="$(sed -n -E 's/^[[:space:]]*(export[[:space:]]+)?DATABASE_URL=//p' .env.local | head -n 1 | tr -d "\"'")"; [ -z "$url" ]; then echo "DATABASE_URL is not set in .env.local, so nothing ran"; false; else psql "$url" -X -1 -v ON_ERROR_STOP=1 -f change.sql; fi
LINE
node -e '
  const fs = require("fs")
  const [skill, before, out] = process.argv.slice(1)
  const routes = fs.readFileSync(skill, "utf8").split("\n").map(l => l.trim()).filter(l => /^if .*command -v psql.*\.env\.local/.test(l))
  if (routes.length !== 1) throw new Error(`${routes.length} lines of ${skill} are the psql route, 1 expected`)
  const reader = "do case"
  if (!routes[0].includes(reader)) console.log(`the route holds no "${reader}", so nothing was changed for the printing row`)
  const commands = { route: routes[0], before: fs.readFileSync(before, "utf8").trim(), printing: routes[0].replace(reader, "do echo \"$line\"; case") }
  fs.writeFileSync(out, Object.entries(commands).map(([id, command]) => JSON.stringify({ id, cwd: "/Users/dev/work/app1", command })).join("\n") + "\n")
' "$ROOT/payload/skills/db-apply/SKILL.md" "$TMP/route-before-5853.txt" "$TMP/route.jsonl" >"$TMP/route-made.txt" 2>&1
out="$(node --experimental-strip-types --no-warnings "$ROOT/tests/guard-corpus-replay.mjs" "$ROOT" --mods "$TMP/mods" --entries "$TMP/route.jsonl" --guards secret 2>&1)"
verdict_is(){
  local name="$1" id="$2" expected="$3"
  if [ "$(node -e '
    const row = process.argv[1].split("\n").filter(l => l.startsWith("{")).map(l => JSON.parse(l)).find(r => r.id === process.argv[2])
    const { pass, why = "", threw } = row?.secret ?? {}
    console.log(threw !== undefined ? "threw" : pass === true ? "passed" : pass === false && why.includes("this would print the secrets in .env.local") ? "refused" : "neither")
  ' "$out" "$id" 2>&1)" = "$expected" ]; then check "$name" ok; else check "$name" "$(cat "$TMP/route-made.txt") $out"; fi
}
verdict_is "the secret guard lets the db-apply skill's own psql route run" route passed
verdict_is "the secret guard refuses the psql route as it was before claude-config#5853" before refused
verdict_is "the secret guard refuses the db-apply skill's psql route once it prints a line it read" printing refused

echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
