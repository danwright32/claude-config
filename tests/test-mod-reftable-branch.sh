#!/bin/bash
# mod-kit's kept branch answer against a REAL reftable repository (#4831).
#
# $.modkit.branch keeps a checkout's answer and gives it again, with no git process, while the files
# it stands on read as they did. A reftable checkout has no file that names its branch: its HEAD
# file holds a fixed stand-in. So its answer stands on git's lists of tables, and that is safe only
# if git really rewrites a list at every ref it writes there. The mods' own tests cannot touch the
# disk, so that is measured here, with mod-kit's reader itself (branch.ts under node, a real disk
# and real git) on repositories made for the run:
#   - the HEAD file of a reftable checkout holds the stand-in before and after a branch switch;
#   - a switch in a linked worktree rewrites that worktree's own list, and a default branch named
#     in the repository rewrites the shared one;
#   - a kept answer is given with no process, and is dropped by a switch, a commit and a default
#     branch, in a linked worktree and in the main checkout;
#   - a branch only a stopped rebase names is asked of git every time;
#   - a files checkout, beside it, is kept and dropped as before.
# A git that cannot make a reftable repository leaves all of it unmeasured, which is said and is
# never a pass.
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
  echo "SUITE-UNMEASURED node is not installed, so mod-kit's reader could not be run"
  exit 0
fi
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
# git names a checkout by its real path, so the fixture is named by its real path too (/var is
# /private/var on macOS).
TMP="$(cd -P "$TMP" && pwd)"
printf 'const one: number = 1\nconsole.log(one)\n' > "$TMP/can-run.ts"
if [ "$(node --experimental-strip-types --no-warnings "$TMP/can-run.ts" 2>/dev/null)" != 1 ]; then
  echo "SUITE-UNMEASURED this Node ($(node --version 2>&1)) cannot run a .ts file, so mod-kit's reader could not be run"
  exit 0
fi
# Whether a git can make a reftable repository, by making one: $1 = the git  $2 = where.
can_make(){ "$1" init -q --ref-format=reftable "$2" >"$2.log" 2>&1; }
if ! can_make git "$TMP/can-make"; then
  echo "SUITE-UNMEASURED this git ($(git --version 2>&1)) cannot make a reftable repository, so the kept answer of one was not measured: $(head -n 1 "$TMP/can-make.log")"
  exit 0
fi
# The same question asked of a stand-in for a git from before the format, which refuses it as that
# git does and runs nothing else.
mkdir -p "$TMP/old-git"
cat >"$TMP/old-git/git" <<'SH'
#!/bin/sh
case " $* " in
  *" --ref-format=reftable "*) echo "error: unknown option \`ref-format=reftable'" >&2; exit 129 ;;
esac
exit 0
SH
chmod +x "$TMP/old-git/git"
if can_make "$TMP/old-git/git" "$TMP/cannot-make"; then
  check "a git that refuses the reftable format is read as one that cannot make such a repository" "the stand-in was read as able to"
else
  check "a git that refuses the reftable format is read as one that cannot make such a repository" ok
fi

# One repository in each layout: a main checkout on main, a linked worktree on a branch naming an
# issue, a second branch to switch to, origin/HEAD naming main, and a worktree whose rebase stops.
made(){   # $1 = layout  $2 = folder
  local main="$2/main" side="$2/side" stopped="$2/stopped"
  git init -q --ref-format="$1" -b main "$main" &&
    git -C "$main" config user.name t && git -C "$main" config user.email t@example.com &&
    printf 'base\n' > "$main/f" && git -C "$main" add f && git -C "$main" commit -q -m base &&
    git -C "$main" update-ref refs/remotes/origin/main HEAD &&
    git -C "$main" update-ref refs/remotes/origin/trunk HEAD &&
    git -C "$main" symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main &&
    git -C "$main" branch 52-other &&
    git -C "$main" worktree add -q -b 41-topic "$side" &&
    git -C "$main" worktree add -q -b 76-stopped "$stopped" &&
    printf 'ours\n' > "$stopped/f" && git -C "$stopped" commit -q -a -m ours &&
    git -C "$main" branch 77-onto &&
    git -C "$main" worktree add -q "$2/onto" 77-onto &&
    printf 'theirs\n' > "$2/onto/f" && git -C "$2/onto" commit -q -a -m theirs &&
    mkdir -p "$side/src"
}
for layout in reftable files; do
  if ! made "$layout" "$TMP/$layout" >"$TMP/setup-$layout.log" 2>&1; then
    echo "FAIL: the real $layout repository and its linked worktrees could not be made: $(cat "$TMP/setup-$layout.log")"
    printf 'SUITE-RESULT passed=0 failed=1\n'
    exit 1
  fi
done

KIT="$ROOT/payload/mods/mod-kit/hooks"
cat >"$TMP/read.mjs" <<'JS'
import { existsSync, readFileSync, statSync } from 'node:fs'
import { readFile } from 'node:fs/promises'
import { execFile, execFileSync } from 'node:child_process'
import { pathToFileURL } from 'node:url'
const [kit, reftable, files] = process.argv.slice(2)
const { workingTree } = await import(pathToFileURL(`${kit}/tree.ts`).href)
const { branchAt, branchCache } = await import(pathToFileURL(`${kit}/branch.ts`).href)
const walk = p => workingTree(p, async dir => existsSync(`${dir === '/' ? '' : dir}/.git`))
let started = 0
const run = argv =>
  new Promise(resolve => {
    started += 1
    execFile(argv[0], argv.slice(1), (err, stdout, stderr) => resolve({ exitCode: err ? (typeof err.code === 'number' ? err.code : 1) : 0, stdout, stderr }))
  })
// The disk as Claude Code's $.fs gives it to the kit: a path that is not there fails every read.
const disk = { read: p => readFile(p, 'utf8'), exists: async p => existsSync(p), kind: async p => (statSync(p).isDirectory() ? 'dir' : 'file') }
const kept = { disk, cache: branchCache() }
// One ask, with how many processes it started.
const ask = async path => {
  const before = started
  const answer = await branchAt(path, walk, run, kept)
  return { answer, started: started - before }
}
const git = (dir, ...args) => execFileSync('git', ['-C', dir, ...args], { encoding: 'utf8', stdio: ['ignore', 'pipe', 'pipe'] }).trim()
const said = (name, ok, evidence) => console.log(`${name}\t${ok ? 'ok' : JSON.stringify(evidence)}`)
const on = (a, branch) => a.answer?.branch === branch

// Asked until an ask starts no process, at most four times: a reftable checkout's first answer is
// proved by its second ask.
const settle = async path => {
  const asks = []
  for (let i = 0; i < 4; i++) {
    asks.push(await ask(path))
    if (asks[asks.length - 1].started === 0) break
  }
  return asks
}

for (const [layout, at] of [['reftable', reftable], ['files', files]]) {
  const main = `${at}/main`
  const side = `${at}/side`
  const stopped = `${at}/stopped`
  const is = layout === 'reftable'
  const say = (name, ok, evidence) => said(`${layout}: ${name}`, ok, evidence)
  const headFile = git(side, 'rev-parse', '--path-format=absolute', '--git-path', 'HEAD')
  const ownList = git(side, 'rev-parse', '--path-format=absolute', '--git-path', 'reftable/tables.list')
  const sharedList = `${git(side, 'rev-parse', '--path-format=absolute', '--git-common-dir')}/reftable/tables.list`
  const text = p => (existsSync(p) ? readFileSync(p, 'utf8') : null)

  say(`git says the repository keeps its refs as ${layout}`, git(side, 'rev-parse', '--show-ref-format') === layout, git(side, 'rev-parse', '--show-ref-format'))
  if (is) {
    say("a linked worktree's HEAD file holds the stand-in, not its branch", text(headFile)?.trim() === 'ref: refs/heads/.invalid', text(headFile))
    say('a linked worktree has a list of tables of its own, apart from the shared one', ownList !== sharedList && text(ownList)?.trim() && text(sharedList)?.trim(), { ownList, sharedList })
  }

  const first = await settle(`${side}/src`)
  say('a linked worktree is read as on its branch, with the issue it names and the default branch', on(first[0], '41-topic') && first[0].answer.defaultBranch === 'main' && String(first[0].answer.issues) === '41' && first[0].started > 0, first[0])
  say(`its answer is kept by the ${is ? 'second' : 'first'} ask, and then given with no process`, first.length === (is ? 3 : 2) && first.every(a => on(a, '41-topic')), first)

  const [headWas, ownWas] = [text(headFile), text(ownList)]
  git(side, 'switch', '-q', '52-other')
  if (is) {
    say('a switch leaves the HEAD file as it was', text(headFile) === headWas, { was: headWas, now: text(headFile) })
    say("a switch rewrites the worktree's own list", text(ownList) !== ownWas, { was: ownWas, now: text(ownList) })
  } else {
    say('a switch rewrites the HEAD file', text(headFile) !== headWas, { was: headWas, now: text(headFile) })
  }
  const switched = await ask(`${side}/src`)
  say('a branch switched since is asked of git, and the new branch answered', on(switched, '52-other') && String(switched.answer.issues) === '52' && switched.started > 0, switched)
  const again = await ask(`${side}/src`)
  say('the new answer is kept by that one ask', on(again, '52-other') && again.started === 0, again)

  git(side, 'commit', '-q', '--allow-empty', '-m', 'more')
  const committed = await settle(`${side}/src`)
  if (is) say('a commit, a ref written with the branch as it was, drops the kept answer and one ask keeps it again', committed.length === 2 && committed[0].started > 0 && committed.every(a => on(a, '52-other')), committed)
  else say('a commit leaves a files checkout kept', committed.length === 1 && on(committed[0], '52-other'), committed)

  const sharedBefore = text(sharedList)
  git(main, 'symbolic-ref', 'refs/remotes/origin/HEAD', 'refs/remotes/origin/trunk')
  if (is) say('a default branch named rewrites the shared list', text(sharedList) !== sharedBefore, { was: sharedBefore, now: text(sharedList) })
  const renamed = await settle(`${side}/src`)
  say('a default branch named since is asked of git, from a linked worktree, and kept again', renamed.length === 2 && renamed[0].started > 0 && renamed.every(a => a.answer?.defaultBranch === 'trunk'), renamed)

  const inMain = await settle(main)
  say('the main checkout is kept the same way', inMain.length === (is ? 3 : 2) && inMain.every(a => on(a, 'main') && a.answer.root === main), inMain)
  git(main, 'switch', '-q', '-c', '63-new')
  const mainSwitched = await ask(main)
  say('a branch made and switched to in the main checkout is asked of git', on(mainSwitched, '63-new') && mainSwitched.started > 0, mainSwitched)

  let stoppedAt = ''
  try {
    git(stopped, 'rebase', '77-onto')
  } catch (err) {
    stoppedAt = String(err.stderr ?? err.message)
  }
  say('the rebase stopped on its conflict', stoppedAt !== '' && git(stopped, 'branch', '--show-current') === '', stoppedAt)
  const rebasing = [await ask(stopped), await ask(stopped), await ask(stopped)]
  say('a branch only a stopped rebase names is asked of git every time', rebasing.every(a => on(a, '76-stopped') && a.started > 0), rebasing)
  git(stopped, 'rebase', '--abort')
  const after = await settle(stopped)
  say('once the rebase is given up the branch git names is kept again', after[after.length - 1].started === 0 && after.every(a => on(a, '76-stopped')), after)
}
JS
READINGS=30
out="$(node --experimental-strip-types --no-warnings "$TMP/read.mjs" "$KIT" "$TMP/reftable" "$TMP/files" 2>"$TMP/read.err")"; rc=$?
if [ "$rc" -ne 0 ]; then
  check "mod-kit's reader ran under node against both repositories" "exit=$rc out=$out err=$(cat "$TMP/read.err")"
else
  n=0
  while IFS=$'\t' read -r name verdict; do
    [ -n "$name" ] || continue
    n=$((n + 1))
    check "$name" "$verdict"
  done <<EOF
$out
EOF
  [ "$n" -eq "$READINGS" ] && check "every one of the $READINGS readings was made" ok \
    || check "every one of the $READINGS readings was made" "$n were made: $out"
fi

printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
