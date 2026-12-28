#!/usr/bin/env bash
# tools/gh-bulk-scan.py must fail on a script that reads GitHub in bulk without the allowance helper
# (payload/hooks/lib/gh-allowance.sh or gh_allowance.py, claude-config#4841), and pass the real
# repository. Each planted reader is a file in a throwaway repository of its own, so the scan judges
# it exactly as it judges a tracked file of this one; each is seen to fail before its fixed twin is
# seen to pass (L1). Nothing here runs gh.
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../payload/hooks/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCAN="$ROOT/tools/gh-bulk-scan.py"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
pass=0; fail=0
check(){ if [[ "$3" == *"$2"* ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1"; echo "  expected to contain: $2"; echo "  actual: ${3:0:3000}"; fi; }
check_not(){ if [[ "$3" != *"$2"* ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 (should not contain '$2')"; echo "  actual: ${3:0:3000}"; fi; }
exits(){ if [ "$2" -eq "$3" ]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1: exit $3, expected $2"; echo "  output: ${4:0:3000}"; fi; }

# plant <name> <path> : a repository holding one tracked file, its text on stdin.
plant(){
  local dir="$WORK/$1"
  mkdir -p "$dir/$(dirname "$2")"
  cat > "$dir/$2"
  git -C "$dir" init -q
  git -C "$dir" add -A
}
scan(){ out="$(python3 "$SCAN" "$WORK/$1" 2>&1)"; rc=$?; }

# 1. A raw paginated listing of the whole repository.
plant paginate bin/count-branches.sh <<'SH'
#!/usr/bin/env bash
gh api --paginate "repos/$1/branches?per_page=100" --jq '.[].name' | wc -l
SH
scan paginate
exits "a raw paginated listing fails the scan" 1 "$rc" "$out"
check "naming the file, the line and the kind" "bin/count-branches.sh:2: paginate:" "$out"
plant paginate-fixed bin/count-branches.sh <<'SH'
#!/usr/bin/env bash
. "$(dirname "$0")/gh-allowance.sh"
gha_gh api --paginate "repos/$1/branches?per_page=100" --jq '.[].name' | wc -l
SH
scan paginate-fixed
exits "the same listing through gha_gh passes" 0 "$rc" "$out"

# 2. A raw read once per item, in a loop that reads on through every item.
plant loop tools/each-issue.sh <<'SH'
#!/usr/bin/env bash
for n in $(seq 1 500); do
  gh issue view "$n" --json title
done
SH
scan loop
exits "a raw read once per item fails the scan" 1 "$rc" "$out"
check "as a loop" "tools/each-issue.sh:3: loop:" "$out"

# 3. A loop that leaves at its first answer reads once, as one trying each account in turn does. The
#    read stands behind a GH_TOKEN="$(...)" lead, so its twin that reads on through every account is
#    seen to fail first: the pass below is the break, never a read the scan did not see.
plant every-answer tools/each-account.sh <<'SH'
#!/usr/bin/env bash
for login in work personal; do
  if out="$(GH_TOKEN="$(gh auth token -u "$login")" gh repo view "$1" --json name)"; then
    echo "$out"
  fi
done
SH
scan every-answer
exits "the same loop reading on through every account fails the scan" 1 "$rc" "$out"
check "as a loop, the read behind its GH_TOKEN lead seen" "tools/each-account.sh:3: loop:" "$out"
plant first-answer tools/try-accounts.sh <<'SH'
#!/usr/bin/env bash
for login in work personal; do
  if out="$(GH_TOKEN="$(gh auth token -u "$login")" gh repo view "$1" --json name)"; then
    echo "$out"; break
  fi
done
SH
scan first-answer
exits "a loop that leaves at its first answer passes" 0 "$rc" "$out"

# 4. Stepping a page number through a listing by hand.
plant page-loop tools/pages.sh <<'SH'
#!/usr/bin/env bash
page=1
while :; do
  got="$(gh api "repos/$1/pulls?state=all&per_page=100&page=$page")"
  [ "$got" = "[]" ] && break
  page=$((page + 1))
done
SH
scan page-loop
exits "a hand stepped page number fails the scan" 1 "$rc" "$out"
check "as a page loop" "tools/pages.sh:4: page-loop:" "$out"

# 5. One item's own listing is bounded by that item, not by the repository.
plant one-item tools/pr-files.sh <<'SH'
#!/usr/bin/env bash
gh api --paginate "repos/$1/pulls/$2/files?per_page=100" --jq '.[].filename'
SH
scan one-item
exits "one pull request's own files pass" 0 "$rc" "$out"

# A heredoc's body is a stand in the file writes, not the file's own reads, however its end marker
# is quoted; the read after the body is the file's own again.
plant heredoc-body tools/write-stub.sh <<'SH'
#!/usr/bin/env bash
cat > "$1" <<\STUB
gh api --paginate "repos/o/r/branches"
STUB
cat > "$2" <<E"ND"
gh api --paginate "repos/o/r/tags"
END
SH
scan heredoc-body
exits "a read written into a heredoc's body passes, the marker quoted by a backslash or in part" 0 "$rc" "$out"
plant heredoc-then-read tools/write-stub.sh <<'SH'
#!/usr/bin/env bash
cat > "$1" <<\STUB
echo stub
STUB
gh api --paginate "repos/$slug/branches"
SH
scan heredoc-then-read
exits "a read after the heredoc ends is judged" 1 "$rc" "$out"
check "on its own line" "tools/write-stub.sh:5: paginate:" "$out"

# 6. Python: --paginate handed to gh by a file that does not use the twin, and a read per item.
plant python lib/reader.py <<'PY'
import subprocess
def branches(repo):
    return subprocess.run(["gh", "api", "--paginate", "repos/%s/branches" % repo], capture_output=True)
def titles(numbers):
    for n in numbers:
        subprocess.run(["gh", "issue", "view", str(n)], capture_output=True)
PY
scan python
exits "a Python bulk reader fails the scan" 1 "$rc" "$out"
check "its paginated listing" "lib/reader.py:3: paginate:" "$out"
check "and its read per item" "lib/reader.py:6: loop:" "$out"
plant python-fixed lib/reader.py <<'PY'
import gh_allowance
def branches(repo):
    return gh_allowance.run(["api", "--paginate", "repos/%s/branches" % repo])
PY
scan python-fixed
exits "a Python reader through gh_allowance passes" 0 "$rc" "$out"

plant python-reads-commands lib/reader_of_commands.py <<'PY'
def pages(command):
    return "--paginate" in command
PY
scan python-reads-commands
exits "a Python file that only looks for --paginate in a command passes" 0 "$rc" "$out"

# 7. Tests are not judged, and writes are not reads.
plant tests-and-writes tests/test-reader.sh <<'SH'
#!/usr/bin/env bash
for n in 1 2 3; do gh issue view "$n"; done
SH
scan tests-and-writes
exits "a test file is not judged" 0 "$rc" "$out"
plant writes tools/label-all.sh <<'SH'
#!/usr/bin/env bash
for n in 1 2 3; do gh issue edit "$n" --add-label x; done
SH
scan writes
exits "a write per item is not a bulk read" 0 "$rc" "$out"

# 8. gh run through a variable is gh all the same.
plant var-paginate bin/count-branches.sh <<'SH'
#!/usr/bin/env bash
gh="$(command -v gh)"
"$gh" api --paginate "repos/$slug/branches" --jq '.[].name' | wc -l
SH
scan var-paginate
exits "a paginated listing through a variable fails" 1 "$rc" "$out"
check "as a paginated listing" "bin/count-branches.sh:3: paginate:" "$out"
plant var-loop tools/each-issue.sh <<'SH'
#!/usr/bin/env bash
for n in $(cat numbers.txt); do
  "${GH_BIN}" issue view "$n" --json state
done
SH
scan var-loop
exits "a read per item through a variable fails" 1 "$rc" "$out"
check "as a loop" "tools/each-issue.sh:3: loop:" "$out"
plant var-once tools/who.sh <<'SH'
#!/usr/bin/env bash
"$GH" api user --jq .login
"$editor" api.md
SH
scan var-once
exits "one read through a variable, and a variable that is not gh, pass" 0 "$rc" "$out"
plant var-python lib/reader.py <<'PY'
import subprocess
class Reader:
    def states(self, numbers):
        for n in numbers:
            subprocess.run([self.gh, "issue", "view", str(n)])
def pages(gh):
    for n in range(9):
        subprocess.run([gh, "pr", "list", "--limit", "100"])
PY
scan var-python
exits "a Python read per item through a variable fails" 1 "$rc" "$out"
check "through an attribute" "lib/reader.py:5: loop:" "$out"
check "and through a name" "lib/reader.py:8: loop:" "$out"

# 9. TypeScript and JavaScript are judged as the shell and Python are.
plant ts-paginate mods/reader.ts <<'TS'
export async function branches(run: Run, repo: string) {
  return run(['gh', 'api', '--paginate', `repos/${repo}/branches`])
}
TS
scan ts-paginate
exits "a TypeScript paginated listing fails" 1 "$rc" "$out"
check "as a paginated listing" "mods/reader.ts:2: paginate:" "$out"
plant ts-map mods/each.ts <<'TS'
export const states = (run: Run, numbers: number[]) =>
  Promise.all(numbers.map(n => run(['gh', 'pr', 'view', String(n), '--json', 'state'])))
TS
scan ts-map
exits "a TypeScript read per item of a list fails" 1 "$rc" "$out"
check "as a loop" "mods/each.ts:2: loop:" "$out"
plant ts-for mods/each.ts <<'TS'
export async function states(gh: Gh, numbers: number[]) {
  const out = []
  for (const n of numbers) {
    // a comment with a brace } and a quote ' changes nothing
    out.push(await gh(['issue', 'view', String(n), '--json', 'state']))
  }
  return out
}
TS
scan ts-for
exits "a TypeScript read per turn of a for loop fails" 1 "$rc" "$out"
check "where gh is the function the words are handed to" "mods/each.ts:5: loop:" "$out"
plant ts-first-answer mods/account.ts <<'TS'
export async function login(run: Run, accounts: string[]) {
  for (const account of accounts) {
    const r = await run(['gh', 'api', 'user'], { GH_TOKEN: account })
    if (r.exitCode === 0) return r
  }
  return undefined
}
TS
scan ts-first-answer
exits "a TypeScript loop that leaves at its first answer passes" 0 "$rc" "$out"
# A break inside a switch ends the switch, not the loop, so the loop still reads on every turn.
plant ts-switch-break mods/each.ts <<'TS'
export async function states(run: Run, numbers: number[]) {
  for (const n of numbers) {
    const r = await run(['gh', 'pr', 'view', String(n)])
    switch (r.exitCode) {
      case 0: out.push(r.stdout); break
      default: break
    }
  }
}
TS
scan ts-switch-break
exits "a loop whose only break is inside a switch fails" 1 "$rc" "$out"
check "as a loop" "mods/each.ts:3: loop:" "$out"
plant ts-switch-top-break mods/account.ts <<'TS'
export async function login(run: Run, accounts: string[]) {
  let found
  for (const account of accounts) {
    const r = await run(['gh', 'api', 'user'], { GH_TOKEN: account })
    switch (r.exitCode) { case 0: found = r; break; default: continue }
    if (found) break
  }
  return found
}
TS
scan ts-switch-top-break
exits "a loop with a switch and a break of its own passes" 0 "$rc" "$out"
plant ts-switch-return mods/account.ts <<'TS'
export async function login(run: Run, accounts: string[]) {
  outer: for (const account of accounts) {
    const r = await run(['gh', 'api', 'user'], { GH_TOKEN: account })
    switch (r.exitCode) {
      case 0: return r
      case 1: break outer
      default: break
    }
  }
}
TS
scan ts-switch-return
exits "a return or a labeled break inside a switch still leaves the loop" 0 "$rc" "$out"
plant js-page-loop tools/gather.js <<'JS'
function gh(apiPath) { return spawnSync(ghBin(), ['api', apiPath], { encoding: 'utf8' }) }
function merged(repo) {
  const all = []
  for (let page = 1; page <= 10; page++) {
    all.push(gh(`repos/${repo}/pulls?state=closed&per_page=100&page=${page}`))
  }
  return all
}
JS
scan js-page-loop
exits "JavaScript stepping a page number fails" 1 "$rc" "$out"
check "at the place gh is run" "tools/gather.js:1: page-loop:" "$out"
plant ts-once mods/one.ts <<'TS'
// for (const n of numbers) run(['gh', 'api', `repos/${n}`])
export async function me(run: Run, items: string[]) {
  const r = await run(['gh', 'api', 'user'])
  for (const i of items) console.log(`gh api failed for ${i}`)
  return r.exitCode === 0 ? r.stdout : `gh api exited ${r.exitCode}`
}
TS
scan ts-once
exits "one TypeScript read, a comment and a message naming gh pass" 0 "$rc" "$out"
plant ts-fixed mods/reader.ts <<'TS'
export async function branches(run: Run, repo: string, numbers: number[]) {
  await run(['bash', HELPER, 'call', 'api', '--paginate', `repos/${repo}/branches`])
  return Promise.all(numbers.map(n => run(['bash', HELPER, 'call', 'pr', 'view', String(n)])))
}
TS
scan ts-fixed
exits "the same reads through the helper's call mode pass" 0 "$rc" "$out"
# gh is gh wherever it stands in the list: behind a program that runs it, or by its full path.
plant ts-behind mods/reader.ts <<'TS'
export async function branches(run: Run, repo: string) {
  return run(['timeout', '20', 'gh', 'api', '--paginate', `repos/${repo}/branches`])
}
TS
scan ts-behind
exits "a paginated listing with gh behind another program fails" 1 "$rc" "$out"
check "as a paginated listing" "mods/reader.ts:2: paginate:" "$out"
plant ts-path mods/each.ts <<'TS'
export const states = (run: Run, numbers: number[]) =>
  Promise.all(numbers.map(n => run(['/opt/homebrew/bin/gh', 'pr', 'view', String(n)])))
TS
scan ts-path
exits "a read per item through gh's full path fails" 1 "$rc" "$out"
check "as a loop" "mods/each.ts:2: loop:" "$out"
# gh handed as a value, never called: the program a spawn is given.
plant js-var tools/each.js <<'JS'
const GH = process.env.GH_BIN || 'gh'
function states(numbers) {
  return numbers.map(n => spawnSync(GH, ['issue', 'view', String(n)], { encoding: 'utf8' }))
}
JS
scan js-var
exits "a read per item through a variable naming gh fails" 1 "$rc" "$out"
check "as a loop" "tools/each.js:3: loop:" "$out"
plant js-path-var tools/each.js <<'JS'
function states(ghPath, numbers) {
  for (const n of numbers) execFileSync(ghPath, ['api', `repos/a/b/issues/${n}`])
}
JS
scan js-path-var
exits "a read per item through gh's path in a variable fails" 1 "$rc" "$out"
check "as a loop" "tools/each.js:2: loop:" "$out"
# Array.from with a callback runs it once per item, as map does.
plant ts-from mods/each.ts <<'TS'
export const views = (run: Run, items: string[]) =>
  Array.from({ length: 5 }, (_, i) => run(['gh', 'pr', 'view', items[i] ?? '']))
TS
scan ts-from
exits "Array.from calling gh once per item fails" 1 "$rc" "$out"
check "as a loop" "mods/each.ts:2: loop:" "$out"
plant ts-other-gh mods/one.ts <<'TS'
export const say = (items: string[]) => items.map(i => ['--name', 'gh', i].join(' '))
TS
scan ts-other-gh
exits "the word gh in a list that runs no read passes" 0 "$rc" "$out"
plant ts-test mods/reader.test.ts <<'TS'
for (const n of [1, 2]) await run(['gh', 'pr', 'view', String(n)])
TS
scan ts-test
exits "a TypeScript test file is not judged" 0 "$rc" "$out"
# What it still cannot see is listed, never silently passed: a file that pages a GitHub listing with
# no gh read written out in it, so the read is made somewhere the scan does not follow.
plant unseen mods/reader.ts <<'TS'
const pages = await fetch(`https://api.github.com/repos/${repo}/issues?per_page=100`);
TS
out="$(python3 "$SCAN" "$WORK/unseen" --unseen 2>&1)"
check "--unseen lists a TypeScript reader the scan cannot judge" "mods/reader.ts" "$out"
out="$(python3 "$SCAN" "$WORK/js-page-loop" --unseen 2>&1)"
check_not "and leaves out one whose read it judged" "tools/gather.js" "$out"
# A file whose reads go through the helper is not unseen: they reach the floor.
plant unseen-helper mods/reader.ts <<'TS'
import { viaAllowance } from './mod-kit/ghallowance.ts'
const r = await ask(['api', `repos/${repo}/issues?per_page=100&page=${p}`])
TS
out="$(python3 "$SCAN" "$WORK/unseen-helper" --unseen 2>&1)"
check_not "--unseen leaves out a TypeScript reader that goes through the helper" "mods/reader.ts" "$out"
plant unseen-helper-js tools/gather.js <<'JS'
const ALLOWANCE_PATH = path.join(__dirname, 'lib', 'gh-allowance.sh')
const r = spawnSync('bash', [ALLOWANCE_PATH, 'call', 'api', 'repos/a/b/pulls?per_page=100&page=' + page])
JS
out="$(python3 "$SCAN" "$WORK/unseen-helper-js" --unseen 2>&1)"
check_not "and a JavaScript reader that runs the helper's call mode" "tools/gather.js" "$out"

# 9b. The three shapes the scan was blind to (claude-config#4946), each seen to fail.
# gh through a variable whose name does not say gh, but whose value is gh.
plant js-var-value tools/each.js <<'JS'
const bin = process.env.READER_BIN || 'gh'
for (const n of numbers) spawnSync(bin, ['api', `repos/a/b/issues/${n}`])
JS
scan js-var-value
exits "a read per item through a variable holding gh fails" 1 "$rc" "$out"
check "as a loop" "tools/each.js:2: loop:" "$out"
plant js-fn-value tools/each.js <<'JS'
function binary() { return process.env.READER_BIN || '/opt/homebrew/bin/gh' }
for (const n of numbers) spawnSync(binary(), ['issue', 'view', String(n)])
JS
scan js-fn-value
exits "a read per item through a function returning gh fails" 1 "$rc" "$out"
check "as a loop" "tools/each.js:2: loop:" "$out"
plant js-member tools/each.js <<'JS'
class Reader {
  views(numbers) { return numbers.map(n => spawnSync(this.gh, ['pr', 'view', String(n)])) }
  paths(o, numbers) { for (const n of numbers) execFileSync(o.ghPath, ['api', `x/${n}`]) }
}
JS
scan js-member
exits "a read per item through a property naming gh fails" 1 "$rc" "$out"
check "through this.gh" "tools/each.js:2: loop:" "$out"
check "and through another object's property" "tools/each.js:3: loop:" "$out"
plant js-var-other tools/one.js <<'JS'
const bin = process.env.READER_BIN || 'git'
for (const n of numbers) spawnSync(bin, ['log', String(n)])
JS
scan js-var-other
exits "a variable holding another program is not gh" 0 "$rc" "$out"
# gh later in the list, behind words holding brackets of their own.
plant js-later tools/each.js <<'JS'
for (const n of numbers) {
  spawnSync('env', [`GH_TOKEN=${tokens[n % 2]}`, 'gh', 'api', `repos/a/b/issues/${n}`])
}
JS
scan js-later
exits "a read per item behind a word holding brackets fails" 1 "$rc" "$out"
check "as a loop" "tools/each.js:2: loop:" "$out"
plant js-later-var tools/each.js <<'JS'
const GH = process.env.GH_BIN || 'gh'
for (const n of numbers) spawnSync('timeout', [limits[0], GH, 'issue', 'view', String(n)])
JS
scan js-later-var
exits "a read per item with gh as a variable later in the list fails" 1 "$rc" "$out"
check "as a loop" "tools/each.js:2: loop:" "$out"
# Array.from given a type argument still calls back once per item.
plant ts-from-typed mods/each.ts <<'TS'
export const views = (run: Run, items: string[]) =>
  Array.from<string, Ran>(items, i => run(['gh', 'pr', 'view', i]))
TS
scan ts-from-typed
exits "Array.from with a type argument calling gh once per item fails" 1 "$rc" "$out"
check "as a loop" "mods/each.ts:2: loop:" "$out"

# 9c. --callers: every file the scan sees run gh at all, a write or a call through the helper
#     included, so what really ran gh can be held against it (tools/gh-call-check.py).
plant callers bin/write.sh <<'SH'
#!/usr/bin/env bash
gh issue comment 1 --body hi
SH
mkdir -p "$WORK/callers/lib" "$WORK/callers/tools" "$WORK/callers/mods"
printf '%s\n' "import gh_allowance" "gh_allowance.run(['gh', 'pr', 'list'])" > "$WORK/callers/lib/twin.py"
printf '%s\n' "const words = ['api', path]" "spawnSync(ghBin(), words)" > "$WORK/callers/tools/apart.js"
printf '%s\n' "spawnSync(GH, ['label', 'create', name])" > "$WORK/callers/mods/label.ts"
printf '%s\n' "#!/usr/bin/env bash" '. "$LIB/gh-allowance.sh"' 'gha_gh api "repos/$r/pulls"' > "$WORK/callers/bin/floor.sh"
printf '%s\n' "#!/usr/bin/env bash" 'echo "gh is not run here"' > "$WORK/callers/bin/quiet.sh"
printf '%s\n' "#!/usr/bin/env bash" 'gh pr view 1' > "$WORK/callers/bin/test-own.sh"
printf '%s\n' 'held_run() { # <seconds> <command...>' '  local s="$1"; shift' '  perl -e "alarm shift; exec @ARGV" "$s" "$@"' '}' > "$WORK/callers/lib/held.sh"
printf '%s\n' "#!/usr/bin/env bash" '. "$LIB/held.sh"' 'held_run "$3" gh api "repos/$slug/issues/$2"' > "$WORK/callers/bin/wrapped.sh"
printf '%s\n' "#!/usr/bin/env bash" 'timeout 20 gh label list' > "$WORK/callers/bin/timed.sh"
printf '%s\n' "import os, subprocess" "def read(args):" "    exe = os.environ.get('OLD_PRS_GH') or 'gh'" "    return subprocess.Popen([exe] + args)" > "$WORK/callers/lib/seam.py"
printf '%s\n' "import gh_allowance" "def read(args, exe):" "    return gh_allowance.run(args, exe=exe)" > "$WORK/callers/lib/helped.py"
printf '%s\n' "import subprocess" "def run(args, exe='gh'):" "    return subprocess.run([exe] + args)" > "$WORK/callers/lib/runner.py"
printf '%s\n' "import os, subprocess" "def read(args):" "    exe = os.environ.get('X') or 'git'" "    return subprocess.run([exe] + args)" > "$WORK/callers/lib/notgh.py"
printf '%s\n' "#!/usr/bin/env bash" 'echo gh api failed; printf "%s\n" gh' '. "$LIB/held.sh"' 'held_run 5 "the merge waited: gh answered nothing"' > "$WORK/callers/bin/said.sh"
git -C "$WORK/callers" add -A
out="$(python3 "$SCAN" "$WORK/callers" --callers 2>&1)"; rc=$?
exits "--callers exits 0" 0 "$rc" "$out"
check "lists a file running a gh write" "bin/write.sh" "$out"
check "a Python file through the helper" "lib/twin.py" "$out"
check "a file handing gh words built apart from it" "tools/apart.js" "$out"
check "a file running gh through a variable" "mods/label.ts" "$out"
check "a shell file through gha_gh" "bin/floor.sh" "$out"
check "a shell file handing gh to a function that runs its arguments" "bin/wrapped.sh	api" "$out"
check "a shell file running gh behind timeout" "bin/timed.sh	label" "$out"
check "a Python file running a variable that falls back to gh" "lib/seam.py	*" "$out"
check "a Python file handing its words to the helper's run" "lib/helped.py	*" "$out"
check "a Python function whose program defaults to gh" "lib/runner.py	*" "$out"
check_not "and not one whose program falls back to git" "lib/notgh.py" "$out"
check_not "and not a file that only prints the word gh" "bin/said.sh" "$out"
check_not "and not a file that runs no gh" "bin/quiet.sh" "$out"
check_not "nor a test" "bin/test-own.sh" "$out"

# 10. The exemptions: each entry is Dan's, names its reason, and still names a read the scan would
#    report, so an entry whose line was rewritten or removed, or that never held such a read, fails
#    here rather than exempting nothing.
out="$(python3 "$SCAN" "$ROOT" --exemptions 2>&1)"; rc=$?
exits "every exemption still names a read the scan would report" 0 "$rc" "$out"
check "the lessons review's pull request view is exempt, with Dan's word" "payload/hooks/ai-review-on-pr.sh" "$out"
check "the merge line's switch read is exempt" "the merge line's switch, one read a merge" "$out"
check "and the merge line's sweep read" "the merge line's sweep, run by a merge" "$out"
check "each carries who decided it and when" "Dan, 2026-12-10, #4841" "$out"
check_eq_n(){ if [ "$2" = "$3" ]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 (expected '$2', got '$3')"; fi; }
check_eq_n "exactly the three exemptions that exempt a read" 3 "$(printf '%s\n' "$out" | grep -c 'Dan, 2026-12-10, #4841')"
check_eq_n "two of them in the merge line's library, its two reads a merge makes" 2 "$(printf '%s\n' "$out" | grep -c '^payload/hooks/lib/merge-ahead.sh')"
# The single pull request modes of old-pull-requests.py run gh with its words built apart from it,
# which the scan does not see, so an entry for them exempted nothing: the decision is in that file.
check_not "no entry stands for a file whose reads the scan cannot report" "old-pull-requests.py" "$out"
plant exempt-idle payload/hooks/ai-review-on-pr.sh <<'SH'
#!/usr/bin/env bash
gh pr view --json state,baseRefName
SH
out="$(python3 "$SCAN" "$WORK/exempt-idle" --exemptions 2>&1)"; rc=$?
exits "an entry whose text is in the file on a line the scan reports nothing for fails" 1 "$rc" "$out"
check "and says the entry exempts nothing" "gh pr view --json state,baseRefName"$'\t'"one pr view per repository a push names, on the lessons review path the floor protects (Dan, 2026-12-10, #4841)"$'\t'"STALE: the scan reports no read on a line holding that text" "$out"
plant exempt-moved payload/hooks/ai-review-on-pr.sh <<'SH'
#!/usr/bin/env bash
for d in a b c; do
  gh pr view --json number
done
SH
scan exempt-moved
exits "an exemption exempts only its own line: another read per item in that file still fails" 1 "$rc" "$out"

# 11. The real repository: every bulk reader goes through the helper.
out="$(python3 "$SCAN" "$ROOT" 2>&1)"; rc=$?
exits "this repository has no bulk reader outside the helper" 0 "$rc" "$out"
out="$(python3 "$SCAN" "$ROOT" --unseen 2>&1)"
echo "Readers the scan cannot judge (TypeScript and JavaScript that page a GitHub listing):"
printf '%s\n' "${out:-  none}" | sed 's/^/  /'

echo
echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
