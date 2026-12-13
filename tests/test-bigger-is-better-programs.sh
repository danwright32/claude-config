#!/bin/bash
# The bigger is better guard starts every program through one runner (claude-config#4344, with the
# deeper fix of #4407): payload/mods/bigger-is-better/hooks/programs.ts.
#   - The scan: no file under the mod's hooks/ but programs.ts calls the engine's process call
#     (`process.run(` or `process.spawn(`) outside a comment, so a program started any other way
#     fails here. A planted call in a copy of a hook file is seen to fail it in this same run, so a
#     scan that matched nothing cannot pass for one that found nothing (L1, L100).
#   - The finding: the runner's script for finding a program the way the Bash tool does is run by a
#     REAL shell on a throwaway home, imported from programs.ts itself, never a copy. The newest shell
#     snapshot is sourced, as the Bash tool sources it, and the program its PATH holds is the one
#     found; no snapshot, a snapshot of a shell the guard does not read, or no such program on it,
#     finds none. The mod's own tests stand in for this
#     script (tests/world.ts), so this holds the script to what that stand in assumes.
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

HOOKS="$ROOT/payload/mods/bigger-is-better/hooks"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/test-bigger-is-better-programs.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT

# Each line outside a comment that calls the engine's process call, as file:line, in every .ts file
# under the folder given, programs.ts apart.
starts(){   # $1 = the hooks folder
  find "$1" -name '*.ts' -type f | sort | while IFS= read -r f; do
    [ "${f##*/}" = programs.ts ] && [ "$(dirname "$f")" = "$1" ] && continue
    awk -v f="${f#"$1"/}" '
      { line = $0; sub(/^[ \t]+/, "", line) }
      line ~ /^(\/\/|\*|\/\*)/ { next }
      /process\.(run|spawn)\(/ { print f ":" NR }
    ' "$f"
  done
}

found="$(starts "$HOOKS")"
[ -z "$found" ] && check "no hook file but programs.ts starts a program" ok || check "no hook file but programs.ts starts a program" "started outside the runner at: $(printf '%s' "$found" | tr '\n' ' ')"

# The positive control: the same scan over a copy with one call planted finds that call.
mkdir -p "$TMP/hooks/mod-kit"
cp "$HOOKS"/*.ts "$TMP/hooks/"
cp "$HOOKS"/mod-kit/*.ts "$TMP/hooks/mod-kit/"
printf '%s\n' "async function planted(\$: EngineInterface) { return \$.process.run(['gh', 'pr', 'view'], { timeoutMs: 1 }) }" >>"$TMP/hooks/watcher.ts"
planted="$(comm -13 <(printf '%s\n' "$found" | sort) <(starts "$TMP/hooks" | sort))"
lines_in_watcher="$(wc -l <"$TMP/hooks/watcher.ts" | tr -d ' ')"
[ "$planted" = "watcher.ts:$lines_in_watcher" ] && check "a call planted in a copy of a hook file is found by the same scan" ok || check "a call planted in a copy of a hook file is found by the same scan" "found beyond the real tree's: $planted"

if ! command -v node >/dev/null 2>&1; then
  check "node is installed, so the runner's finding script could be run" "node is not on PATH"
else
  cat >"$TMP/find.mjs" <<'JS'
import { spawnSync } from 'node:child_process'
import { mkdirSync, writeFileSync, chmodSync, utimesSync, existsSync } from 'node:fs'
const [programsPath, base] = process.argv.slice(2)
const { findArgv, foundIn } = await import(programsPath)
const say = (name, ok, evidence) => console.log(ok ? `PASS\t${name}` : `FAIL\t${name}\t${evidence}`)
const unmeasured = (name, why) => console.log(`UNMEASURED\t${name}\t${why}`)
const run = argv => spawnSync(argv[0], argv.slice(1), { encoding: 'utf8', env: { PATH: '/usr/bin:/bin' } })
let k = 0
// A home with one folder of programs and the snapshots given, each a PATH line for its shell.
const home = (snaps) => {
  const h = `${base}/h${k++}`
  mkdirSync(`${h}/.claude/shell-snapshots`, { recursive: true })
  mkdirSync(`${h}/bin`, { recursive: true })
  mkdirSync(`${h}/old`, { recursive: true })
  for (const d of ['bin', 'old']) {
    writeFileSync(`${h}/${d}/gh`, '#!/bin/sh\nexit 0\n')
    chmodSync(`${h}/${d}/gh`, 0o755)
  }
  snaps.forEach(([name, dir, age], i) => {
    const f = `${h}/.claude/shell-snapshots/${name}`
    writeFileSync(f, `# a snapshot\nunalias -a 2>/dev/null\nexport PATH=${h}/${dir}:/usr/bin:/bin\n`)
    const t = Date.now() / 1000 - age
    utimesSync(f, t, t)
  })
  return h
}
let n = 0
{
  n++
  // The older snapshot sorts last by name, so a script reading the last one listed finds the wrong gh.
  const h = home([['snapshot-bash-1-aaaa.sh', 'bin', 10], ['snapshot-bash-9-zzzz.sh', 'old', 600]])
  const r = run(findArgv(h, 'gh'))
  const f = foundIn({ exitCode: r.status ?? -1, stdout: r.stdout, stderr: r.stderr })
  say('the gh on the PATH of the newest bash snapshot is found, by its absolute path', 'at' in f && f.at === `${h}/bin/gh`, `status=${r.status} out=${r.stdout} err=${r.stderr}`)
}
{
  n++
  const h = home([['snapshot-fish-5-eeee.sh', 'bin', 10]])
  const r = run(findArgv(h, 'gh'))
  const f = foundIn({ exitCode: r.status ?? -1, stdout: r.stdout, stderr: r.stderr })
  say('a snapshot of a shell the guard does not read finds nothing, and says so', 'why' in f && r.status === 4 && f.why === "the Bash tool's shell snapshot is of a shell the guard does not read", `status=${r.status} out=${r.stdout}`)
}
{
  n++
  if (!existsSync('/bin/zsh')) unmeasured('the gh on the PATH of a zsh snapshot is found', 'there is no /bin/zsh here')
  else {
    const h = home([['snapshot-zsh-3-cccc.sh', 'bin', 10]])
    const r = run(findArgv(h, 'gh'))
    const f = foundIn({ exitCode: r.status ?? -1, stdout: r.stdout, stderr: r.stderr })
    say('the gh on the PATH of a zsh snapshot is found', 'at' in f && f.at === `${h}/bin/gh`, `status=${r.status} out=${r.stdout} err=${r.stderr}`)
  }
}
{
  n++
  const h = home([['snapshot-bash-4-dddd.sh', 'bin', 10]])
  const r = run(findArgv(h, 'not-a-program-anywhere'))
  const f = foundIn({ exitCode: r.status ?? -1, stdout: r.stdout, stderr: r.stderr })
  say('a program on no PATH of the snapshot is found nowhere', 'why' in f && f.why === 'its shell does not find it either', `status=${r.status} out=${r.stdout}`)
}
{
  n++
  const h = home([])
  const r = run(findArgv(h, 'gh'))
  const f = foundIn({ exitCode: r.status ?? -1, stdout: r.stdout, stderr: r.stderr })
  say('a home with no shell snapshot finds nothing, and says there is none', 'why' in f && r.status === 3 && f.why === 'no shell snapshot of the Bash tool was found', `status=${r.status} out=${r.stdout}`)
}
console.log(`DONE\t${n}`)
JS
  EXPECTED=5
  out="$(node --experimental-strip-types --no-warnings "$TMP/find.mjs" "$HOOKS/programs.ts" "$TMP" 2>&1)"; rc=$?
  if [ "$rc" -ne 0 ]; then
    check "the finding script ran under node" "exit=$rc out=$out"
  else
    seen=0
    while IFS=$'\t' read -r verdict name evidence; do
      case "$verdict" in
        PASS) seen=$((seen + 1)); check "$name" ok ;;
        FAIL) seen=$((seen + 1)); check "$name" "$evidence" ;;
        UNMEASURED) seen=$((seen + 1)); echo "SUITE-PART-UNMEASURED $name: $evidence" ;;
      esac
    done <<<"$out"
    # Judged by the count run against the count expected, so a check that never ran is a failure (L288).
    [ "$seen" -eq "$EXPECTED" ] && printf '%s\n' "$out" | grep -q "^DONE	$EXPECTED\$" && check "all $EXPECTED finding checks ran" ok || check "all $EXPECTED finding checks ran" "$seen ran: $out"
  fi
fi

echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
