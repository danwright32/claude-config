#!/bin/bash
# What the bigger is better guard's watcher reads after a command that names no file
# (claude-config#4206), held to a REAL git on a throwaway checkout and to mod-kit's REAL write
# reader, with every call imported from payload/mods/bigger-is-better/hooks/unseen.ts itself,
# never a copy. The mod's own tests answer for git and for the reader with a stand in
# (payload/mods/bigger-is-better/tests/world.ts); this suite holds what that stand in assumes.
#   - The mod's own git status call lists a tracked file a script changed and a new file it made,
#     the new one by its own name inside a new folder, each name as it is on disk, a rename by
#     where it went, and nothing git ignores. It leaves the index byte for byte as it was.
#   - Asked through the mod's own question, the real reader says a script, a tool and a program
#     it does not know may have changed a file, each handed no file, and says a program it reads
#     as only reading may not. A word of a command is read as that word and nothing else, whatever
#     it holds.
#   - The folder read is the one the command runs in, and a git command that leaves the working
#     tree as it was is followed by no reading. A command behind a cd mod-kit cannot follow is
#     counted and read in no folder, never the session's, unless git is pointed at an absolute
#     folder or the command only reads.
#   - A merge of a pull request, by gh or through the merge helper, is followed by a reading, and
#     the real readers give a merge behind a cd the folder it runs in.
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

for tool in node git; do
  if ! command -v "$tool" >/dev/null 2>&1; then
    echo "FAIL: $tool is not installed, so what the watcher reads after a command could not be run"
    printf 'SUITE-RESULT passed=0 failed=1\n'
    exit 1
  fi
done

TMP="$(mktemp -d "${TMPDIR:-/tmp}/test-bigger-is-better-unseen.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
EXPECTED=16

cat >"$TMP/run.mjs" <<'JS'
import { spawnSync } from 'node:child_process'
import { createHash } from 'node:crypto'
import { chmodSync, mkdirSync, readFileSync, realpathSync, utimesSync, writeFileSync } from 'node:fs'
const [mods, tmp] = process.argv.slice(2)
const base = realpathSync(tmp)
const U = await import(`${mods}/bigger-is-better/hooks/unseen.ts`)
const { commandWrites, pipelineIn } = await import(`${mods}/mod-kit/hooks/writes.ts`)
const { git: gitWords } = await import(`${mods}/mod-kit/hooks/commands.ts`)
const { asked, mayChange, readsAfter, statusArgv, statusFiles } = U
let n = 0
const say = (name, ok, evidence) => (n++, console.log(ok ? `PASS\t${name}` : `FAIL\t${name}\t${evidence}`))
const unmeasured = (name, why) => (n++, console.log(`UNMEASURED\t${name}\t${why}`))

// No setting of the machine reaches this git, so no program a setting names is run by it.
const env = { PATH: process.env.PATH, HOME: `${base}/home`, GIT_CONFIG_GLOBAL: '/dev/null', GIT_CONFIG_NOSYSTEM: '1', GIT_TERMINAL_PROMPT: '0' }
mkdirSync(env.HOME, { recursive: true })
const run = (argv, cwd) => spawnSync(argv[0], argv.slice(1), { encoding: 'utf8', env, ...(cwd ? { cwd } : {}) })
const git = (repo, ...args) => {
  const r = run(['git', '-C', repo, '-c', 'user.name=t', '-c', 'user.email=t@example.com', ...args])
  if (r.status !== 0) throw new Error(`git ${args.join(' ')} failed: ${r.stderr}`)
  return r.stdout
}
let k = 0
const checkout = files => {
  const repo = `${base}/c${k++}`
  mkdirSync(repo, { recursive: true })
  git(repo, 'init', '-q', '-b', 'main')
  for (const [name, text] of Object.entries(files)) {
    mkdirSync(`${repo}/${name}`.replace(/\/[^/]*$/, ''), { recursive: true })
    writeFileSync(`${repo}/${name}`, text)
    if (name.endsWith('.sh')) chmodSync(`${repo}/${name}`, 0o755)
  }
  git(repo, 'add', '-A')
  git(repo, 'commit', '-q', '-m', 'first')
  return repo
}
// What the mod's own call lists, read by the mod's own reader.
const listed = repo => {
  const r = run(statusArgv(repo))
  if (r.status !== 0) throw new Error(`the mod's status call failed: ${r.stderr}`)
  return statusFiles(r.stdout)
}
const shown = files => files.map(f => `${f.isNew ? 'new' : 'changed'} ${f.path}`).sort().join(' | ')

// ---- The reading, by a real git ----
{
  const repo = checkout({ 'src/a.ts': 'a\n', 'gen.sh': '#!/bin/sh\necho changed >> src/a.ts\nmkdir -p gen/deep\necho made > gen/deep/b.ts\n' })
  const clean = listed(repo)
  const ran = run(['./gen.sh'], repo)
  const got = shown(listed(repo))
  say('a clean checkout lists nothing', clean.length === 0, shown(clean))
  say('after a script that names no file, the tracked file it changed and the new file it made are both listed, the new one by its own name inside its new folder', ran.status === 0 && got === 'changed src/a.ts | new gen/deep/b.ts', `ran=${ran.status} got=${got}`)
  // The control: git's own default names only the folder, so the flag is what gives the file.
  const plain = run(['git', '--no-optional-locks', '-C', repo, 'status', '--porcelain', '-z'])
  say('without the flag for every new file, git names only the new folder', plain.stdout.split('\0').includes('?? gen/'), JSON.stringify(plain.stdout))
}
{
  const repo = checkout({ 'a.ts': 'a\n' })
  writeFileSync(`${repo}/a b.ts`, 'x')
  writeFileSync(`${repo}/café.ts`, 'x')
  writeFileSync(`${repo}/it's "q".ts`, 'x')
  const got = shown(listed(repo))
  say('a name with a space, one outside ASCII and one with quotes come back as they are on disk', got === ['new a b.ts', 'new café.ts', `new it's "q".ts`].sort().join(' | '), got)
}
{
  const repo = checkout({ 'old.ts': 'a long enough file to be found as the same one\n', 'keep.ts': 'k\n' })
  git(repo, 'mv', 'old.ts', 'new.ts')
  const got = shown(listed(repo))
  say('a rename is read by where the file went, and where it came from is not listed', got === 'changed new.ts', got)
}
{
  const repo = checkout({ '.gitignore': 'dist/\n*.log\n', 'a.ts': 'a\n' })
  mkdirSync(`${repo}/dist`)
  writeFileSync(`${repo}/dist/out.js`, 'x')
  writeFileSync(`${repo}/run.log`, 'x')
  writeFileSync(`${repo}/b.ts`, 'x')
  const got = shown(listed(repo))
  say('a file git ignores is not listed', got === 'new b.ts', got)
}
{
  const name = "the reading leaves git's index byte for byte as it was"
  const repo = checkout({ 'a.ts': 'a\n' })
  const hash = () => createHash('sha256').update(readFileSync(`${repo}/.git/index`)).digest('hex')
  // A file whose time moved and whose bytes did not: git status refreshes the index for it where it may.
  const stale = () => utimesSync(`${repo}/a.ts`, new Date(Date.now() - 60_000), new Date(Date.now() - 60_000))
  stale()
  const before = hash()
  listed(repo)
  const after = hash()
  const control = run(['git', '-C', repo, 'status', '--porcelain'])
  if (control.status !== 0 || hash() === before) unmeasured(name, 'a plain git status did not rewrite the index on this machine, so nothing here shows the flag is what kept it')
  else say(name, after === before, `before=${before} after=${after}`)
}

// ---- Which commands are followed by a reading, by the real reader ----
const cwd = `${base}/w/app`
const home = `${base}/home`
const $ = {
  modkit: {
    writes: async ({ command, cwd, home }) => commandWrites(command, cwd, home, 'zsh'),
    git: async ({ words, env }) => gitWords(words, env),
  },
}
const may = async words => mayChange($, { words }, cwd, home)
{
  const wrong = []
  for (const words of [['./gen.sh'], ['bash', '../change.sh'], ['python3', 'gen.py'], ['node', 'build.js'], ['make'], ['npm', 'test'], ['a-program-nobody-knows']]) if ((await may(words)) !== true) wrong.push(words.join(' '))
  say('a script, a tool run on a script and a program the reader does not know, each handed no file, may have changed one', wrong.length === 0, `read as only reading: ${wrong.join(', ')}`)
}
{
  const wrong = []
  for (const words of [['ls', '-la'], ['cat', 'a.txt'], ['grep', '-rn', 'x', 'src'], ['head', '-5', 'a.txt'], ['wc', '-l', 'a.txt'], ['cd', 'sub'], ['echo', 'hi']]) if ((await may(words)) !== false) wrong.push(words.join(' '))
  say('a program the reader reads as only reading may not have changed a file', wrong.length === 0, `read as able to write: ${wrong.join(', ')}`)
}
{
  // One word holding what a shell would run, redirect or expand, were it not one word.
  const word = "it's $(./gen.sh) `./gen.sh` > made.ts; ./gen.sh\n./gen.sh $HOME"
  const w = commandWrites(asked(['echo', word]), cwd, home, 'zsh')
  const runs = (w.runs ?? []).map(r => r.script)
  say('a word of a command is put to the reader as that one word, whatever it holds', (await may(['echo', word])) === false && w.files.length === 0 && w.changes.length === 0 && runs.length === 1, JSON.stringify(w))
}
const after = async command => (await readsAfter($, commandWrites(command, cwd, home, 'zsh'), pipelineIn(command, cwd, home), cwd, home)).dirs
{
  const got = [await after('cd sub && ./gen.sh'), await after('./gen.sh'), await after('ls -la && cat a.txt | grep x')]
  // ./gen.sh handed no word is a run, and a run is its own command's: it is read where that command ran, never also where the call started.
  say('the folder read is the one the command runs in, and a call of programs that only read has none', JSON.stringify(got) === JSON.stringify([[`${cwd}/sub`], [cwd], []]), JSON.stringify(got))
}
{
  const got = [await after('git status'), await after('git log --oneline | head -3'), await after('git checkout -b next'), await after(`git -C ${base}/w/other pull`)]
  say('a git command that leaves the working tree as it was has no reading, and one that can change it is read where it is pointed', JSON.stringify(got) === JSON.stringify([[], [], [cwd], [`${base}/w/other`]]), JSON.stringify(got))
}
{
  const got = [await after('x=$(./gen.sh)'), await after('ls | xargs ./gen.sh'), await after('sh -c ./gen.sh'), await after('time ./gen.sh'), await after('FOO=1 ./gen.sh 2>&1 | tail -3')]
  say('a script run inside a substitution, by xargs, by a shell handed it, under time, or with a value set is still followed by a reading', got.every(d => JSON.stringify(d) === JSON.stringify([cwd])), JSON.stringify(got))
}
{
  const whole = async command => readsAfter($, commandWrites(command, cwd, home, 'zsh'), pipelineIn(command, cwd, home), cwd, home)
  const got = [await whole('cd "$WHERE" && ./gen.sh'), await whole('cd "$WHERE" && git checkout -b next'), await whole(`cd "$WHERE" && git -C ${base}/w/other pull`), await whole('cd "$WHERE" && ls -la')]
  const want = [{ dirs: [], unfollowed: 1 }, { dirs: [], unfollowed: 1 }, { dirs: [`${base}/w/other`], unfollowed: 0 }, { dirs: [], unfollowed: 0 }]
  say("a command behind a cd that cannot be followed is counted and read in no folder, the session's least of all, unless git is pointed at an absolute one or it only reads", JSON.stringify(got) === JSON.stringify(want), JSON.stringify(got))
}

// ---- A merge of a pull request, by the real readers ----
const there = `${base}/w/other`
const merging = ['gh pr merge 12 --squash', 'bash ~/.claude/hooks/lib/merge-when-ready.sh 12 --repo sam/app --squash --delete-branch']
{
  const got = []
  for (const m of merging) got.push(await after(m), await after(`( cd ${there} && ${m} )`))
  say("a merge of a pull request, by gh or through the merge helper, is not read as only reading, so a reading follows it: in the session's folder, and in the folder a cd ahead of it moved to as well", JSON.stringify(got) === JSON.stringify([[cwd], [cwd, there], [cwd], [cwd, there]]), JSON.stringify(got))
}
{
  const { ghArgs, mergeHelperArgs } = await import(`${mods}/mod-kit/hooks/gh.ts`)
  const merges = command =>
    pipelineIn(command, cwd, home).flatMap(c => {
      const m = mergeHelperArgs(c) ?? ghArgs(c.words)
      return m !== undefined && m.sub === 'pr' && m.act === 'merge' ? [[c.folder, m.positionals[0]]] : []
    })
  const got = merging.map(m => merges(`( cd ${there} && ${m} )`))
  say('a merge behind a cd is given the folder it runs in and is read as the merge of its pull request, through the merge helper too', JSON.stringify(got) === JSON.stringify([[[there, '12']], [[there, '12']]]), JSON.stringify(got))
}
console.log(`DONE\t${n}`)
JS

out="$(node --experimental-strip-types --no-warnings "$TMP/run.mjs" "$ROOT/payload/mods" "$TMP" 2>&1)"; rc=$?
if [ "$rc" -ne 0 ]; then
  check "what the watcher reads after a command ran under node" "exit=$rc out=$out"
else
  seen=0
  while IFS=$'\t' read -r verdict name evidence; do
    case "$verdict" in
      PASS) seen=$((seen + 1)); check "$name" ok ;;
      FAIL) seen=$((seen + 1)); check "$name" "$evidence" ;;
      UNMEASURED) seen=$((seen + 1)); echo "SUITE-PART-UNMEASURED $name: $evidence" ;;
    esac
  done <<<"$out"
  done_line="$(printf '%s\n' "$out" | grep -c "^DONE	$EXPECTED\$")"
  # Judged by the count run against the count expected, so a check that never ran is a failure.
  [ "$seen" -eq "$EXPECTED" ] && [ "$done_line" -eq 1 ] && check "all $EXPECTED checks ran" ok || check "all $EXPECTED checks ran" "$seen ran: $out"
fi

echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
